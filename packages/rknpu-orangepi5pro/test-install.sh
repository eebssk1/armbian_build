#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Run with: unshare -Ur bash test-install.sh NEW.deb [matching-rknpu2.deb]
set -euo pipefail
export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin
[[ $# == 1 || $# == 2 ]] || exit 2
new=$(realpath -e "$1")
old=${2:+$(realpath -e "$2")}
pkg=armbian-rknpu-orangepi5pro
bsp=armbian-bsp-cli-orangepi5pro-edge
image=linux-image-edge-rockchip64
[[ $(dpkg-deb -f "$new" Package) == "$pkg" ]]
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
root=$work/root
mkdir -p "$root"/{bin,etc,boot,dev,proc/device-tree,var/lib/dpkg}
touch "$root/dev/null" "$root/var/lib/dpkg/status"
dpkg_root=(dpkg --root="$root" --log="$work/dpkg.log")
query=(dpkg-query --admindir="$root/var/lib/dpkg" -W)

# Use native dash and dpkg-query in the private root. Never run ARM code.
for prog in dash dpkg-query find grep tr; do
	bin=$(command -v "$prog")
	cp -L "$bin" "$root/bin/$prog"
	ldd "$bin" | awk '/=> \// { print $3 } /^[[:space:]]*\// { print $1 }' | xargs -r cp -L --parents -t "$root"
done
ln -s dash "$root/bin/sh"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> /depmod.log\n' > "$root/bin/depmod"
chmod +x "$root/bin/depmod"
printf 'ID=debian\nVERSION_CODENAME="trixie"\n' > "$root/etc/os-release"
printf 'rockchip,rk3588s\0xunlong,orangepi-5-pro\0' > "$root/proc/device-tree/compatible"
echo 'user_overlays=existing' > "$root/boot/armbianEnv.txt"
"${dpkg_root[@]}" --add-architecture arm64

dpkg-deb --fsys-tarfile "$new" | tar -xOf - "./usr/share/doc/$pkg/kernel-build" > "$work/build"
version=$(dpkg-deb -f "$new" Version); version=${version%+rknpu*}
k=$(sed -n 's/^Kernel: //p' "$work/build")
origin=$(sed -n 's/^Armbian-Original-Hash: //p' "$work/build")

fixture() {
	local dir=$work/$1-$2
	mkdir -p "$dir/DEBIAN"
	printf 'Package: %s\nVersion: %s\nArchitecture: arm64\nMaintainer: Test <test@example.invalid>\nDescription: fixture\n' "$1" "$2" > "$dir/DEBIAN/control"
	case $1 in
		"$bsp") mkdir -p "$dir/etc"; echo BOARD=orangepi5pro > "$dir/etc/armbian-release" ;;
		"$image") printf 'Armbian-Kernel-Version-Family: %s\nArmbian-Original-Hash: %s\n' "$k" "$origin" >> "$dir/DEBIAN/control" ;;
	esac
	dpkg-deb -b "$dir" "$dir.deb" >/dev/null
}
fixture "$bsp" 1
fixture "$bsp" 2
fixture "$image" "$version"
fixture kmod 1
"${dpkg_root[@]}" -i "$work/$bsp-1.deb" "$work/kmod-1.deb"
batch=("$work/$bsp-2.deb" "$work/$image-$version.deb")
if [[ -n $old ]]; then
	cp -a "$root" "$work/old-root"
	if dpkg --root="$work/old-root" --log="$work/old-dpkg.log" --unpack "${batch[@]}" "$old" > "$work/old.log" 2>&1; then exit 1; fi
	grep -F 'Install on an Orange Pi 5 Pro with Armbian Trixie and the edge BSP.' "$work/old.log"
	[[ $(dpkg-query --admindir="$work/old-root/var/lib/dpkg" -W -f='${Status}' "$bsp") == 'install ok unpacked' ]]
fi
"${dpkg_root[@]}" -i "${batch[@]}" "$new"
[[ $("${query[@]}" -f='${Status}' "$pkg") == 'install ok installed' ]]
[[ $(<"$root/depmod.log") == "-a $k" ]]
[[ $(<"$root/boot/armbianEnv.txt") == 'user_overlays=existing' ]]

"${dpkg_root[@]}" --remove "$pkg"
printf 'xunlong,orangepi-5-pro-plus\0rockchip,rk3588s\0' > "$root/proc/device-tree/compatible"
if "${dpkg_root[@]}" --unpack "$new" > "$work/board.log" 2>&1; then exit 1; fi
grep -F 'Device tree does not identify an Orange Pi 5 Pro.' "$work/board.log"
printf 'xunlong,orangepi-5-pro\0rockchip,rk3588s\0' > "$root/proc/device-tree/compatible"
origin=wrong-build
fixture "$image" "$version"
"${dpkg_root[@]}" --install "$work/$image-$version.deb"
"${dpkg_root[@]}" --unpack "$new"
if "${dpkg_root[@]}" --configure "$pkg" > "$work/image.log" 2>&1; then exit 1; fi
grep -F 'Installed image differs from the RKNN build.' "$work/image.log"
