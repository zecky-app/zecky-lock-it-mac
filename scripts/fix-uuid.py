#!/usr/bin/env python3
"""Give a Mach-O program an LC_UUID derived from its own content.

Apple's linker derives LC_UUID from the link, including the paths of the
object files in its debug map. Their length depends on the build folder and
the user name, so the same code built in another folder got another UUID and
another SHA-256 (11 Dec 2026: 48 bytes differed, LC_UUID and the ad-hoc
signature's first page hash; `ld -reproducible` did not change that).

Run on an unsigned program (codesign --remove-signature first): the UUID is
zeroed, the file hashed, and the first 16 bytes of that SHA-256 become the
UUID (marked as a name-based UUID). Same content in, same file out.
Usage: fix-uuid.py PROGRAM
"""
import hashlib, struct, sys

LC_UUID, LC_CODE_SIGNATURE, MH_MAGIC_64 = 0x1B, 0x1D, 0xFEEDFACF

def main(path):
    data = bytearray(open(path, "rb").read())
    if struct.unpack_from("<I", data, 0)[0] != MH_MAGIC_64:
        sys.exit(f"fix-uuid: {path} is not a thin 64-bit Mach-O program.")
    ncmds = struct.unpack_from("<I", data, 16)[0]
    off, uuid_at = 32, None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, off)
        if cmd == LC_CODE_SIGNATURE:
            sys.exit(f"fix-uuid: {path} is still signed; remove the signature first.")
        if cmd == LC_UUID:
            if uuid_at is not None:
                sys.exit("fix-uuid: more than one LC_UUID.")
            uuid_at = off + 8
        off += size
    if uuid_at is None:
        sys.exit("fix-uuid: no LC_UUID.")
    data[uuid_at:uuid_at + 16] = bytes(16)
    u = bytearray(hashlib.sha256(data).digest()[:16])
    u[6] = (u[6] & 0x0F) | 0x50   # version 5 style: derived from a name/content
    u[8] = (u[8] & 0x3F) | 0x80   # RFC 4122 variant
    data[uuid_at:uuid_at + 16] = u
    open(path, "wb").write(data)
    print(f"fix-uuid: {path}: {u.hex()}")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
