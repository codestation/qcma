#!/bin/bash

set -euo pipefail

usage() {
    cat <<'EOF'
usage: build.sh [--vitamtp-source PATH] [--output-dir PATH]
EOF
}

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
source "$script_dir/target.sh"
qcma_source=$(CDPATH='' cd -- "$script_dir/../.." && pwd)
if [[ -d $qcma_source/../vitamtp ]]; then
    vitamtp_source=$(CDPATH='' cd -- "$qcma_source/../vitamtp" && pwd)
else
    vitamtp_source=
fi
output=$qcma_source/artifacts/macos

while [[ $# -gt 0 ]]; do
    case $1 in
        --vitamtp-source)
            [[ $# -ge 2 ]] || { usage >&2; exit 2; }
            vitamtp_source=$(CDPATH='' cd -- "$2" && pwd)
            shift 2
            ;;
        --output-dir)
            [[ $# -ge 2 ]] || { usage >&2; exit 2; }
            mkdir -p -- "$2"
            output=$(CDPATH='' cd -- "$2" && pwd)
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

[[ $(uname -s) == Darwin ]] || { echo 'This script must run on macOS.' >&2; exit 1; }
[[ $(uname -m) == arm64 ]] || { echo 'This build supports Apple Silicon (arm64) only.' >&2; exit 1; }
[[ -n $vitamtp_source && -f $vitamtp_source/CMakeLists.txt ]] || {
    echo 'VitaMTP was not found. Place it beside qcma or pass --vitamtp-source.' >&2
    exit 1
}
command -v brew >/dev/null 2>&1 || { echo 'Homebrew is missing; run prepare.sh first.' >&2; exit 1; }

for tool in cmake create-dmg ninja pkg-config python3; do
    command -v "$tool" >/dev/null 2>&1 || { echo "missing build tool: $tool; run prepare.sh" >&2; exit 1; }
done

mkdir -p -- "$output"
"$script_dir/prepare-bottles.sh" "$output"
deps_prefix=$macos_deps_prefix
qt_prefix=$deps_prefix/opt/qtbase
macdeployqt_bin=$qt_prefix/bin/macdeployqt
[[ -x $macdeployqt_bin ]] || { echo "missing Qt tool: $macdeployqt_bin" >&2; exit 1; }

work=$output/.work
vitamtp_build=$work/vitamtp-build
vitamtp_prefix=$work/vitamtp-prefix
qcma_build=$work/qcma-build
stage=$work/dmg-root
app=$stage/Qcma.app

rm -rf -- "$vitamtp_build" "$vitamtp_prefix" "$qcma_build" "$stage"
mkdir -p -- "$vitamtp_build" "$vitamtp_prefix" "$qcma_build" "$stage"

version=$(git -C "$qcma_source" describe --tags --always --dirty 2>/dev/null || true)
version=${version#v}
if [[ -z $version ]]; then
    version=$(sed -n 's/^project(qcma VERSION \([^ ]*\).*/\1/p' "$qcma_source/CMakeLists.txt")
fi
version=${version//\//-}
dmg=$output/Qcma-$version-macos-arm64.dmg

libusb_prefix=$deps_prefix/opt/libusb
libxml2_prefix=$deps_prefix/opt/libxml2
ffmpeg_prefix=$deps_prefix/opt/ffmpeg

export PATH="$qt_prefix/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET=$macos_minimum
export PKG_CONFIG_PATH="$vitamtp_prefix/lib/pkgconfig:$libusb_prefix/lib/pkgconfig:$libxml2_prefix/lib/pkgconfig:$ffmpeg_prefix/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$deps_prefix/lib/pkgconfig:$deps_prefix/share/pkgconfig"
dependency_options=(
    "-DCMAKE_PREFIX_PATH=$vitamtp_prefix;$deps_prefix;$qt_prefix;$deps_prefix/opt/qttools"
    "-DCMAKE_IGNORE_PREFIX_PATH=$(brew --prefix);/usr/local"
    "-DLIBXML2_LIBRARY=$libxml2_prefix/lib/libxml2.dylib"
    "-DLIBXML2_INCLUDE_DIR=$libxml2_prefix/include/libxml2"
)

echo "Building on macOS $(sw_vers -productVersion) arm64 with Qt 6"
"$deps_prefix/bin/brew" list --versions qtbase qttools ffmpeg libusb libxml2

cmake -S "$vitamtp_source" -B "$vitamtp_build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$vitamtp_prefix" \
    "${dependency_options[@]}" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" -DBUILD_TESTING=ON
cmake --build "$vitamtp_build"
ctest --test-dir "$vitamtp_build" --output-on-failure
cmake --install "$vitamtp_build"

cmake -S "$qcma_source" -B "$qcma_build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" "${dependency_options[@]}" -DBUILD_TESTING=ON
cmake --build "$qcma_build"
ctest --test-dir "$qcma_build" --output-on-failure

built_app=$(find "$qcma_build" -maxdepth 4 -type d -iname 'qcma.app' -print -quit)
[[ -n $built_app ]] || { echo 'Qcma.app was not produced.' >&2; exit 1; }
ditto "$built_app" "$app"

app_executable=$(find "$app/Contents/MacOS" -maxdepth 1 -type f -perm -111 -print -quit)
[[ -n $app_executable ]] || { echo 'The application bundle has no executable.' >&2; exit 1; }

# Rewrite remaining load commands before signing the complete app.
"$macdeployqt_bin" "$app" -always-overwrite -no-codesign -verbose=2 \
    "-libpath=$deps_prefix/lib" "-libpath=$deps_prefix/opt/qtsvg/lib" \
    "-libpath=$vitamtp_prefix/lib"
if [[ -f $app/Contents/PlugIns/iconengines/libqsvgicon.dylib && ! -d $app/Contents/Frameworks/QtSvg.framework ]]; then
    ditto "$deps_prefix/opt/qtsvg/lib/QtSvg.framework" "$app/Contents/Frameworks/QtSvg.framework"
fi
python3 "$script_dir/relocate-bundle.py" "$app"

codesign --force --deep --sign - --timestamp=none "$app"
"$script_dir/verify-bundle.sh" "$app"
"$app_executable" --version

rm -f -- "$dmg"
finder_options=()
if [[ -n ${SSH_CONNECTION:-} ]]; then
    finder_options+=(--skip-jenkins)
fi
create-dmg \
    ${finder_options[@]+"${finder_options[@]}"} \
    --volname "Qcma $version" \
    --volicon "$script_dir/installer.icns" \
    --background "$script_dir/installer-bg.png" \
    --window-size 640 480 \
    --icon-size 80 \
    --icon 'Qcma.app' 182 344 \
    --app-drop-link 456 344 \
    "$dmg" "$stage"
hdiutil verify "$dmg"

echo "Created $dmg"
