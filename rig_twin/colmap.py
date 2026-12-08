"""Read a COLMAP binary model (cameras.bin, images.bin) - just what the fit needs."""
from __future__ import annotations

import struct
from pathlib import Path

import numpy as np

N_PARAMS = {0: 3, 1: 4, 2: 4, 3: 5, 4: 8}


def cameras(sparse):
    b = (Path(sparse) / "cameras.bin").read_bytes()
    n = struct.unpack_from("<Q", b, 0)[0]
    o, out = 8, {}
    for _ in range(n):
        cid, mid, w, h = struct.unpack_from("<iiQQ", b, o)
        o += 24
        k = N_PARAMS[mid]
        p = struct.unpack_from(f"<{k}d", b, o)
        o += 8 * k
        fx, fy, cx, cy = (p[0], p[1], p[2], p[3]) if mid == 1 else (p[0], p[0], p[1], p[2])
        out[cid] = {"model": mid, "w": w, "h": h, "fx": fx, "fy": fy, "cx": cx, "cy": cy, "params": p}
    return out


def quat_R(q):
    w, x, y, z = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)],
                     [2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)],
                     [2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)]])


def images(sparse):
    b = (Path(sparse) / "images.bin").read_bytes()
    n = struct.unpack_from("<Q", b, 0)[0]
    o, out = 8, {}
    for _ in range(n):
        iid = struct.unpack_from("<I", b, o)[0]
        q = struct.unpack_from("<4d", b, o + 4)
        t = struct.unpack_from("<3d", b, o + 36)
        cid = struct.unpack_from("<I", b, o + 60)[0]
        o += 64
        e = b.index(b"\0", o)
        name = b[o:e].decode()
        o = e + 1
        npt = struct.unpack_from("<Q", b, o)[0]
        o += 8 + 24 * npt
        out[name] = {"id": iid, "R": quat_R(q), "t": np.array(t), "camera_id": cid}
    return out
