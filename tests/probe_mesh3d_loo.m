function probe_mesh3d_loo
%% Probe: 3-D leave-one-out (rabbit_mesh3d_loo) and the operator fields it needs
% Collin Snitchler
% 07.12.2026
% Synthetic planes only (the plants are synthetic, not faults seen on the
% rig):
%   L1 rabbit_multiview_projection.leave_one_out(op, views), now per_view
%      + leave_one_out_values, gives the pre-refactor operator exactly
%      (baseline: the class at commit ae50238, from git)
%   L2 two Views over a 3 mm seam strip: a local +20 ms patch (1.5 mm) in
%      View2 is left out by consensus on >= 90 % of the faces consensus
%      decides, View1 never; without the plant nothing is left out; a
%      whole-View +20 ms in View2 cannot be told: consensus only keeps the
%      View of the nearer one-View side near the band edges, Fallback
%      'none' keeps both elsewhere (undecided), the default gives those the
%      2-D rule; either way only the lower-weight View is ever left out
%   L2d a 12 mm two-View band, 2 ms/mm slope, patches at random centres:
%      the grown disc decides more faces than the fixed 2 mm one, all
%      right; nothing left out without plants
%   L2e faces no View sees (value 0 in the blend) are not consensus faces
%   L3 the late filter flags a small planted late patch only
%   L4 faces with three or more Views use the existing loop exactly
%   L5 op.cams, op.Sraw, op.visible, op.z present; S from Sraw; every
%      pre-refactor field of build unchanged
%   L6 view_activations: each View's series only on the dilated
%      multi-View faces, the chain's values in place, progress in [0 1],
%      cancel stops it (rabbit_mesh3d.project_raw_view stubbed here)
%   L7 compare_modes counts and words
% Usage: matlab -batch "addpath('<repo>/tests'); probe_mesh3d_loo"
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
MV = 'rabbit_multiview_projection';
pass = 0;
fail = 0;
skip = 0;
root = tempname;
mkdir(root);
old_path = path;
cleanup = onCleanup(@() restore(root, old_path));
t_all = tic;

%% Plane seen by three cameras (real operator)
act = @(X) 50 + 0.4 * X(:, 1) + 0.3 * X(:, 2);
[pts, cells] = plane_grid(-12:0.6:12, -12:0.6:12);
cen = (pts(cells(:, 1), :) + pts(cells(:, 2), :) + pts(cells(:, 3), :)) / 3;
nrm = repmat([0 0 1], size(cells, 1), 1);
nF = size(cells, 1);
cams = struct([]);
dirs = [0 0; 35 0; 35 180];
for k = 1:3
    tilt = dirs(k, 1); az = dirs(k, 2);
    C = 150 * [sind(tilt) * cosd(az), sind(tilt) * sind(az), cosd(tilt)];
    c = pinhole(C, 600, 100, 100);
    if isempty(cams), cams = c; else, cams(k) = c; end
end
views = cell(1, 3);
for k = 1:3, views{k} = render(cams(k), 200, 200, 12, act); end
% View3 30 ms late on a 3 mm patch (synthetic)
planted = views;
[P3, ok3] = pixel_points(cams(3), 200, 200);
d3 = hypot(P3(:, 1) - 4, P3(:, 2) - 4);
v3 = planted{3};
v3(ok3 & d3 < 3) = v3(ok3 & d3 < 3) + 30;
planted{3} = v3;
opts = struct('AngleCap', 85, 'DepthTolerance', 0.005, 'DisagreeMs', 15, 'MinEdgeEdge', 0.55, ...
    'LeaveOneOut', true);
op = rabbit_multiview_projection.build(planted, cams, pts, cells, cen, nrm, opts);

%% L1 / L5 against the pre-refactor class
[st, txt] = system(sprintf('git -C "%s" show ae50238:rabbit_multiview_projection.m', repo_dir));
if st == 0 && contains(txt, 'classdef rabbit_multiview_projection')
    base_dir = fullfile(root, 'base');
    mkdir(base_dir);
    fid = fopen(fullfile(base_dir, 'mv_base_probe.m'), 'w');
    fwrite(fid, strrep(txt, MV, 'mv_base_probe'));
    fclose(fid);
    addpath(base_dir);
    opb = mv_base_probe.build(planted, cams, pts, cells, cen, nrm, opts);
    [same, diffs] = same_fields(opb, op, {'timing'});
    record('L5 build: every pre-refactor field unchanged', same, strjoin([{'differ:'}, diffs], ' '));
    opb2 = mv_base_probe.leave_one_out(opb, planted);
    op2 = rabbit_multiview_projection.leave_one_out(op, planted);
    [same, diffs] = same_fields(opb2, op2, {'timing'});
    record('L1 leave_one_out == the pre-refactor loop (all fields)', ...
        same && nnz(op2.n_dropped) > 50 && isfield(op2, 'loo_dropped') && ...
        isequal(op2.loo_dropped, op.used & ~op2.used), ...
        sprintf('%d faces with drops, View3 dropped on %d; %s', nnz(op2.n_dropped), ...
        nnz(op2.dropped_view == 3), strjoin(diffs, ' ')));
else
    skip = skip + 2;
    fprintf('L1 SKIP no git baseline (commit ae50238)\nL5 SKIP (baseline part)\n');
end

ok_cams = isequal(op.cams, cams);
ok_sizes = numel(op.Sraw) == 3 && isequal(size(op.visible), [nF 3]) && isequal(size(op.z), [nF 3]);
ok_vis = isequal(op.visible, op.depth_visible);
zerr = 0;
serr = 0;
for k = 1:3
    pc = cen * cams(k).R' + cams(k).t(:)';
    zerr = max(zerr, max(abs(op.z(:, k) - pc(:, 3))));
    valid = double(isfinite(planted{k}(:)));
    Sw = op.Sraw{k} * spdiags(valid, 0, numel(valid), numel(valid));
    den = full(sum(Sw, 2));
    r = zeros(nF, 1);
    r(op.candidate(:, k)) = 1 ./ den(op.candidate(:, k));
    serr = max(serr, full(max(max(abs(spdiags(r, 0, nF, nF) * Sw - op.S{k})))));
    ok_sizes = ok_sizes && isequal(size(op.Sraw{k}), size(op.S{k})) && ...
        ~any(full(sum(op.Sraw{k}(~op.visible(:, k), :), 2)));
end
record('L5 op.cams, op.Sraw, op.visible, op.z; S = row-normalised Sraw x pixel weights', ...
    ok_cams && ok_sizes && ok_vis && zerr < 1e-9 && serr < 1e-12, ...
    sprintf('max |z - depth| %.2g, max |S - S(Sraw)| %.2g', zerr, serr));

%% L4 three or more Views: the existing loop
G3 = struct('centroids', cen, 'normals', nrm, 'area', tri_area(pts, cells));
A3 = rabbit_multiview_projection.per_view(op, planted);
Ab = rabbit_multiview_projection.apply(op, planted);
[use4, rec4] = rabbit_mesh3d_loo.decide(op, A3, Ab, G3, struct('pp', 0.13 * ones(nF, 1)), ...
    struct('OutlierFilter', false, 'ViewNames', {{'view1', 'view2', 'view3'}}));
ref = rabbit_multiview_projection.leave_one_out_values(op, A3);
three = sum(op.used & op.assigned, 2) >= 3;
record('L4 three or more Views: the existing loop exactly', ...
    nnz(three) > 500 && isequal(use4(three, :), ref.used(three, :)) && rec4.views(3).n_loop > 50 && ...
    rec4.views(3).n_loop == nnz(ref.loo_dropped(three, 3)) && rec4.n_three_plus == nnz(three), ...
    sprintf('%d three-View faces, View3 left out on %d (loop %d)', nnz(three), rec4.views(3).n_dropped, ...
    nnz(ref.loo_dropped(three, 3))));

%% Two Views over a 3 mm strip (fabricated operator)
[p2, c2] = plane_grid(-10:0.25:10, -6:0.25:6);
cen2 = (p2(c2(:, 1), :) + p2(c2(:, 2), :) + p2(c2(:, 3), :)) / 3;
n2 = size(c2, 1);
G = struct('centroids', cen2, 'normals', repmat([0 0 1], n2, 1), 'area', tri_area(p2, c2));
x = cen2(:, 1);
op0 = two_view_op(x);
truth = 40 + 0.5 * x + 0.3 * cen2(:, 2);
rng(7);
noise = 0.5 * randn(n2, 2);
near = abs(x) < 2.5;                       % the dilated set
px = struct('pp', 0.13 * ones(n2, 1));
lo = struct('ViewNames', {{'view1', 'view2'}});
two = sum(op0.used, 2) == 2;

[A3n, Abn] = two_view_values(op0, truth, noise, near, zeros(n2, 2));
[use, rec] = rabbit_mesh3d_loo.decide(op0, A3n, Abn, G, px, lo);
record('L2a no plant: nothing left out, nothing undecided', ...
    isequal(use, op0.used) && rec.n_undecided == 0 && all(rec.n_dropped_per_view == 0) && ...
    rec.n_two_view == nnz(two), sprintf('%d two-View faces; %s', rec.n_two_view, rec.text{1}));

patch = hypot(x, cen2(:, 2)) < 1.5;
plant = zeros(n2, 2);
plant(patch, 2) = 20;
[A3p, Abp] = two_view_values(op0, truth, noise, near, plant);
lon = struct('ViewNames', {{'view1', 'view2'}}, 'Fallback', 'none');
[use, rec] = rabbit_mesh3d_loo.decide(op0, A3p, Abp, G, px, lon);
pf = patch & two;
decided = pf & any(rec.reason == 2, 2);
drop2 = decided & ~use(:, 2) & use(:, 1);
record('L2b local +20 ms patch in View2: View2 left out on >= 90 % of the faces consensus decides, View1 never', ...
    nnz(decided) >= 0.5 * nnz(pf) && nnz(drop2) >= 0.9 * nnz(decided) && ~any(~use(:, 1) & op0.used(:, 1)) && ...
    ~any(~use(~patch, 2) & op0.used(~patch, 2)) && strcmp(rec.views(2).view, 'View2') && ...
    all(rec.consensus_r_mm(decided) <= rabbit_mesh3d_loo.CONSENSUS_MAX_MM + 1e-9), ...
    sprintf('%d patch faces, consensus decided %d (disc median %.2f mm), View2 left out on %d, undecided %d', ...
    nnz(pf), nnz(decided), median(rec.consensus_r_mm(decided)), nnz(drop2), nnz(pf & rec.undecided)));

plant = zeros(n2, 2);
plant(:, 2) = 20;
[A3w, Abw] = two_view_values(op0, truth, noise, near, plant);
[use, rec] = rabbit_mesh3d_loo.decide(op0, A3w, Abw, G, px, lon);
[use_d, rec_d] = rabbit_mesh3d_loo.decide(op0, A3w, Abw, G, px, lo);
dis = rec_d.why_undecided > 0;
Ar = A3w;
Ar(~dis, :) = NaN;
ref = rabbit_multiview_projection.leave_one_out_values(setfield(setfield(op0, 'dropped_view', ...
    zeros(n2, 1)), 'n_dropped', zeros(n2, 1)), Ar); %#ok<SFLD>
lw = double(op0.weights(:, 2) < op0.weights(:, 1)) + 1;        % lower-weight View
gone = op0.used & ~use;
gone_d = op0.used & ~use_d;
lw_only = @(g) all(sum(g(two, :), 2) <= 1) && ~any(g(sub2ind([n2 2], find(two), 3 - lw(two))));
ok_none = rec.n_decided < 0.2 * rec.n_disagree && rec.n_undecided == rec.n_disagree - rec.n_decided && ...
    lw_only(gone) && ~isempty(rec.warning);
ok_def = lw_only(gone_d) && nnz(any(gone_d, 2)) == rec_d.n_disagree && rec_d.n_undecided == 0 && ...
    isequal(use_d(dis, :), ref.used(dis, :)) && rec_d.n_fallback == nnz(dis) && contains(rec_d.warning, 'lower-weight');
record(['L2c whole-View +20 ms in View2: consensus only near the band edges, the rest undecided (none) or ' ...
    'the 2-D rule (default); only the lower-weight View left out'], ...
    rec.n_disagree > 0.9 * nnz(two) && ok_none && ok_def, ...
    sprintf('%d disagreeing; none: consensus %d, undecided %d | default: lower weight %d | %s', rec.n_disagree, ...
    rec.n_decided, rec.n_undecided, rec_d.n_fallback, rec_d.warning));

%% L2d a 12 mm two-View band, 2 ms/mm, patches at random centres
[p4, c4] = plane_grid(-15:0.25:15, -10:0.25:10);
cen4 = (p4(c4(:, 1), :) + p4(c4(:, 2), :) + p4(c4(:, 3), :)) / 3;
n4 = size(c4, 1);
G4 = struct('centroids', cen4, 'normals', repmat([0 0 1], n4, 1), 'area', tri_area(p4, c4));
x4 = cen4(:, 1);
op4 = band_op(x4, 6);
truth4 = 20 + 2 * x4 + 0.5 * cen4(:, 2);
rng(11);
noise4 = 0.5 * randn(n4, 2);
near4 = true(n4, 1);
px4 = struct('pp', 0.13 * ones(n4, 1));
two4 = sum(op4.used, 2) == 2;
[A3q, Abq] = two_view_values(op4, truth4, noise4, near4, zeros(n4, 2));
[use_np, rec] = rabbit_mesh3d_loo.decide(op4, A3q, Abq, G4, px4, lo);
ok_np = isequal(use_np, op4.used) && rec.n_disagree == 0;
rng(5);
cand = find(two4 & abs(cen4(:, 2)) < 8);
cand = cand(randperm(numel(cand)));
centres = [];
plant = zeros(n4, 2);
for k = 1:numel(cand)
    if numel(centres) >= 6, break; end
    f = cand(k);
    if ~isempty(centres) && min(vecnorm(cen4(centres, :) - cen4(f, :), 2, 2)) < 5, continue; end
    centres(end + 1) = f; %#ok<AGROW>
    v = 1 + mod(numel(centres), 2);
    plant(vecnorm(cen4 - cen4(f, :), 2, 2) <= 1.5 & two4, v) = 20;
end
pf4 = any(plant > 0, 2);
pv4 = 1 + (plant(:, 2) > 0);
[A3q, Abq] = two_view_values(op4, truth4, noise4, near4, plant);
[use_f, rec_f] = rabbit_mesh3d_loo.decide(op4, A3q, Abq, G4, px4, struct('ConsensusMaxMm', 2, 'Fallback', 'none'));
[use_g, rec_g] = rabbit_mesh3d_loo.decide(op4, A3q, Abq, G4, px4, struct('Fallback', 'none'));
dec_f = pf4 & any(rec_f.reason == 2, 2);
dec_g = pf4 & any(rec_g.reason == 2, 2);
right_g = dec_g & ~use_g(sub2ind([n4 2], (1:n4)', pv4)) & use_g(sub2ind([n4 2], (1:n4)', 3 - pv4));
right_f = dec_f & ~use_f(sub2ind([n4 2], (1:n4)', pv4));
record(['L2d 12 mm band, 2 ms/mm, random centres: the grown disc decides more (>= 90 % of the patch faces ' ...
    'within 1 mm of the band middle), all right; no plant: nothing'], ...
    ok_np && nnz(dec_g) > nnz(dec_f) && nnz(dec_g) >= 0.9 * nnz(pf4 & abs(x4) <= 1) && nnz(right_g) == nnz(dec_g) && ...
    nnz(right_f) == nnz(dec_f) && ~any(any(op4.used & ~use_g, 2) & ~pf4), ...
    sprintf(['%d patches, %d faces; 2 mm disc: decided %d; grown (to %g mm): decided %d, right %d, disc ' ...
    'median %.2f max %.2f mm, too few %d, too close %d; no plant: %d left out'], numel(centres), nnz(pf4), nnz(dec_f), ...
    rabbit_mesh3d_loo.CONSENSUS_MAX_MM, nnz(dec_g), nnz(right_g), median(rec_g.consensus_r_mm(dec_g)), ...
    max(rec_g.consensus_r_mm(dec_g)), nnz(pf4 & rec_g.why_undecided == 1), nnz(pf4 & rec_g.why_undecided == 2), ...
    nnz(op4.used & ~use_np)));

%% L2e faces no View sees are not consensus faces
op5 = op0;
off = cen2(:, 2) > 3 & ~two;
op5.used(off, :) = false;
op5.assigned(off) = false;
Ab5 = Abp;
Ab5(off) = 0;
Ab6 = Abp;
Ab6(off) = NaN;
[u5, r5] = rabbit_mesh3d_loo.decide(op5, A3p, Ab5, G, px, lo);
[u6, r6] = rabbit_mesh3d_loo.decide(op5, A3p, Ab6, G, px, lo);
record('L2e faces no View sees (blend 0 there) change nothing', isequal(u5, u6) && ...
    isequaln(r5.consensus_r_mm, r6.consensus_r_mm) && nnz(off) > 100, sprintf('%d unseen faces', nnz(off)));

%% L3 late filter: a small late patch in View2
lp = hypot(x - 0.5, cen2(:, 2) - 1) < 0.2 & two;
plant = zeros(n2, 2);
plant(lp, 2) = 40;
[A3l, Abl] = two_view_values(op0, truth, noise, near, plant);
[use, rec] = rabbit_mesh3d_loo.decide(op0, A3l, Abl, G, px, lo);
flag = rec.reason == 1;
record('L3 late filter flags the planted late patch only', ...
    any(flag(:, 2)) && ~any(flag(~lp, 2)) && ~any(flag(:, 1)) && nnz(flag(lp, 2)) == nnz(lp) && ...
    all(use(lp, 1)) && rec.views(2).n_late == nnz(lp), ...
    sprintf('%d planted faces, %d flagged', nnz(lp), nnz(flag(:, 2))));
[use, rec] = rabbit_mesh3d_loo.decide(op0, A3n, Abn, G, px, struct('Window', [0 41]));
fl = rec.reason == 5;                      % window drops, counted apart from late drops (reason 1)
record('L3b beat window: only values outside [lo hi] flagged (counted apart), never a face''s last View', ...
    nnz(fl) > 0 && all(A3n(fl) > 41) && all(sum(use, 2) >= 1 | ~any(op0.used, 2)) && ...
    rec.views(1).n_window + rec.views(2).n_window == nnz(fl) && contains(strjoin(rec.text, ' '), '0-41 ms'), ...
    sprintf('%d flagged outside 0-41 ms (View1 %d, View2 %d; late %d, %d)', nnz(fl), rec.views(1).n_window, ...
    rec.views(2).n_window, rec.views(1).n_late, rec.views(2).n_late));

%% L6 view_activations with a stubbed rabbit_mesh3d.project_raw_view
stub_dir = fullfile(root, 'stub');
mkdir(stub_dir);
write_stub(stub_dir);
addpath(stub_dir);
if strcmp(fileparts(which('rabbit_mesh3d')), stub_dir)
    T = 120;
    t_ms = 0:T - 1;
    tv = truth + [0 3];                    % View2 3 ms later
    raw = zeros(n2, T, 2);
    for v = 1:2
        raw(:, :, v) = 1 ./ (1 + exp(-(t_ms - tv(:, v)) / 1.5));
    end
    calls = {};
    fracs = [];
    chain = @(Y, faces, v) chain_peak_slope(Y);
    prog = @(f, m) note(f, m);
    A3v = rabbit_mesh3d_loo.view_activations(op0, [], raw, 1:T, [], G, chain, prog, ...
        struct('DilateMm', 1, 'ViewNames', {{'view1', 'view2'}}));
    multi = sum(op0.used, 2) >= 2;
    dmin = inf(n2, 1);
    cm = cen2(multi, :);
    for i = 1:n2
        dmin(i) = min(vecnorm(cm - cen2(i, :), 2, 2));
    end
    want = dmin <= 1 & op0.candidate;
    err = abs(A3v(want) - tv(want));
    record('L6 view_activations: the dilated multi-View faces only, chain values in place, progress', ...
        isequal(isfinite(A3v), want) && max(err) < 0.6 && all(diff(fracs) >= 0) && ...
        all(fracs >= 0 & fracs <= 1) && fracs(end) == 1 && any(contains(calls, 'View2')), ...
        sprintf('%d + %d faces (View1, View2), max |err| %.2f ms, %d progress calls', ...
        nnz(want(:, 1)), nnz(want(:, 2)), max(err), numel(fracs)));
    try
        rabbit_mesh3d_loo.view_activations(op0, [], raw, 1:T, [], G, chain, @(f, m) false);
        cancelled = false;
    catch e
        cancelled = strcmp(e.identifier, 'analyse_om:Mesh3d:Cancelled');
    end
    record('L6b progress returning false cancels', cancelled, '');
else
    skip = skip + 2;
    fprintf('L6 SKIP the stub rabbit_mesh3d is shadowed (%s)\n', which('rabbit_mesh3d'));
end

%% L7 compare_modes
op2d = op0;
op2d.loo_dropped = false(n2, 2);
use3 = op0.used;
use3(patch & two, 2) = false;
[cmp, warn] = rabbit_mesh3d_loo.compare_modes(op2d, use3, op0, {'view2', 'view3'});
heavy = patch & two & op0.weights(:, 2) >= 0.1;
record('L7 compare_modes: per View counts, warning names the View number', ...
    cmp(2).n_3d_not_2d == nnz(heavy) && cmp(1).n_3d_not_2d == 0 && cmp(2).n_2d_not_3d == 0 && ...
    contains(warn, 'left out View3 on') && strcmp(cmp(1).view, 'View2'), warn);

fprintf('PROBE_MESH3D_LOO RESULT: %d passed, %d failed, %d skipped (%.1f s)\n', pass, fail, skip, toc(t_all));
if fail ~= 0
    error('PROBE_FAIL probe_mesh3d_loo');
end
fprintf('PROBE_OK probe_mesh3d_loo %d/0\n', pass);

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

    function ok = note(f, m)
        fracs(end + 1) = f;
        calls{end + 1} = m;
        ok = true;
    end
end

function restore(root, old_path)
path(old_path);
if exist(root, 'dir'), rmdir(root, 's'); end
end

function a = chain_peak_slope(Y)
% Stand-in for the 3-D chain: time of the steepest upstroke (ms, 1 ms
% samples, parabolic peak)
d = diff(double(Y), 1, 2);
[~, k] = max(d, [], 2);
k = min(max(k, 2), size(d, 2) - 1);
n = size(d, 1);
y0 = d(sub2ind(size(d), (1:n)', k - 1));
y1 = d(sub2ind(size(d), (1:n)', k));
y2 = d(sub2ind(size(d), (1:n)', k + 1));
den = y0 - 2 * y1 + y2;
sh = zeros(n, 1);
g = abs(den) > eps;
sh(g) = 0.5 * (y0(g) - y2(g)) ./ den(g);
a = (k - 1) + 0.5 + sh;       % midpoint of the steepest sample pair
a(~all(isfinite(Y), 2)) = NaN;
end

function write_stub(d)
fid = fopen(fullfile(d, 'rabbit_mesh3d.m'), 'w');
fprintf(fid, '%s\n', 'classdef rabbit_mesh3d', '    % probe stub', '    methods (Static)', ...
    '        function Y = project_raw_view(op, v, faces, F0, rd, idx, geo, progress) %#ok<INUSL>', ...
    '            Y = single(rd(faces, idx, v));', ...
    '            if ~isempty(progress), progress(1, ''projected''); end', ...
    '        end', '    end', 'end');
fclose(fid);
end

function op = two_view_op(x)
% View1 on x < 1.5 mm, View2 on x > -1.5 mm; linear weights over the strip
n = numel(x);
used = [x < 1.5, x > -1.5];
w = double(used);
s = used(:, 1) & used(:, 2);
w(s, 1) = (1.5 - x(s)) / 3;
w(s, 2) = 1 - w(s, 1);
op = struct('used', used, 'assigned', true(n, 1), 'candidate', used, 'weights', w, ...
    'theta', zeros(n, 2), 'ledge', w, 'params', struct('DisagreeMs', 15));
op = blend_fields(op);
end

function op = blend_fields(op)
% What rabbit_multiview_projection.blend needs (the loop ends with a blend)
n = size(op.used, 1);
op.S = {speye(n), speye(n)};
op.capped_only = false(n, 1);
op.one_low_left = false(n, 1);
op.params.DirectShare = 0.8;
op.params.MinEdgeDirect = 0.2;
op.params.MinEdgeDefault = 0.1;
end

function op = band_op(x, h)
% View1 on x < h, View2 on x > -h; linear weights over the band
n = numel(x);
used = [x < h, x > -h];
w = double(used);
s = used(:, 1) & used(:, 2);
w(s, 1) = (h - x(s)) / (2 * h);
w(s, 2) = 1 - w(s, 1);
op = struct('used', used, 'assigned', true(n, 1), 'candidate', used, 'weights', w, ...
    'theta', zeros(n, 2), 'ledge', w, 'params', struct('DisagreeMs', 15));
op = blend_fields(op);
end

function [A3, Ab] = two_view_values(op0, truth, noise, near, plant)
A3 = nan(numel(truth), 2);
for v = 1:2
    g = op0.used(:, v) & near;
    A3(g, v) = truth(g) + noise(g, v) + plant(g, v);
end
% The op0 blend everywhere (own values, plants included)
own = truth + noise + plant;
Ab = sum(op0.weights .* own, 2);
end

function c = pinhole(C, f, cx, cy)
R = look_at(C, [0 0 0], [0 1 0]);
c = struct('model', 'PINHOLE', 'fx', f, 'fy', f, 'cx', cx, 'cy', cy, 'k1', 0, 'k2', 0, 'p1', 0, ...
    'p2', 0, 'R', R, 't', -R * C(:), 'centre', C(:), 'shift', [0 0], 'scale', [1 1]);
end

function R = look_at(C, target, up)
% World-to-camera rotation of a camera at C looking at target (y down)
z = target(:) - C(:);
z = z / norm(z);
xa = cross(z, up(:));
if norm(xa) < 1e-9, xa = cross(z, [1; 0; 0]); end
xa = xa / norm(xa);
y = cross(z, xa);
R = [xa'; y'; z'];
end

function [P, ok] = pixel_points(c, nr, nc)
% The plane z = 0 point under each pixel centre (column-major)
[u, v] = meshgrid(1:nc, 1:nr);
xn = (u(:) - 0.5 - c.cx) / c.fx;
yn = (v(:) - 0.5 - c.cy) / c.fy;
d = [xn, yn, ones(numel(xn), 1)] * c.R;     % world directions (R' d)
s = -c.centre(3) ./ d(:, 3);
P = c.centre(:)' + s .* d;
ok = s > 0;
end

function img = render(c, nr, nc, half, act)
[P, ok] = pixel_points(c, nr, nc);
ok = ok & abs(P(:, 1)) <= half & abs(P(:, 2)) <= half;
img = nan(nr, nc);
img(ok) = act(P(ok, :));
end

function [pts, cells] = plane_grid(xs, ys)
[X, Y] = meshgrid(xs, ys);
pts = [X(:), Y(:), zeros(numel(X), 1)];
ny = numel(ys);
nx = numel(xs);
id = reshape(1:numel(X), ny, nx);
a = id(1:end - 1, 1:end - 1); b = id(2:end, 1:end - 1);
c = id(1:end - 1, 2:end); d = id(2:end, 2:end);
cells = [a(:) c(:) b(:); b(:) c(:) d(:)];
end

function a = tri_area(pts, cells)
a = 0.5 * vecnorm(cross(pts(cells(:, 2), :) - pts(cells(:, 1), :), ...
    pts(cells(:, 3), :) - pts(cells(:, 1), :), 2), 2, 2);
end

function [same, diffs] = same_fields(a, b, ignore)
% Every field of a present and equal in b (ignore: names skipped)
diffs = {};
for f = fieldnames(a)'
    if any(strcmp(f{1}, ignore)), continue; end
    if ~isfield(b, f{1}) || ~isequaln(a.(f{1}), b.(f{1}))
        diffs{end + 1} = f{1}; %#ok<AGROW>
    end
end
same = isempty(diffs);
end
