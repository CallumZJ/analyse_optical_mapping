function probe_activation_relative
%% Probe: Visualise's "Zero at lower limit" activation option
% Collin Snitchler
% 03.12.2026
% "Zero at lower limit", ON by default (D50; it replaced "Relative to
% earliest (1st percentile)"): each drawn time less the lower end of the
% colour range in use (typed, recorded or auto); the Range box keeps the
% times as projected. Display only. Driven through the app's Redo
% projection, headless, on a copy of a completed run (as probe_cv_range).
%   E1  the checkbox is under the activation panel, ticked; the drawn values
%       are the projected ones less the range's lower end; the colour range
%       starts at 0; the colour bar says "activation (ms, 0 = lower limit)"
%       and the caption "0 = lower limit (<lo> ms as projected)"
%   E2  unticked: the projected values, the range as projected, the colour
%       bar label from the record and no "0 = lower limit"
%   E3  the low-confidence checkbox toggled while it is on keeps the offset
%   E4  the saved files do not change (activation_projected.cdf)
%   E5  a range typed while it is on: the zero moves to its lower end, the
%       colours run from 0 to its width, the Range box keeps the typed text;
%       unticked, the typed range as projected
%   E6  the per-face CSV: activation_ms as projected, activation_shown_ms
%       less the lower limit
% Needs OM_APP_HEADLESS=1, MATLAB_PREFDIR, and OM_REDO_DS, OM_REDO_STEM and
% OM_REDO_RUN as probe_reproject_redo.
% Usage: matlab -batch "addpath('<repo>/tests'); probe_activation_relative" -noFigureWindows
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
assert(~isempty(getenv('MATLAB_PREFDIR')), 'Set MATLAB_PREFDIR to a throw-away folder.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
addpath(fullfile(repo, 'tests', 'helpers'));
addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
stem = getenv('OM_REDO_STEM');
run_id = getenv('OM_REDO_RUN');
[root, cleanup] = om_redo_copy('probe_activation_relative', 'OM_REDO_DS', stem, run_id); %#ok<ASGLU>
if isempty(root), return; end                      % SKIP printed
run_dir = fullfile(root, [stem '.matom'], 'reconstruction', 'runs', run_id);
results = struct('id', {}, 'ok', {}, 'detail', {});
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);

%% The app with the run's dataset and a map; projected with a lowered edge weight (class-4 faces)
saved = load(fullfile(run_dir, 'stages', 'reprojection', 'om_frame_image.mat'), 'om_image');
om_image = double(saved.om_image);
fin = isfinite(om_image);
om_image(~fin) = min(om_image(fin));
rng(7, 'twister');
map = 20 + 30 * rand(size(om_image));
frames = repmat(om_image, 1, 1, 6) .* reshape(linspace(0.9, 1.1, 6), 1, 1, []);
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
rabbit_activation_zero.mark(app, 'df/dt');
app.recon.ReconstructionEdgeWeightField.Value = 0.3;
app.recon.reconstruction_update_run_list();
items = app.recon.ReconstructionRunList.Items;
app.recon.ReconstructionRunList.Value = items{find(contains(items, run_id), 1)};
headless_push('uiconfirm', 'Redo projection');
headless_push('uiconfirm', 'Map only');
app.recon.ReconstructionReprojectButtonPushed();
cdf = fullfile(run_dir, 'outputs', 'reprojection', 'activation_projected.cdf');
cdf_before = fileread(cdf);
[v_ok, v_err, fig] = tab.visualise_artifacts(run_id);
assert(v_ok, v_err);
fig_cleanup = onCleanup(@() delete(fig)); %#ok<NASGU>
ax = findobj(fig, 'Type', 'axes', 'Tag', 'panel_projected');
box = findobj(fig, 'Tag', 'ReconstructionActivationRelative');
low = findobj(fig, 'Tag', 'ReconstructionLowConfidence');
d0 = getappdata(fig, 'reconstruction_activation');
clim0 = ax.CLim;
    function t = caption()
        [~, cav] = tab.viewer_activation_caption(fig, struct('activation_semantics', 'CANONICAL', ...
            'source_path', cdf, 'info', struct()));
        t = strjoin(cav, ' / ');
    end
    function t = bar_label()
        t = char(string(ax.Colorbar.Label.String));
    end

%% E1 (ticked by default)
cap0 = caption();
lab0 = bar_label();
set(box, 'Value', 0);
box.Callback(box, []);
dA = getappdata(fig, 'reconstruction_activation');
climA = ax.CLim;                                     % the range as projected
L = climA(1);
capA = caption();
labA = bar_label();
same_nan = isequal(isnan(dA.values), isnan(d0.values));
shift_ok = same_nan && max(abs(d0.values(~isnan(d0.values)) - (dA.values(~isnan(dA.values)) - L))) < 1e-9;
results = add(results, 'E1 the option is there, ticked; values less the lower limit; colours from 0; label and caption', ...
    isscalar(box) && strcmp(get(box, 'String'), 'Zero at lower limit') && shift_ok && ...
    max(abs(clim0 - (climA - L))) < 1e-9 && abs(clim0(1)) < 1e-12 && ...
    strcmp(lab0, 'activation (ms, 0 = lower limit)') && contains(cap0, '0 = lower limit (') && ...
    contains(cap0, ' ms as projected)'), sprintf('lower limit %.3f ms; CLim %s; "%s"; %s', L, mat2str(clim0, 4), lab0, cap0));

%% E2 (unticked)
results = add(results, 'E2 off: values and range as projected, label from the record, no "0 = lower limit"', ...
    all(isnan(dA.offset) | dA.offset == 0) && strcmp(labA, 'activation (ms from start of averaged window)') && ...
    ~contains(capA, '0 = lower limit'), sprintf('label "%s"; CLim %s', labA, mat2str(climA, 4)));

%% E3
set(box, 'Value', 1);
box.Callback(box, []);
low_ok = true;
if isscalar(low) && strcmp(get(low, 'Enable'), 'on')
    v_before = get(low, 'Value');
    set(low, 'Value', 1 - v_before);
    low.Callback(low, []);
    d2 = getappdata(fig, 'reconstruction_activation');
    st = getappdata(fig, 'reconstruction_confidence');
    st = st(strcmp({st.role}, 'projected'));
    want = st.hidden;
    if 1 - v_before == 1, want = st.all; end
    low_ok = isequaln(d2.values, want - d2.offset) && abs(d2.offset - L) < 1e-9;
    set(low, 'Value', v_before);
    low.Callback(low, []);
end
d3 = getappdata(fig, 'reconstruction_activation');
results = add(results, 'E3 the low-confidence toggle keeps the offset; ticked again: the same values and range', low_ok && ...
    isequaln(d3.values, d0.values) && max(abs(ax.CLim - clim0)) < 1e-9, ...
    sprintf('low-confidence checked: %d', isscalar(low) && strcmp(get(low, 'Enable'), 'on')));

%% E4
results = add(results, 'E4 the saved files do not change', strcmp(fileread(cdf), cdf_before), '');

%% E5
lim_box = findobj(fig, 'Tag', 'ReconstructionActivationLimits');
typed = sprintf('%g %g', round(L + 10), round(L + 60));
tv = str2num(typed); %#ok<ST2NM>
set(lim_box, 'String', typed);
lim_box.Callback(lim_box, []);
d5 = getappdata(fig, 'reconstruction_activation');
cap5 = caption();
ok5 = strcmp(get(lim_box, 'String'), typed) && max(abs(ax.CLim - [0, tv(2) - tv(1)])) < 1e-9 && ...
    abs(d5.offset - tv(1)) < 1e-9 && contains(cap5, sprintf('0 = lower limit (%s ms as projected)', tab.viewer_number(tv(1))));
set(box, 'Value', 0);
box.Callback(box, []);
ok5 = ok5 && strcmp(get(lim_box, 'String'), typed) && max(abs(ax.CLim - tv)) < 1e-9;
results = add(results, 'E5 a typed range moves the zero to its lower end; the box keeps the typed times', ok5, ...
    sprintf('typed "%s": CLim %s', typed, mat2str(ax.CLim, 4)));

%% E6
set(box, 'Value', 1);
box.Callback(box, []);
d6 = getappdata(fig, 'reconstruction_activation');
csv = [tempname '.csv'];
csv_cleanup = onCleanup(@() delete(csv));
tab.viewer_face_csv(fig, csv);
T = readtable(csv, 'VariableNamingRule', 'preserve');
a_ms = T.activation_ms;
s_ms = T.activation_shown_ms;
ok6 = any(isfinite(a_ms)) && isequal(isnan(a_ms), isnan(s_ms)) && ...
    max(abs(s_ms(isfinite(a_ms)) - (a_ms(isfinite(a_ms)) - d6.offset))) < 1e-6;
results = add(results, 'E6 per-face CSV: activation_ms as projected, activation_shown_ms less the lower limit', ok6, ...
    sprintf('offset %.3f ms, %d faces with a value', d6.offset, nnz(isfinite(a_ms))));

%% Summary
n_pass = sum([results.ok]);
for k = 1:numel(results)
    if results(k).ok, tag = 'PASS'; else, tag = 'FAIL'; end
    fprintf('%s %s: %s\n', tag, results(k).id, results(k).detail);
end
fprintf('\nPROBE_ACTIVATION_RELATIVE RESULT: %d passed, %d failed\n', n_pass, numel(results) - n_pass);
if n_pass ~= numel(results)
    error('probe_activation_relative:Failed', '%d check(s) failed.', numel(results) - n_pass);
end
fprintf('PROBE_OK probe_activation_relative %d/0\n', n_pass);
end


function r = add(r, id, ok, detail)
r(end + 1) = struct('id', id, 'ok', logical(ok), 'detail', detail);
end
