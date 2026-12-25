# Optional binary RKNN driver for Orange Pi 5 Pro

Install the prebuilt arm64 deb without DKMS, headers, a compiler, or source downloads.
Use Trixie, the Orange Pi 5 Pro edge BSP, rockchip64 edge 7.3 and the standard Rockchip boot script.
Rocket remains the default. Installing the deb does not select RKNN.

## Download from a CI release

The **own build** workflow builds RKNN after the image. Both image modes publish Debian packages as individual release assets.
Download `linux-image-edge-rockchip64`, `linux-dtb-edge-rockchip64` and `armbian-rknpu-orangepi5pro` debs with the same suffix after `arm64__`.
Get all three from the same release. Skip the headers on the board. Only the private disk image requires a password.

## Build locally after the kernel

Use an existing kernel build or request the kernel artifact only:

```sh
./compile.sh kernel BOARD=orangepi5pro BRANCH=edge RELEASE=trixie KERNEL_CONFIGURE=no
```

Keep your normal kernel configuration and toolchain. Do not enable the retired `rknpu-orangepi5pro` image extension.
The standalone kernel command builds or retrieves Armbian debs. Run the following steps locally to add RKNN.

Fetch the pinned driver once, or reuse a Git repository containing that commit:

```sh
d=packages/rknpu-orangepi5pro
repo=.tmp/rknpu/source
read -r url commit < "$d/upstream"
git init -q "$repo"
git -C "$repo" fetch --no-tags --depth=1 "$url" "$commit"
```

Use Bash. With one final kernel build in the normal output directory, run:

```bash
set -e
images=(output/debs/linux-image-edge-rockchip64_*_arm64__*.deb)
[[ ${#images[@]} == 1 && -f ${images[0]} ]]
image=${images[0]}
headers=${image/linux-image-edge-rockchip64_/linux-headers-edge-rockchip64_}
bash "$d/build-deb.sh" "$image" "$headers" "$repo"
```

For multiple builds or custom storage, set `image` and `headers` to two exact paths from one artifact instead.
The last command is the entire post-build step. It works with cached final debs, without a kernel checkout.
Find the printed `armbian-rknpu-orangepi5pro_…_arm64__….deb` beside the image. An optional fourth argument selects another output directory.
No matching inputs means no new deb. Do not use an old RKNN output after a failed build.

The builder reads `Package`, `Architecture`, `Version`, and both Armbian kernel release fields from the **image control**.
It rejects headers with a different package name, architecture, Debian version, or `Armbian-Original-Hash`.
It prepares host Kbuild tools in a temporary directory and restores the Armbian configuration sidecar.
With embedded kernel config, it compares the extracted config byte-for-byte. It checks exports and both generated release records.
It compares full vermagic against the packaged Rocket module. It tests the packaged overlay against the image's board DTB.

Alternatively, replace `"$headers"` with the prepared Kbuild directory **from that image build**.
Keep the patched source reachable for separate output trees. Keep the config, generated headers, host tools, `Module.symvers` and arm64 `Image`.
This path requires a byte-identical uncompressed `Image`. Keep `vmlinux` for module BTF. Headers alone normally omit optional module BTF.
Do not substitute host headers or run `modules_prepare` to manufacture an export table.
These checks catch common mistakes. They do not authenticate the inputs or prove all files survived an inconsistent manual rebuild.

Use the same kernel compiler and kernel-specific compiler flags. Set `KCFLAGS` when your build needs extra flags.
For Clang, provide matching `clang`, `ld.lld` and LLVM binutils in `PATH`.
For GCC, use matching `aarch64-linux-gnu-` tools, or set `CROSS_COMPILE` to the original prefix.
Also provide the kernel's host build dependencies, Bash, Git, tar, patch, dpkg, kmod, binutils and device-tree-compiler.
Kbuild strips the module and applies its configured module compression. The builder refuses forced signing and automatic signing.
Do not use an unsigned build when the deployed system requires trusted signatures.

## Install and select the driver

Use trusted, local debs. Keep the existing kernel, DTB and corresponding driver debs for rollback.
If migrating from `armbian-rknpu-dkms`, first remove only `orangepi5pro-rknpu` from `user_overlays` and reboot to Rocket.
Then remove the old DKMS package. The packages conflict. Do not install another vendor module named `rknpu`.

On the board, put one matching image, DTB and RKNN deb in an otherwise empty directory.
With the normal kernel dependencies and `kmod` installed, run as root:

```sh
dpkg -i ./linux-image-edge-rockchip64_*.deb ./linux-dtb-edge-rockchip64_*.deb ./armbian-rknpu-orangepi5pro_*.deb
k=$(dpkg-query -W -f='${Armbian-Kernel-Version-Family}' linux-image-edge-rockchip64)
modinfo -k "$k" -F vermagic rknpu
modinfo -k "$k" -F alias rknpu
```

If that exact kernel and DTB are already installed, install only the RKNN deb.
The driver package depends on the exact image **package and Debian version**, plus `kmod`.
Configuration checks the installed image's release and original artifact identifier. It runs `depmod` for that release, not the running kernel.
You can stage the next kernel on the supported board before rebooting. Do not install in a generic image chroot.

### Recover an interrupted BSP upgrade

Revision `rknpu2` rejects an unpacked edge BSP. Revision `rknpu3` also accepts that state during a combined upgrade.
The driver never requests a different BSP. It checks the board's device tree, BSP board marker, and OS codename.

Keep the system running. Inspect the current system before changing any packages:

```sh
dpkg --audit
dpkg-query -W -f='${binary:Package}\t${Status}\t${Version}\n' base-files armbian-bsp-cli-orangepi5pro-edge \
    linux-image-edge-rockchip64 linux-dtb-edge-rockchip64 linux-u-boot-orangepi5pro-edge armbian-rknpu-orangepi5pro
dpkg-query -W -f='${Depends}\n' armbian-bsp-cli-orangepi5pro-edge
dpkg-query -W -f='${Armbian-Kernel-Version-Family}\n${Armbian-Original-Hash}\n' linux-image-edge-rockchip64
grep '^VERSION_CODENAME=' /etc/os-release
grep '^BOARD=' /etc/armbian-release
tr '\000' '\n' < /proc/device-tree/compatible
```

1. Expect Trixie, `BOARD=orangepi5pro`, and a separate `xunlong,orangepi-5-pro` entry.
2. Compare the BSP dependencies against its **original** release deb with `dpkg-deb -f ORIGINAL.deb Depends`.
   A repacked BSP can hide an unmet dependency. Keep both copies. Use the original BSP with its matching dependencies.
3. Simulate the repair with `apt-get -s --no-remove --fix-broken install`, including any required trusted local debs in the command.
   For a same-version replacement, add `--reinstall` and check that apt selects the original local BSP.
   Stop for missing dependencies, removals, unexpected replacements, or downgrades. Never force the transaction.
4. Complete the reviewed transaction without RKNN. If all dependencies already match, configure pending packages with `dpkg --configure -a`.
   Check `dpkg --audit` and verify the BSP, image, DTB and bootloader configured successfully. Do not reboot before verification.
5. Install only the matching RKNN deb. Even `rknpu2` can install separately once the correct BSP reports `installed`.
   Its board, OS, file ownership, exact image dependency, kernel release, and build identifier checks must all pass.

### Select RKNN explicitly

The package owns its module under `/lib/modules/<release>/updates/rknpu/` and `/boot/overlay-user/orangepi5pro-rknpu.dtbo`.
No script edits `/boot/armbianEnv.txt`, blacklists Rocket, loads a module, unbinds a device, or reboots.
To select RKNN, append `orangepi5pro-rknpu` to the existing space-separated `user_overlays` value in `/boot/armbianEnv.txt`.
If absent, add `user_overlays=orangepi5pro-rknpu`. Keep one key and preserve all other overlays. Reboot.

```sh
for addr in fdab0000 fdac0000 fdad0000; do
    readlink "/sys/bus/platform/devices/$addr.npu/driver"
done
```

All three devices must bind to `RKNPU` before inference. Supply a compatible userspace runtime and model separately.
The deb includes the GPL driver license, pin and corresponding patched source. It includes no proprietary SDK, runtime, or model.

### Check frequency scaling

Revision `rknpu4` counts work in progress on the busiest core in each polling interval. The default governor remains `performance`.
After reboot, verify the package version and select `simple_ondemand` on the NPU.
Keep one core busy across several polls. Compare `target_freq`, `cur_freq` and `max_freq` under load and at idle.
Serial work that rotates across cores may not trigger a boost. The one-second debug load uses a separate window.

## Upgrade or revert

Build and install the matching trio for **each** kernel update. DKMS does not rebuild anything.
If two artifacts share a Debian version, apt cannot distinguish them by version. Explicitly reinstall the exact local trio using `dpkg -i`.
Never overwrite a kernel alone and assume the old driver remains compatible. A handmade rebuild can even reuse the same artifact identifier.
To downgrade, reinstall the saved matching trio. The package manager replaces the previous RKNN package; it does not keep parallel module versions.
For Rocket instead, remove only `orangepi5pro-rknpu` from `user_overlays`, reboot and check the three driver links.
Then remove `armbian-rknpu-orangepi5pro` if desired. Removal refreshes only the old release's module index when its modules remain.
After a cross-release upgrade, the package also refreshes retained kernel indices that still list its removed module.
