function probe_mesh3d_cv
%% Probe: 3-D CV on the surface and its outlier removal (rabbit_mesh3d_cv), on synthetic meshes
% Collin Snitchler
% 07.12.2026
%   C1  a plane wave on a curved surface (cylinder, r = 8 mm; around and
%       along it) and on a plane: Bayly speed on the surface within 2 %
%       (median of the faces inside the open edge), direction within 2 deg
%   C2  spikes planted below the global mean + 3 SD cut (synthetic): removed
%       by both tests (mean +- 2 SD, median +- 3 MAD), false removals <= 0.5 %
%   C3  reversed arrows (synthetic): removed only by the MAD option (direction)
%   C4  'none' removes nothing and says nothing
%   C5  the same field on a mesh with twice as many faces: removed area
%       within 5 % (MAD and SD)
%   C6  nearest: a value only where the whole disc has values and lies
%       inside the open edge; speed within 3 % on a plane
%   C7  near_simultaneous fires on a breakthrough, not on a plane wave
%   C8  sub-zero times left out only after a New zero > 0 (as 2-D), counted
%       (truncated discs at the open edge included); the activation_spread
%       block has the fields simultaneous_record_spread reads
%   C9  simultaneous (the fit's median-smoothed times and disc): a plane
%       wave at 2 m/s with 1 ms Gaussian time noise flagged on >= 90 % of
%       the faces, one at 0.6 m/s on <= 1 % (with and without the speed
%       rule); a collision line flagged by the fitted speed
%   C10 per-View record with view_cover / view_cos: overlap faces count in
%       both Views, weighted by area x cos (the 2-D rule's pixel area)
% The face geometry is made here with the fields of rabbit_mesh3d.geometry
% (centroids, normals, area, has_data, open_edge, dist_open_edge), so the
% probe does not need rabbit_mesh3d. No dataset needed.
% Usage: matlab -batch "addpath('<repo>/tests'); probe_mesh3d_cv" -noFigureWindows
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
results = struct('id', {}, 'ok', {}, 'detail', {});
t_all = tic;
pm = 0.129;                                         % mm per unbinned pixel
pmstr = char(177);                                  % the CV tab's plus-minus sign
set_b = struct('CV_settings', struct('method', 'Bayly Method', 'outlier_test', 'none', 'distance_max_mm', 3, ...
    'time_max_ms', 10, 'smooth_activation', true, 'activation_cut_ms', Inf, 'pixel_um_views', 258.9 * [1 1 1 1]), ...
    'outlier_window_px', 13, 's_med_mm', 0.2589, 'binning', 2);
px = struct('pm', pm);

%% C1
c = 0.6;                                            % mm/ms
ok1 = true; txt1 = {};
cases = {'cylinder', 's'; 'cylinder', 'z'; 'plane', 's'};
for k = 1:size(cases, 1)
    [G, S, Z, E] = make_mesh(cases{k, 1}, 0.25, 24, 8);
    if strcmp(cases{k, 2}, 's'), act = 40 + S / c; e_true = E.es; else, act = 40 + Z / c; e_true = E.ez; end
    t0 = tic;
    [sp, dr, rec] = rabbit_mesh3d_cv.bayly(G, act, set_b, px);
    tt = toc(t0);
    in = G.dist_open_edge > rec.disc_r_mm & isfinite(sp);
    m = median(sp(in));
    ang = acosd(min(1, abs(sum(dr(in, :) .* e_true(in, :), 2))));
    sgn = median(sum(dr(in, :) .* e_true(in, :), 2));
    ok1 = ok1 && abs(m / c - 1) < 0.02 && median(ang) < 2 && sgn > 0 && rec.binning == 2;
    txt1{end + 1} = sprintf('%s along %s: %.4f m/s (%+.2f %%), angle p50 %.2f p95 %.2f deg, %d faces, %.1f s', ...
        cases{k, 1}, cases{k, 2}, m, 100 * (m / c - 1), median(ang), prctile(ang, 95), nnz(in), tt); %#ok<AGROW>
end
% No binning recorded: from s_med over the faces' size (2)
s_nb = rmfield(set_b, 'binning');
[~, ~, rec_nb] = rabbit_mesh3d_cv.bayly(G, act, s_nb, px);
ok1 = ok1 && rec_nb.binning == 2;
txt1{end + 1} = sprintf('binning without a record: %d (%s)', rec_nb.binning, rec_nb.binning_source);
results = add(results, 'C1 Bayly: plane wave on a cylinder and a plane, speed within 2 %, along the wave', ok1, ...
    strjoin(txt1, '; '));

%% C2 (plane, speed ramp 0.3-3 m/s along s, +-2 % uniform noise, View by quarter for the zones)
rng(11, 'twister');
[G, S, Z] = make_mesh('plane', 0.25, 24, 0);
G.face_view = 1 + min(3, floor((S + 12) / 6));
[sp0, dr0] = ramp_field(S, 24);
r_out = rabbit_mesh3d_cv.outlier_radius(set_b, px, G);
plant = pick_spots(G, S, Z, sp0, r_out);
sp1 = sp0; sp1(plant) = 1.6 * sp1(plant);
w = G.area(isfinite(sp1));
mu = sum(w .* sp1(isfinite(sp1))) / sum(w);
txt2 = {sprintf('%d spikes (x1.6) at %.2f-%.2f m/s, below the global cut', numel(plant), min(sp1(plant)), max(sp1(plant)))};
ok2 = true;
for test = {sprintf('mean %s 2 SD', pmstr), sprintf('median %s 3 MAD, edges too', pmstr)}
    st = set_b; st.CV_settings.outlier_test = test{1};
    t0 = tic;
    [sp, ~, line, rec] = rabbit_mesh3d_cv.remove_outliers(sp1, dr0, G, st, px);
    tt = toc(t0);
    gone = isfinite(sp1) & ~isfinite(sp);
    n_false = nnz(gone) - nnz(gone(plant));
    below = max(sp1(plant)) < rec.global_cut_mm_per_ms;
    ok2 = ok2 && below && all(gone(plant)) && n_false <= 0.005 * nnz(isfinite(sp1));
    txt2{end + 1} = sprintf('%s: planted removed %d/%d, false %d (%.2f %%), global cut %.2f m/s (mean %.2f), %.1f s; "%s"', ...
        test{1}, nnz(gone(plant)), numel(plant), n_false, 100 * n_false / nnz(isfinite(sp1)), ...
        rec.global_cut_mm_per_ms, mu, tt, line); %#ok<AGROW>
end
results = add(results, 'C2 spikes below the global cut: removed by both tests, false removals <= 0.5 %', ok2, ...
    strjoin(txt2, '; '));

%% C3 (reversed arrows, speeds normal)
rev = pick_spots(G, S, Z, sp0, r_out);
dr3 = dr0; dr3(rev, :) = -dr3(rev, :);
st = set_b; st.CV_settings.outlier_test = sprintf('median %s 3 MAD, edges too', pmstr);
[sp_m, ~, ~, rec_m] = rabbit_mesh3d_cv.remove_outliers(sp0, dr3, G, st, px);
st.CV_settings.outlier_test = sprintf('mean %s 2 SD', pmstr);
sp_s = rabbit_mesh3d_cv.remove_outliers(sp0, dr3, G, st, px);
gm = ~isfinite(sp_m); gs = ~isfinite(sp_s);
ok3 = all(gm(rev)) && ~any(gs(rev)) && rec_m.n_direction >= numel(rev) && nnz(gm) - nnz(gm(rev)) <= 0.005 * numel(sp0);
results = add(results, 'C3 reversed arrows: removed by the MAD option (direction) only', ok3, ...
    sprintf('%d reversed: MAD removes %d (direction %d, speed %d, others %d), SD removes %d of them', numel(rev), ...
    nnz(gm(rev)), rec_m.n_direction, rec_m.n_speed, nnz(gm) - nnz(gm(rev)), nnz(gs(rev))));

%% C4
st = set_b; st.CV_settings.outlier_test = 'none';
[sp4, dr4, line4, rec4] = rabbit_mesh3d_cv.remove_outliers(sp1, dr3, G, st, px);
ok4 = isequaln(sp4, sp1) && isequaln(dr4, dr3) && isempty(line4) && rec4.n_removed == 0 && rec4.n_global == 0;
results = add(results, 'C4 none: nothing removed, no line', ok4, sprintf('removed %d, global %d, line "%s"', ...
    rec4.n_removed, rec4.n_global, line4));

%% C5 (patches of 0.5 mm radius at the same places, on a coarse and a fine mesh)
rng(5, 'twister');
[G5, S5, Z5] = make_mesh('plane', 0.25, 16, 0);
spots = pick_spots(G5, S5, Z5, ramp_field(S5, 16), r_out);
ctr = [S5(spots), Z5(spots)];
noise_seed = 21;
area_rm = zeros(2, 2); area_pl = zeros(1, 2); hit = zeros(2, 2); nfc = zeros(1, 2); tts = zeros(1, 2);
tests = {sprintf('median %s 3 MAD, edges too', pmstr), sprintf('mean %s 2 SD', pmstr)};
for m = 1:2
    h_mesh = [0.25, 0.25 / sqrt(2)];                % triangle side (mm): twice the faces on the second
    [Gm, Sm, Zm] = make_mesh('plane', h_mesh(m), 16, 0);
    rng(noise_seed, 'twister');
    [s5, d5] = ramp_field(Sm, 16);
    inp = false(size(s5));
    for k = 1:size(ctr, 1), inp = inp | hypot(Sm - ctr(k, 1), Zm - ctr(k, 2)) < 0.5; end
    s5(inp) = 1.6 * s5(inp);
    area_pl(m) = sum(Gm.area(inp));
    nfc(m) = numel(s5);
    t0 = tic;
    for k = 1:2
        st = set_b; st.CV_settings.outlier_test = tests{k};
        [~, ~, ~, rec] = rabbit_mesh3d_cv.remove_outliers(s5, d5, Gm, st, px);
        area_rm(m, k) = rec.area_mm2;
        hit(m, k) = sum(Gm.area(rec.removed & inp)) / area_pl(m);
    end
    tts(m) = toc(t0);
end
% Removed area as a share of the planted faces' area (the planted area itself
% depends on which centroids fall in the circle)
share = area_rm ./ area_pl';
rel = share(2, :) ./ share(1, :) - 1;
ok5 = all(abs(rel) <= 0.05);
results = add(results, 'C5 refined mesh: removed area (share of the planted area) within 5 %', ok5, sprintf(['%d patches; ' ...
    'planted %.2f vs %.2f mm^2; MAD removes %.3f vs %.3f of it (%+.1f %%; planted faces hit %.3f vs %.3f), ' ...
    'SD %.3f vs %.3f (%+.1f %%); %d vs %d faces; %.1f s vs %.1f s'], size(ctr, 1), area_pl(1), area_pl(2), ...
    share(1, 1), share(2, 1), 100 * rel(1), hit(1, 1), hit(2, 1), share(1, 2), share(2, 2), 100 * rel(2), ...
    nfc(1), nfc(2), tts(1), tts(2)));

%% C6 nearest (plane, 30 deg, a 1 mm hole at the centre)
[G6, S6, Z6] = make_mesh('plane', 0.25, 16, 0);
a6 = 30;
act6 = 40 + (S6 * cosd(a6) + Z6 * sind(a6)) / c;
hole = hypot(S6, Z6) < 1;
act6(hole) = NaN;
st = set_b; st.CV_settings.method = 'Nearest Neighbour';
[sp6, dr6, rec6] = rabbit_mesh3d_cv.nearest(G6, act6, st, px);
r6 = 3 * pm * 2 / sqrt(pi);
[~, d_hole] = knnsearch(G6.centroids(hole, :), G6.centroids);
has6 = isfinite(sp6);
viol = has6 & (d_hole <= r6 | G6.dist_open_edge <= r6);
should = isfinite(act6) & d_hole > r6 + 0.25 & G6.dist_open_edge > r6 + 0.25;
m6 = median(sp6(has6));
ang6 = median(acosd(min(1, dr6(has6, :) * [cosd(a6) sind(a6) 0]')));
ok6 = ~any(viol) && nnz(has6 & should) >= 0.99 * nnz(should) && abs(m6 / c - 1) < 0.03 && ang6 < 2 && ...
    abs(rec6.disc_r_mm - r6) < 1e-9;
results = add(results, 'C6 nearest: complete discs inside the open edge only; speed within 3 % on a plane', ok6, ...
    sprintf(['%.4f m/s (%+.2f %%), angle p50 %.2f deg; disc r %.3f mm; values %d, inside a hole/edge disc %d, ' ...
    'complete discs with a value %d/%d'], m6, 100 * (m6 / c - 1), ang6, rec6.disc_r_mm, nnz(has6), nnz(viol), ...
    nnz(has6 & should), nnz(should)));

%% C7 near_simultaneous
[G7, S7, Z7] = make_mesh('plane', 0.25, 16, 0);
rho = hypot(S7, Z7);
act_b = 40 + rho / 5;                               % breakthrough at 5 mm/ms
dir_b = [S7 ./ rho, Z7 ./ rho, zeros(size(rho))];
dir_b(rho < 0.1, :) = NaN;
[fl_b, spr_b] = rabbit_mesh3d_cv.near_simultaneous(G7, act_b, dir_b, r_out);
act_p = 40 + S7 / c;
dir_p = repmat([1 0 0], numel(S7), 1);
G7v = G7; G7v.face_view = 1 + min(3, floor((S7 + 8) / 4));
[fl_p, spr_p] = rabbit_mesh3d_cv.near_simultaneous(G7v, act_p, dir_p, r_out);
edge = G7.dist_open_edge <= r_out;
core = rho < 3 & rho >= 0.1;
fields = all(isfield(spr_p, {'views', 'iqr_ms', 'warn_below_ms', 'basis', 'share_area_pct', 'r_mm'}));
ok7 = nnz(fl_b & core) >= 0.9 * nnz(core) && ~any(fl_p) && spr_p.n_faces_tested > 0.95 * numel(S7) && ...
    fields && numel(spr_p.views) == 4 && isequal(spr_b.views, {''});
% The record reads back through the viewer's reader
[nm, iq, lim] = rabbit_reconstruction_tab.simultaneous_record_spread(struct('activation_spread', spr_p));
ok7 = ok7 && isequal(nm, spr_p.views) && isequaln(iq, spr_p.iqr_ms) && isequaln(lim, spr_p.warn_below_ms);
results = add(results, 'C7 near-simultaneous: fires on a breakthrough, not on a plane wave (edges included)', ok7, ...
    sprintf(['breakthrough: %d/%d core faces flagged, %.1f %% of the area; plane wave: %d flagged of %d tested ' ...
    '(%d at the open edge); per View IQR %s ms, limits %s ms'], nnz(fl_b & core), nnz(core), spr_b.share_area_pct, ...
    nnz(fl_p), spr_p.n_faces_tested, nnz(edge), mat2str(round(spr_p.iqr_ms, 1)), mat2str(round(spr_p.warn_below_ms, 1))));

%% C8 sub-zero rule (times_used is the prepare every fit uses)
a8 = S7 / c - 2;                                    % a breakthrough a little before the 2-D zero
nneg = nnz(a8 < 0);
s0 = set_b; s0.new_zero_ms = 0;
s2 = set_b; s2.new_zero_ms = 2;
sz = set_b; sz.zero = struct('new_zero_ms', 1);
sc = set_b; sc.CV_settings.activation_cut_ms = 5; sc.new_zero_ms = 0;
[u0, r0] = rabbit_mesh3d_cv.times_used(G7, a8, s0);
[u2, r2] = rabbit_mesh3d_cv.times_used(G7, a8, s2);
[~, rz] = rabbit_mesh3d_cv.times_used(G7, a8, sz);
[~, rn] = rabbit_mesh3d_cv.times_used(G7, a8, set_b);
[uc, rc] = rabbit_mesh3d_cv.times_used(G7, a8, sc);
l2 = rabbit_mesh3d_cv.cut_line(r2);
lc = rabbit_mesh3d_cv.cut_line(rc);
ok8 = nneg > 0 && nnz(isfinite(u0)) == numel(a8) && r0.n_negative == 0 && r0.n_below_zero_kept == nneg && ...
    r2.n_negative == nneg && ~any(u2 < 0) && rz.n_negative == nneg && rn.n_negative == nneg && ...
    contains(rn.subzero_rule, 'not given') && isempty(rabbit_mesh3d_cv.cut_line(r0)) && ...
    contains(l2, sprintf('%d faces', nneg)) && contains(l2, 'New zero 2') && ...
    rc.n_negative == 0 && rc.n_cut == nnz(a8 > 5) && ~any(uc > 5) && contains(lc, 'above 5 ms');
results = add(results, 'C8 sub-zero times: left out only after a New zero > 0 (2-D map >= 0 otherwise), counted', ok8, ...
    sprintf('%d sub-zero faces: no New zero kept %d, New zero 2 cut %d, zero record 1 cut %d, not given cut %d; "%s" / "%s"', ...
    nneg, r0.n_below_zero_kept, r2.n_negative, rz.n_negative, rn.n_negative, l2, lc));

%% C9 the flag on the speed's own inputs: 1 ms Gaussian time noise per face
[G9, S9] = make_mesh('plane', 0.25, 20, 0);
r_fit = 2 * set_b.CV_settings.distance_max_mm / sqrt(pi);
txt9 = {};
fr = struct();
for cc = [2 0.6]
    rng(9, 'twister');
    a9 = 40 + S9 / cc + randn(size(S9));
    [sp9, d9] = rabbit_mesh3d_cv.bayly(G9, a9, set_b, px);
    [fl9, spr9] = rabbit_mesh3d_cv.simultaneous(G9, a9, d9, set_b, px);
    fl9s = rabbit_mesh3d_cv.simultaneous(G9, a9, d9, set_b, px, sp9);
    % The old rule for comparison: raw times over the outlier disc
    fl_old = rabbit_mesh3d_cv.near_simultaneous(G9, rabbit_mesh3d_cv.times_used(G9, a9, set_b), d9, r_out);
    in = G9.dist_open_edge > r_fit & all(isfinite(d9), 2);
    key = sprintf('c%d', round(10 * cc));
    fr.(key) = [nnz(fl9 & in), nnz(fl9s & in)] / nnz(in);
    txt9{end + 1} = sprintf(['%.1f m/s: flagged %.1f %% of %d faces, with the speed rule %.1f %% (raw times over ' ...
        '%.2f mm, as before: %.1f %%); Bayly median %.2f m/s'], cc, 100 * fr.(key)(1), nnz(in), 100 * fr.(key)(2), ...
        r_out, 100 * nnz(fl_old & in) / nnz(in), median(sp9(in), 'omitnan')); %#ok<AGROW>
end
% A collision line (two waves at 0.6 m/s meeting at S = 0): the spread
% does not fire there, the runaway fitted speed does
rng(9, 'twister');
ac = 40 + abs(S9) / 0.6;
[spc9, dc9] = rabbit_mesh3d_cv.bayly(G9, ac, set_b, px);
flc0 = rabbit_mesh3d_cv.simultaneous(G9, ac, dc9, set_b, px);
[flc, sprc, flc_sp] = rabbit_mesh3d_cv.simultaneous(G9, ac, dc9, set_b, px, spc9);   % flc_sp: the spread part alone
line9 = abs(S9) < 0.2 & G9.dist_open_edge > r_fit & isfinite(spc9);
far9 = abs(S9) > r_fit + 0.5 & G9.dist_open_edge > r_fit & isfinite(spc9);
ok9 = all(fr.c20 >= 0.9) && all(fr.c6 <= 0.01) && abs(spr9.r_mm - r_fit) < 1e-9 && ...
    contains(spr9.basis, 'median-smoothed') && nnz(flc & line9) >= 0.9 * nnz(line9) && ~any(flc & far9) && ...
    sprc.n_flagged_speed > 0 && contains(sprc.basis, 'fitted speed') && isequal(flc_sp, flc0);
txt9{end + 1} = sprintf(['collision line: %d/%d faces flagged with the speed rule (spread only %d; Bayly median ' ...
    '%.1f m/s there), %d of %d faces away from it'], nnz(flc & line9), nnz(line9), nnz(flc0 & line9), ...
    median(spc9(line9)), nnz(flc & far9), nnz(far9));
results = add(results, ['C9 near-simultaneous on the fit''s times and disc (and its speed): 2 m/s flagged, 0.6 m/s ' ...
    'not (1 ms noise), collision line flagged'], ok9, strjoin(txt9, '; '));

%% C10 per View as 2-D: every face a View sees, weighted by area x cos
[G10, S10] = make_mesh('plane', 0.25, 16, 0);
a10 = 40 + S10 / c;
cvr = [S10 < 2, S10 > -2, false(numel(S10), 2)];   % View1 and View2 overlap on |S| < 2 mm
G10.view_cover = cvr;
G10.view_cos = [ones(numel(S10), 1), 0.5 * ones(numel(S10), 1), zeros(numel(S10), 2)];
[~, spc] = rabbit_mesh3d_cv.near_simultaneous(G10, a10, repmat([1 0 0], numel(S10), 1), r_out);
ar_x = [sum(G10.area(cvr(:, 1))), 0.5 * sum(G10.area(cvr(:, 2)))];
iq_x = [diff(prctile(a10(cvr(:, 1)), [25 75])), diff(prctile(a10(cvr(:, 2)), [25 75]))];
lim_x = sqrt(ar_x) / rabbit_reconstruction_tab.SIMULTANEOUS_SPEED_MM_PER_MS;
G10f = rmfield(G10, {'view_cover', 'view_cos'});
[~, vw] = max(G10.view_cover .* G10.view_cos, [], 2);
G10f.face_view = vw;
[~, spf] = rabbit_mesh3d_cv.near_simultaneous(G10f, a10, repmat([1 0 0], numel(S10), 1), r_out);
ok10 = all(abs(spc.iqr_ms(1:2) ./ iq_x - 1) < 0.02) && all(abs(spc.warn_below_ms(1:2) ./ lim_x - 1) < 1e-9) && ...
    all(isnan(spc.iqr_ms(3:4))) && contains(spc.view_basis, 'as the 2-D rule') && ...
    contains(spf.view_basis, 'approximate');
results = add(results, 'C10 per-View record: overlap faces in both Views, pixel area (area x cos), as 2-D', ok10, ...
    sprintf(['IQR %s ms (expected %s), limits %s ms (expected %s); largest-weight View only: IQR %s, limits %s ' ...
    '("approximate")'], mat2str(round(spc.iqr_ms(1:2), 2)), mat2str(round(iq_x, 2)), ...
    mat2str(round(spc.warn_below_ms(1:2), 2)), mat2str(round(lim_x, 2)), mat2str(round(spf.iqr_ms(1:2), 2)), ...
    mat2str(round(spf.warn_below_ms(1:2), 2))));

%% Summary
n_pass = sum([results.ok]);
for k = 1:numel(results)
    if results(k).ok, tag = 'PASS'; else, tag = 'FAIL'; end
    fprintf('%s %s: %s\n', tag, results(k).id, results(k).detail);
end
fprintf('\nPROBE_MESH3D_CV RESULT: %d passed, %d failed (%.0f s)\n', n_pass, numel(results) - n_pass, toc(t_all));
if n_pass ~= numel(results)
    error('probe_mesh3d_cv:Failed', '%d check(s) failed.', numel(results) - n_pass);
end
fprintf('PROBE_OK probe_mesh3d_cv %d/0\n', n_pass);
end

function results = add(results, id, ok, detail)
results(end + 1) = struct('id', id, 'ok', logical(ok), 'detail', detail);
end

function [G, S, Z, E] = make_mesh(kind, h, L, R)
%% A square L x L mm patch, triangles of side h: a plane (z = 0) or a cylinder of radius R (axis along y)
% S, Z: each face's surface coordinates (arc length around, along the axis);
% E.es, E.ez: the unit tangents along S and Z at each face. The fields of
% rabbit_mesh3d.geometry: centroids, normals (one sign: outward), area,
% has_data, open_edge, dist_open_edge.
n = round(L / h) + 1;
[sg, zg] = meshgrid(linspace(-L / 2, L / 2, n));
if strcmp(kind, 'plane')
    P = [sg(:), zg(:), zeros(numel(sg), 1)];
else
    P = [R * sin(sg(:) / R), zg(:), R * cos(sg(:) / R)];
end
id = reshape(1:n * n, n, n);
a = id(1:end - 1, 1:end - 1); b = id(2:end, 1:end - 1); c = id(1:end - 1, 2:end); d = id(2:end, 2:end);
F = [a(:) b(:) d(:); a(:) d(:) c(:)];
C = (P(F(:, 1), :) + P(F(:, 2), :) + P(F(:, 3), :)) / 3;
Nc = cross(P(F(:, 2), :) - P(F(:, 1), :), P(F(:, 3), :) - P(F(:, 1), :), 2);
area = vecnorm(Nc, 2, 2) / 2;
N = Nc ./ vecnorm(Nc, 2, 2);
if mean(N(:, 3)) < 0, N = -N; end                   % one global sign: outward (+z)
% Open edge: a face with an edge no other face shares
Ed = sort([F(:, [1 2]); F(:, [2 3]); F(:, [3 1])], 2);
[~, ~, ie] = unique(Ed, 'rows');
cnt = accumarray(ie, 1);
nf = size(F, 1);
open_edge = any(reshape(cnt(ie) == 1, nf, 3), 2);
[~, dE] = knnsearch(C(open_edge, :), C);
G = struct('centroids', C, 'normals', N, 'area', area, 'has_data', true(nf, 1), 'open_edge', open_edge, ...
    'dist_open_edge', dE);
if strcmp(kind, 'plane')
    S = C(:, 1); Z = C(:, 2);
    E.es = repmat([1 0 0], nf, 1);
else
    S = R * atan2(C(:, 1), C(:, 3)); Z = C(:, 2);
    E.es = [cos(S / R), zeros(nf, 1), -sin(S / R)];
end
E.ez = repmat([0 1 0], nf, 1);
end

function [sp, dr] = ramp_field(S, L)
%% Speed 0.3-3 m/s along S (patch side L) with +-2 % uniform noise; direction along S
sp = (0.3 + 2.7 * (S + L / 2) / L) .* (1 + 0.02 * (2 * rand(size(S)) - 1));
dr = repmat([1 0 0], numel(S), 1);
end

function f = pick_spots(G, S, Z, sp, r)
%% About 30 interior faces, 2r apart, where the speed is 1.0-2.2 m/s
f = [];
cand = find(G.dist_open_edge > r + 0.5 & sp > 1.0 & sp < 2.2);
cand = cand(randperm(numel(cand)));
for k = cand'
    if isempty(f) || all(hypot(S(f) - S(k), Z(f) - Z(k)) > 2 * r + 0.2), f(end + 1, 1) = k; end %#ok<AGROW>
    if numel(f) >= 30, break; end
end
end
