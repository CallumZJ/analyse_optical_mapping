# rig_twin — the rig's digital twin, from real experiment data

Reads the latest Inventor assembly (`Panoramic_Mapping_System_vX.Y.iam` under
`E:/R_pan/2 Workshop/PanoramicCADV2_v2/*/`) and an experiment folder, then makes the two rig
figures (**canon** and **idealised**) from the real data. Later stages will update the
assembly from the experiment; see "Planned" below.

## Use

From MATLAB:

```matlab
addpath('D:\Work\coding\optical_mapping\optical-mapping-analysis\rig_twin')
out = rig_twin_figures('E:\R_pan\1 Data\2026-07-31');                 % latest assembly, newest run
out = rig_twin_figures('E:\R_pan\1 Data\2026-07-31', '--reuse');      % re-compose without Inventor
```

From a shell:

```
python -m rig_twin.figures --experiment "E:/R_pan/1 Data/2026-07-31" [--assembly X.iam] [--run RUN_ID]
       [--out DIR] [--frames mean25|<frame>] [--heart-scale 2.5] [--azimuth 160 --elevation 12]
```

The default output folder is `<experiment>/rig_twin/<date>_<assembly version>/`. It holds:
- `rig_figure_{canon,idealised}.png` (3600×2316, 300 dpi) and `_300dpi.pdf`;
- a `.json` record of each figure: the assembly and its sha256, the traced ray polylines, the
  mirrors hit, the lens order, the ROIs, the render camera, and the caption facts;
- `scene.json` and `render/` (the Inventor render, the heart layers, and the camera), so you can
  re-compose with `--reuse`.

## What is computed, and from where

| Figure element | Source |
|---|---|
| Mirrors, camera, lens | the assembly's world transforms (hidden private Inventor, read only) |
| Heart | the run's `outputs/mesh-cleanup.ply`, placed with the assembly's `heart` transform |
| Light paths | chief rays from the heart centroid, reflected at each mirror plane of the view's chain (`mirror<k>_…_View<n>`, k = 1 next to the lens), ending at the lens; hidden where glass lies in front of them; where two paths cross, the one nearer the viewer is drawn on top (per-pixel depth test, anti-aliased) |
| Bottom strip | the recording's FITS file (mean of 25 frames), shown in the app frame (rows flipped), with ROIs from the newest `regions_*.json` |


Optics that are not CAD geometry (the entrance-pupil offset and the focal length) live in
`rig_twin_optics.json` beside the assembly. Copy it forward when you save a new version.

**Idealised** keeps the same mirror bounces but spreads the lens entries evenly over the lens
face, in their traced order, and draws the heart enlarged. The caption says it is schematic.

## Resources

- Inventor runs hidden through `DispatchEx` at BELOW_NORMAL priority. Only processes it started
  itself are ever closed. It never saves, so an open Inventor window is safe.
- The Python process lowers its own priority as well.

## Updating the assembly from an experiment

```
python -m rig_twin.update --experiment "E:/R_pan/1 Data/2026-07-31" [--assembly X.iam] [--dry-run] [--work DIR]
```

**The fit** (`fit.py`) uses the reconstruction's COLMAP model. It is in the mesh's own frame
and has one image per view and motor angle; frame_0001 is the OM recording's angle. Each mesh
point goes through that image's camera into raw FITS pixels, using the run's flips, the
OM-vs-reconstruction shift and the ROI (the same recipe as the v3.4 alignment). The assembly,
traced through its mirror chains, has to put the point at the same pixel.

The calibration cameras are not used. They are in the calibration's own frame, and the motor has
turned the heart since.

| Part | Treatment |
|---|---|
| Heart | rigid pose (6 DOF); the Langendorff stays |
| Reconstruction scale | one factor; reported, the heart part is not rescaled |
| Lens centre | where the lens axis meets the frame; prior 10 px |
| View2/View3 25.4 mm mirrors, camera | fitted only with `--joints` (see the July finding below) |
| 50.8 mm mirrors, bath | fixed |
| LEDs | not in the data, so they are not touched |

**Glass condition:** each view's chief ray from the heart centroid has to land at least 3 mm
inside the edge of each of its mirrors.

**The write** (`update.py`):
- It copies the source version to `vX.(Y+1)_<experiment>` and moves parts through the rig's real
  adjustments:
  - each holder's angle relationship to its mount;
  - the camera mount's relationship to its rail (height);
  - the camera's flush relationship to its mount (forward/back);
  - the heart's own transform.
- Each relationship is identified by a trial nudge before it is used.
- It saves only if every check passes: the parts land where the fit put them, nothing else moved,
  no relationship became unhealthy, and no new interference appeared. Otherwise the copy is deleted.
- It writes `rig_twin_update_report.json` beside the new assembly and appends to the history in
  `rig_twin_optics.json`.
- The figures then use the new version automatically (it is the latest).

### 2026-07-31 against v3.12 (no new version written)

Median px per view, at about 0.13 mm/px:

| | View1 | View2 | View3 | View4 |
|---|---|---|---|---|
| v3.12 as it is | 18 | 15 | 5 | 23 |
| Heart only | 13 | 13 | 8 | 23 |

- **Heart only:** it moves 0.5 mm and turns 2.7°, which confirms the v3.4 alignment.
- **With `--joints`:** a small-mirror turn and a sideways heart shift change the views almost the
  same way. The fit then moves the heart 1.5–3.4 cm to gain a few px, so the joints are opt-in.
