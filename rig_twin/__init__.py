"""rig_twin: keep the Inventor model of the panoramic optical-mapping rig in step with an
experiment's data, and make publication figures from it.

Stages (each a module, each runnable on its own):
  discover  - find an experiment's latest reconstruction run, its calibration, the OM recording
              and ROIs, and the latest assembly version
  scene     - read the parts that matter (mirror glass, lens, camera, heart) from an assembly
  optics    - mirror chains, virtual cameras and specular light paths (heart -> lens)
  render    - Inventor render of the rig + the heart mesh through the same camera (headless,
              low CPU priority, never touches an Inventor window the user has open)
  strip     - the OM frame with the four view boxes
  compose   - the canon and idealised figures (PNG, 300 dpi PDF, JSON of every number used)
  figures   - command line: python -m rig_twin.figures --experiment <folder>

Units: cm in the Inventor world frame (Y up) unless a name says otherwise.
"""
