function probe_viewer_tabs_align
%% Probe: the viewer's tabs, its source set (3-D processed / cross-check) and Align with 2-D
% Collin Snitchler
% 07.12.2026
% The 3-D processing in the viewer: its tabs, source set popup and Align with 2-D controls.
% The viewer is opened headless on a slim copy of a completed run, with a
% synthetic 3-D processed set written into outputs/reprojection/mesh3d
% (values derived from the run's own projection, so known exactly).
% rabbit_viewer3d and rabbit_mesh3d_stage are stubbed in a temporary
% folder ahead of the real ones (OM_PROBE_REAL_VIEWER3D=1 uses the real
% ones where they are there); the stubs log each call, so the checks here
% are of the hooks, not of the drawing (probe_viewer3d and
% probe_mesh3d_stage test those).
%   T0 pure functions: set file names, the 3-D folder test, vertex normals
%      (one outward sign), face to vertex values
%   T1 two tabs, Maps and "AP and APD<p>"; every panel, control and the
%      header under Maps; the AP tab is built once, on its first selection
%   T2 at 1280 x 800, 1500 x 900, 1920 x 1080: no two controls overlap
%      (ui_control_overlaps), the Align controls are placed and disabled,
%      the status line fits its one line
%   T3 Align on hides the panels and makes the overlays; off restores every
%      Visible and the camera; Save while aligned names the state; closing
%      while aligned turns Align off before the camera is saved
%   T4 the three layers: the selector shows the one shown; a range change
%      while aligned refreshes the overlays; key f flips 2-D (app) <->
%      3-D processed, also after clicking the selector, not in an edit box
%   T5 the source set: 3-D by default; the panels read mesh3d/, the CV is
%      "speed on the surface"; face values are the 3-D ones; the CSV has a
%      set column; the footer names the set; switching keeps the window,
%      the camera and the atria cut; the Results 3-D row; the 3-D CV share,
%      ranges and wording (T5d); the per-View rule on all or some Views,
%      the share in two parts (T5f, T5g)
%   T6 stale: the app's recipe keys differ -> orange note naming the parts
%      in plain words; another recording loaded -> not compared; not made
%      -> popup disabled and the reason
%   T7 screenshots (getframe) to the work folder; timings
%   T8 the stage hook: mesh3d_context fields, the progress handle, the
%      stage note with the step table; a failing stage is a warning
%   T9 a click on a Maps data panel picks the face on the AP tab
% Needs OM_APP_HEADLESS=1, MATLAB_PREFDIR, OM_REDO_DS, OM_REDO_STEM and
% OM_REDO_RUN as probe_viewer_bottom_row; OM_PROBE_SHOTS (optional): the
% folder for the T7 screenshots.
% Usage: matlab -batch "addpath('<repo>/tests'); probe_viewer_tabs_align"
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
assert(~isempty(getenv('MATLAB_PREFDIR')), 'Set MATLAB_PREFDIR to a throw-away folder.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
addpath(fullfile(repo, 'tests', 'helpers'));
results = struct('id', {}, 'ok', {}, 'detail', {});

%% Stubs of rabbit_viewer3d and rabbit_mesh3d_stage
stub_dir = [tempname '_probe_viewer_tabs_align_stubs'];
mkdir(stub_dir);
stub_cleanup = onCleanup(@() remove_dir(stub_dir));
force = ~strcmp(getenv('OM_PROBE_REAL_VIEWER3D'), '1');
stubbed = {};
if force || exist('rabbit_viewer3d', 'file') ~= 2
    write_viewer3d_stub(stub_dir);
    stubbed{end + 1} = 'rabbit_viewer3d';
end
if force || exist('rabbit_mesh3d_stage', 'file') ~= 2
    write_stage_stub(stub_dir);
    stubbed{end + 1} = 'rabbit_mesh3d_stage';
end
addpath(stub_dir);
setappdata(groot, 'stub_viewer3d_log', {});
fprintf('Stubbed: %s\n', strjoin([stubbed, {'(none)'}], ', '));

%% T0 pure functions
f3 = fullfile('run', 'outputs', 'reprojection', 'mesh3d');
fx = fullfile('run', 'outputs', 'reprojection');
names_ok = strcmp(file_of(rabbit_reconstruction_tab.viewer_set_file(f3, 'activation_cdf')), 'activation_3d.cdf') && ...
    strcmp(file_of(rabbit_reconstruction_tab.viewer_set_file(f3, 'cv_confidence')), 'confidence_3d.mat') && ...
    strcmp(file_of(rabbit_reconstruction_tab.viewer_set_file(f3, 'cv_direction')), 'cv_direction_3d.mat') && ...
    strcmp(file_of(rabbit_reconstruction_tab.viewer_set_file(fx, 'activation_cdf')), 'activation_projected.cdf') && ...
    strcmp(file_of(rabbit_reconstruction_tab.viewer_set_file(fx, 'apd_confidence')), 'apd_confidence.mat') && ...
    rabbit_reconstruction_tab.viewer_is_3d(fullfile(f3, 'activation_3d.ply')) && ...
    ~rabbit_reconstruction_tab.viewer_is_3d(fullfile(fx, 'activation_projected.ply')) && ...
    strcmp(file_of(rabbit_reconstruction_tab.viewer_record_folder(fullfile(f3, 'apd_3d.ply'))), 'reprojection');
[sv, sf] = sphere_mesh(20);
N = rabbit_reconstruction_tab.viewer_vertex_normals(sv, sf);
out_ok = median(sum(N .* sv, 2)) > 0.99;
N2 = rabbit_reconstruction_tab.viewer_vertex_normals(sv, sf(:, [1 3 2]));   % the other winding
out_ok = out_ok && median(sum(N2 .* sv, 2)) > 0.99;
fv = (1:size(sf, 1))';
vv = rabbit_reconstruction_tab.viewer_face_to_vertex(sf, fv, true(size(fv)), size(sv, 1));
v1 = mean(fv(any(sf == sf(1, 1), 2)));
ftv_ok = abs(vv(sf(1, 1)) - v1) < 1e-9 && all(isfinite(vv));
results = add(results, 'T0 helpers: set file names, 3-D folder test, outward normals (both windings), face to vertex', ...
    names_ok && out_ok && ftv_ok, sprintf('names %d, normals %d, face to vertex %d', names_ok, out_ok, ftv_ok));

%% T8 the stage hook (no run needed)
t8 = stage_hook_checks();
results = add(results, 'T8 stage hook: context fields, progress handle, note with step table, failure is a warning', ...
    t8.ok, t8.detail);

%% The run
stem = getenv('OM_REDO_STEM');
run_id = getenv('OM_REDO_RUN');
src = getenv('OM_REDO_DS');
if isempty(src) || isempty(stem) || isempty(run_id) || ...
        ~isfolder(fullfile(src, [stem '.matom'], 'reconstruction', 'runs', run_id))
    fprintf('SKIP probe_viewer_tabs_align T1-T7: set OM_REDO_DS, OM_REDO_STEM and OM_REDO_RUN.\n');
    summary(results);
    return;
end
root = [tempname '_probe_viewer_tabs_align'];
copy_cleanup = onCleanup(@() remove_dir(root));
t_copy = tic;
slim_copy(fullfile(src, [stem '.matom']), fullfile(root, [stem '.matom']));
fprintf('Slim copy in %.1f s\n', toc(t_copy));
run_dir = fullfile(root, [stem '.matom'], 'reconstruction', 'runs', run_id);
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);
tab = rabbit_reconstruction_tab();
[ok, err] = tab.load_state(root, stem);
assert(ok, err);

%% T6b not made: the cross-check, the popup disabled, the reason
[v_ok, v_err, fig] = tab.visualise_artifacts(run_id);
assert(v_ok, v_err);
pop = findobj(fig, 'Tag', 'ReconstructionSourceSet');
st = findobj(fig, 'Tag', 'ReconstructionAlignStatus');
panels = getappdata(fig, 'reconstruction_viewer_panels');
pa = panels(strcmp({panels.role_id}, 'projected'));
note0 = get(st, 'String');
t6b = isscalar(pop) && strcmp(get(pop, 'Enable'), 'off') && contains(note0, '3-D maps: not made') && ...
    isequal(get(st, 'ForegroundColor'), [0.75 0.3 0]) && strcmp(getappdata(fig, 'reconstruction_source_set'), 'cross') && ...
    strcmp(get(findobj(fig, 'Tag', 'ReconstructionAlign'), 'Enable'), 'off');
results = add(results, 'T6b no 3-D set: cross-check shown, popup and Align disabled, orange reason', t6b, note0);
mesh = struct('pts', double(pa.info.pts), 'faces', double(pa.info.faces));
act_x = read_cdf(fullfile(run_dir, 'outputs', 'reprojection', 'activation_projected.cdf'));
delete(fig);

%% The synthetic 3-D set
m3 = write_mesh3d(run_dir, mesh, act_x);
setappdata(groot, 'stub_mesh_pts', mesh.pts);

%% T1 tabs
setappdata(groot, 'stub_viewer3d_log', {});
[v_ok, v_err, fig] = tab.visualise_artifacts(run_id);
assert(v_ok, v_err);
tg = findobj(fig, 'Type', 'uitabgroup', 'Tag', 'ReconstructionViewerTabs');
tabs = tg.Children;
titles = arrayfun(@(t) char(t.Title), tabs, 'UniformOutput', false)';
maps = findobj(fig, 'Tag', 'ReconstructionMapsTab');
sig = findobj(fig, 'Tag', 'ReconstructionSignalsTab');
ctrls = findall(fig, 'Type', 'uicontrol');
under_maps = arrayfun(@(h) isequal(ancestor(h, 'uitab'), maps), ctrls);
axs = findobj(fig, 'Type', 'axes', '-regexp', 'Tag', '^panel_');
ax_maps = arrayfun(@(h) isequal(ancestor(h, 'uitab'), maps), axs);
hdr = findall(fig, 'Tag', 'ReconstructionHeader');
hdr_maps = ~isempty(hdr) && isequal(ancestor(hdr(1), 'uitab'), maps);
before = n_calls('signals_tab');
select_tab(tg, sig);
select_tab(tg, maps);
select_tab(tg, sig);
built_once = n_calls('signals_tab') - before == 1;
select_tab(tg, maps);
t1 = numel(tabs) == 2 && any(strcmp(titles, 'Maps')) && any(startsWith(titles, 'AP and APD')) && ...
    all(under_maps) && numel(axs) == 8 && all(ax_maps) && hdr_maps && built_once;
results = add(results, 'T1 tabs Maps | AP and APD<p>; panels, controls, header under Maps; AP tab built once', t1, ...
    sprintf('tabs %s; %d of %d controls and %d of %d panels under Maps; header %d; AP tab builds %d', ...
    strjoin(titles, ' | '), nnz(under_maps), numel(ctrls), nnz(ax_maps), numel(axs), hdr_maps, ...
    n_calls('signals_tab') - before));

%% T5 the source set
pop = findobj(fig, 'Tag', 'ReconstructionSourceSet');
st = findobj(fig, 'Tag', 'ReconstructionAlignStatus');
panels = getappdata(fig, 'reconstruction_viewer_panels');
pa = panels(strcmp({panels.role_id}, 'projected'));
pc = panels(strcmp({panels.role_id}, 'cv'));
fd = getappdata(fig, 'reconstruction_face_data');
ax_cv = findobj(fig, 'Tag', 'panel_cv');
cv_title = char(get(get(ax_cv, 'Title'), 'String'));
cv_bar = char(string(ax_cv.Colorbar.Label.String));
vals_ok = isfield(fd, 'projected') && numel(fd.projected.values) == numel(m3.act) && ...
    max(abs(fd.projected.values(m3.assigned) - m3.act(m3.assigned))) < 1e-3;
csv = [tempname '_faces.csv'];
tab.viewer_face_csv(fig, csv);
csv_txt = fileread(csv);
delete(csv);
csv_lines = splitlines(strtrim(csv_txt));
csv_ok = startsWith(csv_lines{1}, 'face,set,activation_ms_3d') && contains(csv_lines{2}, '3-D processed');
foot = as_text(tab.viewer_export_footer(fig, ''));
keep3 = getappdata(fig, 'reconstruction_cut_keep');
cam0 = get(axs(1), 'CameraPosition');
results_row = tab.results_mesh3d_text(run_dir);
t5a = strcmp(getappdata(fig, 'reconstruction_source_set'), '3d') && strcmp(get(pop, 'Enable'), 'on') && ...
    get(pop, 'Value') == 1 && contains(get(st, 'String'), 'Showing: 3-D processed (on the heart''s surface)') && ...
    rabbit_reconstruction_tab.viewer_is_3d(pa.source_path) && rabbit_reconstruction_tab.viewer_is_3d(pc.source_path) && ...
    strcmp(cv_title, 'CV: speed on the surface') && strcmp(cv_bar, 'speed on the surface (m/s)') && vals_ok && ...
    csv_ok && contains(foot, '3-D processed') && startsWith(results_row, '3-D processed (on the heart''s surface)');
results = add(results, ['T5a 3-D set by default: panels from mesh3d, CV "speed on the surface", 3-D face values, ' ...
    'CSV set column, footer and Results row name it'], t5a, sprintf(['popup %s/%d; title "%s"; bar "%s"; ' ...
    'values %d; CSV "%s"; Results "%s"'], get(pop, 'Enable'), get(pop, 'Value'), cv_title, cv_bar, vals_ok, ...
    csv_lines{1}(1:min(end, 60)), results_row));

%% T5d the 3-D wording, ranges, Results row and View medians
% No View's IQR is below its limit, so the bar is not "apparent" (T5a).
% 11.5 % of the area is flagged face by face; the short caption's tag is
% "WARN 12 % apparent speed", with the why in (i), so it fits one line
cap_cv = as_text(get(ax_cv.Subtitle, 'String'));
lim_cv = clim(ax_cv);
ax_apd = findobj(fig, 'Tag', 'panel_apd_map');
lim_apd = clim(ax_apd);
det_cv = as_text(tab.viewer_detail_lines(fig, 'cv'));
det_act = as_text(tab.viewer_detail_lines(fig, 'projected'));
det_apd = as_text(tab.viewer_detail_lines(fig, 'apd_map'));
tip_act = get(findobj(fig, 'Tag', 'ReconstructionPanelInfo_projected'), 'TooltipString');
vm = tab.viewer_cv_view_medians(fig, pc, fd.cv, true(numel(fd.cv.values), 1));
t5d = struct();
t5d.share = contains(cap_cv, 'WARN 12 % apparent speed');
[~, cav_cv] = tab.viewer_cv_caption(fig, pc);
% The auto range is the 2-D rule, 0 to the 99th percentile, without the
% faces nearly at once by the spread test (half the flagged ones here);
% the rest, flagged by speed alone at 9 m/s, stay in, so it passes
% 1.5 m/s; the caption names the rule
rf_cv = getappdata(fig, 'reconstruction_range_full');   % the caption's full range line
shown_cv = tab.viewer_faces_shown(fig, fd.cv) & isfinite(fd.cv.values(:)) & fd.cv.values(:) > 0;
want_cv = [0, prctile(double(fd.cv.values(shown_cv & ~m3.spread)), 99)];
t5d.cv_auto = max(abs(lim_cv(:)' - want_cv)) < 1e-6 && lim_cv(2) > 1.5 && ...
    ~any(contains(cav_cv, 'not flagged nearly at once')) && ...
    contains(rf_cv.cv, 'auto: 0 to the 99th percentile of the faces not nearly at once, as 2-D');
t5d.apd_app = max(abs(lim_apd - [150 160])) < 1e-9;
t5d.words = contains(det_cv, 'Bayly fit in each face''s tangent plane') && ...
    contains(det_cv, 'Arrows: CV direction in each face''s tangent plane') && ...
    contains(det_act, 'raw frames projected, then the 2-D steps redone on the surface') && ...
    contains(det_apd, 'raw frames projected') && contains(tip_act, 'Steps:') && contains(tip_act, 'surface Gaussian');
t5d.results = contains(results_row, 'speed on the surface median') && contains(results_row, 'r = 0.999') && ...
    ~contains(results_row, '..') && contains(results_row, 'faces with 2-D data, rim left out') && ...
    contains(results_row, 'faces with a speed') && ~contains(results_row, 'apparent') && ...
    contains(results_row, sprintf('speed on the surface median %.2f m/s', median(m3.cv(isfinite(m3.cv) & m3.cv > 0)))) && ...
    ~contains(results_row, 'left out;');
% The (i) of the 3-D panels opens with the 3-D wording; the CV (i) names
% the medians' bases and says the speed is fitted in 3-D
tip_cv = get(findobj(fig, 'Tag', 'ReconstructionPanelInfo_cv'), 'TooltipString');
tip_apd = get(findobj(fig, 'Tag', 'ReconstructionPanelInfo_apd_map'), 'TooltipString');
first = @(t) regexprep(char(t), '\n.*', '');
val_cv = tab.viewer_value_tip(fig, 'cv');
t5d.info_first = ~contains(first(tip_act), 'projected') && ~contains(first(tip_cv), 'projected') && ...
    ~contains(first(tip_apd), 'projected') && contains(first(tip_act), '3-D processed');
t5d.cv_tip = ~contains(val_cv, 'from the 2-D CV maps') && contains(val_cv, 'fitted on the 3-D activation') && ...
    contains(val_cv, 'the Results row)') && ~contains(val_cv, 'not flagged');
% No median without the flagged faces (it would be capped at 1.5 m/s)
t5d.cv_median = ~any(contains(cav_cv, 'without them')) && ...
    contains(det_cv, '0 to the 99th percentile of the faces not nearly at once, as 2-D');
t5d.view_medians = startsWith(vm, 'V');
f5d = fieldnames(t5d);
results = add(results, ['T5d 3-D CV share in the short caption, auto range 0-p99 without the faces nearly at once, APD range from ' ...
    'the 3-D record, 3-D wording and step table, Results medians, View medians'], all(cell2mat(struct2cell(t5d))), ...
    sprintf('%s; CV caption "%s"; CV range %s; APD range %s; Results "%s"; View medians "%s"', ...
    strjoin([f5d(~cell2mat(struct2cell(t5d)))', {'-'}], ','), cap_cv, mat2str(lim_cv, 3), mat2str(lim_apd, 4), results_row, vm));

%% T9 a click on a Maps data panel picks the face for the AP tab
hooked = {};
for r = {'projected', 'apd_map', 'cv'}
    hp_r = findobj(findobj(fig, 'Tag', ['panel_' r{1}]), 'Type', 'patch', '-not', 'Tag', 'viewer_inside');
    if ~isempty(hp_r) && ~isempty(get(hp_r(1), 'ButtonDownFcn')), hooked{end + 1} = r{1}; end %#ok<AGROW>
end
f0 = find(m3.assigned, 1);
setappdata(groot, 'stub_pick_face', f0);
setappdata(groot, 'stub_viewer3d_log', {});
hp = findobj(findobj(fig, 'Tag', 'panel_cv'), 'Type', 'patch', '-not', 'Tag', 'viewer_inside');
fb = get(hp(1), 'ButtonDownFcn');
fb(hp(1), []);
st9 = get(findobj(fig, 'Tag', 'ReconstructionAlignStatus'), 'String');
t9 = numel(hooked) == 3 && any(strcmp(stub_log(), sprintf('signals_pick:%d', f0))) && ...
    contains(st9, sprintf('Face %d picked', f0));
results = add(results, 'T9 click on a Maps data panel: face picked on the AP tab (signals_pick), status says so', t9, ...
    sprintf('hooked: %s; log %s; status "%s"', strjoin(hooked, ','), strjoin(stub_log(), ','), st9));
% Rim and inside on every mesh and map panel
n_rim = numel(findall(fig, 'Tag', 'viewer_cut_rim'));
n_in = numel(findall(fig, 'Tag', 'viewer_inside'));
one_patch = true;
for r = {'projected', 'apd_map', 'cv'}
    one_patch = one_patch && isscalar(findobj(findobj(fig, 'Tag', ['panel_' r{1}]), 'Type', 'patch'));
end
% The mesh and map panels this run has; a panel with no surface drawn
% (the video panel: no video in the synthetic set) has no rim
n_mesh = 0;
no_rim = {};
for r = {'rebuilt', 'projected', 'video', 'apd_map', 'cv'}
    ax_r = findobj(fig, 'Type', 'axes', 'Tag', ['panel_' r{1}]);
    if isempty(ax_r) || isempty(findobj(ax_r, 'Type', 'patch')), continue; end
    n_mesh = n_mesh + 1;
    if isempty(findall(ax_r, 'Tag', 'viewer_cut_rim')), no_rim{end + 1} = r{1}; end %#ok<AGROW>
end
results = add(results, 'T5b cut style on every mesh and map panel; findobj still sees one patch per map panel', ...
    n_mesh >= 4 && n_rim == n_mesh && n_in == n_mesh && one_patch, ...
    sprintf('%d panels, %d rims, %d insides, one patch %d; without a rim: %s', n_mesh, n_rim, n_in, one_patch, ...
    strjoin([no_rim, {'-'}], ', ')));
% Switch to the cross-check: same window, camera, cut
set(axs(1), 'CameraPosition', cam0 * 1.1);
cam1 = get(axs(1), 'CameraPosition');
set(pop, 'Value', 2);
feval(get(pop, 'Callback'), pop, []);
panels = getappdata(fig, 'reconstruction_viewer_panels');
pa = panels(strcmp({panels.role_id}, 'projected'));
axs2 = findobj(fig, 'Type', 'axes', 'Tag', 'panel_projected');
st = findobj(fig, 'Tag', 'ReconstructionAlignStatus');
t5c = isgraphics(fig) && strcmp(getappdata(fig, 'reconstruction_source_set'), 'cross') && ...
    ~rabbit_reconstruction_tab.viewer_is_3d(pa.source_path) && ...
    max(abs(get(axs2, 'CameraPosition') - cam1)) < 1e-6 * max(1, norm(cam1)) && ...
    isequal(getappdata(fig, 'reconstruction_cut_keep'), keep3) && ...
    strcmp(get(st, 'String'), 'Showing: 2-D projected (cross-check)') && ...
    contains(as_text(tab.viewer_export_footer(fig, '')), '2-D projected (cross-check)');
results = add(results, 'T5c switch to the cross-check: same window, camera kept, same atria cut, note and footer', ...
    t5c, sprintf('set %s; panel %s', getappdata(fig, 'reconstruction_source_set'), pa.source_display));
pop = findobj(fig, 'Tag', 'ReconstructionSourceSet');
set(pop, 'Value', 1);
feval(get(pop, 'Callback'), pop, []);

%% T2 layout at three sizes
why = {};
for sz = [1280 800; 1500 900; 1920 1080]'
    fig = viewer_at_size(tab, fig, sz');
    rep = ui_control_overlaps(findobj(fig, 'Tag', 'ReconstructionMapsTab'), 1);
    for k = 1:numel(rep)
        why{end + 1} = sprintf('%dx%d %s [%s] / %s [%s]', sz(1), sz(2), rep(k).a, num2str(round(rep(k).rect_a)), ...
            rep(k).b, num2str(round(rep(k).rect_b))); %#ok<AGROW>
    end
    fp = getpixelposition(fig);
    for tag = {'ReconstructionAlign', 'ReconstructionAlignView', 'ReconstructionAlignLayer2d', ...
            'ReconstructionAlignLayerCross', 'ReconstructionAlignLayer3d', 'ReconstructionAlignOnly2d', ...
            'ReconstructionSourceSet', 'ReconstructionAlignStatus'}
        h = findobj(fig, 'Tag', tag{1});
        p = get(h, 'Position');
        if ~isscalar(h) || p(3) < 8 || p(1) < 0 || p(1) + p(3) > fp(3) + 1 || p(2) + p(4) > fp(4)
            why{end + 1} = sprintf('%dx%d %s not placed [%s] in [%s]', sz(1), sz(2), tag{1}, ...
                num2str(round(p)), num2str(round(fp))); %#ok<AGROW>
        end
    end
    % the status line, with a long text, fits its one line (the tooltip has it all)
    sh = findobj(fig, 'Tag', 'ReconstructionAlignStatus');
    long = repmat('The 2-D steps have changed since these 3-D maps were made. ', 1, 4);
    tab.viewer_align_status(fig, long);
    ext = get(sh, 'Extent');
    ps = get(sh, 'Position');
    if ext(3) > ps(3) || ~strcmp(get(sh, 'TooltipString'), long)
        why{end + 1} = sprintf('%dx%d status line %d px wide in %d px', sz(1), sz(2), round(ext(3)), round(ps(3))); %#ok<AGROW>
    end
    off = get(findobj(fig, 'Tag', 'ReconstructionAlignLayer3d'), 'Enable');
    if ~strcmp(off, 'off'), why{end + 1} = 'layer buttons enabled while Align is off'; end %#ok<AGROW>
end
results = add(results, ['T2 1280x800, 1500x900, 1920x1080: no overlaps; Align controls placed and disabled while off; ' ...
    'status line fits one line'], ...
    isempty(why), strjoin([why, {sprintf('%d problems', numel(why))}], '; '));
fig = viewer_at_size(tab, fig, [1500 900]);

%% T3 Align on / off
ax_all = findobj(fig, 'Type', 'axes', '-regexp', 'Tag', '^panel_');
kids = findall(ax_all);
vis0 = get(kids, 'Visible');
cam0 = get(ax_all(1), 'CameraPosition');
al = findobj(fig, 'Tag', 'ReconstructionAlign');
t_on = tic;
set(al, 'Value', 1);
feval(get(al, 'Callback'), al, []);
t_on = toc(t_on);
aligned = tab.viewer_aligned(fig);
n_over = numel(findall(fig, 'Tag', 'viewer3d_overlay'));
data_hidden = all(strcmp(get(findobj(fig, 'Tag', 'panel_projected'), 'Visible'), 'off'));
arrows_off = strcmp(get(findobj(fig, 'Tag', 'ReconstructionViewerRotate'), 'Enable'), 'off');
foot_al = as_text(tab.viewer_export_footer(fig, ''));
set(al, 'Value', 0);
feval(get(al, 'Callback'), al, []);
vis1 = get(kids, 'Visible');
t3a = aligned && n_over >= 4 && data_hidden && arrows_off && contains(foot_al, 'aligned with All Views, showing') && ...
    ~tab.viewer_aligned(fig) && isequal(vis0, vis1) && isempty(findall(fig, 'Tag', 'viewer3d_overlay')) && ...
    isequal(get(ax_all(1), 'CameraPosition'), cam0) && ...
    strcmp(get(findobj(fig, 'Tag', 'ReconstructionViewerRotate'), 'Enable'), 'on');
results = add(results, 'T3a Align on: overlays, panels hidden, Rotate off, footer names the state; off restores all', ...
    t3a, sprintf('overlays %d; hidden %d; footer "%s"', n_over, data_hidden, last_part(foot_al)));

%% T3c a relayout while aligned (the panels move) and the legend while aligned
leg = findobj(fig, 'Tag', 'ReconstructionCutLegend');
leg0 = get(leg, 'String');
set(al, 'Value', 1);
feval(get(al, 'Callback'), al, []);
bx = findobj(fig, 'Tag', 'ReconstructionAlignLayerCross');
feval(get(bx, 'Callback'), bx, []);
leg_al = get(leg, 'String');
ap = findobj(fig, 'Type', 'axes', 'Tag', 'panel_projected');
p_panel = get(ap, 'Position');
set(ap, 'Position', p_panel .* [1 1 0.8 0.8]);   % as a resize leaves it: the panel has moved
setappdata(groot, 'stub_viewer3d_log', {});
tab.viewer_layout(fig, true);
lg3 = stub_log();
ov = findall(fig, 'Tag', 'viewer3d_overlay');
pp = get(findobj(fig, 'Type', 'axes', '-regexp', 'Tag', '^panel_'), 'Position');
pp = vertcat(pp{:});
on_panels = numel(ov) >= 4 && all(arrayfun(@(o) any(all(abs(pp - o.Position) < 1e-9, 2)), ov));
t3c = tab.viewer_aligned(fig) && any(strcmp(lg3, 'align_off')) && any(strcmp(lg3, 'align_on')) && on_panels && ...
    strcmp(getappdata(fig, 'reconstruction_align_layer'), 'cross') && ...
    startsWith(leg_al, 'Aligned with 2-D') && ~strcmp(leg_al, leg0);
set(al, 'Value', 0);
feval(get(al, 'Callback'), al, []);
t3c = t3c && strcmp(get(leg, 'String'), leg0) && isempty(findall(fig, 'Tag', 'viewer3d_overlay'));
results = add(results, ['T3c relayout while aligned: Align off, panels placed, Align on with the same layer, ' ...
    'overlays on the new panels; legend says what grey means while aligned, restored after'], t3c, ...
    sprintf('log %s; overlays on panels %d; layer %s; legend "%s", after "%s"', strjoin(lg3, ','), on_panels, ...
    getappdata(fig, 'reconstruction_align_layer'), leg_al, get(leg, 'String')));

%% T4 layers, refresh, key f
set(al, 'Value', 1);
feval(get(al, 'Callback'), al, []);
b2 = findobj(fig, 'Tag', 'ReconstructionAlignLayer2d');
b3 = findobj(fig, 'Tag', 'ReconstructionAlignLayer3d');
bx = findobj(fig, 'Tag', 'ReconstructionAlignLayerCross');
start_3d = get(b3, 'Value') == 1 && get(b2, 'Value') == 0 && get(bx, 'Value') == 0;
feval(get(bx, 'Callback'), bx, []);
cross_ok = get(bx, 'Value') == 1 && get(b3, 'Value') == 0 && strcmp(getappdata(fig, 'stub_layer'), 'cross');
r0 = n_calls('align_refresh');
lim_box = findobj(fig, 'Tag', 'ReconstructionActivationLimits');
if isempty(lim_box)
    tab.viewer_set_limits(fig, 'activation', '0 40');
else
    set(lim_box(1), 'String', '0 40');
    feval(get(lim_box(1), 'Callback'), lim_box(1), []);
end
refreshed = n_calls('align_refresh') > r0;
set(fig, 'CurrentObject', b2);
feval(get(b2, 'Callback'), b2, []);
kp = get(fig, 'WindowKeyPressFcn');
t_flip = tic;
kp(fig, struct('Key', 'f'));
t_flip = toc(t_flip);
f1 = getappdata(fig, 'reconstruction_align_layer');
kp(fig, struct('Key', 'f'));
f2 = getappdata(fig, 'reconstruction_align_layer');
edit = findobj(fig, 'Style', 'edit');
set(fig, 'CurrentObject', edit(1));
kp(fig, struct('Key', 'f'));
f3_ = getappdata(fig, 'reconstruction_align_layer');
pv = findobj(fig, 'Tag', 'ReconstructionAlignView');
set(pv, 'Value', 3);   % View2
feval(get(pv, 'Callback'), pv, []);
o2 = findobj(fig, 'Tag', 'ReconstructionAlignOnly2d');
set(o2, 'Value', 0);
feval(get(o2, 'Callback'), o2, []);
opts_ok = any(strcmp(stub_log(), 'align_options:view=2')) && any(strcmp(stub_log(), 'align_options:only_2d=0')) && ...
    contains(get(findobj(fig, 'Tag', 'ReconstructionAlignStatus'), 'String'), 'View2');
n_reset = n_calls('align_reset');
rb = findobj(fig, 'Tag', 'ReconstructionViewerReset');
feval(get(rb, 'Callback'), rb, []);
opts_ok = opts_ok && n_calls('align_reset') == n_reset + 1;
set(pv, 'Value', 1);
feval(get(pv, 'Callback'), pv, []);
set(o2, 'Value', 1);
feval(get(o2, 'Callback'), o2, []);
t4 = start_3d && cross_ok && refreshed && strcmp(f1, '3d') && strcmp(f2, '2d') && strcmp(f3_, '2d') && ...
    get(b2, 'Value') == 1 && opts_ok;
results = add(results, ['T4 layers: starts on 3-D, selector shows the one shown; range change refreshes; f flips ' ...
    '2-D <-> 3-D after a click on the selector, not in an edit box'], t4, ...
    sprintf('start %d, cross %d, refresh %d, f: %s -> %s, in edit box %s; View/only-2-D/Reset to F %d', ...
    start_3d, cross_ok, refreshed, f1, f2, f3_, opts_ok));

%% T7 screenshots and timings (the window was drawn again by the switches)
tg = findobj(fig, 'Type', 'uitabgroup', 'Tag', 'ReconstructionViewerTabs');
maps = findobj(fig, 'Tag', 'ReconstructionMapsTab');
sig = findobj(fig, 'Tag', 'ReconstructionSignalsTab');
shots = getenv('OM_PROBE_SHOTS');
if isempty(shots), shots = tempdir; end
if ~isfolder(shots), mkdir(shots); end
fr = getframe(fig);
imwrite(fr.cdata, fullfile(shots, 'viewer_aligned_2d.png'));
kp(fig, struct('Key', 'f'));
fr = getframe(fig);
imwrite(fr.cdata, fullfile(shots, 'viewer_aligned_3d.png'));
set(al, 'Value', 0);
feval(get(al, 'Callback'), al, []);
fr = getframe(fig);
imwrite(fr.cdata, fullfile(shots, 'viewer_maps_3d.png'));
select_tab(tg, sig);
fr = getframe(fig);
imwrite(fr.cdata, fullfile(shots, 'viewer_ap_tab.png'));
select_tab(tg, maps);
results = add(results, 'T7 screenshots written; flip < 50 ms, Align on < 2 s (hooks only, stubs)', ...
    t_flip < 0.05 && t_on < 2, sprintf('flip %.1f ms, Align on %.2f s; %s', 1000 * t_flip, t_on, shots));

%% T3b closing while aligned turns Align off before the camera is saved
set(al, 'Value', 1);
feval(get(al, 'Callback'), al, []);
setappdata(groot, 'stub_viewer3d_log', {});
tab.close_visualisation(fig);
lg = getappdata(groot, 'stub_viewer3d_log');
results = add(results, 'T3b close while aligned: Align off first, window closed', ...
    any(strcmp(lg, 'align_off')) && ~isgraphics(fig), strjoin(lg, ', '));

%% T6 stale: the app's keys differ
[c_ok, c_err, vis] = tab.resolve_visualisation_context(run_id);
assert(c_ok, c_err);
vis.om_keys = m3.keys;
vis.om_keys.activation = 'ffff';
vis.om_keys.cv = 'eeee';
[v_ok, v_err, fig] = tab.visualise_artifacts(vis);
assert(v_ok, v_err);
st = findobj(fig, 'Tag', 'ReconstructionAlignStatus');
txt = get(st, 'String');
tip6 = get(st, 'TooltipString');
t6 = contains(txt, 'The 2-D steps have changed since these 3-D maps were made') && ...
    contains(tip6, '(activation map, CV)') && isequal(get(st, 'ForegroundColor'), [0.75 0.3 0]);
delete(fig);
% Another recording loaded in the app: not compared, said plainly
[~, p_name] = tab.report_projected(run_dir, tab.viewer_json(fullfile(run_dir, 'manifest.json')));
t6c = true;
t6c_txt = 'n/a: the run does not record its recording';
if ~isempty(p_name)
    vis.om_loaded = struct('name', 'another_recording.fits', 'path', '', 'rhythm', []);
    [~, ~, fig] = tab.visualise_artifacts(vis);
    st = findobj(fig, 'Tag', 'ReconstructionAlignStatus');
    t6c_txt = get(st, 'TooltipString');
    % A caution (orange), which a face pick does not replace
    hp = findobj(findobj(fig, 'Tag', 'panel_cv'), 'Type', 'patch', '-not', 'Tag', 'viewer_inside');
    fb = get(hp(1), 'ButtonDownFcn');
    fb(hp(1), []);
    t6c = contains(t6c_txt, 'not this run''s') && ~contains(t6c_txt, 'have changed') && ...
        isequal(get(st, 'ForegroundColor'), [0.75 0.3 0]) && contains(get(st, 'TooltipString'), 'not this run''s');
    delete(fig);
    vis = rmfield(vis, 'om_loaded');
end
vis.om_keys = m3.keys;
[~, ~, fig] = tab.visualise_artifacts(vis);
txt2 = get(findobj(fig, 'Tag', 'ReconstructionAlignStatus'), 'String');
t6 = t6 && startsWith(txt2, 'Showing: 3-D processed');
delete(fig);
results = add(results, ['T6 stale: differing keys in plain words in an orange note; equal keys: plain note; ' ...
    'another recording loaded: not compared'], t6 && t6c, sprintf('%s | %s | %s', txt, tip6, t6c_txt));

%% T5f a 3-D per-View record below its limits (the sinus numbers) gives the apparent bar
mj = fullfile(run_dir, 'outputs', 'reprojection', 'mesh3d', 'mesh3d_manifest.json');
man_txt = fileread(mj);
man = jsondecode(man_txt);
man.activation_spread.iqr_ms = [3.19; 3.68; 2.21; 3.19];
man.activation_spread.warn_below_ms = [7.89; 8.42; 6.78; 7.47];
man.activation_spread.share_area_pct = 37.3;
fid = fopen(mj, 'w');
fwrite(fid, jsonencode(man, 'PrettyPrint', true));
fclose(fid);
[~, ~, fig] = tab.visualise_artifacts(vis);
ax_cv = findobj(fig, 'Tag', 'panel_cv');
bar5f = char(string(ax_cv.Colorbar.Label.String));
title5f = char(get(get(ax_cv, 'Title'), 'String'));
cap5f = as_text(get(ax_cv.Subtitle, 'String'));
sub5f = cellstr(string(get(ax_cv.Subtitle, 'String')));
cut5f = sub5f(startsWith(sub5f, 'WARN') & endsWith(sub5f, char(8230)));   % a WARN tag cut short
row5f = tab.results_mesh3d_text(run_dir);
delete(fig);
fid = fopen(mj, 'w');
fwrite(fid, man_txt);
fclose(fid);
t5f = strcmp(bar5f, 'apparent speed on the surface (m/s), not CV') && strcmp(title5f, 'Apparent speed on the surface') && ...
    contains(cap5f, 'apparent') && contains(row5f, 'apparent speed on the surface') && ...
    contains(cap5f, 'WARN apparent, not CV') && isempty(cut5f);
results = add(results, ['T5f 3-D per-View rule fires (every View below its limit): apparent bar, no "CV:" title, ' ...
    '"apparent" in the live caption and Results'], t5f, sprintf('bar "%s"; title "%s"; caption "%s"; Results "%s"', ...
    bar5f, title5f, cap5f, row5f));

%% T5g the per-View rule on some Views only (the paced numbers) names them; the share in two parts
% View3 and View4 fire and hold 40 % of the Views' area: the bar and
% Results name them, the title keeps "CV", Results does not say "not CV";
% the share line splits the spread test from the speed above 1.5 m/s.
% Then View1 and View2 fire (60 % of the area): the whole panel apparent.
man = jsondecode(man_txt);
man.activation_spread.iqr_ms = [10.05; 12.99; 5.88; 6.37];
man.activation_spread.warn_below_ms = [8.31; 8.41; 6.84; 6.93];
man.activation_spread.area_mm2 = [621.1; 636.1; 421.6; 432.4];
man.activation_spread.share_area_pct = 22.5;
man.activation_spread.n_faces_tested = 54000;
man.activation_spread.n_flagged_spread = 10124;
man.activation_spread.n_flagged_speed = 11048;
fid = fopen(mj, 'w');
fwrite(fid, jsonencode(man, 'PrettyPrint', true));
fclose(fid);
[~, ~, fig] = tab.visualise_artifacts(vis);
ax_cv = findobj(fig, 'Tag', 'panel_cv');
bar5g = char(string(ax_cv.Colorbar.Label.String));
title5g = char(get(get(ax_cv, 'Title'), 'String'));
cap5g = as_text(get(ax_cv.Subtitle, 'String'));
sub5g = cellstr(string(get(ax_cv.Subtitle, 'String')));
pc5g = getappdata(fig, 'reconstruction_viewer_panels');
pc5g = pc5g(strcmp({pc5g.role_id}, 'cv'));
[~, cav5g] = tab.viewer_cv_caption(fig, pc5g(1));
row5g = tab.results_mesh3d_text(run_dir);
cv3 = fullfile(fileparts(mj), 'cv_3d.ply');
scope_some = rabbit_reconstruction_tab.cv_simultaneous_scope(cv3);
delete(fig);
man.activation_spread.iqr_ms = [5.0; 6.0; 12.0; 12.0];
fid = fopen(mj, 'w');
fwrite(fid, jsonencode(man, 'PrettyPrint', true));
fclose(fid);
[scope_area, who_area] = rabbit_reconstruction_tab.cv_simultaneous_scope(cv3);
fid = fopen(mj, 'w');
fwrite(fid, man_txt);
fclose(fid);
t5g = struct();
t5g.bar = strcmp(bar5g, 'speed on the surface (m/s); apparent in View3, View4');
t5g.title = strcmp(title5g, 'CV: speed on the surface');
tags5g = cellfun(@rabbit_reconstruction_tab.warning_tag, cav5g, 'UniformOutput', false);
t5g.tag = contains(cap5g, 'WARN apparent in View3, View4') && ...
    any(strcmp(tags5g, 'WARN apparent in View3, View4')) && ...
    any(strcmp(tags5g, 'WARN 22 % apparent speed') | strcmp(tags5g, 'WARN 23 % apparent speed'));
t5g.fit = ~any(startsWith(sub5g, 'WARN') & endsWith(sub5g, char(8230)));   % no WARN tag cut short
t5g.split = any(contains(cav5g, '18.7 % of the faces activate nearly at once')) && ...
    any(contains(cav5g, '20.5 % have a fitted speed above 1.5 m/s'));
t5g.results = contains(row5g, 'apparent in View3, View4') && ~contains(row5g, 'not CV') && ...
    contains(row5g, 'speed on the surface median');
t5g.scope = strcmp(scope_some, 'some') && strcmp(scope_area, 'all') && strcmp(who_area, 'View1, View2');
f5g = fieldnames(t5g);
results = add(results, ['T5g 3-D per-View rule on View3, View4 only: bar and Results name them, title keeps CV; ' ...
    'share split (spread / speed > 1.5 m/s); Views with most of the area: whole panel apparent'], ...
    all(cell2mat(struct2cell(t5g))), sprintf('%s; bar "%s"; title "%s"; caption "%s"; Results "%s"; scopes %s/%s', ...
    strjoin([f5g(~cell2mat(struct2cell(t5g)))', {'-'}], ','), bar5g, title5g, cap5g, row5g, scope_some, scope_area));

summary(results);
end


function t = stage_hook_checks()
% mesh3d_context and reprojection_mesh3d with a stub or the real stage
t = struct('ok', false, 'detail', '');
tab = rabbit_reconstruction_tab();
r = struct('min_edge_edge', 0.55, 'shifts', zeros(4, 2), 'view_flips', {{'none', 'none', 'lr', 'ud'}}, ...
    'flip_rows', true(1, 4), 'unit_scale', 1);
calls = 0;
    function go = prog(frac, msg) %#ok<INUSD>
        calls = calls + 1;
        go = true;
    end
opts = struct('om_recipe', struct('schema', 'om_recipe.v2'), 'om_results_2d', struct('canvas_hw', [10 20]), ...
    'om_raw', zeros(2, 2, 3), 'progress_3d', @prog);
ctx = tab.mesh3d_context('RUN', fullfile('RUN', 'outputs', 'reprojection'), 'roi.json', 'mesh.ply', r, opts, true);
need = {'run_dir', 'proj_dir', 'roi_json', 'mesh_file', 'r', 'p', 'recipe', 'results_2d', 'raw', 'make_video', ...
    'progress', 'display_limits'};
fields_ok = all(isfield(ctx, need)) && ctx.make_video && isequal(size(ctx.raw), [2 2 3]) && ...
    isequal(ctx.p.MinEdgeEdge, 0.55) && strcmp(ctx.recipe.schema, 'om_recipe.v2');
go = ctx.progress(0.5, '3-D: test');
ctx2 = tab.mesh3d_context('RUN', 'P', 'roi.json', 'mesh.ply', r, struct(), false);
default_prog = ctx2.progress(0.1, 'x') == true && isempty(ctx2.recipe) && isempty(ctx2.raw);
note = tab.mesh3d_note(struct('status', 'made', 'why', '', 'steps_text', {{'2-D: Gaussian 3 -> 3-D: surface Gaussian', ...
    '2-D: invert -> 3-D: invert'}}));
note_ok = startsWith(note, '3-D processing made') && contains(note, 'surface Gaussian') && numel(splitlines(note)) == 3;
note2 = tab.mesh3d_note(struct('status', 'skipped', 'why', 'no recipe', 'steps_text', ''));
note_ok = note_ok && strcmp(note2, '3-D processing skipped: no recipe');
hook_ok = true;
hook_detail = 'real stage: not called with a fake run';
if contains(which('rabbit_mesh3d_stage'), '_stubs')
    setappdata(groot, 'stub_stage_fail', false);
    [rec, ~, warn] = tab.reprojection_mesh3d('RUN', 'P', 'roi.json', 'mesh.ply', r, opts, true);
    setappdata(groot, 'stub_stage_fail', true);
    [rec2, ~, warn2] = tab.reprojection_mesh3d('RUN', 'P', 'roi.json', 'mesh.ply', r, opts, true);
    hook_ok = strcmp(rec.status, 'made') && isempty(warn) && strcmp(rec2.status, 'failed') && ...
        contains(warn2, '3-D processing failed') && calls >= 2;
    hook_detail = sprintf('stub: %s / %s "%s"', rec.status, rec2.status, warn2);
end
t.ok = fields_ok && go && calls >= 1 && default_prog && note_ok && hook_ok;
t.detail = sprintf('fields %d, progress %d (%d calls), default %d, note %d, %s', fields_ok, go, calls, ...
    default_prog, note_ok, hook_detail);
end


function m3 = write_mesh3d(run_dir, mesh, act_x)
% A 3-D processed set from the run's projection: activation = cross-check + 1 ms
d = fullfile(run_dir, 'outputs', 'reprojection', 'mesh3d');
mkdir(d);
n_faces = size(mesh.faces, 1);
assigned = isfinite(act_x(:)) & act_x(:) ~= 0;
act = nan(n_faces, 1);
act(assigned) = act_x(assigned) + 1;
apd = 150 + 0.1 * act;
cv = 0.4 + 0.01 * act;
% about 11 % of the faces with a value flagged nearly at once, with
% apparent speeds far above the rest
ia = find(assigned);
near_simultaneous = false(n_faces, 1);
near_simultaneous(ia(1:9:end)) = true;
cv(near_simultaneous) = 9;
% half of them by the spread test (the rest by fitted speed alone)
near_simultaneous_spread = false(n_faces, 1);
near_simultaneous_spread(ia(1:18:end)) = true;
outlier_removed = false(n_faces, 1);
w = @(name, v, prop) rabbit_rhythm_reproject.write_projected_ply(fullfile(d, [name '.ply']), mesh, v, assigned, prop);
w('activation_3d', act, 'activation');
w('apd_3d', apd, 'apd');
w('cv_3d', cv, 'cv_speed_surface');
rabbit_rhythm_reproject.write_cdf(fullfile(d, 'activation_3d.cdf'), act, 'om3d-activation');
rabbit_rhythm_reproject.write_cdf(fullfile(d, 'apd_3d.cdf'), apd, 'om3d-apd');
rabbit_rhythm_reproject.write_cdf(fullfile(d, 'cv_3d.cdf'), cv, 'om3d-cv');
face_class = 5 * ones(n_faces, 1);
face_class(assigned) = 1;
view_weights = zeros(n_faces, 4);
view_weights(assigned, 1) = 1;   % every face from ROI row 1
save(fullfile(d, 'confidence_3d.mat'), 'face_class', 'view_weights');
P = mesh.pts;
F = mesh.faces;
e = P(F(:, 2), :) - P(F(:, 1), :);
direction = e ./ vecnorm(e, 2, 2);
direction(~assigned, :) = NaN;
speed = cv;
save(fullfile(d, 'cv_direction_3d.mat'), 'direction', 'speed', 'near_simultaneous', 'near_simultaneous_spread', ...
    'outlier_removed');
placeholder = 'synthetic (probe_viewer_tabs_align)';
save(fullfile(d, 'om2d.mat'), 'placeholder');
save(fullfile(d, 'align_3d.mat'), 'placeholder');
keys = struct('source', 'aa', 'operator', 'bb', 'series_act', 'cc', 'series_apd', 'dd', 'activation', 'ee', ...
    'apd', 'ff', 'cv', '11', 'video', '22');
man = struct('schema', 'rabbit_mesh3d.manifest.v2', 'status', 'made', 'why', '', ...
    'projection_id', sha256_file(fullfile(run_dir, 'outputs', 'reprojection', 'reprojection_manifest.json')), ...
    'keys', keys, 'checks', struct('activation', struct('corr', 0.999, 'median_abs_diff', 1)), ...
    'steps', {{'2-D: invert (max - x) -> 3-D: invert over all faces and frames (max - x)'; ...
    '2-D: Gaussian 3x3, sigma 0.5 px -> 3-D: surface Gaussian of the same variance'}}, ...
    'cv', struct('rec', struct('fit', struct('method', 'bayly'))), ...
    'activation_spread', struct('r_mm', 1.9, 'share_area_pct', 11.5, ...
    'views', {{'View1'; 'View2'; 'View3'; 'View4'}}, 'iqr_ms', [14; 15; 13; 12], ...
    'warn_below_ms', [7.9; 8.4; 6.8; 7.5]), ...
    'display_limits', struct('apd', struct('limits', [150 160], 'source', 'user (the same numbers as 2-D)'), ...
    'cv', struct('limits', [0.1 5], 'source', 'auto: area-weighted 0-99 %')));
fid = fopen(fullfile(d, 'mesh3d_manifest.json'), 'w');
fwrite(fid, jsonencode(man, 'PrettyPrint', true));
fclose(fid);
m3 = struct('act', act, 'assigned', assigned, 'keys', keys, 'flag', near_simultaneous, 'cv', cv, ...
    'spread', near_simultaneous_spread);
end


function slim_copy(src, dst)
% The dataset folder without the images and work files the viewer never reads
skip = {fullfile('image_undistorter', 'dense', 'images'), fullfile('image_undistorter', 'dense', 'stereo'), ...
    fullfile('sparse_build', 'work'), fullfile('sparse_build', 'images'), fullfile('stages', 'sparse_prep'), ...
    fullfile('stages', 'apde_scene_prep')};
mkdir(dst);
L = dir(src);
for k = 1:numel(L)
    n = L(k).name;
    if any(strcmp(n, {'.', '..'})), continue; end
    s = fullfile(src, n);
    t = fullfile(dst, n);
    if L(k).isdir
        if any(endsWith(s, skip)), continue; end
        slim_copy(s, t);
    else
        copyfile(s, t);
    end
end
end


function write_viewer3d_stub(d)
% rabbit_viewer3d with the signatures of the real class; every call is logged
lines = {
'classdef rabbit_viewer3d'
'    % Stub of rabbit_viewer3d for probe_viewer_tabs_align (written by the probe)'
'    properties (Constant)'
'        LABELS = struct(''speed_image'', ''image-plane speed (m/s)'', ''speed_surface'', ''speed on the surface (m/s)'', ...'
'            ''speed_apparent'', ''apparent speed on the surface (m/s), not CV'');'
'    end'
'    methods (Static)'
'        function h = cut_style(ax, V, F, N, opts) %#ok<INUSD>'
'            rabbit_viewer3d.log(''cut_style'');'
'            E = sort([F(:, [1 2]); F(:, [2 3]); F(:, [3 1])], 2);'
'            [u, ~, j] = unique(E, ''rows'');'
'            b = u(accumarray(j, 1) == 1, :);'
'            x = [V(b(:, 1), 1), V(b(:, 2), 1), nan(size(b, 1), 1)]'';'
'            y = [V(b(:, 1), 2), V(b(:, 2), 2), nan(size(b, 1), 1)]'';'
'            z = [V(b(:, 1), 3), V(b(:, 2), 3), nan(size(b, 1), 1)]'';'
'            h.rim = line(ax, x(:), y(:), z(:), ''Color'', ''k'', ''LineWidth'', 1.5, ''Tag'', ''viewer_cut_rim'', ...'
'                ''HandleVisibility'', ''off'', ''PickableParts'', ''none'', ''HitTest'', ''off'');'
'            s = 0.002 * norm(max(V) - min(V));'
'            h.inside = patch(ax, ''Faces'', F, ''Vertices'', V - s * N, ''FaceColor'', [0.45 0.45 0.45], ...'
'                ''EdgeColor'', ''none'', ''Tag'', ''viewer_inside'', ''HandleVisibility'', ''off'');'
'        end'
'        function A = align_model(run_dir)'
'            rabbit_viewer3d.log(''align_model'');'
'            A = struct(''run_dir'', run_dir);'
'        end'
'        function align_on(fig, A) %#ok<INUSD>'
'            rabbit_viewer3d.log(''align_on'');'
'            setappdata(fig, ''viewer3d_align'', struct(''view'', 0, ''only2d'', true));'
'            axs = findobj(fig, ''Type'', ''axes'', ''-regexp'', ''Tag'', ''^panel_'');'
'            k = findall(axs);'
'            setappdata(fig, ''stub_saved'', struct(''h'', k, ''v'', {get(k, ''Visible'')}));'
'            set(k, ''Visible'', ''off'');'
'            for a = axs([1 2 3 4])'''
'                o = axes(a.Parent, ''Position'', a.Position, ''Tag'', ''viewer3d_overlay'');'
'                for L = {''2d'', ''cross'', ''3d''}'
'                    image(o, ''CData'', rand(4), ''CDataMapping'', ''scaled'', ''Tag'', [''viewer3d_layer_'' L{1}], ''Visible'', ''off'');'
'                end'
'            end'
'        end'
'        function align_show(fig, layer)'
'            rabbit_viewer3d.log(''align_show'');'
'            set(findall(fig, ''-regexp'', ''Tag'', ''^viewer3d_layer_''), ''Visible'', ''off'');'
'            set(findall(fig, ''Tag'', [''viewer3d_layer_'' layer]), ''Visible'', ''on'');'
'            setappdata(fig, ''stub_layer'', layer);'
'        end'
'        function align_refresh(fig) %#ok<INUSD>'
'            rabbit_viewer3d.log(''align_refresh'');'
'        end'
'        function align_options(fig, name, value)'
'            rabbit_viewer3d.log(sprintf(''align_options:%s=%d'', name, value));'
'            rabbit_viewer3d.align_refresh(fig);'
'        end'
'        function align_info_refresh(fig) %#ok<INUSD>'
'            rabbit_viewer3d.log(''align_info_refresh'');'
'        end'
'        function align_reset(fig) %#ok<INUSD>'
'            rabbit_viewer3d.log(''align_reset'');'
'        end'
'        function align_off(fig)'
'            rabbit_viewer3d.log(''align_off'');'
'            if isappdata(fig, ''viewer3d_align''), rmappdata(fig, ''viewer3d_align''); end'
'            delete(findall(fig, ''Tag'', ''viewer3d_overlay''));'
'            s = getappdata(fig, ''stub_saved'');'
'            if isempty(s), return; end'
'            v = s.v; if ~iscell(v), v = {v}; end'
'            for i = 1:numel(s.h), if isgraphics(s.h(i)), set(s.h(i), ''Visible'', v{i}); end, end'
'            setappdata(fig, ''stub_saved'', []);'
'        end'
'        function signals_tab(tab, run_dir, cam) %#ok<INUSD>'
'            rabbit_viewer3d.log(''signals_tab'');'
'            axes(tab, ''Tag'', ''viewer3d_ap_axes'');'
'            S = struct(''pts'', getappdata(groot, ''stub_mesh_pts''));'
'            setappdata(tab, ''viewer3d_signals'', struct(''S'', S, ''keep'', [], ''empty'', false));'
'        end'
'        function f = pick_face(ax, S, keep) %#ok<INUSD>'
'            rabbit_viewer3d.log(''pick_face'');'
'            f = getappdata(groot, ''stub_pick_face'');'
'        end'
'        function signals_pick(tab, f) %#ok<INUSL>'
'            rabbit_viewer3d.log(sprintf(''signals_pick:%d'', f));'
'        end'
'        function s = apd_name(p)'
'            s = sprintf(''APD%d'', round(p));'
'        end'
'        function log(name)'
'            setappdata(groot, ''stub_viewer3d_log'', [getappdata(groot, ''stub_viewer3d_log''), {name}]);'
'        end'
'    end'
'end'};
write_lines(fullfile(d, 'rabbit_viewer3d.m'), lines);
end


function write_stage_stub(d)
% rabbit_mesh3d_stage.run(ctx): made, or a thrown error when asked
lines = {
'classdef rabbit_mesh3d_stage'
'    % Stub of rabbit_mesh3d_stage for probe_viewer_tabs_align (written by the probe)'
'    methods (Static)'
'        function [rec, res, warn] = run(ctx)'
'            if isequal(getappdata(groot, ''stub_stage_fail''), true), error(''stub:Fail'', ''planted failure''); end'
'            ctx.progress(0.5, ''3-D: projecting raw frames (1 of 2)'');'
'            rec = struct(''status'', ''made'', ''why'', '''', ''steps_text'', ''2-D: invert -> 3-D: invert'');'
'            res = struct();'
'            warn = '''';'
'        end'
'    end'
'end'};
write_lines(fullfile(d, 'rabbit_mesh3d_stage.m'), lines);
end


function write_lines(path, lines)
fid = fopen(path, 'w');
fprintf(fid, '%s\n', lines{:});
fclose(fid);
end


function n = n_calls(name)
n = nnz(strcmp(getappdata(groot, 'stub_viewer3d_log'), name));
end


function L = stub_log()
L = getappdata(groot, 'stub_viewer3d_log');
if isempty(L), L = {}; end
end


function select_tab(tg, t)
% A user's tab change: the selection, then its callback
old = tg.SelectedTab;
tg.SelectedTab = t;
fcn = get(tg, 'SelectionChangedFcn');
if ~isempty(fcn), fcn(tg, struct('OldValue', old, 'NewValue', t)); end
drawnow;
end


function v = read_cdf(path)
fid = fopen(path, 'rb');
for k = 1:8, fgetl(fid); end
v = double(fread(fid, Inf, 'float32'));
fclose(fid);
end


function s = sha256_file(path)
fid = fopen(path, 'r');
b = fread(fid, Inf, '*uint8');
fclose(fid);
md = java.security.MessageDigest.getInstance('SHA-256');
md.update(b);
s = lower(reshape(dec2hex(typecast(md.digest(), 'uint8'), 2)', 1, []));
end


function [V, F] = sphere_mesh(n)
[x, y, z] = sphere(n);
fv = surf2patch(x, y, z, 'triangles');
[V, ~, j] = unique(round(fv.vertices, 9), 'rows');
F = j(fv.faces);
F = F(F(:, 1) ~= F(:, 2) & F(:, 2) ~= F(:, 3) & F(:, 1) ~= F(:, 3), :);
end


function s = file_of(p)
[~, n, e] = fileparts(p);
s = [n e];
end


function fig = viewer_at_size(tab, fig, sz)
% The window drawn again at sz, as a source switch does: headless (no
% figure windows) a uitab keeps the size it was made with
fig.Position = [0 0 sz];
vis = getappdata(fig, 'reconstruction_vis');
vis.target_figure = fig;
[ok, err] = tab.visualise_artifacts(vis);
assert(ok, err);
drawnow;
end


function t = as_text(t)
% A footer as one line of text (it may be lines in a cell)
if iscell(t), t = strjoin(cellfun(@char, t(:)', 'UniformOutput', false), ' '); end
t = char(t);
end


function s = last_part(t)
parts = strsplit(as_text(t), char(183));
s = strtrim(parts{max(1, end - 1)});
end


function remove_dir(p)
if isfolder(p)
    try
        rmdir(p, 's');
    catch
    end
end
end


function summary(results)
n_pass = sum([results.ok]);
for k = 1:numel(results)
    if results(k).ok, tg = 'PASS'; else, tg = 'FAIL'; end
    fprintf('%s %s: %s\n', tg, results(k).id, results(k).detail);
end
fprintf('\nPROBE_VIEWER_TABS_ALIGN RESULT: %d passed, %d failed\n', n_pass, numel(results) - n_pass);
if n_pass ~= numel(results)
    error('probe_viewer_tabs_align:Failed', '%d check(s) failed.', numel(results) - n_pass);
end
fprintf('PROBE_OK probe_viewer_tabs_align %d/0\n', n_pass);
end


function r = add(r, id, ok, detail)
r(end + 1) = struct('id', id, 'ok', logical(ok), 'detail', detail);
end
