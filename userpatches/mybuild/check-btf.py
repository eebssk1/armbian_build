"""Check vmlinux DATASEC ranges before packaging. Never load BTF into the kernel."""

import ctypes as ct
import os
import sys

BTF_KIND_VAR = 14
BTF_KIND_DATASEC = 15
lib = ct.CDLL("libbpf.so.1", use_errno=True)
lib.btf__parse.restype = ct.c_void_p
lib.btf__type_cnt.restype = ct.c_uint32
lib.btf__type_by_id.restype = ct.POINTER(ct.c_uint32)
lib.btf__name_by_offset.restype = ct.c_char_p
lib.btf__free.restype = None


def check(btf):
    sections = 0
    for tid in range(1, lib.btf__type_cnt(btf)):
        record = lib.btf__type_by_id(btf, tid)
        name_off, info, size = record[:3]
        if (info >> 24) & 0x7F != BTF_KIND_DATASEC:
            continue
        sections += 1
        name = lib.btf__name_by_offset(btf, name_off)
        section = f"BTF DATASEC #{tid} {name!r} size={size}"
        if not name or not size or info >> 31:
            sys.exit(f"{section}: invalid section")
        # libbpf used by pahole 1.32 bounds-checks 16-bit vlen records.
        count = info & 0xFFFFFF
        if count > 0xFFFF:
            sys.exit(f"{section}: unsupported vlen={count}")
        end = 0
        for i in range(count):
            # Each btf_var_secinfo follows the three-word btf_type header.
            var, offset, length = record[3 + 3 * i : 6 + 3 * i]
            target = lib.btf__type_by_id(btf, var)
            if not target or target[1] >> 24 != BTF_KIND_VAR:
                sys.exit(f"{section}: invalid VAR type_id={var}")
            if offset < end or not length or offset + length > size:
                sys.exit(
                    f"{section}: type_id={var} offset={offset} size={length} previous_end={end}"
                )
            end = offset + length
    if not sections:
        sys.exit("Missing BTF DATASEC")


if __name__ == "__main__":
    path = sys.argv[1]
    btf = ct.c_void_p(lib.btf__parse(os.fsencode(path), None))
    if not btf:
        sys.exit(f"Cannot parse BTF in {path}: {os.strerror(ct.get_errno())}")
    try:
        check(btf)
    finally:
        lib.btf__free(btf)
