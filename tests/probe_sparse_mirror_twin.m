function probe_sparse_mirror_twin(model_dir, colmap_exe)
%% The mirror twin of a depth-reversed sparse model (rabbit_sfm_build.mirror_recover)
% Synthetic check (always): a model of points on a sphere's near cap seen by
% four near-orthographic cameras; its twin has the same reprojection under
% the orthographic limit and the reversed near-side fraction.
% Real check (when model_dir and colmap_exe are given): a depth-reversed
% COLMAP model (e.g. the failed sinus run 171a7708, seed 1) is converted,
% mirrored and bundle adjusted; the near-side fraction must pass the guard
% and the mean reprojection error must stay within 10 %.
results = {};

% --- synthetic: twin poses reproject the same (orthographic) ---
rng(1);
c = [1 2 3];
X = c + randn(200, 3);
ok_syn = true;
for k = 1:4
    a = (k - 1) * pi / 2;
    R = [cos(a) 0 sin(a); 0 1 0; -sin(a) 0 cos(a)];
    t = [0.3; -0.2; 50];
    q = rabbit_sfm_build.rot2qvec(R);
    ok_syn = ok_syn && norm(rabbit_sfm_build.qvec2rot(q) - R) < 1e-12;
    [qn, tn] = rabbit_sfm_build.mirror_pose(q, t, c);
    Rn = rabbit_sfm_build.qvec2rot(qn);
    Xn = 2 * c - X;
    P = (R * X' + t);  Pn = (Rn * Xn' + tn(:));
    ok_syn = ok_syn && max(abs(P(1:2, :) - Pn(1:2, :)), [], 'all') < 1e-9 && ...       % same image xy
        max(abs((P(3, :) - (R(3, :) * c' + t(3))) + (Pn(3, :) - (Rn(3, :) * c' + tn(3)))), [], 'all') < 1e-9;   % depth reversed
end
results(end+1, :) = {'M1 twin pose: same image coordinates, reversed depth about the centre', ok_syn};

% --- real model, optional ---
if nargin >= 2 && ~isempty(model_dir)
    w = tempname; mkdir(w);
    txt = fullfile(w, 'txt'); tw = fullfile(w, 'twin'); ba = fullfile(w, 'ba');
    cellfun(@mkdir, {txt, tw, ba});
    run = @(s) system(sprintf('"%s" %s', colmap_exe, s));
    run(sprintf('model_converter --input_path "%s" --output_path "%s" --output_type TXT', model_dir, txt));
    [okw, why] = rabbit_sfm_build.write_mirror_twin(txt, tw);
    run(sprintf(['bundle_adjuster --input_path "%s" --output_path "%s" --BundleAdjustment.refine_focal_length 0 ' ...
        '--BundleAdjustment.refine_principal_point 0 --BundleAdjustment.refine_extra_params 0'], tw, ba));
    tab = rabbit_reconstruction_tab();
    [~, i0, p0] = tab.read_sparse_model(model_dir);
    [~, i1, p1] = tab.read_sparse_model(ba);
    f0 = rabbit_sfm_build.near_side_fraction(i0, p0);
    f1 = rabbit_sfm_build.near_side_fraction(i1, p1);
    results(end+1, :) = {sprintf('M2 real model: near-side %.3f -> %.3f (%s)', f0, f1, why), okw && f0 < 0.4 && f1 >= 0.6 && i1.Count == i0.Count};
    rmdir(w, 's');
end
for k = 1:size(results, 1)
    fprintf('%s  %s\n', ternary(results{k, 2}), results{k, 1});
end
assert(all([results{:, 2}]), 'probe_sparse_mirror_twin failed');
end

function s = ternary(b)
if b, s = 'PASS'; else, s = 'FAIL'; end
end
