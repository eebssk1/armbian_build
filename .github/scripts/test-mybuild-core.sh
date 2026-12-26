#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Run against the deb directory from one mybuild release build. No root or network needed.
set -euo pipefail
input=${1:?Expected mybuild deb directory}
mapfile -t paths < "$input/.mybuild-release-inputs"
revision=$(dpkg-deb -f "$input/${paths[0]}" Version)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
core=$work/extra/trixie-utils/${paths[1]##*/}
mkdir -p "${core%/*}"
cp -- "$input/${paths[0]}" "$input/.mybuild-release-inputs" "$work/"
stage() { bash "${BASH_SOURCE[0]%/*}/stage-mybuild-core.sh" "$work" "$revision"; }
reject() {
	if stage > "$work/log" 2>&1; then echo "Unexpected success: $1" >&2; exit 1; fi
	grep -F -- "$1" "$work/log"
	[[ ! -e $work/${core##*/} ]]
}

reject 'Expected one BSP and one Trixie base-files'
cp -- "$input/${paths[1]}" "$core"
stage
cmp -- "$core" "$work/${core##*/}"
rm -- "$work/${core##*/}"
cp -- "$core" "$work/renamed.deb"
reject 'Unexpected second package'
rm -- "$work/renamed.deb"
sed -i '2s/__/_old__/' "$work/.mybuild-release-inputs"
reject 'Not the artifacts selected for this image'
cp -- "$input/.mybuild-release-inputs" "$work/"

# Change only the BSP control data. No board payload or maintainer scripts needed.
bsp=$work/${paths[0]}
mkdir -p "$work/bsp/DEBIAN"
dpkg-deb -f "$bsp" > "$work/bsp-control"
rewrite_bsp() {
	sed "$1" "$work/bsp-control" > "$work/bsp/DEBIAN/control"
	dpkg-deb -b --root-owner-group "$work/bsp" "$2" > /dev/null
}
rewrite_bsp 's/^Package:.*/Package: armbian-bsp-cli-orangepi5pro-edge/' "$work/renamed.deb"
reject 'Unexpected second package'
mv -- "$work/renamed.deb" "$bsp"
reject 'Wrong artifact'
rewrite_bsp 's/^Depends:.*/Depends: base-files (>= 1)/' "$bsp"
reject 'Unexpected BSP base-files dependency'
cp -- "$input/${paths[0]}" "$bsp"
rewrite_bsp 's/^Package:.*/Package: linux-image-edge-rockchip64/' "$work/renamed.deb"
reject 'Unexpected edge package'
rm -- "$work/renamed.deb"

pkg=armbian-bsp-cli-orangepi5pro
origin=$(dpkg-deb -f "$bsp" Armbian-Original-Hash)
transitional=$work/${pkg}_${revision}_arm64__${origin}.deb
if [[ -f $input/${transitional##*/} ]]; then
	cp -- "$input/${transitional##*/}" "$transitional"
else
	{
		echo "Package: $pkg"
		dpkg-deb -f "$bsp" Version Architecture Maintainer Armbian-Original-Hash
		echo 'Section: oldlibs'
		echo 'Description: Transitional BSP fixture'
		echo "Depends: $pkg-current (= $revision)"
	} > "$work/bsp-control"
	rewrite_bsp '' "$transitional"
fi
stage
cmp -- "$core" "$work/${core##*/}"
rm -- "$work/${core##*/}"
dpkg-deb -f "$transitional" > "$work/bsp-control"
cp -- "$transitional" "${core%/*}/"
reject 'Unexpected second package'
rm -- "${core%/*}/${transitional##*/}"
mv -- "$transitional" "$work/renamed.deb"
reject 'Unexpected second package'
rm -- "$work/renamed.deb"
other=$work/${pkg}_${revision}_arm64__other.deb
rewrite_bsp 's/^Armbian-Original-Hash:.*/Armbian-Original-Hash: other/' "$other"
reject 'Unexpected second package'
rm -- "$other"
rewrite_bsp '/^Armbian-Original-Hash:/d' "$transitional"
reject 'Missing artifact identifier'
for edit in 's/^Architecture:.*/Architecture: all/' 's/^Version:.*/Version: 1/' \
	's/^Package:.*/Package: armbian-bsp-cli-orangepi5pro-edge/' 's/^Armbian-Original-Hash:.*/Armbian-Original-Hash: other/'; do
	rewrite_bsp "$edit" "$transitional"
	reject 'Wrong artifact'
done
for dep in "$pkg-edge (= $revision)" "$pkg-current (>= $revision)" "$pkg-current (= 1)"; do
	rewrite_bsp "s/^Depends:.*/Depends: $dep/" "$transitional"
	reject 'Wrong transitional BSP dependency'
done
rm -- "$transitional"

dpkg-deb -R "$core" "$work/pkg"
control=$work/pkg/DEBIAN/control
cp -- "$control" "$work/control"
for edit in 's/^Architecture:.*/Architecture: amd64/' 's/^Version:.*/Version: 1/' \
	's/^Package:.*/Package: other/' 's/^Armbian-Original-Hash:.*/Armbian-Original-Hash: other/'; do
	sed "$edit" "$work/control" > "$control"
	dpkg-deb -b --root-owner-group "$work/pkg" "$core" > /dev/null
	reject 'Wrong artifact'
done
sed '/^Source:/d; /^Package:/a Source: unrelated' "$work/control" > "$control"
dpkg-deb -b --root-owner-group "$work/pkg" "$core" > /dev/null
reject 'Wrong base-files source'
cp -- "$work/control" "$control"
sed -i 's/^Vendor:.*/Vendor: other/' "$work/pkg/etc/dpkg/origins/armbian"
dpkg-deb -b --root-owner-group "$work/pkg" "$core" > /dev/null
reject 'Wrong base-files origin'
sed -i 's/^ARMBIAN_PRETTY_NAME=.*/ARMBIAN_PRETTY_NAME="other"/' "$work/pkg/etc/os-release"
dpkg-deb -b --root-owner-group "$work/pkg" "$core" > /dev/null
reject 'Wrong base-files vendor or revision'
sed -i 's/^VERSION_CODENAME=.*/VERSION_CODENAME=bookworm/' "$work/pkg/etc/os-release"
dpkg-deb -b --root-owner-group "$work/pkg" "$core" > /dev/null
reject 'Not Trixie base-files'
echo 'PASS: mybuild core release selection'
