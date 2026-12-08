function probe_viewer_bottom_row
%% Probe: Visualise's bottom row is OM video | activation | APD | CV, each with its own controls
% Collin Snitchler
% 03.12.2026
% D50: the OM video moved to the left of the activation map, and an APD
% panel (the APD map projected onto the mesh) sits right of the activation.
% Driven through the app's Redo projection, headless, on a copy of a
% completed run.
%   B1 a run without an APD projection opens; its APD panel says what to do
%   B2 with an APD map projected: eight panels, the top row sparse, COLMAP,
%      APDe-MVS, mesh; the bottom row left to right video, activation, APD,
%      CV, all in one row
%   B3 the APD panel: title and colour bar "APD80 (ms)", a Range box that
%      sets its colours, its caption with the faces shown, the range in its
%      (i) words;
%      Save panel... names it <run id>_apd80
%   B4 at 1280 x 800, 1500 x 900 and 1920 x 1080: every bottom panel's Save
%      panel... and (i) inside its cell; every control under a bottom panel
%      inside that panel's cell, none over another, none squeezed below 60 %
%      of its width
% Needs OM_APP_HEADLESS=1, MATLAB_PREFDIR, and OM_REDO_DS, OM_REDO_STEM and
% OM_REDO_RUN as probe_reproject_redo.
% Usage: matlab -batch "addpath('<repo>/tests'); probe_viewer_bottom_row" -noFigureWindows
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
assert(~isempty(getenv('MATLAB_PREFDIR')), 'Set MATLAB_PREFDIR to a throw-away folder.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
addpath(fullfile(repo, 'tests', 'helpers'));
addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
stem = getenv('OM_REDO_STEM');
run_id = getenv('OM_REDO_RUN');
[root, cleanup] = om_redo_copy('probe_viewer_bottom_row', 'OM_REDO_DS', stem, run_id); %#ok<ASGLU>
if isempty(root), return; end                      % SKIP printed
run_dir = fullfile(root, [stem '.matom'], 'reconstruction', 'runs', run_id);
results = struct('id', {}, 'ok', {}, 'detail', {});
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);
tab = rabbit_reconstruction_tab();
[ok, err] = tab.load_state(root, stem);
assert(ok, err);

%% B1 (the run as it is: no APD projection)
[v_ok, v_err, fig] = tab.visualise_artifacts(run_id);
b1 = false;
detail = v_err;
if v_ok
    panels = getappdata(fig, 'reconstruction_viewer_panels');
    p = panels(strcmp({panels.role_id}, 'apd_map'));
    ax = findobj(fig, 'Type', 'axes', 'Tag', 'panel_apd_map');
    txt = get(findall(ax, 'Type', 'text'), 'String');
    if ~iscell(txt), txt = {txt}; end
    txt = strjoin(cellfun(@(s) strjoin(cellstr(s), ' '), txt, 'UniformOutput', false), ' ');
    b1 = isscalar(p) && strcmp(p.render_status, 'NOT_YET_PRODUCED') && ...
        contains(txt, 'No APD map') && ~isfile(fullfile(run_dir, 'outputs', 'reprojection', 'apd_projected.ply'));
    detail = sprintf('%s: %s', p.render_status, p.render_detail);
    delete(fig);
end
results = add(results, 'B1 a run without APD opens; its APD panel says what to do', b1, detail);

%% The app with the run's dataset, a map, frames, a CV map and an APD map
saved = load(fullfile(run_dir, 'stages', 'reprojection', 'om_frame_image.mat'), 'om_image');
om_image = double(saved.om_image);
fin = isfinite(om_image);
om_image(~fin) = min(om_image(fin));
rng(7, 'twister');
map = 20 + 30 * rand(size(om_image));
frames = repmat(om_image, 1, 1, 6) .* reshape(linspace(0.9, 1.1, 6), 1, 1, []);
rng(11, 'twister');
speed = 0.2 + 0.8 * rand(size(map));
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
app.processed_data.image_stack = {frames};
app.display.normalisation = 1;
app.first_processed_frame = om_image;
app.data.fps = 500;
app.processed_data.CV_map = cat(3, speed * 0.6, speed * 0.8, speed);
app.CV_method.Value = app.CV_method.Items{1};
rabbit_apd_map.store(app, 150 + 40 * rand(size(map)), 80, 'df/dt', 'Pre');
app.recon.reconstruction_update_run_list();
items = app.recon.ReconstructionRunList.Items;
app.recon.ReconstructionRunList.Value = items{find(contains(items, run_id), 1)};
headless_push('uiconfirm', 'Redo projection');
headless_push('uiconfirm', 'Map and video');
app.recon.ReconstructionReprojectButtonPushed();
[v_ok, v_err, fig] = tab.visualise_artifacts(run_id);
assert(v_ok, v_err);
fig_cleanup = onCleanup(@() delete(fig)); %#ok<NASGU>
order = getappdata(fig, 'reconstruction_viewer_order');
bottom = {'video', 'projected', 'apd_map', 'cv'};

%% B2
fig = viewer_at_size(tab, fig, [1500 900]);
cells = getappdata(fig, 'reconstruction_cells');
pos_of = @(r) cells(strcmp(order, r), :);
bx = cellfun(@(r) pos_of(r), bottom, 'UniformOutput', false);
bx = vertcat(bx{:});
top = {'sparse', 'fused', 'apd', 'rebuilt'};
tx = cellfun(@(r) pos_of(r), top, 'UniformOutput', false);
tx = vertcat(tx{:});
b2 = numel(order) == 8 && all(diff(bx(:, 1)) > 0) && all(abs(bx(:, 2) - bx(1, 2)) < 1e-9) && ...
    all(diff(tx(:, 1)) > 0) && all(abs(tx(:, 2) - tx(1, 2)) < 1e-9) && tx(1, 2) > bx(1, 2);
results = add(results, 'B2 eight panels; the bottom row video, activation, APD, CV from the left', b2, strjoin(order, '/'));

%% B3
ax = findobj(fig, 'Type', 'axes', 'Tag', 'panel_apd_map');
box = findobj(fig, 'Tag', 'ReconstructionApdLimits');
b3 = false;
detail = 'no APD axes or Range box';
if isscalar(ax) && isscalar(box) && ~isempty(ax.Colorbar)
    t_ok = strcmp(ax.Title.String, 'APD80 (ms)') && strcmp(char(string(ax.Colorbar.YLabel.String)), 'APD80 (ms)');
    set(box, 'String', '160 180');
    box.Callback(box, []);
    c_ok = max(abs(ax.CLim - [160 180])) < 1e-9;
    cap = strjoin(cellstr(ax.Subtitle.String), ' ');
    rf = getappdata(fig, 'reconstruction_range_full');   % the range in full, as the (i) gives it
    rng_txt = '';
    if isstruct(rf) && isfield(rf, 'apd_map'), rng_txt = rf.apd_map; end
    cap_ok = contains(cap, 'of mesh faces shown') && startsWith(rng_txt, 'colours 160');
    name_ok = strcmp(tab.viewer_export_name(fig, 'apd_map'), [run_id '_apd80']);
    b3 = t_ok && c_ok && cap_ok && name_ok;
    detail = sprintf('title "%s", bar "%s", CLim %s, name %s | %s | %s', ax.Title.String, ...
        char(string(ax.Colorbar.YLabel.String)), mat2str(ax.CLim), tab.viewer_export_name(fig, 'apd_map'), cap, rng_txt);
end
results = add(results, 'B3 the APD panel: title, colour bar, Range, caption, default name', b3, detail);

%% B4
sizes = [1280 800; 1500 900; 1920 1080];
for z = 1:size(sizes, 1)
    sz = sizes(z, :);
    tag = sprintf('%dx%d', sz);
    fig = viewer_at_size(tab, fig, sz);
    cells = getappdata(fig, 'reconstruction_cells');
    fp = getpixelposition(fig);
    items = getappdata(fig, 'reconstruction_layout');
    why = {};
    min_ratio = Inf;
    for r = 1:numel(bottom)
        t = find(strcmp(order, bottom{r}), 1);
        c = cells(t, :) .* fp([3 4 3 4]);
        inside = @(p) p(1) >= c(1) - 1 && p(1) + p(3) <= c(1) + c(3) + 1;
        hs = [findobj(fig, 'Tag', ['ReconstructionPanelSave_' bottom{r}]); ...
            findobj(fig, 'Tag', ['ReconstructionPanelInfo_' bottom{r}])];
        for q = 1:numel(hs)
            h = hs(q);
            p = get(h, 'Position');
            if ~inside(p) || p(2) < c(2) - 1 || p(2) + p(4) > c(2) + c(4) + 1
                why{end + 1} = sprintf('%s %s outside its cell', bottom{r}, get(h, 'Tag')); %#ok<AGROW>
            end
        end
        slots = {bottom{r}, [bottom{r} '2']};
        if strcmp(bottom{r}, 'video'), slots = {'video1', 'video2'}; end
        mine = items(ismember({items.slot}, slots));
        rects = zeros(numel(mine), 4);
        for k = 1:numel(mine)
            if ~isgraphics(mine(k).h), continue; end
            rects(k, :) = get(mine(k).h, 'Position');
            if ~inside(rects(k, :))
                why{end + 1} = sprintf('%s control %d outside its cell', bottom{r}, k); %#ok<AGROW>
            end
            if isfinite(mine(k).width)
                min_ratio = min(min_ratio, rects(k, 3) / mine(k).width);
            end
        end
        for i = 1:numel(mine)
            for j = i + 1:numel(mine)
                a = rects(i, :); b = rects(j, :);
                if a(1) < b(1) + b(3) - 1 && b(1) < a(1) + a(3) - 1 && a(2) < b(2) + b(4) - 1 && b(2) < a(2) + a(4) - 1
                    why{end + 1} = sprintf('%s controls %d and %d overlap', bottom{r}, i, j); %#ok<AGROW>
                end
            end
        end
    end
    if min_ratio < 0.6, why{end + 1} = sprintf('a control at %.2f of its width', min_ratio); end %#ok<AGROW>
    results = add(results, ['B4 ' tag ' bottom row: Save panel, (i) and controls in their cells, apart, not squeezed'], ...
        isempty(why), sprintf('narrowest control %.2f of its width; %s', min_ratio, strjoin(why, '; ')));
end

%% Summary
n_pass = sum([results.ok]);
for k = 1:numel(results)
    if results(k).ok, tg = 'PASS'; else, tg = 'FAIL'; end
    fprintf('%s %s: %s\n', tg, results(k).id, results(k).detail);
end
fprintf('\nPROBE_VIEWER_BOTTOM_ROW RESULT: %d passed, %d failed\n', n_pass, numel(results) - n_pass);
if n_pass ~= numel(results)
    error('probe_viewer_bottom_row:Failed', '%d check(s) failed.', numel(results) - n_pass);
end
fprintf('PROBE_OK probe_viewer_bottom_row %d/0\n', n_pass);
end


function fig = viewer_at_size(tab, fig, sz)
% The window drawn again at sz, as a source switch does: the panels sit in
% the 'Maps' tab, and headless (no figure windows) a uitab keeps the size
% it was made with, so a resize alone would leave them measured at that size
fig.Position = [20 20 sz];
vis = getappdata(fig, 'reconstruction_vis');
vis.target_figure = fig;
[ok, err] = tab.visualise_artifacts(vis);
assert(ok, err);
drawnow;
end


function r = add(r, id, ok, detail)
r(end + 1) = struct('id', id, 'ok', logical(ok), 'detail', detail);
end
