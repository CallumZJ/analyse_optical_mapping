"""Mirror chains, virtual cameras and specular light paths, from a scene (rig_twin.scene).

Conventions (checked on v2.14 - v3.12):
  * mirror glass: local Z is the coated-face normal; the reflecting plane is the box centre
    moved half the glass thickness (0.6 cm) along +Z;
  * lens: optical axis = -local X, image up = -local Z, the lens front at the part origin;
    the projection centre (entrance pupil) is pupil_offset_cm behind the front;
  * chains: mirror<k>_..._View<n>; k = 1 is next to the lens, so heart -> lens is k descending.
"""
from __future__ import annotations

import re

import numpy as np

GLASS_CM = 0.6
VIEWS = ("View1", "View2", "View3", "View4")


def unit(v):
    v = np.asarray(v, float)
    return v / np.linalg.norm(v)


def chains(scene) -> dict:
    out = {}
    for name, p in scene["parts"].items():
        if p["role"] != "mirror":
            continue
        m = re.match(r"mirror(\d+)_.*?(View\d)", name)
        if m:
            out.setdefault(m.group(2), []).append((int(m.group(1)), name))
    return {v: [n for k, n in sorted(lst, reverse=True)] for v, lst in sorted(out.items())}


def mirror_plane(p):
    M = np.array(p["matrix"], float)
    n = unit(M[:3, 2])
    centre = (np.array(p["box_min"]) + np.array(p["box_max"])) / 2
    return centre + 0.5 * GLASS_CM * n, n


def lens_frame(scene):
    L = np.array(scene["parts"]["lens"]["matrix"], float)
    fwd = unit(-L[:3, 0])
    up = unit(-L[:3, 2])
    right = unit(np.cross(fwd, up))
    front = L[:3, 3]
    pupil = front - float(scene["optics"]["pupil_offset_cm"]) * fwd
    return {"front": front, "pupil": pupil, "fwd": fwd, "up": up, "right": right}


def reflect_point(P, plane):
    c, n = plane
    return P - 2.0 * ((P - c) @ n) * n


def _hit(a, b, plane):
    c, n = plane
    d = b - a
    t = ((c - a) @ n) / (d @ n)
    return a + t * d


def heart_points_world(scene, verts_mm):
    """Reconstruction mesh vertices (mm, mesh frame) -> world cm with the assembly's heart transform."""
    H = np.array(scene["parts"]["heart"]["matrix"], float)
    return (H[:3, :3] @ (np.asarray(verts_mm, float) / 10.0).T).T + H[:3, 3]


def specular_path(scene, view, source, target=None):
    """Polyline source -> mirrors (heart side first) -> target (default: the entrance pupil),
    obeying the law of reflection at every mirror (unfolded through mirror images).
    Returns points [source, hit_heart_side, ..., hit_lens_side, lens_front_crossing] and per-mirror
    'inside' flags (hit within the glass outline)."""
    ch = chains(scene)[view]
    planes = [mirror_plane(scene["parts"][n]) for n in ch]        # heart side first
    lf = lens_frame(scene)
    C = lf["pupil"] if target is None else np.asarray(target, float)
    # images of C through the mirrors, lens side first: C_k = reflect through M_1..M_k
    imgs = [C]
    for pl in reversed(planes):
        imgs.append(reflect_point(imgs[-1], pl))
    # walk from the source: heart-most mirror aims at the image through all mirrors
    pts = [np.asarray(source, float)]
    for i, pl in enumerate(planes):
        tgt = imgs[len(planes) - i]
        pts.append(_hit(pts[-1], tgt, pl))
    # last leg ends where it crosses the lens front plane
    end = _hit(pts[-1], C, (lf["front"], lf["fwd"]))
    pts.append(end)
    inside = []
    for name, P in zip(ch, pts[1:-1]):
        p = scene["parts"][name]
        M = np.array(p["matrix"], float)
        loc = M[:3, :3].T @ (P - M[:3, 3])
        lo, hi = np.array(p["local_min"]), np.array(p["local_max"])
        inside.append(bool(np.all(loc[:2] >= lo[:2] - 1e-3) and np.all(loc[:2] <= hi[:2] + 1e-3)))
    return np.array(pts), ch, inside


def virtual_camera(scene, view):
    lf = lens_frame(scene)
    C = lf["pupil"].copy()
    axes = np.stack([lf["right"], lf["up"], lf["fwd"]])
    for name in reversed(chains(scene)[view]):
        c, n = mirror_plane(scene["parts"][name])
        C = C - 2.0 * ((C - c) @ n) * n
        axes = axes - 2.0 * np.outer(axes @ n, n)
    return {"C": C, "right": axes[0], "up": axes[1], "fwd": axes[2]}
