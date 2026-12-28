# macOS arm64

The native macOS build targets Apple Silicon. It uses official Homebrew
bottles, builds VitaMTP before Qcma, and packages the application in a DMG.
To raise the minimum supported macOS version, update `macos_minimum` and its
matching Homebrew release name, `macos_bottle_release`, in `target.sh`.

Run on an Apple Silicon host:

```sh
./buildscripts/macos/prepare.sh
./buildscripts/macos/build.sh
```

Homebrew itself must already be installed. `prepare.sh` installs the build tools
declared in `Brewfile`. `build.sh` resolves the runtime dependencies through
Homebrew's public formula API and checks each bottle against its published
checksum. It installs the bottles into a private Homebrew prefix on a sparse disk
image in the output directory. The image name includes the deployment target
and it mounts at `/Volumes/Q<major>` to meet Homebrew's prefix length limit.
The build reuses the image on subsequent runs for the same target.
Qt, FFmpeg, libusb and libxml2 from the global Homebrew installation are not used.

`build.sh` expects VitaMTP in a sibling `vitamtp` checkout and writes the DMG to
`artifacts/macos`. Both can be overridden:

```sh
./buildscripts/macos/build.sh \
  --vitamtp-source /path/to/vitamtp \
  --output-dir /path/to/artifacts \
```

`macdeployqt` deploys the frameworks, plugins and shared libraries. The build
then checks that the app resolves its non-system libraries within the bundle,
verifies arm64 architecture and the configured macOS minimum, and runs the
bundled executable. Validation rejects binaries that require a newer version
of macOS.

The app receives an ad-hoc signature because Apple Silicon requires signed
Mach-O code, but it is not signed with Developer ID or notarized. Gatekeeper
will therefore warn when opening a downloaded DMG. Launch, DMG installation,
USB and Wi-Fi tests must be completed on a real Apple Silicon host before
publishing it.
