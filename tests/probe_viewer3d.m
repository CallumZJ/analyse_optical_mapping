function probe_viewer3d(png_dir)
%% Probe: the 3-D viewer's parts (rabbit_viewer3d): cut style, Align with 2-D, the AP tab, names
% Collin Snitchler
% 07.12.2026
% Checks, on synthetic data in a temporary folder:
%   V1 cut_style: the rim is the boundary of the kept faces, moved outwards;
%      the inside is moved inwards, colour 0.45; neither is found by findobj;
%      one outward sign also with the winding reversed
%   V2 align_model: back-projection lands every face value on its canvas
%      pixel (one View lr-flipped, ROI rows not in View order); View1..View4
%      left to right; 2-D and 3-D layers on the same canvas pixels
%   V3 align_on/off: every child's Visible restored exactly, nothing 3-D
%      visible while aligned, one framing for all layers and overlays,
%      relative zero and range copied, flip < 50 ms, f key, View choice
%   V4 AP marks: the end dot on the curve at the repolarisation level,
%      y(t_end) == amp_level, activation line at map value (+ zero_offset)
%   V5 signals_tab builds headless, switches ROI/Seed/Picked face, empty
%      states (no om2d.mat; 3-D skipped: 2-D only with the reason)
%   V6 apd_name from apd_percent (an APD50 run), fixed labels, source_set
% Usage: probe_viewer3d  or  probe_viewer3d('<folder>') to also save screenshots there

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

set(0, 'DefaultFigureVisible', 'off');
if nargin < 1, png_dir = ''; end
    function shot(fig, name)
        if isempty(png_dir), return; end
        drawnow;
        fr = getframe(fig);
        imwrite(fr.cdata, fullfile(png_dir, [name '.png']));
    end
tmp = tempname;
mkdir(tmp);
cleanup = onCleanup(@() rmdir(tmp, 's'));
L = rabbit_viewer3d.LABELS;

%% V1 cut_style on a tube
nc = 24; nr = 20;
[a, z] = meshgrid(2 * pi * (0:nc-1) / nc, 1:nr);
P = [cos(a(:)) sin(a(:)) z(:)];
id = @(r, c) (c - 1) * nr + r;
F = zeros(0, 3);
for r = 1:nr-1
    for c = 1:nc
        c2 = mod(c, nc) + 1;
        F(end+1, :) = [id(r, c) id(r+1, c) id(r+1, c2)]; %#ok<AGROW>
        F(end+1, :) = [id(r, c) id(r+1, c2) id(r, c2)]; %#ok<AGROW>
    end
end
has = P(:, 3) <= 12;
keep = rabbit_reconstruction_tab.viewer_data_cut(F, has);
Fk = F(keep, :);
fig = figure('Position', [0 0 600 500]);
ax = axes(fig);
main = patch(ax, 'Faces', Fk, 'Vertices', P, 'FaceColor', 'r', 'EdgeColor', 'none');
h = rabbit_viewer3d.cut_style(ax, P, Fk, []);
E = rabbit_viewer3d.boundary_edges(Fk);
seg = reshape(1:numel(h.rim.XData), 3, []);
rx = h.rim.XData(seg(1:2, :)); ry = h.rim.YData(seg(1:2, :)); rz = h.rim.ZData(seg(1:2, :));
diag_len = norm(max(P(unique(Fk(:)), :)) - min(P(unique(Fk(:)), :)));
off = 0.002 * diag_len;
r_rim = hypot(rx(:), ry(:));
r_in = hypot(h.inside.Vertices(:, 1), h.inside.Vertices(:, 2));
ring = ismember(round(rz(:)), [1 12]);
check('V1a rim = boundary of the kept faces (top and bottom rings), one segment per edge', ...
    size(seg, 2) == size(E, 1) && size(E, 1) == 2 * nc && all(ring), ...
    sprintf('%d segments, %d boundary edges', size(seg, 2), size(E, 1)));
% Ring vertices have 2 faces on one side, 1 on the other: the normal tilts slightly (0.1 % here)
check('V1b rim moved outwards by half the inside offset', max(abs(r_rim - (1 + 0.5 * off))) < 0.01 * off, ...
    sprintf('radius %.6f..%.6f, expected %.6f', min(r_rim), max(r_rim), 1 + 0.5 * off));
used = unique(Fk(:));
check('V1c inside moved inwards (0.002 x diagonal), colour 0.45, faces of the cut', ...
    max(abs(r_in(used) - (1 - off))) < 0.01 * off && isequal(h.inside.FaceColor, [0.45 0.45 0.45]) && ...
    isequal(h.inside.Faces, Fk), sprintf('radius %.6f', median(r_in(used))));
fo = findobj(ax, 'Type', 'patch');
check('V1d invisible to findobj, found by findall, no clicks, black rim 1.5', ...
    isscalar(fo) && fo == main && ~isempty(findall(ax, 'Tag', 'viewer_inside')) && ...
    ~isempty(findall(ax, 'Tag', 'viewer_cut_rim')) && strcmp(h.inside.HitTest, 'off') && ...
    strcmp(h.rim.PickableParts, 'none') && isequal(h.rim.Color, [0 0 0]) && h.rim.LineWidth == 1.5, ...
    sprintf('%d patches by findobj', numel(fo)));
cla(ax);
h2 = rabbit_viewer3d.cut_style(ax, P, Fk(:, [1 3 2]), []);
r2 = hypot(h2.inside.Vertices(used, 1), h2.inside.Vertices(used, 2));
check('V1e winding reversed: still moved inwards (one global sign)', max(abs(r2 - (1 - off))) < 0.01 * off, '');
close(fig);

%% Synthetic run
R = make_run(fullfile(tmp, 'run'), struct());
A = rabbit_viewer3d.align_model(R.run_dir);
check('V2a align_model ok', A.ok, A.why);
exp3 = R.expect3;
d3 = A.q.activation.l3d - exp3;
check('V2b 3-D faces back-projected onto their canvas pixels exactly (lr-flipped View, rows View2 View1)', ...
    isequal(isnan(A.q.activation.l3d), isnan(exp3)) && max(abs(d3(:)), [], 'omitnan') < 1e-4, ...
    sprintf('max |diff| %.3g', max(abs(d3(:)))));   % float32 .cdf
dx = A.q.activation.lcross - (exp3 + 1);
check('V2c cross-check layer the same way; 0 in the .cdf with class 0 is no value', ...
    isequal(isnan(A.q.activation.lcross), isnan(exp3)) && max(abs(dx(:)), [], 'omitnan') < 1e-4, ...
    sprintf('max |diff| %.3g', max(abs(dx(:)))));
vm = A.view_map;
check('V2d View1 left, View2 right on the canvas', all(all(vm(:, 1:12) == 1)) && all(all(vm(:, 13:24) == 2)), ...
    mat2str(unique(vm)'));
m2 = A.mask2d.activation;
check('V2e 2-D and 3-D layers on the same canvas grid; 2-D finite pixels all have a 3-D value', ...
    isequal(size(A.q.activation.l2d), size(A.q.activation.l3d), A.hw) && all(isfinite(A.q.activation.l3d(m2))) ...
    && nnz(~m2) == 6, sprintf('%d pixels without 2-D', nnz(~m2)));
check('V2f stored 3-D CV canvas used, APD bar named from apd_percent', ...
    isequal(A.q.cv.l3d, R.cv_canvas) && strcmp(A.bar.apd, 'APD50 (ms)'), A.bar.apd);

%% V3 align on/off in a viewer-like window
fig = figure('Position', [0 0 1500 900], 'Color', 'w');
info_cv = uicontrol(fig, 'Style', 'pushbutton', 'String', '(i)', 'Tag', 'ReconstructionPanelInfo_cv', ...
    'TooltipString', 'CV panel', 'Units', 'normalized', 'Position', [0.96 0.95 0.03 0.03]);
roles = {'video', 'projected', 'apd_map', 'cv'};
src = gobjects(1, 4);
for t = 1:4
    src(t) = axes(fig, 'Position', [0.05 + (t - 1) * 0.24, 0.2, 0.18, 0.6], 'Tag', ['panel_' roles{t}]);
    patch(src(t), 'Faces', R.faces, 'Vertices', R.pts, 'FaceVertexCData', rand(size(R.pts, 1), 1), ...
        'FaceColor', 'interp', 'EdgeColor', 'none');
    rabbit_viewer3d.cut_style(src(t), R.pts, R.faces, []);
    light(src(t));
    colorbar(src(t));
    title(src(t), roles{t});
    line(src(t), [0 1], [0 1], 'Visible', 'off', 'Tag', 'was_hidden');
    view(src(t), 3);
end
clim(src(2), [20 60]);
colormap(src(2), parula(64));
setappdata(fig, 'reconstruction_activation', struct('ax', src(2), 'offset', 5, 'handle', src(2).Children(end)));
setappdata(fig, 'reconstruction_video', struct('frame', 3, 'limits', [0 1], 'cmap', hot(256), ...
    'time_ms', (0:R.L - 1)));
keyfn = @(f, e) disp('x');
set(fig, 'WindowKeyPressFcn', keyfn);
before = {};
hh = {};
for t = 1:4
    x = [findall(src(t)); findall(src(t).Colorbar)];
    hh{t} = x; %#ok<AGROW>
    before{t} = get(x, 'Visible'); %#ok<AGROW>
end
rabbit_viewer3d.align_on(fig, A);
allh = cat(1, hh{:});
ov = findobj(fig, 'Type', 'axes', '-regexp', 'Tag', '^viewer_align_');
check('V3a aligned: nothing of the 3-D panels visible, four overlays', ...
    all(strcmp(get(allh, 'Visible'), 'off')) && numel(ov) == 4, sprintf('%d overlays', numel(ov)));
st = getappdata(fig, 'viewer3d_align');
xl = get([st.ov.ax], 'XLim'); yl = get([st.ov.ax], 'YLim');
check('V3b one framing for all four overlays (and so all layers)', isequal(xl{:}) && isequal(yl{:}), '');
pos_ok = true;
for k = 1:numel(st.ov), pos_ok = pos_ok && max(abs(st.ov(k).ax.Position - st.ov(k).src.Position)) < 1e-9; end
check('V3b2 each overlay sits exactly on its panel (after the colour bar layout)', pos_ok, '');
oa = st.ov(strcmp({st.ov.role}, 'projected'));
c3 = oa.img.l3d.UserData;   % the layer on the canvas (CData: the All Views layout)
ok_off = max(abs(c3(m2) - (exp3(m2) - 5)), [], 'omitnan') < 1e-4;
check('V3c activation overlay: relative zero, range and colour map of its panel', ok_off && ...
    isequal(clim(oa.ax), [20 60]) && size(colormap(oa.ax), 1) == 64, '');
drawnow;
rabbit_viewer3d.align_show(fig, 'cross');
tic; rabbit_viewer3d.align_show(fig, '2d'); tf = toc;   % the toggle itself (the drawing is checked in probe_viewer_tabs_align)
drawnow;
vis = @(l) arrayfun(@(o) strcmp(o.img.(['l' l]).Visible, 'on'), st.ov);
check(sprintf('V3d flip to 2-D (app): only the 2-D layer shown (%.1f ms < 50 ms)', 1000 * tf), ...
    tf < 0.05 && all(vis('2d')) && ~any(vis('3d')) && ~any(vis('cross')) && contains(strjoin(oa.label.String), L.app2d), ...
    strjoin(oa.label.String));
rabbit_viewer3d.align_key(fig, struct('Key', 'f'));
st = getappdata(fig, 'viewer3d_align');
check('V3e f key: 2-D (app) -> 3-D processed', strcmp(st.layer, '3d') && all(vis('3d')), st.layer);
cvo = st.ov(strcmp({st.ov.role}, 'cv'));
cvl = strjoin(cvo.label.String, ' ');
tipc = get(info_cv, 'TooltipString');
check('V3f CV panel: one short line on what it compares; the rest (arrows hidden) in the (i); the bar names the quantity only', ...
    numel(cellstr(cvo.label.String)) == 2 && contains(cvl, [L.align_cv_3d '; range of the 2-D app']) && ...
    ~contains(cvl, L.arrows_hidden) && startsWith(tipc, 'CV panel') && contains(tipc, L.align_cv_3d_full) && ...
    contains(tipc, L.arrows_hidden) && strcmp(cvo.cb.Label.String, L.speed_image), ...
    sprintf('%s | %s | %s', cvl, cvo.cb.Label.String, strrep(tipc, newline, ' / ')));
% The real app's panels are narrow (about 180 px): the CV line still fits on one line
fn = figure('Position', [0 0 400 300], 'Color', 'w');
an = axes(fn, 'Units', 'pixels', 'Position', [20 20 180 180]);
tn = text(an, 0.01, 0.99, rabbit_viewer3d.align_label_parts(st, 'cv', '3d'), 'Units', 'normalized', ...
    'VerticalAlignment', 'top', 'Interpreter', 'none', 'FontSize', 7, 'Margin', 1);   % fit_label's smallest font
en = get(tn, 'Extent');
check('V3f3 CV panel label in a 180 px panel: two lines (layer; what and range) that need no wrapping at 7 pt', ...
    numel(cellstr(tn.String)) == 2 && en(3) <= 0.98, sprintf('%d lines, %.0f pt, %.2f x %.2f', ...
    numel(cellstr(tn.String)), tn.FontSize, en(3), en(4)));
close(fn);
figure(fig);
check('V3f2 CV panel range: the 2-D app''s recorded CV range, named in the panel label', ...
    isequal(clim(cvo.ax), [0.2 0.9]) && contains(cvl, 'range of the 2-D app'), ...
    sprintf('%s | %s', mat2str(clim(cvo.ax)), cvl));
% All Views: the Views laid out to fill the panel, named; labels inside their panels
drawnow;
lim = [get(oa.ax, 'XLim'), get(oa.ax, 'YLim')];
fin = isfinite(oa.img.l2d.CData) | isfinite(oa.img.l3d.CData) | isfinite(oa.img.lcross.CData);
[rr, cc] = find(fin);
fill_share = (max(cc) - min(cc) + 1) * (max(rr) - min(rr) + 1) / (diff(lim(1:2)) * diff(lim(3:4)));
nm = findall(oa.ax, 'Tag', 'viewer_align_view_name');
lab_in = true; bar_in = true; det = '';
for k = 1:numel(st.ov)
    e = get(st.ov(k).label, 'Extent');
    lab_in = lab_in && e(1) >= 0 && e(1) + e(3) <= 1.001 && e(2) >= 0 && e(2) + e(4) <= 1.001;
    cbl = st.ov(k).cb.Label;
    u = cbl.Units; set(cbl, 'Units', 'pixels'); ce = cbl.Extent; set(cbl, 'Units', u);
    cbp = getpixelposition(st.ov(k).cb);
    bar_in = bar_in && ce(4) <= cbp(4) + 1;
    det = sprintf('%s%s: label %.2f x %.2f, bar label %.0f / %.0f px; ', det, st.ov(k).role, e(3), e(4), ce(4), cbp(4));
end
check(sprintf('V3k All Views: Views laid out and named, tissue fills %.0f %% of the panel (>= 40 %%)', 100 * fill_share), ...
    fill_share >= 0.4 && numel(nm) == 2 && all(ismember({'View1', 'View2'}, get(nm, 'String'))), '');
check('V3k2 panel labels inside their panels; colour-bar labels within their bars', lab_in && bar_in, det);
% A typed CV range is used while aligned
setappdata(fig, 'reconstruction_range_source', struct('activation', 'auto', 'cv', 'typed'));
clim(src(4), [1 2]);
rabbit_viewer3d.align_refresh(fig);
st = getappdata(fig, 'viewer3d_align');
cvo = st.ov(strcmp({st.ov.role}, 'cv'));
check('V3l typed CV range: the CV overlay follows its panel, the label says so', isequal(clim(cvo.ax), [1 2]) && ...
    contains(strjoin(cvo.label.String, ' '), 'range as typed'), mat2str(clim(cvo.ax)));
setappdata(fig, 'reconstruction_range_source', struct('activation', 'auto', 'cv', 'auto'));
rabbit_viewer3d.align_refresh(fig);
st = getappdata(fig, 'viewer3d_align');
oa = st.ov(strcmp({st.ov.role}, 'projected'));
vo = st.ov(strcmp({st.ov.role}, 'video'));
check('V3g video panel: 2-D frame from the averaged stack, 3-D frame back-projected', ...
    nnz(isfinite(vo.img.l2d.CData)) > 0 && nnz(isfinite(vo.img.l3d.CData)) > 0, '');
shot(fig, 'viewer3d_align_all_views_3d');
% Video normalisation 6 (time average): one column against one time per frame; a later frame
st = getappdata(fig, 'viewer3d_align');
vid_before = getappdata(fig, 'reconstruction_video');
st.A.video.l2d = st.A.video.l2d(:, 1);
st.A.video.l3d = st.A.video.l3d(:, 1);
st.A.video.t2d = [0 10 20 30];
st.A.video.t3d = [0 10 20 30];
setappdata(fig, 'viewer3d_align', st);
setappdata(fig, 'reconstruction_video', struct('frame', 3, 'time_ms', [0 10 20 30]));
err6 = '';
try
    rabbit_viewer3d.align_refresh(fig);
catch me
    err6 = me.message;
end
setappdata(fig, 'reconstruction_video', vid_before);
check('V3g2 single-column video (time average): a later frame shows that column, no error', isempty(err6), err6);
xl0 = get(oa.ax, 'XLim');
rabbit_viewer3d.align_options(fig, 'view', 2);
st = getappdata(fig, 'viewer3d_align');
oa = st.ov(strcmp({st.ov.role}, 'projected'));
c3 = oa.img.l3d.UserData;
check('V3h View2 only: other View blank, framed on View2', all(all(isnan(c3(:, 1:12)))) && ...
    any(any(isfinite(c3(:, 13:24)))) && get(oa.ax, 'XLim') * [1; 1] > xl0 * [1; 1] && ...
    contains(strjoin(oa.label.String), 'View2'), strjoin(oa.label.String));
shot(fig, 'viewer3d_align_view2_3d');
rabbit_viewer3d.align_off(fig);
same = true;
for t = 1:4
    same = same && isequal(get(hh{t}, 'Visible'), before{t});
end
check('V3i align_off: every Visible restored exactly (incl. a hidden child), overlays gone, key restored, (i) as before', ...
    same && strcmp(get(info_cv, 'TooltipString'), 'CV panel') && isempty(findobj(fig, 'Type', 'axes', '-regexp', 'Tag', '^viewer_align_')) && ...
    isequal(get(fig, 'WindowKeyPressFcn'), keyfn) && strcmp(get(findall(src(1), 'Tag', 'was_hidden'), 'Visible'), 'off'), '');
% Map only (no OM video on the mesh): the video panel keeps its own message
rmappdata(fig, 'reconstruction_video');
rabbit_viewer3d.align_on(fig, A);
st = getappdata(fig, 'viewer3d_align');
check('V3j no OM video: the video panel is not aligned (its panel stays as it was), three overlays', ...
    numel(st.ov) == 3 && ~any(strcmp({st.ov.role}, 'video')) && isequal(get(hh{1}, 'Visible'), before{1}), ...
    sprintf('%d overlays', numel(st.ov)));
rabbit_viewer3d.align_off(fig);
% The 2-D CV record flags View1 as nearly simultaneous: apparent speed there
setappdata(fig, 'reconstruction_video', struct('frame', 3, 'limits', [0 1], 'cmap', hot(256), 'time_ms', (0:R.L - 1)));
man = struct('activation_spread', struct('views', {{'View1'; 'View2'}}, 'iqr_ms', [1; 20], 'warn_below_ms', [8; 8]));
mj = fullfile(R.run_dir, 'outputs', 'reprojection', 'cv_reprojection_manifest.json');
fid = fopen(mj, 'w'); fwrite(fid, jsonencode(man)); fclose(fid);
A2 = rabbit_viewer3d.align_model(R.run_dir);
rabbit_viewer3d.align_on(fig, A2);
rabbit_viewer3d.align_options(fig, 'view', 0);   % the View choice of V3h is still in the window
bar_of = @() get(get(findobj(fig, 'Type', 'axes', 'Tag', 'viewer_align_cv'), 'Colorbar'), 'Label');
b_all = bar_of(); b_all = b_all.String;
rabbit_viewer3d.align_options(fig, 'view', 2);
b_v2 = bar_of(); b_v2 = b_v2.String;
rabbit_viewer3d.align_options(fig, 'view', 1);
b_v1 = bar_of(); b_v1 = b_v1.String;
check('V3m CV bar while aligned: apparent speed where the 2-D CV record fires (All Views, View1), else image-plane', ...
    strcmp(b_all, rabbit_reconstruction_tab.CV_APPARENT_BAR) && strcmp(b_v1, b_all) && strcmp(b_v2, L.speed_image), ...
    sprintf('%s | %s | %s', b_all, b_v1, b_v2));
rabbit_viewer3d.align_off(fig);
delete(mj);
close(fig);

%% V4, V5 the AP tab
fig = figure('Position', [0 0 1500 900]);
tg = uitabgroup(fig);
uitab(tg, 'Title', 'Maps');
tab = uitab(tg, 'Title', 'AP and APD50');
check('V5a nothing built before the tab is asked for (lazy)', isempty(allchild(tab)), '');
tic;
rabbit_viewer3d.signals_tab(tab, R.run_dir, struct('CameraPosition', [10 10 10], 'CameraTarget', [0 0 0], ...
    'CameraUpVector', [0 0 1], 'CameraViewAngle', 10));
tb = toc;
sa = getappdata(tab, 'viewer3d_signals');
items = get(sa.popup, 'String');
check(sprintf('V5b built headless (%.1f s): mesh, popup ROI 1/Seed/Picked face, three plots, Maps camera', tb), ...
    isstruct(sa) && ~sa.empty && isequal(items(:)', {'ROI 1', 'Seed', 'Picked face'}) && ...
    isequal(get(sa.mesh_ax, 'CameraPosition'), [10 10 10]) && ~isempty(findall(sa.mesh_ax, 'Tag', 'viewer_cut_rim')), '');
cur = findobj(sa.ap_ax, '-regexp', 'Tag', '^viewer_ap_curve_');
check('V5c ROI 1: 2-D (app), 3-D processed and cross-check curves', numel(cur) == 3 && ...
    ~isempty(findobj(sa.ap_ax, 'Tag', 'viewer_ap_curve_cross', 'LineStyle', '--')), sprintf('%d curves', numel(cur)));
ok4 = true; det = '';
for tgc = {'2d', '3d', 'cross'}
    c = findobj(sa.ap_ax, 'Tag', ['viewer_ap_curve_' tgc{1}]);
    d = findall(sa.ap_ax, 'Tag', ['viewer_ap_end_' tgc{1}]);
    if isempty(c) || isempty(d), ok4 = false; det = [det tgc{1} ' missing; ']; continue; end %#ok<AGROW>
    m = d.UserData;
    y_on = interp1(c.XData, c.YData, d.XData);
    if abs(d.YData - m.amp_level) > 1e-9 || abs(y_on - m.amp_level) > 1e-3
        ok4 = false;
        det = sprintf('%s%s: dot %.4f, curve %.4f, level %.4f; ', det, tgc{1}, d.YData, y_on, m.amp_level);
    end
end
check('V4a ROI 1: end dot on the curve at the repolarisation level (y(t_end) == amp_level)', ok4, det);
lv = findall(sa.ap_ax, 'Tag', 'viewer_ap_level_3d');
check('V4b dashed repolarisation line, legend names the RMP method', ~isempty(lv) && strcmp(lv.LineStyle, '--') && ...
    any(strcmp(sa.ap_ax.Legend.String, 'rest: Pre')), strjoin(sa.ap_ax.Legend.String, ' | '));
check('V4e marks readable: no two mark texts overlap; level and activation labelled once; APD in the legend', ...
    no_overlap(sa.ap_ax) && isscalar(findall(sa.ap_ax, 'Tag', 'viewer_ap_text_level')) && ...
    isscalar(findall(sa.ap_ax, 'Tag', 'viewer_ap_text_act')) && ...
    strcmp(get(findall(sa.ap_ax, 'Tag', 'viewer_ap_text_act'), 'String'), 'activation: df/dt') && ...
    sum(contains(sa.ap_ax.Legend.String, 'APD50 ')) == 3, strjoin(sa.ap_ax.Legend.String, ' | '));
check('V5g2 per-beat panel: short title for ROI 1, dashed lines in the legend', ...
    ~contains(sa.beat_ax.Title.String, 'ROI 1 only') && ~contains(sa.beat_ax.Subtitle.String, 'ROI 1 only') && ...
    any(contains(sa.beat_ax.Legend.String, 'dashed: APD50 of the averaged beat')), sa.beat_ax.Title.String);
check('V4c note gives the map medians over the ROI', contains(get(sa.note, 'String'), 'map median over ROI 1: 2-D'), ...
    get(sa.note, 'String'));
rabbit_viewer3d.signals_select(tab, 'Seed');
check('V5d Seed selected: curves drawn, the marks of the last signal gone (one end dot per curve)', ...
    numel(findobj(sa.ap_ax, '-regexp', 'Tag', '^viewer_ap_curve_')) >= 2 && ...
    isscalar(findall(sa.ap_ax, 'Tag', 'viewer_ap_end_3d')), ...
    sprintf('%d end dots', numel(findall(sa.ap_ax, 'Tag', 'viewer_ap_end_3d'))));
check('V5d2 Seed: title says seed signal; per-beat "ROI 1 only" in the subtitle, not the title', ...
    contains(sa.ap_ax.Title.String, 'of the seed signal') && ~contains(sa.beat_ax.Title.String, 'ROI 1 only') && ...
    contains(sa.beat_ax.Subtitle.String, 'per-beat APD: ROI 1 only') && no_overlap(sa.ap_ax), sa.ap_ax.Title.String);
rabbit_viewer3d.signals_select(tab, 'Picked face');
check('V5e Picked face before a pick: asks for a click', contains(get(sa.note, 'String'), 'Click a face'), ...
    get(sa.note, 'String'));
f = R.face_view1;
rabbit_viewer3d.signals_pick(tab, f);
act = findall(sa.ap_ax, 'Tag', 'viewer_ap_act_3d');
c2 = findobj(sa.ap_ax, 'Tag', 'viewer_ap_curve_2d_view1');
check('V4d picked face: activation line at the map value (t_act = map + zero_offset)', isscalar(act) && ...
    abs(act.XData(1) - R.act3(f)) < 1e-4 && abs(act.UserData.t_act - (R.act3(f) + R.zero_ms)) < 1e-4, '');   % float32 .cdf
check('V5f picked face: 3-D and "2-D: View1 pixels (n)"; the note names the View the 3-D blend used', ...
    ~isempty(c2) && contains(c2.DisplayName, '2-D: View1 pixels (') && ~contains(c2.DisplayName, 'not used') && ...
    contains(get(sa.note, 'String'), '3-D uses View1.') && no_overlap(sa.ap_ax), get(sa.note, 'String'));
rabbit_viewer3d.signals_pick(tab, R.face_left_out);
c2b = findobj(sa.ap_ax, 'Tag', 'viewer_ap_curve_2d_view1');
check('V5k picked face left out of 3-D: View1 trace drawn, labelled not used; not named as blended', ...
    ~isempty(c2b) && contains(c2b.DisplayName, 'not used in 3-D (left out)') && ...
    ~contains(get(sa.note, 'String'), 'uses View1') && contains(get(sa.note, 'String'), 'No View weight'), ...
    [c2b.DisplayName ' | ' get(sa.note, 'String')]);
% A pick on the far side turns the small mesh to the face; the marker sits outside the surface
c = sa.S.centroids(f, :);
n = rabbit_viewer3d.face_normal(sa.S, sa.keep, f);
tgt = get(sa.mesh_ax, 'CameraTarget');
set(sa.mesh_ax, 'CameraPosition', tgt - 10 * n);
rabbit_viewer3d.signals_pick(tab, f);
mk = findall(sa.mesh_ax, 'Tag', 'viewer_signals_marker');
mp = [mk.XData mk.YData mk.ZData];
check('V5l picked face: the face looks at the camera after the pick; marker outside the surface, white edge', ...
    dot(n, get(sa.mesh_ax, 'CameraPosition') - c) > 0 && dot(mp - c, n) > 0 && isequal(mk.MarkerEdgeColor, [1 1 1]), ...
    mat2str(get(sa.mesh_ax, 'CameraPosition'), 3));
tg.SelectedTab = tab;
shot(fig, 'viewer3d_ap_tab_picked');
rabbit_viewer3d.signals_select(tab, 'ROI 1');
shot(fig, 'viewer3d_ap_tab_roi1');
bt = findobj(sa.beat_ax, 'Tag', 'viewer_beats_3d');
b2 = findobj(sa.beat_ax, 'Tag', 'viewer_beats_2d');
check('V5g APD per beat (ROI 1): 2-D and 3-D, one value per kept beat', ~isempty(bt) && ~isempty(b2) && ...
    numel(b2.YData) == R.n_beats && all(isfinite(b2.YData)), '');
hs = findobj(sa.hist_ax, '-regexp', 'Tag', '^viewer_hist_(2d|3d|cross)$');
check('V5h APD over the tissue: three shares, weighting named', numel(hs) == 3 && ...
    any(contains(sa.hist_ax.Legend.String, 'share of surface area')) && strcmp(sa.hist_ax.YLabel.String, 'share (%)'), '');
xh = xlim(sa.hist_ax);
xs = strjoin(cellstr(sa.hist_ax.XLabel.String), ' ');
check('V5h2 APD histogram axis: pooled 0.5-99.5 %, the outlier given as a share of its own set', ...
    xh(1) >= 140 && xh(2) <= 182 && contains(xs, 'outside the axis (not shown): 2-D ') && ...
    contains(xs, '% of pixels') && ~contains(xs, '3-D'), sprintf('%s | %s', mat2str(xh), xs));
check('V5h3 legends of the lower panels outside their axes', ...
    strcmp(sa.hist_ax.Legend.Location, 'southoutside') && strcmp(sa.beat_ax.Legend.Location, 'southoutside') && ...
    strcmp(sa.beat_ax.Title.String, 'APD50 per beat, ROI 1') && ...
    contains(sa.beat_ax.Subtitle.String, 'computed by the viewer from the unaveraged signal'), sa.beat_ax.Title.String);
close(fig);

% Empty states
R0 = make_run(fullfile(tmp, 'run_no2d'), struct('no_om2d', true, 'no_3d', true));
fig = figure;
rabbit_viewer3d.signals_tab(fig, R0.run_dir, []);
e = findobj(fig, 'Tag', 'viewer_signals_empty');
check('V5i no om2d.mat: the empty-state sentence', ~isempty(e) && contains(strjoin(cellstr(get(e, 'String')), ' '), L.no_om2d), '');
close(fig);
R1 = make_run(fullfile(tmp, 'run_skipped'), struct('skipped', 'the mesh scale and the 2-D calibration disagree by 40 %'));
fig = figure;
rabbit_viewer3d.signals_tab(fig, R1.run_dir, []);
s1 = getappdata(fig, 'viewer3d_signals');
cur = findobj(s1.ap_ax, '-regexp', 'Tag', '^viewer_ap_curve_');
check('V5j 3-D skipped: 2-D (and cross-check) only, with the reason', ...
    isempty(findobj(s1.ap_ax, 'Tag', 'viewer_ap_curve_3d')) && ~isempty(cur) && ...
    contains(get(s1.note, 'String'), 'disagree by 40 %'), get(s1.note, 'String'));
close(fig);

%% V6 names
check('V6a apd_name: 50 -> APD50, none -> APD80, record 87.5 -> APD87.5', ...
    strcmp(rabbit_viewer3d.apd_name(50), 'APD50') && strcmp(rabbit_viewer3d.apd_name([]), 'APD80') && ...
    strcmp(rabbit_viewer3d.apd_name(struct('apd_percent', 87.5)), 'APD87.5'), '');
s = rabbit_viewer3d.source_set(R.run_dir);
sx = rabbit_viewer3d.source_set(R.run_dir, '2-D projected (cross-check)');
check('V6b source_set: 3-D by default (made, this projection), APD50, labels', strcmp(s.name, '3d') && ...
    strcmp(s.apd_name, 'APD50') && strcmp(s.cv_bar, 'speed on the surface (m/s)') && ...
    strcmp(s.header, 'Showing: 3-D processed (on the heart''s surface)') && strcmp(sx.name, 'cross') && ...
    strcmp(sx.cv_bar, 'image-plane speed (m/s)') && strcmp(s.csv_suffix, '_3d'), s.apd_name);
s1 = rabbit_viewer3d.source_set(R1.run_dir);
fid = fopen(fullfile(R.run_dir, 'outputs', 'reprojection', 'reprojection_manifest.json'), 'a');
fprintf(fid, ' ');
fclose(fid);
s2 = rabbit_viewer3d.source_set(R.run_dir);
check('V6c cross-check shown with the reason when 3-D is skipped or made for another projection', ...
    strcmp(s1.name, 'cross') && contains(s1.note, '3-D maps: not made (the mesh scale') && ...
    strcmp(s2.name, 'cross') && contains(s2.note, 'earlier projection'), [s1.note ' | ' s2.note]);
check('V6d fixed names', strcmp(L.app2d, '2-D (app)') && strcmp(L.cross, '2-D projected (cross-check)') && ...
    strcmp(L.d3, '3-D processed') && strcmp(L.speed_apparent, 'apparent speed on the surface (m/s), not CV') && ...
    isequal(L.views, {'View1', 'View2', 'View3', 'View4'}), '');

z = @(s) struct('seed', struct('zero', struct('zero', s)));
check('V6e seed line: same time only for a seed-anchored zero; nothing when not recorded', ...
    strcmp(rabbit_viewer3d.seed_sentence(z('seed-anchored to the 2-D map')), L.seed_same) && ...
    strcmp(rabbit_viewer3d.seed_sentence(z('start of averaged window')), L.seed_differs) && ...
    isempty(rabbit_viewer3d.seed_sentence(struct())) && isempty(rabbit_viewer3d.seed_sentence(R.run_dir)) && ...
    ~contains(L.align_status, 'seed'), '');

fprintf('probe_viewer3d: %d passed, %d failed\n', pass, fail);
if fail > 0, error('probe_viewer3d:failed', '%d checks failed', fail); end
end

function R = make_run(run_dir, o)
%% A synthetic run: two Views (ROI rows View2 View1, View2 lr-flipped), a flat mesh of one square per unbinned px
if ~isfield(o, 'no_om2d'), o.no_om2d = false; end
if ~isfield(o, 'no_3d'), o.no_3d = false; end
if ~isfield(o, 'skipped'), o.skipped = ''; end
proj = fullfile(run_dir, 'outputs', 'reprojection');
m3 = fullfile(proj, 'mesh3d');
mkdir(m3);
hw = [10 24]; b = 2; hwu = hw * b;
wv = hwu(2) / 2;                       % unbinned width of a View
fps = 1000; Lb = 400; zero = 20;
% Mesh: View row k is a plane of hwu(1) x wv squares, two triangles each
pts = zeros(0, 3); faces = zeros(0, 3);
rows = struct('row', {}, 'view', {}, 'view_name', {}, 'canvas_idx', {}, 'size', {}, 'B', {});
row_views = [2 1];
cell_rc = zeros(0, 2);                 % unbinned canvas (r, c) of each face
for k = 1:2
    v = row_views(k);
    [jj, ii] = meshgrid(1:wv, 1:hwu(1));
    npx = numel(ii);
    base = size(pts, 1);
    [X, Y] = meshgrid(0:wv, 0:hwu(1));
    pts = [pts; X(:) + (k - 1) * (wv + 5), Y(:), zeros(numel(X), 1)]; %#ok<AGROW>
    vid = @(r, c) base + c * (hwu(1) + 1) + r + 1;   % r, c from 0
    f0 = size(faces, 1);
    rr = zeros(2 * npx, 1); cc = rr; vv = rr;
    for p = 1:npx
        r = ii(p) - 1; c = jj(p) - 1;
        faces(end+1, :) = [vid(r, c) vid(r + 1, c) vid(r + 1, c + 1)]; %#ok<AGROW>
        faces(end+1, :) = [vid(r, c) vid(r + 1, c + 1) vid(r, c + 1)]; %#ok<AGROW>
        rr(2 * p - 1:2 * p) = p; cc(2 * p - 1:2 * p) = f0 + [2 * p - 1, 2 * p]; vv(2 * p - 1:2 * p) = 0.5;
    end
    % Canvas column: View1 left (identity), View2 right and lr-flipped in the operator frame
    if v == 1, col = jj(:); else, col = wv + (wv - jj(:) + 1); end
    cidx = sub2ind(hwu, ii(:), col);
    cell_rc = [cell_rc; kron([ii(:) col], [1; 1])]; %#ok<AGROW>
    rows(k).row = k;
    rows(k).view = v;
    rows(k).view_name = sprintf('View%d', v);
    rows(k).canvas_idx = uint32(cidx);
    rows(k).size = size(cidx);
    rows(k).B = [];                    % built below, once the face count is known
    rows(k).rr = rr; rows(k).cc = cc; rows(k).vv = vv;
end
nF = size(faces, 1);
for k = 1:2
    rows(k).B = sparse(rows(k).rr, rows(k).cc, rows(k).vv, numel(rows(k).canvas_idx), nF);
end
rows = rmfield(rows, {'rr', 'cc', 'vv'});
rb = ceil(cell_rc(:, 1) / b); cb = ceil(cell_rc(:, 2) / b);
act3 = 30 + cb + 0.01 * rb;            % constant on each binned block
none3 = rb == 1 & cb == 1;             % faces without a 3-D value (0 in the .cdf, class 0)
face_class = uint8(~none3);
apd3 = 150 + cb;
[CB, RB] = meshgrid(1:hw(2), 1:hw(1));
R.expect3 = 30 + CB + 0.01 * RB;
R.expect3(1, 1) = NaN;
act2 = 30 + CB;
act2(1:2, 1:3) = NaN;                  % six pixels without 2-D data
apd2 = 150 + CB; apd2(isnan(act2)) = NaN;
cv2 = 0.5 + 0 * CB; cv2(isnan(act2)) = NaN;
cv3c = 0.6 + 0 * CB;
t = (0:Lb - 1) / fps;
ap = @(ta, d) 1 ./ (1 + exp(-(1000 * t - ta) / 1.5)) .* (1 - 1 ./ (1 + exp(-(1000 * t - ta - d) / 8)));
% 2-D stack: every canvas pixel
stack = zeros(prod(hw), Lb, 'single');
for p = 1:prod(hw)
    stack(p, :) = 100 + 50 * ap(50 + CB(p), 150 + CB(p));
end
V3 = zeros(nF, Lb, 'single');
for f = 1:nF
    V3(f, :) = ap(50 + cb(f), apd3(f));
end
roi = false(hw); roi(3:6, 3:8) = true;
% File-rate ROI signal: five beats at 500 fps, doubled once
n_beats = 5; ff = 500; per = 200;
tf = (0:n_beats * per - 1) / ff;
one = interp1(t, double(mean(stack(roi(:), :), 1)), (0:per - 1) / ff, 'linear', 'extrap');
detect = repmat(one, 1, n_beats);
beats = struct('starts_final', 1 + ((0:n_beats - 1) * per) * 2, 'kept', true(1, n_beats), 'window_length', Lb, ...
    'n_doublings', 1, 'fps_before', ff, 'fps_after', 2 * ff);
% Files
write_ply(fullfile(proj, 'activation_projected.ply'), pts, faces);
write_cdf(fullfile(proj, 'activation_projected.cdf'), (act3 + 1) .* ~none3);
save(fullfile(proj, 'activation_confidence.mat'), 'face_class');
write_cdf(fullfile(proj, 'apd_projected.cdf'), apd3 + 2);
write_cdf(fullfile(proj, 'cv_projected.cdf'), 0.4 + 0 * act3);
face_series = V3; time_s = t;
save(fullfile(proj, 'om_video_projected.mat'), 'face_series', 'time_s', 'fps');
fid = fopen(fullfile(proj, 'reprojection_manifest.json'), 'w'); fprintf(fid, '{"schema":"x"}'); fclose(fid);
if ~o.no_om2d
    canvas_hw = hw; binning = b; activation = act2; apd = apd2; cv_speed = cv2;
    roi_masks = {roi}; seed_rc = [5 5]; seed_block = sub2ind(hw, 5, 5);
    time_s = t; stack_idx = (1:prod(hw))'; stack_raw = stack; video_normalisation = 3;
    detect_signal = detect; detect_time = tf; map_method = 'df/dt'; apd_percent = 50;
    rmp_method = 'pre'; index_shift_s = 0; zero_offset_ms = zero; limits = struct('cv', [0.2 0.9]);
    apd(end, end) = 2;                 % one outlier: the histogram axis leaves it out
    save(fullfile(m3, 'om2d.mat'), 'canvas_hw', 'binning', 'activation', 'apd', 'cv_speed', 'roi_masks', ...
        'seed_rc', 'seed_block', 'time_s', 'stack_idx', 'stack_raw', 'video_normalisation', 'detect_signal', ...
        'detect_time', 'beats', 'map_method', 'apd_percent', 'rmp_method', 'index_shift_s', 'zero_offset_ms', 'limits');
end
if ~o.no_3d
    write_ply(fullfile(m3, 'activation_3d.ply'), pts, faces);
    write_cdf(fullfile(m3, 'activation_3d.cdf'), act3 .* ~none3);
    write_cdf(fullfile(m3, 'apd_3d.cdf'), apd3 .* ~none3);
    % View weights in ROI-row columns (View2, View1); one View1 face left out
    view_weights = single([(1:nF)' <= nF / 2, (1:nF)' > nF / 2]);
    row_views = {'View2', 'View1'};
    dropped_view = zeros(nF, 1, 'uint8');
    fb = find(cell_rc(:, 2) <= wv & rb == 6 & cb == 4, 1);
    view_weights(fb, :) = 0;
    dropped_view(fb) = 1;
    save(fullfile(m3, 'confidence_3d.mat'), 'face_class', 'view_weights', 'row_views', 'dropped_view');
    write_cdf(fullfile(m3, 'cv_3d.cdf'), 0.7 + 0 * act3);
    canvas_hw = hwu; canvas_hw_binned = hw; binning = b; cv_image_plane_3d = cv3c;   % as the stage writes it
    save(fullfile(m3, 'align_3d.mat'), 'rows', 'canvas_hw', 'canvas_hw_binned', 'binning', 'cv_image_plane_3d');
    V_act = V3; V_apd = single([]); apd_uses_act_series = true; time_s = t; zero_offset_ms = zero;
    save(fullfile(m3, 'series_3d.mat'), 'V_act', 'V_apd', 'apd_uses_act_series', 'time_s', 'fps', 'zero_offset_ms');
    in_roi = roi(sub2ind(hw, rb, cb));
    sd = rb == 5 & cb == 5;
    roi3 = struct('face', find(in_roi), 'w', 0.5 * ones(nnz(in_roi), 1), 'averaged', [], ...
        'pre_average', 1.01 * detect);
    seed = struct('face', find(sd), 'w', 0.5 * ones(nnz(sd), 1));
    roi = roi3; fps_pre = ff; time_pre_s = tf; map_method = 'df/dt'; rmp_method = 'pre';
    save(fullfile(m3, 'signals_3d.mat'), 'roi', 'seed', 'fps_pre', 'time_pre_s', 'zero_offset_ms', 'map_method', ...
        'rmp_method');
    st = 'made'; why = '';
    if ~isempty(o.skipped), st = 'skipped'; why = o.skipped; end
    man = struct('schema', 'rabbit_mesh3d.manifest.v2', 'status', st, 'why', why, ...
        'projection_id', rabbit_mesh_cleanup.sha256_file(fullfile(proj, 'reprojection_manifest.json')), ...
        'apd_percent', 50);
    fid = fopen(fullfile(m3, 'mesh3d_manifest.json'), 'w'); fprintf(fid, '%s', jsonencode(man)); fclose(fid);
end
R.run_dir = run_dir;
R.pts = pts; R.faces = faces;
R.act3 = act3; R.zero_ms = zero; R.L = Lb; R.n_beats = n_beats;
R.cv_canvas = cv3c;
R.face_view1 = find(cell_rc(:, 2) <= wv & rb == 5 & cb == 4, 1);
R.face_left_out = find(cell_rc(:, 2) <= wv & rb == 6 & cb == 4, 1);
end

function ok = no_overlap(ax)
%% No two mark texts of the averaged-AP axes overlap (text extents, data units)
drawnow;
t = findall(ax, 'Type', 'text', '-regexp', 'Tag', '^viewer_ap_(apd|text)_');
ok = ~isempty(t);
for i = 1:numel(t)
    for j = i + 1:numel(t)
        a = t(i).Extent; b = t(j).Extent;
        ox = min(a(1) + a(3), b(1) + b(3)) - max(a(1), b(1));
        oy = min(a(2) + a(4), b(2) + b(4)) - max(a(2), b(2));
        if ox > 0 && oy > 0
            ok = false;
            fprintf('  overlap: "%s" and "%s"\n', t(i).String, t(j).String);
        end
    end
end
end

function write_ply(path, pts, faces)
fid = fopen(path, 'w');
fprintf(fid, 'ply\nformat ascii 1.0\nelement vertex %d\nproperty float x\nproperty float y\nproperty float z\n', size(pts, 1));
fprintf(fid, 'element face %d\nproperty list uchar int vertex_indices\nend_header\n', size(faces, 1));
fprintf(fid, '%g %g %g\n', pts');
fprintf(fid, '3 %d %d %d\n', (faces - 1)');
fclose(fid);
end

function write_cdf(path, v)
fid = fopen(path, 'wb');
fprintf(fid, 'header_lines=8\nnchannels=%d\ndelta-t=1.000000\nn_samples=1\nword_size=4\nevent=0\ndate=x\ndata_source=probe\n', numel(v));
fwrite(fid, single(v(:)), 'float32');
fclose(fid);
end
