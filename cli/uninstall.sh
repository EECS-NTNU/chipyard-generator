#!/bin/sh
set -eu

fail() {
    printf 'truss uninstall: %s\n' "$1" >&2
    exit 1
}

usage='Usage: ./uninstall.sh [--ivy-home DIRECTORY] [--remove-share]'
ivy_home=$HOME/.ivy2
remove_share=false
while [ "$#" -gt 0 ]; do
    case $1 in
        -h|--help)
            printf '%s\n' "$usage" \
                'Remove this Truss release and its local sbt artifacts.' \
                '--remove-share also removes all Truss data, including installed toolchains.'
            exit 0
            ;;
        --ivy-home)
            [ "$#" -ge 2 ] && [ -n "$2" ] || fail "$usage"
            ivy_home=$2
            shift 2
            ;;
        --remove-share)
            remove_share=true
            shift
            ;;
        *) fail "$usage" ;;
    esac
done

bundle=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
[ -f "$bundle/version" ] && [ -d "$bundle/ivy-local" ] ||
    fail 'Run this uninstaller from the extracted Truss archive.'
version=$(cat "$bundle/version")
case $version in
    ''|.|..|*[!a-zA-Z0-9._+-]*) fail 'Invalid Truss release version.' ;;
esac

share=${XDG_DATA_HOME:-$HOME/.local/share}/truss
install_root=$share/releases
if [ -d "$install_root" ]; then
    install_root=$(CDPATH= cd -- "$install_root" && pwd -P)
fi
release=$install_root/$version
launcher=$HOME/.local/bin/truss

if [ -L "$launcher" ]; then
    target=$(readlink "$launcher")
    if [ "$target" = "$release/truss" ]; then
        rm -f -- "$launcher"
    elif [ "$remove_share" = true ]; then
        case $target in
            "$install_root"/*/truss) rm -f -- "$launcher" ;;
        esac
    fi
fi
rm -rf -- "$release"

for artifact in "$bundle/ivy-local"/*/*/"$version" \
    "$bundle/ivy-local"/*/*/*/*/"$version"; do
    [ -d "$artifact" ] || continue
    relative=${artifact#"$bundle/ivy-local/"}
    rm -rf -- "$ivy_home/local/$relative"
done

if [ "$remove_share" = true ]; then
    rm -rf -- "$share"
    printf 'Removed Truss data at %s\n' "$share"
fi
printf 'Uninstalled Truss %s.\n' "$version"
