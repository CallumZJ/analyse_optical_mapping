"""A private, hidden Inventor for scripts: its own process (never an Inventor window the user has
open), at below-normal CPU priority so MATLAB keeps priority, always quit at the end."""
from __future__ import annotations

import contextlib

import numpy as np


def _inventor_pids():
    import psutil
    return {p.pid for p in psutil.process_iter(["name"]) if (p.info["name"] or "").lower() == "inventor.exe"}


@contextlib.contextmanager
def hidden_inventor(priority="below_normal"):
    import psutil
    import win32com.client as wc
    before = _inventor_pids()
    app = wc.DispatchEx("Inventor.Application")
    mine = _inventor_pids() - before
    try:
        app.Visible = False
        app.SilentOperation = True
        for pid in mine:
            try:
                psutil.Process(pid).nice(psutil.BELOW_NORMAL_PRIORITY_CLASS if priority == "below_normal" else psutil.IDLE_PRIORITY_CLASS)
            except Exception:
                pass
        yield app
    finally:
        try:
            app.Documents.CloseAll()
        except Exception:
            pass
        try:
            app.Quit()
        except Exception:
            pass
        # only ever our own process
        for pid in mine:
            try:
                psutil.Process(pid).wait(timeout=30)
            except Exception:
                try:
                    psutil.Process(pid).kill()
                except Exception:
                    pass


def lower_own_priority():
    """Run this Python process below normal priority too."""
    try:
        import psutil
        psutil.Process().nice(psutil.BELOW_NORMAL_PRIORITY_CLASS)
    except Exception:
        pass


def read_matrix(occ):
    m = occ.Transformation
    return np.array([[m.Cell(r, c) for c in range(1, 5)] for r in range(1, 5)])


def make_matrix(app, T):
    tg = app.TransientGeometry
    m = tg.CreateMatrix()
    m.SetCoordinateSystem(tg.CreatePoint(*map(float, T[:3, 3])), *(tg.CreateVector(*map(float, T[:3, k])) for k in range(3)))
    return m
