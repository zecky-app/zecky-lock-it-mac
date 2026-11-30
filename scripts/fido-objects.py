#!/usr/bin/env python3 -I
"""A fingerprint per object inside the YubiKey libraries (issue #10).

FIDO/lib.sha256 pins each whole library. When another Mac builds a library
that does not match, this shows which object differs, per architecture,
with the macOS SDK and minimum version each object records
(LC_BUILD_VERSION), so the cause can be found.

  scripts/fido-objects.py                 list for FIDO/lib (stdout)
  scripts/fido-objects.py DIR             list for another folder with the
                                          three .a files
  scripts/fido-objects.py --diff A B      compare two saved lists; prints
                                          only what differs

Format, one line per object:
  library arch member sha256 sdk=X min=Y
"""
import hashlib, pathlib, struct, sys

LIBS = ["libfido2.a", "libcbor.a", "libcrypto.a"]
ARCH = {0x0100000C: "arm64", 0x01000007: "x86_64"}
LC_BUILD_VERSION = 0x32

def version(v):
    return f"{v >> 16}.{(v >> 8) & 0xFF}.{v & 0xFF}"

def build_version(obj):
    if len(obj) < 32 or struct.unpack_from("<I", obj, 0)[0] != 0xFEEDFACF:
        return "sdk=- min=-"
    ncmds = struct.unpack_from("<I", obj, 16)[0]
    off = 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", obj, off)
        if cmd == LC_BUILD_VERSION:
            _, minos, sdk = struct.unpack_from("<III", obj, off + 8)
            return f"sdk={version(sdk)} min={version(minos)}"
        off += size
    return "sdk=- min=-"

def slices(data):
    if data[:4] == b"\xca\xfe\xba\xbe":
        n = struct.unpack_from(">I", data, 4)[0]
        for i in range(n):
            cpu, _, offset, size, _ = struct.unpack_from(">iiIII", data, 8 + 20 * i)
            yield ARCH.get(cpu & 0xFFFFFFFF, hex(cpu)), data[offset:offset + size]
    else:
        yield "single", data

def members(ar):
    if ar[:8] != b"!<arch>\n":
        raise SystemExit("fido-objects: not an archive")
    off = 8
    while off + 60 <= len(ar):
        h = ar[off:off + 60]
        name = h[:16].decode().strip()
        size = int(h[48:58].decode().strip())
        body = ar[off + 60:off + 60 + size]
        if name.startswith("#1/"):
            n = int(name[3:])
            name = body[:n].rstrip(b"\0").decode()
            body = body[n:]
        yield name, body
        off += 60 + size + (size & 1)

def listing(folder):
    out = []
    for lib in LIBS:
        data = (pathlib.Path(folder) / lib).read_bytes()
        for arch, sl in slices(data):
            for name, body in members(sl):
                out.append(f"{lib} {arch} {name.replace(' ', '_')} {hashlib.sha256(body).hexdigest()} {build_version(body)}")
    return out

def keyed(path):
    d = {}
    for line in pathlib.Path(path).read_text().splitlines():
        p = line.split()
        if len(p) >= 4:
            d.setdefault(" ".join(p[:3]), []).append(" ".join(p[3:]))
    return d

if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["--diff"] and len(a) == 3:
        x, y = keyed(a[1]), keyed(a[2])
        diff = 0
        for k in sorted(set(x) | set(y)):
            if x.get(k) != y.get(k):
                diff += 1
                print(f"{k}\n  A: {x.get(k, ['missing'])}\n  B: {y.get(k, ['missing'])}")
        print(f"fido-objects: {diff} differ, {len(set(x) & set(y))} in both")
        sys.exit(1 if diff else 0)
    folder = a[0] if a else pathlib.Path(__file__).resolve().parent.parent / "FIDO" / "lib"
    print("\n".join(listing(folder)))
