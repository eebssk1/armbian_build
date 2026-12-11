#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
[[ $# == 2 ]] || { echo "Usage: $0 DEB ORANGEPI5PRO_DTB" >&2; exit 2; }
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
dpkg-deb -x "$1" "$work/pkg"
old=rockchip,rk3588-rknn-core
new=rockchip,rk3588-rknpu-core
fdtget -t s "$2" / compatible | grep -qw xunlong,orangepi-5-pro
fdtoverlay -i "$2" -o "$work/merged" "$work/pkg/boot/overlay-user/orangepi5pro-rknpu.dtbo"
for i in 0 1 2; do
	node=$(fdtget -t s "$2" /__symbols__ "rknn_core_$i")
	[[ $(fdtget -t s "$2" "$node" compatible) == "$old" ]]
	[[ $(fdtget -t s "$work/merged" "$node" compatible) == "$new" ]]
	[[ $(fdtget -t s "$2" "$node" status) == okay ]]
	printf '%s: %s -> %s\n' "$node" "$old" "$new"
done
dtc -q -s -I dtb -O dts "$2" > "$work/base.dts"
dtc -q -s -I dtb -O dts "$work/merged" > "$work/merged.dts"
[[ $(grep -Fc "$old" "$work/base.dts") == 3 ]]
! grep -Fq "$new" "$work/base.dts" || exit 1
sed "s/compatible = \"$old\";/compatible = \"$new\";/" "$work/base.dts" > "$work/expected.dts"
diff -u "$work/expected.dts" "$work/merged.dts"
echo 'Rocket/RKNN: base 3/0, overlay 0/3. All other DT properties match.'
