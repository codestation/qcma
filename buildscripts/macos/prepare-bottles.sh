#!/bin/bash

set -euo pipefail

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
source "$script_dir/target.sh"
output=$1
image=$output/qcma-deps-macos-$macos_minimum.sparseimage
# Homebrew bottle relocation requires a prefix no longer than /opt/homebrew.
prefix=$macos_deps_prefix

# Reuse images created by older versions of this script.
legacy_image=$output/qcma-$macos_bottle_release.sparseimage
if [[ ! -f $image && -f $legacy_image ]]; then
    image=$legacy_image
fi

if [[ ! -f $image ]]; then
    hdiutil create -size 16g -type SPARSE -fs APFS -volname "$macos_volume_name" "$image"
fi
if ! hdiutil info -plist | python3 -c '
import os, plistlib, sys
image, prefix = sys.argv[1:]
for entry in plistlib.loads(sys.stdin.buffer.read())["images"]:
    if os.path.realpath(entry.get("image-path", "")) == os.path.realpath(image):
        if any(item.get("mount-point") == prefix for item in entry.get("system-entities", [])):
            sys.exit(0)
sys.exit(1)
' "$image" "$prefix"; then
    [[ ! -e $prefix ]] || { echo "Another volume occupies $prefix." >&2; exit 1; }
    hdiutil attach -nobrowse -noautoopen -mountpoint "$prefix" "$image"
fi

if [[ ! -x $prefix/bin/brew ]]; then
    checkout=$output/private-brew
    if [[ ! -d $checkout/.git && -d $output/$macos_bottle_release-brew/.git ]]; then
        checkout=$output/$macos_bottle_release-brew
    fi
    if [[ ! -d $checkout/.git ]]; then
        git clone --depth=1 https://github.com/Homebrew/brew.git "$checkout"
    fi
    ditto "$checkout" "$prefix"
fi

bottles=$output/bottles-$macos_bottle_tag
if [[ ! -d $bottles && -d $output/$macos_bottle_release-bottles ]]; then
    bottles=$output/$macos_bottle_release-bottles
fi
list=$(mktemp "$output/.bottles.XXXXXXXX")
trap 'unlink "$list"' EXIT
python3 "$script_dir/fetch-bottles.py" "$macos_bottle_tag" "$bottles" > "$list"
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_INSTALL_CLEANUP=1
export HOMEBREW_DEVELOPER=1 HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1
while IFS= read -r bottle; do
    name_version=${bottle##*/}
    name=${name_version%%--*}
    version=${name_version#*--}
    version=${version%%."$macos_bottle_tag".bottle*}
    version=${version%%.all.bottle*}
    if [[ ! -f $prefix/Cellar/$name/$version/INSTALL_RECEIPT.json ]]; then
        "$prefix/bin/brew" install --ignore-dependencies "$bottle" </dev/null
    fi
done < "$list"
