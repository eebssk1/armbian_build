#!/usr/bin/env bash

function mybuild_kernel_flags() {
	case $1 in
		clang) echo '-D__1ENABLE_AGGRESSIVE_GRAPHITE9__ -march=armv8.2-a+dotprod+crypto+rcpc -mtune=cortex-a76' ;;
		gcc) echo '-fipa-pta -D__1ENABLE_AGGRESSIVE_GRAPHITE9__ -march=armv8.2-a+dotprod+crypto+rcpc -mtune=cortex-a76.cortex-a55' ;;
		*) echo 'Expected mybuild kernel tuning: clang or gcc' >&2; return 1 ;;
	esac
}
