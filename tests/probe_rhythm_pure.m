function probe_rhythm_pure
%% Probe: reprojection onto a box mesh with known per-view ramps
% Collin Snitchler
% 06.10.2026
% Builds a closed box mesh, four pinhole cameras looking at it from the
% four sides (ROI order view2;view3;view1;view4) and a 4-view activation
% canvas whose value in each view is a known linear ramp, then runs
% rabbit_rhythm_reproject.run with the default method. Checks that:
%   - no RHYTHM source is shipped (third_party/RHYTHM keeps only its
%     licence and notice) and no .m in the repository calls a removed
%     RHYTHM helper or the removed projection paths;
%   - the projection leaves no figure, restores the current folder and
%     writes nothing into it;
%   - each side of the box is assigned to the camera facing it, with the
%     ramp value at the projected face centre;
%   - a frame stack is projected as a per-face time series;
%   - the projected PLY gives a vertex the mean of its assigned faces
%     only (NaN when it has none), never averaging in unassigned zeros;
%   - Method 'rhythm' and 'reimplementation' are refused;
%   - on a dense box WEIFR recovers the ramp, and the faces it leaves out
%     are exactly those no view may give a value (from the geometry and
%     the edge weights);
%   - views mirrored for the sparse model (ViewFlips) project like
%     unmirrored ones, and a shift on a flipped axis is turned round
%    .
% Usage: matlab -batch "addpath('<repo>/tests'); probe_rhythm_pure"
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
pass = 0;
fail = 0;

%% No RHYTHM source is shipped
% third_party/RHYTHM holds no .m file; its License.txt (MIT, kept for the
% cone filter adapted in rabbit_mesh_cleanup.conefilt) is unchanged and its
% NOTICE.md says no source is vendored
rhythm_dir = fullfile(repo_dir, 'third_party', 'RHYTHM');
m_left = dir(fullfile(rhythm_dir, '**', '*.m'));
notice = fileread(fullfile(rhythm_dir, 'NOTICE.md'));
lic_hash = sha256_file(fullfile(rhythm_dir, 'License.txt'));
record('V1 third_party/RHYTHM has no .m files; License.txt unchanged; NOTICE.md says no source is vendored', ...
    isempty(m_left) && ~isfolder(fullfile(rhythm_dir, 'Source Code')) && ...
    strcmp(lic_hash, 'f8733d16cab8eca9f8269363f806a280ab2a19b793244a66c9e80aa9ed871c64') && ...
    contains(notice, 'No RHYTHM source code is vendored') && contains(notice, 'rabbit_mesh_cleanup.conefilt'), ...
    sprintf('%d .m files left; License.txt %s', numel(m_left), lic_hash(1:12)));

%% Synthetic scene: 400x400 views (binned 4x4), coarse 12x12 box sides
root = tempname;
mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's')); %#ok<NASGU>
sc = build_scene(root, 'coarse', 12, 400, 1500);
canvas = sc.canvas; json_path = sc.json_path; colmap_dir = sc.colmap_dir;
mesh_path = sc.mesh_path; views = sc.views; names = sc.names;
pts = sc.pts; faces = sc.faces; normal = sc.normal;
expected_view = sc.expected_view; expected = sc.expected; inner = sc.inner;

%% Default method
frames = cat(3, canvas, 2 * canvas, 3 * canvas);
out_dir = fullfile(root, 'out');
here = pwd;
listing0 = dir(here);
figs0 = findall(0, 'type', 'figure');
tic;
r = rabbit_rhythm_reproject.run(canvas, json_path, 'ColmapDir', colmap_dir, ...
    'MeshFile', mesh_path, 'UnitScale', 1, 'Frames', frames, 'Fps', 8, ...
    'OutDir', out_dir);
t_default = toc;
figs1 = findall(0, 'type', 'figure');
listing1 = dir(here);
record('P3 no figure left, folder restored, nothing written to it', ...
    numel(figs1) == numel(figs0) && strcmp(pwd, here) && ...
    numel(listing1) == numel(listing0), ...
    sprintf('figures %d->%d files %d->%d, %.1f s', numel(figs0), numel(figs1), ...
    numel(listing0), numel(listing1), t_default));
record('P4 view cameras resolved by view number (row 1 is view2)', ...
    isequal(r.view_names_used(:)', names), strjoin(r.view_names_used, ' '));

assigned_view = r.viewi(:, end);
side_ok = mean(assigned_view(inner) == expected_view(inner));
record('P5 inner side faces are assigned to the camera facing them', ...
    side_ok == 1 && all(r.mask(inner)), sprintf('%.4f of %d', side_ok, nnz(inner)));
err = abs(r.dataProj(inner) - expected(inner));
record('P6 projected values match the ramp at the face centre', ...
    median(err) < 0.3 && prctile(err, 99) < 1.0, ...
    sprintf('median %.3f p99 %.3f max %.3f', median(err), prctile(err, 99), max(err)));
topbot = abs(normal(:, 3)) > 0.99;
record('P7 top and bottom (grazing in every view) are never a DIRECT view', ...
    ~any(ismember(r.viewi(topbot, end), 1:4)) && all(r.dataProj(~r.mask) == 0), ...
    sprintf('%.3f unassigned, rest EDGE', mean(~r.mask(topbot))));
ser = r.series(r.mask, :);
lin = abs(ser - r.dataProj(r.mask) * [1 2 3]);
record('P8 frame stack projected as a per-face time series', ...
    isequal(size(r.series), [size(faces, 1) 3]) && max(lin(:)) < 1e-9 && ...
    all(isnan(r.series(~r.mask, 1))), sprintf('max deviation %.2g', max(lin(:))));
v = load(r.video_path);
record('P9 video MAT saved for the viewer', ...
    isequal(size(v.face_series), [size(faces, 1) 3]) && ...
    isequal(size(v.vertex_series), [size(pts, 1) 3]) && v.fps == 8 && ...
    isequal(v.faces, faces), r.video_path);

%% NaN pixels are left out, not spread
nan_canvas = canvas;
nan_canvas(:, 1:40) = NaN;   % a strip of view2 (rotated into the canvas)
r_nan = rabbit_rhythm_reproject.run(nan_canvas, json_path, 'ColmapDir', colmap_dir, ...
    'MeshFile', mesh_path, 'UnitScale', 1);
in_range = true;
for k = 1:4
    sel = r_nan.mask & r_nan.viewi(:, end) == k;
    in_range = in_range && all(r_nan.dataProj(sel) >= min(views{k}(:)) & ...
        r_nan.dataProj(sel) <= max(views{k}(:)));
end
record('P10 NaN source pixels never produce NaN or out-of-range values', ...
    all(isfinite(r_nan.dataProj)) && in_range, sprintf('%d assigned', nnz(r_nan.mask)));

%% The projected PLY never averages unassigned faces in as 0
% Two faces share vertices 2 and 3; only face 1 is assigned (12 ms), so
% vertices 1-3 carry 12 and vertex 4 (only in the unassigned face) NaN.
two = struct('pts', [0 0 0; 1 0 0; 0 1 0; 1 1 0], 'faces', [1 2 3; 2 4 3]);
two_ply = [tempname '.ply'];
rabbit_rhythm_reproject.write_projected_ply(two_ply, two, [12; 0], [true; false]);
two_txt = fileread(two_ply);
delete(two_ply);
two_body = regexp(two_txt, 'end_header\s*(.*)', 'tokens', 'once');
two_vals = sscanf(two_body{1}, '%f');
two_act = two_vals(4:4:16)';
record('P13 projected PLY: assigned faces only, NaN where no face is assigned', ...
    isequaln(two_act, [12 12 12 NaN]), mat2str(two_act));

%% Rotation 1 and 3 canvases: regions_chosen's slot order
% Unequal regions (the real 2026-07-31 sizes), assembled as the app does:
% sorted by first column, then rotation 3 swaps slots 3 and 4 and rotation
% 1 takes the order 4 3 1 2. split_canvas must return each ROI row's crop.
b_real = [1 1 400 428; 29 618 381 969; 44 1126 377 1477; 42 1666 400 1957];
frame = reshape(1:400 * 2000, 400, 2000);
split_ok = true;
for rot = [1 3]
    c = app_canvas(frame, b_real, rot);
    sv = rabbit_rhythm_reproject.split_canvas(c, b_real, rot);
    for k = 1:4
        crop = frame(b_real(k, 1):b_real(k, 3), b_real(k, 2):b_real(k, 4));
        split_ok = split_ok && isequal(sv{k}, crop);
    end
end
record('P14 rotation 1/3 canvases split back to each ROI row''s crop', split_ok, '');

%% FlipRows turns each view the right way up before projection
w_scene = size(views{1}, 2);
h_scene = size(views{1}, 1);
bounds_scene = [1 1 h_scene w_scene; 1 w_scene+1 h_scene 2*w_scene; ...
    1 2*w_scene+1 h_scene 3*w_scene; 1 3*w_scene+1 h_scene 4*w_scene];
flip_canvas = assemble_canvas(cellfun(@flipud, views, 'UniformOutput', false), bounds_scene);
r_flip = rabbit_rhythm_reproject.run(flip_canvas, json_path, 'ColmapDir', colmap_dir, ...
    'MeshFile', mesh_path, 'UnitScale', 1, 'FlipRows', true);
record('P15 FlipRows on an upside-down canvas gives the same projection', ...
    isequal(r_flip.mask, r.mask) && max(abs(r_flip.dataProj - r.dataProj)) < 1e-9, ...
    sprintf('%d assigned', nnz(r_flip.mask)));

%% ViewFlips: views whose SfM images were mirrored
% The cameras image views{k}; a canvas holding views 1 and 4 left-right
% mirrored and view 2 upside down (as the OM data of mirrored views is,
% relative to the flipped SfM images) with ViewFlips lr/ud/none/lr must
% give the same projection, including the frame series (P18-P19; the
% shift rule is P20, on the dense scene below).
vf_views = views;
vf_views{1} = fliplr(views{1}); vf_views{2} = flipud(views{2}); vf_views{4} = fliplr(views{4});
vf_canvas = assemble_canvas(vf_views, bounds_scene);
vf_frames = cat(3, vf_canvas, 2 * vf_canvas, 3 * vf_canvas);
r_vf = rabbit_rhythm_reproject.run(vf_canvas, json_path, 'ColmapDir', colmap_dir, ...
    'MeshFile', mesh_path, 'UnitScale', 1, 'Frames', vf_frames, 'Fps', 8, ...
    'ViewFlips', {'lr', 'ud', 'none', 'lr'});
series_ok = isequal(isnan(r_vf.series), isnan(r.series)) && ...
    max(abs(r_vf.series(~isnan(r.series)) - r.series(~isnan(r.series)))) < 1e-9;
record('P18 ViewFlips undo mirrored views (map and frames)', ...
    isequal(r_vf.mask, r.mask) && max(abs(r_vf.dataProj - r.dataProj)) < 1e-9 && ...
    series_ok && isequal(r_vf.view_flips, {'lr', 'ud', 'none', 'lr'}), ...
    sprintf('%d assigned', nnz(r_vf.mask)));
r_nf = rabbit_rhythm_reproject.run(vf_canvas, json_path, 'ColmapDir', colmap_dir, ...
    'MeshFile', mesh_path, 'UnitScale', 1);
record('P19 without ViewFlips the mirrored canvas projects differently', ...
    max(abs(r_nf.dataProj(inner) - r.dataProj(inner))) > 1, '');

%% Frames with missing data do not blank the map
% Frame 2 entirely NaN (a dropped frame) and one NaN pixel in frame 3: the
% map keeps its faces, frame 2 is NaN in the series, the others as before.
gap_frames = frames;
gap_frames(:, :, 2) = NaN;
gap_frames(200, 200, 3) = NaN;
r_gap = rabbit_rhythm_reproject.run(canvas, json_path, 'ColmapDir', colmap_dir, ...
    'MeshFile', mesh_path, 'UnitScale', 1, 'Frames', gap_frames, 'Fps', 8, ...
    'OutDir', fullfile(root, 'out_gap'));
keep = r.mask & r_gap.mask;
dev = abs(r_gap.series(keep, [1 3]) - r.series(keep, [1 3]));
record('P16 an all-NaN frame is left out of the mask and is NaN in the series', ...
    nnz(r_gap.mask) >= 0.99 * nnz(r.mask) && all(isnan(r_gap.series(:, 2))) && ...
    median(dev(:)) < 1e-9 && contains(r_gap.method_note, '1 of 3 OM frames'), ...
    sprintf('assigned %d vs %d; note: %s', nnz(r_gap.mask), nnz(r.mask), r_gap.method_note));
% A strip of NaN in one frame removes more than 5 % of the map: noted
strip_frames = frames;
strip_frames(:, 1:200, 1) = NaN;
r_strip = rabbit_rhythm_reproject.run(canvas, json_path, 'ColmapDir', colmap_dir, ...
    'MeshFile', mesh_path, 'UnitScale', 1, 'Frames', strip_frames, 'Fps', 8, ...
    'OutDir', fullfile(root, 'out_strip'));
record('P17 a mask that removes more than 5 % of the map is noted', ...
    contains(r_strip.method_note, 'activation map''s pixels are left out'), r_strip.method_note);

%% The removed methods are refused
% Method 'rhythm' (RHYTHM's dataProjection02) and 'reimplementation' (its
% MATLAB transcription) no longer exist: each is refused with BadMethod,
% naming WEIFR, before anything is read
refused = {};
for m = {'rhythm', 'reimplementation', 'RHYTHM'}
    try
        rabbit_rhythm_reproject.run(canvas, json_path, 'ColmapDir', colmap_dir, ...
            'MeshFile', mesh_path, 'UnitScale', 1, 'Method', m{1});
    catch e
        if strcmp(e.identifier, 'analyse_om:Reprojection:BadMethod') && contains(e.message, 'WEIFR') && ...
                contains(e.message, 'still open')
            refused{end + 1} = m{1}; %#ok<AGROW>
        end
    end
end
record('P11 Method ''rhythm'' and ''reimplementation'' are refused, naming WEIFR', ...
    numel(refused) == 3, sprintf('refused: %s', strjoin(refused, ', ')));

%% WEIFR on a dense box imaged at 100x100
% The ramp is recovered on the inner faces and on every assigned face
% with a ramp value. Face by face, the faces WEIFR leaves out are exactly
% those no view may give a value: a face faces no camera within the angle
% cap (the angle between its normal and the ray to each camera centre,
% from the geometry), or it is below the edge threshold in every view it
% faces within the cap (the views' cone-filtered silhouette edge weights).
% The box is convex and every view is data over its whole frame, so no
% face is left out by the depth test or the tissue outline.
sd = build_scene(root, 'dense', 45, 100, 337.5);
tic;
r_a = rabbit_rhythm_reproject.run(sd.canvas, sd.json_path, 'ColmapDir', sd.colmap_dir, ...
    'MeshFile', sd.mesh_path, 'UnitScale', 1);
t_a = toc;
err_a = median(abs(r_a.dataProj(sd.inner) - sd.expected(sd.inner)));
cov_a = mean(r_a.mask(sd.inner));
has_ramp = r_a.mask & ~isnan(sd.expected);
mad = median(abs(r_a.dataProj(has_ramp) - sd.expected(has_ramp)));
cap = rabbit_multiview_projection.ANGLE_CAP_DEG;
nF_d = size(sd.faces, 1);
theta_g = zeros(nF_d, 4);
for k = 1:4
    ray = sd.centres(k, :) - sd.centroid;
    theta_g(:, k) = acosd(max(-1, min(1, sum(sd.normal .* ray, 2) ./ vecnorm(ray, 2, 2))));
end
faces_none = all(theta_g > cap, 2);
ledge_a = r_a.weifr_operator.ledge;
ledge_a(theta_g > cap) = -Inf;                       % views past the cap do not count here
below_edge = max(ledge_a, [], 2) < r_a.min_edge_edge;
left_out = ~r_a.mask;
may_not = faces_none | below_edge;
unexplained = find(left_out & ~may_not);             % left out though a view may give it a value
wrongly_in = find(r_a.mask & may_not);               % given a value though no view may
bad_txt = '';
for f = [unexplained(1:min(3, numel(unexplained))); wrongly_in(1:min(3, numel(wrongly_in)))]'
    bad_txt = sprintf('%s; face %d theta %s edge %s', bad_txt, f, mat2str(theta_g(f, :), 3), ...
        mat2str(r_a.weifr_operator.ledge(f, :), 3));
end
record('P12 WEIFR recovers the ramp on a dense mesh at 100x100; the faces it leaves out are exactly those no view may fill', ...
    strcmp(r_a.method, 'weifr') && cov_a >= 0.95 && mad < 0.05 && err_a < 0.05 && ...
    isempty(unexplained) && isempty(wrongly_in), ...
    sprintf(['faces %d (inner %d), assigned %d, inner assigned %.3f, median error inner %.4f, all assigned with ' ...
    'a ramp %.4f (%d faces) | left out %d: facing no camera within %g deg %d, below the edge threshold in every ' ...
    'view %d, neither %d | assigned though no view may %d | %.1f s%s'], nF_d, nnz(sd.inner), nnz(r_a.mask), ...
    cov_a, err_a, mad, nnz(has_ramp), nnz(left_out), cap, nnz(left_out & faces_none), ...
    nnz(left_out & ~faces_none & below_edge), numel(unexplained), numel(wrongly_in), t_a, bad_txt));

% P20 on the dense 100x100 scene: view 1
% flipped left-right, its OM tile 3 columns right of the camera's tile
% (Shifts dx = +3 in tile terms); the adapter must turn the shift round.
wd = size(sd.views{1}, 2); hd = size(sd.views{1}, 1);
bounds_d = [1 1 hd wd; 1 wd+1 hd 2*wd; 1 2*wd+1 hd 3*wd; 1 3*wd+1 hd 4*wd];
ref_views = sd.views; ref_views{1} = fliplr(sd.views{1});
sh_views = ref_views; sh_views{1} = circshift(ref_views{1}, [0 3]);
shifts = zeros(4, 2); shifts(1, 1) = 3;
vf4 = {'lr', 'none', 'none', 'none'};
r_ref = rabbit_rhythm_reproject.run(assemble_canvas(ref_views, bounds_d), sd.json_path, ...
    'ColmapDir', sd.colmap_dir, 'MeshFile', sd.mesh_path, 'UnitScale', 1, 'ViewFlips', vf4);
r_sh = rabbit_rhythm_reproject.run(assemble_canvas(sh_views, bounds_d), sd.json_path, ...
    'ColmapDir', sd.colmap_dir, 'MeshFile', sd.mesh_path, 'UnitScale', 1, ...
    'Shifts', shifts, 'ViewFlips', vf4);
sel1 = r_ref.mask & r_sh.mask & r_ref.viewi(:, end) == 1 & sd.inner;
record('P20 a shift on a flipped axis is turned round', ...
    nnz(sel1) > 0 && median(abs(r_sh.dataProj(sel1) - r_ref.dataProj(sel1))) < 0.05 && ...
    median(abs(r_ref.dataProj(sel1) - sd.expected(sel1))) < 0.05, ...
    sprintf('%d view-1 faces, median |diff| %.4f', nnz(sel1), ...
    median(abs(r_sh.dataProj(sel1) - r_ref.dataProj(sel1)))));

%% No .m calls a removed function
% Every .m in the repository, with its comments and quoted strings taken
% out, must not call a removed RHYTHM helper or a removed projection path;
% and none of them resolves on the path to a file in the repository
gone = {'pred', 'imdist', 'configc', 'checkpoly', 'convex_intersect', 'line_intersect', 'smoothregionbdr', ...
    'conefilt', 'dataProjection02', 'ensure_rhythm_path', 'rhythm_pred', 'colmap_to_rhythm', ...
    'project_views', 'projection_jacobian', 'kernel_mean', 'face_confidence'};
[hits, n_files] = removed_calls(repo_dir, gone);
on_path = {};
for k = 1:numel(gone)
    w = which(gone{k});
    if ~isempty(w) && startsWith(w, repo_dir), on_path{end + 1} = w; end %#ok<AGROW>
end
record('V2 no .m in the repository calls a removed RHYTHM helper or projection path', ...
    n_files > 50 && isempty(hits) && isempty(on_path), ...
    sprintf('%d .m files scanned for %d names; calls: %s; on the path: %s', n_files, numel(gone), ...
    none_if_empty(hits), none_if_empty(on_path)));

fprintf('PROBE_RHYTHM_PURE RESULT: %d passed, %d failed\n', pass, fail);
if fail ~= 0
    error('PROBE_FAIL probe_rhythm_pure');
end
fprintf('PROBE_OK probe_rhythm_pure %d/0\n', pass);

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

function sc = build_scene(root, tag, n_side, w, f)
% Box mesh (n_side x n_side squares per side, tilted 0.5 deg about a
% generic axis so no two views tie exactly in normal angle), four
% w x w pinhole cameras with focal length f at 300 mm on the +/-x and
% +/-y axes, the 4-view canvas of per-view ramps 100*k + 0.2*col +
% 0.1*row, the ROI JSON and the expected face values.
half = 20;
d = 300;
h = w;
cx = w / 2; cy = h / 2;
centres = [0 d 0; -d 0 0; d 0 0; 0 -d 0];   % ROI rows 1-4
% ROI row k's camera image is named view<k> (the
% positional convention of the cut and the frame check); this fixture
% named row k's image after VIEW_ORDER{k} (row 1 'view2/...'), the old default
names = {'view1/view1_0001.tiff', 'view2/view2_0001.tiff', ...
    'view3/view3_0001.tiff', 'view4/view4_0001.tiff'};
[pts, faces] = box_mesh(half, n_side);
ax = [1 2 3] / norm([1 2 3]);
th = 0.5 * pi / 180;
K = [0 -ax(3) ax(2); ax(3) 0 -ax(1); -ax(2) ax(1) 0];
pts = pts * (eye(3) + sin(th) * K + (1 - cos(th)) * K * K)';
folder = fullfile(root, tag);
mkdir(folder);
sc.mesh_path = fullfile(folder, 'box.ply');
write_ply(sc.mesh_path, pts, faces);
R = cell(4, 1); t = cell(4, 1);
for k = 1:4
    R{k} = look_at_rotation(centres(k, :));
    t{k} = -R{k} * centres(k, :)';
end
sc.colmap_dir = fullfile(folder, 'model');
mkdir(sc.colmap_dir);
write_colmap_txt(sc.colmap_dir, f, w, h, cx, cy, R, t, names);
[cc, rr] = meshgrid(1:w, 1:h);
views = cell(4, 1);
for k = 1:4, views{k} = 100 * k + 0.2 * cc + 0.1 * rr; end
bounds = [1 1 h w; 1 w+1 h 2*w; 1 2*w+1 h 3*w; 1 3*w+1 h 4*w];
sc.canvas = assemble_canvas(views, bounds);
sc.json_path = fullfile(folder, 'roi.json');
rabbit_stack_io.save_roi_json(sc.json_path, struct('schema_version', 1, ...
    'region_bounds_src', bounds, 'regions', 4, 'rotation', 0, ...
    'rabbit_panoramic', true, 'source_dims', struct('height', h, 'width', 4 * w), ...
    'coordinate_origin', 'top-left', 'unmirrored_coordinates', true, ...
    'view_order', {{'view2', 'view3', 'view1', 'view4'}}));
% Expected value of every side face: the ramp of the view facing it, at
% the pinhole projection of the face centre.
centroid = (pts(faces(:, 1), :) + pts(faces(:, 2), :) + pts(faces(:, 3), :)) / 3;
normal = cross(pts(faces(:, 2), :) - pts(faces(:, 1), :), ...
    pts(faces(:, 3), :) - pts(faces(:, 1), :), 2);
normal = normal ./ sqrt(sum(normal .^ 2, 2));
expected_view = zeros(size(faces, 1), 1);
expected = NaN(size(faces, 1), 1);
for k = 1:4
    facing = normal * (centres(k, :)' / d) > 0.99;
    pc = (R{k} * centroid(facing, :)' + t{k})';
    X = f * pc(:, 1) ./ pc(:, 3) + cx;
    Y = f * pc(:, 2) ./ pc(:, 3) + cy;
    expected_view(facing) = k;
    % X, Y are COLMAP pixel coordinates (0-based, pixel k centred at
    % k + 0.5); the ramp is written on 1-based column/row indices, whose
    % pixel j is centred at COLMAP j - 0.5
    expected(facing) = 100 * k + 0.2 * (X + 0.5) + 0.1 * (Y + 0.5);
end
% Inner faces, from the geometry alone: on a side that faces one camera
% (normal within acos(0.99), about 8 deg, of the direction to it, so well
% inside WEIFR's angle cap), and at least two rows of faces away from a box
% edge (the cone edge weight is intentionally soft at the silhouette). The
% box is convex, so a side facing a camera is not occluded, and every view
% is data (the ramp) over its whole frame, so the faces are inside the
% tissue outline.
in_plane = abs(centroid) .* (1 - abs(round(normal)));
sc.inner = expected_view > 0 & max(in_plane, [], 2) < half - 2 * (2 * half / n_side);
sc.views = views;
sc.names = names;
sc.pts = pts;
sc.faces = faces;
sc.normal = normal;
sc.centroid = centroid;
sc.centres = centres;   % camera centres, ROI rows 1-4
sc.expected_view = expected_view;
sc.expected = expected;
end

function s = none_if_empty(c)
% The items joined with "; ", or 'none'
s = strjoin(c, '; ');
if isempty(s), s = 'none'; end
end

function [hits, n_files] = removed_calls(repo_dir, names)
% "file:line name" for each call of a name in a .m of the repository (not
% .git): comments, block comments and quoted strings are taken out first,
% and a name counts as a call when it is followed by "(" or is a whole
% statement, or follows "." (a static method). Field names (s.pred = ...)
% and longer names (rabbit_mesh_cleanup.conefilt is checked separately: it
% is the adapted function and stays) are not hits.
files = dir(fullfile(repo_dir, '**', '*.m'));
files = files(~contains({files.folder}, [filesep '.git']));
n_files = numel(files);
hits = {};
pat = ['(?<![\w.])(' strjoin(names, '|') ')\s*(\(|$|;|,)'];
pat_static = ['rabbit_rhythm_reproject\.(' strjoin(names, '|') ')\b'];
for i = 1:n_files
    p = fullfile(files(i).folder, files(i).name);
    txt = splitlines(string(fileread(p)));
    in_block = false;
    for j = 1:numel(txt)
        L = strtrim(txt(j));
        if L == "%{", in_block = true; continue; end
        if L == "%}", in_block = false; continue; end
        if in_block || startsWith(L, "function "), continue; end   % a definition is not a call
        code = strip_comment_and_strings(char(txt(j)));
        if isempty(strtrim(code)), continue; end
        m = regexp(code, pat, 'tokens', 'once');
        if isempty(m), m = regexp(code, pat_static, 'tokens', 'once'); end
        if ~isempty(m)
            hits{end + 1} = sprintf('%s:%d %s', erase(p, [repo_dir filesep]), j, m{1}); %#ok<AGROW>
        end
    end
end
end

function code = strip_comment_and_strings(line)
% The line without its quoted strings ('...' and "...") and its comment;
% a quote after a word, ")", "]", "}" or "." is a transpose, not a string
code = '';
k = 1;
n = numel(line);
while k <= n
    c = line(k);
    if c == '%'
        break;
    elseif c == '"' || (c == '''' && (isempty(code) || isempty(regexp(code(end), '[\w)\]}.''"]', 'once'))))
        e = k + 1;
        while e <= n
            if line(e) == c && e < n && line(e + 1) == c
                e = e + 2;
            elseif line(e) == c
                break;
            else
                e = e + 1;
            end
        end
        code = [code ' ']; %#ok<AGROW>
        k = e + 1;
    else
        code = [code c]; %#ok<AGROW>
        k = k + 1;
    end
end
end

function [pts, faces] = box_mesh(half, n)
% Closed axis-aligned box, n x n squares per side, outward winding.
g = linspace(-half, half, n + 1);
pts = zeros(0, 3);
faces = zeros(0, 3);
axes_ = {[1 0 0], [0 1 0], [0 0 1]};
for a = 1:3
    for sgn = [-1 1]
        nrm = sgn * axes_{a};
        u = axes_{mod(a, 3) + 1};
        v = cross(nrm, u);
        [U, V] = meshgrid(g, g);
        P = half * nrm + U(:) * u + V(:) * v;
        base = size(pts, 1);
        pts = [pts; P]; %#ok<AGROW>
        idx = reshape(1:(n + 1)^2, n + 1, n + 1) + base;
        for i = 1:n
            for j = 1:n
                a1 = idx(i, j); b1 = idx(i, j + 1);
                c1 = idx(i + 1, j + 1); d1 = idx(i + 1, j);
                faces(end + 1, :) = [a1 b1 c1]; %#ok<AGROW>
                faces(end + 1, :) = [a1 c1 d1]; %#ok<AGROW>
            end
        end
    end
end
% Merge the shared edge vertices so the mesh is closed.
[pts, ~, map] = unique(round(pts * 1e6) / 1e6, 'rows', 'stable');
faces = map(faces);
end

function canvas = app_canvas(frame, bounds_src, rotation)
% regions_chosen + apply_regions in analyse_optical_mapping (4 regions,
% any rotation), on one frame in the app's orientation.
rb = sortrows([bounds_src, bounds_src(:, 3:4) - bounds_src(:, 1:2) + 1], 2);
if rotation == 3
    rb = rb([1 2 4 3], :);
elseif rotation == 1
    rb = rb([4 3 1 2], :);
end
if any(rotation == [0 2])
    rh = rb(:, 5); rw = rb(:, 6);
else
    rh = rb(:, 6); rw = rb(:, 5);
end
H = max(rh);
canvas = zeros(H, sum(rw));
start = 1;
for k = 1:4
    x = frame(rb(k, 1):rb(k, 3), rb(k, 2):rb(k, 4));
    if k == 1
        tile = rot90(x);
    elseif k == 2 || k == 4
        tile = fliplr(rot90(fliplr(flipud(x))));
    else
        tile = fliplr(rot90(fliplr(x)));
    end
    r0 = 1 + floor((H - rh(k)) / 2);
    canvas(r0:r0 + rh(k) - 1, start:start + rw(k) - 1) = tile;
    start = start + rw(k);
end
end

function canvas = assemble_canvas(views_src, bounds)
% apply_regions in analyse_optical_mapping, rotation 0.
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

function R = look_at_rotation(c)
% World-to-camera rotation for a camera at c looking at the origin.
z = -c(:) / norm(c);
x = cross([0; 0; 1], z);
x = x / norm(x);
y = cross(z, x);
R = [x'; y'; z'];
end

function write_colmap_txt(folder, f, w, h, cx, cy, R, t, names)
fid = fopen(fullfile(folder, 'cameras.txt'), 'w');
fprintf(fid, '# Camera list\n1 SIMPLE_PINHOLE %d %d %.10g %.10g %.10g\n', w, h, f, cx, cy);
fclose(fid);
fid = fopen(fullfile(folder, 'images.txt'), 'w');
fprintf(fid, '# Image list\n');
for k = 1:numel(names)
    q = rotm_to_quat(R{k});
    fprintf(fid, '%d %.15g %.15g %.15g %.15g %.15g %.15g %.15g 1 %s\n\n', ...
        k, q, t{k}, names{k});
end
fclose(fid);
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

function h = sha256_file(path)
fid = fopen(path, 'rb');
assert(fid >= 0, 'Cannot read %s.', path);
bytes = fread(fid, Inf, '*uint8');
fclose(fid);
md = java.security.MessageDigest.getInstance('SHA-256');
digest = typecast(int8(md.digest(bytes)), 'uint8');
h = lower(reshape(dec2hex(digest, 2)', 1, []));
end
