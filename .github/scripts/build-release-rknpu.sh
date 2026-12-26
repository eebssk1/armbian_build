#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
export LC_ALL=C
shopt -s nullglob
die() { echo "RKNN release: $*" >&2; exit 1; }
debs=${1:?Expected the clean mybuild deb directory}
driver=packages/rknpu-orangepi5pro

declare -A input
for file in "$debs"/*.deb; do
	name=${file##*/}
	pkg=$(dpkg-deb -f "$file" Package)
	# The workflow publishes every top-level deb, including renamed duplicates.
	for id in "${name%%_*}" "$pkg"; do
		case $id in
			armbian-rknpu-*) die "Unexpected existing RKNN package: $file" ;;
			linux-image-*|linux-headers-*|linux-dtb-*)
				[[ ${name%%_*} == "$pkg" && $pkg =~ ^linux-(image|headers|dtb)-current-rockchip64$ ]] || die "Unexpected kernel package: $file"
				kind=${BASH_REMATCH[1]}
				[[ ! -v input[$kind] ]] || die "Duplicate $pkg"
				input[$kind]=$file
				break ;;
		esac
	done
done

for kind in image headers dtb; do
	pkg=linux-$kind-current-rockchip64
	file=${input[$kind]:-}
	[[ -n $file ]] || die "Missing $pkg"
	kernel=$(dpkg-deb -f "$file" Armbian-Kernel-Version)
	family=$(dpkg-deb -f "$file" Armbian-Kernel-Version-Family)
	if [[ $kind == image ]]; then
		version=$(dpkg-deb -f "$file" Version)
		origin=$(dpkg-deb -f "$file" Armbian-Original-Hash)
		[[ $origin =~ ^[a-zA-Z0-9.+:~-]+$ ]] || die 'Missing or invalid final kernel artifact identifier'
		dpkg --validate-version "$version"
		release=$family
		[[ $kernel =~ ^7\.3\.[0-9]+$ && $release == "$kernel-current-rockchip64" ]] || die 'Unsupported image kernel release'
	else
		# Native headers and DTBs carry the release in their payload paths.
		[[ ( -z $kernel || $kernel == "${release%-current-rockchip64}" ) &&
			( -z $family || $family == "$release" ) ]] || die "Mismatched $pkg release"
	fi
	name=${pkg}_${version}_arm64__${origin}.deb
	# shellcheck disable=SC2016 # dpkg-deb expands the control fields.
	control=$(dpkg-deb -W --showformat='${Package}_${Version}_${Architecture}__${Armbian-Original-Hash}.deb' "$file")
	[[ ${file##*/} == "$name" && $control == "$name" ]] || die "Mismatched $pkg artifact"
done

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
board="./boot/dtb-$release/rockchip/rk3588s-orangepi-5-pro.dtb"
dpkg-deb --fsys-tarfile "${input[dtb]}" | tar -xOf - "$board" > "$work/board.dtb"
[[ -s $work/board.dtb ]] || die 'Missing board DTB'

read -r url commit < "$driver/upstream"
[[ $commit =~ ^[0-9a-f]{40}$ ]] || die 'Expected a full driver commit ID'
git init -q --bare "$work/source.git"
git -C "$work/source.git" fetch --no-tags --depth=1 "$url" "$commit"
[[ $(git -C "$work/source.git" rev-parse 'FETCH_HEAD^{commit}') == "$commit" ]] || die 'Driver pin mismatch'
bash "$driver/build-deb.sh" "${input[image]}" "${input[headers]}" "$work/source.git" "$work"
results=("$work"/armbian-rknpu-orangepi5pro_*.deb)
(( ${#results[@]} == 1 )) || die 'Expected one new RKNN deb'
result=${results[0]}
[[ ${result##*/} == "armbian-rknpu-orangepi5pro_${version#*:}+rknpu6_arm64__${origin}.deb" ]] || die 'Unexpected RKNN filename'
# shellcheck disable=SC2016 # dpkg-deb expands the control fields.
control=$(dpkg-deb -W --showformat='${Package}_${Version}_${Architecture}:${Depends}' "$result")
depends="linux-image-current-rockchip64 (= $version), linux-dtb-current-rockchip64 (= $version), kmod"
[[ $control == "armbian-rknpu-orangepi5pro_${version}+rknpu6_arm64:$depends" ]] || die 'Mismatched RKNN package'
bash "$driver/check-overlay.sh" "$result" "$work/board.dtb"
mv -- "$result" "$debs/"
