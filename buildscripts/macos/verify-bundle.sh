#!/bin/bash

set -euo pipefail
script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
source "$script_dir/target.sh"

if [[ $# -ne 1 || ! -d $1/Contents ]]; then
    echo "usage: $0 Qcma.app" >&2
    exit 2
fi

app=$1
report=$(mktemp -t qcma-otool.XXXXXX)
trap 'rm -f -- "$report"' EXIT HUP INT TERM

while IFS= read -r -d '' file_path; do
    file_info=$(file -b "$file_path")
    if [[ $file_info == *Mach-O* ]]; then
        printf '%s: %s\n' "$file_path" "$file_info"
        if [[ $file_info != *arm64* ]]; then
            echo "non-arm64 Mach-O file: $file_path" >&2
            exit 1
        fi
        otool -L "$file_path" | awk '/^[[:space:]]/ { print $1 }' >> "$report"
        otool -l "$file_path" | awk '
            $1 == "cmd" { rpath = ($2 == "LC_RPATH") }
            rpath && $1 == "path" { print $2 }
        ' >> "$report"
        if command -v vtool >/dev/null 2>&1; then
            if ! vtool -show-build "$file_path" 2>/dev/null | awk -v minimum="$macos_minimum" '
                BEGIN { split(minimum, target, ".") }
                $1 == "minos" {
                    split($2, v, ".")
                    for (i = 1; i <= 3; i++) {
                        if (v[i] + 0 > target[i] + 0) exit 1
                        if (v[i] + 0 < target[i] + 0) break
                    }
                }
            '; then
                echo "deployment target newer than macOS $macos_minimum: $file_path" >&2
                exit 1
            fi
        fi
    fi
done < <(find "$app" -type f -print0)

if grep '^/' "$report" | grep -Ev '^(/System/Library/|/usr/lib/)'; then
    echo 'The app bundle contains absolute paths outside macOS system libraries.' >&2
    exit 1
fi

codesign --verify --deep --strict --verbose=2 "$app"
echo 'macOS bundle validation passed.'
