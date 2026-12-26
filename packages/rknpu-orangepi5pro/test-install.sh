#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Run with: unshare -Ur bash test-install.sh CURRENT.deb
set -euo pipefail
export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin
[[ $# == 1 ]] || exit 2
new=$(realpath -e "$1")
pkg=armbian-rknpu-orangepi5pro
bsp=armbian-bsp-cli-orangepi5pro-current
image=linux-image-current-rockchip64
dtb=linux-dtb-current-rockchip64
revision=$(dpkg-deb -f "$new" Version)
version=${revision%+rknpu6}
[[ $(dpkg-deb -f "$new" Package) == "$pkg" && $(dpkg-deb -f "$new" Architecture) == arm64 &&
	$revision == "$version+rknpu6" && $(dpkg-deb -f "$new" Depends) == "$image (= $version), $dtb (= $version), kmod" ]] ||
	{ echo 'Expected the current arm64 rknpu6 package' >&2; exit 1; }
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
k=$(sed -n 's/^Kernel: //p' "$work/build")
origin=$(sed -n 's/^Armbian-Original-Hash: //p' "$work/build")
[[ $k =~ ^7\.3\.[0-9]+-current-rockchip64$ && -n $origin ]]
grep -Fxq "Image: $image (= $version)" "$work/build"
dpkg-deb -e "$new" "$root/test"

fixture() {
	local dir=$work/$1-$2
	mkdir -p "$dir/DEBIAN"
	printf 'Package: %s\nVersion: %s\nArchitecture: arm64\nMaintainer: Test <test@example.invalid>\nDescription: fixture\n' "$1" "$2" > "$dir/DEBIAN/control"
	case $1 in
		"$bsp") mkdir -p "$dir/etc"; echo BOARD=orangepi5pro > "$dir/etc/armbian-release" ;;
		"$image") printf 'Armbian-Kernel-Version: %s\nArmbian-Kernel-Version-Family: %s\nArmbian-Original-Hash: %s\n' "${k%-current-rockchip64}" "$k" "$origin" >> "$dir/DEBIAN/control" ;;
		"$dtb") echo "Armbian-Original-Hash: $origin" >> "$dir/DEBIAN/control" ;;
	esac
	dpkg-deb -b "$dir" "$dir.deb" >/dev/null
}
fixture "$bsp" 1
fixture "$bsp" 2
fixture "$image" "$version"
fixture "$dtb" "$version"
fixture kmod 1
"${dpkg_root[@]}" -i "$work/$bsp-1.deb" "$work/kmod-1.deb"
batch=("$work/$bsp-2.deb" "$work/$image-$version.deb")

# Exercise the packaged guard against a private status database.
guard() { chroot "$root" /test/preinst "$@"; }
reject() {
	local message=$1; shift
	if guard "$@" > "$work/guard.log" 2>&1; then echo "Unexpected success: $message" >&2; exit 1; fi
	grep -F -- "$message" "$work/guard.log"
}
db=$root/var/lib/dpkg/status
cp "$db" "$work/installed"
for want in install hold; do
	for state in installed unpacked triggers-awaited triggers-pending; do
		extra=
		case $state in
			triggers-awaited) extra='\nTriggers-Awaited: kmod:arm64' ;;
			triggers-pending) extra='\nTriggers-Pending: test-rknpu' ;;
		esac
		sed "/^Package: $bsp\$/,/^\$/s/^Status:.*/Status: $want ok $state$extra/" "$work/installed" > "$db"
		guard install
	done
done
for status in 'install reinstreq installed' 'install ok half-configured' 'install ok half-installed' 'deinstall ok config-files'; do
	sed "/^Package: $bsp\$/,/^\$/s/^Status:.*/Status: $status/" "$work/installed" > "$db"
	reject 'Expected a healthy' install
done
sed "/^Package: $bsp\$/,/^\$/s/^Architecture:.*/Architecture: amd64/" "$work/installed" > "$db"
reject 'Expected a healthy' install
sed "s/^Package: $bsp\$/Package: armbian-bsp-cli-orangepi5pro-edge/" "$work/installed" > "$db"
reject 'Expected a healthy' install
for legacy in armbian-bsp-cli-orangepi5pro-edge linux-u-boot-orangepi5pro-edge \
	linux-{image,headers,dtb}-edge-rockchip64 armbian-rknpu-dkms; do
	cp "$work/installed" "$db"
	printf '\nPackage: %s\nStatus: install ok installed\nArchitecture: arm64\nVersion: 1\nMaintainer: Test <test@example.invalid>\nDescription: legacy\n\n' "$legacy" >> "$db"
	reject "Unexpected legacy package: $legacy" install
done
cp "$work/installed" "$db"
for old in rknpu2 rknpu4 rknpu5; do reject 'Do not upgrade' upgrade "$version+$old" "$revision"; done
echo VERSION_CODENAME=bookworm > "$root/etc/os-release"
reject 'Expected Trixie' install
echo VERSION_CODENAME=trixie > "$root/etc/os-release"
echo BOARD=orangepi5 > "$root/etc/armbian-release"
reject 'Expected BOARD=' install
echo BOARD=orangepi5pro > "$root/etc/armbian-release"
mkdir -p "$root/var/lib/dkms/rknpu" "$root/boot/overlay-user" "$root/lib/modules/$k"
reject 'Unexpected DKMS files' install
rmdir "$root/var/lib/dkms/rknpu"
overlay=/boot/overlay-user/orangepi5pro-rknpu.dtbo
for file in "$overlay" "/lib/modules/$k/rknpu.ko.zst"; do
	touch "$root$file"
	reject "unmanaged file: $file" install
	rm "$root$file"
done
# A foreign-architecture dpkg-query adds :arm64. Simulate only the native ownership reply.
mv "$root/bin/dpkg-query" "$root/bin/query"
printf '%s\n' '#!/bin/sh' '[ "$1" = -S ] || exec /bin/query "$@"' 'echo "$owner: $2"' > "$root/bin/dpkg-query"
chmod +x "$root/bin/dpkg-query"
touch "$root$overlay"
owner=armbian-rknpu-dkms reject "unmanaged file: $overlay" install
owner=$pkg guard upgrade "$revision" "$revision"
rm "$root$overlay"
ln -s missing "$root$overlay"
owner=$pkg reject "unmanaged file: $overlay" install
rm "$root$overlay"
mv "$root/bin/query" "$root/bin/dpkg-query"

# The BSP can be unpacked. The DTB need not be present until configuration.
"${dpkg_root[@]}" --unpack "${batch[@]}" "$new" "$work/$dtb-$version.deb"
[[ $("${query[@]}" -f='${Status}' "$bsp") == 'install ok unpacked' ]]
"${dpkg_root[@]}" --configure -a
[[ $("${query[@]}" -f='${Status}' "$pkg") == 'install ok installed' ]]
[[ $(<"$root/depmod.log") == "-a $k" ]]
[[ $(<"$root/boot/armbianEnv.txt") == 'user_overlays=existing' ]]

cp "$db" "$work/configured"
reject_postinst() {
	if chroot "$root" /test/postinst configure > "$work/mismatch.log" 2>&1; then exit 1; fi
	grep -F "Installed $1 differs from the RKNN build." "$work/mismatch.log"
}
for field in Version Armbian-Kernel-Version Armbian-Kernel-Version-Family; do
	sed "/^Package: $image\$/,/^\$/s/^$field:.*/$field: 1.2.3/" "$work/configured" > "$db"
	reject_postinst image
done
sed "/^Package: $dtb\$/,/^\$/d" "$work/configured" > "$db"
reject_postinst DTB
for edit in 's/^Architecture:.*/Architecture: amd64/' 's/^Version:.*/Version: 1.2.3/' \
	'/^Armbian-Original-Hash:/d' 's/^Armbian-Original-Hash:.*/Armbian-Original-Hash: wrong-build/' \
	's/^Status:.*/Status: install ok unpacked/' 's/^Status:.*/Status: install reinstreq installed/'; do
	sed "/^Package: $dtb\$/,/^\$/{ $edit; }" "$work/configured" > "$db"
	reject_postinst DTB
done
cp "$work/configured" "$db"

"${dpkg_root[@]}" --remove "$pkg"
[[ $(<"$root/boot/armbianEnv.txt") == 'user_overlays=existing' ]]
printf 'xunlong,orangepi-5-pro-plus\0rockchip,rk3588s\0' > "$root/proc/device-tree/compatible"
if "${dpkg_root[@]}" --unpack "$new" > "$work/board.log" 2>&1; then exit 1; fi
grep -F 'Device tree does not identify an Orange Pi 5 Pro.' "$work/board.log"
printf 'xunlong,orangepi-5-pro\0rockchip,rk3588s\0' > "$root/proc/device-tree/compatible"

# dpkg blocks missing or wrong versions before postinst. Only postinst can detect a different build.
reject_configure() {
	if "${dpkg_root[@]}" --configure "$pkg:arm64" > "$work/configure.log" 2>&1; then exit 1; fi
	grep -F "$1" "$work/configure.log"
	[[ $("${query[@]}" -f='${Status}' "$pkg:arm64") == "install ok $2" ]]
}
"${dpkg_root[@]}" --remove "$dtb:arm64"
"${dpkg_root[@]}" --unpack "$new"
reject_configure "depends on $dtb" unpacked
fixture "$dtb" "$version~other"
"${dpkg_root[@]}" --install "$work/$dtb-$version~other.deb"
reject_configure "depends on $dtb" unpacked
origin=wrong-build fixture "$dtb" "$version"
"${dpkg_root[@]}" --install "$work/$dtb-$version.deb"
reject_configure 'Installed DTB differs from the RKNN build.' half-configured
fixture "$dtb" "$version"
origin=wrong-build fixture "$image" "$version"
"${dpkg_root[@]}" --install "$work/$dtb-$version.deb" "$work/$image-$version.deb"
reject_configure 'Installed image differs from the RKNN build.' half-configured
[[ $(<"$root/depmod.log") == "-a $k" ]]
