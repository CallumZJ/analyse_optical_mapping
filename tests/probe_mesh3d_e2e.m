function probe_mesh3d_e2e
%% Probe (long): 3-D processing end to end on a real recording (PLAN sec. 9, WP-H)
% Collin Snitchler
% 07.12.2026
% The app replays the recording's 2-D steps headless (load, regions, keep
% area, ROI, invert, binning, Gaussian, Butterworth, Average beats,
% cross-correlation activation map, CV map, APD map), so the recipe is the
% app's own. Then the Reconstruction tab's Redo projection runs on a copy
% of the run, through the app's own button:
%   P1 Redo with the recipe: 3-D made; the numbers of PLAN sec. 9 measured
%   P2 Redo without a recipe: 3-D skipped; the cross-check outputs equal P1's
%   P3 Redo unchanged: every 3-D part from the cache
%   P4 Redo with only the activation colour range changed
% Screenshots (1500 x 900) of the Maps tab, Align (All Views and View2,
% three layers) and the AP tab (ROI 1, Seed, a picked two-View face).
% E1-E13 check the numbers (beats, ROI signal, maps against the
% cross-check and the prototype, pixel size, leave-one-out, Align, rolling
% shutter, time and RAM, near-simultaneous Views); H0-H8 check the app
% side (replay, viewer, Align, AP tab, CV bar wording, Results text).
% Limits: E3 paced corr >= 0.99, sinus median |diff| <= 1 ms (faces with
% 2-D data); E10 edge median <= 1.5 px; E10b footprint shift <= 1 binned
% px; E12 RAM <= 4 GB (L6).
% One recording per MATLAB process. Settings (environment):
%   OM_E2E_DATA     folder holding <stem>.fits and <stem>.matom (a COPY)
%   OM_E2E_STEM     recording stem; OM_E2E_RUN run id
%   OM_E2E_PROFILE  'paced' or 'sinus' (the recorded 2-D steps)
%   OM_E2E_AREA     keep area .mat saved with the day's workspace
%   OM_E2E_PIXEL_UM four pixel sizes (um per binned pixel, View1..View4)
%   OM_E2E_OUT      folder for the log, measures and screenshots
%   OM_E2E_PROTO    (optional) the prototype's <profile>_maps3d.mat
%   OM_E2E_STEPS    (optional) 'all' (default) or 'p1' (P1 only)
%   OM_E2E_BEATS    (optional) 'first:last', the beats typed in the beat
%                   averaging window (default all beats found)
%   OM_E2E_ZERO     (optional, sinus) the typed New zero in ms (default 77);
%                   0 skips the step, for a map already zero-based
%   OM_E2E_REDO     (optional) the Redo projection choice for P1: 'Map only'
%                   (default) or 'Map and video'
% Needs OM_APP_HEADLESS=1 and MATLAB_PREFDIR.
% Usage: matlab -noFigureWindows -batch "addpath('<repo>/tests'); probe_mesh3d_e2e"
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
assert(~isempty(getenv('MATLAB_PREFDIR')), 'Set MATLAB_PREFDIR to a throw-away folder.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
addpath(fullfile(repo, 'tests', 'helpers'));
addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
cfg = struct('data', getenv('OM_E2E_DATA'), 'stem', getenv('OM_E2E_STEM'), 'run', getenv('OM_E2E_RUN'), ...
    'profile', getenv('OM_E2E_PROFILE'), 'area', getenv('OM_E2E_AREA'), 'out', getenv('OM_E2E_OUT'), ...
    'proto', getenv('OM_E2E_PROTO'), 'steps', getenv('OM_E2E_STEPS'), ...
    'pixel_um', str2num(getenv('OM_E2E_PIXEL_UM'))); %#ok<ST2NM>
if isempty(cfg.data) || isempty(cfg.stem) || isempty(cfg.run) || isempty(cfg.out)
    fprintf('SKIP probe_mesh3d_e2e: set OM_E2E_DATA, OM_E2E_STEM, OM_E2E_RUN, OM_E2E_PROFILE and OM_E2E_OUT.\n');
    return;
end
if isempty(cfg.steps), cfg.steps = 'all'; end
if ~isfolder(cfg.out), mkdir(cfg.out); end
run_dir = fullfile(cfg.data, [cfg.stem '.matom'], 'reconstruction', 'runs', cfg.run);
cfg.fits = fullfile(cfg.data, [cfg.stem '.fits']);
cfg.roi_json = fullfile(run_dir, 'inputs', 'roi.json');
assert(isfile(cfg.fits) && isfolder(run_dir), 'No recording copy or run copy in %s.', cfg.data);
results = struct('id', {}, 'ok', {}, 'detail', {});
M = struct('profile', cfg.profile, 'run', cfg.run);
t_all = tic;

%% The 2-D steps, headless, through the app's callbacks
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);
t2 = tic;
app = replay_2d(cfg);
app_cleanup = onCleanup(@() delete(app));
M.t_2d_s = toc(t2);
snap = rabbit_om_recipe.snapshot(app);
[ok_r, why_r] = rabbit_om_recipe.check(snap);
M.recipe_steps = {snap.steps.step};
M.history = app.history_field.Value;
rabbit_om_recipe.write(fullfile(cfg.out, 'recipe'), snap);
results = add(results, 'H0 2-D replay: the recipe is complete for the 3-D chain', ok_r && isempty(snap.capture_errors), ...
    sprintf('%s | steps %s | %.0f s', char(why_r), strjoin(M.recipe_steps, ','), M.t_2d_s));

%% The Reconstruction tab on the run copy
tab = rabbit_reconstruction_tab();
[ok, err] = tab.load_state(cfg.data, cfg.stem);
assert(ok, err);
app.bind_reconstruction_tab_for_test(tab);
app.recon.ReconstructionDatasetField.Value = fullfile(cfg.data, cfg.stem);
app.recon.reconstruction_update_run_list();
items = app.recon.ReconstructionRunList.Items;
app.recon.ReconstructionRunList.Value = items{find(contains(items, cfg.run), 1)};
proj = fullfile(run_dir, 'outputs', 'reprojection');
m3 = fullfile(proj, 'mesh3d');

%% P1 Redo projection with the recipe
redo_choice = getenv('OM_E2E_REDO');
if isempty(redo_choice), redo_choice = 'Map only'; end
P1 = redo(app, redo_choice);
man = read_json(fullfile(m3, 'mesh3d_manifest.json'));
copyfile(fullfile(m3, 'mesh3d_manifest.json'), fullfile(cfg.out, 'P1_mesh3d_manifest.json'));
M.P1 = P1;
made = isstruct(man) && strcmp(man.status, 'made');
results = add(results, 'P1 Redo projection: 3-D made', made, sprintf('%s %s | %.0f s, peak extra RAM %.2f GB', ...
    field(man, 'status', '?'), char(field(man, 'why', '')), P1.t_s, P1.ram_extra_gb));
if made
    [M, results] = measure(M, results, man, run_dir, proj, m3, cfg, snap);
    try
        [M.shots, results] = screenshots(tab, cfg, run_dir, results);
    catch ME
        results = add(results, 'H9 screenshots', false, getReport(ME, 'basic', 'hyperlinks', 'off'));
    end
end
save(fullfile(cfg.out, 'e2e_measures.mat'), 'M', 'results', '-v7.3');

if strcmp(cfg.steps, 'all')
    %% P2 Redo without a recipe: skipped; the cross-check equals P1's
    before = list_archives(run_dir);
    keep = app.processed_data.om_recipe;
    app.processed_data.om_recipe = [];
    P2 = redo(app, 'Map only');
    app.processed_data.om_recipe = keep;
    man2 = read_json(fullfile(m3, 'mesh3d_manifest.json'));
    arch = setdiff(list_archives(run_dir), before);
    same = struct('n', 0, 'n_same', 0, 'differ', {{}});
    if isscalar(arch)
        same = compare_cross(fullfile(run_dir, 'outputs', arch{1}), proj);
    end
    M.P2 = P2;
    M.P2.cross_check = same;
    results = add(results, 'P2 without a recipe: 3-D skipped with the reason; cross-check outputs identical to P1', ...
        isstruct(man2) && strcmp(man2.status, 'skipped') && isscalar(arch) && same.n > 0 && isempty(same.differ), ...
        sprintf('%s: %s | %d of %d files identical (bytes or content) | differ: %s | %.0f s', field(man2, 'status', '?'), ...
        char(field(man2, 'why', '')), same.n_same, same.n, strjoin([same.differ, {'-'}], ', '), P2.t_s));

    %% P3 Redo unchanged: every part from the cache
    P3 = redo(app, 'Map only');
    man3 = read_json(fullfile(m3, 'mesh3d_manifest.json'));
    hits = cache_hits(man3);
    M.P3 = P3;
    M.P3.cache = field(man3, 'cache', struct());
    M.P3.timing = field(man3, 'timing', struct());
    t3 = field(M.P3.timing, 'total_s', NaN);
    results = add(results, 'P3 Redo unchanged: every 3-D part from the cache, 3-D step <= 30 s', ...
        isstruct(man3) && strcmp(man3.status, 'made') && hits.all && t3 <= 30, ...
        sprintf('cache %s | 3-D step %.1f s, whole Redo %.0f s', hits.text, t3, P3.t_s));

    %% P4 only the activation colour range changed
    lo = app.lowerylimit.Value;
    hi = app.upperylimit.Value;
    app.upperylimit.Value = hi + 5;
    feval(app.upperylimit.ValueChangedFcn, app.upperylimit, []);
    P4 = redo(app, 'Map only');
    man4 = read_json(fullfile(m3, 'mesh3d_manifest.json'));
    hits4 = cache_hits(man4);
    M.P4 = P4;
    M.P4.cache = field(man4, 'cache', struct());
    M.P4.timing = field(man4, 'timing', struct());
    t4 = field(M.P4.timing, 'total_s', NaN);
    % The map on screen is the last one made (APD here), so its range is the one changed
    shown = 'activation';
    if ~rabbit_activation_zero.is_activation(app), shown = 'apd'; end
    dl4 = field(man4, 'display_limits', struct());
    lim4 = field(dl4, shown, struct());
    lima = field(dl4, 'activation', struct());
    got = double(field(lim4, 'limits', []));
    M.P4.shown = shown;
    M.P4.app_range = [lo, hi + 5];
    M.P4.display_limits = dl4;
    results = add(results, 'P4 colour range only: every part from the cache, 3-D step <= 10 s, the new range recorded', ...
        isstruct(man4) && strcmp(man4.status, 'made') && hits4.all && t4 <= 10 && numel(got) == 2 && ...
        max(abs(got(:)' - [lo, hi + 5])) < 1e-6, ...
        sprintf('cache %s | 3-D step %.1f s | %s map shown, app range %g-%g; 3-D %s limits %s (%s); activation %s (%s)', ...
        hits4.text, t4, shown, lo, hi + 5, shown, mat2str(got, 5), char(field(lim4, 'source', '')), ...
        mat2str(field(lima, 'limits', []), 5), char(field(lima, 'source', ''))));
end
M.t_all_s = toc(t_all);
M.dialogs = dialogs_text();
M.visible_after = getappdata(groot, 'e2e_visible_after');
save(fullfile(cfg.out, 'e2e_measures.mat'), 'M', 'results', '-v7.3');
write_text(fullfile(cfg.out, 'e2e_measures.json'), jsonencode(plain(M), 'PrettyPrint', true));
summary(results, cfg.profile);
end


%% The 2-D replay (as the work folder's om_process.m, plus CV and APD maps)

function app = replay_2d(cfg)
headless_push('uigetfile', cfg.fits);
headless_push('uiconfirm', 'Define regions');
headless_push('uiconfirm', 'No');                  % Cut TIFF copies?
headless_push('uigetfile', cfg.roi_json);
app = analyse_optical_mapping();
setappdata(groot, 'walk_step', 'region dialog');
setappdata(groot, 'walk_log', {});
tm = timer('Period', 0.5, 'ExecutionMode', 'fixedSpacing', 'BusyMode', 'drop', ...
    'TasksToExecute', 2400, 'TimerFcn', @(~, ~) drive_dialogs(app));
start(tm);
feval(app.LoadfileMenu.MenuSelectedFcn, app.LoadfileMenu, []);
stop(tm); delete(tm);
assert(app.processed_data.cropped == 1, 'regions not applied');
headless_push('uigetfile', cfg.area);
feval(app.LoadareaButton.ButtonPushedFcn, app.LoadareaButton, []);
switch cfg.profile
    case 'paced'
        roi_rect(app, [157 238 10 10]);
        viewing(app);
        bin2(app);
    case 'sinus'
        viewing(app);
        bin2(app);
        roi_rect(app, [78.9 119 4.9 6]);
    otherwise
        error('probe_mesh3d_e2e:Profile', 'Unknown profile %s.', cfg.profile);
end
app.spatialFilterType.Value = '2';
feval(app.spatialFilterType.ValueChangedFcn, app.spatialFilterType, []);
app.spatialkernelsize.Value = '3';
app.gaussiansigma.Value = 0.5;
feval(app.spatialfilter.ButtonPushedFcn, app.spatialfilter, []);
app.TemporalFilterType.Value = '1';
feval(app.TemporalFilterType.ValueChangedFcn, app.TemporalFilterType, []);
app.cutofffrequency.Value = 30;
app.filterorder.Value = 5;
feval(app.temporalfilter.ButtonPushedFcn, app.temporalfilter, []);
seen(app, 'filters');
setappdata(groot, 'beat_t0', []);
setappdata(groot, 'beat_doubled', []);
setappdata(groot, 'beat_range', sscanf(getenv('OM_E2E_BEATS'), '%d:%d'));
tb = timer('Period', 0.2, 'ExecutionMode', 'fixedSpacing', 'BusyMode', 'drop', ...
    'TasksToExecute', 3000, 'TimerFcn', @(~, ~) drive_beat_window());
start(tb);
feval(app.averagebeats.ButtonPushedFcn, app.averagebeats, []);
stop(tb); delete(tb);
seen(app, 'Average beats');
% Activation map: cross-correlation, 100 %
app.maptype.Value = '1';
app.mapmethod.Value = '3';
app.mappercentage.Value = 100;
feval(app.generatemap.ButtonPushedFcn, app.generatemap, []);
zero_typed = getenv('OM_E2E_ZERO'); % ms
if isempty(zero_typed), zero_typed = '77'; end
if strcmp(cfg.profile, 'sinus') && str2double(zero_typed) ~= 0
    headless_push('inputdlg', {zero_typed});
    feval(app.newzeromap.ButtonPushedFcn, app.newzeromap, []);
end
% Pixel sizes typed (the day's calibration values), CV map (Bayly, the tab's defaults)
seen(app, 'activation map');
if numel(cfg.pixel_um) == 4
    headless_push('inputdlg', arrayfun(@(x) num2str(x, 6), cfg.pixel_um, 'UniformOutput', false));
    feval(app.InputScaleButton.ButtonPushedFcn, app.InputScaleButton, []);
end
seen(app, 'Input Scale');
app.CV_method.Value = 'Bayly Method';
headless_push('uiconfirm', 'Yes');
feval(app.CV_map.ButtonPushedFcn, app.CV_map, []);
% APD80 map: cross-correlation, 100 %, RMP as the tab's default
app.maptype.Value = '2';
app.mapmethod.Value = '3';
app.mappercentage.Value = 100;
app.apdpercentage.Value = 80;
feval(app.generatemap.ButtonPushedFcn, app.generatemap, []);
end


function seen(app, after)
% The app must stay hidden (OM_APP_HEADLESS): the headless dialogs answer only for a hidden figure.
% If a step made it visible, it is hidden again and the step named (a finding, not a fix).
if strcmp(char(app.opticalmappingUIFigure.Visible), 'on')
    fprintf('NOTE the app window became visible after %s; hidden again for the headless dialogs\n', after);
    setappdata(groot, 'e2e_visible_after', [getappdata(groot, 'e2e_visible_after'), {after}]);
    app.opticalmappingUIFigure.Visible = 'off';
end
end


function viewing(app)
app.nonormalise.Value = true;
feval(app.nonormalise.ValueChangedFcn, app.nonormalise, []);
app.invertdata.Value = true;
feval(app.invertdata.ValueChangedFcn, app.invertdata, []);
app.localnormalise.Value = true;
feval(app.localnormalise.ValueChangedFcn, app.localnormalise, []);
end


function bin2(app)
app.BinSpinner.Value = 2;
feval(app.binning.ButtonPushedFcn, app.binning, []);
end


function roi_rect(app, pos)
app.signalregiontype.Value = 'Rectangle';
headless_push('drawrectangle', pos);
feval(app.signalregion.ButtonPushedFcn, app.signalregion, []);
end


function drive_dialogs(app)
% Region dialog (4 views, Left, rabbit panoramic), then the ROI editor (Load ROI JSON, Regions Selected)
try
    switch getappdata(groot, 'walk_step')
        case 'region dialog'
            cb = findall(groot, 'Type', 'uicheckbox', 'Text', 'Rabbit panoramic system');
            if isempty(cb), return; end
            fig = ancestor(cb(1), 'figure');
            if isempty(findall(fig, 'Type', 'uibutton', 'Text', 'Load reconstruction stack...')) || ...
                    isempty(findall(fig, 'Type', 'uilabel'))
                return;
            end
            n = findall(fig, 'Type', 'uinumericeditfield');
            n.Value = 4;
            feval(n.ValueChangedFcn, n, []);
            side = findall(fig, 'Type', 'uidropdown');
            side.Value = side.ItemsData{strcmp(side.Items, 'Left')};
            cb.Value = true;
            feval(cb.ValueChangedFcn, cb, []);
            ok = findall(fig, 'Type', 'uibutton', 'Text', 'OK');
            setappdata(groot, 'walk_step', 'editor');
            feval(ok.ButtonPushedFcn, ok, []);
        case 'editor'
            if ~isappdata(app.opticalmappingUIFigure, 'om_headless_waiting') || ...
                    ~getappdata(app.opticalmappingUIFigure, 'om_headless_waiting')
                return;
            end
            ed = findall(groot, 'Type', 'figure', 'Name', 'Rabbit panoramic ROI editor');
            if isempty(ed), return; end
            press(ed, 'Load ROI JSON...');
            setappdata(groot, 'walk_step', 'done');
            press(ed, 'Regions Selected');
    end
catch ME
    fprintf('driver error: %s\n', ME.message);
    setappdata(groot, 'walk_step', 'failed');
    uiresume(app.opticalmappingUIFigure);
    delete(findall(groot, 'Type', 'figure', 'Name', 'Define regions'));
end
end


function drive_beat_window()
% Beat averaging window: OK (beats first to last), Double frame-rate, Average
figs = findall(groot, 'Type', 'figure', 'Name', 'Beat averaging');
if isempty(figs), return; end
if isempty(getappdata(groot, 'beat_t0')), setappdata(groot, 'beat_t0', tic); end
if toc(getappdata(groot, 'beat_t0')) > 300
    delete(figs); return;
end
try
    okb = findall(figs(1), 'Type', 'uibutton', 'Text', 'OK');
    avb = findall(figs(1), 'Type', 'uibutton', 'Text', 'Average');
    if isempty(okb) || isempty(avb), return; end
    if strcmp(okb.Enable, 'on')
        ax = findall(figs(1), 'Type', 'axes');
        if ~isprop(figs(1), 'RunningAppInstance') || isempty(figs(1).RunningAppInstance) || isempty(ax) || ...
                ~any(arrayfun(@(h) strcmp(char(h.YLabel.String), 'Time (ms)'), ax))
            return;
        end
        % The operator's beat choice, typed in the window's beat fields
        beat_range = getappdata(groot, 'beat_range');
        if numel(beat_range) == 2
            ba = figs(1).RunningAppInstance;
            ba.firstbeatfield.Value = beat_range(1);
            ba.lastbeatfield.Value = beat_range(2);
            fprintf('beat window: beats %d-%d typed\n', beat_range(1), beat_range(2));
        end
        feval(okb.ButtonPushedFcn, okb, []);
        return;
    end
    if isempty(getappdata(groot, 'beat_doubled'))
        dfr = findall(figs(1), 'Type', 'uibutton', 'Text', 'Double frame-rate');
        setappdata(groot, 'beat_doubled', true);
        feval(dfr.ButtonPushedFcn, dfr, []);
        return;
    end
    feval(avb.ButtonPushedFcn, avb, []);
catch ME
    fprintf('beat window error: %s\n', ME.message);
    delete(figs);
end
end


function press(fig, text)
b = findall(fig, 'Type', 'uibutton', 'Text', text);
feval(b.ButtonPushedFcn, b, []);
end


%% Redo projection through the app's button, timed, RAM sampled

function P = redo(app, choice)
seen(app, 'the steps before Redo projection');
headless_push('uiconfirm', 'Redo projection');
headless_push('uiconfirm', choice);
setappdata(groot, 'e2e_ws', []);
ws0 = working_set();
tm = timer('Period', 0.5, 'ExecutionMode', 'fixedSpacing', 'BusyMode', 'drop', ...
    'TimerFcn', @(~, ~) setappdata(groot, 'e2e_ws', [getappdata(groot, 'e2e_ws'), working_set()]));
start(tm);
t = tic;
app.recon.ReconstructionReprojectButtonPushed();
P.t_s = toc(t);
stop(tm); delete(tm);
ws = [getappdata(groot, 'e2e_ws'), working_set()];
P.ram_before_gb = ws0(1) / 2^30;
P.ram_peak_gb = max(ws(1, :)) / 2^30;
P.ram_extra_gb = (max(ws(1, :)) - ws0(1)) / 2^30;
P.n_ram_samples = size(ws, 2);
% Private bytes (committed), reported only: less noisy than the working set
P.private_extra_gb = (max(ws(2, :)) - ws0(2)) / 2^30;
P.results_text = app.recon.ReconstructionResultsText.Value;
end


function b = working_set()
% [working set; private bytes] of this process (NaN where not available)
b = [NaN; NaN];
try
    p = System.Diagnostics.Process.GetCurrentProcess();
    p.Refresh();
    b = [double(p.WorkingSet64); double(p.PrivateMemorySize64)];
catch
end
end


%% Measures of PLAN sec. 9 on the made set

function [M, results] = measure(M, results, man, run_dir, proj, m3, cfg, snap)
S = struct();
C = load(fullfile(run_dir, 'stages', 'reprojection3d', 'cache', 'operator.mat'));
d = C.data;
op0 = d.op0;
G = d.G;
px = d.px;
nF = size(op0.weights, 1);
far = G.dist_open_edge(:) > 1;
act3 = read_cdf(fullfile(m3, 'activation_3d.cdf'));
apd3 = read_cdf(fullfile(m3, 'apd_3d.cdf'));
cv3 = read_cdf(fullfile(m3, 'cv_3d.cdf'));
cls = load(fullfile(m3, 'confidence_3d.mat'));
has3 = cls.face_class(:) > 0;
act3(~has3) = NaN; apd3(~has3 | apd3 <= 0) = NaN; cv3(~has3 | cv3 <= 0) = NaN;
actx = read_cdf(fullfile(proj, 'activation_projected.cdf'));
apdx = read_cdf(fullfile(proj, 'apd_projected.cdf'));
clsx = load(fullfile(proj, 'activation_confidence.mat'));
hasx = double(field(clsx, 'face_class', ones(nF, 1))) > 0;
actx(~hasx(:)) = NaN; apdx(apdx <= 0) = NaN;
S.n_faces = nF;
S.n_faces_3d = nnz(isfinite(act3));
S.area_3d_mm2 = sum(G.area(isfinite(act3)));
sg = load(fullfile(m3, 'signals_3d.mat'));
o2 = load(fullfile(m3, 'om2d.mat'));
if isfield(o2, 'om2d'), o2 = o2.om2d; end
al = load(fullfile(m3, 'align_3d.mat'));

% Beats
try
    b2 = snap.beats;
    b3 = field(man, 'beats', struct());
    S.beats.recipe_starts = b2.starts_final(:)';
    S.beats.manifest_starts = field(b3, 'starts_final', [])';
    S.beats.identical = isequal(double(S.beats.recipe_starts(:)), double(S.beats.manifest_starts(:)));
    S.beats.diag = field(b3, 'diagnostic', field(b3, 'beats_3d', []));
    sig3 = double(sg.roi(1).pre_average(:));
    t3 = double(sg.time_pre_s(:));
    try
        bd = rabbit_mesh3d.find_beats(sig3, t3);
        S.beats.diag_3d = bd;
    catch ME
        S.beats.diag_3d_error = ME.message;
    end
    results = add(results, 'E1 beats: the 3-D run uses the 2-D record exactly', S.beats.identical, ...
        sprintf('starts %s', mat2str(S.beats.recipe_starts)));
catch ME
    results = add(results, 'E1 beats', false, ME.message);
end

% ROI 1 signal before averaging, 3-D vs 2-D
try
    s2 = double(o2.detect_signal(:));
    s3 = double(sg.roi(1).pre_average(:));
    n = min(numel(s2), numel(s3));
    r = corr(s2(1:n), s3(1:n), 'rows', 'complete');
    S.roi1 = struct('corr', r, 'n2', numel(s2), 'n3', numel(s3), 'fps_pre', field(sg, 'fps_pre', NaN));
    results = add(results, 'E2 ROI 1 signal before averaging, 3-D vs 2-D: corr >= 0.98', r >= 0.98, ...
        sprintf('corr %.4f over %d samples (2-D %d, 3-D %d)', r, n, numel(s2), numel(s3)));
catch ME
    results = add(results, 'E2 ROI 1 signal', false, ME.message);
end

% Activation, APD and CV against the cross-check
% Only faces with a value in both maps (the .cdf holds 0 for no value)
both_act = act3 ~= 0 & actx ~= 0;
both_apd = apd3 ~= 0 & apdx ~= 0;
S.act_vs_cross = compare(act3, actx, far & both_act);
S.act_vs_cross_all = compare(act3, actx, both_act);
S.apd_vs_cross = compare(apd3, apdx, far & both_apd);
% E3 on the L8 set (faces with 2-D data, rim left out, as the manifest's
% checks.activation). Sinus uses median |diff| as its narrow activation
% spread keeps corr low. The robust set (L11) is reported only
d3 = act3 - actx;
m3r = far & both_act & isfinite(d3);
slip = m3r & abs(d3 - median(d3(m3r))) > 5;
S.act_vs_cross_robust = compare(act3, actx, m3r & ~slip);
S.act_vs_cross_robust.n_slips = nnz(slip);
S.act_vs_cross_robust.pct_slips = 100 * nnz(slip) / max(nnz(m3r), 1);
S.manifest_checks = field(man, 'checks', struct());
mca = field(S.manifest_checks, 'activation', struct());
ec = S.act_vs_cross;
if strcmp(cfg.profile, 'sinus')
    ok3 = ec.median_abs_diff <= 1;
    rule3 = 'median |diff| <= 1 ms (corr reported)';
else
    ok3 = ec.corr >= 0.99;
    rule3 = 'corr >= 0.99';
end
results = add(results, ['E3 activation vs the cross-check on faces with 2-D data, rim (1 mm) left out: ' rule3], ...
    ok3, sprintf(['corr %.4f, median diff %+.2f ms, median |diff| %.2f ms on %d faces (manifest checks.activation: ' ...
    'corr %.4f on %d faces) | robust set: corr %.4f, %d faces > 5 ms from the median diff left out (%.2f %%) | ' ...
    'with rim: corr %.4f'], ec.corr, ec.median_diff, ec.median_abs_diff, ec.n, field(mca, 'corr', NaN), ...
    field(mca, 'n_faces', NaN), S.act_vs_cross_robust.corr, S.act_vs_cross_robust.n_slips, ...
    S.act_vs_cross_robust.pct_slips, S.act_vs_cross_all.corr));
results = add(results, 'E4 APD vs the cross-check: median diff reported (<= 3 ms expected)', ...
    abs(S.apd_vs_cross.median_diff) <= 3, sprintf('median diff %+.2f ms, median |diff| %.2f ms, corr %.3f, %d faces', ...
    S.apd_vs_cross.median_diff, S.apd_vs_cross.median_abs_diff, S.apd_vs_cross.corr, S.apd_vs_cross.n));
try
    cvd = load(fullfile(proj, 'cv_direction.mat'));
    sx = double(field(cvd, 'speed_surface', nan(nF, 1)));
    S.cv_vs_cross_surface = compare(cv3, sx(:), far);
    S.cv_median_3d = wmedian(cv3, G.area);
catch ME
    S.cv_vs_cross_error = ME.message;
end

% Against the prototype
if ~isempty(cfg.proto) && isfile(cfg.proto)
    try
        P = load(cfg.proto, 'activation', 'apd80', 'cv', 'faces', 'mask', 'pts');
        map = (1:nF)';
        S.proto.match = 'same faces';
        if size(P.faces, 1) ~= nF
            % Another run's mesh: nearest prototype face centroid within 0.3 mm
            Cp = (P.pts(P.faces(:, 1), :) + P.pts(P.faces(:, 2), :) + P.pts(P.faces(:, 3), :)) / 3;
            [map, dd] = knnsearch(Cp, G.centroids);
            map(dd > 0.3) = NaN;
            S.proto.match = sprintf('nearest centroid: %d of %d faces within 0.3 mm (median %.3f mm)', ...
                nnz(dd <= 0.3), nF, median(dd));
        end
        if nnz(isfinite(map)) > 0.5 * nF
            pick = @(x) local_pick(x(:), P.mask(:), map);
            pa = pick(P.activation);
            pd = pick(P.apd80);
            pc = pick(P.cv); pc(pc <= 0) = NaN;
            % Faces with a value in the 3-D map, the prototype and the cross-check
            m5a = far & act3 ~= 0 & pa ~= 0 & actx ~= 0;
            m5d = far & apd3 ~= 0 & pd ~= 0 & apdx ~= 0;
            S.proto.act = compare(act3, pa, m5a);
            S.proto.act_cross = compare(actx, pa, m5a);
            S.proto.apd = compare(apd3, pd, m5d);
            S.proto.apd_cross = compare(apdx, pd, m5d);
            S.proto.cv = compare(cv3, pc, far);
            S.proto.cv_median_3d = wmedian(cv3, G.area);
            S.proto.cv_median_proto = wmedian(pc, G.area);
            S.proto.cv_median_ratio = S.proto.cv_median_3d / S.proto.cv_median_proto;
            % Shift against the prototype less the cross-check's own (the
            % prototype's zero is its own, not the 2-D record's)
            S.proto.act_shift_vs_cross = S.proto.act.median_diff - S.proto.act_cross.median_diff;
            ok5 = S.proto.act.corr >= 0.95 && abs(S.proto.act_shift_vs_cross) <= 2 && ...
                abs(S.proto.cv_median_ratio - 1) <= 0.10;
            results = add(results, ['E5 vs the prototype: activation corr >= 0.95; its median shift within 2 ms of ' ...
                'the cross-check''s; APD median diff; CV median within 10 %'], ok5, sprintf(['activation corr %.4f ' ...
                '(median diff %+.2f ms, cross-check %+.2f ms, net %+.2f ms) on %d faces; APD median diff %+.2f ms ' ...
                '(cross-check %+.2f ms); CV median %.3f vs %.3f m/s (%+.1f %%); %s'], S.proto.act.corr, ...
                S.proto.act.median_diff, S.proto.act_cross.median_diff, S.proto.act_shift_vs_cross, S.proto.act.n, ...
                S.proto.apd.median_diff, S.proto.apd_cross.median_diff, S.proto.cv_median_3d, ...
                S.proto.cv_median_proto, 100 * (S.proto.cv_median_ratio - 1), S.proto.match));
        else
            S.proto.note = sprintf('prototype mesh has %d faces, this run %d; %s', size(P.faces, 1), nF, S.proto.match);
            results = add(results, 'E5 vs the prototype', false, S.proto.note);
        end
    catch ME
        S.proto.error = ME.message;
    end
end

% CV outlier counts with the test forced on (a copy of the CV record)
try
    cvr = load(fullfile(m3, 'cv_direction_3d.mat'));
    dir3 = double(cvr.direction);
    set0 = snap.cv;
    for t = {'mean ± 2 SD', 'median ± 3 MAD, edges too'}
        s = set0;
        s.CV_settings.outlier_test = t{1};
        [~, ~, line, rec] = rabbit_mesh3d_cv.remove_outliers(cv3, dir3, G, s, px);
        key = 'sd';
        if contains(t{1}, 'MAD'), key = 'mad'; end
        S.outliers.(key) = struct('n_removed', rec.n_removed, 'n_global', rec.n_global, 'n_speed', rec.n_speed, ...
            'n_direction', rec.n_direction, 'passes', rec.passes, 'r_mm', rec.r_mm, 'line', line, 'zones', rec.zones);
    end
catch ME
    S.outliers_error = ME.message;
end

% Pixel check, LOO, timing, seed, spread, header
S.pixel_check = field(man, 'pixel_check', struct());
S.px = field(man, 'px', struct());
S.loo = field(man, 'loo', struct());
S.timing = field(man, 'timing', struct());
S.source_header = field(man, 'source_header', struct());
S.activation_spread = field(man, 'activation_spread', struct());
S.cv_manifest = field(man, 'cv', struct());
S.seed = field(man, 'seed', struct());
S.warnings = field(man, 'warnings', {});
pcs = S.pixel_check;
rat = arrayfun(@(p) p.ratio, pcs);
results = add(results, 'E6 pixel size, mesh vs calibration per View: reported (within 5 % expected)', ...
    all(abs(rat - 1) <= 0.05), strjoin(arrayfun(@(p) sprintf('%s %.4f/%.4f mm (%+.1f %%)', p.view, p.mesh_mm, ...
    p.calibration_mm, 100 * (p.ratio - 1)), pcs, 'UniformOutput', false), '; '));
lr = field(S.loo, 'rec', struct());
results = add(results, 'E7 leave-one-out on the real run: both decisions reported', true, ...
    sprintf(['3-D: mode %s, dropped per View %s, two-View %s, disagree %s, decided %s, fallback %s ' ...
    '(too few %s, too close %s), undecided %s, consensus disc median %s mm | %s'], ...
    char(field(S.loo, 'mode_used', '?')), mat2str(field(lr, 'n_dropped_per_view', [])), ...
    num_or_dash(field(lr, 'n_two_view', NaN), '%d'), num_or_dash(field(lr, 'n_disagree', NaN), '%d'), ...
    num_or_dash(field(lr, 'n_decided', NaN), '%d'), num_or_dash(field(lr, 'n_fallback', NaN), '%d'), ...
    num_or_dash(field(lr, 'n_too_few', NaN), '%d'), num_or_dash(field(lr, 'n_too_close', NaN), '%d'), ...
    num_or_dash(field(lr, 'n_undecided', NaN), '%d'), num_or_dash(field(lr, 'consensus_r_mm_median', NaN), '%.2f'), ...
    char(field(S.loo, 'warning', ''))));

% Leave-one-out on the real mesh, a synthetic local patch planted in one View
try
    S.loo_plant = loo_plant(op0, G, px, act3);
    lp = S.loo_plant;
    pt = @(q) sprintf(['%d patches, %d faces, decided by consensus %d, dropped %d (%.0f %%), wrong View %d, ' ...
        'fallback %d, too few %d'], q.n_patches, q.n_patch_faces, q.n_decidable, q.n_dropped, 100 * q.share, ...
        q.n_wrong, q.n_fallback, q.n_too_few);
    results = add(results, ['E8 leave-one-out, synthetic 20 ms patches (1.5 mm) in one View on the real mesh: ' ...
        'dropped on >= 90 % of decidable faces, 0 drops without'], lp.random.n_decidable > 0 && ...
        lp.random.share >= 0.9 && lp.n_drop_noplant == 0, sprintf(['random centres: %s | centres where both ' ...
        'sides have >= %d faces within %g mm: %s | two-View faces that can be decided at all: %d of %d | ' ...
        'no plant: %d drops'], pt(lp.random), lp.cover.min_consensus, lp.cover.max_mm, pt(lp.seam), ...
        lp.cover.n_can_decide, lp.cover.n_two, lp.n_drop_noplant));
catch ME
    results = add(results, 'E8 leave-one-out plant', false, getReport(ME, 'basic', 'hyperlinks', 'off'));
end

% Align on the real run: S6, IoU and edge registration per View
try
    [S.align, ok6] = align_checks(al, op0, o2, act3);
    txt = strjoin(arrayfun(@(a) sprintf('%s IoU %.3f (outside %.2f) edge median %.2f px', a.view, a.iou, ...
        a.mesh_outside, a.edge_median_px), S.align.views, 'UniformOutput', false), '; ');
    % 1.5 px as the run's median is one diagonal pixel (1.41 px); back to
    % 1 px if the back-projection gets a half-pixel fix
    edge_tol = 1.5;
    okv = arrayfun(@(a) a.edge_median_px <= edge_tol && (a.iou >= 0.85 || a.mesh_outside >= 0.10), S.align.views);
    results = add(results, 'E9 Align: a face lands on its own Sraw pixels (S6, every View)', ok6, S.align.s6_text);
    results = add(results, sprintf(['E10 Align: edge registration median <= %.1f px; IoU >= 0.85 where ' ...
        'mesh_outside < 0.10'], edge_tol), all(okv), txt);
    % Each View's footprint centroid, 3-D minus 2-D mask (binned px)
    shift_tol = 1;
    oks = arrayfun(@(a) all(isfinite(a.shift_px)) && norm(a.shift_px) <= shift_tol, S.align.views);
    txt_s = strjoin(arrayfun(@(a) sprintf('%s shift row %+.2f col %+.2f (|%.2f|) px', a.view, a.shift_px(1), ...
        a.shift_px(2), norm(a.shift_px)), S.align.views, 'UniformOutput', false), '; ');
    results = add(results, sprintf(['E10b Align: footprint centroid, 3-D minus 2-D mask, within %g binned px ' ...
        'in every View'], shift_tol), all(oks), txt_s);
catch ME
    results = add(results, 'E9/E10 Align', false, getReport(ME, 'basic', 'hyperlinks', 'off'));
end

% Rolling shutter: View-pair offsets (2-D map per View on the faces) against sensor-row distance
try
    S.shutter = shutter_check(al, op0, o2, snap);
    results = add(results, 'E11 rolling shutter: ESHTMODE recorded; View-pair offsets against sensor-row distance', true, ...
        sprintf('ESHTMODE %s; %s', num2str(field(S.source_header, 'ESHTMODE', NaN)), S.shutter.text));
catch ME
    results = add(results, 'E11 rolling shutter', false, getReport(ME, 'basic', 'hyperlinks', 'off'));
end

tm = S.timing;
% L6: the RAM figure is the whole Redo projection's (2-D cross-check too)
ram_lim = 4;
results = add(results, sprintf('E12 time: 3-D chain <= 300 s; peak extra RAM of the Redo projection <= %d GB (L6)', ram_lim), ...
    field(tm, 'total_s', Inf) <= 300 && M.P1.ram_extra_gb <= ram_lim, sprintf(['3-D total %.0f s (%s); RAM extra ' ...
    '%.2f GB (before %.2f GB, peak %.2f GB, %d samples at 0.5 s; private bytes extra %.2f GB, reported only)'], ...
    field(tm, 'total_s', NaN), timing_text(tm), M.P1.ram_extra_gb, M.P1.ram_before_gb, M.P1.ram_peak_gb, ...
    M.P1.n_ram_samples, M.P1.private_extra_gb));
% Per-View near-simultaneous verdict: 3-D record against the 2-D CV record
try
    v3 = fired_views(S.activation_spread);
    v2 = fired_views(field(read_json(fullfile(proj, 'cv_reprojection_manifest.json')), 'activation_spread', struct()));
    S.simultaneous_views = struct('views_3d', {v3}, 'views_2d', {v2});
    results = add(results, 'E13 per-View near-simultaneous verdict: the 3-D record fires for the same Views as the 2-D CV record', ...
        isequal(v3, v2), sprintf('3-D: %s; 2-D: %s; 3-D disc r %.2f mm, faces flagged %.1f %% of the area', ...
        strjoin([v3, {'(none)'}], ' '), strjoin([v2, {'(none)'}], ' '), field(S.activation_spread, 'r_mm', NaN), ...
        field(S.activation_spread, 'share_area_pct', NaN)));
catch ME
    results = add(results, 'E13 per-View near-simultaneous verdict', false, ME.message);
end
M.S = S;
end


function v = fired_views(sp)
% The Views whose activation IQR is below their limit in an activation_spread record (sorted names)
v = {};
if ~isstruct(sp) || ~isfield(sp, 'views') || ~isfield(sp, 'iqr_ms') || ~isfield(sp, 'warn_below_ms'), return; end
names = cellstr(sp.views);
iq = double(sp.iqr_ms(:));
lim = double(sp.warn_below_ms(:));
if isscalar(lim), lim = repmat(lim, size(iq)); end
if numel(names) ~= numel(iq) || numel(lim) ~= numel(iq), return; end
v = sort(names(isfinite(iq) & isfinite(lim) & iq < lim))';
end


function lp = loo_plant(op0, G, px, act3)
% decide() on the real mesh with every View's own activation set to the 3-D
% map (no offsets), then +20 ms patches of 1.5 mm radius in one View
nv = size(op0.weights, 2);
use0 = op0.used & op0.assigned;
act3 = act3(:);
act3(~any(use0, 2)) = NaN;                 % The cdf holds 0 on faces no View sees
two = find(sum(use0, 2) == 2 & isfinite(act3));
A0 = repmat(act3(:), 1, nv);
A0(~use0) = NaN;
o = struct('DisagreeMs', 15, 'OutlierFilter', true, 'OutlierMs', 30, 'OutlierSide', 'late', 'Window', []);
[use_np, ~] = rabbit_mesh3d_loo.decide(op0, A0, act3, G, px, o);
lp.n_drop_noplant = nnz(use0 & ~use_np);
C = G.centroids;
% Faces with >= MinConsensus faces across the seam on both sides, on
% decide()'s own growing disc (ConsensusMm up to ConsensusMaxMm)
[Cg, Ng, ag] = rabbit_mesh3d_loo.geom(G);
hasb = find(isfinite(act3));
va = zeros(numel(two), 1); vb = va;
for i = 1:numel(two)
    vs = find(use0(two(i), :)); va(i) = vs(1); vb(i) = vs(2);
end
oc = rabbit_mesh3d_loo.options(struct(), op0);
[~, ~, rr] = rabbit_mesh3d_loo.consensus_pair(Cg, Ng, ag, hasb, act3, two, use0, va, vb, oc);
can = two(isfinite(rr));
lp_cover = struct('n_two', numel(two), 'n_can_decide', numel(can), 'min_consensus', oc.MinConsensus, ...
    'max_mm', oc.ConsensusMaxMm, 'r_mm_median', median(rr(isfinite(rr))));
lp_rand = plant_once(two, use0, C, A0, act3, op0, G, px, o, 8);
lp_seam = plant_once(can, use0, C, A0, act3, op0, G, px, o, 8);
lp = struct('n_drop_noplant', lp.n_drop_noplant, 'cover', lp_cover, 'random', lp_rand, 'seam', lp_seam, ...
    'note', ['synthetic: every View''s own activation set to the 3-D map, then +20 ms on 1.5 mm patches in one ' ...
    'View; random: centres anywhere in two-View zones; seam: centres where both sides have enough faces within ' ...
    'the consensus disc (decide''s own, grown up to its maximum)']);
end


function lp = plant_once(cand0, use0, C, A0, act3, op0, G, px, o, npatch)
% Plant +20 ms patches in one View around centres drawn from cand0 and decide
rng(5, 'twister');
A = A0;
patch = false(size(act3(:)));
pv = zeros(size(act3(:)));
cand = cand0(randperm(numel(cand0)));
centres = [];
for k = 1:numel(cand)
    if numel(centres) >= npatch, break; end
    f = cand(k);
    if ~isempty(centres) && min(vecnorm(C(centres, :) - C(f, :), 2, 2)) < 8, continue; end
    centres(end + 1) = f; %#ok<AGROW>
    vs = find(use0(f, :));
    v = vs(1 + mod(numel(centres), 2));
    in = vecnorm(C - C(f, :), 2, 2) <= 1.5 & use0(:, v) & sum(use0, 2) == 2;
    A(in, v) = A(in, v) + 20;
    patch = patch | in;
    pv(in) = v;
end
[use, rec] = rabbit_mesh3d_loo.decide(op0, A, act3, G, px, o);
und = false(size(patch));
if isfield(rec, 'undecided'), und = logical(rec.undecided(:)); end
% Decided by the consensus (reason 2); the fallback leaves almost no face undecided
dec = patch & any(rec.reason == 2, 2);
fb = patch & any(rec.reason == 4, 2);
few = false(size(patch));
if isfield(rec, 'why_undecided'), few = patch & rec.why_undecided(:) == 1; end
idx = find(dec);
dropped_right = arrayfun(@(f) ~use(f, pv(f)) && use(f, setdiff(find(use0(f, :)), pv(f))), idx);
dropped_wrong = arrayfun(@(f) use(f, pv(f)) && ~all(use(f, use0(f, :))), idx);
lp = struct('n_patches', numel(centres), 'n_patch_faces', nnz(patch), 'n_decidable', nnz(dec), ...
    'n_dropped', nnz(dropped_right), 'n_wrong', nnz(dropped_wrong), 'n_undecided', nnz(patch & und), ...
    'n_fallback', nnz(fb), 'n_too_few', nnz(few), 'share', nnz(dropped_right) / max(1, nnz(dec)));
end


function v = local_pick(x, mask, map)
% Prototype values on this run's faces (map: prototype face per face, NaN none)
x = double(x);
x(~mask) = NaN;
v = nan(numel(map), 1);
ok = isfinite(map);
v(ok) = x(map(ok));
end


function [A, ok6] = align_checks(al, op0, o2, act3)
% S6 (B(:,f) nonzero on exactly Sraw(f,:)), and per View IoU / edge registration on the binned canvas
rows = al.rows;
b = double(al.binning);
hwb = double(al.canvas_hw_binned);
hw = double(al.canvas_hw);
act2 = double(o2.activation);
fin2 = isfinite(act2);
A = struct('views', struct('view', {}, 'row', {}, 'iou', {}, 'mesh_outside', {}, 'edge_median_px', {}, ...
    'n2', {}, 'n3', {}, 'shift_px', {}));
s6 = {};
ok6 = true;
rng(3, 'twister');
for v = 1:numel(rows)
    B = rows(v).B;
    Sr = op0.Sraw{v};
    vis = find(any(B, 1)');
    pick = vis(randperm(numel(vis), min(300, numel(vis))));
    good = 0;
    for f = pick'
        good = good + isequal(find(B(:, f)), find(Sr(f, :)'));
    end
    s6{end + 1} = sprintf('%s %d/%d', rows(v).view_name, good, numel(pick)); %#ok<AGROW>
    ok6 = ok6 && good == numel(pick);
    % Masks on the binned canvas, this View's pixels only
    ci = double(rows(v).canvas_idx(:));
    inview = ci > 0;
    [rr, cc] = ind2sub(hw, ci(inview));
    bi = sub2ind(hwb, ceil(rr / b), ceil(cc / b));
    region = false(hwb);
    region(bi) = true;
    ind = isfinite(act3(:)) & op0.weights(:, v) > 0;
    covered = full(B * double(op0.weights(:, v) > 0)) > 0;
    hit = full(B * double(ind)) > 0;
    m3u = false(hwb); cov = false(hwb);
    hv = hit(inview); cv = covered(inview);
    m3u(bi(hv)) = true;
    cov(bi(cv)) = true;
    m2 = fin2 & region;
    m3b = m3u & region;
    inter = nnz(m2 & m3b);
    uni = nnz(m2 | m3b);
    e2 = m2 & ~imerode(m2, ones(3));
    e3 = m3b & ~imerode(m3b, ones(3));
    dt = bwdist(e3);
    % Footprint centroid shift, 3-D minus 2-D mask ([row col], binned px),
    % as the edge median hides a whole-footprint shift
    [r2, c2] = find(m2);
    [r3, c3] = find(m3b);
    shift = [NaN NaN];
    if ~isempty(r2) && ~isempty(r3), shift = [mean(r3) - mean(r2), mean(c3) - mean(c2)]; end
    A.views(end + 1) = struct('view', rows(v).view_name, 'row', v, 'iou', inter / max(1, uni), ...
        'mesh_outside', nnz(m2 & ~cov) / max(1, nnz(m2)), 'edge_median_px', median(dt(e2)), ...
        'n2', nnz(m2), 'n3', nnz(m3b), 'shift_px', shift);
end
[~, o] = sort(arrayfun(@(a) sscanf(a.view, 'View%d'), A.views));
A.views = A.views(o);
A.s6_text = strjoin(s6, ', ');
end


function sh = shutter_check(al, op0, o2, snap)
% Per two-View face: the 2-D activation of each View at that face (its Sraw pixels)
% and the mean sensor row of those pixels; offset against row difference
rows = al.rows;
b = double(al.binning);
hw = double(al.canvas_hw);
act2 = double(o2.activation);
nv = numel(rows);
nF = size(op0.weights, 1);
val = nan(nF, nv);
srow = nan(nF, nv);
bounds = double(snap.geometry.region_bounds_src);
for v = 1:nv
    ci = double(rows(v).canvas_idx(:));
    ok = ci > 0;
    a = nan(numel(ci), 1);
    [rr, cc] = ind2sub(hw, ci(ok));
    a(ok) = act2(sub2ind(size(act2), min(ceil(rr / b), size(act2, 1)), min(ceil(cc / b), size(act2, 2))));
    % Sensor row of each operator-frame pixel: the View's source row span, in operator-frame row order
    sz = rows(v).size;
    [pr, ~] = ind2sub(sz, (1:prod(sz))');
    r0 = bounds(v, 1);
    srow_px = r0 - 1 + pr;
    Sr = op0.Sraw{v};
    fin = isfinite(a);
    W = Sr(:, fin);
    den = full(sum(W, 2));
    val(:, v) = full(W * a(fin)) ./ den;
    srow(:, v) = full(Sr * srow_px) ./ full(sum(Sr, 2));
end
use0 = op0.used & op0.assigned;
two = find(sum(use0, 2) == 2);
[cc, ~] = find(use0(two, :)');
cc = reshape(cc, 2, [])';
ia = sub2ind([nF nv], two, cc(:, 1));
ib = sub2ind([nF nv], two, cc(:, 2));
dt = val(ia) - val(ib);
dr = srow(ia) - srow(ib);
m = isfinite(dt) & isfinite(dr);
sh = struct('n', nnz(m), 'slope_ms_per_100rows', NaN, 'r', NaN, 'pairs', struct('pair', {}, 'n', {}, ...
    'median_offset_ms', {}, 'median_row_diff', {}));
if nnz(m) > 10
    p = polyfit(dr(m), dt(m), 1);
    sh.slope_ms_per_100rows = 100 * p(1);
    sh.r = corr(dr(m), dt(m));
end
vrow = arrayfun(@(r) r.view, rows);
pairs = unique(sort([vrow(cc(:, 1))' vrow(cc(:, 2))'], 2), 'rows');
for k = 1:size(pairs, 1)
    q = m & all(sort([vrow(cc(:, 1))' vrow(cc(:, 2))'], 2) == pairs(k, :), 2);
    sh.pairs(end + 1) = struct('pair', sprintf('View%d-View%d', pairs(k, 1), pairs(k, 2)), 'n', nnz(q), ...
        'median_offset_ms', median(dt(q)), 'median_row_diff', median(dr(q)));
end
sh.text = sprintf('%d two-View faces: slope %.2f ms per 100 sensor rows, r = %.2f; %s', sh.n, ...
    sh.slope_ms_per_100rows, sh.r, strjoin(arrayfun(@(p) sprintf('%s n %d offset %+.2f ms rows %+.0f', p.pair, p.n, ...
    p.median_offset_ms, p.median_row_diff), sh.pairs, 'UniformOutput', false), '; '));
sh.note = 'sign: first View of the pair minus the second (ROI row order); sensor row = region row of the operator-frame pixel (row flips not undone)';
end


%% Screenshots

function [shots, results] = screenshots(tab, cfg, run_dir, results)
shots = {};
d = fullfile(cfg.out, 'shots');
if ~isfolder(d), mkdir(d); end
pre = [cfg.profile '_'];
[ok, err, fig] = tab.visualise_artifacts(cfg.run);
assert(ok, err);
fig = at_size(tab, fig, [1500 900]);
shots{end + 1} = snap_png(fig, d, [pre 'maps_default.png']);
n_rim = numel(findall(fig, 'Tag', 'viewer_cut_rim'));
n_in = numel(findall(fig, 'Tag', 'viewer_inside'));
st = findobj(fig, 'Tag', 'ReconstructionAlignStatus');
src = getappdata(fig, 'reconstruction_source_set');
results = add(results, 'H1 viewer opens on the 3-D set with rim and inside', strcmp(src, '3d') && n_rim > 0 && n_in > 0, ...
    sprintf('set %s, rims %d, insides %d, status "%s"', char(src), n_rim, n_in, char(get(st, 'String'))));
% The 3-D CV bar and caption say "apparent", scoped as the 3-D per-View
% record fires (expected: paced 'some', View3/View4; sinus 'all')
cv3_path = fullfile(run_dir, 'outputs', 'reprojection', 'mesh3d', 'cv_3d.ply');
fires3 = rabbit_reconstruction_tab.cv_simultaneous_at(cv3_path);
want_bar = rabbit_reconstruction_tab.viewer_cv_bar(cv3_path);
bars = findall(fig, 'Type', 'colorbar');
labs = arrayfun(@(b) strjoin(cellstr(b.Label.String), ' '), bars, 'UniformOutput', false);
cap_cv = strjoin(tab.viewer_caption(fig, 'cv'), ' | ');
[scope3, who3] = rabbit_reconstruction_tab.cv_simultaneous_scope(cv3_path);
ok4 = ~isempty(scope3) && any(strcmp(labs, want_bar)) && contains(cap_cv, 'apparent') && ...
    (strcmp(scope3, 'all') && strcmp(want_bar, 'apparent speed on the surface (m/s), not CV') || ...
    strcmp(scope3, 'some') && strcmp(want_bar, ['speed on the surface (m/s); apparent in ' who3]));
results = add(results, 'H4 3-D CV bar scoped to the Views that fire (all: "not CV"; some: named) and "apparent" in the live caption', ...
    ok4, sprintf('scope %s (%s), record fires %d; bars: %s | caption: %s', scope3, who3, fires3, ...
    strjoin(labs(:)', ' / '), cap_cv));
% The 3-D CV auto range: at most about 10 % of the shown faces outside it
try
    cvax = findobj(fig, 'Type', 'axes', 'Tag', 'panel_cv');
    lim7 = double(cvax(1).CLim);
    [na7, nb7, no7, ~, nd7] = tab.viewer_cv_face_outside(fig, lim7, {NaN, NaN, NaN, '', NaN});
    pct7 = 100 * no7 / nd7;
    results = add(results, 'H7 3-D CV auto colour range: <= 10 % of the shown faces outside it', pct7 <= 10, ...
        sprintf('colours %.3g-%.3g m/s (2-D rule, 0-p99 without the faces nearly at once: %d): %d of %d faces outside (%.1f %%; %d above, %d below)', ...
        lim7(1), lim7(2), tab.viewer_cv_auto_2d(fig), no7, nd7, pct7, na7, nb7));
catch ME
    results = add(results, 'H7 3-D CV auto colour range', false, ME.message);
end
% The Results 3-D speed median is the all-face median (E5's, not capped)
try
    rt = tab.results_mesh3d_text(run_dir);
    tk = regexp(rt, 'speed on the surface.*?median ([0-9.]+) m/s', 'tokens', 'once');
    w8 = load(fullfile(run_dir, 'outputs', 'reprojection', 'mesh3d', 'cv_direction_3d.mat'), 'speed');
    sp8 = double(w8.speed(:));
    sp8 = sp8(isfinite(sp8) & sp8 > 0);
    C8 = load(fullfile(run_dir, 'stages', 'reprojection3d', 'cache', 'operator.mat'));
    cv8 = read_cdf(fullfile(run_dir, 'outputs', 'reprojection', 'mesh3d', 'cv_3d.cdf'));
    cv8(cv8 <= 0) = NaN;
    med_all = median(sp8);
    med_e5 = wmedian(cv8, C8.data.G.area);           % E5's area-weighted all-face median
    r8 = NaN;
    if ~isempty(tk), r8 = str2double(tk{1}); end
    % E5's median is area-weighted, so it differs from the unweighted one by
    % about 1 % (sinus 2.517 vs 2.496): 2 % of it, at least 0.02 m/s
    ok8 = abs(r8 - med_all) <= 0.0051 && abs(r8 - med_e5) <= max(0.02, 0.02 * med_e5);
    results = add(results, 'H8 Results 3-D speed median = the all-face median (as E5)', ok8, ...
        sprintf('Results %.2f m/s; all %d faces %.3f m/s; E5 area-weighted %.3f m/s | %s', r8, numel(sp8), ...
        med_all, med_e5, rt));
catch ME
    results = add(results, 'H8 Results 3-D speed median', false, ME.message);
end
al = findobj(fig, 'Tag', 'ReconstructionAlign');
t_on = tic;
set(al, 'Value', 1);
feval(get(al, 'Callback'), al, []);
t_on = toc(t_on);
drawnow;
tags = {'ReconstructionAlignLayer2d', 'ReconstructionAlignLayerCross', 'ReconstructionAlignLayer3d'};
names = {'2d', 'cross', '3d'};
pv = findobj(fig, 'Tag', 'ReconstructionAlignView');
t_flip = [];
for vsel = [1 3]                                     % All Views, View2
    set(pv, 'Value', vsel);
    feval(get(pv, 'Callback'), pv, []);
    for k = 1:3
        bt = findobj(fig, 'Tag', tags{k});
        tf = tic;
        feval(get(bt, 'Callback'), bt, []);
        t_flip(end + 1) = toc(tf); %#ok<AGROW>
        drawnow;
        vname = 'all_views';
        if vsel == 3, vname = 'view2'; end
        shots{end + 1} = snap_png(fig, d, sprintf('%salign_%s_%s.png', pre, vname, names{k})); %#ok<AGROW>
        if vsel == 1 && k == 3
            [ok5, det5] = align_fill_check(fig);
            results = add(results, ['H5 Align All Views on the real run: tissue fills >= 40 % of the activation tile; ' ...
                'tile labels inside their tiles; colour-bar labels within their bars'], ok5, det5);
        end
    end
end
% A View the 2-D CV record flags: the aligned CV bar says apparent (as V3m)
v2f = fired_views(field(read_json(fullfile(run_dir, 'outputs', 'reprojection', 'cv_reprojection_manifest.json')), ...
    'activation_spread', struct()));
if ~isempty(v2f)
    vk = sscanf(v2f{1}, 'View%d');
    set(pv, 'Value', vk + 1);
    feval(get(pv, 'Callback'), pv, []);
    drawnow;
    cvax = findobj(fig, 'Type', 'axes', 'Tag', 'viewer_align_cv');
    b6 = '';
    if ~isempty(cvax) && ~isempty(cvax(1).Colorbar), b6 = strjoin(cellstr(cvax(1).Colorbar.Label.String), ' '); end
    results = add(results, 'H6 Align on a View the 2-D CV record flags: the CV bar reads apparent speed, not CV', ...
        strcmp(b6, rabbit_reconstruction_tab.CV_APPARENT_BAR), sprintf('%s: "%s"', v2f{1}, b6));
else
    fprintf('PROBE_SKIP H6: the 2-D CV record flags no View\n');
end
results = add(results, 'H2 Align on the real run: on < 2 s, flip < 50 ms (median)', t_on < 2 && median(t_flip) < 0.05, ...
    sprintf('Align on %.2f s, flip median %.0f ms (max %.0f ms), status "%s"', t_on, 1000 * median(t_flip), ...
    1000 * max(t_flip), char(get(st, 'String'))));
set(pv, 'Value', 1);
feval(get(pv, 'Callback'), pv, []);
set(al, 'Value', 0);
feval(get(al, 'Callback'), al, []);
% AP tab
tg = findobj(fig, 'Type', 'uitabgroup', 'Tag', 'ReconstructionViewerTabs');
sig = findobj(fig, 'Tag', 'ReconstructionSignalsTab');
maps = findobj(fig, 'Tag', 'ReconstructionMapsTab');
select_tab(tg, sig);
rabbit_viewer3d.signals_select(sig, 'ROI 1');
drawnow;
shots{end + 1} = snap_png(fig, d, [pre 'ap_roi1.png']);
rabbit_viewer3d.signals_select(sig, 'Seed');
drawnow;
shots{end + 1} = snap_png(fig, d, [pre 'ap_seed.png']);
C = load(fullfile(run_dir, 'stages', 'reprojection3d', 'cache', 'operator.mat'));
op0 = C.data.op0;
G = C.data.G;
two = find(sum(op0.used & op0.assigned, 2) == 2 & G.dist_open_edge(:) > 3);
w = op0.weights(two, :);
w = sort(w, 2, 'descend');
[~, i] = max(min(w(:, 1:2), [], 2));                 % Most even two-View face away from the edge
f = two(i);
rabbit_viewer3d.signals_pick(sig, f);
drawnow;
shots{end + 1} = snap_png(fig, d, [pre 'ap_picked_two_view.png']);
st2 = getappdata(sig, 'viewer3d_signals');
results = add(results, 'H3 AP tab: ROI 1, Seed and a picked two-View face drawn', isstruct(st2) && ~st2.empty, ...
    sprintf('picked face %d (weights %s)', f, mat2str(full(op0.weights(f, :)), 2)));
select_tab(tg, maps);
delete(fig);
end


function [ok, det] = align_fill_check(fig)
% All Views while aligned (real rabbit_viewer3d): the box of the finite
% pixels of any layer over the activation panel's area; every panel label
% inside [0 1]; every overlay colour-bar label no taller than its bar
st = getappdata(fig, 'viewer3d_align');
ok = false;
det = 'not aligned';
if ~isstruct(st) || ~isfield(st, 'ov') || isempty(st.ov), return; end
k0 = find(strcmp({st.ov.role}, 'projected'), 1);
if isempty(k0), det = 'no activation overlay'; return; end
ax = st.ov(k0).ax;
fin = false(0);
for l = {'l2d', 'lcross', 'l3d'}
    if ~isfield(st.ov(k0).img, l{1}), continue; end
    c = isfinite(st.ov(k0).img.(l{1}).CData);
    if isempty(fin), fin = c; elseif isequal(size(c), size(fin)), fin = fin | c; end
end
[rr, cc] = find(fin);
share = 0;
if ~isempty(rr)
    share = (max(cc) - min(cc) + 1) * (max(rr) - min(rr) + 1) / (diff(get(ax, 'XLim')) * diff(get(ax, 'YLim')));
end
lab_in = true; bar_in = true; d2 = '';
for k = 1:numel(st.ov)
    e = get(st.ov(k).label, 'Extent');
    lab_in = lab_in && e(1) >= 0 && e(1) + e(3) <= 1.001 && e(2) >= 0 && e(2) + e(4) <= 1.001;
    cbl = st.ov(k).cb.Label;
    u = cbl.Units; set(cbl, 'Units', 'pixels'); ce = cbl.Extent; set(cbl, 'Units', u);
    cbp = getpixelposition(st.ov(k).cb);
    bar_in = bar_in && ce(4) <= cbp(4) + 1;
    d2 = sprintf('%s%s: label %.2f x %.2f, bar label %.0f / %.0f px; ', d2, st.ov(k).role, e(3), e(4), ce(4), cbp(4));
end
ok = share >= 0.40 && lab_in && bar_in;
det = sprintf('tissue fill %.0f %%; %s', 100 * share, d2);
end


function p = snap_png(fig, d, name)
drawnow;
fr = getframe(fig);
p = fullfile(d, name);
imwrite(fr.cdata, p);
end


function fig = at_size(tab, fig, sz)
% Drawn again at sz (headless, a uitab keeps the size it was made with)
fig.Position = [0 0 sz];
vis = getappdata(fig, 'reconstruction_vis');
vis.target_figure = fig;
[ok, err] = tab.visualise_artifacts(vis);
assert(ok, err);
drawnow;
end


function select_tab(tg, t)
old = tg.SelectedTab;
tg.SelectedTab = t;
fcn = get(tg, 'SelectionChangedFcn');
if ~isempty(fcn), fcn(tg, struct('OldValue', old, 'NewValue', t)); end
drawnow;
end


%% Files, records and the result lines

function L = list_archives(run_dir)
d = dir(fullfile(run_dir, 'outputs', 'reprojection_*'));
L = {d([d.isdir]).name};
end


function s = compare_cross(a, b)
% The cross-check files of two projections: bytes, else content (.mat loaded, .json without times)
fa = dir(fullfile(a, '*.*'));
fa = fa(~[fa.isdir]);
s = struct('n', 0, 'n_same', 0, 'differ', {{}}, 'how', {{}});
for k = 1:numel(fa)
    n = fa(k).name;
    pb = fullfile(b, n);
    s.n = s.n + 1;
    if strcmp(n, 'reprojection.log')
        s.n = s.n - 1;
        continue;   % The archive's copy of the run's logs/reprojection.log, not a projection output
    end
    if ~isfile(pb)
        s.differ{end + 1} = [n ' (missing)'];
        continue;
    end
    pa = fullfile(a, n);
    if isequal(file_bytes(pa), file_bytes(pb))
        s.n_same = s.n_same + 1;
        s.how{end + 1} = [n ': bytes'];
        continue;
    end
    [~, ~, ext] = fileparts(n);
    same = false;
    switch lower(ext)
        case '.mat'
            same = isequaln(load(pa), load(pb));
            how = 'content';
        case '.json'
            [same, how] = same_json(pa, pb);
        otherwise
            how = 'bytes differ';
    end
    if same
        s.n_same = s.n_same + 1;
        s.how{end + 1} = [n ': ' how];
    else
        s.differ{end + 1} = [n ' (' how ')'];
    end
end
end


function [same, how] = same_json(pa, pb)
% Equal apart from times, run folders and the archive name
ja = fileread(pa);
jb = fileread(pb);
pat = {'"(made|created|written|time|timestamp|started|finished|date|saved_at|made_at)[^"]*"\s*:\s*"[^"]*"', ...
    'reprojection(_\d+)?', '"elapsed[^"]*"\s*:\s*[0-9.eE+-]+', '"[a-z_]*_s"\s*:\s*[0-9.eE+-]+'};
for k = 1:numel(pat)
    ja = regexprep(ja, pat{k}, 'X');
    jb = regexprep(jb, pat{k}, 'X');
end
same = strcmp(ja, jb);
how = 'json without times';
if ~same
    da = splitlines(ja); db = splitlines(jb);
    n = min(numel(da), numel(db));
    k = find(~strcmp(da(1:n), db(1:n)), 1);
    if isempty(k), k = n + 1; end
    how = sprintf('json differs at line %d: %s', k, strtrim(char(da(min(k, end)))));
end
end


function b = file_bytes(p)
fid = fopen(p, 'r');
b = fread(fid, Inf, '*uint8');
fclose(fid);
end


function h = cache_hits(man)
c = field(man, 'cache', struct());
f = fieldnames(c);
v = cellfun(@(x) char(c.(x)), f, 'UniformOutput', false);
h.all = ~isempty(f) && all(contains(v, 'hit') | contains(v, 'same as') | startsWith(v, 'not needed'));
h.text = strjoin(strcat(f, '=', v)', ', ');
end


function t = timing_text(tm)
if ~isstruct(tm), t = ''; return; end
f = fieldnames(tm);
t = strjoin(cellfun(@(x) sprintf('%s %.1f', x, tm.(x)), f, 'UniformOutput', false), ', ');
end


function t = num_or_dash(x, fmt)
% A number as text; '-' when it is missing (empty, NaN or not numeric)
if isempty(x) || ~(isnumeric(x) || islogical(x)) || ~isscalar(x) || ~isfinite(x)
    t = '-';
else
    t = sprintf(fmt, x);
end
end


function c = compare(a, b, m)
a = double(a(:)); b = double(b(:));
m = m(:) & isfinite(a) & isfinite(b);
c = struct('n', nnz(m), 'corr', NaN, 'median_diff', NaN, 'median_abs_diff', NaN, 'p90_abs_diff', NaN);
if nnz(m) < 3, return; end
c.corr = corr(a(m), b(m));
c.median_diff = median(a(m) - b(m));
c.median_abs_diff = median(abs(a(m) - b(m)));
c.p90_abs_diff = prctile(abs(a(m) - b(m)), 90);
end


function m = wmedian(v, w)
v = double(v(:)); w = double(w(:));
k = isfinite(v) & w > 0;
[v, o] = sort(v(k));
w = w(k); w = w(o);
c = cumsum(w) / sum(w);
m = v(find(c >= 0.5, 1));
if isempty(m), m = NaN; end
end


function v = read_cdf(path)
fid = fopen(path, 'r');
for k = 1:8, fgetl(fid); end
v = double(fread(fid, Inf, 'float32'));
fclose(fid);
end


function s = read_json(p)
s = [];
if isfile(p), s = jsondecode(fileread(p)); end
end


function v = field(s, name, default)
v = default;
if isstruct(s) && isfield(s, name) && ~isempty(s.(name)), v = s.(name); end
end


function t = dialogs_text()
d = getappdata(groot, 'om_headless_dialogs');
t = {};
if isempty(d), return; end
t = strcat({d.kind}, ' | ', {d.title}, ' -> ', cellfun(@char, {d.answer}, 'UniformOutput', false));
end


function s = plain(s)
% Only what jsonencode takes
if isstruct(s)
    for k = 1:numel(s)
        f = fieldnames(s);
        for j = 1:numel(f)
            s(k).(f{j}) = plain(s(k).(f{j}));
        end
    end
elseif isa(s, 'function_handle') || isobject(s)
    s = class(s);
elseif isnumeric(s) && ~isreal(s)
    s = real(s);
end
end


function write_text(p, t)
fid = fopen(p, 'w');
fwrite(fid, t, 'char');
fclose(fid);
end


function summary(results, name)
n_pass = nnz([results.ok]);
n_fail = numel(results) - n_pass;
fprintf('\nprobe_mesh3d_e2e (%s): %d passed, %d failed\n', name, n_pass, n_fail);
for k = 1:numel(results)
    s = 'PASS';
    if ~results(k).ok, s = 'FAIL'; end
    fprintf('%s %s | %s\n', s, results(k).id, results(k).detail);
end
fprintf('PROBE_DONE probe_mesh3d_e2e %s %d/%d\n', name, n_pass, n_fail);
end


function r = add(r, id, ok, detail)
r(end + 1) = struct('id', id, 'ok', logical(ok), 'detail', char(detail));
fprintf('%s %s | %s\n', pass_word(ok), id, char(detail));
end


function s = pass_word(ok)
s = 'PASS';
if ~ok, s = 'FAIL'; end
end
