function probe_om_recipe
%% Probe: the 2-D steps recorded for the 3-D processing (rabbit_om_recipe)
% Collin Snitchler
% 07.12.2026
% The app records every 2-D step in processed_data.om_recipe, with Undo
% kept exactly as the app's. This probe presses the buttons a user presses
% on a small synthetic recording (20 x 20 pixels, 1200 frames at 500 fps,
% 8 beats) and checks the recipe:
%   R1  Undo lineage: Temporal filter, Undo (no step), Undo (the step back);
%       Gaussian, Invert, Undo: the steps before the Gaussian, not inverted;
%       Undo across Average beats is marked, and stays marked when averaged again;
%       Define regions (regions) starts the steps again
%   R2  write / read: the same keys and source pixels after the round trip
%   R3  source pixels of a binned canvas mask equal the canvas values on
%       the loaded frame (a real paced recording, when OM_PROBE_CANVAS
%       names its real_canvas.mat); a partial load and a clip moved to the
%       source; a recording inverted at load records the maximum used, and
%       the 3-D side reads the file again as loaded (max - x)
%   R4  check: each refusal sentence; notes for the video normalisation
%   R5  the steps in order at full precision, the beats, an activation map
%       (cross-correlation) and an APD map (df/dt, then a Gaussian map
%       filter): two maps, different series keys; results_2d
%   R6  Save workspace / Load workspace (a second app) keep both recipes
%   R7  keys change only for the parts that depend on what changed
%   R8  rows and Views
% Usage: OM_APP_HEADLESS=1 and MATLAB_PREFDIR set to a throw-away folder;
%   OM_PROBE_OUT: a folder for the outputs (else a temporary one, removed);
%   OM_PROBE_CANVAS: a real_canvas.mat (canvas, frame1) of the paced
%   recording (else R3's first part is skipped):
%   matlab -batch "addpath('<repo>/tests'); probe_om_recipe"
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');   % the app must stay hidden
repo_dir = fileparts(fileparts(mfilename('fullpath')));   % the repository folder (this file is in tests/)
addpath(repo_dir);
addpath(fullfile(repo_dir, 'tests', 'helpers', 'headless'));   % dialog stand-ins
pass = 0; fail = 0;
t_all = tic;
root = getenv('OM_PROBE_OUT');
if isempty(root)
    root = tempname;
    mkdir(root);
    cleanup = onCleanup(@() rmdir(root, 's'));
elseif exist(root, 'dir') ~= 7
    mkdir(root);
end
setappdata(groot, 'om_headless_dialogs', []);

%% Synthetic recording: 8 action potentials on a 20 x 20 field
fps = 500;
n_frames = 1200;
t = (0:n_frames - 1) / fps;
rng(7, 'twister');
[col, row] = meshgrid(1:20, 1:20);
delay = 0.0005 * (col + row);                               % activation spreads across the field (s)
stack = zeros(20, 20, n_frames);
for k = 1:8
    s = reshape(t, 1, 1, []) - (0.15 + 0.28 * (k - 1)) - delay;
    stack = stack + 800 * (1 ./ (1 + exp(-s / 0.002))) .* (1 ./ (1 + exp((s - 0.09) / 0.015)));
end
stack = 1000 + stack + 40 * randn(size(stack));
rec = fullfile(root, 'synthetic_recording.mat');
save(rec, 'stack');

a = analyse_optical_mapping;                                % the app (hidden)
app_cleanup = onCleanup(@() delete(a));

%% R1 Undo lineage
headless_push('uigetfile', rec);
headless_push('inputdlg', {num2str(fps)});
headless_push('uiconfirm', 'Continue');
threw = '';
try
    feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
    select_roi();
catch ME
    threw = getReport(ME, 'extended', 'hyperlinks', 'off');
end
r0 = a.processed_data.om_recipe;
record('R1a load: a recipe with the source and no steps', isempty(threw) && strcmp(r0.schema, 'om_recipe.v2') && ...
    r0.source.n_loaded == n_frames && r0.source.fps_file == fps && isempty(proc_names(r0.steps)), threw);
raw = a.processed_data.image_stack{1};

temporal('1', 40, 4);
filtered = a.processed_data.image_stack{1};
s1 = proc_names(a.processed_data.om_recipe.steps);
press(a.undolast);
s2 = proc_names(a.processed_data.om_recipe.steps);
ok_raw = isequal(a.processed_data.image_stack{1}, raw);
press(a.undolast);
s3 = proc_names(a.processed_data.om_recipe.steps);
ok_back = isequal(a.processed_data.image_stack{1}, filtered);
st_now = a.processed_data.om_recipe.steps;
tf = st_now(find(strcmp({st_now.step}, 'temporal_filter'), 1, 'last')).params;
record('R1b Temporal filter, Undo, Undo: X, none, X (as the stack)', isequal(s1, {'temporal_filter'}) && ...
    isempty(s2) && isequal(s3, {'temporal_filter'}) && ok_raw && ok_back && tf.cutoff_hz == 40 && tf.order == 4, ...
    sprintf('%s | %s | %s | raw %d back %d', strjoin(s1, ','), strjoin(s2, ','), strjoin(s3, ','), ok_raw, ok_back));

gaussian(0.37);
a.invertdata.Value = true;
feval(a.invertdata.ValueChangedFcn, a.invertdata, []);
s4 = proc_names(a.processed_data.om_recipe.steps);
press(a.undolast);
s5 = proc_names(a.processed_data.om_recipe.steps);
record('R1c Gaussian, Invert, Undo: the steps before the Gaussian, not inverted', ...
    isequal(s4, {'temporal_filter', 'spatial_filter', 'invert'}) && isequal(s5, {'temporal_filter'}) && ...
    isequal(a.processed_data.image_stack{1}, filtered), sprintf('%s | %s', strjoin(s4, ','), strjoin(s5, ',')));
a.invertdata.Value = false;                                 % the stack is not inverted any more
a.display.inversion = false;

%% R5 (first part) the steps at full precision and Average beats
gaussian(0.37);
average();
s6 = proc_names(a.processed_data.om_recipe.steps);
b = a.processed_data.om_recipe.beats;
beats_ok = isstruct(b) && all(isfield(b, {'first_beat', 'last_beat', 'ap_length', 'kept', 'starts_final', ...
    'beat_locations', 'fps_before', 'fps_after', 'detect_signal', 'detect_time', 'window_length'})) && b.fps_before == fps;
record('R5a Gaussian, Average beats: the steps and the beats', ...
    isequal(s6, {'temporal_filter', 'spatial_filter', 'average_beats'}) && beats_ok, strjoin(s6, ','));
press(a.undolast);                                          % back across Average beats
L1 = a.processed_data.om_recipe;
average();                                                  % and again (the beats are the same)
L2 = a.processed_data.om_recipe;
record('R1d Undo across Average beats is marked, and stays marked after averaging again', L1.undo_crossed_average && ...
    isequal(proc_names(L1.steps), {'temporal_filter', 'spatial_filter'}) && L2.undo_crossed_average && ...
    isequal(proc_names(L2.steps), s6), sprintf('%d %d | %s', L1.undo_crossed_average, L2.undo_crossed_average, ...
    strjoin(proc_names(L2.steps), ',')));
if isempty(a.processed_data.signals), select_roi(); end     % average beats clears the signals
a.localnormalise.Value = true;                              % Generate map takes the locally normalised stack
feval(a.localnormalise.ValueChangedFcn, a.localnormalise, []);

%% R6 Save workspace, Load workspace (into a second app)
want = a.processed_data.om_recipe;
want_prev = a.processed_data.om_recipe_previous;
threw = '';
same = false;
try
    a.SavetoEditField.Value = [root filesep];
    feval(a.saveworkspace.MenuSelectedFcn, a.saveworkspace, []);
    ws = dir(fullfile(root, '*_workspace_*.mat'));
    a2 = analyse_optical_mapping;
    c2 = onCleanup(@() delete(a2));
    headless_push('uigetfile', fullfile(root, ws(end).name));
    feval(a2.loadworkspace.MenuSelectedFcn, a2.loadworkspace, []);
catch ME
    threw = ME.message;                                     % the app's own load error (see the note)
end
try
    same = isequaln(a2.processed_data.om_recipe, want) && isequaln(a2.processed_data.om_recipe_previous, want_prev);
catch
end
clear c2
if ~isempty(threw), fprintf('NOTE R6 Load workspace stopped after the data were loaded: %s\n', threw); end
record('R6 Save workspace, Load workspace: both recipes kept', same, threw);

%% R5 (second part) the maps
threw = '';
try
    a.maptype.Value = '1';                                  % Activation time
    a.mapmethod.Value = '3';                                % cross-correlation
    a.mappercentage.Value = 100;
    press(a.generatemap);
    a.maptype.Value = '2';                                  % APD
    a.mapmethod.Value = '1';                                % df/dt
    a.mappercentage.Value = 100;                            % df/dt max
    a.apdpercentage.Value = 80;
    press(a.generatemap);
    a.spatialFilterType_maps.Value = '2';                   % Gaussian map filter
    a.spatialkernelsize_maps.Value = '3';
    a.gaussiansigma_maps.Value = 0.5;
    press(a.spatialfilter_maps);
catch ME
    threw = getReport(ME, 'extended', 'hyperlinks', 'off');
end
snap = rabbit_om_recipe.snapshot(a);
st = snap.steps;
sp = st(strcmp({st.step}, 'spatial_filter')).params;
act = snap.maps.activation;
apd = snap.maps.apd;
detail = sprintf('threw "%s" | act %s apd %s | steps %s', threw, mat2str(~isempty(act)), mat2str(~isempty(apd)), ...
    strjoin({st.step}, ','));
ok = isempty(threw) && isequal(proc_names(st), s6) && strcmp(st(end).step, 'generate_map') && sp.sigma == 0.37 && ...
    sp.n == 3 && strcmp(sp.type, 'gaussian') && ~isempty(act) && ~isempty(apd) && act.id ~= apd.id && ...
    strcmp(act.step.method, 'cross-correlation') && strcmp(apd.step.method, 'df/dt') && apd.step.apd_percent == 80 && ...
    apd.pre_average_same && ~isempty(apd.on_average_steps) && isempty(act.on_average_steps) && ...
    ~isempty(snap.seed.activation.rc_binned) && ~strcmp(snap.keys.series_act, snap.keys.series_apd) && ...
    isempty(snap.capture_errors);
record('R5b activation (cross-correlation), APD (df/dt) + Gaussian map filter: two maps, two series keys', ok, detail);
res = rabbit_om_recipe.results_2d(a);
record('R5c results_2d: om2d.v1 with the maps, the beats and the averaged stack', strcmp(res.schema, 'om2d.v1') && ...
    isequal(size(res.activation), [20 20]) && isequal(size(res.apd), [20 20]) && isstruct(res.beats) && ...
    ~isfield(res.beats, 'detect_signal') && ~isempty(res.detect_signal) && size(res.stack_raw, 1) == numel(res.stack_idx), ...
    sprintf('act %s apd %s', mat2str(size(res.activation)), mat2str(size(res.apd))));

%% R8 rows and Views (paced recording: ROI rows are View2 View3 View1 View4)
bounds = [1 622 361 972; 26 1128 400 1481; 1 1 400 413; 1 1660 367 1983];
rv = rabbit_om_recipe.row_views_of_bounds(bounds);
record('R8 rows and Views', isequal(rv, [2 3 1 4]) && rabbit_om_recipe.row_of_view(1, rv) == 3 && ...
    rabbit_om_recipe.view_of_row(1, rv) == 2 && isequal(rabbit_om_recipe.row_of_view(1:4, {'View2', 'View3', 'View1', 'View4'}), [3 1 2 4]) && ...
    rabbit_om_recipe.view_of_row(4, 'View2;View3;View1;View4') == 4, mat2str(rv));

%% R3 source pixels on the paced recording's canvas
geo = struct('region_bounds_src', bounds, 'region_bounds', bounds, 'rotation', 3, 'regions', 4, ...
    'canvas_hw_unbinned', [413 1503], 'roi_rows', {{'View2', 'View3', 'View1', 'View4'}});
canvas_file = getenv('OM_PROBE_CANVAS');
px = {};
if isempty(canvas_file) || exist(canvas_file, 'file') ~= 2
    fprintf('SKIP R3a (no OM_PROBE_CANVAS)\n');
else
    threw = '';
    eq = false(1, 4);
    try
        m = matfile(canvas_file);
        c1 = double(m.canvas(:, :, 1));
        f1 = double(m.frame1);
        [rr, cc] = ndgrid(1:207, 1:752);
        mask = mod(rr + 2 * cc, 5) == 0 | (rr > 60 & rr < 90);   % a binned mask (2 x 2)
        split = rabbit_om_recipe.canvas_split(geo);
        px = rabbit_om_recipe.source_px(mask, geo, size(f1), split);
        full = rabbit_rhythm_reproject.unbin_canvas(mask, 413, 1503);
        for j = 1:4
            V = split{j};
            eq(j) = numel(px{j}) == nnz(full(V)) && isequal(sort(f1(px{j})), sort(c1(V(full(V)))));
        end
    catch ME
        threw = getReport(ME, 'extended', 'hyperlinks', 'off');
    end
    record('R3a source pixels of a binned mask: the canvas values on the loaded frame (each ROI row)', ...
        isempty(threw) && all(eq), sprintf('%s | %s', mat2str(eq), threw));
end
keep_r = a.processed_data.om_recipe;
r = keep_r;
r.source.first_loaded = 51;                                 % frames 51..1250 of the file loaded
r.source.n_loaded = 100;
st0 = r.steps(1);
mk = @(name, p) setfield(setfield(st0, 'step', name), 'params', p);
r.steps = [mk('invert', struct('on', true)), mk('clip', struct('first', 11, 'last', 60)), ...
    mk('temporal_filter', struct('type', 'butterworth')), mk('clip', struct('first', 1, 'last', 20))];
r.maps.current = 0; r.maps.act_kept = 0; r.maps.apd = 0;
a.processed_data.om_recipe = r;
sn = rabbit_om_recipe.snapshot(a);
a.processed_data.om_recipe = keep_r;
record('R3b a partial load: the frames the chain starts from; only the first clip moves to the source', ...
    sn.source.first_loaded == 51 && isequal(sn.frames.start_idx, 11:60) && sn.steps(2).params.moved_to_source && ...
    ~sn.steps(4).params.moved_to_source, mat2str(sn.frames.start_idx([1 end])));

%% R2 write / read (with source pixels)
s2 = snap;
if ~isempty(px)
    s2.keep = struct('from', 'segment', 'views', struct('row', num2cell(1:4), 'view', geo.roi_rows, ...
        'n_src_px', num2cell(cellfun(@numel, px)), 'sha', cellfun(@(p) rabbit_cv_map.map_hash(double(p(:)')), px, ...
        'UniformOutput', false), 'src_idx', px));
else
    s2.keep = struct('from', 'segment', 'views', struct('row', {1, 2}, 'view', {'View2', 'View3'}, 'n_src_px', {3, 2}, ...
        'sha', {'a', 'b'}, 'src_idx', {uint32([5 9 12]), uint32([1 2])}));
end
s2.keys = keys_of(s2);
out = fullfile(root, 'snapshot');
threw = '';
same = false; px_same = false;
try
    sha = rabbit_om_recipe.write(out, s2);
    back = rabbit_om_recipe.read(out);
    same = true;
    for p = rabbit_om_recipe.KEY_PARTS
        same = same && strcmp(rabbit_om_recipe.key(back, p{1}), s2.keys.(p{1}));
    end
    px_same = isequal(double(back.keep.views(end).src_idx(:)), double(s2.keep.views(end).src_idx(:))) && numel(sha) == 64;
catch ME
    threw = getReport(ME, 'extended', 'hyperlinks', 'off');
end
record('R2 write / read: the same keys and source pixels', isempty(threw) && same && px_same, threw);

%% R4 refusal sentences
g = snap;
g.geometry = struct('region_bounds_src', bounds, 'rotation', 3, 'geometry_changed', false);
g.maps.activation.matches_app = true;
g.lineage.undo_crossed_average = false;
g.lineage.lineage_broken = false;
g.lineage.n_average_beats = 1;
g.video_normalisation = 3;
g.cv = [];
[ok0, why0] = rabbit_om_recipe.check(g);
cases = {
    'no recipe', @(s) struct('status', 'no recipe'), 'were not recorded'
    'capture error', @(s) setfield(s, 'capture_errors', {'add x: y'}), 'could not be recorded'
    'lineage broken', @(s) setfield(s, 'lineage', setfield(s.lineage, 'lineage_broken', true)), 'from before the recorded'
    'no Views', @(s) setfield(s, 'geometry', []), 'four Views'
    'geometry changed', @(s) setfield(s, 'geometry', setfield(s.geometry, 'geometry_changed', true)), 'rotated, mirrored or cropped'
    'Undo across average', @(s) setfield(s, 'lineage', setfield(s.lineage, 'undo_crossed_average', true)), 'back across Average beats'
    'two averages', @(s) setfield(s, 'lineage', setfield(s.lineage, 'n_average_beats', 2)), 'applied twice'
    'no average', @(s) setfield(s, 'lineage', setfield(s.lineage, 'n_average_beats', 0)), 'was not applied'
    'no activation map', @(s) setfield(s, 'maps', setfield(s.maps, 'activation', [])), 'No activation map'
    'traces', @(s) setfield(s, 'maps', setfield(s.maps, 'activation', setfield(s.maps.activation, 'source', 'traces'))), 'Traces tab'
    'beat by beat', @(s) setfield(s, 'maps', setfield(s.maps, 'activation', setfield(s.maps.activation, 'source', 'beat_by_beat'))), 'beat-by-beat'
    'map not the one', @(s) setfield(s, 'maps', setfield(s.maps, 'activation', setfield(s.maps.activation, 'matches_app', false))), 'not the one recorded'
    'no seed', @(s) setfield(s, 'seed', setfield(s.seed, 'activation', [])), 'no seed'
    };
bad = {};
for i = 1:size(cases, 1)
    [ok_i, why_i] = rabbit_om_recipe.check(cases{i, 2}(g));
    if ok_i || ~contains(why_i, cases{i, 3}) || ~endsWith(why_i, '.'), bad{end + 1} = cases{i, 1}; end %#ok<AGROW>
end
[~, ~, n5] = rabbit_om_recipe.check(setfield(g, 'video_normalisation', 5)); %#ok<SFLD>
[~, ~, n7] = rabbit_om_recipe.check(setfield(g, 'video_normalisation', 7)); %#ok<SFLD>
[~, ~, n3] = rabbit_om_recipe.check(g);
record('R4 check: complete passes; each refusal has its sentence; video normalisation notes', ok0 && isempty(why0) && ...
    isempty(bad) && any(contains(n5, 'no 3-D counterpart')) && any(contains(n7, 'no 3-D counterpart')) && ...
    ~any(contains(n3, 'no 3-D counterpart')), sprintf('ok %d "%s" | bad: %s', ok0, why0, strjoin(bad, ', ')));

%% R7 keys change only where they should
K0 = keys_of(g);
changes = {
    'limits', @(s) setfield(s, 'limits', setfield(s.limits, 'activation', [0 99])), {'display'}
    'CV', @(s) setfield(s, 'cv', struct('CV_settings', 1, 'from_map_id', 1)), {'cv'}
    'APD percent', @(s) setfield(s, 'maps', setfield(s.maps, 'apd', setfield(s.maps.apd, 'step', ...
        setfield(s.maps.apd.step, 'apd_percent', 50)))), {'apd'}
    'video normalisation', @(s) setfield(s, 'video_normalisation', 2), {'video'}
    'an ROI', @(s) setfield(s, 'roi', struct('k', 1, 'views', struct('row', 1, 'view', 'View2', 'n_src_px', 9, 'sha', 'x'))), ...
        {'series_act', 'series_apd', 'activation', 'apd', 'cv', 'video'}
    };
bad = {};
for i = 1:size(changes, 1)
    K1 = keys_of(changes{i, 2}(g));
    moved = rabbit_om_recipe.KEY_PARTS(cellfun(@(p) ~strcmp(K0.(p), K1.(p)), rabbit_om_recipe.KEY_PARTS));
    if ~isequal(sort(moved), sort(changes{i, 3}))
        bad{end + 1} = sprintf('%s moved %s', changes{i, 1}, strjoin(moved, ',')); %#ok<AGROW>
    end
end
record('R7 keys: limits -> display only; CV -> cv; APD percent -> apd; video -> video; ROI -> series and below', ...
    isempty(bad), strjoin(bad, ' | '));

%% R1 (last part) Define regions starts the steps again
rabbit_om_recipe.regions(a, geo);
rg = a.processed_data.om_recipe;
record('R1e regions: no steps, no Undo record, the rows named by View', isempty(rg.steps) && ...
    isempty(a.processed_data.om_recipe_previous) && isequal(rg.geometry.roi_rows, {'View2', 'View3', 'View1', 'View4'}) && ...
    isempty(rg.maps.entries), sprintf('%d steps', numel(rg.steps)));

%% R3c a recording inverted at load (check_inversion): the maximum used is recorded and read back
stack_inv = 3000 - stack;                                   % the corner pixel is near the maximum: the app inverts back
rec_inv = fullfile(root, 'synthetic_recording_inverted.mat');
s_inv = struct('stack', stack_inv);                        % saved as 'stack', as the first recording
save(rec_inv, '-struct', 's_inv');
headless_push('uigetfile', rec_inv);
headless_push('inputdlg', {num2str(fps)});
headless_push('uiconfirm', 'Continue');
threw = '';
ok_load = false; ok_read = false; detail = '';
try
    a3 = analyse_optical_mapping;                           % a fresh app (the first one has been through Load workspace)
    c3 = onCleanup(@() delete(a3));
    feval(a3.LoadfileMenu.MenuSelectedFcn, a3.LoadfileMenu, []);
    src = a3.processed_data.om_recipe.source;
    pmax = max(stack_inv(:));
    ok_load = src.polarity_flipped && src.polarity_max == pmax && isequal(a3.data.image_stack, pmax - stack_inv) && ...
        isempty(a3.processed_data.om_recipe.capture_errors);
    % the same frames in a FITS file, read again through the 3-D side (rows flipped there as at load)
    nf = 50;
    fits_file = fullfile(root, 'synthetic_recording_inverted.fits');
    if exist(fits_file, 'file') == 2, delete(fits_file); end
    fitswrite(flip(stack_inv(:, :, 1:nf), 1), fits_file);
    s3 = snap;
    s3.source = src;
    s3.source.file = fits_file; s3.source.type = '.fits';
    s3.source.bytes = []; s3.source.mtime = ''; s3.source.frame1_sha = '';
    s3.source.rows_flipped = true; s3.source.first_loaded = 1;
    s3.keys = keys_of(s3);
    rabbit_om_recipe.write(fullfile(root, 'snapshot_inverted'), s3);
    back3 = rabbit_om_recipe.read(fullfile(root, 'snapshot_inverted'));
    rd = rabbit_mesh3d.source_reader(back3.source);
    F = rd(1:nf);
    ok_read = isequal(back3.source.polarity_max, pmax) && isequal(F, pmax - stack_inv(:, :, 1:nf));
    detail = sprintf('flipped %d max %.17g (want %.17g) load %d read %d', src.polarity_flipped, src.polarity_max, ...
        pmax, ok_load, ok_read);
catch ME
    threw = getReport(ME, 'extended', 'hyperlinks', 'off');
end
clear c3
record('R3c inverted at load: polarity_max recorded, and the file read again as loaded (max - x)', ...
    isempty(threw) && ok_load && ok_read, sprintf('%s | %s', detail, threw));

fprintf('\nPROBE_OM_RECIPE RESULT: %d passed, %d failed (%.0f s)\n', pass, fail, toc(t_all));
if fail > 0
    error('%d check(s) failed.', fail);
end

    function select_roi()
        a.signalregiontype.Value = 'Rectangle';
        headless_push('drawrectangle', [6 6 8 8]);          % ROI in the middle of the field
        feval(a.signalregion.ButtonPushedFcn, a.signalregion, []);
    end

    function press(btn)
        feval(btn.ButtonPushedFcn, btn, []);
    end

    function temporal(type, fc, order)
        a.TemporalFilterType.Value = type;                  % '1' Butterworth
        feval(a.TemporalFilterType.ValueChangedFcn, a.TemporalFilterType, []);
        a.cutofffrequency.Value = fc;
        a.filterorder.Value = order;
        press(a.temporalfilter);
    end

    function gaussian(sigma)
        a.spatialFilterType.Value = '2';
        feval(a.spatialFilterType.ValueChangedFcn, a.spatialFilterType, []);
        a.spatialkernelsize.Value = '3';
        a.gaussiansigma.Value = sigma;
        press(a.spatialfilter);
    end

    function average()
        %% Average beats: a timer presses OK, then Average, in the beat averaging window
        setappdata(groot, 'probe_beat_t0', []);
        tmr = timer('Period', 0.2, 'ExecutionMode', 'fixedSpacing', 'BusyMode', 'drop', ...
            'TasksToExecute', 600, 'TimerFcn', @(~, ~) drive_beat_window());
        start(tmr);
        try
            press(a.averagebeats);
        catch ME2
            fprintf('Average beats: %s\n', ME2.message);
        end
        stop(tmr); delete(tmr);
        delete(findall(groot, 'Type', 'figure', 'Name', 'Beat averaging'));
    end

    function drive_beat_window()
        figs = findall(groot, 'Type', 'figure', 'Name', 'Beat averaging');
        if isempty(figs), return; end
        if isempty(getappdata(groot, 'probe_beat_t0')), setappdata(groot, 'probe_beat_t0', tic); end
        if toc(getappdata(groot, 'probe_beat_t0')) > 60
            delete(figs);                                   % never finished: fail, do not hang
            return;
        end
        try
            okb = findall(figs(1), 'Type', 'uibutton', 'Text', 'OK');
            avb = findall(figs(1), 'Type', 'uibutton', 'Text', 'Average');
            if isempty(okb) || isempty(avb), return; end
            if strcmp(okb.Enable, 'on')
                ax = findall(figs(1), 'Type', 'axes');
                if ~isprop(figs(1), 'RunningAppInstance') || isempty(figs(1).RunningAppInstance) || isempty(ax) || ...
                        ~any(arrayfun(@(h) strcmp(char(h.YLabel.String), 'Time (ms)'), ax))
                    return;                                 % start-up not finished
                end
                feval(okb.ButtonPushedFcn, okb, []);
                return;
            end
            feval(avb.ButtonPushedFcn, avb, []);
        catch ME3
            fprintf('Beat window: %s\n', ME3.message);
            delete(figs);
        end
    end

    function record(name, ok, detail)
        if ok
            fprintf('PASS %s\n', name);
            pass = pass + 1;
        else
            fprintf('FAIL %s: %s\n', name, detail);
            fail = fail + 1;
        end
    end
end

function n = proc_names(st)
%% The processing steps' names (records left out)
n = {};
if isempty(st), return; end
n = {st.step};
n = n(ismember(n, rabbit_om_recipe.PROCESSING_STEPS));
end

function K = keys_of(snap)
%% Every key part of a snapshot
K = struct();
for p = rabbit_om_recipe.KEY_PARTS
    K.(p{1}) = rabbit_om_recipe.key(snap, p{1});
end
end
