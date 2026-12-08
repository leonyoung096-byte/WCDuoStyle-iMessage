#!/bin/bash
set -euo pipefail
export LC_ALL=C COPYFILE_DISABLE=1

root=$(cd "$(dirname "$0")/.." && pwd)
version=$(awk -F': ' '/^Version:/{print $2; exit}' "$root/control")
obfuscate=${WCD_OBFUSCATE:-1}

if [ "$#" = 0 ]; then
    set -- roothide rootless rootful
fi

for scheme in "$@"; do
    case "$scheme" in
        roothide|rootless|rootful) ;;
        *) printf 'Unknown package scheme: %s\n' "$scheme" >&2; exit 1 ;;
    esac
done

work=$(mktemp -d /tmp/wcduostyle-build.XXXXXX)
trap 'rm -rf "$work"' EXIT

for scheme in "$@"; do
    theos=${WCD_THEOS:-"$HOME/theos"}
    package_scheme=$scheme
    case "$scheme" in
        roothide) theos=${WCD_THEOS_ROOTHIDE:-"$HOME/theos-roothide"} ;;
        rootful) package_scheme= ;;
    esac

    if [ "$obfuscate" = 1 ]; then
        mkdir -p "$root/analysis/obfuscation/$version/$scheme"
        export WCF_OBFUSCATION_LOG_DIR
        WCF_OBFUSCATION_LOG_DIR=$(mktemp -d "$root/analysis/obfuscation/$version/$scheme/build.XXXXXX")
    fi

    build="$work/$scheme"
    mkdir -p "$build"
    rsync -a --exclude analysis --exclude dist --exclude packages --exclude .theos --exclude .git \
        --exclude .DS_Store --exclude '._*' --exclude '*.ipa' "$root/" "$build/"

    (
        cd "$build"
        THEOS="$theos" make package FINALPACKAGE=1 \
            THEOS_PACKAGE_SCHEME="$package_scheme" THEOS_PACKAGE_COMPRESSION_TYPE=gzip WCD_OBFUSCATE="$obfuscate"
    )

    package=$(find "$build/packages" -type f -name '*.deb' -print -quit)
    test -n "$package"

    delivery="$root/dist/$version/WCDuoStyle_${version}_${scheme}.deb"
    mkdir -p "$(dirname "$delivery")"
    cp "$package" "$delivery"
    printf '%s\n' "$delivery"

    if [ "$scheme" = "rootful" ]; then
        dylib=$(find "$build/.theos/obj" -type f -name 'WCDuoStyle.dylib' -print -quit)
        test -n "$dylib"
        dylib_out="$root/dist/$version/WCDuoStyle_${version}.dylib"
        cp "$dylib" "$dylib_out"
        printf '%s\n' "$dylib_out"
    fi
done
