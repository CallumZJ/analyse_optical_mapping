function probe_mesh3d_stage
%% Probe: the 3-D processing stage (rabbit_mesh3d_stage) on a synthetic run
% Collin Snitchler
% 07.12.2026
% A sphere seen by four Views (View2 flipped left-right, View4 up-down,
% View1 with a vertical shift), a FITS recording with a planted
% activation field and three beats (the second deleted), the WEIFR
% cross-check projection made by run(), and the 2-D recipe in the form
% rabbit_om_recipe.snapshot records it (om_recipe.v2: a clip moved to
% the source, keep area, binning, Gaussian, Butterworth, Average beats,
% activation and APD maps, CV map). Every engine package is the repo's.
%   S1 every file of the set in mesh3d/, the manifest's fields, no
%      temporary folder left; the activation follows the planted field
%   S2 skipped (no recipe, geometry changed, file changed, mesh scale off
%      by > 30 %, cancel) leave the cross-check alone and say why; after
%      Load workspace the frames are read from the file
%   S3 cache: an unchanged run hits every part; colour limits change only
%      the manifest; a CV change remakes only 'cv'; a new ENGINE_VERSION
%      remakes everything
%   S4 never throws
%   S5 op0 = rabbit_multiview_projection.build with the cross-check's
%      cameras and settings, leave-one-out off, the keep area's Views
%   S6 align_3d: a face back-projected lands on its own pixels on the
%      canvas, for a flipped View and a shifted View; the 3-D canvas map
%      has the 2-D canvas's size and covers its tissue
%   S7 records by View number: a late patch planted in ROI row 1 (View2)
%   Round 1 review checks: S1e per-View near-simultaneous record; S1f
%   undecided faces are low confidence (class 4); S1g not_in_3d and the
%   seed's area; S3c outliers counted by zone (View seam, rim); S3e
%   colour limits merged from the recipe and the run (typed APD = user,
%   the app's auto activation = auto); S8 the late filter follows
%   OutlierFilter and OutlierWindowMs; S9 mid-point: each View zeroed as
%   the blend (the seed outside the overlap)
%   Round 2 review checks: S10 the leave-one-out's beat window keeps a
%   View just below 0 when there is no New zero; S11 the CV outlier mask
%   goes to cv_direction_3d.mat, not into the manifest
%   Round 3 review checks: S12 cross-correlation: zero_offset_ms is the
%   2-D map's, and the APD origin follows it (activation unchanged)
%   Close-out: S13 the CV auto range is the 2-D rule (0 to p99) without
%   the faces nearly at once or removed as outliers; S14 the *_auto flags
% Outputs go to OM_PROBE_OUT when set (kept), else a temporary folder.
% Usage: matlab -batch "addpath('<repo>/tests'); probe_mesh3d_stage"
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
pass = 0;
fail = 0;
out = getenv('OM_PROBE_OUT');
if isempty(out)
    root = tempname;
    mkdir(root);
    cleanup = onCleanup(@() rmdir(root, 's'));
else
    root = fullfile(out, ['probe_mesh3d_stage_' char(datetime('now', 'Format', 'yyyyMMdd_HHmmss'))]);
    mkdir(root);
end
fprintf('outputs: %s\n', root);

%% The synthetic run
t_setup = tic;
sc = make_run(root);
fprintf('setup: %d faces, %d of them assigned by the cross-check, %d frames (%.1f s)\n', ...
    size(sc.r.cells, 1), nnz(sc.r.mask), size(sc.raw, 3), toc(t_setup));
ctx = sc.ctx;
proj = ctx.proj_dir;
xc_sha = rabbit_mesh3d_stage.file_sha(fullfile(proj, 'reprojection_manifest.json'));
final = fullfile(proj, 'mesh3d');

%% S1 the made set
t = tic;
[rec, res, warn] = rabbit_mesh3d_stage.run(ctx);
t1 = toc(t);
want = {'activation_3d.ply', 'activation_3d.cdf', 'apd_3d.ply', 'apd_3d.cdf', 'cv_3d.ply', 'cv_3d.cdf', ...
    'cv_direction_3d.mat', 'confidence_3d.mat', 'series_3d.mat', 'om_video_3d.mat', 'signals_3d.mat', ...
    'om2d.mat', 'align_3d.mat', 'cameras_3d.mat', 'om_recipe.json', 'om_recipe_masks.mat', 'mesh3d_manifest.json'};
have = cellfun(@(f) isfile(fullfile(final, f)), want);
record('S1a made, every file of the set', strcmp(rec.status, 'made') && all(have), ...
    sprintf('status %s%s; missing: %s; %.1f s', rec.status, why_of(rec), strjoin(want(~have), ', '), t1));
man = read_manifest(final);
fields = {'schema', 'status', 'projection_id', 'recipe_sha', 'keys', 'engine_version', 'engine_shas', 'steps', ...
    'not_in_3d', 'blend', 'pixel_check', 'px', 'loo', 'beats', 'seed', 'activation_spread', 'display_limits', ...
    'checks', 'timing', 'cache', 'edge_rim_note', 'source_header', 'files'};
got = isfield(man, fields);
record('S1b manifest fields, linked to the projection', all(got) && strcmp(man.schema, 'rabbit_mesh3d.manifest.v2') ...
    && strcmp(man.projection_id, xc_sha), sprintf('missing: %s; projection_id %s', strjoin(fields(~got), ', '), ...
    tf(strcmp(man.projection_id, xc_sha))));
left = [dir(fullfile(proj, 'mesh3d.tmp_*')); dir(fullfile(proj, 'mesh3d.old_*'))];
record('S1c no temporary folder left, the files listed in res', isempty(left) && ...
    all(cellfun(@isfile, res.files)) && numel(res.files) == numel(want), ...
    sprintf('%d left over, %d files in res', numel(left), numel(res.files)));
A = load(fullfile(final, 'confidence_3d.mat'));
s3 = load(fullfile(final, 'series_3d.mat'));
act3 = read_cdf(fullfile(final, 'activation_3d.cdf'));
m = act3 ~= 0 & isfinite(act3);
truth = sc.truth;
cc = corrcoef(act3(m), truth(m));
record('S1d the 3-D activation follows the planted field', nnz(m) > 0.4 * numel(m) && cc(1, 2) > 0.95, ...
    sprintf('%d faces, corr %.4f; vs the cross-check corr %.4f, median |diff| %.2f ms; warn: "%s"', nnz(m), ...
    cc(1, 2), man.checks.activation.corr, man.checks.activation.median_abs_diff, warn));
fprintf('   steps: %s\n', strjoin(man.steps(:)', ' | '));
fprintf('   pixel check: %s\n', strjoin(arrayfun(@(p) sprintf('%s %.3f/%.3f mm', p.view, p.mesh_mm, ...
    p.calibration_mm), man.pixel_check(:)', 'UniformOutput', false), ', '));
fprintf('   series %dx%d, confidence classes %s, timing total %.1f s\n', size(s3.V_act, 1), size(s3.V_act, 2), ...
    mat2str(accumarray(double(A.face_class(:)), 1, [5 1])'), man.timing.total_s);

%% S1e-g round 1 review checks on the made set
sp = man.activation_spread;
vn = cellstr(sp.views);
record('S1e near-simultaneous record per View (not one surface record)', ~isequal(vn, {''}) && ...
    all(startsWith(vn, 'View')) && numel(sp.iqr_ms) == numel(vn) && any(isfinite(sp.iqr_ms)), ...
    sprintf('views %s, iqr %s ms, limit %s ms', strjoin(vn(:)', ' '), mat2str(sp.iqr_ms(:)', 3), ...
    mat2str(sp.warn_below_ms(:)', 3)));
[ok_f, det_f] = class4_check(A, ctx.run_dir);
record('S1f Views apart by > DisagreeMs and undecided faces are low confidence (class 4)', ok_f, det_f);
p_mm = median(ctx.recipe.pixel_um_views) / 1000;
a_px = man.seed.area_mm2 / max(man.seed.n_px, 1) / p_mm ^ 2;
nin = cellstr(man.not_in_3d);
record('S1g not_in_3d leaves out the maps made in 3-D; the seed''s area in mm^2', ...
    ~any(contains(nin, 'activation time')) && ~any(strcmpi(nin, 'apd map')) && man.seed.n_px == 4 && ...
    a_px > 0.5 && a_px < 3, sprintf('not_in_3d: %s; seed %d px, %.3f mm^2 (%.2f pixel areas each)', ...
    strjoin(nin(:)', '; '), man.seed.n_px, man.seed.area_mm2, a_px));

%% S10-11 round 2 review checks
% S10: a two-View face with one View 0.3 ms below 0, window [0 130], no
% New zero: no drop (2-D never drops a pixel of its min-subtracted map
% as early); the same face with the 2-D window as it is: dropped (5)
[hit10, d10] = rabbit_mesh3d_stage.cache_get(rabbit_mesh3d_stage.cache_dir(ctx.run_dir), 'operator', ...
    rec.keys.operator);
[w3, rule3] = rabbit_mesh3d_stage.loo_window([0 130], 0);
w3nz = rabbit_mesh3d_stage.loo_window([0 130], 5);
ok10 = false;
det10 = 'the operator part was not in the cache';
if hit10
    op10 = d10.op0;
    u10 = op10.used & op10.assigned;
    two10 = find(sum(u10, 2) == 2);
    f10 = two10(round(end / 2));
    vv = find(u10(f10, :));
    A10 = nan(size(u10));
    A10(u10) = 5;
    A10(f10, vv) = [-0.3 0.2];
    Ab10 = 5 * ones(size(u10, 1), 1);
    Ab10(f10) = 0;
    lo10 = struct('DisagreeMs', 15, 'OutlierFilter', true, 'OutlierMs', 30, 'OutlierSide', 'late');
    lo10.Window = w3;
    use_a = rabbit_mesh3d_loo.decide(op10, A10, Ab10, d10.G, d10.px, lo10);
    lo10.Window = [0 130];
    [use_b, rb] = rabbit_mesh3d_loo.decide(op10, A10, Ab10, d10.G, d10.px, lo10);
    kept_a = isequal(use_a(f10, :), u10(f10, :));
    drop_b = ~use_b(f10, vv(1)) && rb.reason(f10, vv(1)) == 5;
    ok10 = kept_a && drop_b && isequal(w3nz, [0 130]) && isequal(w3, [-Inf 130]);
    det10 = sprintf(['face %d (View rows %s at -0.3 / 0.2 ms): 3-D window %s keeps %s; the 2-D window as it is ' ...
        'drops the -0.3 ms View %s (reason %d); with New zero 5 ms: %s. Rule: %s'], f10, mat2str(vv), ...
        mat2str(w3), tf(kept_a), tf(drop_b), rb.reason(f10, vv(1)), mat2str(w3nz), rule3);
end
record('S10 3-D leave-one-out: no View dropped as early just below 0 without a New zero', ok10, det10);
lo_rule = rabbit_mesh3d_stage.field(man.loo.rec, 'window_rule', '');
% S11: the manifest's CV record has no per-face mask; it is in cv_direction_3d.mat
cvd = load(fullfile(final, 'cv_direction_3d.mat'));
mf = dir(fullfile(final, 'mesh3d_manifest.json'));
no_mask = ~isfield(man.cv.rec.outliers, 'removed');
record('S11 manifest: CV outlier mask in cv_direction_3d.mat, not in the record', no_mask && ...
    isfield(cvd, 'outlier_removed') && islogical(cvd.outlier_removed) && ...
    numel(cvd.outlier_removed) == size(sc.r.cells, 1) && ...
    nnz(cvd.outlier_removed) == man.cv.rec.outliers.n_removed && isequal(man.loo.rec.window_ms(:)', [0 130]) && ...
    contains(lo_rule, 'upper bound'), sprintf(['mask in the manifest %s; mat mask %d faces, %d removed ' ...
    '(record %d); manifest %d bytes; LOO window %s, rule "%s"'], tf(~no_mask), numel(cvd.outlier_removed), ...
    nnz(cvd.outlier_removed), man.cv.rec.outliers.n_removed, mf.bytes, mat2str(man.loo.rec.window_ms(:)'), lo_rule));

%% S13-14 close-out checks
% S13: the CV auto range is the 2-D rule [0, p99] over the faces not
% nearly at once (spread test) and not removed as outliers: a fast flagged
% tail does not set it, and fast unflagged faces can take it above 1.5 m/s
L1 = man.display_limits.cv;
ok13a = isfield(cvd, 'near_simultaneous_spread') && numel(cvd.near_simultaneous_spread) == numel(cvd.speed) && ...
    nnz(cvd.near_simultaneous_spread) == man.activation_spread.n_flagged_spread && L1.limits(1) == 0 && ...
    startsWith(L1.source, 'auto: as 2-D');
nf = 1000;
ar = ones(nf, 1);
sp13 = 0.5 + 2.5 * (0:nf - 1)' / (nf - 1);       % 0.5-3 m/s, none nearly at once
dct = struct('speed', sp13, 'near_simultaneous_spread', false(nf, 1), 'outlier_removed', false(nf, 1));
La = rabbit_mesh3d_stage.cv_auto_limits(dct, ar);
dct.speed(1:100) = 40;                           % a fast tail, flagged nearly at once
dct.near_simultaneous_spread(1:100) = true;
Lb = rabbit_mesh3d_stage.cv_auto_limits(dct, ar);
dct.outlier_removed(101:110) = true;             % removed outliers do not count either
dct.speed(101:110) = 99;
Lc = rabbit_mesh3d_stage.cv_auto_limits(dct, ar);
ref = rabbit_mesh3d_stage.wprctile(sp13(111:end), ar(111:end), 99);
ok13b = La.limits(1) == 0 && La.limits(2) > 2.9 && Lb.limits(2) < 3.01 && abs(Lc.limits(2) - ref) < 1e-12 && ...
    Lc.n_faces == nf - 110;
record('S13 CV auto range: 0 to p99 without the faces nearly at once or removed (2-D rule)', ok13a && ok13b, ...
    sprintf('made set %s (%s), %d of %d faces flagged by spread; synthetic [0 %.3f] / tail flagged [0 %.3f] / outliers [0 %.3f]', ...
    mat2str(L1.limits(:)', 4), L1.source, nnz(cvd.near_simultaneous_spread), numel(cvd.speed), La.limits(2), ...
    Lb.limits(2), Lc.limits(2)));
% S14: *_auto flags win; a run range without a flag is the recipe's auto
% pair when the recipe records the same pair as auto, else typed
snap14 = ctx.recipe;
snap14.limits = struct('activation', [0 49.75], 'apd', [], 'cv', [], 'activation_auto', true, 'apd_auto', true, ...
    'cv_auto', true);
g14 = struct('area', ones(numel(cvd.speed), 1));
da14 = struct('act', read_cdf(fullfile(final, 'activation_3d.cdf')));
L14a = rabbit_mesh3d_stage.display_limits(struct('display_limits', struct('activation', [0 49.75])), snap14, g14, ...
    da14, [], []);
L14b = rabbit_mesh3d_stage.display_limits(struct('display_limits', struct('activation', [5 30])), snap14, g14, ...
    da14, [], []);
L14c = rabbit_mesh3d_stage.display_limits(struct('display_limits', struct('activation', [0 49.75], ...
    'activation_auto', false)), snap14, g14, da14, [], []);
record('S14 *_auto flags: the recipe''s auto pair stays auto, a typed pair or a false flag is the user''s', ...
    startsWith(L14a.activation.source, 'auto') && startsWith(L14b.activation.source, 'user') && ...
    startsWith(L14c.activation.source, 'user'), sprintf('same pair %s; other pair %s; flag false %s', ...
    L14a.activation.source, L14b.activation.source, L14c.activation.source));

%% S5 op0 = rabbit_multiview_projection.build with the cross-check's settings, leave-one-out off
% The reference: build on the canvas's tissue split into the ROI rows'
% operator frames, with the cross-check operator's cameras and resolved
% settings (TissueMasks and PixelWeights empty, LeaveOneOut off). The
% cross-check operator itself is not the reference: its leave-one-out
% changes S and the weights round the faces it drops.
C = load(fullfile(ctx.run_dir, 'stages', 'reprojection3d', 'cache', 'operator.mat'));
op0 = C.data.op0;
opx = sc.r.weifr_operator;
r0 = sc.r;
g0 = struct('bounds', r0.bounds, 'flip_rows', r0.flip_rows, 'view_flips', {r0.view_flips});
tv = rabbit_mesh3d.source_split_flip(double(isfinite(sc.canvas)), g0);
views = cellfun(@(x) x ./ x, tv, 'UniformOutput', false);    % 1 on tissue, NaN off it
o = opx.params;
o.LeaveOneOut = false;
o.TissueMasks = {};
o.PixelWeights = {};
opr = rabbit_multiview_projection.build(views, opx.cams, r0.mesh_pts_mm, r0.cells, r0.centroids, r0.norms, o);
dw = max(abs(op0.weights - opr.weights), [], 'all');
same = isequal(op0.assigned, opr.assigned) && isequal(op0.used, opr.used);
record('S5 op0 = build with the cross-check''s cameras and settings, leave-one-out off', dw < 1e-12 && same && ...
    ~op0.params.LeaveOneOut, sprintf(['max |dw| %.2g, assigned and used equal %s; settings that differ from ' ...
    'the cross-check''s: %s'], dw, tf(same), param_diff(op0.params, opx.params)));

%% S6 Align products
al = load(fullfile(final, 'align_3d.mat'));
geo_b = sc.r.bounds;
ok6 = true;
det6 = {};
for v = [2 1]                                    % row 2: flipped lr; row 1: shifted (dy)
    row = al.rows(v);
    S = cover_of(op0, v);
    [~, fbest] = max(full(sum(S, 2)) .* op0.candidate(:, v));
    e = zeros(size(op0.weights, 1), 1);
    e(fbest) = 1;
    img = full(row.B * e);
    lit = find(img > 0);
    ci = double(row.canvas_idx(lit));
    Z = zeros(al.canvas_hw);
    Z(ci(ci > 0)) = 1;
    back = rabbit_rhythm_reproject.cv_split_flip(Z, geo_b, sc.r.rotation, sc.r.flip_rows, sc.r.view_flips);
    own = find(S(fbest, :) > 0);
    good = isequal(sort(find(back{v}(:) > 0)), sort(lit)) && isequal(sort(own(:)), sort(lit)) && all(ci > 0);
    ok6 = ok6 && good && ~isempty(lit);
    det6{end + 1} = sprintf('row %d (%s, %s, shift %s): face %d -> %d px %s', v, row.view_name, ...
        sc.r.view_flips{v}, mat2str(sc.r.shifts(v, :)), fbest, numel(lit), tf(good)); %#ok<AGROW>
end
fin3 = isfinite(al.act_canvas_3d);
fin2 = isfinite(sc.ctx.results_2d.activation);
iou = nnz(fin3 & fin2) / nnz(fin3 | fin2);
ok6 = ok6 && isequal(size(al.act_canvas_3d), sc.ctx.results_2d.canvas_hw) && iou > 0.8 && ...
    isequal(size(al.cv_image_plane_3d), size(al.act_canvas_3d));
record('S6 align_3d: faces land on their own canvas pixels (flipped and shifted Views)', ok6, ...
    sprintf('%s; canvas %s, IoU with the 2-D map %.3f', strjoin(det6, '; '), mat2str(size(al.act_canvas_3d)), iou));

%% S3 cache
t = tic;
[rec2, ~, ~] = rabbit_mesh3d_stage.run(ctx);
t2 = toc(t);
hits = cache_states(rec2);
record('S3a unchanged run: every part from the cache', all(ismember(hits, {'hit', 'same as series_act'})), ...
    sprintf('%s; %.1f s vs %.1f s (%.0f %%)', cache_text(rec2), t2, t1, 100 * t2 / t1));
cdf1 = cdf_body(fullfile(final, 'activation_3d.cdf'));
c2 = ctx;
c2.display_limits = struct('activation', [10 40], 'apd', [], 'cv', []);
[rec3, ~, ~] = rabbit_mesh3d_stage.run(c2);
man3 = read_manifest(final);
record('S3b colour limits change only the manifest', all(ismember(cache_states(rec3), {'hit', 'same as series_act'})) ...
    && isequal(man3.display_limits.activation.limits(:)', [10 40]) && ...
    isequal(cdf_body(fullfile(final, 'activation_3d.cdf')), cdf1), ...
    sprintf('%s; limits %s', cache_text(rec3), mat2str(man3.display_limits.activation.limits(:)')));
c4 = ctx;
c4.recipe.cv.CV_settings.distance_max_mm = 4;
c4.recipe.cv.CV_settings.outlier_test = 'median +- 3 MAD, edges too';
c4.recipe.cv.outlier_on = true;
c4.recipe.cv.outlier_test = c4.recipe.cv.CV_settings.outlier_test;
[rec4, ~, ~] = rabbit_mesh3d_stage.run(c4);
st4 = rec4.cache;
others = setdiff(fieldnames(st4), {'cv'});
z4 = read_manifest(final).cv.rec.outliers.zones;
record('S3c a CV change remakes only ''cv''; outliers counted by zone (View seam, rim)', strcmp(st4.cv, 'made') && ...
    all(cellfun(@(p) any(strcmp(st4.(p), {'hit', 'same as series_act'})), others)) && ...
    isnumeric(z4.view_seam) && isscalar(z4.view_seam) && isnumeric(z4.rim) && isscalar(z4.rim), ...
    sprintf('%s; zones open edge %g, View seam %g, interior %g, rim %g', cache_text(rec4), z4.open_edge, ...
    z4.view_seam, z4.interior, z4.rim));
c6 = c4;                                         % the CV as S3c: every part from the cache
c6.display_limits = struct('activation', [0 49.75], 'cv', [], 'activation_auto', true);
c6.recipe.limits = struct('activation', [], 'apd', [0 235], 'cv', [], 'activation_auto', true, ...
    'apd_auto', false, 'cv_auto', true);
[rec6, ~, ~] = rabbit_mesh3d_stage.run(c6);
L6 = read_manifest(final).display_limits;
record('S3e colour limits: the typed APD range is the user''s, the app''s auto activation range is auto', ...
    all(ismember(cache_states(rec6), {'hit', 'same as series_act'})) && ...
    isequal(L6.apd.limits(:)', [0 235]) && startsWith(L6.apd.source, 'user') && ...
    startsWith(L6.activation.source, 'auto') && ~isequal(L6.activation.limits(:)', [0 49.75]), ...
    sprintf('apd %s (%s); activation %s (%s); %s', mat2str(L6.apd.limits(:)', 4), L6.apd.source, ...
    mat2str(L6.activation.limits(:)', 4), L6.activation.source, cache_text(rec6)));
c5 = ctx;
c5.engine_version = 'probe';
[rec5, ~, ~] = rabbit_mesh3d_stage.run(c5);
st5 = rec5.cache;
record('S3d a new ENGINE_VERSION remakes every part', all(cellfun(@(p) any(strcmp(st5.(p), ...
    {'made', 'same as series_act'})), fieldnames(st5))), cache_text(rec5));

%% S2 skipped runs leave the cross-check alone and say why
c = ctx; c.recipe = [];
skip_case('S2a no recipe', c, 'not recorded');
c = ctx; c.recipe.geometry.geometry_changed = true;
skip_case('S2b geometry changed after Define regions', c, 'rotated');
c = ctx; c.raw = []; c.recipe.source.bytes = c.recipe.source.bytes + 1;
skip_case('S2c the recording file changed', c, 'has changed');
c = ctx; c.recipe.pixel_um_views = 1.5 * c.recipe.pixel_um_views;
skip_case('S2d mesh scale vs calibration > 30 %', c, 'disagree');
c = ctx; c.progress = @(fr, msg) fr < 0.3;
skip_case('S2e cancel', c, 'cancelled');
c = ctx; c.raw = []; c.engine_version = 'probe_reader';
[rr, ~, ~] = rabbit_mesh3d_stage.run(c);
mr = read_manifest(final);
ar = read_cdf(fullfile(final, 'activation_3d.cdf'));
record('S2f after Load workspace: the frames are read from the recording file', strcmp(rr.status, 'made') && ...
    isfield(mr, 'source_note') && max(abs(ar - act3)) < 1e-4, sprintf('status %s%s, max |diff| vs the loaded frames %.2g', ...
    rr.status, why_of(rr), max(abs(ar - act3))));

%% S4 never throws
threw = {};
cases = {42, struct('run_dir', ctx.run_dir), bad_bounds(ctx), no_cams(ctx)};
names = {'not a struct', 'no inputs', 'bad region bounds', 'operator without cameras'};
st = cell(1, numel(cases));
for k = 1:numel(cases)
    try
        rk = rabbit_mesh3d_stage.run(cases{k});
        st{k} = sprintf('%s: %s', names{k}, rk.status);
    catch err
        threw{end + 1} = sprintf('%s (%s)', names{k}, err.message); %#ok<AGROW>
    end
end
record('S4 never throws', isempty(threw), sprintf('%s; threw: %s', strjoin(st, ', '), strjoin(threw, '; ')));

%% S7 view-numbered records: a late patch in ROI row 1 (View2)
c = ctx;
c.engine_version = 'probe_s7';
c.raw = sc.plant(sc.raw, 1, 25);
[r7, ~, w7] = rabbit_mesh3d_stage.run(c);
if strcmp(r7.status, 'made')
    m7 = read_manifest(final);
    pv = m7.loo.per_view;
    A7 = load(fullfile(final, 'confidence_3d.mat'));
    dv = double(A7.dropped_view(A7.dropped_view > 0));
    nv = accumarray(dv(:), 1, [4 1])';
    names_ok = isequal(sort({pv.view}), {'View1', 'View2', 'View3', 'View4'}) && ...
        isequal(A7.row_views(:)', {'View2', 'View3', 'View1', 'View4'});
    [ok_f7, det_f7] = class4_check(A7, ctx.run_dir);
    record('S7f class 4 on the planted run', ok_f7, det_f7);
    record('S7 drops recorded by View number; the planted View2 dropped most', names_ok && ...
        all(ismember(dv, 1:4)) && nv(2) > 0 && nv(2) == max(nv), ...
        sprintf('dropped faces per View1..4 %s (%s); undecided %d; mode %s; warn "%s"', mat2str(nv), ...
        strjoin(arrayfun(@(x) sprintf('%s late %d, consensus %d, loop %d, fallback %d', x.view, x.n_late, ...
        x.n_consensus, x.n_loop, num_of(x, 'n_fallback')), m7.loo.rec.views(:)', 'UniformOutput', false), '; '), m7.loo.n_undecided, m7.loo.mode_used, w7));
else
    record('S7 drops recorded by View number', false, sprintf('status %s%s', r7.status, why_of(r7)));
end

%% S8 the late filter follows the run's OutlierFilter and OutlierWindowMs
c = ctx;
c.engine_version = 'probe_s8';
c.p.OutlierFilter = false;
c.p.OutlierWindowMs = 'none';
[r8, ~, ~] = rabbit_mesh3d_stage.run(c);
m8 = read_manifest(final);
w1 = man.loo.rec.window_ms;
record('S8 the late filter: the run''s window (pacing cycle); off when OutlierFilter is off', strcmp(r8.status, 'made') ...
    && strcmp(m8.loo.mode_used, '3d') && ~m8.loo.rec.outlier_filter && isempty(m8.loo.rec.window_ms) && ...
    isequal(w1(:)', [0 130]) && man.loo.rec.outlier_filter, sprintf(['default run: filter %s, window %s (%s); ' ...
    'filter off: filter %s, window %s'], tf(man.loo.rec.outlier_filter), mat2str(w1(:)'), ...
    man.loo.rec.window_source, tf(m8.loo.rec.outlier_filter), mat2str(m8.loo.rec.window_ms(:)')));

%% S9 mid-point: each View is zeroed as the blend (the seed lies outside the overlap)
c = ctx;
c.engine_version = 'probe_s9';
c.recipe.maps.activation.step.method = 'mid-point';
c.recipe.maps.activation.step.method_code = 4;
[r9, ~, ~] = rabbit_mesh3d_stage.run(c);
if strcmp(r9.status, 'made')
    m9 = read_manifest(final);
    n9 = m9.loo.rec.n_disagree;
    n1 = man.loo.rec.n_disagree;
    record('S9 mid-point: the Views disagree no more than with df/dt', strcmp(m9.loo.mode_used, '3d') && ...
        n9 <= 1.5 * n1 + 10, sprintf(['two-View faces apart by > %g ms: mid-point %d, df/dt %d (of %d); ' ...
        'zero: %s'], m9.loo.rec.disagree_ms, n9, n1, m9.loo.rec.n_two_view, m9.seed.zero.zero));
else
    record('S9 mid-point', false, sprintf('status %s%s', r9.status, why_of(r9)));
end

%% S12 cross-correlation: the time origin is the 2-D map's (activation and APD)
% Two runs whose 2-D offsets differ by 2.5 ms: the activation is the
% same, every APD moves by -2.5 ms, and the files carry the 2-D offset.
z12 = [50, 52.5];
a12 = cell(1, 2); p12 = cell(1, 2); zs = nan(2, 3); src12 = {'', ''}; st12 = {'', ''};
for q = 1:2
    c = ctx;
    c.engine_version = sprintf('probe_s12_%d', q);
    for w = {'activation', 'apd'}
        s12 = c.recipe.maps.(w{1}).step;
        s12.method = 'cross-correlation';
        s12.method_code = 3;
        s12.interp_factor = 10;
        s12.index_shift = round(z12(q) / 1000 * c.recipe.source.fps_file) + 1;
        s12.index_shift_s = z12(q) / 1000;
        s12.zero_offset_ms = z12(q);
        c.recipe.maps.(w{1}).step = s12;
    end
    [r12, ~, ~] = rabbit_mesh3d_stage.run(c);
    st12{q} = r12.status;
    if ~strcmp(r12.status, 'made'), src12{q} = why_of(r12); continue; end
    m12 = read_manifest(final);
    g12 = load(fullfile(final, 'signals_3d.mat'), 'zero_offset_ms', 'zero_offset_apd_ms');
    zs(q, :) = [m12.seed.zero.zero_offset_ms, g12.zero_offset_ms, g12.zero_offset_apd_ms];
    src12{q} = m12.seed.zero.zero_offset_source;
    a12{q} = rabbit_mesh3d_stage.read_cdf(fullfile(final, 'activation_3d.cdf'));
    p12{q} = rabbit_mesh3d_stage.read_cdf(fullfile(final, 'apd_3d.cdf'));
end
if all(strcmp(st12, 'made'))
    fa = isfinite(a12{1}) & isfinite(a12{2});
    fp = isfinite(p12{1}) & isfinite(p12{2}) & p12{1} ~= 0 & p12{2} ~= 0;   % the .cdf holds 0 for no value
    dA = max(abs(a12{1}(fa) - a12{2}(fa)));
    dP = p12{2}(fp) - p12{1}(fp);
    ok12 = all(abs(zs - repelem(z12(:), 1, 3)) < 1e-9, 'all') && dA < 1e-9 && nnz(fp) > 0.4 * numel(fp) && ...
        max(abs(dP + diff(z12))) < 1e-6;
    record('S12 cross-correlation: zero_offset_ms is the 2-D one; the APD origin follows it', ok12, sprintf(['2-D ' ...
        'offsets %s ms; 3-D (manifest, signals act, signals APD) %s / %s; activation max diff %.2g ms; APD diff ' ...
        '%.4f..%.4f ms on %d faces (expected %.2f); %s'], mat2str(z12), mat2str(zs(1, :), 6), mat2str(zs(2, :), 6), ...
        dA, min(dP), max(dP), nnz(fp), -diff(z12), src12{1}));
else
    record('S12 cross-correlation', false, sprintf('status %s / %s: %s %s', st12{:}, src12{:}));
end

fprintf('\nprobe_mesh3d_stage: %d passed, %d failed\n', pass, fail);
if fail > 0
    error('PROBE_FAIL probe_mesh3d_stage');
end
fprintf('PROBE_OK probe_mesh3d_stage %d/0\n', pass);

    function skip_case(name, c, words)
        try
            [rk, ~, wk] = rabbit_mesh3d_stage.run(c);
        catch err
            record(name, false, ['threw: ' err.message]);
            return;
        end
        mk = read_manifest(final);
        lo = [dir(fullfile(proj, 'mesh3d.tmp_*')); dir(fullfile(proj, 'mesh3d.old_*'))];
        same = strcmp(rabbit_mesh3d_stage.file_sha(fullfile(proj, 'reprojection_manifest.json')), xc_sha);
        okk = strcmp(rk.status, 'skipped') && contains(rk.why, words) && strcmp(mk.status, 'skipped') && ...
            strcmp(mk.why, rk.why) && same && isempty(lo) && isfile(fullfile(final, 'om2d.mat')) && ...
            ~isfile(fullfile(final, 'activation_3d.cdf'));
        record(name, okk, sprintf('status %s, why "%s"; cross-check unchanged %s; warn "%s"', rk.status, rk.why, ...
            tf(same), wk));
    end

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

%% The synthetic run

function sc = make_run(root)
w = 64;
fpx = 200;
T = 400;
fps = 1000;
clip0 = 10;                                      % a clip of frames 11..T, moved to the source
beats = [20 150 280];                            % loaded-frame numbers; beat 2 deleted
win = 110;
act = @(X) 50 + 0.4 * X(:, 1) + 0.3 * X(:, 2) + 0.2 * X(:, 3);   % ms
[pts, faces] = icosphere(3);
pts = 20 * pts;
cams = ring_cameras(120, 20, fpx, w);
run_dir = fullfile(root, 'run');
proj = fullfile(run_dir, 'outputs', 'reprojection');
mkdir(proj);
mesh_path = fullfile(run_dir, 'mesh.ply');
write_ply(mesh_path, pts, faces);
colmap = fullfile(run_dir, 'model');
mkdir(colmap);
names = {'view1/view1_0001.tiff', 'view2/view2_0001.tiff', 'view3/view3_0001.tiff', 'view4/view4_0001.tiff'};
fid = fopen(fullfile(colmap, 'cameras.txt'), 'w');
fprintf(fid, '# Camera list\n1 SIMPLE_PINHOLE %d %d %.10g %.10g %.10g\n', w, w, fpx, w / 2, w / 2);
fclose(fid);
fid = fopen(fullfile(colmap, 'images.txt'), 'w');
fprintf(fid, '# Image list\n');
for k = 1:4
    tt = -cams(k).R * cams(k).C(:);
    fprintf(fid, '%d %.15g %.15g %.15g %.15g %.15g %.15g %.15g 1 %s\n\n', k, rotm_to_quat(cams(k).R), tt, names{k});
end
fclose(fid);
% ROI rows: View2 View3 View1 View4 (the paced run's order); row 2 is
% flipped left-right, row 4 up-down, row 1 shifted 2 px down
view_flips = {'none', 'lr', 'none', 'ud'};
shifts = [0 2; 0 0; 0 0; 0 0];
views = cell(1, 4);
for k = 1:4
    img = render(cams(k), w, act);
    if k == 1, img = shift_rows(img, shifts(1, 2)); end
    if contains(view_flips{k}, 'lr'), img = fliplr(img); end
    if contains(view_flips{k}, 'ud'), img = flipud(img); end
    views{k} = img;
end
bounds = [1 1 w w; 1 w+1 w 2*w; 1 2*w+1 w 3*w; 1 3*w+1 w 4*w];
canvas = [views{:}];                             % rotation 0, square Views: the canvas is the source frame
json = fullfile(run_dir, 'roi.json');
rabbit_stack_io.save_roi_json(json, struct('schema_version', 1, 'region_bounds_src', bounds, 'regions', 4, ...
    'rotation', 0, 'rabbit_panoramic', true, 'source_dims', struct('height', w, 'width', 4 * w), ...
    'coordinate_origin', 'top-left', 'unmirrored_coordinates', true, ...
    'view_order', {{'view2', 'view3', 'view1', 'view4'}}));
r = rabbit_rhythm_reproject.run(canvas, json, 'ColmapDir', colmap, 'MeshFile', mesh_path, 'UnitScale', 1, ...
    'ViewFlips', view_flips, 'Shifts', shifts, 'PacingCycleMs', 130);
fid = fopen(fullfile(proj, 'reprojection_manifest.json'), 'w');
fprintf(fid, '{"schema": "rabbit_rhythm_reproject.manifest.v1", "probe": true}');
fclose(fid);
% Raw frames (int16 counts): an AP per tissue pixel, upstroke at the beat + its activation - 20 ms
rng(1);
A = canvas;
tis = isfinite(A);
ap = @(a, delay) ap_trace(a + delay, beats, T);
raw = 1000 + 2 * randn(w, 4 * w, T);
[ri, ci] = find(tis);
for q = 1:numel(ri)
    raw(ri(q), ci(q), :) = squeeze(raw(ri(q), ci(q), :))' + ap(A(ri(q), ci(q)), 0);
end
raw = double(int16(round(raw)));
rec_file = fullfile(root, 'recording.fits');
fitswrite(int16(raw), rec_file);
info = dir(rec_file);
% A late patch (S7): delay ms on the upper half of ROI row `row` (the
% top of the sphere, seen by three or four Views), frame 1 unchanged
noise = raw - 1000;
for q = 1:numel(ri)
    noise(ri(q), ci(q), :) = squeeze(noise(ri(q), ci(q), :))' - ap(A(ri(q), ci(q)), 0);
end
    function R = plant(R, row, delay)
        cols = bounds(row, 2):bounds(row, 4);
        m = false(size(A));
        m(1:round(w / 2), cols) = true;
        [pr, pc] = find(m & tis);
        for qq = 1:numel(pr)
            R(pr(qq), pc(qq), 2:end) = round(1000 + squeeze(noise(pr(qq), pc(qq), 2:end))' + ...
                ap_trace(A(pr(qq), pc(qq)) + delay, beats, T, 2));
        end
    end
sc.plant = @plant;

% The recipe (om_recipe.v2), as rabbit_om_recipe.snapshot writes it
rows = {'View2', 'View3', 'View1', 'View4'};
rv = [2 3 1 4];
src_hw = [w 4 * w];
lin = reshape(1:prod(src_hw), src_hw);
row_px = @(M) arrayfun(@(j) reshape(lin(M & (1:src_hw(2) >= bounds(j, 2) & 1:src_hw(2) <= bounds(j, 4))), [], 1), ...
    1:4, 'UniformOutput', false);
vrec = @(px) struct('row', num2cell(1:4), 'view', rows, 'n_src_px', cellfun(@numel, px, 'UniformOutput', false), ...
    'sha', cellfun(@(x) rabbit_cv_map.map_hash(double(x(:)')), px, 'UniformOutput', false), 'src_idx', px);
b = 2;
c0 = round(w / 2);
% Seed: binned pixel (c0/2, c0/2) of row 1 = the b x b block at (c0-1..c0)
Ms = false(src_hw); Ms(c0 - 1:c0, c0 - 1:c0) = true;
Mr = false(src_hw); Mr(c0 - 4:c0 + 3, c0 - 4:c0 + 3) = true;
% Pixel sizes (um per unbinned pixel, View1..View4): the operator's own z / fx
op = r.weifr_operator;
p_view = nan(1, 4);
for v = 1:4
    [~, ~, z] = rabbit_multiview_projection.project(op.cams(v), r.centroids);
    p_view(rv(v)) = median(z(op.weights(:, v) > 0)) / op.cams(v).fx;
end
um = 1000 * p_view;
mk = @(step, params, bb, oa) struct('step', step, 'params', params, 'binning_before', bb, 'binning', ...
    bb * (1 + strcmp(step, 'bin')), 'canvas_hw', src_hw / bb, 'fps', fps, 'n_frames', T - clip0, 'on_average', oa);
mask_rec = struct('mask_n', nnz(tis), 'mask_hw', src_hw, 'mask_sha', rabbit_cv_map.map_hash(double(tis)));
gm = struct('id', 1, 'source', 'maps', 'map_type', 'activation time', 'map_type_code', 1, 'method', 'df/dt', ...
    'method_code', 1, 'percent', 50, 'interp_factor', [], 'apd_percent', 80, 'rmp_method', 'pre', 'rmp_code', 1, ...
    'seed_rc_binned', [c0 c0] / 2, 'seed_canvas_idx', [], 'b', b, 'act2d_at_seed', A(c0, c0), 'index_shift', [], ...
    'index_shift_s', [], 'zero_offset_ms', 0, 'zero', [], 'canvas_hw', src_hw / b);
gma = gm;
gma.id = 2;
gma.map_type = 'apd';
gma.map_type_code = 2;
steps = [mk('clip', struct('first', clip0 + 1, 'last', T, 'moved_to_source', true), 1, false), ...
    mk('keep_area', mask_rec, 1, false), mk('bin', struct('b', b), 1, false), ...
    mk('spatial_filter', struct('type', 'gaussian', 'n', 3, 'sigma', 0.5), b, false), ...
    mk('temporal_filter', struct('type', 'butterworth', 'cutoff_hz', 100, 'order', 3), b, false), ...
    mk('average_beats', struct(), b, false), mk('generate_map', gm, b, true)];
steps(3).binning = b;
steps_apd = [steps, mk('generate_map', gma, b, true)];
mrec = @(g, own) struct('id', g.id, 'type', g.map_type, 'source', 'maps', 'step', g, 'n_steps', numel(own), ...
    'last_on_average', 0, 'on_average_steps', [], 'mode_filters', [], 'new_zero_ms', 0, 'zero', [], ...
    'zero_offset_ms', 0, 'map_sha', 'probe', 'matches_app', true);
seed = struct('rc_binned', [c0 c0] / 2, 'b', b, 'block', [c0 - 1, c0, c0 - 1, c0], 'views', vrec(row_px(Ms)), ...
    'act2d_at_seed', A(c0, c0), 'fallback', []);
snap = struct('schema', 'om_recipe.v2', 'status', 'ok', 'app_commit', 'probe', 'made', '2026-12-07T00:00:00');
snap.source = struct('file', rec_file, 'type', '.fits', 'bytes', info.bytes, ...
    'mtime', char(datetime(info.datenum, 'ConvertFrom', 'datenum', 'Format', 'yyyy-MM-dd''T''HH:mm:ss')), ...
    'frame1_sha', rabbit_cv_map.map_hash(raw(:, :, 1)), 'fps_file', fps, 'n_frames_file', T, 'first_loaded', 1, ...
    'n_loaded', T, 'range_type', [], 'rows_flipped', false, 'polarity_flipped', false, 'polarity_how', '', ...
    'header', struct('ESHTMODE', 1, 'EXPOSURE', 0.001, 'KCT', 0.001, 'HBIN', 1, 'VBIN', 1, 'HEAD', 'synthetic'));
snap.frames = struct('start_idx', clip0 + 1:T, 'n', T - clip0);
snap.geometry = struct('region_bounds_src', bounds, 'rotation', 0, 'regions', 4, 'canvas_hw_unbinned', src_hw, ...
    'roi_row_views', rv, 'roi_rows', {rows}, 'geometry_changed', false);
snap.pixel_um_views = um;
snap.pixel_order = 'View1..View4';
snap.pixel_source = {'probe: the operator''s z / fx'};
snap.binning_final = b;
snap.lineage = struct('undo_crossed_average', false, 'lineage_broken', false, 'n_average_beats', 1, ...
    'n_steps_now', numel(steps_apd));
snap.steps = steps;
snap.beats = struct('first_beat', 1, 'last_beat', 3, 'ap_length', 1, 'deleted_beats', 2, 'n_doublings', 0, ...
    'window_length', win, 'kept', [1 3], 'starts_final', beats([1 3]) - clip0, ...
    'beat_locations', beats - clip0, 'fps_before', fps, 'fps_after', fps, 'detect_roi', 1, 'align_roi', 1, ...
    'detect_normalisation', 3);
snap.roi = struct('k', 1, 'views', vrec(row_px(Mr)));
snap.maps = struct('activation', mrec(gm, steps), 'apd', mrec(gma, steps_apd), ...
    'mode_filter', struct('activation', [], 'apd', []));
snap.maps.apd.steps = steps_apd;
snap.maps.apd.pre_average_same = true;
snap.seed = struct('activation', seed, 'apd', seed);
snap.keep = struct('from', 'keep_area', 'views', vrec(row_px(tis)));
cvs = struct('method', 'Bayly Method', 'smooth_activation', true, 'time_max_ms', 10, 'distance_max_mm', 3, ...
    'activation_cut_ms', Inf, 'outlier_test', 'none', 'pixel_um_views', um * b);
snap.cv = struct('CV_settings', cvs, 'outlier_on', false, 'outlier_test', 'none', 'outlier_window_px', [], ...
    's_med_mm', median(p_view) * b, 'from_map_id', 1, 'method', 'Bayly Method', 'stale', false, 'stale_why', '');
snap.video_normalisation = 3;
snap.limits = struct('activation', [], 'apd', [], 'cv', []);
snap.capture_errors = {};
snap.notes = {};
snap.keys = [];
[ok, why] = rabbit_om_recipe.check(snap);
if ~ok, error('probe:recipe', 'The probe''s recipe is refused by rabbit_om_recipe.check: %s', why); end
hwb = ceil(src_hw / b);
act2 = canvas(1:b:end, 1:b:end);
res2d = struct('schema', 'om2d.v1', 'canvas_hw', hwb, 'binning', b, 'keep', isfinite(act2), 'activation', act2, ...
    'apd', 70 + 0 * act2, 'cv_speed', 0.5 + 0 * act2, 'activation_zero', [], 'map_method', 'df/dt', ...
    'apd_percent', 80, 'rmp_method', 'pre', 'video_normalisation', 3);
p = struct('AngleCap', [], 'DepthTolerance', [], 'DisagreeMs', [], 'SnrWeight', false, 'MaskRule', 'fraction', ...
    'MinEdgeEdge', 0.55, 'OutlierMs', 30, 'OutlierSide', 'late', 'Frames', []);
sc.ctx = struct('run_dir', run_dir, 'proj_dir', proj, 'roi_json', json, 'mesh_file', mesh_path, 'r', r, 'p', p, ...
    'recipe', snap, 'results_2d', res2d, 'raw', raw, 'make_video', true, 'progress', @(fr, msg) true, ...
    'display_limits', []);
sc.r = r;
sc.raw = raw;
sc.canvas = canvas;
cen = r.centroids;
sc.truth = act(cen ./ vecnorm(cen, 2, 2) * 20);
end

function v = ap_trace(a, beats, T, from)
% Counts above baseline of one pixel: an AP per beat, upstroke at beat + a - 20 ms
if nargin < 4, from = 1; end
tt = (from - 1:T - 1);
v = zeros(1, numel(tt));
for bt = beats
    u = bt + a - 20;
    v = v + 300 ./ (1 + exp(-(tt - u) / 0.7)) .* (1 - 1 ./ (1 + exp(-(tt - u - 70) / 8)));
end
end

function c = bad_bounds(ctx)
c = ctx;
c.r.bounds = c.r.bounds(1:3, :);
end

function c = no_cams(ctx)
c = ctx;
c.r.weifr_operator = rmfield(c.r.weifr_operator, 'cams');
end

function t = param_diff(a, b)
% The operator settings that differ (names)
f = union(fieldnames(a), fieldnames(b));
d = {};
for k = 1:numel(f)
    if ~isfield(a, f{k}) || ~isfield(b, f{k}) || ~isequaln(a.(f{k}), b.(f{k})), d{end + 1} = f{k}; end %#ok<AGROW>
end
t = strjoin(d, ', ');
if isempty(t), t = 'none'; end
end

function [ok, det] = class4_check(A, run_dir)
% Class 4 on every undecided face and wherever the Views kept differ by
% more than DisagreeMs in their own 3-D activation (the projection cache's
% view_spread); the spread must be recorded on the faces with two Views
P = load(fullfile(run_dir, 'stages', 'reprojection3d', 'cache', 'projection.mat'));
sp = P.data.view_spread(:);
lim = P.data.op.params.DisagreeMs;
cls = double(A.face_class(:));
asg = P.data.op.assigned(:);
und = logical(A.undecided(:)) & asg;
far = asg & sp > lim;
multi = asg & sum(P.data.op.used, 2) >= 2;
ok = numel(sp) == numel(cls) && all(isfinite(sp(multi))) && all(cls(und) == 4) && all(cls(far) == 4);
det = sprintf(['spread recorded on %d of %d multi-View faces (median %.2f ms, max %.2f ms); undecided %d, ' ...
    'Views apart > %g ms %d; class 4 on %d faces'], nnz(isfinite(sp(multi))), nnz(multi), ...
    median(sp(multi), 'omitnan'), max(sp(multi)), nnz(und), lim, nnz(far), nnz(cls == 4));
end

function S = cover_of(op, v)
% A face's pixels in View row v: the operator's coverage (Sraw, or the rows of S)
if isfield(op, 'Sraw'), S = op.Sraw{v}; else, S = spones(op.S{v}); end
end

%% Small functions

function m = read_manifest(folder)
m = jsondecode(fileread(fullfile(folder, 'mesh3d_manifest.json')));
end

function v = read_cdf(path)
fid = fopen(path, 'r');
for k = 1:8, fgetl(fid); end
v = double(fread(fid, Inf, 'float32'));
fclose(fid);
end

function b = cdf_body(path)
fid = fopen(path, 'r');
for k = 1:8, fgetl(fid); end
b = fread(fid, Inf, '*uint8');
fclose(fid);
end

function s = cache_states(rec)
s = struct2cell(rec.cache);
s = s(cellfun(@ischar, s));
s = s(~startsWith(s, 'not needed') & ~startsWith(s, 'not made'));
end

function t = cache_text(rec)
f = fieldnames(rec.cache);
t = strjoin(cellfun(@(k) sprintf('%s %s', k, rec.cache.(k)), f(:)', 'UniformOutput', false), ', ');
end

function v = num_of(s, name)
v = NaN;
if isfield(s, name) && ~isempty(s.(name)), v = s.(name); end
end

function t = why_of(rec)
t = '';
if ~isempty(rec.why), t = [' (' rec.why ')']; end
end

function t = tf(x)
if x, t = 'yes'; else, t = 'no'; end
end

function img = shift_rows(img, dy)
% Map row j sees camera row j - dy (the per-View shift is added to the camera's projection)
img = circshift(img, dy, 1);
img(1:dy, :) = NaN;
end

%% Scene (as probe_multiview_projection)

function cams = ring_cameras(d, elev, f, w)
cams = struct('C', {}, 'R', {}, 'f', {}, 'w', {});
for k = 1:4
    az = 90 * (k - 1);
    C = d * [cosd(elev) * cosd(az), cosd(elev) * sind(az), sind(elev)];
    cams(k) = struct('C', C, 'R', look_at(C, [0 0 0], [0 0 1]), 'f', f, 'w', w);
end
end

function R = look_at(C, target, up)
z = target(:) - C(:);
z = z / norm(z);
x = cross(z, up(:));
if norm(x) < 1e-9, x = cross(z, [1; 0; 0]); end
x = x / norm(x);
y = cross(z, x);
R = [x'; y'; z'];
end

function img = render(cam, w, act)
% The sphere of radius 20 at the origin, ray cast at every pixel centre
[I, J] = meshgrid(1:w, 1:w);
x = (I(:) - 0.5 - w / 2) / cam.f;
y = (J(:) - 0.5 - w / 2) / cam.f;
d = [x y ones(numel(x), 1)] * cam.R;
d = d ./ vecnorm(d, 2, 2);
C = cam.C(:)';
b = d * C';
c = C * C' - 400;
disc = b .^ 2 - c;
tt = -b - sqrt(max(disc, 0));
hit = disc >= 0 & tt > 0;
val = nan(numel(x), 1);
X = C + tt(hit) .* d(hit, :);
val(hit) = act(X);
img = reshape(val, w, w);
end

function [pts, faces] = icosphere(level)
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

function q = rotm_to_quat(R)
tr = trace(R);
if tr > 0
    s = 2 * sqrt(tr + 1);
    q = [s / 4, (R(3, 2) - R(2, 3)) / s, (R(1, 3) - R(3, 1)) / s, (R(2, 1) - R(1, 2)) / s];
elseif R(1, 1) > R(2, 2) && R(1, 1) > R(3, 3)
    s = 2 * sqrt(1 + R(1, 1) - R(2, 2) - R(3, 3));
    q = [(R(3, 2) - R(2, 3)) / s, s / 4, (R(1, 2) + R(2, 1)) / s, (R(1, 3) + R(3, 1)) / s];
elseif R(2, 2) > R(3, 3)
    s = 2 * sqrt(1 + R(2, 2) - R(1, 1) - R(3, 3));
    q = [(R(1, 3) - R(3, 1)) / s, (R(1, 2) + R(2, 1)) / s, s / 4, (R(2, 3) + R(3, 2)) / s];
else
    s = 2 * sqrt(1 + R(3, 3) - R(1, 1) - R(2, 2));
    q = [(R(2, 1) - R(1, 2)) / s, (R(1, 3) + R(3, 1)) / s, (R(2, 3) + R(3, 2)) / s, s / 4];
end
q = q / norm(q);
end

function write_ply(path, pts, faces)
fid = fopen(path, 'w');
fprintf(fid, ['ply\nformat ascii 1.0\nelement vertex %d\nproperty float x\n' ...
    'property float y\nproperty float z\nelement face %d\n' ...
    'property list uchar int vertex_indices\nend_header\n'], size(pts, 1), size(faces, 1));
fprintf(fid, '%.9g %.9g %.9g\n', pts');
fprintf(fid, '3 %d %d %d\n', (faces - 1)');
fclose(fid);
end
