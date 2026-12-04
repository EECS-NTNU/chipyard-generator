#!/usr/bin/env bash
set -euo pipefail

revision=$(cat /opt/presolve/chipyard-revision)
share=${XDG_DATA_HOME:-/share}
checkout="$share/presolve/chipyard-$revision"
source_url=https://github.com/ucb-bar/chipyard.git

toolchain_ready() {
    [[ -x $prefix/bin/java && -x $prefix/bin/make && -x $prefix/bin/g++ &&
       -x $prefix/lib/jvm/bin/java && -x $prefix/bin/verilator &&
       -x $prefix/riscv-tools/bin/firtool && -f $prefix/riscv-tools/lib/libfesvr.a ]]
}

mkdir -p -- "$share/presolve"
exec 9> "$share/presolve/.chipyard-$revision.lock"
flock 9

if [[ ! -d $checkout/.git ]]; then
    if [[ -e $checkout || -L $checkout ]]; then
        printf 'presolve: Existing Chipyard path is not a checkout: %s\n' "$checkout" >&2
        exit 1
    fi
    git init -q "$checkout"
fi

head=$(git -C "$checkout" rev-parse --verify HEAD 2>/dev/null || true)
if [[ -z $head ]]; then
    remote=$(git -C "$checkout" remote get-url origin 2>/dev/null || true)
    if [[ -n $remote && $remote != "$source_url" ]]; then
        printf 'presolve: Chipyard checkout %s has an unexpected origin: %s\n' "$checkout" "$remote" >&2
        exit 1
    fi
    if [[ -z $remote ]]; then git -C "$checkout" remote add origin "$source_url"; fi
    git -C "$checkout" fetch --depth=1 origin "$revision"
    git -C "$checkout" checkout --detach FETCH_HEAD
    head=$(git -C "$checkout" rev-parse --verify HEAD)
fi
if [[ $head != "$revision" ]]; then
    printf 'presolve: Chipyard checkout %s is at %s, expected %s.\n' "$checkout" "$head" "$revision" >&2
    exit 1
fi

prefix="$checkout/.conda-env"
if toolchain_ready; then
    printf 'Using persistent Chipyard toolchain at %s\n' "$prefix"
    exit 0
fi
if [[ -e $prefix || -L $prefix || -e $checkout/.conda-lock-env || -L $checkout/.conda-lock-env ]]; then
    backup=$(mktemp -d "$checkout/.presolve-repair.XXXXXX")
    for environment in "$prefix" "$checkout/.conda-lock-env"; do
        if [[ -e $environment || -L $environment ]]; then
            mv -- "$environment" "$backup/"
        fi
    done
    printf 'Saved the incomplete Chipyard environment at %s before retrying setup.\n' "$backup"
fi

mkdir -p -- "${CONDA_PKGS_DIRS:-/cache/conda/pkgs}" "${TMPDIR:-/cache/tmp}"
printf 'Installing the pinned Chipyard toolchain at %s\n' "$prefix"
cd -- "$checkout"
./build-setup.sh riscv-tools --skip-submodules --skip-ctags --skip 5 --skip-firesim --skip-marshal --skip-clean
toolchain_ready
printf 'Installed persistent Chipyard toolchain at %s\n' "$prefix"
