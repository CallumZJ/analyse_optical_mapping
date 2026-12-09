function probe_virtual2d
%% Probe: 3-D to 2-D comparison (rabbit_virtual2d) and Compare with 3-D to 2-D on the AP tab
% Collin Snitchler
% 08.12.2026
% Needs two runs (not in the repository): a real run and the run made
% from its virtual recording, each with outputs/reprojection/mesh3d/om2d.mat
%   OM_V2D_REAL     the real run folder
%   OM_V2D_VIRTUAL  the virtual run folder
%   OM_V2D_EXPECT   optional JSON file with the published n, D_ms, U_ms, C_ms
% Unset: prints SKIP and returns. The two runs are only read: V4-V6 work
% on copies of the two om2d.mat files under tempdir
%   V1 compare runs on the two runs; more than 1000 shared pixels
%   V2 n, D_ms, U_ms, C_ms equal the expected ones (n exact, the rest
%      within 1e-9 ms); not run without OM_V2D_EXPECT
%   V3 zero gap == median of the per-pixel (map difference - upstroke-time
%      difference), recomputed here with a per-pixel loop and ismember
%   V4 link and linked; cached writes virtual2d_compare.mat and .json, a
%      second call reads the cache (same numbers), a newer om2d.mat remakes it
%   V5 AP tab built headless: checkbox and Zero... only with a link; ticked,
%      ROI 1 2-D and virtual curves, two APD histograms, Zero gap in the
%      note; unticked, the curves and histograms as before
%   V6 Zero... opens the window with the words and the per-pixel histogram;
%      it closes
% Usage: matlab -batch "addpath('<repo>/tests'); probe_virtual2d"
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
real_dir = getenv('OM_V2D_REAL');
virtual_dir = getenv('OM_V2D_VIRTUAL');
expect_file = getenv('OM_V2D_EXPECT');
om2d = @(d) fullfile(d, 'outputs', 'reprojection', 'mesh3d', 'om2d.mat');
if isempty(real_dir) || isempty(virtual_dir) || ~isfile(om2d(real_dir)) || ~isfile(om2d(virtual_dir))
    fprintf('SKIP probe_virtual2d: set OM_V2D_REAL and OM_V2D_VIRTUAL (runs with om2d.mat), optionally OM_V2D_EXPECT.\n');
    return;
end
pass = 0;
fail = 0;
skip = 0;
root = tempname;
mkdir(root);
old_headless = getenv('OM_APP_HEADLESS');
setenv('OM_APP_HEADLESS', '1');
old_visible = get(groot, 'DefaultFigureVisible');
set(groot, 'DefaultFigureVisible', 'off');
cleanup = onCleanup(@() restore(root, old_headless, old_visible));
t_all = tic;
L = rabbit_viewer3d.LABELS;

%% V1 compare
tic;
C = rabbit_virtual2d.compare(real_dir, virtual_dir);
record('V1 compare: shared pixels > 1000', C.n > 1000, ...
    sprintf('n %d, D %+.4f ms, U %+.4f ms, zero gap %+.4f ms, r %.3f / %.3f (%.1f s)', C.n, C.D_ms, C.U_ms, C.C_ms, ...
    C.corr_map_upstroke_real, C.corr_map_upstroke_virtual, toc));

%% V2 the published numbers
if ~isempty(expect_file) && isfile(expect_file)
    E = jsondecode(fileread(expect_file));
    tol = 1e-9;
    same = C.n == E.n && abs(C.D_ms - E.D_ms) <= tol && abs(C.U_ms - E.U_ms) <= tol && abs(C.C_ms - E.C_ms) <= tol;
    record('V2 n, D_ms, U_ms, C_ms equal the expected ones', same, ...
        sprintf('n %d/%d; D %.12g/%.12g; U %.12g/%.12g; C %.12g/%.12g', C.n, E.n, C.D_ms, E.D_ms, C.U_ms, E.U_ms, ...
        C.C_ms, E.C_ms));
else
    skip = skip + 1;
    fprintf('V2 SKIP set OM_V2D_EXPECT to a JSON file with n, D_ms, U_ms, C_ms\n');
end

%% V3 zero gap recomputed here
Or = load_om2d(om2d(real_dir));
Ov = load_om2d(om2d(virtual_dir));
ur = upstroke_loop(Or.time_s, Or.stack_raw);
uv = upstroke_loop(Ov.time_s, Ov.stack_raw);
ir = double(Or.stack_idx(:));
iv = double(Ov.stack_idx(:));
[in_v, where_v] = ismember(ir, iv);
pix = ir(in_v);
mr = Or.activation(pix);
mv = Ov.activation(pix);
du = uv(where_v(in_v)) - ur(in_v);
ok = isfinite(mr) & isfinite(mv);
gap = double(mv(ok) - mr(ok)) - du(ok);
c_here = median(gap);
record('V3 zero gap == median of the per-pixel (map difference - upstroke-time difference)', ...
    nnz(ok) == C.n && abs(c_here - C.C_ms) <= 1e-9 && abs(median(du(ok)) - C.U_ms) <= 1e-9, ...
    sprintf('here %.12g ms over %d px, compare %.12g ms over %d px', c_here, nnz(ok), C.C_ms, C.n));

%% V4 link and cache, on copies of the two om2d.mat
tmp_real = fullfile(root, 'real');
tmp_virtual = fullfile(root, 'virtual');
mkdir(fileparts(om2d(tmp_real)));
mkdir(fileparts(om2d(tmp_virtual)));
copyfile(om2d(real_dir), om2d(tmp_real));
copyfile(om2d(virtual_dir), om2d(tmp_virtual));
no_link = rabbit_virtual2d.linked(tmp_real);
[C0, why0] = rabbit_virtual2d.cached(tmp_real);
rabbit_virtual2d.link(tmp_real, tmp_virtual);
m3 = fileparts(om2d(tmp_real));
tic;
[C1, why1] = rabbit_virtual2d.cached(tmp_real);
t1 = toc;
tic;
C2 = rabbit_virtual2d.cached(tmp_real);
t2 = toc;
same_num = @(A, B) isstruct(A) && isstruct(B) && A.n == B.n && isequal([A.D_ms A.U_ms A.C_ms], [B.D_ms B.U_ms B.C_ms]);
J = struct();
if isfile(fullfile(m3, 'virtual2d_compare.json')), J = jsondecode(fileread(fullfile(m3, 'virtual2d_compare.json'))); end
record('V4a link: linked names the virtual run; no link before, cached [] with the reason', ...
    isempty(no_link) && isempty(C0) && contains(why0, 'no 3D to 2D run is linked') && ...
    strcmp(rabbit_virtual2d.linked(tmp_real), tmp_virtual), why0);
record('V4b cached: made and saved (.mat and .json), then read from the cache with the same numbers', ...
    isempty(why1) && ~C1.from_cache && C2.from_cache && same_num(C1, C2) && same_num(C1, C) && ...
    isfile(fullfile(m3, 'virtual2d_compare.mat')) && isfield(J, 'C_ms') && abs(J.C_ms - C.C_ms) < 1e-9, ...
    sprintf('made %.1f s, read %.1f s', t1, t2));
pause(1.5);   % file dates have one-second steps
copyfile(om2d(real_dir), om2d(tmp_real), 'f');
f = dir(om2d(tmp_real));
fc = dir(fullfile(m3, 'virtual2d_compare.mat'));
if f.datenum <= fc.datenum
    fileattrib(om2d(tmp_real), '+w');
    S0 = load(om2d(tmp_real));
    save(om2d(tmp_real), '-struct', 'S0', '-v7.3');
end
C3 = rabbit_virtual2d.cached(tmp_real);
record('V4c a newer om2d.mat remakes the cache', isstruct(C3) && ~C3.from_cache && same_num(C3, C), '');

%% V5 the AP tab
fig = figure('Position', [0 0 1500 900]);
tg = uitabgroup(fig);
tab0 = uitab(tg, 'Title', 'AP and APD (no link)');
rabbit_viewer3d.signals_tab(tab0, tmp_virtual, []);
record('V5a no link: no checkbox and no Zero... button', ...
    isempty(findobj(tab0, 'Tag', 'viewer_signals_virtual')) && isempty(findobj(tab0, 'Tag', 'viewer_signals_zero')), '');
tab = uitab(tg, 'Title', 'AP and APD');
rabbit_viewer3d.signals_tab(tab, tmp_real, []);
sa = getappdata(tab, 'viewer3d_signals');
box = findobj(tab, 'Tag', 'viewer_signals_virtual');
zb = findobj(tab, 'Tag', 'viewer_signals_zero');
record('V5b linked: checkbox (off) and Zero... beside the Signal popup', isscalar(box) && isscalar(zb) && ...
    strcmp(get(box, 'Style'), 'checkbox') && get(box, 'Value') == 0 && strcmp(get(box, 'String'), L.virtual_box) && ...
    strcmp(get(zb, 'String'), 'Zero...') && isscalar(findobj(tab, 'Tag', 'viewer_signals_popup')), '');
before = axes_state(sa);
set(box, 'Value', 1);
cb = get(box, 'Callback');
cb(box, []);
cur = findobj(sa.ap_ax, '-regexp', 'Tag', '^viewer_ap_curve_');
c2 = findobj(sa.ap_ax, 'Tag', 'viewer_ap_curve_2d');
cv = findobj(sa.ap_ax, 'Tag', 'viewer_ap_curve_virtual');
x_ok = isscalar(c2) && isscalar(cv) && max(abs(c2.XData - 1000 * C.ap_real.t)) < 1e-9 && ...
    max(abs(cv.XData - 1000 * C.ap_virtual.t)) < 1e-9 && strcmp(cv.LineStyle, '--');
record('V5c ticked: ROI 1 2D (app) and 3D to 2D (virtual) curves, ms from the window start, title', ...
    numel(cur) == 2 && x_ok && strcmp(sa.ap_ax.Title.String, L.virtual_title) && ...
    any(startsWith(sa.ap_ax.Legend.String, L.virtual)), sprintf('%d curves', numel(cur)));
hs = findobj(sa.hist_ax, '-regexp', 'Tag', '^viewer_hist_(2d|virtual)$');
md = findall(sa.hist_ax, 'Tag', 'viewer_hist_median_virtual');
fill2d = findall(sa.hist_ax, 'Tag', 'viewer_hist_fill_2d');
record('V5d ticked: APD histograms of both runs (share of map pixels), Raw to 2D filled, medians dashed', ...
    numel(hs) == 2 && isempty(findobj(sa.hist_ax, 'Tag', 'viewer_hist_3d')) && isscalar(md) && isscalar(fill2d) && ...
    isempty(findall(sa.hist_ax, 'Tag', 'viewer_hist_fill_virtual')) && ...
    abs(md.UserData - median(C.apd_virtual)) <= 2 && strcmp(md.LineStyle, '--'), ...
    sprintf('%d sets, %d fills, median style %s', numel(hs), numel(fill2d), get(md, 'LineStyle')));
note = get(sa.note, 'String');
L = rabbit_viewer3d.LABELS;
record('V5e ticked: the note says what 3D to 2D is, then the zero gap in one line', ...
    strcmp(note, [L.virtual_what ' ' rabbit_virtual2d.zero_line(C)]) && startsWith(note, '3D to 2D: '), note);
set(box, 'Value', 0);
cb(box, []);
after = axes_state(sa);
record('V5f unticked: curves, histograms, titles and note as before', isequal(before, after), '');

%% V6 Zero...
zc = get(zb, 'Callback');
zc(zb, []);
zf = findall(groot, 'Tag', 'viewer_virtual_zero_fig');
txt = '';
if isscalar(zf), txt = strjoin(cellstr(get(findobj(zf, 'Tag', 'viewer_virtual_zero_text'), 'String')), ' '); end
record('V6a Zero... opens the window: name, words, per-pixel histogram with the median', isscalar(zf) && ...
    strcmp(zf.Name, '3D to 2D: zero') && strcmp(zf.Visible, 'off') && contains(txt, 'Zero gap') && ...
    contains(txt, sprintf('%+.2f ms', C.C_ms)) && ~isempty(findall(zf, 'Tag', 'viewer_virtual_zero_hist')) && ...
    ~isempty(findall(zf, 'Tag', 'viewer_virtual_zero_median')), txt);
if isscalar(zf), close(zf); end
record('V6b the window closes', isempty(findall(groot, 'Tag', 'viewer_virtual_zero_fig')), '');
close(fig);

fprintf('PROBE_VIRTUAL2D RESULT: %d passed, %d failed, %d skipped (%.1f s)\n', pass, fail, skip, toc(t_all));
if fail ~= 0
    error('PROBE_FAIL probe_virtual2d');
end
fprintf('PROBE_OK probe_virtual2d %d/0\n', pass);

    function record(name, condition, detail)
        if condition
            pass = pass + 1;
            result = 'PASS';
        else
            fail = fail + 1;
            result = 'FAIL';
        end
        fprintf('%s %s %s\n', name, result, detail);
    end
end

function restore(root, old_headless, old_visible)
setenv('OM_APP_HEADLESS', old_headless);
set(groot, 'DefaultFigureVisible', old_visible);
delete(findall(groot, 'Tag', 'viewer_virtual_zero_fig'));
if exist(root, 'dir'), rmdir(root, 's'); end
end

function O = load_om2d(f)
O = load(f);
if isfield(O, 'om2d') && isstruct(O.om2d), O = O.om2d; end
end

function u = upstroke_loop(time_s, stack_raw)
% One column at a time: steepest rise, parabola vertex through its
% neighbours (centre kept off the ends, shift at most one sample)
t = double(time_s(:));
X = double(stack_raw);   % double, as the published figure's Python
if size(X, 1) ~= numel(t), X = X.'; end
dt = double(t(2) - t(1));
n = size(X, 1) - 1;
u = zeros(size(X, 2), 1);
for k = 1:size(X, 2)
    d = diff(X(:, k));
    [~, m] = max(d);
    j = min(max(m, 2), n - 1);
    den = d(j - 1) - 2 * d(j) + d(j + 1);
    shift = zeros(1, 1, 'like', den);
    if abs(den) > 1e-12, shift = 0.5 * (d(j - 1) - d(j + 1)) / den; end
    shift = min(max(shift, -1), 1);
    u(k) = ((double(m - 1) + double(shift)) + 0.5) * dt * 1000;
end
end

function s = axes_state(sa)
% Tags, data and words of the AP and histogram axes and the note
s = struct();
s.ap = curve_rows(sa.ap_ax, '^viewer_ap_curve_');
s.hist = curve_rows(sa.hist_ax, '^viewer_hist_');
s.ap_title = sa.ap_ax.Title.String;
s.ap_x = sa.ap_ax.XLabel.String;
s.hist_title = sa.hist_ax.Title.String;
s.hist_x = sa.hist_ax.XLabel.String;
s.hist_lim = xlim(sa.hist_ax);
s.note = get(sa.note, 'String');
if isempty(sa.ap_ax.Legend), s.legend = {}; else, s.legend = sa.ap_ax.Legend.String; end
end

function rows = curve_rows(ax, pattern)
h = findall(ax, '-regexp', 'Tag', pattern);
tags = get(h, {'Tag'});
[tags, o] = sort(tags);
h = h(o);
rows = struct('tag', tags, 'x', get(h, {'XData'}), 'y', get(h, {'YData'}));
end
