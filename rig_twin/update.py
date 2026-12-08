"""Write the next assembly version from a fit (rig_twin.fit), through the rig's real adjustments.

    python -m rig_twin.update --experiment "E:/R_pan/1 Data/2026-07-31" [--assembly X.iam] [--dry-run]

What changes, and how (as a person would at the rig):
  heart            its transform (the heart part has no relationships; the Langendorff stays)
  View2/View3 25.4 mm mirrors   the holder's angle relationship to its mount (turn about the post)
  camera           height: the mount's relationship to the rail; forward/back: the camera's slide
                   in its mount
Each relationship is found by name and checked by a trial nudge (which part moves, which way) before
it is used. The source version is copied to a new folder vX.(Y+1)_<experiment>; the copy is opened in
a hidden private Inventor at low priority; nothing is saved unless every check passes:
  * the moved parts land where the fit put them;
  * nothing else in the assembly moved;
  * no relationship became unhealthy;
  * no new interference (the heart touching the Langendorff's cannula/carrier is reported only);
  * (before anything is copied) every view's chief ray from the heart centroid lands on each of
    its mirrors, at least fit.GLASS_MARGIN_CM inside the edge;
If a check fails, the copy is deleted again and the report says why.
"""
from __future__ import annotations

import argparse
import datetime
import json
import shutil
from pathlib import Path

import numpy as np

from . import discover, fit as fitmod, optics, scene as scene_mod
from .inventor import hidden_inventor, lower_own_priority, make_matrix, read_matrix

TYPES = {100665856: "MateConstraint", 100665088: "AngleConstraint", 100666368: "FlushConstraint"}
SMALL_STATION = "station_mirror1_25p4mm_View2_View3"
CAMERA_STATION = "station_camera"
CANDIDATES = {SMALL_STATION: ["Angle:1", "Angle:2"], CAMERA_STATION: ["Mate:25", "Flush:2", "Mate:22", "Mate:21"]}
TOL_CM, TOL_DEG = 0.01, 0.05
LANGENDORFF = ("langendorff/",)


def _param(c):
    import win32com.client as wc
    t = TYPES.get(c.Type)
    if t is None:
        return None
    cc = wc.CastTo(c, t)
    return cc.Angle if t == "AngleConstraint" else cc.Offset


def _yaw(R):
    return float(np.degrees(np.arctan2(R[0, 2], R[2, 2])))


def next_version_dir(src_asm: Path, label: str):
    x, y = discover.assembly_version(src_asm)
    name = f"Panoramic_Mapping_System_v{x}.{y + 1}.iam"
    return src_asm.parent.parent / f"v{x}.{y + 1}_{label}", name


def write(fit_report, src_asm, label, dry_run=False, log=print):
    src_asm = Path(src_asm)
    gm = fit_report.get("glass_margin_cm", {})
    if not gm or min(gm.values()) < fitmod.GLASS_MARGIN_CM - 0.05:
        raise SystemExit(f"fit not physical: a chief ray lands off or at the edge of a mirror: {gm}")
    dst_dir, dst_name = next_version_dir(src_asm, label)
    if dst_dir.exists():
        raise SystemExit(f"{dst_dir} exists already")
    shutil.copytree(src_asm.parent, dst_dir, ignore=shutil.ignore_patterns("OldVersions", "_vendor_cad_sources", "*.bak"))
    (dst_dir / src_asm.name).rename(dst_dir / dst_name)
    dst = dst_dir / dst_name
    after = fit_report["scene_after"]
    j = fit_report["joints"]
    rep = {"source": str(src_asm), "target": str(dst), "fit": {k: fit_report[k] for k in ("joints", "calibration_scale", "heart_change", "px_full", "px_heart_only")},
           "checks": {}, "applied": {}}
    ok = False
    try:
        import win32com.client as wc
        with hidden_inventor() as app:
            doc = app.Documents.Open(str(dst), False)
            root = str(dst_dir).lower().replace("/", "\\")
            outside = [d.FullFileName for d in doc.AllReferencedDocuments if not d.FullFileName.lower().startswith(root)]
            if outside:
                raise RuntimeError("references outside the copy: " + "; ".join(outside[:5]))
            cd = wc.CastTo(doc, "AssemblyDocument").ComponentDefinition
            proxies = {}

            def walk(occs, pre=""):
                for i in range(1, occs.Count + 1):
                    o = occs.Item(i)
                    proxies[pre + o.Name] = o
                    if o.SubOccurrences.Count:
                        walk(o.SubOccurrences, pre + o.Name + "/")

            def snap():
                proxies.clear()
                walk(cd.Occurrences)
                return {p: read_matrix(o) for p, o in proxies.items() if not o.Suppressed}

            def unhealthy():
                bad = []
                for x in list(doc.AllReferencedDocuments) + [doc]:
                    if x.DocumentType != 12291:
                        continue
                    cdx = wc.CastTo(x, "AssemblyDocument").ComponentDefinition
                    for i in range(1, cdx.Constraints.Count + 1):
                        c = cdx.Constraints.Item(i)
                        if c.HealthStatus not in (11778, 11784):
                            bad.append(f"{Path(x.FullFileName).name}:{c.Name}")
                return sorted(bad)

            def update_all():
                for st in (SMALL_STATION, CAMERA_STATION):
                    cd.Occurrences.ItemByName(st).Definition.Document.Update()
                doc.Update()

            def interference(movers):
                snap()
                leaves = {q: o for q, o in proxies.items() if o.SubOccurrences.Count == 0 and not o.Suppressed}
                mine = [q for q in leaves if any(q == m or q.startswith(m + "/") for m in movers)]
                pairs, failed = {}, []
                for q in sorted(mine):
                    one = app.TransientObjects.CreateObjectCollection()
                    one.Add(leaves[q])
                    rest = app.TransientObjects.CreateObjectCollection()
                    for x, o in leaves.items():
                        if x != q:
                            rest.Add(o)
                    try:
                        res = cd.AnalyzeInterference(one, rest)
                    except Exception:
                        failed.append(q)
                        continue
                    for i in range(1, res.Count + 1):
                        r = res.Item(i)
                        a, b = sorted([r.OccurrenceOne.Name, r.OccurrenceTwo.Name])
                        if a != b:
                            pairs[f"{a} | {b}"] = round(float(r.Volume), 6)
                return pairs, failed

            heart_name = next(n for n in (cd.Occurrences.Item(i).Name for i in range(1, cd.Occurrences.Count + 1)) if n.lower().startswith("heart"))
            movers = [heart_name, "mirror1_25p4mm_View2", "mirror1_25p4mm_View3", SMALL_STATION, CAMERA_STATION]
            S0 = snap()
            bad0 = unhealthy()
            log("baseline interference ...")
            I0, F0 = interference(movers)

            # 1. find each joint by a trial nudge
            lens_key = next(p for p in S0 if p.startswith(CAMERA_STATION + "/") and p.endswith("lens_camera"))
            lens0 = S0[lens_key]
            lf = optics.lens_frame({"parts": {"lens": {"matrix": lens0.tolist()}}, "optics": {"pupil_offset_cm": 0}})
            fwd_h = lf["fwd"] - lf["fwd"][1] * np.array([0, 1.0, 0])
            fwd_h /= np.linalg.norm(fwd_h)
            found = {}
            for st, names in CANDIDATES.items():
                sd = wc.CastTo(cd.Occurrences.ItemByName(st).Definition, "AssemblyComponentDefinition")
                for n in names:
                    c = sd.Constraints.Item(n)
                    p = _param(c)
                    if p is None or c.Suppressed:
                        continue
                    angle = TYPES[c.Type] == "AngleConstraint"
                    step = np.radians(1.0) if angle else 0.1
                    v0 = p.Value
                    p.Value = v0 + step
                    update_all()
                    S1 = snap()
                    p.Value = v0
                    update_all()
                    if angle:
                        for g in ("mirror1_25p4mm_View2", "mirror1_25p4mm_View3"):
                            dy = _yaw(S1[g][:3, :3] @ S0[g][:3, :3].T)
                            if abs(dy) > 0.5:
                                found[f"yaw_{g[-5:]}"] = (st, n, dy / 1.0, "deg per deg")
                    else:
                        d = S1[lens_key][:3, 3] - lens0[:3, 3]
                        if abs(d[1]) > 0.09 and np.linalg.norm(d[[0, 2]]) < 0.01:
                            found.setdefault("cam_up", (st, n, d[1] / 0.1, "cm per cm"))
                        elif abs(d @ fwd_h) > 0.09 and abs(d[1]) < 0.01:
                            found.setdefault("cam_fwd", (st, n, (d @ fwd_h) / 0.1, "cm per cm"))
            rep["joints_found"] = {k: list(v) for k, v in found.items()}
            missing = [k for k in ("yaw_View2", "yaw_View3", "cam_up", "cam_fwd") if k not in found]
            if missing:
                raise RuntimeError(f"no relationship found for {missing}")
            if np.abs(np.array([v[:3, 3] for v in snap().values()]) - np.array([v[:3, 3] for v in S0.values()])).max() > 1e-6:
                raise RuntimeError("trial nudges did not restore the assembly")

            # 2. apply
            want = {"yaw_View2": j["yaw_View2_deg"], "yaw_View3": j["yaw_View3_deg"], "cam_up": j["camera_up_cm"], "cam_fwd": j["camera_forward_cm"]}
            for k, (st, n, gain, unit) in found.items():
                sd = wc.CastTo(cd.Occurrences.ItemByName(st).Definition, "AssemblyComponentDefinition")
                c = sd.Constraints.Item(n)
                p = _param(c)
                before = p.Expression
                delta = want[k] / gain
                p.Value = p.Value + (np.radians(delta) if "deg" in unit else delta)
                rep["applied"][k] = {"relationship": f"{st}:{n}", "before": before, "after": p.Expression, "change": f"{delta:+.3f} {'deg' if 'deg' in unit else 'cm'}"}
            update_all()
            heart = cd.Occurrences.ItemByName(heart_name)
            heart.Transformation = make_matrix(app, np.array(after["parts"]["heart"]["matrix"]))
            rep["applied"]["heart"] = {"occurrence": heart_name, "rotation_deg": fit_report["heart_change"]["rotation_deg"],
                                       "centroid_shift_cm": fit_report["heart_change"]["centroid_shift_cm"]}
            update_all()

            # 3. checks
            S2 = snap()
            exp_move = [heart_name, "mirror1_25p4mm_View2", "mirror1_25p4mm_View3", SMALL_STATION + "/holder_", CAMERA_STATION + "/camera", CAMERA_STATION + "/lens_camera", CAMERA_STATION + "/mount_camera"]
            moved = {p: round(float(np.abs(S2[p] - S0[p]).max()), 4) for p in S0 if p in S2 and np.abs(S2[p] - S0[p]).max() > 1e-4}
            unexpected = {p: d for p, d in moved.items() if not any(p == e or p.startswith(e) for e in exp_move)}
            rep["checks"]["moved"] = moved
            rep["checks"]["unexpected_moves"] = unexpected
            dev = {}
            for g in ("mirror1_25p4mm_View2", "mirror1_25p4mm_View3"):
                A, B = S2[g], np.array(after["parts"][g]["matrix"])
                dev[g] = {"cm": float(np.linalg.norm(A[:3, 3] - B[:3, 3])), "deg": float(np.degrees(np.arccos(np.clip((np.trace(A[:3, :3].T @ B[:3, :3]) - 1) / 2, -1, 1))))}
            A, B = S2[lens_key], np.array(after["parts"]["lens"]["matrix"])
            dev["lens"] = {"cm": float(np.linalg.norm(A[:3, 3] - B[:3, 3])), "deg": float(np.degrees(np.arccos(np.clip((np.trace(A[:3, :3].T @ B[:3, :3]) - 1) / 2, -1, 1))))}
            rep["checks"]["vs_fit"] = dev
            bad1 = unhealthy()
            rep["checks"]["new_unhealthy"] = sorted(set(bad1) - set(bad0))
            log("interference after ...")
            I1, F1 = interference(movers)
            new = {k: v for k, v in I1.items() if k not in I0 or v > I0[k] + 1e-3}
            lang = {k: v for k, v in new.items() if heart_name in k and any(x in k for x in ("cannula", "carrier_heart", "block_aortic"))}
            rep["checks"]["interference_before"] = I0
            rep["checks"]["new_interference"] = {k: v for k, v in new.items() if k not in lang}
            rep["checks"]["heart_touches_langendorff"] = lang
            rep["checks"]["not_analysed"] = sorted(set(F0) | set(F1))
            fails = []
            if unexpected:
                fails.append("parts moved that should not have")
            if any(d["cm"] > TOL_CM or d["deg"] > TOL_DEG for d in dev.values()):
                fails.append("moved parts are not where the fit put them")
            if rep["checks"]["new_unhealthy"]:
                fails.append("relationships became unhealthy")
            if rep["checks"]["new_interference"]:
                fails.append("new interference")
            rep["checks"]["failed"] = fails
            ok = not fails and not dry_run
            if ok:
                doc.Save2(True)
            doc.Close(True)
    except Exception as e:
        rep["error"] = repr(e)
        ok = False
    rep["saved"] = ok
    if not ok:
        shutil.rmtree(dst_dir, ignore_errors=True)
        rep["note"] = "nothing saved; the copy was removed" + (" (dry run)" if dry_run else "")
    else:
        side = dst_dir / "rig_twin_optics.json"
        sc = json.loads(side.read_text(encoding="utf-8")) if side.exists() else {}
        sc.setdefault("history", []).append({"version": dst.stem, "from": src_asm.stem, "made": datetime.datetime.now().isoformat(timespec="seconds"),
                                             "fitted_to": fit_report["run"], "calibration_scale": fit_report["calibration_scale"]})
        side.write_text(json.dumps(sc, indent=1), encoding="utf-8")
        (dst_dir / "rig_twin_update_report.json").write_text(json.dumps(rep, indent=1, default=str), encoding="utf-8")
    return rep


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--experiment", required=True)
    ap.add_argument("--assembly")
    ap.add_argument("--run")
    ap.add_argument("--work", help="folder for the fit and reports (default: <experiment>/rig_twin/update_<date>)")
    ap.add_argument("--dry-run", action="store_true", help="do everything, check, then delete the copy")
    ap.add_argument("--joints", action="store_true", help="also fit the View2/View3 small-mirror turns and the camera (weakly determined; see fit.py)")
    a = ap.parse_args(argv)
    lower_own_priority()
    import pyvista as pv
    exp = discover.find_experiment(a.experiment, a.run)
    asm = Path(a.assembly) if a.assembly else discover.latest_assembly()
    work = Path(a.work) if a.work else exp.folder / "rig_twin" / f"update_{datetime.date.today().isoformat()}"
    work.mkdir(parents=True, exist_ok=True)
    print("reading", asm)
    sc = scene_mod.read_scene(asm, work / "scene_before.json")
    V = np.asarray(pv.read(str(exp.mesh_ply)).points)
    rep = fitmod.run(sc, exp, V, work / "fit.json", joints=a.joints)
    print("fit px (median per view):", {v: d["median_px"] for v, d in rep["px_full"].items()},
          "| joints", {k: round(v, 3) for k, v in rep["joints"].items()}, "| scale", round(rep["calibration_scale"], 4))
    out = write(rep, asm, exp.folder.name, dry_run=a.dry_run)
    (work / "update_report.json").write_text(json.dumps(out, indent=1, default=str), encoding="utf-8")
    print(json.dumps({k: out.get(k) for k in ("target", "saved", "error", "note", "applied")}, indent=1, default=str))
    print("checks:", json.dumps(out.get("checks", {}).get("failed"), default=str), "| vs fit", out.get("checks", {}).get("vs_fit"))
    if out.get("saved"):
        sc2 = scene_mod.read_scene(out["target"], work / "scene_after.json")
        f2 = fitmod.Fit(sc2, exp, V)
        f2.signs = {v: np.array(m, float) for v, m in rep["image_axis_signs"].items()}
        x = np.array([rep["x"][k] for k in fitmod.NAMES])
        for k in ("yaw_View2", "yaw_View3", "cam_up", "cam_fwd"):
            x[fitmod.NAMES.index(k)] = 0.0
        print("written assembly, px (median per view):", {v: d["median_px"] for v, d in f2.per_view_px(x).items()})
        m = f2.glass_margins(f2.scene_at(x), x)
        print("written assembly, smallest glass margin (cm):", round(min(m.values()), 3), min(m, key=m.get))
    return out


if __name__ == "__main__":
    main()
