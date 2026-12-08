function probe_mesh3d_parity
%% Probe: 3-D chain vs the 2-D app on a flat field, one option at a time
% Collin Snitchler
% 07.12.2026
% A synthetic recording (one View, 32 x 32 pixels, 8 action potentials, a
% curved wave front) is processed by the hidden app over a matrix of 2-D
% choices; each case records the app's recipe (rabbit_om_recipe) and its
% activation and APD maps. The 3-D chain then redoes the recorded steps
% (the stage's own helpers: steps_of, frames_plan, beats_of, map_step,
% make_activation, make_apd, and rabbit_mesh3d) on a flat mesh seen head
% on: each pixel is a 1 x 1 mm square of two triangles, so p = 1 mm and the
% projection is the identity. 3-D at the pixel (mean of its two faces)
% against 2-D, away from the edge of the field (the 2-D filters' rim):
% activation median |diff| <= 0.5 ms, APD median |diff| <= 1 ms, per case.
% Cases (activation method/percent, then the APD map's own method/percent and
% RMP): none; Gaussian 3 s0.5; box 3; median 3; Butterworth; FIR;
% remove bias (polynomial); binning 2; peak; cross-correlation; mid-point;
% APD from df/dt 50 %; RMP Pre/post and Min; a deleted beat; a map filter after Average beats;
% Gaussian then Undo. Not in the matrix (said in the output): artefact
% frames (need a BioPAC pacing signal), remove bias slow/window (need
% msbackadj).
% Needs OM_APP_HEADLESS=1 and MATLAB_PREFDIR; OM_PROBE_OUT (optional) for
% the table and the recording.
% Usage: matlab -noFigureWindows -batch "addpath('<repo>/tests'); probe_mesh3d_parity"
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
addpath(fullfile(repo, 'tests', 'helpers'));
addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
root = getenv('OM_PROBE_OUT');
if isempty(root)
    root = tempname;
    mkdir(root);
    cleanup = onCleanup(@() rmdir(root, 's'));
elseif ~isfolder(root)
    mkdir(root);
end
t_all = tic;

%% The recording
n = 32;
fps = 500;
T = 1500;
t = (0:T - 1) / fps;
[col, row] = meshgrid(1:n, 1:n);
delay = 0.0006 * hypot(col - 4, row - 6) + 0.00002 * (col - 16) .^ 2;   % Curved front (s)
rng(11, 'twister');
stack = zeros(n, n, T);
for k = 1:8
    s = reshape(t, 1, 1, []) - (0.12 + 0.36 * (k - 1)) - delay;
    stack = stack + 800 * (1 ./ (1 + exp(-s / 0.0015))) .* (1 ./ (1 + exp((s - 0.11) / 0.012)));
end
stack = 1000 + stack + 12 * randn(size(stack));
rec = fullfile(root, 'parity_recording.mat');
save(rec, 'stack');

%% The cases
C = {
    'none',            {},                                           {'1', 50, '1', '1', 100}
    'gaussian 3 s0.5', {{'spatial', '2', '3', 0.5}},                 {'1', 50, '1', '1', 100}
    'box 3',           {{'spatial', '1', '3', 0.5}},                 {'1', 50, '1', '1', 100}
    'median 3',        {{'spatial', '3', '3', 0.5}},                 {'1', 50, '1', '1', 100}
    'butterworth 100/3', {{'temporal', '1', 100, 3}},                {'1', 50, '1', '1', 100}
    'fir 100/20',      {{'temporal', '2', 100, 20}},                 {'1', 50, '1', '1', 100}
    'bias poly 2',     {{'bias', 2}},                                {'1', 50, '1', '1', 100}
    'binning 2',       {{'bin', 2}},                                 {'1', 50, '1', '1', 100}
    'peak',            {{'spatial', '2', '3', 0.5}},                 {'2', 100, '1', '1', 100}
    'xcorr',           {{'spatial', '2', '3', 0.5}},                 {'3', 100, '1', '3', 100}
    'mid-point',       {{'spatial', '2', '3', 0.5}},                 {'4', 50, '1', '4', 50}
    'apd df/dt 50 %',  {{'spatial', '2', '3', 0.5}},                 {'1', 50, '1', '1', 50}
    'rmp pre/post',    {{'spatial', '2', '3', 0.5}},                 {'1', 50, '2', '1', 100}
    'rmp min',         {{'spatial', '2', '3', 0.5}},                 {'1', 50, '4', '1', 100}
    'deleted beat 3',  {{'spatial', '2', '3', 0.5}, {'delete', 3}},  {'1', 50, '1', '1', 100}
    'map filter g3',   {{'mapfilter', '2', '3', 0.5}},               {'1', 50, '1', '1', 100}
    'gaussian, undo',  {{'spatial', '2', '3', 0.5}, {'undo'}},       {'1', 50, '1', '1', 100}
    };
fprintf('Not in the matrix: artefact frames (need a BioPAC pacing signal); remove bias slow / window (need msbackadj, %s here).\n', ...
    on_off(exist('msbackadj', 'file') == 2));
R = struct('name', {}, 'ok', {}, 'act_med', {}, 'act_p90', {}, 'apd_med', {}, 'apd_p90', {}, 'n', {}, ...
    'steps', {}, 'detail', {});
maps = {};
for c = 1:size(C, 1)
    t_c = tic;
    try
        r = one_case(rec, fps, C{c, 2}, C{c, 3});
        ok = r.act_med <= 0.5 && r.apd_med <= 1;
        maps{end + 1} = r.maps; %#ok<AGROW>
        R(end + 1) = struct('name', C{c, 1}, 'ok', ok, 'act_med', r.act_med, 'act_p90', r.act_p90, ...
            'apd_med', r.apd_med, 'apd_p90', r.apd_p90, 'n', r.n, 'steps', r.steps, 'detail', r.detail); %#ok<AGROW>
    catch ME
        st = ME.stack;
        where = strjoin(arrayfun(@(x) sprintf('%s:%d', x.name, x.line), st(1:min(4, end)), 'UniformOutput', false), ' < ');
        R(end + 1) = struct('name', C{c, 1}, 'ok', false, 'act_med', NaN, 'act_p90', NaN, 'apd_med', NaN, ...
            'apd_p90', NaN, 'n', 0, 'steps', '', 'detail', [ME.message ' at ' where]); %#ok<AGROW>
    end
    q = R(end);
    fprintf('%s %-18s | activation median |diff| %.3f ms (p90 %.3f) | APD median |diff| %.3f ms (p90 %.3f) | %d px | %s | %s (%.0f s)\n', ...
        pass_word(q.ok), q.name, q.act_med, q.act_p90, q.apd_med, q.apd_p90, q.n, q.steps, q.detail, toc(t_c));
    close all force;
end
save(fullfile(root, 'parity_results.mat'), 'R', 'C', 'maps');
n_pass = nnz([R.ok]);
fprintf('\nprobe_mesh3d_parity: %d passed, %d failed (%.0f s)\n', n_pass, numel(R) - n_pass, toc(t_all));
fprintf('PROBE_DONE probe_mesh3d_parity %d/%d\n', n_pass, numel(R) - n_pass);
end


function r = one_case(rec, fps, ops, mp)
%% One case: the app's 2-D maps and recipe, then the 3-D chain on the flat mesh
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);
a = analyse_optical_mapping;
c = onCleanup(@() delete(a));
headless_push('uigetfile', rec);
headless_push('inputdlg', {num2str(fps)});
headless_push('uiconfirm', 'Continue');
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
raw = double(a.processed_data.image_stack{1});
select_roi(a);
del = [];
mapf = {};
for k = 1:numel(ops)
    o = ops{k};
    switch o{1}
        case 'spatial'
            a.spatialFilterType.Value = o{2};
            feval(a.spatialFilterType.ValueChangedFcn, a.spatialFilterType, []);
            a.spatialkernelsize.Value = o{3};
            a.gaussiansigma.Value = o{4};
            press(a.spatialfilter);
        case 'temporal'
            a.TemporalFilterType.Value = o{2};
            feval(a.TemporalFilterType.ValueChangedFcn, a.TemporalFilterType, []);
            a.cutofffrequency.Value = o{3};
            a.filterorder.Value = o{4};
            press(a.temporalfilter);
        case 'bias'
            a.PolynomialDegree.Value = o{2};
            press(a.ApplyRemoveBias);
        case 'bin'
            a.BinSpinner.Value = o{2};
            press(a.binning);
            if isempty(a.processed_data.signals), select_roi(a); end
        case 'undo'
            press(a.undolast);
        case 'delete'
            del = o{2};
        case 'mapfilter'
            mapf = o;
    end
end
average(a, del);
if isempty(a.processed_data.signals), select_roi(a); end
a.localnormalise.Value = true;
feval(a.localnormalise.ValueChangedFcn, a.localnormalise, []);
a.maptype.Value = '1';
a.mapmethod.Value = mp{1};
a.mappercentage.Value = mp{2};
press(a.generatemap);
if ~isempty(mapf)                                  % Map filter (on the averaged stack), then the map again
    a.spatialFilterType_maps.Value = mapf{2};
    a.spatialkernelsize_maps.Value = mapf{3};
    a.gaussiansigma_maps.Value = mapf{4};
    press(a.spatialfilter_maps);
    press(a.generatemap);
end
act2 = double(a.processed_data.activation_map);
a.maptype.Value = '2';
if numel(mp) >= 4, a.mapmethod.Value = mp{4}; a.mappercentage.Value = mp{5}; end   % APD map's own method
a.apdpercentage.Value = 80;
a.rmpmethod.Value = mp{3};
press(a.generatemap);
apd2 = double(a.processed_data.apd_map);
snap = rabbit_om_recipe.snapshot(a);
r.steps = strjoin({snap.steps.step}, ',');

%% 3-D on the flat mesh (p = 1 mm, face = half a pixel)
[H, W, ~] = size(raw);
[pts, faces, pix_of_face] = flat_mesh(H, W);
nF = size(faces, 1);
G = rabbit_mesh3d.geometry(pts, faces, true(nF, 1));
px = struct('pp', ones(nF, 1), 'pm', ones(nF, 1), 'var_op', ones(nF, 1) / 12, 'p_fv', ones(nF, 1), ...
    'theta_fv', zeros(nF, 1), 'cos_cap_deg', 75);
steps = rabbit_mesh3d_stage.steps_of(snap);
i_avg = find(strcmp({steps.step}, 'average_beats'));
[idx, steps_pre] = rabbit_mesh3d_stage.frames_plan(snap, steps(1:i_avg - 1));
beats = rabbit_mesh3d_stage.beats_of(snap);
act_step = rabbit_mesh3d_stage.map_step(snap, 'activation');
[apd_step, apd_why] = rabbit_mesh3d_stage.map_step(snap, 'apd');
Rf = reshape(raw, H * W, []);
X = single(Rf(pix_of_face, idx));
Xp = rabbit_mesh3d.pre_average(X, steps_pre, G, px, struct('progress', @(f, m) true, 'clip_at_source', false));
[Xa, ta] = rabbit_mesh3d.average_beats(Xp, beats, beats.fps_before);
b = double(snap.binning_final);
seed_fp = seed_footprint(act_step, b, H, W);
sa = series(Xa, ta, act_step, G, px);
da = rabbit_mesh3d_stage.make_activation(sa, act_step, rabbit_mesh3d_stage.mode_filter(snap, 'activation'), ...
    seed_fp, G, px, b);
act3 = pixel_mean(da.act, pix_of_face, H, W);
apd3 = nan(H, W);
if ~isempty(apd_step)
    sp = series(Xa, ta, apd_step, G, px);
    dd = rabbit_mesh3d_stage.make_apd(sp, apd_step, rabbit_mesh3d_stage.mode_filter(snap, 'apd'), seed_fp, G, px, b);
    apd3 = pixel_mean(dd.apd, pix_of_face, H, W);
end

%% Compare on the 2-D map's grid (binned: the 3-D pixels' block mean), away from the edge
act3b = block_mean(act3, b, size(act2));
apd3b = block_mean(apd3, b, size(apd2));
rim = ceil(6 / b);                                 % 2-D filters' rim, 6 unbinned px
m = false(size(act2));
m(1 + rim:end - rim, 1 + rim:end - rim) = true;
d_act = abs(act3b - act2);
d_apd = abs(apd3b - apd2);
m_act = m & isfinite(d_act);
m_apd = m & isfinite(d_apd);
r.act_med = median(d_act(m_act));
r.act_p90 = prctile(d_act(m_act), 90);
r.apd_med = median(d_apd(m_apd));
r.apd_p90 = prctile(d_apd(m_apd), 90);
if isempty(r.apd_med), r.apd_med = NaN; r.apd_p90 = NaN; end
r.n = nnz(m_act);
r.detail = sprintf('signed act %+.3f, apd %+.3f ms; APD |diff| > 5 ms on %d of %d px; zero %s; beats kept %s; %s', ...
    median(act3b(m_act) - act2(m_act)), median(apd3b(m_apd) - apd2(m_apd)), nnz(d_apd(m_apd) > 5), nnz(m_apd), ...
    char(field(da.zrec, 'zero', '?')), mat2str(beats.starts_final), apd_why);
r.maps = struct('act2', act2, 'apd2', apd2, 'act3', act3b, 'apd3', apd3b, 'mask', m);
end


function s = series(Xa, ta, step, G, px)
Xs = rabbit_mesh3d.on_average(Xa, step.steps, step.last, G, px);
s = struct('Xs', single(Xs), 't', ta, 'fps', 1 / (ta(2) - ta(1)));
end


function fp = seed_footprint(step, b, H, W)
% The seed's b x b block of unbinned pixels, each pixel's two faces (pixel-equal weights)
rc = double(step.params.seed_rc_binned);
rr = (rc(1) - 1) * b + (1:b);
cc = (rc(2) - 1) * b + (1:b);
rr = rr(rr <= H); cc = cc(cc <= W);
[R, Cc] = ndgrid(rr, cc);
pix = sub2ind([H W], R(:), Cc(:));
fp = struct('face', [2 * pix - 1; 2 * pix], 'w', 0.5 * ones(2 * numel(pix), 1));
end


function [pts, faces, pof] = flat_mesh(H, W)
% Pixel (r, c) = the square [c-1, c] x [r-1, r] mm in the plane z = 0, two triangles
[X, Y] = meshgrid(0:W, 0:H);
pts = [X(:), Y(:), zeros(numel(X), 1)];
vid = @(r, c) c * (H + 1) + r + 1;                 % Vertex at row r, column c (0-based)
faces = zeros(2 * H * W, 3);
pof = zeros(2 * H * W, 1);
for c = 1:W
    for r = 1:H
        p = sub2ind([H W], r, c);
        v1 = vid(r - 1, c - 1); v2 = vid(r - 1, c); v3 = vid(r, c); v4 = vid(r, c - 1);
        faces(2 * p - 1, :) = [v1 v2 v3];
        faces(2 * p, :) = [v1 v3 v4];
        pof(2 * p - 1) = p;
        pof(2 * p) = p;
    end
end
end


function img = pixel_mean(v, pof, H, W)
img = reshape(accumarray(pof, double(v(:)), [H * W 1], @(x) mean(x, 'omitnan'), NaN), H, W);
end


function out = block_mean(img, b, hw)
if b == 1, out = img; return; end
out = nan(hw);
for i = 1:hw(1)
    for j = 1:hw(2)
        blk = img((i - 1) * b + 1:min(end, i * b), (j - 1) * b + 1:min(end, j * b));
        out(i, j) = mean(blk(:), 'omitnan');
    end
end
end


function select_roi(a)
a.signalregiontype.Value = 'Rectangle';
headless_push('drawrectangle', [12 12 8 8]);
feval(a.signalregion.ButtonPushedFcn, a.signalregion, []);
end


function press(btn)
feval(btn.ButtonPushedFcn, btn, []);
end


function average(a, del)
setappdata(groot, 'parity_beat_t0', []);
setappdata(groot, 'parity_beat_del', del);
tmr = timer('Period', 0.2, 'ExecutionMode', 'fixedSpacing', 'BusyMode', 'drop', ...
    'TasksToExecute', 600, 'TimerFcn', @(~, ~) drive_beat_window());
start(tmr);
try
    press(a.averagebeats);
catch ME
    fprintf('Average beats: %s\n', ME.message);
end
stop(tmr); delete(tmr);
delete(findall(groot, 'Type', 'figure', 'Name', 'Beat averaging'));
end


function drive_beat_window()
figs = findall(groot, 'Type', 'figure', 'Name', 'Beat averaging');
if isempty(figs), return; end
if isempty(getappdata(groot, 'parity_beat_t0')), setappdata(groot, 'parity_beat_t0', tic); end
if toc(getappdata(groot, 'parity_beat_t0')) > 60
    delete(figs);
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
            return;
        end
        feval(okb.ButtonPushedFcn, okb, []);
        return;
    end
    del = getappdata(groot, 'parity_beat_del');
    if ~isempty(del)
        ba = figs(1).RunningAppInstance;
        ba.beatnumber.Value = num2str(del);
        feval(ba.Deletebeat.ButtonPushedFcn, ba.Deletebeat, []);
        setappdata(groot, 'parity_beat_del', []);
        return;
    end
    feval(avb.ButtonPushedFcn, avb, []);
catch ME
    fprintf('beat window: %s\n', ME.message);
    delete(figs);
end
end


function v = field(s, name, default)
v = default;
if isstruct(s) && isfield(s, name) && ~isempty(s.(name)), v = s.(name); end
end


function t = on_off(tf)
if tf, t = 'present'; else, t = 'absent'; end
end


function s = pass_word(ok)
s = 'PASS';
if ~ok, s = 'FAIL'; end
end
