"""Compose the canon and idealised figures (layout of the v28/v29 figures, everything computed).

canon:     chief rays from the heart's centroid to the lens entrance pupil, traced through the
           assembly's mirror glass (law of reflection at every mirror); the heart at true scale.
idealised: the same mirror bounces, the lens entries spread evenly over the lens face so the four
           views read apart, the heart enlarged (schematic; recorded in the figure's JSON).
Rays are hidden where real glass lies in front of them (depth test against each mirror plate).
"""
from __future__ import annotations

import datetime
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from matplotlib.path import Path as MplPath
from scipy.spatial import ConvexHull

from . import optics
from .render import corners, project

COLORS = {1: (230, 159, 0), 2: (215, 25, 28), 3: (0, 114, 178), 4: (0, 158, 115)}       # Okabe-Ito, View2 red (owner's choice); as the layout figure
TEXT_ON_WHITE = {1: (154, 106, 0), 2: (165, 15, 21), 3: (0, 76, 119), 4: (0, 106, 77)}  # >= 4.5:1 on white
TEXT_ON_BLACK = {1: (240, 190, 70), 2: (255, 120, 120), 3: (86, 180, 233), 4: (60, 200, 160)}  # >= 4.5:1 on black
W, H = 3600, 2316  # rig above, the 3480 x 696 OM strip below


def font(size):
    for name in ("arialbd.ttf", "Arial Bold.ttf", "DejaVuSans-Bold.ttf", "arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def key_background(scene, plate):
    raw = np.asarray(scene.convert("RGB")).astype(np.float32)
    bg = np.asarray(plate.convert("RGB")).astype(np.float32)
    alpha = np.clip(np.max(np.abs(raw - bg), axis=2) / 24.0, 0, 1)[..., None]
    fg = (raw - (1 - alpha) * bg) / np.maximum(alpha, 1e-6)
    out = np.clip(alpha * np.clip(fg, 0, 255) + (1 - alpha) * 255, 0, 255).astype(np.uint8)
    return Image.fromarray(out), alpha[..., 0]


def content_box(alpha, extra=None, pad=35):
    m = alpha > 0.03
    if extra is not None:
        m |= extra
    yy, xx = np.where(m)
    return (max(0, int(xx.min()) - pad), max(0, int(yy.min()) - pad),
            min(m.shape[1], int(xx.max()) + pad + 1), min(m.shape[0], int(yy.max()) + pad + 1))


class Occluders:
    """Mirror plates as projected convex hulls + their mid-plane, for a per-pixel depth test."""

    def __init__(self, scene, meta):
        self.meta = meta
        self.items = []
        for name, p in scene["parts"].items():
            if p["role"] != "mirror":
                continue
            uv, _ = project(corners(p), meta)
            try:
                hull = uv[ConvexHull(uv).vertices]
            except Exception:
                hull = uv
            M = np.array(p["matrix"], float)
            c = (np.array(p["box_min"]) + np.array(p["box_max"])) / 2
            self.items.append((name, MplPath(hull), c, optics.unit(M[:3, 2])))

    def hidden(self, P, uv, allow=()):
        eye = np.array(self.meta["eye"])
        d = P - eye
        dist = np.linalg.norm(d)
        u = d / dist
        for name, path, c, n in self.items:
            if name in allow or not path.contains_point(uv):
                continue
            den = u @ n
            if abs(den) < 1e-9:
                continue
            t = ((c - eye) @ n) / den
            if 0 < t < dist - 0.4:
                return True
        return False


def trace_path(poly_world, mirror_names, occl, to_canvas, step_cm=0.25):
    """Sample a light path, drop the parts hidden behind glass; return canvas runs of (x, y, depth)."""
    pts, own = [], []
    # A path may show over the mirror it strikes only where the viewer sees that mirror's reflecting face;
    # where the viewer sees the back of the plate, the plate hides the path up to the hit point.
    eye = np.array(occl.meta["eye"])
    planes = {nm: (c, nv) for nm, _, c, nv in occl.items}
    front = set()
    for k, nm in enumerate(mirror_names):
        if nm not in planes:
            continue
        c, nv = planes[nm]
        hit = poly_world[k + 1]
        side_ray = np.sign((poly_world[k] - hit) @ nv)
        if np.sign((eye - c) @ nv) == side_ray:
            front.add(nm)
    for i in range(len(poly_world) - 1):
        a, b = poly_world[i], poly_world[i + 1]
        n = max(40, int(np.linalg.norm(b - a) / step_cm))
        allow = set()
        if 1 <= i <= len(mirror_names):
            allow.add(mirror_names[i - 1])
        if 0 <= i < len(mirror_names):
            allow.add(mirror_names[i])
        allow &= front
        for t in np.linspace(0, 1, n, endpoint=(i == len(poly_world) - 2)):
            pts.append(a + t * (b - a))
            own.append(allow)
    pts = np.array(pts)
    uv_img, depth = project(pts, occl.meta)
    vis = np.array([not occl.hidden(P, q, allow=a) for P, q, a in zip(pts, uv_img, own)])
    cv = to_canvas(pts)
    runs, run = [], []
    for k in range(len(pts)):
        if vis[k]:
            run.append((cv[k][0], cv[k][1], float(depth[k])))
        elif run:
            runs.append(run)
            run = []
    if run:
        runs.append(run)
    longest = max(runs, key=len) if runs else [(cv[len(cv) // 2][0], cv[len(cv) // 2][1], 0.0)]
    return cv, float(1 - vis.mean()), runs, longest


def paint_paths(canvas, paths, line_w=8, halo_w=14, ss=3):
    """Draw light paths with a per-pixel depth test: where two paths cross, the one nearer the
    viewer is drawn on top, with its white halo cutting the one behind. Rasterised at ss x
    resolution inside the paths' bounding box, then averaged down (anti-aliased)."""
    xy = np.array([(x, y) for _, runs in paths for run in runs for x, y, _ in run])
    if not len(xy):
        return
    pad = halo_w + 2
    x0, y0 = np.floor(xy.min(0) - pad).astype(int)
    x1, y1 = np.ceil(xy.max(0) + pad).astype(int)
    x0, y0 = max(x0, 0), max(y0, 0)
    x1, y1 = min(x1, canvas.width), min(y1, canvas.height)
    Wb, Hb = (x1 - x0) * ss, (y1 - y0) * ss
    far = 2 ** 31 - 1
    zbest = np.full((Hb, Wb), far, np.int32)
    owner = np.full((Hb, Wb), -1, np.int8)
    on_line = np.zeros((Hb, Wb), bool)
    for idx, (colour, runs) in enumerate(paths):
        layers = []
        for width in (halo_w, line_w):
            img = Image.new("I", (Wb, Hb), far)
            d = ImageDraw.Draw(img)
            w = width * ss
            r = w / 2
            for run in runs:
                pts = [((x - x0) * ss, (y - y0) * ss, z) for x, y, z in run]
                for (xa, ya, za), (xb, yb, zb) in zip(pts[:-1], pts[1:]):
                    z = int(round(500 * (za + zb)))  # mean depth, 0.001 cm steps
                    d.line([(xa, ya), (xb, yb)], fill=z, width=w)
                    d.ellipse((xb - r, yb - r, xb + r, yb + r), fill=z)
            layers.append(np.asarray(img, np.int32))
        halo, line = layers
        nearer = halo < zbest
        zbest[nearer] = halo[nearer]
        owner[nearer] = idx
        on_line[nearer] = line[nearer] < far
    base = np.asarray(canvas.crop((x0, y0, x1, y1)).convert("RGB"), np.float32)
    hi = np.repeat(np.repeat(base, ss, 0), ss, 1)
    for idx, (colour, _) in enumerate(paths):
        mine = owner == idx
        hi[mine & on_line] = colour
        hi[mine & ~on_line] = (255, 255, 255)
    lo = hi.reshape(Hb // ss, ss, Wb // ss, ss, 3).mean((1, 3))
    canvas.paste(Image.fromarray(np.clip(lo + 0.5, 0, 255).astype(np.uint8)), (x0, y0))


def place_labels(canvas, draw, label_pts, y_max, size=46, gap=28):
    """Put each view's name beside its own path where it covers the least drawn content
    (mirrors, camera, heart, other paths, labels already placed); ties go to the path's middle."""
    occ = np.asarray(canvas.convert("L")) < 235
    f = font(size)
    for v, (runs, mid) in label_pts.items():
        k = int(v[-1])
        l, t, r, b = draw.textbbox((0, 0), v, font=f, anchor="lm", stroke_width=5)
        w, h = r - l, b - t
        best = None
        for run in runs:
            pts = np.array([(x, y) for x, y, _ in run])
            if len(pts) < 20:
                continue
            for x, y in pts[len(pts) // 10: len(pts) - len(pts) // 10: 6]:
                for dx, dy in ((gap, -gap), (gap, gap), (-gap - w, -gap), (-gap - w, gap)):
                    x0, y0 = int(x + dx) - 8, int(y + dy - h / 2) - 8
                    x1, y1 = x0 + w + 16, y0 + h + 16
                    if x0 < 0 or y0 < 0 or x1 > occ.shape[1] or y1 > y_max:
                        continue
                    score = occ[y0:y1, x0:x1].sum() + 0.02 * np.hypot(x - mid[0], y - mid[1])
                    if best is None or score < best[0]:
                        best = (score, x + dx, y + dy, (x0, y0, x1, y1))
        if best is None:
            best = (0, mid[0] + gap, mid[1] - gap, None)
        _, tx, ty, box = best
        draw.text((tx, ty), v, font=f, fill=TEXT_ON_WHITE[k], anchor="lm", stroke_width=5, stroke_fill="white")
        if box:
            occ[box[1]:box[3], box[0]:box[2]] = True


def draw_leds(canvas, draw, heart, y_max, r=78, ink=(70, 70, 70)):
    """A circle labelled LEDs, joined to the heart by one line: where every view's light starts.
    Placed where the circle and its line cover the least drawn content, preferring a short line."""
    occ = np.asarray(canvas.convert("L")) < 235
    H_, W_ = occ.shape
    hx, hy = float(heart[0]), float(heart[1])
    best = None
    for dist in range(320, 1000, 40):
        for ang in range(0, 360, 6):
            cx, cy = hx + dist * np.cos(np.radians(ang)), hy + dist * np.sin(np.radians(ang))
            if cx - r < 20 or cx + r > W_ - 20 or cy - r < 20 or cy + r > y_max:
                continue
            yy, xx = np.ogrid[int(cy - r):int(cy + r), int(cx - r):int(cx + r)]
            disk = occ[int(cy - r):int(cy + r), int(cx - r):int(cx + r)][(yy - cy) ** 2 + (xx - cx) ** 2 <= (r + 12) ** 2]
            t = np.linspace(0, 1, 200)
            lx = (cx + (hx - cx) * t).astype(int)
            ly = (cy + (hy - cy) * t).astype(int)
            far = np.hypot(lx - hx, ly - hy) > 60          # the line may touch the heart itself
            line = occ[ly[far], lx[far]]
            score = disk.mean() * 10 + line.mean() * 3 + dist / 4000
            if best is None or score < best[0]:
                best = (score, cx, cy)
    _, cx, cy = best
    d = np.array([hx - cx, hy - cy])
    u = d / np.linalg.norm(d)
    x0, y0 = cx + u[0] * r, cy + u[1] * r
    draw.line([(x0, y0), (hx, hy)], fill="white", width=11)
    draw.line([(x0, y0), (hx, hy)], fill=ink, width=6)
    draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill="white", outline=ink, width=6)
    draw.text((cx, cy), "LEDs", font=font(44), fill=ink, anchor="mm")
    return cx, cy


def place_badges(canvas, draw, scene, to_canvas, y_max, dist=130):
    """A badge "M2" (mirror 2; the colour says the view) beside every mirror, on a short leader, where it covers
    least. Drawn as the layout figure's badges, at the same printed size (both figures 7.09 in wide; 508 px/in here):
    6.2 pt bold text, a rounded box with 0.7 pt outline, a 0.8 pt leader."""
    occ = np.asarray(canvas.convert("L")) < 235
    f = font(44)                                   # 6.2 pt
    pad, rad, edge, lead = 11, 26, 5, 6            # 1.7 pt pad, rounded corners, 0.7 pt outline, 0.8 pt leader
    for name, p in scene["parts"].items():
        if p["role"] != "mirror":
            continue
        k = int(name[-1])
        num = name[len("mirror")]
        txt = f"M{num}"                                 # the colour says the view
        tb = draw.textbbox((0, 0), txt, font=f, anchor="mm")
        hw, hh = (tb[2] - tb[0]) / 2 + pad, (tb[3] - tb[1]) / 2 + pad
        c = to_canvas(((np.array(p["box_min"]) + np.array(p["box_max"])) / 2)[None])[0]
        best = None
        for ang in np.radians(np.arange(0, 360, 20)):
            x, y = c[0] + dist * np.cos(ang), c[1] - dist * np.sin(ang)
            x0, y0, x1, y1 = int(x - hw - 6), int(y - hh - 6), int(x + hw + 6), int(y + hh + 6)
            if x0 < 0 or y0 < 0 or x1 > occ.shape[1] or y1 > y_max:
                continue
            score = occ[y0:y1, x0:x1].sum()
            if best is None or score < best[0]:
                best = (score, x, y, (x0, y0, x1, y1))
        if best is None:
            continue
        _, x, y, b = best
        fill = COLORS[k] if k in (1, 2) else TEXT_ON_WHITE[k]
        ink = (26, 26, 26) if k == 1 else (255, 255, 255)                     # as the layout figure
        draw.line([tuple(c), (x, y)], fill=(58, 58, 58), width=lead)
        draw.rounded_rectangle((x - hw, y - hh, x + hw, y + hh), radius=rad, fill=fill, outline=(26, 26, 26), width=edge)
        draw.text((x, y), txt, font=f, fill=ink, anchor="mm")
        occ[b[1]:b[3], b[0]:b[2]] = True


def draw_triad(draw, scene, to_canvas, origin_world, at, L_px=120):
    """x, y, z axes of the paper's frame (as the layout figure): z up, x along the camera axis, y = z cross x."""
    lf = optics.lens_frame(scene)
    z = np.array([0.0, 1.0, 0.0])
    x = lf["fwd"] - (lf["fwd"] @ z) * z
    x /= np.linalg.norm(x)
    y = np.cross(z, x)
    o = to_canvas(origin_world[None])[0]
    f = font(40)
    for vec, lab in ((x, "x"), (y, "y"), (z, "z")):
        tip = to_canvas((origin_world + 8.0 * vec)[None])[0]
        d = tip - o
        if np.linalg.norm(d) < 1e-6:
            continue
        d = d / np.linalg.norm(d) * L_px
        end = (at[0] + d[0], at[1] + d[1])
        draw.line([at, end], fill=(40, 40, 40), width=6)
        nrm = np.array([-d[1], d[0]]) / L_px
        head = [end, (end[0] - 0.22 * d[0] + 14 * nrm[0], end[1] - 0.22 * d[1] + 14 * nrm[1]),
                (end[0] - 0.22 * d[0] - 14 * nrm[0], end[1] - 0.22 * d[1] - 14 * nrm[1])]
        draw.polygon(head, fill=(40, 40, 40))
        draw.text((end[0] + 0.25 * d[0], end[1] + 0.25 * d[1]), lab, font=f, fill=(40, 40, 40), anchor="mm")


def build(kind, scene, meta, render_dir, strip_img, rois, facts, out_png, heart_layer=None, leds=False):
    render_dir = Path(render_dir)
    raw = Image.open(render_dir / "scene_raw.png")
    empty = Image.open(render_dir / "plate_empty.png")
    keyed, alpha = key_background(raw, empty)
    heart = Image.open(heart_layer or render_dir / "heart_layer.png").convert("RGBA")
    box = content_box(alpha, np.asarray(heart)[..., 3] > 10)
    crop = keyed.crop(box)
    region_w, region_h, top = 3480, 1430, 30
    scale = min(region_w / crop.width, region_h / crop.height)
    size = (round(crop.width * scale), round(crop.height * scale))
    origin = (60 + (region_w - size[0]) // 2, top + (region_h - size[1]) // 2)
    canvas = Image.new("RGB", (W, H), "white")
    canvas.paste(crop.resize(size, Image.Resampling.LANCZOS), origin)
    hcrop = heart.crop(box).resize(size, Image.Resampling.LANCZOS)
    canvas.paste(hcrop, origin, hcrop)
    draw = ImageDraw.Draw(canvas)

    def to_canvas(P):
        uv, _ = project(np.asarray(P, float), meta)
        return (uv - np.array(box[:2])) * scale + np.array(origin)

    # light paths
    V, _ = facts["_heart_world"], None
    H0 = V.mean(0)
    lf = optics.lens_frame(scene)
    occl = Occluders(scene, meta)
    canon = {v: optics.specular_path(scene, v, H0) for v in optics.VIEWS}
    entries = {v: canon[v][0][-1] for v in optics.VIEWS}
    if kind == "idealised":
        r = 0.7 * facts["lens_radius_cm"]
        ys = np.linspace(r, -r, 4)  # top to bottom on the lens face
        order = sorted(optics.VIEWS, key=lambda v: -entries[v] @ lf["up"])
        entries = {v: lf["front"] + y * lf["up"] for v, y in zip(order, ys)}
    paths = {}
    label_pts = {}
    to_paint, ends = [], []
    hscale = float(facts.get("heart_scale", 1.0)) if kind == "idealised" else 1.0

    def leave_heart(p0, p1):
        d = (p1 - p0) / np.linalg.norm(p1 - p0)
        rel = V - H0
        t = rel @ d
        near = np.linalg.norm(rel - np.outer(t, d), axis=1) < 0.25          # mesh points within 2.5 mm of the ray
        t_exit = float(t[near & (t > 0)].max()) if np.any(near & (t > 0)) else 0.0
        return H0 + hscale * t_exit * d

    for v in optics.VIEWS:
        poly, names, inside = canon[v]
        poly = poly.copy()
        poly[-1] = entries[v]
        poly[0] = leave_heart(poly[0], poly[1])
        k = int(v[-1])
        cv, hidden, runs, longest = trace_path(poly, names, occl, to_canvas)
        to_paint.append((COLORS[k], runs))
        ends.append((cv[-1], COLORS[k]))
        label_pts[v] = (runs, np.array(longest[len(longest) // 2][:2]))
        paths[v] = {"polyline_world_cm": poly.tolist(), "mirrors": names, "hits_inside_glass": inside,
                    "hidden_fraction": round(hidden, 3), "length_cm": round(float(np.sum(np.linalg.norm(np.diff(poly, axis=0), axis=1))), 2)}
    paint_paths(canvas, to_paint)
    draw = ImageDraw.Draw(canvas)
    for e, colour in ends:
        draw.ellipse((e[0] - 6, e[1] - 6, e[0] + 6, e[1] + 6), fill=colour)
    if leds:
        led_xy = draw_leds(canvas, draw, to_canvas(H0[None])[0], y_max=origin[1] + size[1])
    place_badges(canvas, draw, scene, to_canvas, y_max=origin[1] + size[1])   # badges first, so the view names avoid them
    place_labels(canvas, draw, label_pts, y_max=origin[1] + size[1])
    draw_triad(draw, scene, to_canvas, H0, at=(230, 1290))
    note = (("perspective render of the idealised layout (equal working distances); dimensions in the idealised layout figure"
             if scene.get("ideal") else "perspective render of the CAD layout; dimensions in the layout figure") if kind == "canon"
            else "schematic, not to scale: heart enlarged, lens entries spread apart")
    draw.text((90, 1452), note, font=font(40), fill=(70, 70, 70))
    letter = font(84)
    draw.text((14, 6), "A", font=letter, fill=(20, 20, 20))

    # optical-mapping strip
    fw, fh = 3480, 696
    sx0, sy0 = 60, 1560
    strip = Image.fromarray(strip_img).convert("RGB").resize((fw, fh), Image.Resampling.LANCZOS)
    canvas.paste(strip, (sx0, sy0))
    sx, sy = fw / strip_img.shape[1], fh / strip_img.shape[0]
    base = min(sy0 + r2 * sy for (r1, c1, r2, c2) in rois.values()) - 40   # one baseline, inside every frame
    for v, (r1, c1, r2, c2) in rois.items():
        k = int(v[-1])
        x0, x1 = sx0 + (c1 - 1) * sx, sx0 + c2 * sx
        y0, y1 = sy0 + (r1 - 1) * sy, sy0 + r2 * sy
        draw.rectangle([x0 + 8, y0 + 8, x1 - 8, y1 - 8], outline=COLORS[k], width=6)
        draw.text(((x0 + x1) / 2, sy0 - 34), v, font=font(46), anchor="mm", fill=TEXT_ON_WHITE[k])
    draw.text((14, sy0 - 84), "B", font=font(84), fill=(20, 20, 20))

    order = sorted(optics.VIEWS, key=lambda v: -(canon[v][0][-1] @ lf["up"]))  # lens entries, top to bottom (recorded only)

    out_png = Path(out_png)
    canvas.save(out_png, dpi=(300, 300))
    try:
        import fitz
        pdf = out_png.with_name(out_png.stem + "_300dpi.pdf")
        with fitz.open() as d:
            page = d.new_page(width=W * 72 / 300, height=H * 72 / 300)
            page.insert_image(page.rect, filename=str(out_png))
            d.save(str(pdf), deflate=True)
    except Exception:
        pdf = None
    record = {"png": str(out_png), "pdf": str(pdf) if pdf else None, "kind": kind,
              "made": datetime.datetime.now().isoformat(timespec="seconds"),
              "assembly": scene["assembly"], "assembly_sha256": scene["assembly_sha256"],
              "heart_centroid_world_cm": H0.tolist(), "lens_entries_world_cm": {v: e.tolist() for v, e in entries.items()},
              "lens_order_top_to_bottom": order, "paths": paths, "rois_app_frame": rois,
              "render_camera": {k: meta[k] for k in ("eye", "target", "up", "focal_px", "W", "H")},
              "rig_crop": list(box), "rig_scale": scale, "rig_origin": list(origin),
              "facts": {k: v for k, v in facts.items() if not k.startswith("_")}}
    out_png.with_suffix(".json").write_text(json.dumps(record, indent=1, default=str), encoding="utf-8")
    return record
