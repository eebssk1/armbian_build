# SPDX-License-Identifier: GPL-2.0-only
# @description Retired DKMS image extension. Build the binary deb after the kernel instead.

function extension_finish_config__rknpu_orangepi5pro() {
	exit_with_error 'Remove ENABLE_EXTENSIONS=rknpu-orangepi5pro. Follow packages/rknpu-orangepi5pro/README.md to build the matching binary deb.'
}
