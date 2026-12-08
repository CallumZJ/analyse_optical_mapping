function probe_mesh3d_engine
%% Probe: rabbit_mesh3d, the 3-D processing engine, on synthetic meshes, cameras and traces
% Collin Snitchler
% 07.12.2026
% Checks E1 to E15:
%   E1  source_split_flip equals split_canvas + flips (synthetic canvas made
%       as apply_regions makes it; the real paced canvas too when
%       OM_TEST_MESH3D_CANVAS and OM_TEST_MESH3D_ROI are set)
%   E2  binning_variance: 0.75 (b = 2) and 4/3 (b = 3)
%   E3  variance-matched surface Gaussian on a plane: impulse variance within
%       2 % of kernel2d_variance x p^2 (3 x 3 sigma 0.5; 5 x 5 sigma 1)
%   E3b binning fold-in: the operator's variance plus the fold kernel's
%       within 5 % of the binned pixel's (imresize row + pixel box), and the
%       same end to end from one source pixel
%   E4  disc mean and disc median on a plane (area pi r^2, linear field kept,
%       spikes removed, equal weights give MATLAB's median)
%   E5  footprint of a 4 x 4 pixel block seen head-on: its area within 2 %,
%       pixel-equal weights
%   E6  average_beats equals beat_averaging's maths (exact)
%   E7  each activation method equals the app's code (identical samples;
%       alignsignals and the skip rule)
%   E8  APD equals the app's APD per RMP method; y(t_end) is the 80 % level
%   E9  zero: the seed gets act2d_at_seed; a NaN seed falls back, recorded
%   E9b cross-correlation with one far-early face (index shift < 1): the APD
%       map is kept and the other faces' APD hardly moves
%   E10 F/F0 blend: halving one View's counts moves the activation by
%       median <= 0.1 ms, p99 <= 0.5 ms (two Views, a 3 ms View offset;
%       synthetic); one View's own series blend back to the projection;
%       E10c the same with a dark offset added to the dimmed View
%   E11 pixel_sizes: p = z scale / f; smoothing class / sqrt(cos), capped at 75 deg
%   E12 source_reader equals the app's loaded frames (small FITS, partial
%       load, row flip, polarity flip, a changed file refused)
%   E13 winding normals: one global sign on closed and open meshes; zero
%       normals guarded
%   E14 pre_average / on_average on a small recipe (order, log, no NaN made);
%       E14b the step log in plain words (menu names, no engine terms)
%   E15 back-projection: a face quantity lands on the pixels that see it
% Usage: matlab -batch "addpath('<repo>/tests'); probe_mesh3d_engine"
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
addpath(fullfile(repo_dir, 'tests', 'helpers'));
pass = 0;
fail = 0;
root = tempname;
mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's'));
t_all = tic;

%% E1 source_split_flip == split_canvas + flips
rng(1);
src = rand(50, 300);
bounds = [1 81 40 140; 3 151 44 205; 1 1 45 70; 2 221 41 290];   % ROI rows: view2; view3; view1; view4
canvas = assemble_rot3(src, bounds);
fr = [true false true false];
vf = {'none', 'lr', 'ud', 'lrud'};
geo = struct('bounds', bounds, 'flip_rows', fr, 'view_flips', {vf}, 'src_hw', size(src));
A = rabbit_mesh3d.source_split_flip(src, geo);
B = rabbit_rhythm_reproject.cv_split_flip(canvas, bounds, 3, fr, vf);
record('E1 source_split_flip == split_canvas + FlipRows + ViewFlips (synthetic, rotation 3)', ...
    all(cellfun(@isequal, A(:), B(:))), sprintf('%d ROI rows', numel(A)));
cmat = om_test_getenv('OM_TEST_MESH3D_CANVAS');
rjson = om_test_getenv('OM_TEST_MESH3D_ROI');
if ~isempty(cmat) && isfile(cmat) && ~isempty(rjson) && isfile(rjson)
    m = matfile(cmat);
    c1 = m.canvas(:, :, 1);
    f1 = m.frame1;
    j = jsondecode(fileread(rjson));
    gr = struct('bounds', double(j.region_bounds_src), 'flip_rows', fr, 'view_flips', {vf});
    A = rabbit_mesh3d.source_split_flip(f1, gr);
    B = rabbit_rhythm_reproject.cv_split_flip(c1, double(j.region_bounds_src), j.rotation, fr, vf);
    record('E1 real paced canvas: source crops == split canvas', ...
        all(cellfun(@(a, b) isequal(single(a), single(b)), A(:), B(:))), ...
        sprintf('canvas %dx%d, frame %dx%d, rotation %d', size(c1, 1), size(c1, 2), size(f1, 1), size(f1, 2), j.rotation));
else
    fprintf('E1 real canvas SKIP (OM_TEST_MESH3D_CANVAS / OM_TEST_MESH3D_ROI not set)\n');
end

%% E2 binning variance
v2 = rabbit_mesh3d.binning_variance(2);
v3 = rabbit_mesh3d.binning_variance(3);
record('E2 binning_variance(2) == 0.75, (3) == 4/3', abs(v2 - 0.75) < 1e-9 && abs(v3 - 4 / 3) < 1e-9, ...
    sprintf('%.12f, %.12f', v2, v3));

%% E3 variance-matched surface Gaussian on a plane
[pts, faces] = plane_mesh(1.2, 48);
G = rabbit_mesh3d.geometry(pts, faces);
i0 = centre_face(G);
pp = 0.26;
msg = '';
ok = true;
for cfg = {[3 0.5], [5 1]}
    n = cfg{1}(1); s2 = cfg{1}(2);
    v2d = rabbit_mesh3d.kernel2d_variance('gaussian', n, s2);
    r = n * pp / sqrt(pi);
    sg = rabbit_mesh3d.gauss_sigma_for_variance(v2d * pp ^ 2, r);
    K = rabbit_mesh3d.kernel(G, 'gauss', r, sg);
    vm = impulse_var(G, K(:, i0), i0);
    err = vm / (v2d * pp ^ 2) - 1;
    ok = ok && abs(err) < 0.02;
    msg = sprintf('%s n %d sigma %g: var_2d %.4f px^2, surface %.5f vs %.5f mm^2 (%+.2f %%);', msg, n, s2, ...
        v2d, vm, v2d * pp ^ 2, 100 * err);
end
record('E3 surface Gaussian: impulse variance within 2 % of the 2-D kernel''s', ok, msg);
v33 = rabbit_mesh3d.kernel2d_variance('gaussian', 3, 0.5);
record('E3 kernel2d_variance(gaussian, 3, 0.5) = 0.214 (the app''s renormalised kernel)', ...
    abs(v33 - 0.2130) < 1e-3, sprintf('%.4f', v33));

%% Head-on camera over a plane (p = 0.13 mm), operator op0
p_mm = 0.13;
D = 100;
f = D / p_mm;
nr = 40;
cam1 = make_cam([0 0 D], [0 1 0], f, nr, nr);
[pts_h, faces_h] = plane_mesh(0.8, 80);   % fine: E5, E15
Gh = rabbit_mesh3d.geometry(pts_h, faces_h);
[pts_c, faces_c] = plane_mesh(1.2, 60);   % coarse: E3b, E11
Gc = rabbit_mesh3d.geometry(pts_c, faces_c);
opc = rabbit_multiview_projection.build({ones(nr)}, cam1, pts_c, faces_c, Gc.centroids, Gc.normals, struct());
opc.cams = cam1;
pxc = rabbit_mesh3d.pixel_sizes(opc, Gc);
op1 = rabbit_multiview_projection.build({ones(nr)}, cam1, pts_h, faces_h, Gh.centroids, Gh.normals, struct());
op1.cams = cam1;
geo1 = struct('bounds', [1 1 nr nr], 'flip_rows', false, 'view_flips', {{'none'}}, 'src_hw', [nr nr]);

%% E3b binning fold-in
vf_fold = max(0, (rabbit_mesh3d.binning_variance(2) + 1 / 12) * pxc.pp .^ 2 - pxc.var_op_pp);
rr = 3 * sqrt(vf_fold);
sgf = rabbit_mesh3d.gauss_sigma_for_variance(vf_fold, rr);
Kf = rabbit_mesh3d.kernel(Gc, 'gauss', rr, sgf);
i1 = centre_face(Gc);
vk = impulse_var(Gc, Kf(:, i1), i1);
tot = pxc.var_op_pp(i1) + vk;
vt = (0.75 + 1 / 12) * p_mm ^ 2;
% End to end, for the record: one source pixel through the operator and the fold
pix = sub2ind([nr nr], 20, 20);
y = Kf * full(opc.M(:, pix));
ve = impulse_var_at(Gc, y, pix_centre(cam1, 20, 20));
record('E3b binning fold-in: operator + fold variance, and end to end, within 5 % of (0.75 + 1/12) p^2', ...
    abs(tot / vt - 1) < 0.05 && abs(ve / vt - 1) < 0.05, sprintf(['var_op %.5f + fold %.5f = %.5f vs %.5f mm^2 ' ...
    '(%+.1f %%); end to end from one pixel %.5f mm^2 (%+.1f %%)'], pxc.var_op_pp(i1), vk, tot, vt, ...
    100 * (tot / vt - 1), ve, 100 * (ve / vt - 1)));

%% E4 disc mean / median on a plane
r = 0.3;
nb = rabbit_mesh3d.disc(G, r, 0);
inner = G.dist_open_edge > r + 0.05;
ar = accumarray(nb.i, G.area(nb.j), [G.nF 1]);
aerr = ar(inner) / (pi * r ^ 2) - 1;
lin = 2 * G.centroids(:, 1) + 3 * G.centroids(:, 2);
Kb = rabbit_mesh3d.kernel(G, 'box', r, []);
yb = Kb * lin;
spk = lin;
rng(2);
hit = randperm(G.nF, round(0.01 * G.nF));
spk(hit) = 100;
ym = rabbit_mesh3d.disc_median(G, spk, r);
q = find(inner, 200);
eqm = arrayfun(@(k) double(single(median(spk(nb.j(nb.i == k))))) == double(ym(k)), q);
record('E4 disc: area pi r^2, box keeps a linear field, median removes spikes and equals MATLAB''s median', ...
    max(abs(aerr)) < 0.03 && max(abs(yb(inner) - lin(inner))) < 0.02 && ...
    max(abs(double(ym(inner)) - lin(inner))) < 0.1 && all(eqm), ...
    sprintf('area err max %.2f %%, box max err %.4f, median max err %.3f, %d/%d equal to median()', ...
    100 * max(abs(aerr)), max(abs(yb(inner) - lin(inner))), max(abs(double(ym(inner)) - lin(inner))), nnz(eqm), numel(eqm)));

%% E5 footprint of a pixel block, head-on
[cc, rr] = meshgrid(19:22, 19:22);
fp = rabbit_mesh3d.footprint(op1, Gh, {[rr(:) cc(:)]}, geo1);
blk = 16 * p_mm ^ 2;
fpl = rabbit_mesh3d.footprint(op1, Gh, {sub2ind([nr nr], rr(:), cc(:))}, geo1);
record('E5 footprint: the block''s surface area within 2 %, pixel-equal weights (sum = pixels)', ...
    abs(fp.area_mm2 / blk - 1) < 0.02 && abs(sum(fp.w) - 16) < 1e-9 && isequal(fp.face, fpl.face), ...
    sprintf('%.4f vs %.4f mm^2 (%+.2f %%), sum w %.6f, %d faces', fp.area_mm2, blk, ...
    100 * (fp.area_mm2 / blk - 1), sum(fp.w), numel(fp.face)));

%% E15 back-projection: the centroid x of each face back on the pixels
Bk = rabbit_mesh3d.backprojection(op1, Gh, 1);
img = rabbit_mesh3d.backproject_image(Bk, Gh.centroids(:, 1));
[pc, pr] = meshgrid(1:nr, 1:nr);
xw = (pc - nr / 2 - 0.5) / f * D;   % pixel centres on the plane (x)
yw = (pr - nr / 2 - 0.5) / f * D;
okp = isfinite(img) & abs(xw) < 0.6 & abs(yw) < 0.6;
record('E15 back-projection: a face quantity lands on the pixels that see it', ...
    nnz(okp) > 50 && max(abs(img(okp) - xw(okp))) < 0.5 * p_mm, ...
    sprintf('%d px, max |x - pixel centre| %.4f mm', nnz(okp), max(abs(img(okp) - xw(okp)))));

%% E11 pixel sizes on synthetic cameras
camt = make_cam(D * [sind(40) 0 cosd(40)], [0 1 0], f, nr, nr);
camt.scale = [1.1 0.9];
opt = rabbit_multiview_projection.build({ones(nr)}, camt, pts_c, faces_c, Gc.centroids, Gc.normals, struct('MinEdgeEdge', 0));
opt.cams = camt;
pxt = rabbit_mesh3d.pixel_sizes(opt, Gc);
a = opt.weights(:, 1) > 0;
zt = (Gc.centroids - camt.centre(:)') * camt.R(3, :)';
pe = zt * sqrt(1.1 * 0.9) / f;
c40 = cosd(opt.theta(:, 1));
ok1 = max(abs(pxt.p_fv(a, 1) - pe(a))) < 1e-12 && max(abs(pxt.pp(a) - pe(a) ./ sqrt(c40(a)))) < 1e-12 && ...
    max(abs(pxt.pm(a) - pe(a))) < 1e-12;
cam80 = make_cam(D * [sind(80) 0 cosd(80)], [0 1 0], f, nr, nr);
op80 = rabbit_multiview_projection.build({ones(nr)}, cam80, pts_c, faces_c, Gc.centroids, Gc.normals, struct('MinEdgeEdge', 0));
op80.cams = cam80;
px80 = rabbit_mesh3d.pixel_sizes(op80, Gc);
a8 = op80.weights(:, 1) > 0 & op80.theta(:, 1) > 75;
ok2 = nnz(a8) > 0 && max(abs(px80.pp(a8) - px80.pm(a8) / sqrt(cosd(75)))) < 1e-12;
record('E11 pixel_sizes: p = z scale / f; pp = p / sqrt(cos theta), capped at 75 deg', ok1 && ok2, ...
    sprintf('40 deg: %d faces, p median %.4f mm, pp %.4f; 80 deg: %d capped faces, pp/pm %.4f', nnz(a), ...
    median(pxt.p_fv(a, 1)), median(pxt.pp(a)), nnz(a8), median(px80.pp(a8) ./ px80.pm(a8))));

%% E6 average_beats == beat_averaging
rng(3);
st = rand(5, 4, 90) * 100;
locs = [3 31 58 85 112 139];   % on the doubled axis
first = 1; last = 5; deleted = 3; ap = 1;
Lb = ap * min(diff(locs(first:last)));
ba = ba_average(st, locs, first, last, deleted, ap, 1);
Xs = single(reshape(st, [], 90));
beats = struct('starts_final', locs, 'L', Lb, 'n_doublings', 1, 'first_beat', first, 'last_beat', last, ...
    'ap_length', ap, 'deleted_beats', deleted);
[Xa, ta] = rabbit_mesh3d.average_beats(Xs, beats, 500);
beats.kept = setdiff(first:ap:last, deleted);
Xb = rabbit_mesh3d.average_beats(Xs, rmfield(beats, {'first_beat', 'last_beat', 'ap_length', 'deleted_beats'}), 500);
record('E6 average_beats == beat_averaging maths (doubling, windows, deleted beat, nanmean)', ...
    isequaln(Xa, single(reshape(ba, [], Lb))) && isequaln(Xa, Xb) && abs(1 / (ta(2) - ta(1)) - 1000) < 1e-6, ...
    sprintf('L %d, max |diff| %.3g', Lb, max(abs(double(Xa(:)) - reshape(ba, [], 1)))));

%% E7 activation methods == the app's code
fps = 2000;
[stk, sr, sc] = synth_stack(fps);
[H, W, L] = size(stk);
Vf = reshape(stk, H * W, L);
seed = squeeze(stk(sr, sc, :));
ok = true;
msg = '';
[a_app, ~] = app_dfdt(stk, fps, 50);
[a3, i3] = rabbit_mesh3d.activation(Vf, seed, 'df/dt', 50, fps, 10);
ok = ok && isequaln(a3, a_app(:));
msg = [msg sprintf('df/dt %d px; ', nnz(isfinite(a3)))];
a_app = app_peak(stk, fps);
a3p = rabbit_mesh3d.activation(Vf, seed, 'peak', 50, fps, 10);
ok = ok && isequaln(a3p, a_app(:));
msg = [msg sprintf('peak %d px; ', nnz(isfinite(a3p)))];
stx = stk;
stx(2, 2, 7) = NaN;                       % skipped (a NaN), as the app
[a_app, si_app, ish_app] = app_xcorr(stx, fps, 50, sr, sc);
[a3x, i3x] = rabbit_mesh3d.activation(reshape(stx, H * W, L), seed, 'cross-correlation', 50, fps, 10);
okx = isequaln(i3x.act_app, a_app(:)) && isequaln(i3x.start_indices, si_app(:)) && i3x.index_shift == ish_app;
ok = ok && okx;
msg = [msg sprintf('xcorr %d px (skipped %d), index shift %d; ', nnz(isfinite(a3x)), i3x.n_skipped, i3x.index_shift)];
for rmp = [1 3]
    [a_app, si_app] = app_midpoint(stx, fps, 50, sr, sc, rmp);
    [~, i3m] = rabbit_mesh3d.activation(reshape(stx, H * W, L), seed, 'mid-point', 50, fps, 10, rmp);
    ok = ok && isequaln(i3m.act_app, a_app(:)) && isequaln(i3m.start_indices, si_app(:));
    msg = [msg sprintf('mid-point rmp %d %d px; ', rmp, nnz(isfinite(i3m.act_app)))]; %#ok<AGROW>
end
record('E7 activation per method == the app''s code (identical samples, skip rule)', ok, msg);

%% E8 APD == the app's APD per RMP method
ok = true;
msg = '';
for meth = {'df/dt', 'cross-correlation'}
    if strcmp(meth{1}, 'df/dt'), inf8 = i3; else, inf8 = i3x; end
    st8 = stk;
    if strcmp(meth{1}, 'cross-correlation'), st8 = stx; end
    for rmp = 1:4
        a_app = app_apd(st8, fps, inf8.start_indices, inf8.act_app, inf8.index_shift, ...
            strcmp(meth{1}, 'cross-correlation'), 80, rmp);
        a3 = rabbit_mesh3d.apd(reshape(st8, H * W, L), inf8, 80, rmp, fps);
        same = isequaln(a3, a_app(:));
        ok = ok && same;
        same_word = 'same';
        if ~same, same_word = 'DIFFERS'; end
        msg = [msg sprintf('%s rmp %d: %d px median %.2f ms (%s); ', meth{1}, rmp, nnz(isfinite(a3)), ...
            median(a3, 'omitnan'), same_word)]; %#ok<AGROW>
    end
end
% One trace with its marks (the pixel with the median APD)
tt = i3x.time_s;
sh = tt(i3x.index_shift);
a8 = rabbit_mesh3d.apd(reshape(stx, H * W, L), i3x, 80, 1, fps);
[~, k] = min(abs(a8 - median(a8, 'omitnan')));
[kr, kc] = ind2sub([H W], k);
[ap1, m1] = rabbit_mesh3d.apd_trace(stx(kr, kc, :), tt, i3x.act_app(k), sh, 80, 'Pre', i3x.start_indices(k));
yend = interp1(1000 * tt, squeeze(stx(kr, kc, :)), m1.t_end);
ok = ok && abs(ap1 - a8(k)) < 1e-12 && abs(yend - m1.amp_level) < 1e-3 * m1.amp;
record('E8 APD per RMP method == the app''s; apd_trace marks: y(t_end) == amp_level', ok, ...
    sprintf('%s trace APD %.3f ms, |y(t_end) - level| %.2e', msg, ap1, abs(yend - m1.amp_level)));

%% E9 zero
ms = struct('act2d_at_seed', 12.5, 'new_zero_ms', 2);
[az, zr] = rabbit_mesh3d.zero(a3x, i3x, ms, []);
ks = sub2ind([H W], sr, sc);
bt = i3x.act_app + 1000 * tt(i3x.index_shift);
ok = abs(az(ks) - 10.5) < 1e-12 && strcmp(zr.zero, 'seed-anchored to the 2-D map') && isempty(zr.fallback) && ...
    max(abs(az(isfinite(az)) + zr.zero_offset_ms - bt(isfinite(az)))) < 1e-9;
[azn, zrn] = rabbit_mesh3d.zero(a3x, i3x, struct('act2d_at_seed', NaN, 'new_zero_ms', 2), []);
ok = ok && abs(min(azn) + 2) < 1e-12 && strcmp(zrn.zero, 'earliest activation') && ~isempty(zrn.fallback);
[azd, zrd] = rabbit_mesh3d.zero(i3.act_app, i3, struct('zero', struct('method', 'df/dt', ...
    'zero', 'start of averaged window', 'new_zero_ms', 3)), []);
ok = ok && isequaln(azd, i3.act_app - 3) && zrd.zero_offset_ms == 3 && strcmp(zrd.zero, 'start of averaged window');
record('E9 zero: seed gets act2d_at_seed - New zero; NaN seed falls back (recorded); window start for df/dt', ok, ...
    sprintf('seed %.2f ms, offset %.3f ms, fallback "%s"', az(ks), zr.zero_offset_ms, zrn.fallback));

%% E9b cross-correlation: one far-early face pushes the index shift below 1
K = 120;                                    % samples earlier than the seed's upstroke allows
bog = [seed(K + 1:end); repmat(seed(end), K, 1)]';
Vb = [reshape(stx, H * W, L); bog];
[~, ib] = rabbit_mesh3d.activation(Vb, seed, 'cross-correlation', 50, fps, 10);
ab = rabbit_mesh3d.apd(Vb, ib, 80, 1, fps);
a0 = rabbit_mesh3d.apd(reshape(stx, H * W, L), i3x, 80, 1, fps);
ab = ab(1:H * W);
n0 = 1:H * W;
o0 = i3x.act_app + 1000 * (i3x.index_shift - 1) / fps;                       % APD origin per face (ms)
ob = ib.act_app(n0) + 1000 * (ib.index_shift - 1) / fps;
both = isfinite(o0) & isfinite(ob);
dsi = abs(ib.start_indices(n0) - i3x.start_indices);
[~, zb] = rabbit_mesh3d.zero(ib.act_app + ib.min_ms, ib, struct('act2d_at_seed', 0), []);
nflip = nnz(abs(ab - a0) > 1);
record('E9b xcorr, index shift < 1: APD map kept; APD origin and start index per face within 1 sample; note', ...
    ib.index_shift < 1 && nnz(isfinite(ab)) >= 0.95 * nnz(isfinite(a0)) && nnz(both) == nnz(isfinite(o0)) && ...
    max(abs(ob(both) - o0(both))) <= 1000 / fps + 1e-9 && max(dsi(isfinite(dsi))) <= 1 && ...
    ~isempty(ib.note) && isfinite(zb.zero_offset_ms), ...
    sprintf(['index shift %d; APD on %d of %d faces; origin max |diff| %.3f ms; start index moved 1 sample ' ...
    'on %d faces (APD moved > 1 ms on %d: the app''s 1-sample rounding, as in 2-D); "%s"'], ib.index_shift, ...
    nnz(isfinite(ab)), nnz(isfinite(a0)), max(abs(ob(both) - o0(both))), nnz(dsi == 1), nflip, ib.note));

%% E10 F/F0 blend: two Views, halving one View's counts
[pts2, faces2] = plane_mesh(2, 40);
G2 = rabbit_mesh3d.geometry(pts2, faces2);
camA = make_cam(D * [-sind(25) 0 cosd(25)], [0 1 0], f, nr, nr);
camB = make_cam(D * [sind(25) 0 cosd(25)], [0 1 0], f, nr, nr);
cams = [camA camB];
mask2 = ones(nr);
mask2(:, 1:22) = NaN;                       % View2 sees x > 0.2 mm only
op2 = rabbit_multiview_projection.build({ones(nr), mask2}, cams, pts2, faces2, G2.centroids, G2.normals, struct());
op2.cams = cams;
geo2 = struct('bounds', [1 1 nr nr; 1 nr + 1 nr 2 * nr], 'flip_rows', [false false], ...
    'view_flips', {{'none', 'none'}}, 'src_hw', [nr 2 * nr]);
fps2 = 1000;
raw = synth_two_views(cams, nr, fps2, [0 3], [1000 1000]);
raw_h = raw;
raw_h(:, nr + 1:end, :) = raw_h(:, nr + 1:end, :) / 2;
[cB, rB] = meshgrid(11:13, 19:21);        % seed in View1, where View2 has no data
seed_px = {[rB(:) cB(:)], []};
act_full = chain_act(op2, G2, raw, geo2, seed_px, fps2, true);
act_half = chain_act(op2, G2, raw_h, geo2, seed_px, fps2, true);
d = abs(act_full - act_half);
d = d(isfinite(d));
pl_full = chain_act(op2, G2, raw, geo2, seed_px, fps2, false);
pl_half = chain_act(op2, G2, raw_h, geo2, seed_px, fps2, false);
dp = abs(pl_full - pl_half);
dp = dp(isfinite(dp));
multi = sum(op2.weights > 0, 2) == 2;
record('E10 F/F0 blend: halving View2''s counts moves activation by median <= 0.1 ms, p99 <= 0.5 ms (synthetic)', ...
    median(d) <= 0.1 && prctile(d, 99) <= 0.5 && nnz(multi) > 100, ...
    sprintf('%d faces (%d two-View): median %.3f ms, p99 %.3f ms; plain WEIFR blend: median %.3f, p99 %.3f ms', ...
    numel(d), nnz(multi), median(d), prctile(d, 99), median(dp), prctile(dp, 99)));
F0 = rabbit_mesh3d.pixel_baseline(raw, 1:size(raw, 3), geo2);
Mb = rabbit_mesh3d.blend_matrix(op2, F0, geo2);
X2 = rabbit_mesh3d.project_raw(Mb, raw, 1:60, geo2, []);
fm = find(multi);
Ya = rabbit_mesh3d.project_raw_view(op2, 1, fm, F0, raw, 1:60, geo2, []);
Yb = rabbit_mesh3d.project_raw_view(op2, 2, fm, F0, raw, 1:60, geo2, []);
Xr = op2.weights(fm, 1) .* double(Ya) + op2.weights(fm, 2) .* double(Yb);
F0r = rabbit_mesh3d.pixel_baseline(@(ix) raw(:, :, ix), 1:size(raw, 3), geo2);
% E10c: View2 dimmed and a camera offset added (its background pixels show the offset only)
Doff = 500;
used2 = reshape(full(sum(op2.S{2}, 1)) > 0, nr, nr);
v2 = raw(:, nr + 1:end, :) / 2 + Doff;
bgv = Doff + 2 * randn(nr, nr, size(raw, 3));
v2(repmat(~used2, 1, 1, size(raw, 3))) = bgv(repmat(~used2, 1, 1, size(raw, 3)));
raw_o = raw;
raw_o(:, nr + 1:end, :) = v2;
act_off = chain_act(op2, G2, raw_o, geo2, seed_px, fps2, true);
act_off0 = chain_act(op2, G2, raw_o, geo2, seed_px, fps2, true, [0 0]);
Mbo = rabbit_mesh3d.blend_matrix(op2, rabbit_mesh3d.pixel_baseline(raw_o, 1:size(raw, 3), geo2), geo2);
dc = abs(act_full - act_off);
dc = dc(isfinite(dc));
d0 = abs(act_full - act_off0);
d0 = d0(isfinite(d0));
record('E10c dimmed View2 + 500-count offset: dark level found, activation median <= 0.1 ms, p99 <= 0.5 ms', ...
    median(dc) <= 0.1 && prctile(dc, 99) <= 0.5 && abs(Mbo.dark(2) - Doff) < 10 && Mbo.dark(1) == 0, ...
    sprintf('dark [%.1f %.1f] (%s); median %.3f, p99 %.3f ms; no dark level: median %.3f, p99 %.3f ms', ...
    Mbo.dark, Mbo.dark_note, median(dc), prctile(dc, 99), median(d0), prctile(d0, 99)));
record('E10b each View''s own series blend back to the projection; F0 from a reader == from the array', ...
    max(abs(Xr - double(X2(fm, :))), [], 'all') < 1e-3 * max(abs(Xr(:))) && max(cellfun(@(a, b) max(abs(a(:) - b(:)) ./ abs(a(:))), F0, F0r)) < 1e-6 && ...
    all(abs(Mb.factor(sum(op2.weights > 0, 2) == 1 & op2.weights(:, 1) > 0, 1) - 1) < 1e-12), ...
    sprintf('max |diff| %.3g counts on %d faces', max(abs(Xr - double(X2(fm, :))), [], 'all'), numel(fm)));

%% E12 source_reader == the app's loaded frames
fits = fullfile(root, 'small.fits');
rng(4);
data = round(1000 + 200 * rand(6, 5, 7));
fitswrite(data, fits);
app_full = flip(fitsread(fits), 1);
app_part = flip(fitsread(fits, 'PixelRegion', {[1 6], [1 5], [3 6]}), 1);
dd = dir(fits);
srcrec = struct('file', fits, 'bytes', dd.bytes, 'mtime', dd.datenum, 'first_loaded', 3, 'rows_flipped', true, ...
    'frame1_sha', rabbit_mesh3d.frame_sha(app_part(:, :, 1)));
rd = rabbit_mesh3d.source_reader(srcrec);
ok = isequal(rd(1:4), app_part) && isequal(rd([4 1]), app_part(:, :, [4 1]));
rd0 = rabbit_mesh3d.source_reader(struct('file', fits, 'first_loaded', 1));
ok = ok && isequal(rd0(1:7), app_full);
mx = max(app_full(:));
rdp = rabbit_mesh3d.source_reader(struct('file', fits, 'polarity_flipped', struct('flipped', true, 'max', mx)));
ok = ok && isequal(rdp(2), mx - app_full(:, :, 2));
refused = false;
try
    rabbit_mesh3d.source_reader(setfield(srcrec, 'bytes', dd.bytes + 1)); %#ok<SFLD>
catch e
    refused = strcmp(e.identifier, 'rabbit_mesh3d:SourceChanged');
end
refused2 = false;
try
    rabbit_mesh3d.source_reader(setfield(srcrec, 'frame1_sha', repmat('0', 1, 64))); %#ok<SFLD>
catch e
    refused2 = strcmp(e.identifier, 'rabbit_mesh3d:SourceChanged');
end
record('E12 source_reader == the app''s FITS load (partial, row flip, polarity); changed file refused', ...
    ok && refused && refused2, sprintf('%dx%dx%d FITS, first_loaded 3', size(data)));

%% E13 winding normals, one global sign
[sp, sf] = icosphere(2);
ok = true;
for rev = [false true]
    f2 = sf;
    if rev, f2 = sf(:, [1 3 2]); end
    Gs = rabbit_mesh3d.geometry(10 * sp, f2);
    ok = ok && all(sum(Gs.normals .* Gs.centroids, 2) > 0) && all(sum(Gs.vertex_normals .* (10 * sp), 2) > 0) && ...
        ~any(Gs.open_edge);
end
cnt = (sp(sf(:, 1), :) + sp(sf(:, 2), :) + sp(sf(:, 3), :)) / 3;
hemi = sf(cnt(:, 3) > -0.3, :);
hemi = [hemi; hemi(1, [1 1 2])];   % one degenerate face
Gh2 = rabbit_mesh3d.geometry(10 * sp, hemi(:, [1 3 2]));
nz = ~Gh2.zero_normal;
ok = ok && all(sum(Gh2.normals(nz, :) .* Gh2.centroids(nz, :), 2) > 0) && Gh2.zero_normal(end) && ...
    all(Gh2.normals(end, :) == 0) && ~any(isnan(Gh2.normals(:))) && any(Gh2.open_edge) && ...
    all(Gh2.dist_open_edge(Gh2.open_edge) < 2);
record('E13 winding normals: one global sign (closed, reversed, open), zero normals guarded', ok, ...
    sprintf('sphere %d faces, open hemisphere %d faces (%d on the open edge)', size(sf, 1), size(hemi, 1), nnz(Gh2.open_edge)));

%% E14 pre_average / on_average on a small recipe
steps = struct('step', {'invert', 'keep_area', 'bin', 'spatial_filter', 'temporal_filter', 'remove_bias_poly', ...
    'artefact_frames', 'normalisation', 'average_beats', 'spatial_filter', 'spatial_filter', 'undo_filtering_map', ...
    'generate_map'}, ...
    'params', {struct('on', true), struct('how', 'draw'), struct('b', 2), ...
    struct('type', 'gaussian', 'n', 3, 'sigma', 0.5, 'on_average', false), ...
    struct('type', 'butterworth', 'cutoff_hz', 100, 'order', 3), struct('degree', 1), ...
    struct('frames', [10 11], 'stim_ms', 2), struct('code', 3), struct(), ...
    struct('type', 'box', 'n', 3, 'on_average', true), struct('type', 'median', 'n', 3, 'on_average', true), ...
    struct(), struct('id', 1)}, ...
    'binning_before', {1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2}, 'fps', num2cell(repmat(fps2, 1, 13)));
Xp = rabbit_mesh3d.project_raw(Mb, raw, 1:size(raw, 3), geo2, []);
px2 = rabbit_mesh3d.pixel_sizes(op2, G2);
G2d = rabbit_mesh3d.geometry(pts2, faces2, Mb.assigned);
[Xq, lg] = rabbit_mesh3d.pre_average(Xp, steps, G2d, px2, struct());
[Xo, lo] = rabbit_mesh3d.on_average(Xq, steps, 13, G2d, px2);
dat = Mb.assigned;
record('E14 pre_average / on_average: steps in order, undone map filter left out, no NaN made', ...
    numel(lg) == 8 && strcmp(lg(3).step, 'bin') && lg(3).substituted && isscalar(lo) && ...
    contains(lo(1).two_d, 'box') && ~any(isnan(Xq(dat, :)), 'all') && ~any(isnan(Xo(dat, :)), 'all') && ...
    all(isnan(Xq(~dat, 1))), sprintf('%s', strjoin(arrayfun(@(e) sprintf('%s -> %s', e.two_d, e.three_d), ...
    lg([3 4]), 'UniformOutput', false), ' | ')));
% The step table in plain words: the menu name, not a code; no 'operator'
lgt = arrayfun(@(e) [e.two_d ' -> ' e.three_d], lg, 'UniformOutput', false);
record('E14b step table in plain words (normalisation by its menu name, no ''operator'')', ...
    strcmp(lg(8).two_d, 'display normalisation: local') && contains(lg(8).three_d, 'only the video') && ...
    ~any(contains(lgt, 'operator')) && ~any(contains(lgt, 'normalisation 3')) && ...
    strcmp(rabbit_mesh3d.normalisation_name(6), 'time average') && strcmp(rabbit_mesh3d.normalisation_name(NaN), 'unknown'), ...
    sprintf('%s | %s', lgt{8}, lgt{3}));

fprintf('PROBE_MESH3D_ENGINE time %.1f s\n', toc(t_all));
fprintf('PROBE_MESH3D_ENGINE RESULT: %d passed, %d failed\n', pass, fail);
if fail ~= 0
    error('PROBE_FAIL probe_mesh3d_engine');
end
fprintf('PROBE_OK probe_mesh3d_engine %d/0\n', pass);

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

%% Scenes

function [pts, faces] = plane_mesh(half, n)
% Square at z = 0, n x n cells, two triangles each, normals +z
g = linspace(-half, half, n + 1);
[X, Y] = meshgrid(g, g);
pts = [X(:) Y(:) zeros(numel(X), 1)];
idx = reshape(1:(n + 1)^2, n + 1, n + 1);
a = idx(1:n, 1:n); b = idx(2:n + 1, 1:n); c = idx(2:n + 1, 2:n + 1); d = idx(1:n, 2:n + 1);
faces = [a(:) b(:) c(:); a(:) c(:) d(:)];
nrm = cross(pts(faces(:, 2), :) - pts(faces(:, 1), :), pts(faces(:, 3), :) - pts(faces(:, 1), :), 2);
flip = nrm(:, 3) < 0;
faces(flip, :) = faces(flip, [1 3 2]);
end

function [pts, faces] = icosphere(level)
% Unit icosphere, outward winding
t = (1 + sqrt(5)) / 2;
pts = [-1 t 0; 1 t 0; -1 -t 0; 1 -t 0; 0 -1 t; 0 1 t; 0 -1 -t; 0 1 -t; ...
    t 0 -1; t 0 1; -t 0 -1; -t 0 1];
pts = pts ./ vecnorm(pts, 2, 2);
faces = [1 12 6; 1 6 2; 1 2 8; 1 8 11; 1 11 12; 2 6 10; 6 12 5; 12 11 3; 11 8 7; 8 2 9; ...
    4 10 5; 4 5 3; 4 3 7; 4 7 9; 4 9 10; 5 10 6; 3 5 12; 7 3 11; 9 7 8; 10 9 2];
for L = 1:level
    E = sort([faces(:, [1 2]); faces(:, [2 3]); faces(:, [3 1])], 2);
    [E, ~, ie] = unique(E, 'rows');
    mid = (pts(E(:, 1), :) + pts(E(:, 2), :)) / 2;
    mid = mid ./ vecnorm(mid, 2, 2);
    m = size(pts, 1) + (1:size(E, 1))';
    pts = [pts; mid]; %#ok<AGROW>
    nf = size(faces, 1);
    a = m(ie(1:nf)); b = m(ie(nf + 1:2 * nf)); c = m(ie(2 * nf + 1:end));
    faces = [faces(:, 1) a c; faces(:, 2) b a; faces(:, 3) c b; a b c];
end
c = (pts(faces(:, 1), :) + pts(faces(:, 2), :) + pts(faces(:, 3), :)) / 3;
nrm = cross(pts(faces(:, 2), :) - pts(faces(:, 1), :), pts(faces(:, 3), :) - pts(faces(:, 1), :), 2);
flip = sum(nrm .* c, 2) < 0;
faces(flip, :) = faces(flip, [1 3 2]);
end

function c = make_cam(C, up, f, nr, nc)
% A pinhole camera at C looking at the origin (camera_from_colmap's fields)
z = -C(:) / norm(C);
x = cross(z, up(:));
x = x / norm(x);
y = cross(z, x);
R = [x'; y'; z'];
c = struct('model', 'PINHOLE', 'fx', f, 'fy', f, 'cx', nc / 2, 'cy', nr / 2, 'k1', 0, 'k2', 0, 'p1', 0, ...
    'p2', 0, 'R', R, 't', -R * C(:), 'centre', C(:), 'shift', [0 0], 'scale', [1 1]);
end

function P = pix_centre(c, r, col)
% The plane z = 0 point seen at the centre of pixel (r, col)
x = (col - c.cx - 0.5) / c.fx;
y = (r - c.cy - 0.5) / c.fy;
dw = [x y 1] * c.R;
s = -c.centre(3) / dw(3);
P = c.centre(:)' + s * dw;
end

function i0 = centre_face(G)
[~, i0] = min(vecnorm(G.centroids(:, 1:2) - [0.01 0.013], 2, 2));
end

function v = impulse_var(G, y, i0)
v = impulse_var_at(G, y, G.centroids(i0, :));
end

function v = impulse_var_at(G, y, p0)
% Per-axis second moment of a face response about p0 (half the radial one)
y = full(double(y(:)));
d2 = sum((G.centroids - p0) .^ 2, 2);
v = sum(y .* d2) / sum(y) / 2;
end

function canvas = assemble_rot3(src, bounds)
% apply_regions (four regions, rotation 3): regions in slot order of region_bounds
[~, slot_rows] = sort(bounds(:, 2));
slot_rows = slot_rows([1 2 4 3]);
rb = bounds(slot_rows, :);
hh = rb(:, 4) - rb(:, 2) + 1;      % region heights on the canvas: source widths
ww = rb(:, 3) - rb(:, 1) + 1;      % region widths on the canvas: source heights
H = max(hh);
canvas = zeros(H, sum(ww));
start = 1;
for k = 1:4
    s = src(rb(k, 1):rb(k, 3), rb(k, 2):rb(k, 4));
    switch k
        case 1, reg = rot90(s);
        case {2, 4}, reg = fliplr(rot90(fliplr(flipud(s))));
        case 3, reg = fliplr(rot90(fliplr(s)));
    end
    rows = 1 + floor((H - hh(k)) / 2):floor((H - hh(k)) / 2) + hh(k);
    canvas(rows, start:start + ww(k) - 1) = reg;
    start = start + ww(k);
end
end

function raw = synth_two_views(cams, nr, fps, offs_ms, base)
% Raw counts of two Views side by side: a plane wave (1 mm/ms along x) of
% fluorescence dips (10 %), each View its own offset and baseline
T = 300;
t = (0:T - 1) * 1000 / fps;
raw = zeros(nr, 2 * nr, T);
rng(5);
for v = 1:2
    [cg, rg] = meshgrid(1:nr, 1:nr);
    P = zeros(numel(rg), 3);
    for k = 1:numel(rg), P(k, :) = pix_centre(cams(v), rg(k), cg(k)); end
    ta = 60 + 1.0 * P(:, 1) + offs_ms(v);
    ap = 1 ./ (1 + exp(-(t - ta) / 1.5)) .* (1 - 1 ./ (1 + exp(-(t - ta - 120) / 8)));
    F = base(v) * (1 - 0.1 * ap) + 2 * randn(size(ap));
    raw(:, (v - 1) * nr + (1:nr), :) = reshape(F, nr, nr, T);
end
end

function act = chain_act(op, G, raw, geo, seed_px, fps, equalised, dark)
% Projection, invert, surface Gaussian, local normalisation, xcorr activation
if nargin < 8, dark = []; end
idx = 1:size(raw, 3);
F0 = rabbit_mesh3d.pixel_baseline(raw, idx, geo);
Mb = rabbit_mesh3d.blend_matrix(op, F0, geo, dark);
if ~equalised, Mb.M = op.M; end
X = rabbit_mesh3d.project_raw(Mb, raw, idx, geo, []);
d = Mb.assigned;
X(d, :) = max(X(d, :), [], 'all') - X(d, :);
Gd = rabbit_mesh3d.geometry(G.pts, G.faces, d);
X = rabbit_mesh3d.apply_kernel(rabbit_mesh3d.kernel(Gd, 'gauss', 0.3, 0.1), X);
V = rabbit_mesh3d.normalise(X, 3);
fp = rabbit_mesh3d.footprint(op, Gd, seed_px, geo);
s = rabbit_mesh3d.footprint_signal(fp, V);
act = rabbit_mesh3d.activation(V, s, 'cross-correlation', 50, fps, 10);
end

%% The app's code (analyse_optical_mapping / beat_averaging), for comparison

function avg = ba_average(stack, locs, first, last, deleted, ap_length, n_doublings)
% beat_averaging: double frame-rate (single interp1), windows, nanmean
s0 = stack;
for d = 1:n_doublings
    nT = size(s0, 3);
    tq = 1:0.5:nT + 1;
    cls = class(s0);
    sz = size(s0);
    s = reshape(permute(single(s0), [3 1 2]), nT, []);
    s = interp1(1:nT, s, tq, 'linear');
    s0 = cast(permute(reshape(s, [numel(tq) sz(1:2)]), [2 3 1]), cls);
end
len = ap_length * min(diff(locs(first:last)));
c = {};
for k = first:ap_length:last
    if ~ismember(k, deleted)
        c{k - first + 1} = s0(:, :, locs(k):locs(k) + len - 1); %#ok<AGROW>
    end
end
avg = nanmean(cat(4, c{:}), 4); %#ok<NANMEAN>
end

function [stk, sr, sc] = synth_stack(fps)
% Locally normalised synthetic APs, 6 x 8 pixels, a plane wave; one pixel all zero
rng(6);
H = 6; W = 8; L = 400;
t = (0:L - 1) / fps * 1000;
stk = zeros(H, W, L);
for m = 1:H
    for n = 1:W
        t0 = 30 + 1.3 * n + 0.7 * m;
        v = 1 ./ (1 + exp(-(t - t0) / 0.3)) .* (1 - 1 ./ (1 + exp(-(t - t0 - 100 - 2 * m) / 9)));
        v = v + 0.01 * randn(size(v));
        v = v - min(v);
        stk(m, n, :) = v / max(v);
    end
end
stk(5, 7, :) = 0;
sr = 3; sc = 4;
end

function [act, si] = app_dfdt(stack, fps, pct)
[H, W, ~] = size(stack);
time = 0:1 / fps:(size(stack, 3) - 1) / fps;
dfdt = diff(stack, 1, 3) / (1 / fps);
dfdt(dfdt == 0) = NaN;
dfdt = dfdt - min(dfdt, [], 3);
dfdt = dfdt ./ max(dfdt, [], 3);
si = nan(H, W);
for m = 1:H
    for n = 1:W
        k = find(dfdt(m, n, :) >= pct / 100, 1, 'first');
        if ~isempty(k), si(m, n) = k; end
    end
end
act = nan(H, W);
delta = 10;
for m = 1:H
    for n = 1:W
        idx_max = si(m, n);
        if ~isnan(idx_max) && idx_max ~= 1
            a = max(1, idx_max - delta);
            e = min(length(time) - 1, idx_max + delta);
            d = reshape(dfdt(m, n, :), 1, []);
            tf = linspace(time(a), time(e), 1000);
            y = interp1(time(a:e), d(a:e), tf, 'spline');
            [~, im] = max(y);
            act(m, n) = 1000 * tf(im);
        end
    end
end
end

function act = app_peak(stack, fps)
[H, W, ~] = size(stack);
time = 0:1 / fps:(size(stack, 3) - 1) / fps;
act = nan(H, W);
[~, ai] = max(stack, [], 3);
for m = 1:H
    for n = 1:W
        mi = ai(m, n); d1 = 10; d2 = 10;
        if mi ~= 1
            s = reshape(stack(m, n, :), 1, []);
            if mi - d1 <= 0, d1 = mi - 1; end
            if mi + d2 > length(time), d2 = length(time) - mi; end
            pf = polyfit(time(mi - d1:mi + d2), s(mi - d1:mi + d2), 2);
            tf = linspace(time(mi - d1), time(mi + d2), 10000);
            [~, k] = max(polyval(pf, tf));
            act(m, n) = tf(k);
        end
    end
end
act = 1000 * act;
end

function [act, si, index_shift] = app_xcorr(stack, fps, pct, sr, sc)
[H, W, ~] = size(stack);
seed = squeeze(stack(sr, sc, :));
d = diff(seed) / (1 / fps);
d = d - min(d);
d = d ./ max(d);
ss = find(d >= pct / 100, 1, 'first');
seed = interp(seed, 10);
act = nan(H, W);
dt = 1 / fps;
for m = 1:H
    for n = 1:W
        if (mean(stack(m, n, :)) ~= 0) && ~(anynan(stack(m, n, :)))
            b = interp(squeeze(stack(m, n, :)), 10);
            [~, ~, delay] = alignsignals(seed, b);
            act(m, n) = 1000 * delay * dt / 10;
        end
    end
end
act = act - min(act(:));
si = round(act / (1000 * dt));
index_shift = ss - si(sr, sc);
si = si + index_shift;
end

function [act, si] = app_midpoint(stack, fps, pct, sr, sc, rmp)
[H, W, L] = size(stack);
seed = squeeze(stack(sr, sc, :));
d = diff(seed) / (1 / fps);
d = d - min(d);
d = d ./ max(d);
ss = find(d >= pct / 100, 1, 'first');
act = nan(H, W);
dt = 1 / fps;
max_V = max(stack, [], 3);
for m = 1:H
    for n = 1:W
        if (mean(stack(m, n, :)) ~= 0) && ~(anynan(stack(m, n, :)))
            b = squeeze(stack(m, n, :));
            [~, ~, delay] = alignsignals(seed, b);
            s0 = ss + delay;
            switch rmp
                case 1
                    rest = mean(stack(m, n, 1:(s0 - ceil(0.005 * fps))), 'omitnan');
                case 3
                    [~, ml] = min(stack(m, n, s0:end));
                    ml = ml + s0 - 1;
                    e = min([ml + ceil(0.05 * fps), L]);
                    rest = mean(stack(m, n, [1:(s0 - ceil(0.005 * fps)), ml:e]), 'omitnan');
            end
            cv = (max_V(m, n) + rest) / 2;
            b = interp(squeeze(stack(m, n, :)), 10);
            ci = find(b >= cv, 1, 'first');
            act(m, n) = 1000 * ci * dt / 10;
        end
    end
end
si = round(act / (1000 * dt));
act = act - min(act(:));
end

function APD = app_apd(stack, fps, start_indices, activation_times, index_shift, is_xcorr, p, rmp)
% The APD case of generate_map (start_indices, activation_times as the method left them)
[H, W, L] = size(stack);
start_indices = reshape(start_indices, H, W);
activation_times = reshape(activation_times, H, W);
time = 0:1 / fps:(L - 1) / fps;
max_V = max(stack, [], 3);
APD = nan(H, W);
for k = 1:H
    for l = 1:W
        if ~isnan(start_indices(k, l))
            Vm = reshape(stack(k, l, :), 1, L);
            s = start_indices(k, l);
            switch rmp
                case 1
                    rest = mean(stack(k, l, 1:(s - ceil(0.005 * fps))), 'omitnan');
                case 2
                    init = mean(stack(k, l, 1:(s - ceil(0.005 * fps))), 'omitnan');
                    ci = min([s + find(stack(k, l, s:end) <= init, 1) - 1, L]);
                    rest = mean(stack(k, l, [1:(s - ceil(0.005 * fps)), ci:end]), 'omitnan');
                case 3
                    [~, ml] = min(stack(k, l, s:end));
                    ml = ml + s - 1;
                    e = min([ml + ceil(0.05 * fps), L]);
                    rest = mean(stack(k, l, [1:(s - ceil(0.005 * fps)), ml:e]), 'omitnan');
                case 4
                    rest = min(stack(k, l, :));
            end
            amp_V = ((100 - p) / 100) .* (max_V(k, l) - rest) + rest;
            ri = s + min([find(stack(k, l, s + 1:end) <= amp_V, 1, 'first'), length(stack(k, l, s:end))]);
            pri = ri - 1;
            if ri <= length(time)
                tf = linspace(time(pri), time(ri), 1000);
                vi = interp1(time(pri:ri), Vm(pri:ri), tf, 'linear');
                rk = min([find(vi <= amp_V, 1, 'first'), length(tf)]);
                rt = tf(rk);
                if is_xcorr
                    APD(k, l) = 1000 * rt - (activation_times(k, l) + 1000 * time(index_shift));
                else
                    APD(k, l) = 1000 * rt - activation_times(k, l);
                end
            end
        end
    end
end
end
