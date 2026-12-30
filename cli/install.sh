#!/bin/sh
set -eu

fail() {
    printf 'truss install: %s\n' "$1" >&2
    exit 1
}

ivy_home=$HOME/.ivy2
container=false
usage='Usage: ./install.sh [--ivy-home DIRECTORY] [--container]'
while [ "$#" -gt 0 ]; do
    case $1 in
        -h|--help)
            printf '%s\n' "$usage" \
                'Install Truss into ~/.local/bin and its plugin into the local sbt Ivy repository.' \
                '--container pulls the released runtime image and uses it for workspace commands.'
            exit 0
            ;;
        --ivy-home)
            [ "$#" -ge 2 ] && [ -n "$2" ] || fail "$usage"
            ivy_home=$2
            shift 2
            ;;
        --container)
            container=true
            shift
            ;;
        *) fail "$usage" ;;
    esac
done

bundle=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
[ -f "$bundle/version" ] && [ -x "$bundle/truss" ] &&
    [ -x "$bundle/truss-chipyard" ] &&
    [ -d "$bundle/lib" ] && [ -d "$bundle/ivy-local" ] ||
    fail 'Run this installer from the extracted Truss archive.'
version=$(cat "$bundle/version")
case $version in
    ''|.|..|*[!a-zA-Z0-9._+-]*) fail 'Invalid Truss release version.' ;;
esac

install_root=${XDG_DATA_HOME:-$HOME/.local/share}/truss/releases
bin=$HOME/.local/bin
launcher=$bin/truss
mkdir -p -- "$install_root" "$bin"
install_root=$(CDPATH= cd -- "$install_root" && pwd -P)
release=$install_root/$version

if [ -e "$launcher" ] || [ -L "$launcher" ]; then
    [ -L "$launcher" ] || fail "An existing launcher occupies $launcher."
    case $(readlink "$launcher") in
        "$install_root"/*/truss) ;;
        *) fail "An existing launcher occupies $launcher." ;;
    esac
fi

if [ "$container" = true ]; then
    command -v docker >/dev/null 2>&1 || fail 'Install Docker to use --container.'
    image_version=$(printf '%s' "$version" | tr '+' '_')
    image="ghcr.io/eecs-ntnu/chipyard-generator/truss-runtime:v$image_version"
    printf 'Pulling the released runtime image %s.\n' "$image"
    docker pull --platform linux/amd64 "$image" || fail "Could not pull $image."
    image_version_actual=$(docker run --rm --platform linux/amd64 "$image" --version) ||
        fail "Could not start $image."
    [ "$image_version_actual" = "$version" ] || fail "Image $image does not match Truss $version."
fi

"$bundle/truss" --help >/dev/null
# Clear the previous libraries because the launcher loads every JAR in this directory.
rm -rf -- "$release/lib"
mkdir -p -- "$release/lib" "$ivy_home/local"
cp -R -- "$bundle/lib/." "$release/lib/"
cp -p -- "$bundle/truss" "$release/truss"
cp -p -- "$bundle/truss-chipyard" "$release/truss-chipyard"
if [ "$container" = true ]; then
    printf '%s\n' "$image" > "$release/container-image"
else
    : > "$release/container-image"
fi
cp -R -- "$bundle/ivy-local/." "$ivy_home/local/"
ln -sfn -- "$release/truss" "$launcher"

printf 'Installed Truss at %s\n' "$launcher"
printf 'Installed the sbt plugin and resolver in %s/local\n' "$ivy_home"
printf 'Add %s to PATH if needed.\n' "$bin"
