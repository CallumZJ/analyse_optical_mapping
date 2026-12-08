"""Render the rig for a figure.

1. Inventor (hidden, private, low priority): a temporary assembly holding only the mirror glass,
   the camera and the lens, each placed at its world transform from the scene. The real assembly
   is not opened for writing and nothing is saved. Output: scene_raw.png (parts) and
   plate_empty.png (the same view, nothing shown) for background keying, plus scene_meta.json
   (the exact camera, for projecting light paths onto the image).
2. The heart: the reconstruction mesh placed with the assembly's heart transform and rendered
   with pyvista through the same camera -> heart_layer.png (RGBA).
"""
from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np

from .inventor import hidden_inventor, make_matrix

PLATE_RGB = (190, 194, 198)
CAMERA_RGB = (48, 50, 54)   # camera and lens drawn dark so they stand out from the mirror plates


def corners(p):
    lo, hi = np.array(p["local_min"]), np.array(p["local_max"])
    pts = np.array([[x, y, z, 1.0] for x in (lo[0], hi[0]) for y in (lo[1], hi[1]) for z in (lo[2], hi[2])])
    return (pts @ np.array(p["matrix"]).T)[:, :3]


def project(points, meta):
    p = np.asarray(points, float)
    d = p - np.asarray(meta["eye"])
    x, y, z = d @ np.asarray(meta["right"]), d @ np.asarray(meta["up"]), d @ np.asarray(meta["fwd"])
    f = meta["focal_px"]
    return np.stack([meta["W"] / 2 + f * x / z, meta["H"] / 2 - f * y / z], -1), z


def view_pose(parts, azimuth=160.0, elevation=12.0, W=3600, H=3000, angle=32.0, fill=0.72):
    """Perspective camera looking at the parts, framed to fill the image."""
    az, el = np.radians([azimuth, elevation])
    outward = np.array([math.cos(az) * math.cos(el), math.sin(el), math.sin(az) * math.cos(el)])
    fwd = -outward
    right = np.cross(fwd, [0.0, 1.0, 0.0])
    right /= np.linalg.norm(right)
    up = np.cross(right, fwd)
    pts = np.concatenate([corners(p) for p in parts])
    c = (pts.min(0) + pts.max(0)) / 2
    focal = H / (2 * math.tan(math.radians(angle) / 2))
    local = (pts - c) @ np.stack([right, up, outward]).T
    dist = float(np.max(np.maximum(np.abs(local[:, 0]) * focal / (W * fill / 2), np.abs(local[:, 1]) * focal / (H * fill / 2)) + local[:, 2]))
    meta = dict(W=W, H=H, right=right.tolist(), up=up.tolist(), fwd=fwd.tolist(), focal_px=focal,
                perspective_angle_rad=math.radians(angle), azimuth_deg=azimuth, elevation_deg=elevation)
    for _ in range(5):
        meta.update(eye=(c + dist * outward).tolist(), target=c.tolist())
        pp, _ = project(pts, meta)
        off = (pp.min(0) + pp.max(0)) / 2 - np.array([W / 2, H / 2])
        c = c + right * off[0] * dist / focal - up * off[1] * dist / focal
    meta.update(eye=(c + dist * outward).tolist(), target=c.tolist(), eye_distance_cm=dist)
    return meta


def render_rig(scene, out_dir, azimuth=160.0, elevation=12.0, W=3600, H=3000):
    import win32com.client as wc
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    keep = [p for p in scene["parts"].values() if p["role"] in ("mirror", "camera", "lens")]
    meta = view_pose(keep, azimuth, elevation, W, H)
    with hidden_inventor() as app:
        doc = app.Documents.Add(12291, app.FileManager.GetTemplateFile(12291, 8962), True)
        asm = wc.CastTo(doc, "AssemblyDocument")
        cd = asm.ComponentDefinition
        plate = asm.Assets.Add(wc.constants.kAssetTypeAppearance, "Generic", "RigTwinPlate", "rig_twin plate")
        wc.CastTo(plate.Item("generic_diffuse"), "ColorAssetValue").Value = app.TransientObjects.CreateColor(*PLATE_RGB)
        for key in ("generic_is_metal",):
            try:
                wc.CastTo(plate.Item(key), "BooleanAssetValue").Value = True
            except Exception:
                pass
        body = asm.Assets.Add(wc.constants.kAssetTypeAppearance, "Generic", "RigTwinCamera", "rig_twin camera")
        wc.CastTo(body.Item("generic_diffuse"), "ColorAssetValue").Value = app.TransientObjects.CreateColor(*CAMERA_RGB)
        for key, val in (("generic_reflectivity_at_0deg", 0.0), ("generic_reflectivity_at_90deg", 0.0), ("generic_glossiness", 0.0)):
            try:
                wc.CastTo(body.Item(key), "FloatAssetValue").Value = val   # matte, so the lit face stays dark too
            except Exception:
                pass
        for p in keep:
            occ = cd.Occurrences.Add(p["part_file"], make_matrix(app, np.array(p["matrix"])))
            occ.Grounded = True
            if p["role"] == "mirror":
                occ.Appearance = plate  # an override in this temporary assembly only
            elif p["role"] in ("camera", "lens"):
                occ.Appearance = body
        for coll in ("WorkPlanes", "WorkAxes", "WorkPoints"):
            for o in getattr(cd, coll):
                o.Visible = False
        doc.Update2(True)
        view = doc.Views.Item(1)
        for attr in ("ShowGroundPlane", "ShowGroundShadows", "ShowGroundReflections", "ShowObjectShadows", "ShowAmbientShadows"):
            try:
                setattr(view, attr, False)
            except Exception:
                pass
        view.DisplayMode = wc.constants.kShadedRendering
        tg = app.TransientGeometry
        cam = view.Camera
        cam.Perspective = True
        cam.PerspectiveAngle = meta["perspective_angle_rad"]
        cam.Eye = tg.CreatePoint(*meta["eye"])
        cam.Target = tg.CreatePoint(*meta["target"])
        cam.UpVector = tg.CreateUnitVector(*meta["up"])
        dist = float(np.linalg.norm(np.array(meta["eye"]) - np.array(meta["target"])))
        ext_h = 2 * dist * math.tan(meta["perspective_angle_rad"] / 2)
        cam.SetExtents(ext_h * W / H, ext_h)
        cam.ApplyWithoutTransition()
        view.Update()
        view.SaveAsBitmap(str(out_dir / "scene_raw.png"), W, H)
        for occ in cd.Occurrences:
            occ.Visible = False
        view.Update()
        view.SaveAsBitmap(str(out_dir / "plate_empty.png"), W, H)
        cam = view.Camera
        meta.update(eye=[cam.Eye.X, cam.Eye.Y, cam.Eye.Z], target=[cam.Target.X, cam.Target.Y, cam.Target.Z],
                    up=[cam.UpVector.X, cam.UpVector.Y, cam.UpVector.Z])
        ew, eh = cam.GetExtents()
        dist = float(np.linalg.norm(np.array(meta["eye"]) - np.array(meta["target"])))
        # what Inventor actually drew: the view height eh (cm) at the target distance fills H px
        # (the wider of the two image sides is fitted; use the binding one)
        f_h, f_w = H * dist / eh, W * dist / ew
        meta.update(inventor_extents_cm=[ew, eh], focal_px=min(f_h, f_w),
                    perspective_angle_rad=2 * math.atan(H / (2 * min(f_h, f_w))))
        fwd = np.array(meta["target"]) - np.array(meta["eye"])
        fwd /= np.linalg.norm(fwd)
        up = np.array(meta["up"]) - (np.array(meta["up"]) @ fwd) * fwd
        up /= np.linalg.norm(up)
        meta.update(fwd=fwd.tolist(), up=up.tolist(), right=np.cross(fwd, up).tolist())
        doc.Close(True)  # temporary: never saved
    (out_dir / "scene_meta.json").write_text(json.dumps(meta, indent=1), encoding="utf-8")
    return meta


def render_heart(scene, mesh_ply, meta, out_png, colour=(0.78, 0.30, 0.28), scale=1.0):
    """scale != 1 enlarges the heart about its centroid (schematic figures only)."""
    import pyvista as pv
    from .optics import heart_points_world
    mesh = pv.read(str(mesh_ply))
    P = heart_points_world(scene, np.asarray(mesh.points))
    c = P.mean(0)
    mesh.points = c + scale * (P - c)
    mesh = mesh.extract_surface(algorithm="dataset_surface").compute_normals(auto_orient_normals=True, consistent_normals=True)
    W, H = int(meta["W"]), int(meta["H"])
    pl = pv.Plotter(off_screen=True, window_size=(W, H))
    pl.add_mesh(mesh, color=colour, smooth_shading=True, specular=0.25, specular_power=18, diffuse=0.85, ambient=0.5)
    pl.remove_all_lights()
    key = pv.Light(light_type="headlight")
    key.intensity = 1.0
    pl.add_light(key)
    fill = pv.Light(position=(np.array(meta["eye"]) + 120 * np.array(meta["up"])).tolist(), focal_point=meta["target"], light_type="scene light")
    fill.intensity = 0.35
    pl.add_light(fill)
    pl.set_background((1.0, 1.0, 1.0))
    pl.camera.position = tuple(meta["eye"])
    pl.camera.focal_point = tuple(meta["target"])
    pl.camera.up = tuple(meta["up"])
    pl.camera.view_angle = float(np.degrees(meta["perspective_angle_rad"]))
    try:
        pl.enable_anti_aliasing("ssaa")
    except Exception:
        pass
    img = pl.screenshot(transparent_background=True, return_img=True)
    pl.close()
    from PIL import Image
    Image.fromarray(img).save(out_png)
    return out_png
