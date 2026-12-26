#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
shopt -s nullglob
die() { echo "mybuild release: $*" >&2; exit 1; }
debs=${1:?Expected mybuild deb directory}
revision=${2:?Expected release revision}
bsp=armbian-bsp-cli-orangepi5pro-current
dir=$debs/extra/trixie-utils
mapfile -t inputs < "$debs/.mybuild-release-inputs"
(( ${#inputs[@]} == 3 )) || die 'Missing build artifact paths or vendor'
vendor=${inputs[2]:?Missing image vendor}

check_identity() {
	local file=$1 pkg=$2 version=$3 origin identity
	origin=$(dpkg-deb -f "$file" Armbian-Original-Hash)
	[[ -n $origin ]] || die "Missing artifact identifier: $file"
	# shellcheck disable=SC2016 # dpkg-deb expands these fields.
	identity=$(dpkg-deb -W --showformat='${Package}_${Version}_${Architecture}__${Armbian-Original-Hash}.deb' "$file")
	[[ ${file##*/} == "$identity" && $identity == "${pkg}_${version}_arm64__${origin}.deb" ]] || die "Wrong artifact: $file"
}

bsp_files=("$debs/${bsp}_"*.deb)
core_files=("$dir"/base-files_*.deb)
(( ${#bsp_files[@]} == 1 && ${#core_files[@]} == 1 )) || die 'Expected one BSP and one Trixie base-files'
bsp_file=${bsp_files[0]}
core=${core_files[0]}
[[ $bsp_file == "$debs/${inputs[0]}" && $core == "$debs/${inputs[1]}" ]] || die 'Not the artifacts selected for this image'
check_identity "$bsp_file" "$bsp" "$revision"
version=$(dpkg-deb -f "$core" Version)
check_identity "$core" base-files "$version"
[[ $version == "$revision"-?*-trixie ]] || die "Wrong base-files revision or distribution: $version"
[[ $(dpkg-deb -f "$core" Essential) == yes ]] || die 'Expected Essential base-files'
source_pkg=$(dpkg-deb -f "$core" Source)
[[ ${source_pkg%% *} == base-files || -z $source_pkg ]] || die "Wrong base-files source: $source_pkg"

depends=$(dpkg-deb -f "$bsp_file" Depends)
[[ ", $depends, " == *", base-files (>= $revision), "* ]] || die 'Unexpected BSP base-files dependency'
dpkg --compare-versions "$version" ge "$revision" || die 'Unsatisfied BSP dependency'
os=$(dpkg-deb --fsys-tarfile "$core" | tar -xOf - ./etc/os-release)
grep -Fxq 'VERSION_CODENAME=trixie' <<< "$os" || die 'Not Trixie base-files'
grep -Fxq "ARMBIAN_PRETTY_NAME=\"$vendor $revision trixie\"" <<< "$os" || die 'Wrong base-files vendor or revision'
# Unlike the pretty name, dpkg origins come from the hashed package before reversion.
origin=$(dpkg-deb --fsys-tarfile "$core" | tar -xOf - ./etc/dpkg/origins/armbian)
grep -Fxq "Vendor: $vendor" <<< "$origin" || die 'Wrong base-files origin vendor'
grep -Fxq 'Parent: Debian' <<< "$origin" || die 'Wrong base-files origin parent'

# The optional transitional BSP shares the main BSP's revision, architecture and original hash.
transitional=$debs/${inputs[0]/-current_/_}
# Refuse ambiguous inputs, including renamed debs that the Release glob would publish.
for file in "$debs"/*.deb "$dir"/*.deb; do
	[[ $file != "$bsp_file" && $file != "$core" ]] || continue
	if [[ $file == "$transitional" ]]; then
		check_identity "$file" "${bsp%-current}" "$revision"
		[[ $(dpkg-deb -f "$file" Depends) == "$bsp (= $revision)" ]] || die "Wrong transitional BSP dependency: $file"
		continue
	fi
	[[ $file != "$debs"/base-files_*.deb ]] || die "Unexpected top-level base-files: $file"
	pkg=$(dpkg-deb -f "$file" Package)
	name=${file##*/}
	for id in "${name%%_*}" "$pkg"; do
		case $id in
			base-files | armbian-bsp-cli-*) die "Unexpected second package: $file" ;;
			linux-*-edge-rockchip64 | linux-u-boot-orangepi5pro-edge) die "Unexpected edge package: $file" ;;
		esac
	done
done
[[ ! -e $debs/${core##*/} ]] || die 'Core package already staged'
cp -- "$core" "$debs/"
printf 'Paired release assets:\n  %s\n  %s\n' "${bsp_file##*/}" "${core##*/}"
