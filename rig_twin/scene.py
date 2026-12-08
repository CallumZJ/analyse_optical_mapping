"""Read the parts that matter from an assembly into a plain JSON scene (no Inventor needed later).

Kept: every mirror glass (top-level occurrences named mirror<k>_<size>_View<n>), the camera
lens, the camera body, the heart and the cannula - each with its world transform (cm), its part
file and its local bounding box. The optics that are not CAD geometry (entrance-pupil offset,
focal length in px) come from the sidecar rig_twin_optics.json next to the assembly.
"""
from __future__ import annotations

import datetime
import hashlib
import json
from pathlib import Path

import numpy as np

from .inventor import hidden_inventor, read_matrix

DEFAULT_OPTICS = {"pupil_offset_cm": 5.0991, "focal_px": 7935.46,
                  "note": "default: v3.4 fit (entrance pupil behind the lens front; focal from the cube calibration fit)"}


def optics_sidecar(assembly: Path) -> dict:
    p = Path(assembly).with_name("rig_twin_optics.json")
    if p.exists():
        return json.loads(p.read_text(encoding="utf-8"))
    return dict(DEFAULT_OPTICS, source="default (no rig_twin_optics.json beside the assembly)")


def _local_box(occ):
    try:
        b = occ.Definition.RangeBox
        return [b.MinPoint.X, b.MinPoint.Y, b.MinPoint.Z], [b.MaxPoint.X, b.MaxPoint.Y, b.MaxPoint.Z]
    except Exception:
        return None, None


def _world_box(occ):
    b = occ.RangeBox
    return [b.MinPoint.X, b.MinPoint.Y, b.MinPoint.Z], [b.MaxPoint.X, b.MaxPoint.Y, b.MaxPoint.Z]


def read_scene(assembly, out_json=None) -> dict:
    assembly = Path(assembly)
    parts = {}
    joints = {}
    with hidden_inventor() as app:
        doc = app.Documents.Open(str(assembly), False)
        import win32com.client as wc
        cd = wc.CastTo(doc, "AssemblyDocument").ComponentDefinition

        def record(occ, key, role):
            lmin, lmax = _local_box(occ)
            wmin, wmax = _world_box(occ)
            parts[key] = {"role": role, "occurrence": occ.Name,
                          "part_file": occ.ReferencedDocumentDescriptor.FullDocumentName,
                          "matrix": read_matrix(occ).tolist(), "local_min": lmin, "local_max": lmax,
                          "box_min": wmin, "box_max": wmax}

        def walk(occs, depth=0):
            for i in range(1, occs.Count + 1):
                o = occs.Item(i)
                if o.Suppressed:
                    continue
                fn = Path(o.ReferencedDocumentDescriptor.FullDocumentName).name.lower()
                name = o.Name
                if depth == 0 and name.lower().startswith("mirror") and "view" in name.lower():
                    record(o, name, "mirror")
                elif depth == 0 and name.lower().startswith("heart"):
                    record(o, "heart", "heart")
                elif "do-5095" in fn:
                    record(o, "lens", "lens")
                elif "andor" in fn or "zyla" in fn:
                    record(o, "camera", "camera")
                elif fn.startswith("cannula"):
                    record(o, "cannula", "cannula")
                elif name.startswith("post_mirror1_25p4mm"):
                    joints["small_mirror_post"] = read_matrix(o)[:3, 3].tolist()  # the holders turn about its vertical axis
                if o.SubOccurrences.Count and depth < 3:
                    walk(o.SubOccurrences, depth + 1)

        walk(cd.Occurrences)
        doc.Close(True)
    scene = {"assembly": str(assembly),
             "assembly_saved": datetime.datetime.fromtimestamp(assembly.stat().st_mtime).isoformat(timespec="seconds"),
             "assembly_sha256": hashlib.sha256(assembly.read_bytes()).hexdigest(),
             "read_at": datetime.datetime.now().isoformat(timespec="seconds"),
             "units": "cm, Inventor world frame (Y up)",
             "optics": optics_sidecar(assembly),
             "parts": parts, "joints": joints}
    missing = [k for k in ("heart", "lens", "camera") if k not in parts]
    if missing:
        raise RuntimeError(f"{assembly.name}: could not find {missing}")
    if out_json:
        Path(out_json).write_text(json.dumps(scene, indent=1), encoding="utf-8")
    return scene


def mirrors(scene) -> dict:
    return {k: v for k, v in scene["parts"].items() if v["role"] == "mirror"}


if __name__ == "__main__":
    import sys
    from .discover import latest_assembly
    asm = Path(sys.argv[1]) if len(sys.argv) > 1 else latest_assembly()
    s = read_scene(asm, sys.argv[2] if len(sys.argv) > 2 else None)
    print(asm, len(mirrors(s)), "mirrors;", sorted(s["parts"]))
