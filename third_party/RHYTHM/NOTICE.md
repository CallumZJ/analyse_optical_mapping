RHYTHM (2.0) - lineage and the adapted cone filter
====================================================

No RHYTHM source code is vendored in this repository any more. The eight
helper files that were copied here unchanged (configc.m, imdist.m, pred.m,
checkpoly.m, conefilt.m, convex_intersect.m, line_intersect.m and
smoothregionbdr.m, from github.com/optocardiography/RHYTHM-2.0 at commit
dc4818acfc9bcd393785d77920a7e77de80c6400) were removed on 2026-12-02,
together with the MATLAB transcription of RHYTHM's dataProjection02 that
called them. dataProjection02.m itself had been removed on 2026-12-01.

What remains of RHYTHM here
---------------------------
  - The method lineage. WEIFR (WEIghted reprojection of optical mapping
    data from Uniklinik FReiburg; rabbit_rhythm_reproject.m and
    rabbit_multiview_projection.m) is the app's own projection. Many of
    its aspects are inspired by RHYTHM's reprojection method: the
    cone-filtered silhouette edge weight, the DIRECT / OVERLAP / EDGE view
    assignment and its thresholds (minedgeDIRECT 0.9, minedgeEDGE 0.55,
    edgefiltval 16), and the .cdf texture layout.
  - An adapted function. rabbit_mesh_cleanup.conefilt reimplements
    RHYTHM's ORIENT_files/conefilt.m (a cone kernel convolved with a mask)
    in this app's own code. Because it is adapted from RHYTHM, the MIT
    licence below applies to it; License.txt in this folder is the
    upstream licence, kept byte for byte.

Upstream
--------
  https://github.com/optocardiography/RHYTHM-2.0
  Commit the adaptation follows: dc4818acfc9bcd393785d77920a7e77de80c6400
  License: MIT (License.txt here, "Copyright (c) 2017 Efimov Lab, The
  George Washington University")

Attribution (required by the upstream MIT licence)
--------------------------------------------------
  RHYTHM: An Open Source Imaging Toolkit for Cardiac Panoramic Optical
  Mapping. Gloschat C, Aras K, Gupta S, et al. Sci Rep 2018;8:2921.
  doi:10.1038/s41598-018-21333-w. PMID 29440763.
  RHYTHM 2.0 software heritage: built on the original rhythm software
  package by Laughner et al (2012), Am J Physiol Heart Circ Physiol
  2012;303(7):H753-65. PMID 22821993.

License text (MIT)
------------------
  Copyright (c) 2017 Efimov Lab, The George Washington University

  Permission is hereby granted, free of charge, to any person obtaining
  a copy of this software and associated documentation files (the
  "Software"), to deal in the Software without restriction, including
  without limitation the rights to use, copy, modify, merge, publish,
  distribute, sublicense, and/or sell copies of the Software, and to
  permit persons to whom the Software is furnished to do so, subject to
  the following conditions:

  The above copyright notice and this permission notice shall be
  included in all copies or substantial portions of the Software.

  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
  EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
  MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
  NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS
  BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN
  ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
  CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
  SOFTWARE.

License.txt SHA-256 (unchanged since it was added on 23.11.2026)
------------------------------------------------------------------
  f8733d16cab8eca9f8269363f806a280ab2a19b793244a66c9e80aa9ed871c64  License.txt
