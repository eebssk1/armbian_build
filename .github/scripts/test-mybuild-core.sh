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
