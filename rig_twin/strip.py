"""The optical-mapping strip: one full-field image of the recording in the app frame, with the
four view ROIs. The app frame is the FITS frame with its rows flipped (checked: identical to the
app's cut TIFFs)."""
from __future__ import annotations

import numpy as np
from astropy.io import fits


def om_frame(fits_path, frames="mean25"):
    """App-frame image (rows x cols) of a recording.
    frames: an int (that frame, 0-based), or 'meanN' (mean of N frames spread over the recording)."""
    with fits.open(str(fits_path)) as h:
        n = int(h[0].header.get("NAXIS3", 1))
        if isinstance(frames, int):
            idx = [min(max(frames, 0), n - 1)]
        else:
            k = int(str(frames).replace("mean", "") or 25)
            idx = np.unique(np.linspace(0, n - 1, k).round().astype(int))
        acc = None
        for i in idx:
            fr = np.asarray(h[0].section[int(i)], float)
            acc = fr if acc is None else acc + fr
    img = acc / len(idx)
    return img[::-1], {"frames_used": [int(i) for i in idx], "n_frames": n}


def levels(img, lo=1.0, hi=99.5):
    a, b = np.percentile(img, [lo, hi])
    return np.clip((img - a) / max(b - a, 1e-9) * 255, 0, 255).astype(np.uint8)
