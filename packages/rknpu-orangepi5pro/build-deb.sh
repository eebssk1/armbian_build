#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
export LC_ALL=C
umask 022
die() { echo "RKNN: $*" >&2; exit 1; }
[[ $# == 3 || $# == 4 ]] || die "Usage: $0 IMAGE.deb HEADERS.deb|KBUILD_DIR PINNED_GIT_DIR [OUTPUT_DIR]"
dir=$(cd "$(dirname "$0")" && pwd)
image=$(realpath -e "$1")
input=$(realpath -e "$2")
repo=$(realpath -e "$3")
read -r url commit < "$dir/upstream"
package=armbian-rknpu-orangepi5pro
revision=rknpu6
dtb_pkg=linux-dtb-current-rockchip64
pkg=$(dpkg-deb -f "$image" Package)
version=$(dpkg-deb -f "$image" Version)
k=$(dpkg-deb -f "$image" Armbian-Kernel-Version-Family)
origin=$(dpkg-deb -f "$image" Armbian-Original-Hash)
[[ $pkg == linux-image-current-rockchip64 && $(dpkg-deb -f "$image" Architecture) == arm64 ]] || die 'Expected the arm64 rockchip64 current image package'
kernel=${k%-current-rockchip64}
[[ $k =~ ^7\.3\.[0-9]+-current-rockchip64$ && $(dpkg-deb -f "$image" Armbian-Kernel-Version) == "$kernel" ]] || die 'Unsupported or missing image kernel release'
dpkg --validate-version "$version"
[[ $origin =~ ^[a-zA-Z0-9.+:~-]+$ ]] || die 'Missing or invalid Armbian build identifier'
if [[ ! -d $input ]]; then
	[[ $(dpkg-deb -f "$input" Package) == linux-headers-current-rockchip64 &&
		$(dpkg-deb -f "$input" Architecture) == arm64 && $(dpkg-deb -f "$input" Version) == "$version" &&
		$(dpkg-deb -f "$input" Armbian-Original-Hash) == "$origin" ]] || die 'Need final image and headers debs from the same Armbian artifact'
	hversion=$(dpkg-deb -f "$input" Armbian-Kernel-Version)
	hrelease=$(dpkg-deb -f "$input" Armbian-Kernel-Version-Family)
	provides=$(dpkg-deb -f "$input" Provides)
	[[ ( -z $hversion || $hversion == "$kernel" ) && ( -z $hrelease || $hrelease == "$k" ) &&
		( -z $provides || ", $provides, " == *", linux-headers (= $kernel), "* ) ]] || die 'Headers release mismatch'
fi
out=${4:-$(dirname "$image")}
mkdir -p "$out"
out=$(realpath "$out")
work=$(mktemp -d "$out/.rknpu-build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
src=$work/driver
root=$work/pkg
doc=$root/usr/share/doc/$package
mkdir -p "$src" "$doc" "$root/DEBIAN" "$root/boot/overlay-user" "$work/image"
dtb="usr/lib/linux-image-$k/rockchip/rk3588s-orangepi-5-pro.dtb"
rock="lib/modules/$k/kernel/drivers/accel/rocket/rocket.ko"
dpkg-deb --fsys-tarfile "$image" | tar -x -C "$work/image" --wildcards "./boot/vmlinuz-$k" "./$dtb" "./$rock*"
shopt -s nullglob
reference=("$work/image/$rock"*)
[[ ${#reference[@]} == 1 ]] || die 'Expected one reference Rocket module in the image'
magic=$(modinfo -F vermagic "${reference[0]}")
[[ ${magic%% *} == "$k" ]] || die 'Image module release mismatch'

if [[ -d $input ]]; then
	tree=$input
	cmp "$tree/arch/arm64/boot/Image" "$work/image/boot/vmlinuz-$k" || die 'Kbuild Image differs from the packaged Image'
else
	dpkg-deb -x "$input" "$work/headers"
	tree=$work/headers/usr/src/linux-headers-$k
fi
conf=$tree/include/config/auto.conf
[[ -s $tree/.config && -s $tree/Module.symvers && -s $conf && $(<"$tree/include/config/kernel.release") == "$k" ]] || die 'Missing config, exports or matching Kbuild release'
grep -Fxq "#define UTS_RELEASE \"$k\"" "$tree/include/generated/utsrelease.h" || die 'Generated release mismatch'
for option in ARM64=y MODULES=y DRM_ACCEL_ROCKET=m; do
	grep -Fxq "CONFIG_$option" "$conf" || die "Need CONFIG_$option"
done
if grep -Eq '^CONFIG_MODULE_SIG_(FORCE|ALL)=y$' "$conf"; then die 'This builder does not provision module signing keys'; fi
ksrc=$tree
[[ ! -d $tree/source ]] || ksrc=$tree/source
if grep -Fxq CONFIG_IKCONFIG=y "$conf"; then
	"$ksrc/scripts/extract-ikconfig" "$work/image/boot/vmlinuz-$k" > "$work/image.config"
	cmp "$work/image.config" "$tree/.config" || die 'Kernel config differs from the image'
fi
unset MAKEFLAGS KBUILD_OUTPUT KBUILD_EXTMOD_OUTPUT KBUILD_EXTRA_SYMBOLS KBUILD_MODPOST_WARN
args=(-C "$tree" ARCH=arm64 LOCALVERSION=-current-rockchip64)
[[ -z ${PAHOLE:-} ]] || args+=("PAHOLE=$PAHOLE")
if grep -Fxq CONFIG_CC_IS_CLANG=y "$conf"; then
	cc=clang; args+=(LLVM=1 CC=clang)
	expected="Clang $(sed -n 's/^CONFIG_CLANG_VERSION=//p' "$conf")"
else
	cc=${CROSS_COMPILE-aarch64-linux-gnu-}gcc; args+=(LLVM= "CROSS_COMPILE=${CROSS_COMPILE-aarch64-linux-gnu-}" "CC=$cc")
	expected="GCC $(sed -n 's/^CONFIG_GCC_VERSION=//p' "$conf")"
fi
[[ $("$ksrc/scripts/cc-version.sh" "$cc") == "$expected" ]] || die "Need the kernel compiler: $expected"
if [[ ! -d $input ]]; then
	# Build host tools, not the header deb's native arm64 postinst.
	sidecar=$tree/include/generated/.armbian-build.tar.gz
	[[ -s $sidecar ]] || die 'Missing Armbian build-time config sidecar'
	make "${args[@]}" olddefconfig scripts
	make "${args[@]}" M=scripts/mod
	tar -C "$tree" -xzf "$sidecar"
	[[ $(<"$tree/include/config/kernel.release") == "$k" ]] || die 'Restored config release mismatch'
	grep -Fxq "#define UTS_RELEASE \"$k\"" "$tree/include/generated/utsrelease.h" || die 'Restored UTS release mismatch'
fi
git -C "$repo" archive "$commit" LICENSE src | tar -x -C "$src"
patch --batch --fuzz=0 --no-backup-if-mismatch -s -d "$src" -p1 < "$dir/exclusive-of.patch"
patch --batch --fuzz=0 --no-backup-if-mismatch -s -d "$src" -p1 < "$dir/devfreq-busy.patch"
patch --batch --fuzz=0 --no-backup-if-mismatch -s -d "$src" -p1 < "$dir/devfreq-ondemand.patch"
git -C "$repo" show "$commit:Makefile" | sed '/^SRC :=/,$d' > "$src/Kbuild"
SOURCE_DATE_EPOCH=$(git -C "$repo" show -s --format=%ct "$commit"); export SOURCE_DATE_EPOCH
tar -C "$src" --sort=name --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 -czf "$doc/driver-source.tar.gz" LICENSE Kbuild src
args+=("M=$src" KBUILD_MODPOST_WARN= KBUILD_EXTRA_SYMBOLS=)
make "${args[@]}" modules
ko=$src/rknpu.ko
readelf -h "$ko" | grep -Eq 'Machine:[[:space:]]+AArch64$' || die 'Wrong module architecture'
[[ $(modinfo -F vermagic "$ko") == "$magic" ]] || die 'Module vermagic differs from Rocket'
make "${args[@]}" "INSTALL_MOD_PATH=$root" INSTALL_MOD_DIR=updates/rknpu INSTALL_MOD_STRIP=1 DEPMOD=true modules_install
installed=("$root/lib/modules/$k/updates/rknpu/rknpu.ko"*)
[[ ${#installed[@]} == 1 && $(modinfo -F vermagic "${installed[0]}") == "$magic" ]] || die 'Invalid staged module'
dtc -@ -I dts -O dtb -o "$root/boot/overlay-user/orangepi5pro-rknpu.dtbo" "$dir/orangepi5pro-rknpu.dtso"
install -m 0644 "$dir/README.md" "$src/LICENSE" "$doc/"
printf 'Upstream: %s\nCommit: %s\nCopyright: Rockchip Electronics Co., Ltd. and contributors\nLicense: GPL-2.0 (see LICENSE)\n' "$url" "$commit" > "$doc/copyright"
printf 'Image: %s (= %s)\nKernel: %s\nArmbian-Original-Hash: %s\nCompiler: %s\n' "$pkg" "$version" "$k" "$origin" "$expected" > "$doc/kernel-build"
cat > "$root/DEBIAN/control" <<-EOF
	Package: $package
	Version: $version+$revision
	Architecture: arm64
	Section: kernel
	Priority: optional
	Maintainer: Armbian Developers <info@armbian.com>
	Homepage: $url
	Depends: $pkg (= $version), $dtb_pkg (= $version), kmod
	Conflicts: armbian-rknpu-dkms
	Description: Prebuilt optional RKNN driver for Orange Pi 5 Pro
	 Select RKNN explicitly with a boot overlay. Installation keeps the boot configuration unchanged.
EOF
sed "s/@KERNEL_RELEASE@/$k/g" "$dir/preinst" > "$root/DEBIAN/preinst"
cat > "$root/DEBIAN/postinst" <<-EOF
	#!/bin/sh
	set -e
	[ "\$1" = configure ] || exit 0
	fields='\${Package} \${Architecture} \${Version} \${Armbian-Kernel-Version} \${Armbian-Kernel-Version-Family} \${Armbian-Original-Hash}'
	if [ "\$(dpkg-query -W -f="\$fields" '$pkg')" != '$pkg arm64 $version $kernel $k $origin' ]; then
		echo 'Installed image differs from the RKNN build. Install matching packages.' >&2
		exit 1
	fi
	fields='\${Status}:\${Package} \${Architecture} \${Version} \${Armbian-Original-Hash}'
	dtb=\$(dpkg-query -W -f="\$fields" '$dtb_pkg') || dtb=
	if [ "\${dtb#*:}" != '$dtb_pkg arm64 $version $origin' ] ||
		! printf '%s\n' "\${dtb%%:*}" | grep -Eq '^(install|hold) ok (installed|triggers-awaited|triggers-pending)$'; then
		echo 'Installed DTB differs from the RKNN build. Install matching packages.' >&2
		exit 1
	fi
	depmod -a '$k'
EOF
cat > "$root/DEBIAN/postrm" <<-EOF
	#!/bin/sh
	set -e
	case "\$1" in remove|disappear)
		[ ! -f '/lib/modules/$k/modules.builtin' ] || depmod -a '$k' ;;
		*) exit 0 ;;
	esac
EOF
for script in postinst postrm; do
	cat >> "$root/DEBIAN/$script" <<-'EOF'
		# dpkg removes obsolete files after old-postrm upgrade. Repair only stale RKNN indices.
		for tree in /lib/modules/7.3.*-current-rockchip64; do
			printf '%s\n' "${tree##*/}" | grep -Eq '^7\.3\.[0-9]+-current-rockchip64$' || continue
			[ -f "$tree/modules.builtin" ] && [ -f "$tree/modules.dep" ] || continue
			for module in "$tree"/updates/rknpu/rknpu.ko*; do
				[ ! -e "$module" ] || continue 2
			done
			grep -Eq '^updates/rknpu/rknpu\.ko(\.(xz|zst|gz))?:' "$tree/modules.dep" || continue
			depmod -a "${tree##*/}"
		done
	EOF
done
chmod 0755 "$root/DEBIAN/preinst" "$root/DEBIAN/postinst" "$root/DEBIAN/postrm"
deb=${package}_${version#*:}+${revision}_arm64__${origin}.deb
dpkg-deb --root-owner-group --build "$root" "$work/$deb"
bash "$dir/check-overlay.sh" "$work/$deb" "$work/image/$dtb"
mv -f -- "$work/$deb" "$out/$deb"
printf '%s\n' "$out/$deb"
