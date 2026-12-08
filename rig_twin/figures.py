"""Make the canon and idealised rig figures for an experiment, from the latest assembly.

    python -m rig_twin.figures --experiment "E:/R_pan/1 Data/2026-07-31" [--assembly X.iam]
                               [--run RUN_ID] [--out DIR] [--frames mean25]
                               [--heart-scale 2.5] [--azimuth 160 --elevation 12]

Everything heavy runs at below-normal priority; Inventor runs hidden in its own private process
(the user's Inventor window is never touched, the assembly is only read).
Output: <out>/rig_figure_canon.{png,_300dpi.pdf,json} and rig_figure_idealised.* plus the
intermediate scene/render files, so a figure can be re-composed without Inventor (--reuse).
"""
from __future__ import annotations

import argparse
import datetime
import json
from pathlib import Path

import numpy as np

from . import compose, discover, optics, render, scene as scene_mod, strip
from .inventor import lower_own_priority


def _mesh_world(sc, ply):
    import pyvista as pv
    return optics.heart_points_world(sc, np.asarray(pv.read(str(ply)).points))


def facts_for(exp, sc, V, heart_scale):
    calib_dir = exp.run / "inputs" / "calibration" if exp.run else None
    cal = json.loads((calib_dir / "calibration.json").read_text(encoding="utf-8")) if calib_dir else {}
    verdict = json.loads((calib_dir / "verdict.json").read_text(encoding="utf-8")) if calib_dir else {}
    px = json.loads(exp.pixel_size_json.read_text(encoding="utf-8")) if exp.pixel_size_json else {}
    lens = sc["parts"]["lens"]
    lens_r = float(np.max(np.array(lens["local_max"])[1:] - np.array(lens["local_min"])[1:]) / 2)
    ext = (V.max(0) - V.min(0)) * 10  # mm, world axes
    mmpx = {v["view"].capitalize().replace("view", "View"): v["median_mm_per_px"] for v in px.get("views", [])}
    rmse = cal.get("residual", {}).get("rmse_px")
    tgt = cal.get("target", {})
    date = exp.folder.name
    rec = exp.om_recording.stem if exp.om_recording else "?"
    asm = Path(sc["assembly"])
    common = (f"Assembly {asm.stem.replace('Panoramic_Mapping_System_', '')} ({asm.parent.name}); "
              f"heart mesh from reconstruction run {exp.run.name if exp.run else '?'}, placed with the assembly's heart "
              f"transform.")
    left_canon = (f"Canon: chief rays from the heart centroid through each view's mirror chain to the lens entrance "
                  f"pupil (law of reflection at each mirror), at true scale (heart extent {ext[0]:.0f} x {ext[1]:.0f} x {ext[2]:.0f} mm). " + common +
                  f"\nBottom: recording {date} {rec}, app frame, with the ROIs the views were cut with.")
    left_ideal = (f"Idealised (schematic): the same mirror bounces; lens entries spread evenly over the lens face "
                  f"in their traced order and the heart drawn {heart_scale:g}x enlarged so the four views read apart. " + common +
                  f"\nBottom: recording {date} {rec}, app frame.")
    right = (f"Calibration {px.get('calibration_id', exp.calibration_id)}: {tgt.get('type', '?')} target, edge "
             f"{tgt.get('edge_mm', '?')} mm, rmse {rmse:.2f} px; verdict {verdict.get('status', '?')}"
             + (f" ({len(verdict.get('warnings', []))} warning(s), see verdict.json)" if verdict.get('warnings') else "") +
             ".\nmm per OM pixel (median, at the heart): " +
             ", ".join(f"{k} {v:.3f}" for k, v in sorted(mmpx.items())) +
             f".\nEntrance pupil {sc['optics']['pupil_offset_cm']:.2f} cm behind the lens front ({sc['optics'].get('source', '').split(' (')[0]}).")
    return {"_heart_world": V, "lens_radius_cm": lens_r, "experiment_label": date,
            "caption_left_canon": left_canon, "caption_left_idealised": left_ideal, "caption_right": right,
            "heart_extent_mm": ext.tolist(), "mm_per_px": mmpx, "calibration_rmse_px": rmse,
            "verdict": verdict.get("status"), "recording": rec}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--experiment", required=True)
    ap.add_argument("--assembly")
    ap.add_argument("--run")
    ap.add_argument("--regions")
    ap.add_argument("--out")
    ap.add_argument("--frames", default="mean25")
    ap.add_argument("--heart-scale", type=float, default=2.5)
    ap.add_argument("--azimuth", type=float, default=160.0)
    ap.add_argument("--elevation", type=float, default=12.0)
    ap.add_argument("--leds", action="store_true", help="draw an LEDs circle joined to the heart, where every view's light starts")
    ap.add_argument("--reuse", action="store_true", help="reuse scene.json and the Inventor render in --out if present")
    a = ap.parse_args(argv)
    lower_own_priority()

    exp = discover.find_experiment(a.experiment, a.run, a.regions)
    if not (exp.mesh_ply and exp.om_recording and exp.regions):
        raise SystemExit(f"incomplete experiment: {json.dumps(exp.summary(), indent=1)}")
    asm = Path(a.assembly) if a.assembly else discover.latest_assembly()
    stamp = datetime.date.today().isoformat()
    out = Path(a.out) if a.out else exp.folder / "rig_twin" / f"{stamp}_{asm.stem.split('_')[-1]}"
    out.mkdir(parents=True, exist_ok=True)
    rdir = out / "render"

    sj = out / "scene.json"
    if a.reuse and sj.exists():
        sc = json.loads(sj.read_text(encoding="utf-8"))
    else:
        print("reading", asm)
        sc = scene_mod.read_scene(asm, sj)
    meta_p = rdir / "scene_meta.json"
    if a.reuse and meta_p.exists() and (rdir / "scene_raw.png").exists():
        meta = json.loads(meta_p.read_text(encoding="utf-8"))
    else:
        print("rendering rig (hidden Inventor)")
        meta = render.render_rig(sc, rdir, a.azimuth, a.elevation)
    render.render_heart(sc, exp.mesh_ply, meta, rdir / "heart_layer.png")
    render.render_heart(sc, exp.mesh_ply, meta, rdir / "heart_layer_idealised.png", scale=a.heart_scale)

    img, finfo = strip.om_frame(exp.om_recording, a.frames if not str(a.frames).isdigit() else int(a.frames))
    rois = discover.roi_by_view(exp.regions)
    V = _mesh_world(sc, exp.mesh_ply)
    facts = facts_for(exp, sc, V, a.heart_scale)
    facts["om_frames"] = finfo
    facts["heart_scale"] = a.heart_scale
    facts["experiment"] = exp.summary()
    for kind in ("canon", "idealised"):
        layer = rdir / ("heart_layer.png" if kind == "canon" else "heart_layer_idealised.png")
        rec = compose.build(kind, sc, meta, rdir, strip.levels(img), rois, facts, out / f"rig_figure_{kind}.png",
                            heart_layer=layer, leds=a.leds)
        miss = [v for v, p in rec["paths"].items() if not all(p["hits_inside_glass"])]
        print(kind, "->", rec["png"], "| lens order", rec["lens_order_top_to_bottom"],
              "| rays off glass:", miss or "none")
    return out


if __name__ == "__main__":
    main()
