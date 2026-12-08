"""Fit the assembly to an experiment, moving only what the rig's standing assumptions let move.

Data (colmap_targets): the reconstruction's COLMAP model is in the mesh's own frame and holds
one image per view and motor angle; frame_0001 is the angle of the OM recording. Each mesh point
is projected by that image's camera and carried into raw FITS pixels (flips, OM shift, ROI). The
assembly, through its mirror chains, must put the point at the same pixel. (Not the calibration
cameras: those are in the calibration's world, and the heart was turned by the motor since.)

Free by default:
  heart        rigid pose (assumption 5: anywhere, the Langendorff stays)
  scale        one factor on the reconstruction's distances (they rest on the stated cube edge);
               reported, the heart part is not rescaled
  lens centre  where the lens axis meets the frame (tight prior, 10 px)
Opt-in (joints=True; weakly determined from one experiment, see JOINTS below):
  small mirrors  View2/View3 25.4 mm mirrors turn about their post (assumption 2; prior 0.5 deg)
  camera       height and forward/back (assumption 3; prior 1 mm, limit 5 mm)
Fixed: every 50.8 mm mirror (assumption 1), the bath (4). LEDs (6) are not in the data at all.
Hard condition: every view's chief ray from the heart centroid lands >= GLASS_MARGIN_CM inside
each of its mirrors.
"""
from __future__ import annotations

import copy
import json
from pathlib import Path

import numpy as np
from scipy.optimize import least_squares

from . import optics

Y = np.array([0.0, 1.0, 0.0])
SMALL = ("mirror1_25p4mm_View2", "mirror1_25p4mm_View3")
NAMES = ["rx", "ry", "rz", "tx", "ty", "tz", "log_scale", "yaw_View2", "yaw_View3", "cam_up", "cam_fwd", "pp_u", "pp_v"]
PRIOR = {"yaw_View2": 0.5, "yaw_View3": 0.5, "cam_up": 0.1, "cam_fwd": 0.1, "pp_u": 10.0, "pp_v": 10.0}  # deg, cm, px (1 sigma)
JOINTS = ("yaw_View2", "yaw_View3", "cam_up", "cam_fwd")
# 2026-07-31: with the joints free, a small-mirror turn and a sideways heart shift change the
# views almost alike; the fit moved the heart 1.5-3.4 cm for a few px. So by default only the
# heart (and the calibration scale) is fitted; joints are opt-in (run(..., joints=True)).
BOUNDS = {"yaw_View2": 10.0, "yaw_View3": 10.0, "cam_up": 0.5, "cam_fwd": 0.5, "log_scale": 0.1, "pp_u": 400.0, "pp_v": 400.0}
SIGMA_PX = 1.0
ROBUST_PX = 3.0
# every view saw the heart through all its mirrors: the chief ray from the heart centroid must
# land on each glass, at least this far inside its edge
GLASS_MARGIN_CM = 0.3
# pp_u, pp_v: where the lens axis meets the frame, relative to its centre (raw FITS px; one
# camera, so one offset for all views)


def rotvec(r):
    r = np.asarray(r, float)
    a = np.linalg.norm(r)
    if a < 1e-12:
        return np.eye(3)
    k = r / a
    K = np.array([[0, -k[2], k[1]], [k[2], 0, -k[0]], [-k[1], k[0], 0]])
    return np.eye(3) + np.sin(a) * K + (1 - np.cos(a)) * K @ K


def about(R, p):
    T = np.eye(4)
    T[:3, :3] = R
    T[:3, 3] = p - R @ p
    return T


def moved(part, T):
    """Part dict after a world motion T (matrix and world box centre follow)."""
    p = dict(part)
    M = np.array(part["matrix"], float)
    p["matrix"] = (T @ M).tolist()
    c = (np.array(part["box_min"]) + np.array(part["box_max"])) / 2
    d = (T @ np.r_[c, 1])[:3] - c
    p["box_min"] = (np.array(part["box_min"]) + d).tolist()
    p["box_max"] = (np.array(part["box_max"]) + d).tolist()
    return p


def small_post_axis(scene):
    """Vertical axis of the 25.4 mm mirrors' shared post (scene['joints'], else the v3 value)."""
    j = scene.get("joints", {}).get("small_mirror_post")
    return np.array(j, float) if j else np.array([90.8152, 0.0, 143.9183])


def load_calibration(exp):
    cal = json.loads((exp.run / "inputs" / "calibration" / "calibration.json").read_text(encoding="utf-8"))
    cams = {}
    for c in cal["cameras"]:
        v = "View" + c["tile"].replace("tile", "")
        cams[v] = {"R": np.array(c["R_world_to_cam"]), "t": np.array(c["t_world_to_cam_mm"]),
                   "f": float(c["focal_px"]), "C": np.array(c["centre_mm"]), "rmse_px": c.get("rmse_px")}
    return cal, cams


def kabsch(P, Q):
    pc, qc = P.mean(0), Q.mean(0)
    U, _, Vt = np.linalg.svd((P - pc).T @ (Q - qc))
    d = np.sign(np.linalg.det(Vt.T @ U.T))
    R = Vt.T @ np.diag([1, 1, d]) @ U.T
    return R, qc - R @ pc


def colmap_targets(exp, verts_mm, frame="_frame_0001"):
    """Where the OM recording saw each mesh point, in raw FITS pixels (x = column, y = FITS row).

    The reconstruction's COLMAP model (same frame as the mesh) holds one image per view and
    motor angle; frame_0001 is the angle of the OM recording. Each point is projected by that
    image's camera into the cut view, the run's flips are undone (om_tile_transform.json), the
    reconstruction tile is shifted onto the OM tile (phase correlation of the two cut frames:
    the heart moves a little between the recordings), then placed by the view's ROI.
    Same recipe as the v3.4 fit (kin/vertex_targets.py)."""
    import cv2
    from . import colmap
    sp = exp.sparse_model
    C, I = colmap.cameras(sp), colmap.images(sp)
    tt = json.loads((Path(sp) / "om_tile_transform.json").read_text(encoding="utf-8"))
    rois = {f"view{k + 1}": b for k, b in enumerate(exp.regions["region_bounds_src"])}  # ROI row N = cut prefix viewN
    rec_name = exp.reconstruction_cut_folder.name.replace("cut_tiffs_reconstruction_", "") if exp.reconstruction_cut_folder else None
    om_name = exp.om_cut_folder.name.replace("cut_tiffs_om_", "") if exp.om_cut_folder else None
    n_rows = 400
    out, info = {}, {}
    for rec in tt["views"]:
        pre = rec["image_prefix"].split("_", 1)[1].rstrip("_")           # 'view1' (ROI row)
        view = "View" + rec["view_name"].lower().replace("view", "")       # physical view
        name = next(n for n in I if n.startswith(rec["image_prefix"]) and frame in n)
        im = I[name]
        cam = C[im["camera_id"]]
        X = np.asarray(verts_mm, float) @ im["R"].T + im["t"]
        u = cam["fx"] * X[:, 0] / X[:, 2] + cam["cx"]
        v = cam["fy"] * X[:, 1] / X[:, 2] + cam["cy"]
        w, h = cam["w"], cam["h"]
        if rec["flip_lr"]:
            u = (w - 1) - u
        if rec["flip_ud"]:
            v = (h - 1) - v
        v = (h - 1) - v  # reconstruction tile (raw rows) -> OM tile (app rows)
        dx = dy = 0.0
        if rec_name and om_name:
            fr = exp.reconstruction_cut_folder / f"{rec_name}_{pre}{frame}.tiff"
            fo = exp.om_cut_folder / f"{om_name}_{pre}{frame}.tiff"
            if fr.exists() and fo.exists():
                a = cv2.imread(str(fr), -1).astype(np.float32)[::-1]
                b = cv2.imread(str(fo), -1).astype(np.float32)
                (dx, dy), _ = cv2.phaseCorrelate(cv2.normalize(a, None, 0, 1, cv2.NORM_MINMAX), cv2.normalize(b, None, 0, 1, cv2.NORM_MINMAX))
        r1, c1, r2, c2 = rois[pre]
        x_app, y_app = c1 - 1 + u + dx, r1 - 1 + v + dy
        out[view] = np.stack([x_app, (n_rows - 1) - y_app], 1)
        info[view] = {"image": name, "roi_row": pre, "om_shift_px": [round(float(dx), 2), round(float(dy), 2)]}
    return out, info


FRAME_CENTRE = np.array([999.5, 199.5])  # raw FITS px; the lens axis is fitted relative to it


class Fit:
    def __init__(self, scene, exp, verts_mm, n_per_view=400, seed=0):
        self.scene0 = scene
        rng = np.random.default_rng(seed)
        self.Vc = np.asarray(verts_mm, float).mean(0)[None]
        self.V = np.asarray(verts_mm, float)[rng.choice(len(verts_mm), min(n_per_view, len(verts_mm)), replace=False)]
        self.post = small_post_axis(scene)
        self.targets, self.target_info = colmap_targets(exp, self.V)
        self.views = [v for v in optics.VIEWS if v in self.targets]
        f = float(scene["optics"].get("focal_px", 8000.0))
        self.f = {v: f for v in self.views}
        # start: the assembly as it is (its heart pose is the last fit)
        H = np.array(scene["parts"]["heart"]["matrix"], float)
        x0 = np.zeros(len(NAMES))
        R0 = H[:3, :3]
        ang = np.arccos(np.clip((np.trace(R0) - 1) / 2, -1, 1))
        if ang > 1e-9:
            w = np.array([R0[2, 1] - R0[1, 2], R0[0, 2] - R0[2, 0], R0[1, 0] - R0[0, 1]]) / (2 * np.sin(ang))
            x0[:3] = w * ang
        x0[3:6] = H[:3, 3]
        # image axes per view: the frame's (column, row) against the virtual camera's (right, up):
        # a swap and signs (odd mirror chains are mirrored); the best match at the start is kept
        self.signs = {}
        self.x0 = x0
        self.pick_axes(x0)

    def pick_axes(self, x):
        sc = self.scene_at(x)
        changed = False
        for v in self.views:
            uv = self.project(sc, v, x)
            opts = [np.array([[sx, 0], [0, sy]], float) @ P for sx in (1, -1) for sy in (1, -1)
                    for P in (np.eye(2), np.array([[0.0, 1.0], [1.0, 0.0]]))]
            best = min(opts, key=lambda A: np.median(np.linalg.norm(uv @ A.T - self.target(v, x), axis=1)))
            changed |= v not in self.signs or not np.array_equal(best, self.signs[v])
            self.signs[v] = best
        return changed

    def unpack(self, x):
        return dict(zip(NAMES, x))

    def scene_at(self, x):
        d = self.unpack(x)
        sc = copy.deepcopy(self.scene0)
        for name in SMALL:
            if name in sc["parts"]:
                v = name.split("_")[-1]
                sc["parts"][name] = moved(sc["parts"][name], about(rotvec(np.radians(d[f"yaw_{v}"]) * Y), self.post))
        lf = optics.lens_frame(self.scene0)
        fwd_h = lf["fwd"] - (lf["fwd"] @ Y) * Y
        fwd_h /= np.linalg.norm(fwd_h)
        T = np.eye(4)
        T[:3, 3] = d["cam_up"] * Y + d["cam_fwd"] * fwd_h
        for k in ("lens", "camera"):
            sc["parts"][k] = moved(sc["parts"][k], T)
        return sc

    def heart_world(self, x, V=None):
        d = self.unpack(x)
        R = rotvec([d["rx"], d["ry"], d["rz"]])
        P = (self.V if V is None else V) / 10.0
        return np.exp(d["log_scale"]) * P @ R.T + np.array([d["tx"], d["ty"], d["tz"]])

    def project(self, sc, v, x):
        vc = optics.virtual_camera(sc, v)
        d = self.heart_world(x) - vc["C"]
        z = d @ vc["fwd"]
        return self.f[v] * np.stack([d @ vc["right"] / z, d @ vc["up"] / z], -1)

    def target(self, v, x):
        d = self.unpack(x)
        return self.targets[v] - FRAME_CENTRE - np.array([d["pp_u"], d["pp_v"]])

    def glass_margins(self, sc, x):
        """Per view and mirror: how far inside the glass edge (cm) the heart-centroid chief ray lands."""
        c = self.heart_world(x, self.Vc)[0]
        out = {}
        for v in self.views:
            pts, ch, _ = optics.specular_path(sc, v, c)
            for name, P in zip(ch, pts[1:-1]):
                q = sc["parts"][name]
                M = np.array(q["matrix"], float)
                loc = M[:3, :3].T @ (P - M[:3, 3])
                lo, hi = np.array(q["local_min"]), np.array(q["local_max"])
                out[(v, name)] = float(np.min(np.r_[loc[:2] - lo[:2], hi[:2] - loc[:2]]))
        return out

    def residuals(self, x):
        sc = self.scene_at(x)
        d = self.unpack(x)
        r = []
        for v in self.views:
            uv = self.project(sc, v, x) @ self.signs[v].T
            e = ((uv - self.target(v, x)) / SIGMA_PX).ravel()
            # soft-L1 on the points only (the glass condition below stays hard)
            r.append(np.sign(e) * ROBUST_PX * np.sqrt(2 * (np.sqrt(1 + (e / ROBUST_PX) ** 2) - 1)))
        n = len(self.V)
        w = np.sqrt(n)  # a prior weighs like one view's worth of points
        r.append(np.array([w * d[k] / s for k, s in PRIOR.items()]))
        m = np.array(list(self.glass_margins(sc, x).values()))
        r.append(w * 20 * np.maximum(0.0, GLASS_MARGIN_CM - m) / 0.05)
        return np.concatenate(r)

    def solve(self, fix=(), rounds=4):
        """Solve, re-pick each view's image axes at the solution, repeat until they settle."""
        for _ in range(rounds):
            res = self._solve(fix)
            self.x0_used = res.x
            if not self.pick_axes(res.x):
                break
        return res

    def _solve(self, fix=()):
        lo = np.full(len(NAMES), -np.inf)
        hi = np.full(len(NAMES), np.inf)
        for k, b in BOUNDS.items():
            i = NAMES.index(k)
            lo[i], hi[i] = -b, b
        x0 = getattr(self, "x0_used", self.x0).copy()
        for k in fix:
            i = NAMES.index(k)
            lo[i], hi[i] = x0[i] - 1e-9, x0[i] + 1e-9
        res = least_squares(self.residuals, x0, bounds=(lo, hi), x_scale="jac", max_nfev=400)
        return res

    def per_view_px(self, x):
        sc = self.scene_at(x)
        out = {}
        for v in self.views:
            e = np.linalg.norm(self.project(sc, v, x) @ self.signs[v].T - self.target(v, x), axis=1)
            out[v] = {"median_px": round(float(np.median(e)), 2), "p95_px": round(float(np.percentile(e, 95)), 2)}
        return out


def heart_matrix(fit, x, verts_all_mm):
    """Inventor transform for the heart part (mesh mm -> cm, no scale): the fitted rotation, placed
    so its centroid lands where the (scaled) fit put it."""
    d = fit.unpack(x)
    R = rotvec([d["rx"], d["ry"], d["rz"]])
    c_mesh = np.asarray(verts_all_mm, float).mean(0) / 10
    c_world = fit.heart_world(x, np.asarray(verts_all_mm, float)).mean(0)
    T = np.eye(4)
    T[:3, :3] = R
    T[:3, 3] = c_world - R @ c_mesh
    return T


def run(scene, exp, verts_mm, out_json=None, joints=False):
    fit = Fit(scene, exp, verts_mm)
    start_px = fit.per_view_px(fit.x0)
    # v3.x as it stands: only the heart (and scale) free
    rigid = fit.solve(fix=("yaw_View2", "yaw_View3", "cam_up", "cam_fwd"))
    res = fit.solve() if joints else rigid
    x = res.x
    d = fit.unpack(x)
    H_old = np.array(scene["parts"]["heart"]["matrix"])
    H_new = heart_matrix(fit, x, verts_mm)
    dR = H_old[:3, :3].T @ H_new[:3, :3]
    report = {
        "assembly": scene["assembly"], "run": str(exp.run), "calibration_id": exp.calibration_id,
        "views": fit.views, "image_axis_signs": {v: s.tolist() for v, s in fit.signs.items()},
        "px_start_assembly_as_is": start_px, "targets": fit.target_info,
        "px_heart_only": fit.per_view_px(rigid.x),
        "px_full": fit.per_view_px(x), "joints_free": joints,
        "joints": {"yaw_View2_deg": d["yaw_View2"], "yaw_View3_deg": d["yaw_View3"],
                   "camera_up_cm": d["cam_up"], "camera_forward_cm": d["cam_fwd"]},
        "calibration_scale": float(np.exp(d["log_scale"])),
        "lens_centre_offset_px": [d["pp_u"], d["pp_v"]],
        "glass_margin_cm": {f"{v}:{n}": round(m, 3) for (v, n), m in fit.glass_margins(fit.scene_at(x), x).items()},
        "heart_matrix": H_new.tolist(),
        "heart_change": {"rotation_deg": float(np.degrees(np.arccos(np.clip((np.trace(dR) - 1) / 2, -1, 1)))),
                         "centroid_shift_cm": float(np.linalg.norm(
                             (H_new[:3, :3] @ verts_mm.mean(0) / 10 + H_new[:3, 3]) - (H_old[:3, :3] @ verts_mm.mean(0) / 10 + H_old[:3, 3])))},
        "solver": {"cost": float(res.cost), "nfev": int(res.nfev), "status": int(res.status)},
        "x": dict(zip(NAMES, map(float, x))),
    }
    report["scene_after"] = fit.scene_at(x)
    report["scene_after"]["parts"]["heart"]["matrix"] = H_new.tolist()
    if out_json:
        Path(out_json).write_text(json.dumps(report, indent=1, default=str), encoding="utf-8")
    return report
