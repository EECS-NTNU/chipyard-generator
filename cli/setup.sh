#!/usr/bin/env bash
set -euo pipefail

case $#:${1:-} in
    0:) include_firesim=false ;;
    1:--include-firesim) include_firesim=true ;;
    1:--help|1:-h)
        printf '%s\n' 'Usage: bash cli/setup.sh [--include-firesim]' \
            'Interactively install Truss and configure a Chipyard toolchain.' \
            '--include-firesim also prepares FireSim in a writable, pinned native Chipyard checkout.'
        exit 0
        ;;
    *) printf '%s\n' 'Usage: bash cli/setup.sh [--include-firesim]' >&2; exit 2 ;;
esac

repo=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
stage="$repo/cli/target/stage"
activation="$repo/cli/target/truss-env.sh"
revision=$(<"$repo/cli/src/main/resources/chipyard-revision")
data_directory="${XDG_DATA_HOME:-$HOME/.local/share}"
default_destination="$data_directory/truss/chipyard-$revision"
toolchain=''
container_image=''

step() { printf '\n%s\n' "$1"; }
fail() { printf 'truss setup: %s\n' "$1" >&2; exit 1; }

confirm() {
    local answer
    read -r -p "$1 [y/N] " answer && [[ $answer == [yY] || $answer == [yY][eE][sS] ]]
}

shell_startup_file() {
    local shell=${SHELL:-} zshrc="${ZDOTDIR:-$HOME}/.zshrc"
    case ${shell##*/} in
        bash) printf '%s\n' "$HOME/.bashrc" ;;
        zsh) printf '%s\n' "$zshrc" ;;
        *)
            if [[ -f $HOME/.bashrc ]]; then
                printf '%s\n' "$HOME/.bashrc"
            elif [[ -f $zshrc ]]; then
                printf '%s\n' "$zshrc"
            else
                return 1
            fi
            ;;
    esac
}

configure_shell_startup() {
    local startup entry
    startup=$(shell_startup_file) || {
        printf 'No Bash or Zsh startup file found. Use the activation command below.\n' >&2
        return
    }
    printf -v entry 'if [ -r %q ]; then . %q; fi # Truss' "$activation" "$activation"
    if [[ -f $startup && -r $startup ]] && grep -Fqx -- "$entry" "$startup"; then
        printf 'Truss activation is already configured in %s.\n' "$startup"
        return
    fi
    if [[ ( ! -e $startup && ! -L $startup ) || ( -f $startup && -r $startup ) ]] &&
        printf '\n%s\n' "$entry" >> "$startup"; then
        printf 'Configured Truss activation in %s.\n' "$startup"
    else
        printf 'Could not configure %s. Use the activation command below.\n' "$startup" >&2
    fi
}

check_toolchain() {
    local prefix=$1 executable version
    if [[ ! $prefix =~ ^[A-Za-z0-9_./+@-]+$ ]]; then
        printf 'Choose a toolchain path without spaces or shell metacharacters.\n' >&2
        return 1
    fi
    for executable in bin/java bin/make bin/g++ bin/verilator lib/jvm/bin/java riscv-tools/bin/firtool; do
        if [[ ! -x $prefix/$executable ]]; then
            printf 'Missing toolchain executable %s\n' "$prefix/$executable" >&2
            return 1
        fi
    done
    if [[ ! -f $prefix/riscv-tools/lib/libfesvr.a && ! -f $prefix/riscv-tools/lib/libfesvr.so ]]; then
        printf 'Missing libfesvr in %s/riscv-tools/lib.\n' "$prefix" >&2
        return 1
    fi
    version=$("$prefix/bin/java" -version 2>&1) && [[ $version =~ version\ \"20[.\"] ]] || {
        printf 'Chipyard requires JDK 20 at %s/bin/java.\n' "$prefix" >&2
        return 1
    }
    version=$("$prefix/bin/verilator" --version 2>&1) && [[ $version =~ ^Verilator\ 5\.022([[:space:]]|$) ]] || {
        printf 'Chipyard requires Verilator 5.022 at %s/bin/verilator.\n' "$prefix" >&2
        return 1
    }
    version=$("$prefix/riscv-tools/bin/firtool" --version 2>&1) && [[ $version =~ CIRCT\ firtool-1\.75\.0([[:space:]]|$) ]] || {
        printf 'Chipyard requires firtool-1.75.0 at %s/riscv-tools/bin/firtool.\n' "$prefix" >&2
        return 1
    }
}

use_toolchain() {
    local prefix
    prefix=$(CDPATH= cd -- "$1" && pwd -P) && check_toolchain "$prefix" || return 1
    toolchain=$prefix
}

pinned_checkout() {
    local checkout
    checkout=$(CDPATH= cd -- "$1" 2>/dev/null && pwd -P) &&
        [[ $(git -C "$checkout" rev-parse --show-toplevel 2>/dev/null) == "$checkout" &&
           $(git -C "$checkout" rev-parse HEAD 2>/dev/null) == "$revision" ]] &&
        printf '%s\n' "$checkout"
}

find_conda() {
    local conda_exe
    if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
        printf 'Native Chipyard toolchain setup is supported on Linux x86-64.\n' >&2
        return 1
    fi
    conda_exe=${CONDA_EXE:-$(type -P conda || true)}
    if [[ ! -x $conda_exe ]]; then
        printf 'Install Conda and make it available on PATH, then retry setup.\n' >&2
        printf 'Conda instructions are linked from %s/reference/chipyard-rocket/README.md.\n' "$repo" >&2
        return 1
    fi
    [[ $conda_exe == /* ]] || conda_exe="$PWD/$conda_exe"
    printf '%s\n' "$conda_exe"
}

install_chipyard_container() {
    if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
        printf 'Install and start Docker, then retry the Chipyard container setup.\n' >&2
        return 1
    fi
    local version release_tag release_commit image image_commit
    version=$("$stage/truss" --version) || return 1
    release_tag="v$version"
    release_commit=$(git -C "$repo" rev-parse -q --verify "refs/tags/$release_tag^{commit}" 2>/dev/null || true)
    if [[ -n $release_commit && $release_commit == $(git -C "$repo" rev-parse HEAD) &&
          -z $(git -C "$repo" status --porcelain) ]]; then
        image="ghcr.io/eecs-ntnu/chipyard-generator/truss-runtime:v${version//+/_}"
        printf 'Pulling the released Chipyard image %s.\n' "$image"
        docker pull --platform linux/amd64 "$image" || {
            printf 'Could not pull the released image %s.\n' "$image" >&2
            return 1
        }
        image_commit=$(docker image inspect --format '{{ index .Config.Labels "org.opencontainers.image.revision" }}' "$image") || return 1
        if [[ $image_commit != "$release_commit" ]]; then
            printf 'The released image %s is not built from %s.\n' "$image" "$release_commit" >&2
            return 1
        fi
        if [[ $(docker run --rm --platform linux/amd64 "$image" --version) != "$version" ]]; then
            printf 'The released image %s does not match Truss %s.\n' "$image" "$version" >&2
            return 1
        fi
    else
        image="truss-runtime:chipyard-$revision"
        printf 'Building the pinned Chipyard Linux image from this development checkout. This can take a long time.\n'
        docker build --platform linux/amd64 --target runtime -t "$image" "$repo" || return 1
    fi
    container_image=$image
}

run_chipyard_setup() (
    local checkout=$1 conda_exe=$2
    cd -- "$checkout" &&
        export CONDA_EXE="$conda_exe" PATH="$(dirname -- "$conda_exe"):$PATH" &&
        ./build-setup.sh riscv-tools --skip-submodules --skip-ctags --skip 5 --skip-firesim --skip-marshal --skip-clean
)

configure_checkout() {
    local checkout=$1 choice
    if use_toolchain "$checkout/.conda-env" >/dev/null 2>&1; then
        printf 'Found the installed toolchain at %s.\n' "$toolchain"
        return 0
    fi
    if [[ ! $checkout =~ ^[A-Za-z0-9_./+@-]+$ ]]; then
        printf 'Choose an installation directory without spaces or shell metacharacters.\n' >&2
        return 1
    fi
    printf 'Found an incomplete Chipyard toolchain at %s.\n' "$checkout"
    while read -r -p 'Repair [r], remove and reinstall [f], or skip for now [s]? [s] ' choice; do
        case $choice in
            r|R) repair_checkout "$checkout"; return ;;
            f|F) install_fresh_toolchain "$checkout" replace; return ;;
            s|S|'') return 1 ;;
            *) printf 'Enter r, f, or s.\n' ;;
        esac
    done
    return 1
}

repair_checkout() {
    local checkout=$1 conda_exe backup='' environment
    confirm 'Attempt a repair by backing up leftover Conda directories and rerunning Chipyard setup?' || return 1
    conda_exe=$(find_conda) || return 1

    for environment in "$checkout/.conda-lock-env" "$checkout/.conda-env"; do
        if [[ -e $environment || -L $environment ]]; then
            if [[ -z $backup ]]; then
                backup=$(mktemp -d "$checkout/.truss-repair.XXXXXX") || return 1
                printf 'Saving previous Conda directories in %s.\n' "$backup"
            fi
            mv -- "$environment" "$backup/" || return 1
        fi
    done

    if run_chipyard_setup "$checkout" "$conda_exe" && use_toolchain "$checkout/.conda-env"; then
        if [[ -n $backup ]] && ! rm -rf -- "$backup"; then
            printf 'Could not remove the repair backup at %s.\n' "$backup" >&2
        fi
        printf 'Repaired the Chipyard toolchain at %s.\n' "$toolchain"
    else
        printf 'Toolchain repair did not complete. See the output above and any logs in %s.\n' "$checkout" >&2
        if [[ -n $backup ]]; then printf 'Previous Conda directories are saved in %s.\n' "$backup" >&2; fi
        return 1
    fi
}

fetch_chipyard_checkout() {
    local destination=$1
    git -C "$destination" init &&
        git -C "$destination" remote add origin https://github.com/ucb-bar/chipyard.git &&
        git -C "$destination" fetch --depth=1 origin "$revision" &&
        git -C "$destination" checkout --detach FETCH_HEAD
}

replace_chipyard_checkout() (
    local destination=$1 replacement
    replacement=$(mktemp -d "$destination.fresh.XXXXXX") || exit 1
    trap 'rm -rf -- "$replacement"' EXIT
    fetch_chipyard_checkout "$replacement" || exit 1
    if [[ $(pinned_checkout "$destination") != "$destination" ]]; then
        printf 'The checkout changed during setup. Review %s before retrying.\n' "$destination" >&2
        exit 1
    fi
    rm -rf -- "$destination" && mv -T -- "$replacement" "$destination"
)

install_fresh_toolchain() {
    local destination=$1 replace=${2:-} conda_exe
    conda_exe=$(find_conda) || return 1
    printf 'Chipyard setup downloads Conda packages and builds RISC-V tools in %s.\n' "$destination"
    if [[ $replace == replace ]]; then
        confirm "Permanently remove $destination and all its contents, then reinstall Chipyard here?" || return 1
        replace_chipyard_checkout "$destination"
    else
        confirm 'Start the toolchain installation?' || return 1
        mkdir -p -- "$(dirname -- "$destination")" &&
            mkdir -- "$destination" &&
            fetch_chipyard_checkout "$destination"
    fi &&
        run_chipyard_setup "$destination" "$conda_exe" &&
        use_toolchain "$destination/.conda-env" || {
        printf 'Toolchain installation did not complete. See the output above and any logs in %s.\n' "$destination" >&2
        return 1
    }
}

install_toolchain() {
    local destination checkout
    read -r -p "Chipyard checkout directory [$default_destination]: " destination || return 1
    destination=${destination:-$default_destination}
    [[ $destination == /* ]] || destination="$PWD/$destination"
    if [[ ! $destination =~ ^[A-Za-z0-9_./+@-]+$ ]]; then
        printf 'Choose an installation directory without spaces or shell metacharacters.\n' >&2
        return 1
    fi
    if [[ -e $destination || -L $destination ]]; then
        if checkout=$(pinned_checkout "$destination"); then
            configure_checkout "$checkout"
            return
        fi
        printf 'Installation directory already exists. Choose a new location or use an existing toolchain.\n' >&2
        return 1
    fi
    install_fresh_toolchain "$destination"
}

step '1/4 Check prerequisites'
command -v git >/dev/null || fail 'Install Git and add it to PATH, then rerun setup.'
command -v sbt >/dev/null || fail 'Install sbt and add it to PATH, then rerun setup.'
javac_version=$("${JAVA_HOME:+$JAVA_HOME/bin/}javac" -version 2>&1) ||
    fail 'Install a JDK (11 or newer) and set JAVA_HOME or add it to PATH, then rerun setup.'
[[ $javac_version =~ javac\ ([0-9]+) && ${BASH_REMATCH[1]} -ge 11 ]] ||
    fail "A JDK of version 11 or newer is required. Found $javac_version."
printf 'Found Git, sbt, and %s.\n' "$javac_version"

step '2/4 Publish the plugin and stage truss'
(cd -- "$repo" && sbt publishLocal cli/stage) || fail 'sbt setup failed. Address the error above and rerun setup.'
"$stage/truss" --help >/dev/null || fail 'The staged truss launcher failed its startup check.'
printf 'Truss is staged at %s.\n' "$stage"

step '3/4 Configure the Chipyard toolchain'
if [[ -n ${CHIPYARD_TOOLCHAIN_PREFIX:-} ]] && use_toolchain "$CHIPYARD_TOOLCHAIN_PREFIX"; then
    printf 'Found the configured toolchain at %s.\n' "$toolchain"
elif [[ $(uname -s) != Darwin ]] &&
    checkout=$(pinned_checkout "$default_destination" || pinned_checkout "$data_directory/presolve/chipyard-$revision"); then
    if confirm "Use the existing native Chipyard checkout at $checkout?"; then
        configure_checkout "$checkout" || true
    fi
fi
while [[ -z $toolchain && -z $container_image ]]; do
    if [[ $(uname -s) == Darwin ]]; then
        prompt='Use an existing toolchain [e], use Docker [d], or skip for now [s]? [s] '
    else
        prompt='Use an existing toolchain [e], install with Conda [i], use Docker [d], or skip for now [s]? [s] '
    fi
    read -r -p "$prompt" choice || break
    case $choice in
        e|E)
            read -r -p 'Existing toolchain directory: ' prefix || break
            if [[ -n $prefix ]]; then use_toolchain "$prefix" || true; fi
            ;;
        i|I)
            if [[ $(uname -s) == Darwin ]]; then
                install_chipyard_container || true
            else
                install_toolchain || true
            fi
            ;;
        d|D) install_chipyard_container || true ;;
        s|S|'') break ;;
        *) printf 'Enter e, i, d, or s.\n' ;;
    esac
done

if [[ $include_firesim == true ]]; then
    [[ -n $toolchain ]] || fail '--include-firesim requires a native Chipyard toolchain.'
    checkout=$(pinned_checkout "$(dirname -- "$toolchain")") ||
        fail '--include-firesim requires the toolchain to reside in the pinned Chipyard checkout.'
    printf 'Preparing FireSim in %s.\n' "$checkout"
    (cd -- "$checkout" && "$stage/truss" setup firesim) || fail 'FireSim setup failed. See the output above.'
fi

activation_tmp=$(mktemp "$activation.XXXXXX")
trap 'rm -f -- "$activation_tmp"' EXIT
{
    printf 'case ":${PATH-}:" in\n    *:%q:*) ;;\n    *) export PATH=%q${PATH:+:"$PATH"} ;;\nesac\n' "$stage" "$stage"
    if [[ -n $toolchain ]]; then
        printf 'export CHIPYARD_TOOLCHAIN_PREFIX=%q\n' "$toolchain"
    fi
    if [[ -n $container_image ]]; then
        printf 'export TRUSS_CONTAINER_IMAGE=%q\n' "$container_image"
    fi
} > "$activation_tmp"
mv -f -- "$activation_tmp" "$activation"
configure_shell_startup
if [[ -n $toolchain ]]; then
    printf 'Using Chipyard toolchain at %s.\n' "$toolchain"
elif [[ -n $container_image ]]; then
    printf 'Using the Chipyard container image %s. Run truss toolchain setup to install Chipyard in persistent container storage.\n' "$container_image"
else
    printf 'You can create and resolve workspaces now. Set CHIPYARD_TOOLCHAIN_PREFIX before compiling or simulating.\n'
fi

step '4/4 Create your first workshop'
workspace=''
if confirm 'Create a workshop now?'; then
    if read -r -p 'Workshop directory [my-accelerator]: ' workspace; then
        workspace=${workspace:-my-accelerator}
        CHIPYARD_TOOLCHAIN_PREFIX="$toolchain" "$stage/truss" create-workshop "$workspace" || workspace=''
        if [[ -n $workspace ]] && confirm 'Run truss resolve now? This may download Chipyard sources.'; then
            (cd -- "$workspace" && TRUSS_CONTAINER_IMAGE="$container_image" "$stage/truss" resolve) ||
                printf 'Resolution did not complete. Retry truss resolve from your workspace.\n' >&2
        fi
    fi
fi
printf '\nActivate truss in your current shell\n  source %q\n' "$activation"
if [[ -n $workspace ]]; then
    printf '  cd -- %q\n' "$workspace"
else
    printf '  truss create-workshop my-accelerator\n  cd my-accelerator\n'
fi
if [[ -n $container_image ]]; then
    printf '  truss toolchain setup\n'
fi
printf '  truss resolve\n  truss build baseline\n  truss run baseline ./program.elf\n'
