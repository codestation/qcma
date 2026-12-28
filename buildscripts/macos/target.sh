# Keep these paired when raising the minimum supported macOS version.
macos_minimum=15.0
macos_bottle_release=sequoia

macos_bottle_tag=arm64_$macos_bottle_release
macos_volume_name=Q${macos_minimum%%.*}
macos_deps_prefix=/Volumes/$macos_volume_name
