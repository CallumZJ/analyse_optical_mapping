function probe_confidence_classes
%% Probe: confidence class per face and the Visualise checkbox for low-confidence fills
% Collin Snitchler
% 23.11.2026
% Each projection saves a class per face (1 DIRECT, 2 OVERLAP, 3 EDGE at
% the default 0.55, 4 low confidence, 5 unassigned) in <stem>_confidence.mat,
% and Visualise has "Low-confidence fills" to hide class 4 in the
% activation, OM video and conduction velocity panels. Driven through the
% app's Reproject run button, headless, on a copy of a completed run.
%   K1  0.55: class files for the map and the CV, no class-4 face, the
%       manifest defines the classes and says 0 still means unassigned in
%       the values; the checkbox is disabled and says why
%   K2a 0.30 against 0.55 with leave-one-out off (run directly with the
%       tab's inputs, which must first reproduce the tab's 0.55 classes):
%       (i) with DisagreeMs Inf, the faces that become class 4 are exactly
%       the faces gained; (ii) with the default DisagreeMs, every other face
%       that becomes class 4 has views further apart than DisagreeMs; (iii)
%       with DisagreeMs Inf, every face whose class changes within 1-3 goes
%       from 1 to 2 by gaining exactly one view with edge weight in
%       [0.30, 0.55), its largest share then below the DIRECT share, and the
%       class rules on the 0.30 weights give every face's class. Faces that
%       break one are listed
%   K2b 0.30 with the defaults (through the tab): no face assigned at 0.55
%       is lost, every face whose class moves between 1-3 and 4 has a
%       different leave-one-out drop in the two runs, and the activation
%       and CV maps have class-4 faces
%   K3  0.30: the checkbox starts unticked (low-confidence fills off by
%       default below 0.55); ticked, in all three panels only the vertices
%       of class-4 faces change, each panel has some; the captions say how
%       many faces are hidden, then shown; unticked again, the colours are
%       as before
%   K4  a projection without class files: the checkbox is disabled and
%       says to redo the projection
% Needs OM_APP_HEADLESS=1, MATLAB_PREFDIR, and OM_REDO_DS, OM_REDO_STEM and
% OM_REDO_RUN as probe_reproject_redo.
% Usage: matlab -batch "addpath('<repo>/tests'); probe_confidence_classes" -noFigureWindows
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
assert(~isempty(getenv('MATLAB_PREFDIR')), 'Set MATLAB_PREFDIR to a throw-away folder.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
addpath(fullfile(repo, 'tests', 'helpers'));
addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
stem = getenv('OM_REDO_STEM');
run_id = getenv('OM_REDO_RUN');
[root, cleanup] = om_redo_copy('probe_confidence_classes', 'OM_REDO_DS', stem, run_id); %#ok<ASGLU>
if isempty(root), return; end                      % SKIP printed
run_dir = fullfile(root, [stem '.matom'], 'reconstruction', 'runs', run_id);
out_dir = fullfile(run_dir, 'outputs', 'reprojection');
results = struct('id', {}, 'ok', {}, 'detail', {});
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);

%% The app with the run's dataset, a map, frames and a CV map (as probe_cv_projection)
saved = load(fullfile(run_dir, 'stages', 'reprojection', 'om_frame_image.mat'), 'om_image');
om_image = double(saved.om_image);
fin = isfinite(om_image);
om_image(~fin) = min(om_image(fin));
rng(7, 'twister');
map = 20 + 30 * rand(size(om_image));
frames = repmat(om_image, 1, 1, 6) .* reshape(linspace(0.9, 1.1, 6), 1, 1, []);
rng(11, 'twister');
speed = 0.2 + 0.8 * rand(size(map));
tab = rabbit_reconstruction_tab();
[ok, err] = tab.load_state(root, stem);
assert(ok, err);
app = analyse_optical_mapping;
app_cleanup = onCleanup(@() delete(app)); %#ok<NASGU>
app.bind_reconstruction_tab_for_test(tab);
app.recon.ReconstructionDatasetField.Value = fullfile(root, stem);
recording = rabbit_reconstruction_tab.recording_stem(root, stem);
app.file_info.path = root;
app.file_info.name = [recording '.fits'];
app.file_info.type = '.fits';
app.processed_data.activation_map = map;
app.processed_data.image_stack = {frames};
app.display.normalisation = 1;
app.first_processed_frame = om_image;
app.data.fps = 500;
app.processed_data.CV_map = cat(3, speed * 0.6, speed * 0.8, speed);
app.CV_method.Value = app.CV_method.Items{1};
app.recon.reconstruction_update_run_list();
items = app.recon.ReconstructionRunList.Items;
app.recon.ReconstructionRunList.Value = items{find(contains(items, run_id), 1)};

%% K1
app.recon.ReconstructionEdgeWeightField.Value = 0.55;
redo(app);
c55 = read_class(fullfile(out_dir, 'activation_confidence.mat'));
cv55 = read_class(fullfile(out_dir, 'cv_confidence.mat'));
mj = jsondecode(fileread(fullfile(out_dir, 'reprojection_manifest.json')));
cc = mj.confidence_classes;
[cb, fig] = checkbox(tab, run_id);
k1 = ~isempty(c55) && ~isempty(cv55) && ~any(c55 == 4) && ~any(cv55 == 4) && numel(cc.classes) == 5 && ...
    strcmp(cc.classes(4).name, 'LOW_CONFIDENCE') && strcmp(cc.classes(5).name, 'UNASSIGNED') && ...
    contains(cc.note, '0 still means unassigned') && isequal(cc.counts(:)', histc_5(c55)) && ...
    strcmp(cc.file, 'activation_confidence.mat') && isscalar(cb) && strcmp(cb.Enable, 'off') && ...
    contains(cb.TooltipString, '0.55');
results = add(results, 'K1 0.55: class files, no class 4, classes defined, checkbox disabled', k1, ...
    sprintf('counts %s | cv counts %s | enable %s | %s', mat2str(histc_5(c55)), mat2str(histc_5(cv55)), ...
    cb_field(cb, 'Enable'), cb_field(cb, 'TooltipString')));
close(fig, 'force');
v55 = read_cdf_values(fullfile(out_dir, 'activation_projected.cdf'));
w55 = load(fullfile(out_dir, 'activation_confidence.mat'));   % for K2's record

%% K2a: the edge-threshold rule alone (leave-one-out off)
% The tab cannot turn leave-one-out off, so the projection is run directly
% with the tab's own inputs (the map and the OM frames, "Map and video"; the
% cameras, shifts, flips and FOV read from the 0.55 projection's manifest). As a
% check of those inputs, the direct run with the defaults must give the
% tab's 0.55 classes.
mj55 = jsondecode(fileread(fullfile(out_dir, 'reprojection_manifest.json')));
if ~isfield(mj55, 'fov_mapping'), mj55.fov_mapping = []; end
if ~isfield(mj55, 'shifts'), mj55.shifts = []; end
% The manifest's shifts are those applied, turned round on flipped axes
% (run negates dx of a left-right and dy of an up-down flipped view); the
% input before that is wanted here
flips55 = reshape(cellstr(mj55.view_flips), 1, []);
if ~isempty(mj55.shifts)
    lr = contains(flips55, 'lr');
    ud = contains(flips55, 'ud');
    mj55.shifts(lr, 1) = -mj55.shifts(lr, 1);
    mj55.shifts(ud, 2) = -mj55.shifts(ud, 2);
end
% Each direct run writes its files to a folder of its own, for the
% per-face spread in its confidence file
k2_root = tempname;
mkdir(k2_root);
k2_cleanup = onCleanup(@() rmdir(k2_root, 's'));
direct = @(edge, loo, dis, tag) rabbit_rhythm_reproject.run(map, fullfile(run_dir, 'inputs', 'roi.json'), ...
    'ColmapDir', mj55.colmap_dir, 'MeshFile', mj55.mesh_file, 'ViewCameras', cellstr(mj55.view_cameras), ...
    'UnitScale', tab.run_unit_scale(run_dir), 'Shifts', mj55.shifts, 'FovMapping', mj55.fov_mapping, ...
    'ViewFlips', flips55, 'FlipRows', logical(mj55.flip_rows(:)'), ...
    'Frames', frames, 'Fps', 500, 'MinEdgeEdge', edge, 'LeaveOneOut', loo, 'DisagreeMs', dis, ...
    'OutDir', fullfile(k2_root, tag));
d55 = direct(0.55, true, [], 'defaults055');
inputs_ok = isequal(double(d55.face_class(:)), c55);
% Leave-one-out off; every other setting (the filter included) is the
% same in each pair of runs
i55 = direct(0.55, false, Inf, 'inf055');
i30 = direct(0.30, false, Inf, 'inf030');
n55 = direct(0.55, false, [], 'dis055');
n30 = direct(0.30, false, [], 'dis030');
gained_i = (i30.dataProj(:) ~= 0) & ~(i55.dataProj(:) ~= 0);
gained_n = (n30.dataProj(:) ~= 0) & ~(n55.dataProj(:) ~= 0);
ci55 = double(i55.face_class(:)); ci30 = double(i30.face_class(:));
cn55 = double(n55.face_class(:)); cn30 = double(n30.face_class(:));

%% K2a (i): DisagreeMs Inf: the faces that become class 4 at 0.30 are exactly the gained faces
new4_i = ci30 == 4 & ci55 ~= 4;
k2a1 = inputs_ok && any(gained_i) && isequal(find(new4_i), find(gained_i));
bad1 = find(xor(new4_i, gained_i));
results = add(results, 'K2a(i) 0.30, leave-one-out off, DisagreeMs Inf: new class-4 faces = the faces gained', k2a1, ...
    sprintf('inputs reproduce the tab''s 0.55 classes %d | new class 4: %d, gained: %d, differing faces: %d%s', ...
    inputs_ok, nnz(new4_i), nnz(gained_i), numel(bad1), face_list(bad1, ci55, ci30, i55, i30)));

%% K2a (ii): default DisagreeMs: every other new class-4 face has views apart by more than DisagreeMs
w_n30 = load(fullfile(k2_root, 'dis030', 'activation_confidence.mat'), 'spread');
spread_n30 = double(w_n30.spread(:));
dis_ms = n30.weifr.parameters.disagree_ms;
extra4 = cn30 == 4 & cn55 ~= 4 & ~gained_n;
bad2 = find(extra4 & ~(spread_n30 > dis_ms));
k2a2 = isempty(bad2) && isequal(find(cn30 == 4 & cn55 ~= 4 & gained_n), find(gained_n));
results = add(results, sprintf(['K2a(ii) 0.30, leave-one-out off, DisagreeMs %g: every new class-4 face not ' ...
    'gained has a view spread above %g ms'], dis_ms, dis_ms), k2a2, ...
    sprintf(['new class 4: %d (gained %d, all gained in class 4 %d), others: %d, of which spread <= %g ms: %d; ' ...
    'their spread: min %.2f median %.2f ms%s'], nnz(cn30 == 4 & cn55 ~= 4), nnz(gained_n), ...
    isequal(find(cn30 == 4 & cn55 ~= 4 & gained_n), find(gained_n)), nnz(extra4), dis_ms, numel(bad2), ...
    min([spread_n30(extra4); NaN]), median(spread_n30(extra4)), face_list(bad2, cn55, cn30, n55, n30)));

%% K2a (iii): DisagreeMs Inf: every change within classes 1-3 is a view
% below 0.55 joining a face one view had
% Face by face: the change is exactly 1 -> 2; the face gained exactly one
% counting view and lost none; that view's edge weight is in [0.30, 0.55);
% the largest share at 0.30 is below DIRECT_SHARE. And the class rules
% applied to the 0.30 weights give the projection's class of every face.
op30 = i30.weifr_operator;
prm30 = op30.params;
counting55 = i55.view_weights > 0;
counting30 = i30.view_weights > 0;
moved13 = ci55 <= 3 & ci30 <= 3 & ci55 ~= ci30;
added = counting30 & ~counting55;
removed = counting55 & ~counting30;
added_edge = max(op30.ledge .* added, [], 2);
share30 = max(i30.view_weights, [], 2);
ok3 = ci55 == 1 & ci30 == 2 & sum(added, 2) == 1 & ~any(removed, 2) & ...
    added_edge >= 0.30 & added_edge < 0.55 & share30 < prm30.DirectShare;
bad3 = find(moved13 & ~ok3);
T = zeros(3);
for q1 = 1:3
    for q2 = 1:3
        T(q1, q2) = nnz(moved13 & ci55 == q1 & ci30 == q2);
    end
end
% The class rules on the 0.30 weights (leave-one-out off, no disagreement
% limit): DIRECT when one view has DIRECT_SHARE of the weight, else OVERLAP;
% EDGE when no counting view reaches MinEdgeDirect; low confidence when no
% counting view reaches the default edge weight or the face is seen only
% past the angle cap; unassigned without a value
max_edge30 = max(op30.ledge .* counting30, [], 2);
want_cls = zeros(size(ci30));
want_cls(share30 >= prm30.DirectShare) = 1;
want_cls(share30 < prm30.DirectShare) = 2;
want_cls(max_edge30 < prm30.MinEdgeDirect) = 3;
want_cls(max_edge30 < prm30.MinEdgeDefault | op30.capped_only(:)) = 4;
want_cls(~logical(i30.mask(:))) = 5;
rules_ok = isequal(want_cls, ci30);
% For the record: the default DisagreeMs runs against the same conditions
moved_n = cn55 <= 3 & cn30 <= 3 & cn55 ~= cn30;
added_n = (n30.view_weights > 0) & ~(n55.view_weights > 0);
removed_n = (n55.view_weights > 0) & ~(n30.view_weights > 0);
edge_n = max(n30.weifr_operator.ledge .* added_n, [], 2);
ok_n = cn55 == 1 & cn30 == 2 & sum(added_n, 2) == 1 & ~any(removed_n, 2) & edge_n >= 0.30 & edge_n < 0.55 & ...
    max(n30.view_weights, [], 2) < prm30.DirectShare;
results = add(results, ['K2a(iii) 0.30, leave-one-out off, DisagreeMs Inf: every change within 1-3 is 1 -> 2 by ' ...
    'one added view with edge weight in [0.30, 0.55), largest share below the DIRECT share; class rules reproduce ' ...
    'every class'], any(moved13) && isempty(bad3) && rules_ok, ...
    sprintf(['changing within 1-3: %d (from 1/2/3 at 0.55 to 1/2/3 at 0.30: %s), breaking a condition: %d; added ' ...
    'views'' edge weights %.3f-%.3f; largest share at 0.30 median %.3f, max %.3f | class rules on the 0.30 weights ' ...
    'reproduce %d of %d faces | default DisagreeMs runs, for the record: changing within 1-3 %d, meeting the same ' ...
    'conditions %d%s'], nnz(moved13), mat2str(T), numel(bad3), min([added_edge(moved13); NaN]), ...
    max([added_edge(moved13); NaN]), median(share30(moved13)), max([share30(moved13); NaN]), nnz(want_cls == ci30), ...
    numel(ci30), nnz(moved_n), nnz(moved_n & ok_n), face_list(bad3, ci55, ci30, i55, i30)));

%% K2b: with the defaults (leave-one-out on), through the tab
app.recon.ReconstructionEdgeWeightField.Value = 0.30;
redo(app);
c30 = read_class(fullfile(out_dir, 'activation_confidence.mat'));
cv30 = read_class(fullfile(out_dir, 'cv_confidence.mat'));
v30 = read_cdf_values(fullfile(out_dir, 'activation_projected.cdf'));
w30 = load(fullfile(out_dir, 'activation_confidence.mat'));
gained = (v30 ~= 0) & ~(v55 ~= 0);
lost = (v55 ~= 0) & ~(v30 ~= 0);
% Faces whose class moves between 1-3 and 4 (either way): each must have a
% leave-one-out drop that differs between the two runs
d_55 = double(w55.dropped_view(:));
d_30 = double(w30.dropped_view(:));
swap = (c55 <= 3 & c30 == 4) | (c55 == 4 & c30 <= 3);
swap_drop = swap & d_55 ~= d_30;
k2b = ~any(lost) && all(swap_drop(swap)) && nnz(c30 == 4) > 0 && nnz(cv30 == 4) > 0;
swap_txt = '';
for f = find(swap)'
    swap_txt = sprintf(['%s; face %d: class %d -> %d, dropped view %d -> %d, weights %s -> %s, ' ...
        'edge weights %s -> %s'], swap_txt, f, c55(f), c30(f), d_55(f), d_30(f), ...
        mat2str(double(w55.view_weights(f, :)), 3), mat2str(double(w30.view_weights(f, :)), 3), ...
        mat2str(double(w55.edge_weight(f, :)), 3), mat2str(double(w30.edge_weight(f, :)), 3));
end
results = add(results, ['K2b 0.30, defaults: no 0.55 face lost; every face moving between classes 1-3 and 4 ' ...
    'has a different leave-one-out drop'], k2b, ...
    sprintf(['lost %d | class 4: %d, gained: %d, cv class 4: %d | faces moving between 1-3 and 4: %d, with a ' ...
    'different drop: %d | faces of class 1-3 at 0.30 with another class at 0.55: %d%s'], nnz(lost), ...
    nnz(c30 == 4), nnz(gained), nnz(cv30 == 4), nnz(swap), nnz(swap_drop), nnz(c30 <= 3 & c30 ~= c55), swap_txt));

%% K3
[cb, fig] = checkbox(tab, run_id);
detail = 'no enabled checkbox';
k3 = false;
if isscalar(cb) && strcmp(cb.Enable, 'on') && cb.Value == 0
    faces = getappdata(fig, 'reconstruction_activation').handle.Faces;
    act_v = unique(faces(c30 == 4, :));
    cv_v = unique(faces(cv30 == 4, :));
    tags = {'panel_projected', 'panel_video', 'panel_cv'};
    allowed = {act_v, act_v, cv_v};
    before = cellfun(@(tg) panel_colours(fig, tg), tags, 'UniformOutput', false);
    subs = cellfun(@(tg) strjoin(cellstr(findobj(fig, 'Type', 'axes', 'Tag', tg).Subtitle.String), ' '), tags, ...
        'UniformOutput', false);
    cb.Value = 1;
    cb.Callback(cb, []);
    after = cellfun(@(tg) panel_colours(fig, tg), tags, 'UniformOutput', false);
    subs_shown = cellfun(@(tg) strjoin(cellstr(findobj(fig, 'Type', 'axes', 'Tag', tg).Subtitle.String), ' '), tags, ...
        'UniformOutput', false);
    cb.Value = 0;
    cb.Callback(cb, []);
    again = cellfun(@(tg) panel_colours(fig, tg), tags, 'UniformOutput', false);
    parts = cell(1, 3);
    k3 = true;
    for k = 1:3
        changed = find(any(abs(after{k} - before{k}) > 1e-12, 2));
        only = all(ismember(changed, allowed{k}));
        k3 = k3 && ~isempty(changed) && only && contains(subs{k}, 'faces hidden') && ...
            contains(subs_shown{k}, 'steep-angle rim faces shown') && isequal(again{k}, before{k});
        parts{k} = sprintf('%s: %d vertices changed, only class-4 vertices %d, back %d', tags{k}, ...
            numel(changed), only, isequal(again{k}, before{k}));
    end
    detail = strjoin(parts, ' | ');
end
results = add(results, 'K3 unticked by default; ticked, only class-4 vertices change in all three panels, captions say so; unticked restores', ...
    k3, detail);
close(fig, 'force');

%% K4
delete(fullfile(out_dir, 'activation_confidence.mat'));
delete(fullfile(out_dir, 'cv_confidence.mat'));
[cb, fig] = checkbox(tab, run_id);
results = add(results, 'K4 no class files: checkbox disabled, says to redo the projection', ...
    isscalar(cb) && strcmp(cb.Enable, 'off') && contains(cb.TooltipString, 'Redo the projection'), ...
    sprintf('%s | %s', cb_field(cb, 'Enable'), cb_field(cb, 'TooltipString')));
close(fig, 'force');

%% Summary
n_pass = sum([results.ok]);
for k = 1:numel(results)
    if results(k).ok, tag = 'PASS'; else, tag = 'FAIL'; end
    fprintf('%s %s: %s\n', tag, results(k).id, results(k).detail);
end
fprintf('\nPROBE_CONFIDENCE_CLASSES RESULT: %d passed, %d failed\n', n_pass, numel(results) - n_pass);
if n_pass ~= numel(results)
    error('probe_confidence_classes:Failed', '%d check(s) failed.', numel(results) - n_pass);
end
end


function redo(app)
% Reproject run on the selected COMPLETED run: Redo projection, map and video
headless_push('uiconfirm', 'Redo projection');
headless_push('uiconfirm', 'Map and video');
app.recon.ReconstructionReprojectButtonPushed();
end


function [cb, fig] = checkbox(tab, run_id)
% Visualise the run; the low-confidence checkbox
[v_ok, v_err, fig] = tab.visualise_artifacts(run_id);
assert(v_ok, v_err);
cb = findobj(fig, 'Tag', 'ReconstructionLowConfidence');
end


function c = panel_colours(fig, tag)
% The vertex colours of a panel's patch. The CV panel: its drawn vertex
% values, since its automatic colour range follows the faces shown),
% so every colour moves a little when the fills are toggled
ax = findobj(fig, 'Type', 'axes', 'Tag', tag);
h = findobj(ax, 'Type', 'patch');
c = double(h(1).FaceVertexCData);
if strcmp(tag, 'panel_cv')
    d = getappdata(fig, 'reconstruction_cv');
    c = double(d.values(:, 1));
    c(isnan(c)) = -1;
end
end


function c = read_class(p)
c = [];
if isfile(p)
    w = load(p, 'face_class');
    c = double(w.face_class(:));
end
end


function n = histc_5(c)
n = arrayfun(@(k) nnz(c == k), 1:5);
end


function s = cb_field(cb, name)
s = '';
if isscalar(cb), s = char(cb.(name)); end
end


function v = read_cdf_values(p)
% The projected values of an activation_projected.cdf (float32 after its 8 header lines)
fid = fopen(p, 'rb');
c = onCleanup(@() fclose(fid));
for k = 1:8, fgetl(fid); end
v = fread(fid, Inf, 'float32');
end


function r = add(r, id, ok, detail)
r(end + 1) = struct('id', id, 'ok', logical(ok), 'detail', detail);
end

function t = face_list(f, c55, c30, r55, r30)
% Up to five faces with their classes, counting views, weights and edge weights at both thresholds
t = '';
for q = reshape(f(1:min(5, numel(f))), 1, [])
    t = sprintf('%s; face %d: class %d -> %d, weights %s -> %s, edge weights %s -> %s', t, q, c55(q), c30(q), ...
        mat2str(double(r55.view_weights(q, :)), 3), mat2str(double(r30.view_weights(q, :)), 3), ...
        mat2str(double(r55.weifr_operator.ledge(q, :)), 3), mat2str(double(r30.weifr_operator.ledge(q, :)), 3));
end
end
