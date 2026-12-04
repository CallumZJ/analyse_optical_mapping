#!/usr/bin/env python3
'''
Check that a Python has what the Reconstruction tab's calibration needs
Collin Snitchler
27.11.2026

    python -I om_python_check.py [--checkout <pyCamSet checkout>]

Imports the packages the rabbit_pycamset_*.py scripts use, and pyCamSet
(from --checkout when given, as the calibration job does).
The last line printed is "OM_PYTHON_CHECK {json}"; the exit code is 0 when
everything imported, 1 otherwise.
'''
from __future__ import annotations

import argparse
import importlib
import json
import sys
from pathlib import Path

sys.dont_write_bytecode = True   # nothing written into the checkout

# (module, what it is for); pyCamSet's calibration modules last, as the job imports them
MODULES = [
    ('numpy', 'arrays'),
    ('scipy', 'least squares'),
    ('cv2', 'OpenCV (contrib build)'),
    ('skimage', 'scikit-image'),
    ('sklearn', 'scikit-learn'),
    ('numba', 'compiled bundle adjustment'),
    ('pyvista', '3D views'),
    ('PySide6', 'the pyCamSet GUI'),
    ('puzzle_board', 'the PuzzleBoardCube detector'),
    ('pyCamSet', 'pyCamSet'),
    ('pyCamSet.calibration.camera_calibrator', 'pyCamSet calibration'),
    ('pyCamSet.calibration_targets.core.target_registry', 'pyCamSet targets'),
]


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description='Check the calibration Python.')
    ap.add_argument('--checkout', default='', help='the pyCamSet checkout the calibration uses')
    a = ap.parse_args(argv)
    if a.checkout:
        sys.path.insert(0, str(Path(a.checkout).resolve()))
    info = {'python': sys.executable, 'version': sys.version.split()[0], 'pycamset': '',
            'packages': {}, 'failed': []}
    for name, what in MODULES:
        try:
            mod = importlib.import_module(name)
        except Exception as exc:   # any import failure (missing DLL, wrong version) is reported, not raised
            info['failed'].append(f'{name} ({what}): {type(exc).__name__}: {exc}')
            print(f'FAILED {name}: {exc}', flush=True)
            continue
        if '.' not in name:
            info['packages'][name] = str(getattr(mod, '__version__', ''))
        if name == 'pyCamSet':
            info['pycamset'] = str(Path(mod.__file__).resolve().parent.parent)
        if name == 'cv2' and not hasattr(mod, 'aruco'):
            info['failed'].append('cv2 (OpenCV): no aruco module; opencv-contrib-python is needed')
        print(f'ok {name} {info["packages"].get(name, "")}'.rstrip(), flush=True)
    if a.checkout and info['pycamset'] and Path(info['pycamset']) != Path(a.checkout).resolve():
        info['failed'].append(f'pyCamSet was imported from {info["pycamset"]}, not from the checkout {a.checkout}')
    info['ok'] = not info['failed']
    print('OM_PYTHON_CHECK ' + json.dumps(info), flush=True)
    return 0 if info['ok'] else 1


if __name__ == '__main__':
    sys.exit(main())
