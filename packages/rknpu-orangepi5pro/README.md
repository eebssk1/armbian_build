# Optional binary RKNN driver for Orange Pi 5 Pro

Install the prebuilt arm64 deb without DKMS, headers, a compiler, or source downloads.
Flash a fresh Orange Pi 5 Pro Trixie **current** image. Use the standard Rockchip boot script.
Require `armbian-bsp-cli-orangepi5pro-current` and `7.3.x-current-rockchip64` from `linux-7.3.y`.
Do not upgrade an edge installation in place. Do not mix branches or install `armbian-rknpu-dkms`.
Rocket remains the default. Installing the deb does not select RKNN.

## Download from a CI release

The **own build** workflow builds RKNN after the image. Both image modes publish Debian packages as individual release assets.
Use the packages from the **same build** as the flashed image. A release tag can retain older assets.
Never install all attachments. On the board, identify the single `rknpu6` file to download:

```sh
set -eu
image=linux-image-current-rockchip64
dtb=linux-dtb-current-rockchip64
version=$(dpkg-query -W -f='${Version}' "$image")
origin=$(dpkg-query -W -f='${Armbian-Original-Hash}' "$image")
k=$(dpkg-query -W -f='${Armbian-Kernel-Version-Family}' "$image")
printf '%s\n' "$k" | grep -Eq '^7\.3\.[0-9]+-current-rockchip64$'
test -n "$origin"
test "$(dpkg-query -W -f='${Version}:${Armbian-Original-Hash}' "$dtb")" = "$version:$origin"
driver="./armbian-rknpu-orangepi5pro_${version#*:}+rknpu6_arm64__${origin}.deb"
printf '%s\n' "$k" "$driver"
```

Stop if any check fails.
Skip the headers on the board. Only the private disk image requires a password.

## Build locally after the kernel

Use an existing kernel build or request the kernel artifact only:

```sh
./compile.sh kernel BOARD=orangepi5pro BRANCH=current RELEASE=trixie KERNEL_CONFIGURE=no
```

Keep your normal kernel configuration and toolchain. Do not enable the retired `rknpu-orangepi5pro` image extension.
The standalone kernel command builds or retrieves Armbian debs. Use final packages with `Armbian-Original-Hash`.
For the full release check, run `bash .github/scripts/build-release-rknpu.sh output/debs` from the repository root.
Start with one clean mybuild output. Provide the kernel's `PATH`, `KCFLAGS` and `PAHOLE` as in the workflow.
The script fetches the pinned source. It requires exactly one top-level arm64 package of each type:
`linux-image-current-rockchip64`, `linux-headers-current-rockchip64` and `linux-dtb-current-rockchip64`.
All three must match the Debian version, kernel release and artifact identifier.
Only the image normally declares the full release. The builder checks the headers version, build tree and both board DTBs.

For a local module build instead, fetch the pinned driver once or reuse a repository containing that commit:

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
images=(output/debs/linux-image-current-rockchip64_*_arm64__*.deb)
[[ ${#images[@]} == 1 && -f ${images[0]} ]]
image=${images[0]}
headers=${image/linux-image-current-rockchip64_/linux-headers-current-rockchip64_}
bash "$d/build-deb.sh" "$image" "$headers" "$repo"
```

For multiple builds or custom storage, set `image` and `headers` to two exact paths from one artifact instead.
This local command works with cached final debs, without a kernel checkout. It tests only the image's DTB.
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

Use the exact trusted file selected above. Install `kmod` first. Run as root in the same shell:

```sh
test "$(dpkg-deb -f "$driver" Package)" = armbian-rknpu-orangepi5pro
test "$(dpkg-deb -f "$driver" Architecture)" = arm64
test "$(dpkg-deb -f "$driver" Version)" = "$version+rknpu6"
test "$(dpkg-deb -f "$driver" Depends)" = "$image (= $version), $dtb (= $version), kmod"
dpkg -i "$driver"
modinfo -k "$k" -F vermagic rknpu
modinfo -k "$k" -F alias rknpu
```

The driver depends on the exact Debian versions of the current image and DTB packages, plus `kmod`.
Configuration checks both arm64 packages against the build identifier. Only the image supplies the kernel release fields.
The DTB package must be configured. The driver runs `depmod` for the packaged release, not the running kernel.
The guard checks Trixie, the board marker, device tree, current BSP and file ownership. It never requests another BSP.
Stop on conflicts. Do not force installation or use a generic image chroot.

### Test installation off the board

Run `unshare -Ur bash packages/rknpu-orangepi5pro/test-install.sh "$driver"` with a trusted `rknpu6` deb.
The test uses a private dpkg root, fixture dependencies, simulated board files and a `depmod` stub.
It exercises an unpacked current BSP in the same transaction. Historical edge revisions are rejection cases only.
This test does not load the module or verify hardware.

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

Revision `rknpu6` keeps `performance` as the default. Only the NPU's `simple_ondemand` uses the settings below.
Run as root after reboot. Verify the device and available governors first.

```sh
dpkg-query -W armbian-rknpu-orangepi5pro
cd /sys/class/devfreq/fdab0000.npu || exit 1
cat governor available_governors available_frequencies
echo simple_ondemand > governor
cat timer polling_interval min_freq max_freq
watch -n 0.1 'cat target_freq cur_freq max_freq'
```

Run a sustained single-core workload, short repeated jobs, then idle. Check the clock, temperature and board power.
The busiest core includes work in progress. Debug load uses a separate one-second window.
Above 50% load, request the highest allowed OPP. Above 40% through 50%, keep the current rate.
At lower loads, use the kernel formula. A separate burst can override either decision.

Each core starts a fixed 200 ms window at its first execution. Continuous execution counts on both sides of a boundary.
10 ms of execution on one core triggers once per window. Two 5 ms jobs on different cores do not combine.
Either trigger starts or renews a 500 ms hold at the next successful decision while powered.
Retry failed decisions until the trigger is 500 ms old. A hold alone does not renew itself.
Select the governor before submitting work. Jobs already queued during a switch can miss the first sample.
During a hold, test `max_freq` limits of `600000000` and `500000000` Hz if other limits permit.
Expect 600 and 400 MHz respectively. The driver rejects a range without an available OPP.
Restore the original cap. Do not change thermal limits.

After expiry, the next decision uses normal control, not necessarily 200 MHz. Power-down and reset cancel the hold.
`delayed` polling requests 100 ms (28 ticks at 275 Hz), not a deadline. Wakeups and holds can increase power.
Writing `0` to `polling_interval` stops polling, not the clock. Write `100` to restart it.
Select `powersave` instead if the clock must drop immediately.

Set read-only module parameters before boot in `/etc/modprobe.d/rknpu.conf`. Invalid combinations prevent module loading.

```text
options rknpu upthreshold=50 downdifferential=10 window_ms=200 busy_ms=10 hold_ms=500
```

Use integers: `1 <= downdifferential < upthreshold <= 100`, `1 <= busy_ms <= window_ms <= 60000`, `0 <= hold_ms <= 60000`.
Set `hold_ms=0` to disable bursts and holds. To restore native thresholds, also set `upthreshold=90 downdifferential=5`.
Reboot, select `simple_ondemand`, then run `echo deferrable > timer` for the old timer. Check `/sys/module/rknpu/parameters/`.
For immediate rollback to the default governor, run `echo performance > governor`.

## Later current updates or return to Rocket

For each subsequent current 7.3 update, select one matching image, DTB and `rknpu6` deb. DKMS does not rebuild anything.
If two artifacts share a Debian version, apt cannot distinguish them by version. Explicitly reinstall the exact local trio using `dpkg -i`.
Never overwrite a kernel alone and assume the old driver remains compatible. A handmade rebuild can even reuse the same artifact identifier.
The package manager replaces the previous RKNN package. It does not keep parallel module versions.
For Rocket instead, remove only `orangepi5pro-rknpu` from `user_overlays`, reboot and check the three driver links.
Then remove `armbian-rknpu-orangepi5pro` if desired. Removal refreshes only the old release's module index when its modules remain.
After a cross-release upgrade, the package also refreshes retained kernel indices that still list its removed module.
