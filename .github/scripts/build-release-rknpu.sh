#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
shopt -s nullglob
die() { echo "RKNN release: $*" >&2; exit 1; }
debs=${1:?Expected the clean mybuild deb directory}
driver=packages/rknpu-orangepi5pro

old=("$debs"/armbian-rknpu-orangepi5pro_*.deb)
(( ${#old[@]} == 0 )) || die 'Unexpected existing RKNN package'
declare -A input
for kind in image headers dtb; do
	pkg=linux-$kind-edge-rockchip64
	files=("$debs/${pkg}_"*.deb)
	(( ${#files[@]} == 1 )) || die "Expected one $pkg deb, found ${#files[@]}"
	file=${files[0]}
	if [[ $kind == image ]]; then
		version=$(dpkg-deb -f "$file" Version)
		origin=$(dpkg-deb -f "$file" Armbian-Original-Hash)
		[[ -n $origin ]] || die 'Missing final kernel artifact identifier'
	fi
	name=${pkg}_${version}_arm64__${origin}.deb
	# shellcheck disable=SC2016 # dpkg-deb expands the control fields.
	control=$(dpkg-deb -W --showformat='${Package}_${Version}_${Architecture}__${Armbian-Original-Hash}.deb' "$file")
	[[ ${file##*/} == "$name" && $control == "$name" ]] || die "Mismatched $pkg artifact"
	input[$kind]=$file
done

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
release=$(dpkg-deb -f "${input[image]}" Armbian-Kernel-Version-Family)
board="./boot/dtb-$release/rockchip/rk3588s-orangepi-5-pro.dtb"
dpkg-deb --fsys-tarfile "${input[dtb]}" | tar -xOf - "$board" > "$work/board.dtb"

read -r url commit < "$driver/upstream"
[[ $commit =~ ^[0-9a-f]{40}$ ]] || die 'Expected a full driver commit ID'
git init -q --bare "$work/source.git"
git -C "$work/source.git" fetch --no-tags --depth=1 "$url" "$commit"
[[ $(git -C "$work/source.git" rev-parse 'FETCH_HEAD^{commit}') == "$commit" ]] || die 'Driver pin mismatch'
bash "$driver/build-deb.sh" "${input[image]}" "${input[headers]}" "$work/source.git" "$work"
result=("$work"/armbian-rknpu-orangepi5pro_*.deb)
(( ${#result[@]} == 1 )) || die 'Expected one new RKNN deb'
bash "$driver/check-overlay.sh" "${result[0]}" "$work/board.dtb"
mv -- "${result[0]}" "$debs/"
