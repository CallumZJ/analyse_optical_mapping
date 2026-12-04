function probe_apd_projection
%% Probe: the APD map is projected onto the mesh beside the activation map
% Collin Snitchler
% 03.12.2026
% D50: the Activation Map tab's APD map (Type APD, kept as
% processed_data.apd_map, rabbit_apd_map) must exist before a run; the
% projection step projects it with the activation map's weights. Driven
% through the app's Redo projection ("Map only"), headless, on a copy of a
% completed run.
%   A1 no APD map: no APD file, the run records why, the step note says so,
%      no APD warning, no APD row in Results
%   A2 with an APD map (80 %): apd_projected.cdf/.ply, apd_confidence.mat
%      and apd_reprojection_manifest.json (quantity, ms, apd_percent 80);
%      the run manifest records it (result.reprojection.apd and
%      reprojection_source.apd) and lists its files; the activation outputs
%      are those of A1; the APD took the activation's WEIFR drops; Results
%      has an "APD80 median" row
%   A3 the APD shown in place of the activation map (Type APD after Type
%      Activation time): the run projects the kept activation map (outputs
%      as A1) and the APD
%   A4 an APD map of another size: not projected, History says why, the
%      step completes
%   A5 a redo keeps the earlier APD files with the earlier projection; its
%      record names them where they now are
%   A6 Reproject from files with the APD on screen and the activation map
%      kept: the kept activation map is projected (its times, not the
%      APD's), and no APD file is written
%   A7 Reproject from files with no activation map at all (the APD on
%      screen, none kept): "Show the activation map first.", nothing asked
%      or written
%   A8 the APD on screen and a CV map made from the kept activation map: the
%      CV map is current, and is projected by Redo projection
%      (cv_projected.cdf, its record "projected") and by Reproject from files
% Needs OM_APP_HEADLESS=1, MATLAB_PREFDIR, and OM_REDO_DS, OM_REDO_STEM and
% OM_REDO_RUN as probe_reproject_redo.
% Usage: matlab -batch "addpath('<repo>/tests'); probe_apd_projection" -noFigureWindows
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
assert(~isempty(getenv('MATLAB_PREFDIR')), 'Set MATLAB_PREFDIR to a throw-away folder.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
addpath(fullfile(repo, 'tests', 'helpers'));
addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
stem = getenv('OM_REDO_STEM');
run_id = getenv('OM_REDO_RUN');
[root, cleanup] = om_redo_copy('probe_apd_projection', 'OM_REDO_DS', stem, run_id); %#ok<ASGLU>
if isempty(root), return; end                      % SKIP printed
run_dir = fullfile(root, [stem '.matom'], 'reconstruction', 'runs', run_id);
out_dir = fullfile(run_dir, 'outputs', 'reprojection');
results = struct('id', {}, 'ok', {}, 'detail', {});
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);

%% The app with the run's dataset and an activation map (as probe_cv_projection)
saved = load(fullfile(run_dir, 'stages', 'reprojection', 'om_frame_image.mat'), 'om_image');
om_image = double(saved.om_image);
fin = isfinite(om_image);
om_image(~fin) = min(om_image(fin));
rng(7, 'twister');
map = 20 + 30 * rand(size(om_image));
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
rabbit_activation_zero.mark(app, 'df/dt');
rabbit_activation_zero.set_type(app, 'Activation time');
app.processed_data.image_stack = {repmat(om_image, 1, 1, 3)};
app.display.normalisation = 1;
app.first_processed_frame = om_image;
app.data.fps = 500;
select_run(app, run_id);
rng(13, 'twister');
apd = 150 + 40 * rand(size(map));
apd(rand(size(map)) < 0.05) = NaN;

%% A1
redo(app);
m = jsondecode(fileread(fullfile(run_dir, 'manifest.json')));
rec = m.result.reprojection.apd;
st = m.stages(strcmp({m.stages.name}, 'reprojection'));
warn_txt = strjoin(cellstr(string(st.warnings)), ' ');
log_txt = fileread(fullfile(run_dir, 'logs', 'reprojection.log'));
res1 = strjoin(strtrim(tab.results_box_lines(run_id, true)), ' ');
base_dir = tempname;
mkdir(base_dir);
base_cleanup = onCleanup(@() rmdir(base_dir, 's')); %#ok<NASGU>
copyfile(fullfile(out_dir, 'activation_projected.*'), base_dir);
mj1 = jsondecode(fileread(fullfile(out_dir, 'reprojection_manifest.json')));
results = add(results, 'A1 no APD map: no file, the record and the step note say why, no warning, no Results row', ...
    ~isfile(fullfile(out_dir, 'apd_projected.ply')) && contains(rec.status, 'no APD map was given') && ...
    contains(log_txt, 'APD not projected: no APD map was given') && ~contains(warn_txt, 'APD') && ...
    ~contains(res1, 'APD median') && strcmp(m.result.status, 'COMPLETED'), ...
    sprintf('%s | step %s | warnings "%s"', rec.status, st.status, warn_txt));

%% A2
rabbit_apd_map.store(app, apd, 80, 'df/dt', 'Pre');
redo(app);
m = jsondecode(fileread(fullfile(run_dir, 'manifest.json')));
rec = m.result.reprojection.apd;
src = m.reprojection_source.apd;
st = m.stages(strcmp({m.stages.name}, 'reprojection'));
arts = st.artifacts;
if iscell(arts), arts = [arts{:}]; end
art_paths = strjoin(cellstr(string({arts.path})), ' ');
have = all(cellfun(@(f) isfile(fullfile(out_dir, f)), {'apd_projected.cdf', 'apd_projected.ply', ...
    'apd_confidence.mat', 'apd_reprojection_manifest.json'}));
am = struct();
if have, am = jsondecode(fileread(fullfile(out_dir, 'apd_reprojection_manifest.json'))); end
mj2 = jsondecode(fileread(fullfile(out_dir, 'reprojection_manifest.json')));
same_act = isequal(cdf_without_date(fullfile(out_dir, 'activation_projected.cdf')), ...
    cdf_without_date(fullfile(base_dir, 'activation_projected.cdf')));
drops = isfield(am, 'weifr') && isfield(mj2, 'weifr') && am.weifr.n_drops == mj2.weifr.n_drops && ...
    isequal(am.weifr.n_dropped_per_view(:), mj2.weifr.n_dropped_per_view(:));
res2 = strjoin(strtrim(tab.results_box_lines(run_id, true)), ' ');
v = tab.viewer_read_cdf(fullfile(out_dir, 'apd_projected.cdf'));
in_range = ~isempty(v) && all(v(v ~= 0) >= 150 - 1e-3 & v(v ~= 0) <= 190 + 1e-3);
results = add(results, 'A2 with an APD map: its files and records, activation unchanged, the activation''s drops, Results row', ...
    have && isfield(am, 'quantity') && strcmp(am.quantity, 'action potential duration') && strcmp(am.units, 'ms') && ...
    am.apd_percent == 80 && rec.apd_percent == 80 && rec.n_assigned > 0 && startsWith(rec.status, 'projected') && ...
    startsWith(src.status, 'projected') && contains(art_paths, 'apd_projected.ply') && ...
    contains(art_paths, 'apd_reprojection_manifest.json') && same_act && drops && in_range && ...
    contains(res2, 'APD80 median'), ...
    sprintf('files %d | %s | activation same %d | drops same %d | values in range %d | %s', have, rec.status, ...
    same_act, drops, in_range, regexp(res2, 'APD80 median[^|]*', 'match', 'once')));

%% A3
app.processed_data.activation_map = map;
rabbit_activation_zero.mark(app, 'df/dt');
rabbit_activation_zero.set_type(app, 'Activation time');
rabbit_apd_map.keep(app, 2);                       % Type APD replaces the activation map
rabbit_activation_zero.forget(app);
rabbit_activation_zero.set_type(app, 'APD');
app.processed_data.activation_map = apd;
redo(app);
m = jsondecode(fileread(fullfile(run_dir, 'manifest.json')));
same_act = isequal(cdf_without_date(fullfile(out_dir, 'activation_projected.cdf')), ...
    cdf_without_date(fullfile(base_dir, 'activation_projected.cdf')));
mj3 = jsondecode(fileread(fullfile(out_dir, 'reprojection_manifest.json')));
zero_kept = isfield(mj3, 'activation_zero') && isstruct(mj3.activation_zero) && strcmp(mj3.activation_zero.method, 'df/dt');
results = add(results, 'A3 APD shown: the kept activation map is projected as activation, the APD as APD', ...
    same_act && zero_kept && startsWith(m.result.reprojection.apd.status, 'projected'), ...
    sprintf('activation same %d | zero kept %d | %s', same_act, zero_kept, m.result.reprojection.apd.status));

%% A4
app.processed_data.activation_map = map;
rabbit_activation_zero.mark(app, 'df/dt');
rabbit_activation_zero.set_type(app, 'Activation time');
rabbit_apd_map.store(app, apd(1:end - 1, :), 80, 'df/dt', 'Pre');
n_hist = numel(app.history_field.Value);
redo(app);
m = jsondecode(fileread(fullfile(run_dir, 'manifest.json')));
new_hist = strjoin(app.history_field.Value(n_hist + 1:end), ' ');
results = add(results, 'A4 an APD map of another size: not projected, History says why, the step completes', ...
    ~isfile(fullfile(out_dir, 'apd_projected.ply')) && strcmp(m.result.status, 'COMPLETED') && ...
    contains(new_hist, 'APD not projected: made on another canvas or recording; make it again.'), new_hist);

%% A5
d = dir(fullfile(run_dir, 'outputs', 'reprojection_*'));
kept = d(arrayfun(@(e) isfile(fullfile(e.folder, e.name, 'apd_projected.ply')), d));
ok5 = ~isempty(kept);
if ok5
    k = kept(end);
    am5 = jsondecode(fileread(fullfile(k.folder, k.name, 'apd_reprojection_manifest.json')));
    ok5 = isfield(am5, 'ply') && contains(strrep(am5.ply, '\', '/'), [k.name '/apd_projected.ply']);
end
results = add(results, 'A5 earlier APD files kept with the earlier projection, its record names them there', ok5, ...
    strjoin({kept.name}, ', '));

%% A8
mj = jsondecode(fileread(fullfile(out_dir, 'reprojection_manifest.json')));   % the run's model and mesh
app.processed_data.activation_map = map;
rabbit_activation_zero.mark(app, 'df/dt');
rabbit_activation_zero.set_type(app, 'Activation time');
rng(11, 'twister');
speed = 0.2 + 0.8 * rand(size(map));
app.processed_data.CV_map = cat(3, speed * 0.6, speed * 0.8, speed);
app.CV_method.Value = app.CV_method.Items{1};
s8 = rabbit_cv_map.settings(app);
s8.activation_sha256 = rabbit_cv_map.map_hash(map);   % made from this activation map
app.processed_data.CV_settings = s8;
current_shown = rabbit_cv_map.current(app);
rabbit_apd_map.store(app, apd, 80, 'df/dt', 'Pre');
rabbit_apd_map.keep(app, 2);                        % Type APD replaces the activation map on screen
rabbit_activation_zero.forget(app);
rabbit_activation_zero.set_type(app, 'APD');
app.processed_data.activation_map = apd;
current_apd = rabbit_cv_map.current(app) && isempty(rabbit_cv_map.stale(app));
redo(app);
m = jsondecode(fileread(fullfile(run_dir, 'manifest.json')));
cv_redo = isfile(fullfile(out_dir, 'cv_projected.cdf')) && startsWith(m.result.reprojection.cv.status, 'projected');
rff8 = fullfile(root, 'rff_out8');
mkdir(rff8);
setappdata(groot, 'om_headless_queue', struct());
headless_push('uigetfile', fullfile(run_dir, 'inputs', 'roi.json'));
headless_push('uigetdir', char(mj.colmap_dir));
headless_push('uigetfile', char(mj.mesh_file));
headless_push('uigetdir', rff8);
headless_push('uiconfirm', 'Map only');
err8 = '';
try
    rabbit_rhythm_reproject.run_from_app(app);
catch ME
    err8 = ME.message;
end
cv_rff = ~isempty(dir(fullfile(rff8, '**', 'cv_projected.cdf')));
setappdata(groot, 'om_headless_queue', struct());
results = add(results, 'A8 APD on screen, CV map from the kept activation map: current, projected by Redo and from files', ...
    current_shown && current_apd && cv_redo && cv_rff && isempty(err8), ...
    sprintf('current shown %d, with APD %d; Redo: %s; from files %d "%s"', current_shown, current_apd, ...
    m.result.reprojection.cv.status, cv_rff, err8));

%% A6
app.processed_data.activation_map = map;
rabbit_activation_zero.mark(app, 'df/dt');
rabbit_activation_zero.set_type(app, 'Activation time');
rabbit_apd_map.keep(app, 2);
rabbit_activation_zero.forget(app);
rabbit_activation_zero.set_type(app, 'APD');
app.processed_data.activation_map = apd;
rff = fullfile(root, 'rff_out');
mkdir(rff);
setappdata(groot, 'om_headless_queue', struct());
headless_push('uigetfile', fullfile(run_dir, 'inputs', 'roi.json'));
headless_push('uigetdir', char(mj.colmap_dir));
headless_push('uigetfile', char(mj.mesh_file));
headless_push('uigetdir', rff);
headless_push('uiconfirm', 'Map only');
err6 = '';
try
    rabbit_rhythm_reproject.run_from_app(app);
catch ME
    err6 = ME.message;
end
c6 = dir(fullfile(rff, '**', 'activation_projected.cdf'));
a6 = dir(fullfile(rff, '**', 'apd_projected.*'));
v6 = [];
if ~isempty(c6), v6 = tab.viewer_read_cdf(fullfile(c6(1).folder, c6(1).name)); end
v6 = v6(isfinite(v6) & v6 ~= 0);
ok6 = isempty(err6) && ~isempty(v6) && all(v6 >= 20 - 1e-3 & v6 <= 50 + 1e-3) && isempty(a6);
results = add(results, 'A6 Reproject from files, APD on screen: the kept activation map is projected, no APD', ok6, ...
    sprintf('error "%s"; %d faces, range %s; APD files %d', err6, numel(v6), mat2str(round([min([v6; Inf]) max([v6; -Inf])], 1)), numel(a6)));

%% A7
rabbit_apd_map.drop_kept(app);
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);
rff7 = fullfile(root, 'rff_out7');
mkdir(rff7);
headless_push('uigetfile', fullfile(run_dir, 'inputs', 'roi.json'));
rabbit_rhythm_reproject.run_from_app(app);
dlg = getappdata(groot, 'om_headless_dialogs');
queue = getappdata(groot, 'om_headless_queue');
untouched = isfield(queue, 'uigetfile') && numel(queue.uigetfile) == 1;
ok7 = isscalar(dlg) && strcmp(dlg.kind, 'uialert') && strcmp(dlg.message, 'Show the activation map first.') && ...
    untouched && numel(dir(rff7)) == 2;
results = add(results, 'A7 Reproject from files, no activation map: "Show the activation map first.", nothing done', ok7, ...
    sprintf('%d dialogs: %s', numel(dlg), strjoin(arrayfun(@(x) [x.kind ' "' x.message '"'], dlg, 'UniformOutput', false), '; ')));
setappdata(groot, 'om_headless_queue', struct());

%% Summary
n_pass = sum([results.ok]);
for k = 1:numel(results)
    if results(k).ok, tag = 'PASS'; else, tag = 'FAIL'; end
    fprintf('%s %s: %s\n', tag, results(k).id, results(k).detail);
end
fprintf('\nPROBE_APD_PROJECTION RESULT: %d passed, %d failed\n', n_pass, numel(results) - n_pass);
if n_pass ~= numel(results)
    error('probe_apd_projection:Failed', '%d check(s) failed.', numel(results) - n_pass);
end
fprintf('PROBE_OK probe_apd_projection %d/0\n', n_pass);
end


function select_run(app, rid)
app.recon.reconstruction_update_run_list();
items = app.recon.ReconstructionRunList.Items;
app.recon.ReconstructionRunList.Value = items{find(contains(items, rid), 1)};
end

function redo(app)
headless_push('uiconfirm', 'Redo projection');
headless_push('uiconfirm', 'Map only');
app.recon.ReconstructionReprojectButtonPushed();
end

function b = cdf_without_date(p)
% The bytes of a .cdf without its date= header line (the day it was written)
b = [];
if ~isfile(p), return; end
fid = fopen(p, 'rb');
b = fread(fid, Inf, '*uint8')';
fclose(fid);
k = strfind(char(b), 'date=');
if ~isempty(k)
    e = k(1) + find(b(k(1):end) == 10, 1) - 1;
    b(k(1):e) = [];
end
end

function r = add(r, id, ok, detail)
r(end + 1) = struct('id', id, 'ok', logical(ok), 'detail', detail);
end
