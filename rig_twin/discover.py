"""Find everything a figure or an assembly update needs, from an experiment folder.

An experiment folder (e.g. E:/R_pan/1 Data/2026-07-31) holds:
  <recording>.fits                      raw optical-mapping recordings (frames x 400 x 2000)
  <anything>/regions_<recording>.json   ROI bounds per view (app frame), written by the MATLAB app
  <recording>[_NN].matom/reconstruction/runs/<run_id>/
      manifest.json                     calibration id, FOV mapping, inputs
      outputs/mesh-cleanup.ply          heart mesh (mm)
      outputs/metric/pixel_size.json    mm per OM pixel per view
      stages/image_undistorter/dense/sparse   COLMAP model (mm)
The newest run (by run id time stamp) wins unless one is given.
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass, field, asdict
from pathlib import Path

WORKSHOP = Path(r"E:/R_pan/2 Workshop/PanoramicCADV2_v2")
ASM_RE = re.compile(r"Panoramic_Mapping_System_v(\d+)\.(\d+)\.iam$", re.I)


def latest_assembly(root: Path = WORKSHOP) -> Path:
    """Highest Panoramic_Mapping_System_vX.Y.iam under root/<folder>/ (one level down)."""
    best = None
    for p in root.glob("*/Panoramic_Mapping_System_v*.iam"):
        m = ASM_RE.search(p.name)
        if not m or "preview" in p.parent.name.lower():
            continue
        key = (int(m.group(1)), int(m.group(2)))
        if best is None or key > best[0]:
            best = (key, p)
    if best is None:
        raise FileNotFoundError(f"no Panoramic_Mapping_System_vX.Y.iam under {root}")
    return best[1]


def assembly_version(path: Path) -> tuple[int, int]:
    m = ASM_RE.search(Path(path).name)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)


@dataclass
class Experiment:
    folder: Path
    run: Path | None = None
    manifest: dict = field(default_factory=dict)
    mesh_ply: Path | None = None
    pixel_size_json: Path | None = None
    sparse_model: Path | None = None
    calibration_id: str | None = None
    calibration_files: list = field(default_factory=list)
    regions_json: Path | None = None
    regions: dict = field(default_factory=dict)
    om_recording: Path | None = None
    om_cut_folder: Path | None = None
    reconstruction_cut_folder: Path | None = None

    def summary(self) -> dict:
        d = asdict(self)
        d.pop("manifest")
        d.pop("regions")
        return {k: (str(v) if isinstance(v, Path) else v) for k, v in d.items()}


def _runs(folder: Path):
    for manifest in folder.glob("*.matom/reconstruction/runs/*/manifest.json"):
        yield manifest.parent


def find_experiment(folder, run=None, regions=None) -> Experiment:
    folder = Path(folder)
    exp = Experiment(folder=folder)
    runs = sorted(_runs(folder), key=lambda p: p.name)
    if run:
        runs = [r for r in runs if r.name == run or str(r) == str(run)]
    if runs:
        exp.run = runs[-1]
        exp.manifest = json.loads((exp.run / "manifest.json").read_text(encoding="utf-8"))
        out = exp.run / "outputs"
        exp.mesh_ply = out / "mesh-cleanup.ply" if (out / "mesh-cleanup.ply").exists() else None
        pj = out / "metric" / "pixel_size.json"
        exp.pixel_size_json = pj if pj.exists() else None
        sp = exp.run / "stages" / "image_undistorter" / "dense" / "sparse"
        exp.sparse_model = sp if sp.exists() else None
        exp.calibration_id = exp.manifest.get("pipeline", {}).get("calibration", {}).get("id")
        exp.calibration_files = [str(p) for p in (exp.run / "inputs" / "calibration").rglob("*.json")]
    # ROIs: the newest regions_*.json anywhere in the experiment folder (or the one given)
    cands = [Path(regions)] if regions else sorted(folder.rglob("regions_*.json"), key=lambda p: p.stat().st_mtime)
    if cands:
        exp.regions_json = cands[-1]
        exp.regions = json.loads(exp.regions_json.read_text(encoding="utf-8"))
        rec = exp.regions_json.stem.replace("regions_", "")
        fits = folder / f"{rec}.fits"
        exp.om_recording = fits if fits.exists() else None
        cut = exp.regions_json.parent / f"cut_tiffs_om_{rec}"
        exp.om_cut_folder = cut if cut.exists() else None
        rc = sorted(exp.regions_json.parent.glob("cut_tiffs_reconstruction_*"))
        exp.reconstruction_cut_folder = rc[-1] if rc else None
    return exp


def roi_by_view(regions: dict) -> dict:
    """{'View1': (r1, c1, r2, c2), ...} in the app frame (flip(fitsread, 1)), 1-based inclusive.
    Row N of region_bounds_src is cut prefix viewN; regions['view_order'][N-1] names its physical view."""
    order = regions.get("view_order") or [f"view{i + 1}" for i in range(len(regions["region_bounds_src"]))]
    out = {}
    for bounds, name in zip(regions["region_bounds_src"], order):
        out["View" + name.lower().replace("view", "")] = tuple(int(v) for v in bounds)
    return out


if __name__ == "__main__":
    import sys
    e = find_experiment(sys.argv[1] if len(sys.argv) > 1 else r"E:/R_pan/1 Data/2026-07-31")
    print(json.dumps(e.summary(), indent=1))
    print("ROIs:", roi_by_view(e.regions) if e.regions else None)
    print("latest assembly:", latest_assembly())
