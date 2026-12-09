function probe_multiview_projection
%% Probe: WEIFR, the multi-view angle-weighted projection, on synthetic scenes
% Collin Snitchler
% 01.12.2026
% Synthetic meshes with a known activation (linear in space), pinhole
% cameras and views rendered by ray casting the exact surfaces, projected
% with rabbit_rhythm_reproject.run(..., 'Method', 'weifr') ('multiview' is
% its first name and still accepted):
%   S1-S3 sphere: the activation is recovered, faces facing one camera are
%         DIRECT, the record and the confidence file hold weights, angles
%         and spread
%   L1-L6 plane of large triangles: area-mean recovery, the angles, the
%         weights cos(theta) x edge weight, the angle cap, faces seen only
%         past the cap; and on the sphere the edge threshold (L5)
%   D1    views that disagree by more than DisagreeMs are low confidence
%   D2    LeaveOneOut (default): of four views one is 30 ms off; it is
%         dropped, the face takes the other three's value and is not low
%         confidence
%   V2    the OM video uses the map's final weights (the dropped view at
%         zero) and does not choose views per frame
%   M1    MaskRule 'centroid': a face counts where its centroid is on data
%   F1    10 % of each view's pixels 280 ms late: left out (named per view in
%         the record and its words), every face within 1 ms of the truth
%   F2    the video, the activation and the CV share one mask through one
%         operator: a left-out pixel changes no frame and no CV value
%   F3    the view flips that minimise the cross-view disagreement are the
%         right ones; a wrong up-down flip fails
%   O1-O3 occlusion: a small sphere in front of the large one hides a patch
%         from a view; the hidden faces get nothing from that view, the rest
%         of what it sees does, and the values are not contaminated
%   V1    the OM video equals projecting each frame as a map
%   C1    the CV speed with the activation's matrix equals its own projection
%   R1    the RHYTHM confidence record is unchanged
% Usage: matlab -batch "addpath('<repo>/tests'); probe_multiview_projection"
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
pass = 0;
fail = 0;
root = tempname;
mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's'));
act = @(X) 50 + 0.4 * X(:, 1) + 0.3 * X(:, 2) + 0.2 * X(:, 3);   % ms

%% Sphere: radius 20 mm, four cameras round it at 120 mm, 20 deg up
[sp_pts, sp_faces] = icosphere(4);
sp_pts = 20 * sp_pts;
cams = ring_cameras(120, 20, 500, 200);
surf = struct('type', {'sphere'}, 'c', {[0 0 0]}, 'r', {20}, 'value', {[]});
sc = make_scene(root, 'sphere', sp_pts, sp_faces, cams, surf, act);
t = tic;
r = rabbit_rhythm_reproject.run(sc.canvas, sc.json_path, 'ColmapDir', sc.colmap_dir, ...
    'MeshFile', sc.mesh_path, 'UnitScale', 1, 'Method', 'multiview', 'OutDir', fullfile(root, 'out_s'));
t_s = toc(t);
cen = centroids(sp_pts, sp_faces);
truth = act(cen ./ vecnorm(cen, 2, 2) * 20);
a = r.mask;
err = abs(r.dataProj(a) - truth(a));
record('S1 sphere: activation recovered on the assigned faces', ...
    strcmp(r.method, 'weifr') && nnz(a) > 0.5 * numel(a) && median(err) < 0.05 && prctile(err, 99) < 0.3, ...
    sprintf('%d of %d faces, median |err| %.4f ms, p99 %.4f, max %.3f, %.1f s', nnz(a), numel(a), ...
    median(err), prctile(err, 99), max(err), t_s));
th = r.multiview_operator.theta;
facing = false(size(a));
for k = 1:4
    others = setdiff(1:4, k);
    facing = facing | (th(:, k) < 20 & all(th(:, others) > 88 | isnan(th(:, others)), 2));
end
record('S2 faces facing one camera only are DIRECT with all its weight', ...
    nnz(facing) > 50 && all(r.face_class(facing) == 1) && ...
    all(abs(max(r.multiview_operator.weights(facing, :), [], 2) - 1) < 1e-12), ...
    sprintf('%d faces', nnz(facing)));
conf = load(fullfile(root, 'out_s', 'activation_confidence.mat'));
mj = jsondecode(fileread(fullfile(root, 'out_s', 'reprojection_manifest.json')));
wsum = sum(double(conf.view_weights(a, :)), 2);
record('S3 record: method name and settings, per-face weights, angles and spread saved', ...
    strcmp(mj.method, 'weifr') && strcmp(mj.method_name, 'WEIFR') && ...
    strcmp(mj.weifr.description, 'multi-view angle-weighted projection') && ...
    mj.weifr.parameters.angle_cap_deg == 85 && mj.weifr.parameters.depth_tolerance == 0.005 && ...
    mj.weifr.parameters.disagree_ms == 15 && ~mj.weifr.parameters.snr_weight && ...
    strcmp(mj.weifr.parameters.mask_rule, 'fraction') && mj.weifr.parameters.leave_one_out && ...
    ~isfield(mj.weifr, 'dropped_view') && all(conf.dropped_view == 0) && ...
    all(abs(wsum - 1) < 1e-5) && isequal(size(conf.theta_deg), [numel(a) 4]) && ...
    numel(conf.spread) == numel(a) && isequal(conf.face_class(:), r.face_class(:)) && ...
    isequal(mj.confidence_classes.counts(:)', arrayfun(@(k) nnz(r.face_class == k), 1:5)), ...
    sprintf('classes %s', mat2str(arrayfun(@(k) nnz(r.face_class == k), 1:5))));

%% Plane of large triangles (5 mm cells), cameras at 0, 45, 70 and 87 deg
[pl_pts, pl_faces] = plane_mesh(20, 8);
dirs = [0 0; 45 0; 70 90; 87 180];    % tilt from the normal, azimuth (deg)
pcams = struct('C', {}, 'R', {}, 'f', {}, 'w', {});
for k = 1:4
    tilt = dirs(k, 1); az = dirs(k, 2);
    C = 150 * [sind(tilt) * cosd(az), sind(tilt) * sind(az), cosd(tilt)];
    pcams(k) = struct('C', C, 'R', look_at(C, [0 0 0], [0 1 0]), 'f', 600, 'w', 240);
end
psurf = struct('type', {'square'}, 'c', {[0 0 0]}, 'r', {20}, 'value', {[]});
pc = make_scene(root, 'plane', pl_pts, pl_faces, pcams, psurf, act);
rp = rabbit_rhythm_reproject.run(pc.canvas, pc.json_path, 'ColmapDir', pc.colmap_dir, ...
    'MeshFile', pc.mesh_path, 'UnitScale', 1, 'Method', 'multiview', 'WeightRule', 'rhythm');   % L3 checks RHYTHM's weights
op = rp.multiview_operator;
cp = centroids(pl_pts, pl_faces);
truth_p = act(cp);
ap = rp.mask;
errp = abs(rp.dataProj(ap) - truth_p(ap));
record('L1 plane: the area mean of each large triangle is its centroid value', ...
    nnz(ap) > 0.5 * numel(ap) && max(errp) < 0.05, ...
    sprintf('%d of %d faces, max |err| %.4f ms', nnz(ap), numel(ap), max(errp)));
th_exp = zeros(numel(ap), 4);
for k = 1:4
    ray = pcams(k).C - cp;
    th_exp(:, k) = acosd(ray(:, 3) ./ vecnorm(ray, 2, 2));
end
record('L2 theta is the angle between the normal and the ray to the camera', ...
    max(abs(op.theta(:) - th_exp(:))) < 1e-6, sprintf('max |diff| %.2g deg', max(abs(op.theta(:) - th_exp(:)))));
w_exp = cosd(th_exp) .* op.ledge .* (th_exp <= 85 & op.ledge >= 0.55 & op.candidate);
w_exp = w_exp ./ sum(w_exp, 2);
w_exp(~isfinite(w_exp)) = 0;
rows = ~op.capped_only;
dw = abs(op.weights(rows, :) - w_exp(rows, :));
record('L3 weights are cos(theta) x edge weight over the contributing views', ...
    max(dw(:)) < 1e-12 && nnz(op.weights(:, 1:3)) > 0, ...
    sprintf('max |diff| %.2g; mean weights %s', max(dw(:)), ...
    mat2str(mean(op.weights, 1), 3)));
record('L4 the 87 deg view (past the 85 deg cap) gives nothing', ...
    all(op.weights(~op.capped_only, 4) == 0) && nnz(op.candidate(:, 4)) > 0, sprintf('%d candidate faces', nnz(op.candidate(:, 4))));
% (on the sphere, whose rims only edge views see)
r30 = rabbit_rhythm_reproject.run(sc.canvas, sc.json_path, 'ColmapDir', sc.colmap_dir, ...
    'MeshFile', sc.mesh_path, 'UnitScale', 1, 'Method', 'multiview', 'MinEdgeEdge', 0.3);
op30 = r30.multiview_operator;
lowonly = r30.mask & max(op30.ledge .* op30.used, [], 2) < 0.55;
record('L5 edge threshold: 0.55 uses no view below 0.55; 0.30 adds them, low-edge faces class 4', ...
    all(op.ledge(op.used) >= 0.55) && all(r.multiview_operator.ledge(r.multiview_operator.used) >= 0.55) && ...
    nnz(r30.mask) > nnz(r.mask) && any(op30.ledge(op30.used) < 0.55) && ...
    nnz(lowonly) > 0 && all(r30.face_class(lowonly) == 4), ...
    sprintf('%d low-edge faces at 0.30', nnz(lowonly)));
r0 = rabbit_rhythm_reproject.run(pc.canvas, pc.json_path, 'ColmapDir', pc.colmap_dir, ...
    'MeshFile', pc.mesh_path, 'UnitScale', 1, 'Method', 'multiview', 'AngleCap', 1);
err0 = abs(r0.dataProj(r0.mask) - truth_p(r0.mask));
seen_within = any(r0.multiview_operator.used & r0.multiview_operator.theta <= 1, 2);
capped = r0.mask & ~seen_within;
record('L6 faces seen only past the cap are filled from those views as low confidence', ...
    all(r0.face_class(capped) == 4) && nnz(capped) > 0 && max(err0) < 0.2 && ...
    all(r0.face_class(r0.mask & seen_within) ~= 4), ...
    sprintf('%d capped-only faces, classes %s, max |err| %.4f ms', nnz(capped), ...
    mat2str(arrayfun(@(k) nnz(r0.face_class(capped) == k), 1:5)), max(err0)));

%% Disagreeing views: view 2 offset by 10 ms
dis_views = pc.views;
dis_views{2} = dis_views{2} + 10;
dis_canvas = assemble_canvas(dis_views, pc.bounds);
rd = rabbit_rhythm_reproject.run(dis_canvas, pc.json_path, 'ColmapDir', pc.colmap_dir, ...
    'MeshFile', pc.mesh_path, 'UnitScale', 1, 'Method', 'multiview', 'LeaveOneOut', false, 'DisagreeMs', 5);
rd20 = rabbit_rhythm_reproject.run(dis_canvas, pc.json_path, 'ColmapDir', pc.colmap_dir, ...
    'MeshFile', pc.mesh_path, 'UnitScale', 1, 'Method', 'multiview', 'LeaveOneOut', false, 'DisagreeMs', 20);
both = rd.multiview_operator.weights(:, 2) > 0 & sum(rd.multiview_operator.weights > 0, 2) >= 2;
sp = rd.multiview.spread_ms;
record('D1 views 10 ms apart: spread recorded, class 4 at 5 ms, not at 20 ms', ...
    nnz(both) > 0 && all(rd.face_class(both) == 4) && all(rd20.face_class(both) ~= 4) && ...
    abs(sp.median - 10) < 0.05 && rd.multiview.n_disagree == nnz(both), ...
    sprintf('%d faces, spread median %.3f ms', nnz(both), sp.median));

%% LeaveOneOut: four views that all see the plane, view 4 offset by 30 ms
dirs4 = [0 0; 30 90; 45 200; 40 300];
qcams = struct('C', {}, 'R', {}, 'f', {}, 'w', {});
for k = 1:4
    tilt = dirs4(k, 1); az = dirs4(k, 2);
    C = 150 * [sind(tilt) * cosd(az), sind(tilt) * sind(az), cosd(tilt)];
    qcams(k) = struct('C', C, 'R', look_at(C, [0 0 0], [0 1 0]), 'f', 600, 'w', 240);
end
qc = make_scene(root, 'plane4', pl_pts, pl_faces, qcams, psurf, act);
q_views = qc.views;
q_views{4} = q_views{4} + 30;
q_canvas = assemble_canvas(q_views, qc.bounds);
rq = rabbit_rhythm_reproject.run(q_canvas, qc.json_path, 'ColmapDir', qc.colmap_dir, ...
    'MeshFile', qc.mesh_path, 'UnitScale', 1, 'Method', 'multiview', 'LeaveOneOut', false);
% Frames: 1 the map, 2 view 1 off by 30 ms instead of view 4, 3 twice the map
f_views = qc.views;
f_views{1} = f_views{1} + 30;
q_frames = cat(3, q_canvas, assemble_canvas(f_views, qc.bounds), 2 * q_canvas);
rl = rabbit_rhythm_reproject.run(q_canvas, qc.json_path, 'ColmapDir', qc.colmap_dir, ...
    'MeshFile', qc.mesh_path, 'UnitScale', 1, 'Method', 'weifr', 'Frames', q_frames, 'Fps', 10, ...
    'OutDir', fullfile(root, 'out_l'));
four = all(rq.view_weights > 0, 2);
three = rl.view_weights(:, 1:3);
errl = abs(rl.dataProj(four) - truth_p(four));
cl = load(fullfile(root, 'out_l', 'activation_confidence.mat'), 'dropped_view');
record('D2 LeaveOneOut drops the 30 ms view: three-view value, view 4 recorded, not low confidence', ...
    nnz(four) > 20 && all(rq.face_class(four) == 4) && all(rl.multiview.dropped_view(four) == 4) && ...
    all(cl.dropped_view(four) == 4) && all(rl.view_weights(four, 4) == 0) && ...
    all(abs(sum(three(four, :), 2) - 1) < 1e-12) && max(errl) < 0.05 && all(rl.face_class(four) ~= 4) && ...
    rl.multiview.n_dropped_per_view(4) >= nnz(four), ...
    sprintf('%d four-view faces, max |err| %.4f ms, drops per view %s', nnz(four), max(errl), ...
    mat2str(rl.multiview.n_dropped_per_view)));

opl = rl.weifr_operator;
dev_v = 0;
for t = 1:3
    fv = cell(1, 4);
    switch t
        case 1, fv = q_views;
        case 2, fv = f_views;
        case 3, fv = cellfun(@(x) 2 * x, q_views, 'UniformOutput', false);
    end
    ref = opl.M * rabbit_multiview_projection.stack(opl, fv);
    dev_v = max(dev_v, max(abs(rl.series(rl.mask, t) - ref(rl.mask))));
end
% Frame 2: with the activation's weights view 1 still counts, so its 30 ms
% shows where view 1 has weight; a frame that chose its own views would
% have dropped view 1 there and kept the true value
w1 = rl.view_weights(:, 1);
sh = four & w1 > 0.05;
exp2 = truth_p + 30 * w1;
record('V2 LeaveOneOut is decided on the map: every frame uses its final weights, view 4 at zero', ...
    dev_v < 1e-9 && all(rl.view_weights(four, 4) == 0) && nnz(sh) > 10 && ...
    max(abs(rl.series(sh, 2) - exp2(sh))) < 0.05 && max(abs(rl.series(rl.mask, 3) - 2 * rl.dataProj(rl.mask))) < 1e-9, ...
    sprintf('max |series - M x frame| %.2g; %d faces with view 1, max |frame 2 - (truth + 30 w1)| %.4f ms', ...
    dev_v, nnz(sh), max(abs(rl.series(sh, 2) - exp2(sh)))));

%% Late outliers: 10 % of each view's pixels 280 ms late
rng(5, 'twister');
salt = qc.views;
hit = cell(1, 4);
for k = 1:4
    fin = find(isfinite(salt{k}));
    hit{k} = fin(randperm(numel(fin), round(0.1 * numel(fin))));
    salt{k}(hit{k}) = salt{k}(hit{k}) + 280;
end
salt_canvas = assemble_canvas(salt, qc.bounds);
% frame 2: the late pixels at 10 s instead; frame 3: the clean map
far = salt;
for k = 1:4, far{k}(hit{k}) = 1e4; end
s_frames = cat(3, salt_canvas, assemble_canvas(far, qc.bounds), assemble_canvas(qc.views, qc.bounds));
rf = rabbit_rhythm_reproject.run(salt_canvas, qc.json_path, 'ColmapDir', qc.colmap_dir, ...
    'MeshFile', qc.mesh_path, 'UnitScale', 1, 'Method', 'weifr', 'Frames', s_frames, 'Fps', 10, ...
    'OutDir', fullfile(root, 'out_f'));
r_nf = rabbit_rhythm_reproject.run(salt_canvas, qc.json_path, 'ColmapDir', qc.colmap_dir, ...
    'MeshFile', qc.mesh_path, 'UnitScale', 1, 'Method', 'weifr', 'OutlierFilter', false);
errf = abs(rf.dataProj(rf.mask) - truth_p(rf.mask));
errn = abs(r_nf.dataProj(r_nf.mask) - truth_p(r_nf.mask));
ol = rf.weifr.outliers;
mf = jsondecode(fileread(fullfile(root, 'out_f', 'reprojection_manifest.json')));
n_hit = cellfun(@numel, hit);
record('F1 late outliers are left out: every face within 1 ms, the pixels named per view', ...
    nnz(rf.mask) > 0.9 * nnz(rq.mask) && max(errf) < 1 && median(errn) > 5 && ...
    all(ol.n_late >= 0.97 * n_hit & ol.n_late <= 1.03 * n_hit) && all(abs(ol.share - 0.1) < 0.01) && ...
    numel(ol.text) == 4 && contains(ol.text{1}, 'WEIFR left out 10 % of View2''s activation pixels as late outliers (> 30 ms later than their neighbours)') && ...
    isequal(mf.weifr.outliers.n_late(:)', ol.n_late) && ...
    isequal(rabbit_reconstruction_tab.weifr_outlier_lines(mf), ol.text), ...
    sprintf('max |err| %.3f ms (filter off: median %.1f ms); left out %s of %s; "%s"', max(errf), median(errn), ...
    mat2str(ol.n_late), mat2str(n_hit), ol.text{1}));
% One planted late and one planted early pixel in a smooth map: the default
% (late-only) leaves out the late one and keeps the early one; 'both'
% leaves out both
[gx, gy] = meshgrid(1:40, 1:30);
smooth = 50 + 0.5 * gx + 0.3 * gy;
smooth(10, 10) = smooth(10, 10) + 60;
smooth(20, 25) = smooth(20, 25) - 60;
[fl, rl_] = rabbit_multiview_projection.outlier_filter({smooth}, {'v'}, 30, [], 'none');
[fb, rb_] = rabbit_multiview_projection.outlier_filter({smooth}, {'v'}, 30, [], 'none', 'both');
bad_side = false;
try
    rabbit_multiview_projection.outlier_filter({smooth}, {'v'}, 30, [], 'none', 'early');
catch e
    bad_side = strcmp(e.identifier, 'analyse_om:Reprojection:BadOutlierSide');
end
record('F4 late-only by default: a planted late pixel is left out, a planted early one is kept', ...
    isnan(fl{1}(10, 10)) && isfinite(fl{1}(20, 25)) && rl_.n_late == 1 && strcmp(rl_.side, 'late') && ...
    isnan(fb{1}(10, 10)) && isnan(fb{1}(20, 25)) && rb_.n_late == 2 && bad_side && ...
    contains(rl_.text{1}, '> 30 ms later than their neighbours') && contains(rb_.text{1}, '> 30 ms from their neighbours'), ...
    sprintf('late-only left out %d (early kept: %d); both left out %d; bad side refused: %d', ...
    rl_.n_late, isfinite(fl{1}(20, 25)), rb_.n_late, bad_side));
opf = rf.weifr_operator;
cols_out = false(size(opf.M, 2), 1);
for k = 1:4
    fk = rabbit_multiview_projection.outlier_filter(salt(k), {'v'}, 30, [], 'none');
    lo = isfinite(salt{k}) & ~isfinite(fk{1});
    cols_out(opf.offsets(k) + find(lo)) = true;
end
speed_s = 0.5 + 0.001 * (salt_canvas - 50);
spd = salt;
for k = 1:4, spd{k} = 0.5 + 0.001 * (qc.views{k} - 50); spd{k}(hit{k}) = 99; end
speed_f = assemble_canvas(spd, qc.bounds);
cv1 = rabbit_rhythm_reproject.run(speed_s, qc.json_path, 'ColmapDir', qc.colmap_dir, 'MeshFile', qc.mesh_path, ...
    'UnitScale', 1, 'Method', 'weifr', 'Quantity', 'cv_speed', 'MultiviewOperator', opf);
cv2 = rabbit_rhythm_reproject.run(speed_f, qc.json_path, 'ColmapDir', qc.colmap_dir, 'MeshFile', qc.mesh_path, ...
    'UnitScale', 1, 'Method', 'weifr', 'Quantity', 'cv_speed', 'MultiviewOperator', opf);
dv = max(abs(rf.series(rf.mask, 2) - rf.series(rf.mask, 1)));
dc = max(abs(cv2.dataProj(cv2.mask) - cv1.dataProj(cv2.mask)));
record('F2 one mask through one operator: left-out pixels change no frame and no CV value', ...
    nnz(cols_out) > 0 && nnz(opf.M(:, cols_out)) == 0 && dv < 1e-9 && dc < 1e-12 && isequal(cv1.mask, cv2.mask) && ...
    max(abs(rf.series(rf.mask, 1) - rf.dataProj(rf.mask))) < 1e-9 && isequal(cv1.weifr.outliers.n_late, ol.n_late), ...
    sprintf('%d left-out columns, all zero; frame with them at 10 s differs by %.2g; CV with them at 99 m/s by %.2g', ...
    nnz(cols_out), dv, dc));

%% View flips: the right flip agrees best across views
% View 2's tile mirrored up-down, as an outer view the sparse model images
% flipped; its correct ViewFlips is 'ud'
fl_views = sc.views;
fl_views{2} = flipud(fl_views{2});
fl_canvas = assemble_canvas(fl_views, sc.bounds);
dis = zeros(1, 4);
flips4 = {'none', 'lr', 'ud', 'lrud'};
for f = 1:4
    vf = {'none', flips4{f}, 'none', 'none'};
    rr = rabbit_rhythm_reproject.run(fl_canvas, sc.json_path, 'ColmapDir', sc.colmap_dir, ...
        'MeshFile', sc.mesh_path, 'UnitScale', 1, 'Method', 'weifr', 'ViewFlips', vf, 'OutlierFilter', false);
    dis(f) = cross_view_disagreement(rr, 2);
end
[~, best] = min(dis);
record('F3 the flip with the least cross-view disagreement is the right one (a wrong up-down flip fails)', ...
    strcmp(flips4{best}, 'ud') && dis(1) > 10 * dis(3), ...
    sprintf('view 2 |d| median: none %.2f, lr %.2f, ud %.2f, lrud %.2f ms', dis));

%% MaskRule 'centroid'
rm = rabbit_rhythm_reproject.run(sc.canvas, sc.json_path, 'ColmapDir', sc.colmap_dir, ...
    'MeshFile', sc.mesh_path, 'UnitScale', 1, 'Method', 'weifr', 'MaskRule', 'centroid');
opm = rm.weifr_operator;
record('M1 MaskRule centroid: a candidate''s centroid is on a data pixel', ...
    strcmp(rm.weifr.parameters.mask_rule, 'centroid') && nnz(opm.candidate) > 0 && ...
    all(~opm.candidate(:) | (opm.depth_visible(:) & opm.centroid_on_mask(:))), ...
    sprintf('%d assigned (fraction rule %d)', nnz(rm.mask), nnz(r.mask)));

%% Occlusion: a small sphere between view 2's camera and the large sphere
oc_c = 45 * cams(2).C / norm(cams(2).C) + [0 0 3];
[ob_pts, ob_faces] = icosphere(3);
ob_r = 5;
oc_pts = [sp_pts; ob_r * ob_pts + oc_c];
oc_faces = [sp_faces; ob_faces + size(sp_pts, 1)];
osurf = [surf, struct('type', 'sphere', 'c', oc_c, 'r', ob_r, 'value', 1000)];
oc = make_scene(root, 'occl', oc_pts, oc_faces, cams, osurf, act);
ro = rabbit_rhythm_reproject.run(oc.canvas, oc.json_path, 'ColmapDir', oc.colmap_dir, ...
    'MeshFile', oc.mesh_path, 'UnitScale', 1, 'Method', 'multiview');
opo = ro.multiview_operator;
nb = size(sp_faces, 1);
big = (1:size(oc_faces, 1))' <= nb;
cen_o = centroids(oc_pts, oc_faces);
hidden = false(numel(big), 4);
near = false(numel(big), 4);
margin = 0.6 + 3 * 120 / 500;                     % mesh chord sag of the small sphere + 3 px
for k = 1:4
    [d_min, ahead] = ray_point_distance(cen_o, cams(k).C, oc_c);
    hidden(:, k) = big & ahead & d_min < ob_r;
    near(:, k) = big & ahead & abs(d_min - ob_r) < margin;
end
h2 = hidden(:, 2) & ~near(:, 2) & opo.front(:, 2);
seen2 = big & ~hidden(:, 2) & ~near(:, 2) & th_ok(opo.theta(:, 2), 50) & opo.front(:, 2);
record('O1 faces hidden by the bump get nothing from the occluded view', ...
    nnz(h2) > 20 && all(opo.weights(h2, 2) == 0) && ~any(opo.depth_visible(h2, 2)), ...
    sprintf('%d hidden faces, %d with weight', nnz(h2), nnz(opo.weights(h2, 2) > 0)));
record('O2 the faces view 2 sees round the bump still take it', ...
    mean(opo.depth_visible(seen2, 2)) == 1 && mean(opo.weights(seen2, 2) > 0) > 0.98, ...
    sprintf('%d faces, %.4f depth-visible, %.4f weighted', nnz(seen2), mean(opo.depth_visible(seen2, 2)), ...
    mean(opo.weights(seen2, 2) > 0)));
clean = big & ro.mask & ~any(near, 2);
truth_o = act(cen_o ./ vecnorm(cen_o, 2, 2) * 20);
erro = abs(ro.dataProj(clean) - truth_o(clean));
record('O3 values on the large sphere are not contaminated by the bump (1000 ms)', ...
    max(erro) < 1 && median(erro) < 0.05, sprintf('%d faces, median %.4f max %.4f', nnz(clean), ...
    median(erro), max(erro)));

%% Video: each frame as the map
frames = cat(3, pc.canvas, 2 * pc.canvas, pc.canvas + 7);
rv = rabbit_rhythm_reproject.run(pc.canvas, pc.json_path, 'ColmapDir', pc.colmap_dir, ...
    'MeshFile', pc.mesh_path, 'UnitScale', 1, 'Method', 'multiview', 'Frames', frames, 'Fps', 10, ...
    'OutDir', fullfile(root, 'out_v'));
dev = 0;
for t = 1:3
    rf = rabbit_rhythm_reproject.run(frames(:, :, t), pc.json_path, 'ColmapDir', pc.colmap_dir, ...
        'MeshFile', pc.mesh_path, 'UnitScale', 1, 'Method', 'multiview');
    dev = max(dev, max(abs(rv.series(rv.mask, t) - rf.dataProj(rv.mask))));
end
vm = load(rv.video_path);
record('V1 the OM video equals projecting each frame as a map', ...
    dev < 1e-9 && isequal(size(rv.series), [numel(ap) 3]) && all(isnan(rv.series(~rv.mask, 1))) && ...
    isequal(size(vm.face_series), [numel(ap) 3]), sprintf('max |diff| %.2g', dev));

%% CV speed through the activation's matrix
speed = 0.5 + 0.001 * (pc.canvas - 50);
speed(~isfinite(pc.canvas)) = NaN;
comp = cat(3, 0.3 * ones(size(speed)), 0.4 * ones(size(speed)));
comp(repmat(~isfinite(speed), 1, 1, 2)) = NaN;
rc_own = rabbit_rhythm_reproject.run(speed, pc.json_path, 'ColmapDir', pc.colmap_dir, ...
    'MeshFile', pc.mesh_path, 'UnitScale', 1, 'Method', 'multiview', 'Quantity', 'cv_speed', ...
    'CvComponents', comp, 'WeightRule', 'rhythm');
rc_op = rabbit_rhythm_reproject.run(speed, pc.json_path, 'ColmapDir', pc.colmap_dir, ...
    'MeshFile', pc.mesh_path, 'UnitScale', 1, 'Method', 'multiview', 'Quantity', 'cv_speed', ...
    'CvComponents', comp, 'MultiviewOperator', op);
record('C1 the CV speed with the activation''s matrix equals its own projection, with directions', ...
    isequal(rc_op.mask, rc_own.mask) && max(abs(rc_op.dataProj - rc_own.dataProj)) < 1e-12 && ...
    rc_own.cv_direction.n_with_direction > 0.9 * nnz(rc_own.mask), ...
    sprintf('%d faces, %d with a direction', nnz(rc_own.mask), rc_own.cv_direction.n_with_direction));

%% The RHYTHM record is unchanged
rec_old = rabbit_rhythm_reproject.confidence_record(uint8([1; 2; 3; 5]), 0.55);
record('R1 the RHYTHM confidence record is unchanged', ...
    contains(rec_old.classes(1).definition, 'RHYTHM DIRECT') && isequal(rec_old.counts, [1 1 1 0 1]), '');

fprintf('PROBE_MULTIVIEW_PROJECTION RESULT: %d passed, %d failed\n', pass, fail);
if fail ~= 0
    error('PROBE_FAIL probe_multiview_projection');
end
fprintf('PROBE_OK probe_multiview_projection %d/0\n', pass);

    function record(name, condition, detail)
        if condition
            pass = pass + 1;
            result = 'PASS';
        else
            fail = fail + 1;
            result = 'FAIL';
        end
        fprintf('%s %s %s\n', name, result, detail);
    end
end

function d = cross_view_disagreement(r, k)
% Median |difference| between view k's own face values and each other
% view's, over the faces both see within the angle cap
op = r.weifr_operator;
A = rabbit_multiview_projection.per_view(op, r.views);
all_d = [];
for w = setdiff(1:4, k)
    sel = op.candidate(:, k) & op.candidate(:, w) & op.theta(:, k) <= 85 & op.theta(:, w) <= 85 & ...
        isfinite(A(:, k)) & isfinite(A(:, w));
    all_d = [all_d; abs(A(sel, k) - A(sel, w))]; %#ok<AGROW>
end
d = median(all_d);
if isempty(all_d), d = Inf; end
end

function ok = th_ok(theta, cap)
ok = isfinite(theta) & theta < cap;
end

function cams = ring_cameras(d, elev, f, w)
% Four cameras round the origin at distance d, elevation elev (deg),
% azimuths 0, 90, 180 and 270 deg
cams = struct('C', {}, 'R', {}, 'f', {}, 'w', {});
for k = 1:4
    az = 90 * (k - 1);
    C = d * [cosd(elev) * cosd(az), cosd(elev) * sind(az), sind(elev)];
    cams(k) = struct('C', C, 'R', look_at(C, [0 0 0], [0 0 1]), 'f', f, 'w', w);
end
end

function R = look_at(C, target, up)
% World-to-camera rotation of a camera at C looking at target (y down)
z = target(:) - C(:);
z = z / norm(z);
x = cross(z, up(:));
if norm(x) < 1e-9, x = cross(z, [1; 0; 0]); end
x = x / norm(x);
y = cross(z, x);
R = [x'; y'; z'];
end

function sc = make_scene(root, tag, pts, faces, cams, surfs, act)
% Writes the mesh, the COLMAP model and the ROI JSON, and renders each view
% by casting the ray of every pixel centre at the exact surfaces
folder = fullfile(root, tag);
mkdir(folder);
sc.mesh_path = fullfile(folder, 'mesh.ply');
write_ply(sc.mesh_path, pts, faces);
sc.colmap_dir = fullfile(folder, 'model');
mkdir(sc.colmap_dir);
w = cams(1).w;
names = {'view1/view1_0001.tiff', 'view2/view2_0001.tiff', 'view3/view3_0001.tiff', 'view4/view4_0001.tiff'};
fid = fopen(fullfile(sc.colmap_dir, 'cameras.txt'), 'w');
fprintf(fid, '# Camera list\n1 SIMPLE_PINHOLE %d %d %.10g %.10g %.10g\n', w, w, cams(1).f, w / 2, w / 2);
fclose(fid);
fid = fopen(fullfile(sc.colmap_dir, 'images.txt'), 'w');
fprintf(fid, '# Image list\n');
for k = 1:4
    t = -cams(k).R * cams(k).C(:);
    fprintf(fid, '%d %.15g %.15g %.15g %.15g %.15g %.15g %.15g 1 %s\n\n', k, ...
        rotm_to_quat(cams(k).R), t, names{k});
end
fclose(fid);
views = cell(4, 1);
for k = 1:4
    views{k} = render(cams(k), w, surfs, act);
end
bounds = [1 1 w w; 1 w+1 w 2*w; 1 2*w+1 w 3*w; 1 3*w+1 w 4*w];
sc.canvas = assemble_canvas(views, bounds);
sc.views = views;
sc.bounds = bounds;
sc.json_path = fullfile(folder, 'roi.json');
rabbit_stack_io.save_roi_json(sc.json_path, struct('schema_version', 1, ...
    'region_bounds_src', bounds, 'regions', 4, 'rotation', 0, ...
    'rabbit_panoramic', true, 'source_dims', struct('height', w, 'width', 4 * w), ...
    'coordinate_origin', 'top-left', 'unmirrored_coordinates', true, ...
    'view_order', {{'view2', 'view3', 'view1', 'view4'}}));
end

function img = render(cam, w, surfs, act)
% MATLAB pixel (row j, col i) is centred at COLMAP (i - 0.5, j - 0.5)
[I, J] = meshgrid(1:w, 1:w);
x = (I(:) - 0.5 - w / 2) / cam.f;
y = (J(:) - 0.5 - w / 2) / cam.f;
d = [x y ones(numel(x), 1)] * cam.R;          % world ray directions (R' * [x y 1]')
d = d ./ vecnorm(d, 2, 2);
C = cam.C(:)';
best = inf(numel(x), 1);
val = nan(numel(x), 1);
for s = 1:numel(surfs)
    S = surfs(s);
    switch S.type
        case 'sphere'
            oc = C - S.c;
            b = d * oc';
            c = oc * oc' - S.r ^ 2;
            disc = b .^ 2 - c;
            tt = -b - sqrt(max(disc, 0));
            hit = disc >= 0 & tt > 0;
        case 'square'
            tt = -C(3) ./ d(:, 3);
            P = C + tt .* d;
            hit = tt > 0 & abs(P(:, 1) - S.c(1)) <= S.r & abs(P(:, 2) - S.c(2)) <= S.r;
    end
    upd = hit & tt < best;
    best(upd) = tt(upd);
    if isempty(S.value)
        X = C + tt(upd) .* d(upd, :);
        val(upd) = act(X);
    else
        val(upd) = S.value;
    end
end
img = reshape(val, w, w);
end

function [d_min, ahead] = ray_point_distance(P, C, Q)
% Distance from Q to the segment from each P to C, and whether the
% closest point lies between them
u = C - P;
L = vecnorm(u, 2, 2);
u = u ./ L;
s = sum((Q - P) .* u, 2);
ahead = s > 0 & s < L;
cp = P + s .* u;
d_min = vecnorm(cp - Q, 2, 2);
end

function c = centroids(pts, faces)
c = (pts(faces(:, 1), :) + pts(faces(:, 2), :) + pts(faces(:, 3), :)) / 3;
end

function [pts, faces] = plane_mesh(half, n)
% Square at z = 0, n x n cells, normals +z
g = linspace(-half, half, n + 1);
[X, Y] = meshgrid(g, g);
pts = [X(:) Y(:) zeros(numel(X), 1)];
idx = reshape(1:(n + 1)^2, n + 1, n + 1);
faces = zeros(0, 3);
for i = 1:n
    for j = 1:n
        a = idx(i, j); b = idx(i + 1, j); c = idx(i + 1, j + 1); d = idx(i, j + 1);
        faces(end + 1, :) = [a b c]; %#ok<AGROW>
        faces(end + 1, :) = [a c d]; %#ok<AGROW>
    end
end
nrm = cross(pts(faces(:, 2), :) - pts(faces(:, 1), :), pts(faces(:, 3), :) - pts(faces(:, 1), :), 2);
flip = nrm(:, 3) < 0;
faces(flip, :) = faces(flip, [1 3 2]);
end

function [pts, faces] = icosphere(level)
% Unit icosphere, outward winding
t = (1 + sqrt(5)) / 2;
pts = [-1 t 0; 1 t 0; -1 -t 0; 1 -t 0; 0 -1 t; 0 1 t; 0 -1 -t; 0 1 -t; ...
    t 0 -1; t 0 1; -t 0 -1; -t 0 1];
pts = pts ./ vecnorm(pts, 2, 2);
faces = [1 12 6; 1 6 2; 1 2 8; 1 8 11; 1 11 12; 2 6 10; 6 12 5; 12 11 3; 11 8 7; 8 2 9; ...
    4 10 5; 4 5 3; 4 3 7; 4 7 9; 4 9 10; 5 10 6; 3 5 12; 7 3 11; 9 7 8; 10 9 2];
for L = 1:level
    E = sort([faces(:, [1 2]); faces(:, [2 3]); faces(:, [3 1])], 2);
    [E, ~, ie] = unique(E, 'rows');
    mid = (pts(E(:, 1), :) + pts(E(:, 2), :)) / 2;
    mid = mid ./ vecnorm(mid, 2, 2);
    m = size(pts, 1) + (1:size(E, 1))';
    pts = [pts; mid]; %#ok<AGROW>
    nf = size(faces, 1);
    a = m(ie(1:nf)); b = m(ie(nf + 1:2 * nf)); c = m(ie(2 * nf + 1:end));
    faces = [faces(:, 1) a c; faces(:, 2) b a; faces(:, 3) c b; a b c];
end
c = centroids(pts, faces);
nrm = cross(pts(faces(:, 2), :) - pts(faces(:, 1), :), pts(faces(:, 3), :) - pts(faces(:, 1), :), 2);
flip = sum(nrm .* c, 2) < 0;
faces(flip, :) = faces(flip, [1 3 2]);
end

function canvas = assemble_canvas(views_src, bounds)
% apply_regions in analyse_optical_mapping, rotation 0
hh = bounds(:, 3) - bounds(:, 1) + 1;
ww = bounds(:, 4) - bounds(:, 2) + 1;
H = max(hh);
canvas = zeros(H, sum(ww));
start = 1;
for k = 1:4
    crows = 1 + floor((H - hh(k)) / 2) : floor((H - hh(k)) / 2) + hh(k);
    ccols = start : start + ww(k) - 1;
    src = views_src{k};
    switch k
        case 1, tile = rot90(src);
        case 2, tile = fliplr(rot90(fliplr(flipud(src))));
        case 3, tile = fliplr(rot90(fliplr(src)));
        case 4, tile = fliplr(rot90(fliplr(flipud(src))));
    end
    canvas(crows, ccols) = tile;
    start = start + ww(k);
end
end

function q = rotm_to_quat(R)
tr = trace(R);
if tr > 0
    s = 2 * sqrt(tr + 1);
    q = [s / 4, (R(3, 2) - R(2, 3)) / s, (R(1, 3) - R(3, 1)) / s, (R(2, 1) - R(1, 2)) / s];
elseif R(1, 1) > R(2, 2) && R(1, 1) > R(3, 3)
    s = 2 * sqrt(1 + R(1, 1) - R(2, 2) - R(3, 3));
    q = [(R(3, 2) - R(2, 3)) / s, s / 4, (R(1, 2) + R(2, 1)) / s, (R(1, 3) + R(3, 1)) / s];
elseif R(2, 2) > R(3, 3)
    s = 2 * sqrt(1 + R(2, 2) - R(1, 1) - R(3, 3));
    q = [(R(1, 3) - R(3, 1)) / s, (R(1, 2) + R(2, 1)) / s, s / 4, (R(2, 3) + R(3, 2)) / s];
else
    s = 2 * sqrt(1 + R(3, 3) - R(1, 1) - R(2, 2));
    q = [(R(2, 1) - R(1, 2)) / s, (R(1, 3) + R(3, 1)) / s, (R(2, 3) + R(3, 2)) / s, s / 4];
end
q = q / norm(q);
end

function write_ply(path, pts, faces)
fid = fopen(path, 'w');
fprintf(fid, ['ply\nformat ascii 1.0\nelement vertex %d\nproperty float x\n' ...
    'property float y\nproperty float z\nelement face %d\n' ...
    'property list uchar int vertex_indices\nend_header\n'], size(pts, 1), size(faces, 1));
fprintf(fid, '%.9g %.9g %.9g\n', pts');
fprintf(fid, '3 %d %d %d\n', (faces - 1)');
fclose(fid);
end
