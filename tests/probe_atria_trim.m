function probe_atria_trim

%% Probe: the mesh is cut above the OM data before the projection
% Collin Snitchler
% 03.12.2026
% Checks (rabbit_rhythm_reproject.atria_trim on a synthetic heart: a sphere
% of radius 20 mm opened at the top, z > 14 mm, seen by four views of a
% turning heart, 8 frames each; the OM views have data only below
% z = 5 mm, the "atria" above it have none):
%   T1 the surface above the data with no data in any view is cut; what is
%      left reaches at most about two faces above z = 5 mm
%   T2 no face over OM data is cut, and the projection on the cut mesh
%      assigns as many faces as on the whole mesh
%   T3 one open edge (M8 PASS, one loop); the cut mesh is written and the
%      record says the faces, the area and the source mesh
%   T4 without OM data (an all-NaN map) nothing is cut and the mesh is kept
%   T5 without a turning heart's frames (one frame per view) nothing is cut
%   T6 the app's projection button (run_from_app) cuts as many faces as the
%      Reconstruction tab's path and projects onto the cut mesh
%   T7 a closed (sealed) mesh: the base is the end with the longer stretch
%      past the data (+z here); the surface above the data that holds the
%      highest face is cut, leaving one open edge; the apex stays and no
%      face with OM data loses its value
%   T8 a closed mesh without OM data stays closed

assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
pass = 0;
fail = 0;
    function check(name, ok, detail)
        if ok
            pass = pass + 1;
            fprintf('PASS %s\n', name);
        else
            fail = fail + 1;
            fprintf('FAIL %s: %s\n', name, detail);
        end
    end

root = tempname;
mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's'));
act = @(X) 50 + 0.4 * X(:, 1) + 0.3 * X(:, 2) + 0.2 * X(:, 3) + 0 ./ double(X(:, 3) <= 5);  % NaN above 5 mm

[pts, faces] = icosphere(4);
pts = 20 * pts;
c = (pts(faces(:, 1), :) + pts(faces(:, 2), :) + pts(faces(:, 3), :)) / 3;
faces = faces(c(:, 3) <= 14, :);                     % open at the top, as a membrane mesh at the base
used = unique(faces(:));
remap = zeros(size(pts, 1), 1);
remap(used) = 1:numel(used);
pts = pts(used, :);
faces = remap(faces);
c = (pts(faces(:, 1), :) + pts(faces(:, 2), :) + pts(faces(:, 3), :)) / 3;
w = 200;
sc = make_scene(root, 'turning', pts, faces, 8, w, act);
args = {'ColmapDir', sc.colmap_dir, 'ViewCameras', sc.view_cameras, 'UnitScale', 1};
out_ply = fullfile(root, 'mesh-trimmed.ply');
[mesh_out, rec] = rabbit_rhythm_reproject.atria_trim(sc.canvas, sc.json_path, sc.mesh_path, out_ply, args{:});
m = rabbit_rhythm_reproject.read_ply_mesh(out_ply);
cz = (m.pts(m.faces(:, 1), 3) + m.pts(m.faces(:, 2), 3) + m.pts(m.faces(:, 3), 3)) / 3;
edge = 3 * median(vecnorm(pts(faces(:, 1), :) - pts(faces(:, 2), :), 2, 2));
above = c(:, 3) > 5 + edge;
check('T1 the surface above the data is cut', rec.applied && max(cz) <= 5 + edge && ...
    rec.faces_trimmed >= 0.9 * nnz(above), sprintf('applied %d, max z %.2f, cut %d of %d above', ...
    rec.applied, max(cz), rec.faces_trimmed, nnz(above)));
r_all = rabbit_rhythm_reproject.run(sc.canvas, sc.json_path, args{:}, 'MeshFile', sc.mesh_path);
r_cut = rabbit_rhythm_reproject.run(sc.canvas, sc.json_path, args{:}, 'MeshFile', mesh_out);
check('T2 no face over OM data cut; as many faces assigned', rec.faces_over_data_trimmed == 0 && ...
    nnz(r_cut.mask) == nnz(r_all.mask), sprintf('over data cut %d, assigned %d vs %d', ...
    rec.faces_over_data_trimmed, nnz(r_cut.mask), nnz(r_all.mask)));
check('T3 one open edge, written and recorded', strcmp(mesh_out, out_ply) && rec.m8.pass && ...
    rec.m8.measured.n_loops == 1 && rec.area_trimmed_mm2 > 0 && strcmp(rec.source, sc.mesh_path) && ...
    numel(rec.source_sha256) == 64 && size(m.faces, 1) == numel(r_all.mask) - rec.faces_trimmed, ...
    sprintf('loops %d, faces %d', rec.m8.measured.n_loops, size(m.faces, 1)));

addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
fig = uifigure('Visible', 'off');
close_fig = onCleanup(@() delete(fig));
app = struct('opticalmappingUIFigure', fig, 'processed_data', struct('activation_map', sc.canvas), ...
    'file_info', struct('file', '', 'name', '', 'path', root, 'type', ''));
out_app = fullfile(root, 'app_out');
mkdir(out_app);
headless_push('uigetfile', sc.json_path);
headless_push('uigetdir', sc.colmap_dir);
headless_push('uigetfile', sc.mesh_path);
headless_push('uigetdir', out_app);
headless_push('uiconfirm', 'Map only');
headless_push('uiconfirm', 'Project unflipped');
ra = rabbit_rhythm_reproject.run_from_app(app);
ok6 = isstruct(ra) && isfield(ra, 'mesh_trim') && isstruct(ra.mesh_trim) && isfield(ra.mesh_trim, 'faces_trimmed') && ra.mesh_trim.applied && ...
    ra.mesh_trim.faces_trimmed == rec.faces_trimmed && numel(ra.mask) == size(m.faces, 1) && ...
    exist(ra.mesh_trim.file, 'file') == 2;
detail6 = 'no result';
if isstruct(ra) && isfield(ra, 'mesh_trim') && isfield(ra.mesh_trim, 'faces_trimmed')
    detail6 = sprintf('app cut %d, tab path cut %d, faces %d', ra.mesh_trim.faces_trimmed, rec.faces_trimmed, ...
        numel(ra.mask));
end
check('T6 the app''s projection cuts the same faces', ok6, detail6);
delete(close_fig);

[cp, cf] = icosphere(4);
cp = 20 * cp;
scc = make_scene(root, 'closed', cp, cf, 8, w, act);
argsc = {'ColmapDir', scc.colmap_dir, 'ViewCameras', scc.view_cameras, 'UnitScale', 1};
[mc, recc] = rabbit_rhythm_reproject.atria_trim(scc.canvas, scc.json_path, scc.mesh_path, ...
    fullfile(root, 'mesh-trimmed-closed.ply'), argsc{:});
mmc = rabbit_rhythm_reproject.read_ply_mesh(mc);
czc = (mmc.pts(mmc.faces(:, 1), 3) + mmc.pts(mmc.faces(:, 2), 3) + mmc.pts(mmc.faces(:, 3), 3)) / 3;
rc_all = rabbit_rhythm_reproject.run(scc.canvas, scc.json_path, argsc{:}, 'MeshFile', scc.mesh_path);
rc_cut = rabbit_rhythm_reproject.run(scc.canvas, scc.json_path, argsc{:}, 'MeshFile', mc);
check('T7 closed mesh: the top above the data is cut, one open edge', recc.applied && recc.closed && ...
    recc.m8.pass && recc.m8.measured.n_loops == 1 && max(czc) <= 5 + edge && min(czc) < -15 && ...
    recc.faces_over_data_trimmed == 0 && nnz(rc_cut.mask) == nnz(rc_all.mask), ...
    sprintf('applied %d, loops %d, z %.1f..%.1f, assigned %d vs %d', recc.applied, ...
    recc.m8.measured.n_loops, min(czc), max(czc), nnz(rc_cut.mask), nnz(rc_all.mask)));
out_c2 = fullfile(root, 'mesh-trimmed-closed-none.ply');
[mc2, recc2] = rabbit_rhythm_reproject.atria_trim(nan(size(scc.canvas)), scc.json_path, scc.mesh_path, ...
    out_c2, argsc{:});
check('T8 closed mesh without OM data stays closed', ~recc2.applied && strcmp(mc2, scc.mesh_path) && ...
    exist(out_c2, 'file') ~= 2, recc2.reason);

out2 = fullfile(root, 'mesh-trimmed-none.ply');
[mesh2, rec2] = rabbit_rhythm_reproject.atria_trim(nan(size(sc.canvas)), sc.json_path, sc.mesh_path, out2, args{:});
check('T4 no OM data: nothing cut', ~rec2.applied && strcmp(mesh2, sc.mesh_path) && ...
    strcmp(rec2.reason, 'no OM data') && exist(out2, 'file') ~= 2, rec2.reason);

sc1 = make_scene(root, 'still', pts, faces, 1, w, act);
out3 = fullfile(root, 'mesh-trimmed-still.ply');
[mesh3, rec3] = rabbit_rhythm_reproject.atria_trim(sc1.canvas, sc1.json_path, sc1.mesh_path, out3, ...
    'ColmapDir', sc1.colmap_dir, 'ViewCameras', sc1.view_cameras, 'UnitScale', 1);
check('T5 no turning frames: nothing cut', ~rec3.applied && strcmp(mesh3, sc1.mesh_path) && ...
    contains(rec3.reason, 'turntable') && exist(out3, 'file') ~= 2, rec3.reason);

fprintf('PROBE_ATRIA_TRIM RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_atria_trim %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_atria_trim\n');
    error('%d check(s) failed.', fail);
end
end

function sc = make_scene(root, tag, pts, faces, n_frames, w, act)
% The mesh, a COLMAP model of four views turning about z (n_frames each,
% 10 degrees apart), the ROI JSON and the canvas of frame 1's views
folder = fullfile(root, tag);
mkdir(folder);
sc.mesh_path = fullfile(folder, 'mesh.ply');
write_ply(sc.mesh_path, pts, faces);
sc.colmap_dir = fullfile(folder, 'model');
mkdir(sc.colmap_dir);
f = 500;
fid = fopen(fullfile(sc.colmap_dir, 'cameras.txt'), 'w');
fprintf(fid, '# Camera list\n1 SIMPLE_PINHOLE %d %d %.10g %.10g %.10g\n', w, w, f, w / 2, w / 2);
fclose(fid);
fid = fopen(fullfile(sc.colmap_dir, 'images.txt'), 'w');
fprintf(fid, '# Image list\n');
views = cell(4, 1);
sc.view_cameras = cell(1, 4);
id = 0;
for k = 1:4
    for n = 1:n_frames
        az = 90 * (k - 1) + 10 * (n - 1);
        C = 120 * [cosd(az), sind(az), 0];
        R = look_at(C);
        name = sprintf('syn_view%d_frame_%04d.tiff', k, n);
        id = id + 1;
        fprintf(fid, '%d %.15g %.15g %.15g %.15g %.15g %.15g %.15g 1 %s\n\n', id, rotm_to_quat(R), -R * C(:), name);
        if n == 1
            sc.view_cameras{k} = name;
            views{k} = render(C, R, f, w, act);
        end
    end
end
fclose(fid);
bounds = [1 1 w w; 1 w+1 w 2*w; 1 2*w+1 w 3*w; 1 3*w+1 w 4*w];
sc.canvas = assemble_canvas(views, bounds);
sc.json_path = fullfile(folder, 'roi.json');
rabbit_stack_io.save_roi_json(sc.json_path, struct('schema_version', 1, ...
    'region_bounds_src', bounds, 'regions', 4, 'rotation', 0, ...
    'rabbit_panoramic', true, 'source_dims', struct('height', w, 'width', 4 * w), ...
    'coordinate_origin', 'top-left', 'unmirrored_coordinates', true, ...
    'view_order', {{'view2', 'view3', 'view1', 'view4'}}));
end

function R = look_at(C)
% World-to-camera rotation of a camera at C looking at the origin (y down)
z = -C(:) / norm(C);
x = cross(z, [0; 0; 1]);
x = x / norm(x);
y = cross(z, x);
R = [x'; y'; z'];
end

function img = render(C, R, f, w, act)
% The sphere of radius 20 mm seen through each pixel centre; NaN where the
% ray misses it or act is NaN
[I, J] = meshgrid(1:w, 1:w);
x = (I(:) - 0.5 - w / 2) / f;
y = (J(:) - 0.5 - w / 2) / f;
d = [x y ones(numel(x), 1)] * R;
d = d ./ vecnorm(d, 2, 2);
b = d * C(:);
cc = C * C(:) - 400;
disc = b .^ 2 - cc;
tt = -b - sqrt(max(disc, 0));
hit = disc >= 0 & tt > 0;
val = nan(numel(x), 1);
X = C + tt(hit) .* d(hit, :);
val(hit) = act(X);
img = reshape(val, w, w);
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
c = (pts(faces(:, 1), :) + pts(faces(:, 2), :) + pts(faces(:, 3), :)) / 3;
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
        case 2, tile = fliplr(rot90(src, 3));
        case 3, tile = fliplr(rot90(fliplr(src)));
        case 4, tile = fliplr(rot90(src, 3));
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
