function probe_membrane_sealed

%% Probe: the sealed membrane keeps the fitted surface closed
% Collin Snitchler
% 03.12.2026
% Checks (rabbit_membrane_fit on an ellipsoid cloud with an open base, and
% the recipe setting):
%   S1 seal 1: nothing is cut, the mesh is closed (no boundary edge) and one
%      piece; the record says sealed and the unsupported base region
%   S2 seal 0 (the default): the base is cut as before (boundary edges)
%   S3 the sealed and the cut mesh agree where the cloud is (same vertices
%      above the base)
%   S4 the built-in recipe seals the membrane; a value other than true or
%      false is refused; its description says so

assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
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

radii = [0.030 0.025 0.020];
base_level = -0.5 * radii(3);                 % no points below this height: the open base
rng(7);
d = randn(60000, 3);
d = d ./ sqrt(sum(d .^ 2, 2));
points = d .* radii;
points = points(points(:, 3) >= base_level, :);
points = points(1:min(20000, size(points, 1)), :);
points = points + 0.002 * mean(radii) * randn(size(points));
opts = struct('stage1_iterations', 30, 'stage2_iterations', 15);

opts_s = opts;
opts_s.seal = 1;
[Vs, Fs, rep_s] = rabbit_membrane_fit(points, [], opts_s);
nb = n_boundary_edges(Fs);
check('S1 sealed: closed, one piece, the unsupported base recorded', nb == 0 && ...
    isfield(rep_s.cut, 'sealed') && rep_s.cut.sealed && rep_s.cut.large_regions >= 1 && ...
    rep_s.cut.large_unsupported_mm2 > 0 && min(Vs(:, 3)) < base_level, ...
    sprintf('boundary edges %d, large regions %d', nb, rep_s.cut.large_regions));

[Vc, Fc, rep_c] = rabbit_membrane_fit(points, [], opts);
check('S2 not sealed: the base is cut', n_boundary_edges(Fc) > 0 && rep_c.cut.removed_regions >= 1 && ...
    ~isfield(rep_c.cut, 'sealed'), sprintf('boundary edges %d', n_boundary_edges(Fc)));

up_s = Vs(Vs(:, 3) > 0, :);
[~, dist] = knnsearch(Vc, up_s);
check('S3 the same surface where the cloud is', max(dist) < 0.01 * mean(radii), ...
    sprintf('largest distance %.3g', max(dist)));

R = rabbit_sfm_build.defaults('rabbit_4view_v1');
[ok_default, err_default] = rabbit_sfm_build.validate(R);
R2 = R;
R2.mesh.sealed_membrane = 2;
[ok_bad, err_bad] = rabbit_sfm_build.validate(R2);
said = any(contains(rabbit_sfm_build.describe(R), 'Membrane: sealed'));
check('S4 recipe: sealed by default, a bad value refused, described', isequal(R.mesh.sealed_membrane, true) && ...
    ok_default && ~ok_bad && contains(err_bad, 'sealed_membrane') && said, sprintf('%s | %s', err_default, err_bad));

fprintf('PROBE_MEMBRANE_SEALED RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_membrane_sealed %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_membrane_sealed\n');
    error('%d check(s) failed.', fail);
end
end

function n = n_boundary_edges(F)
e = sort([F(:, [1 2]); F(:, [2 3]); F(:, [3 1])], 2);
[~, ~, id] = unique(e, 'rows');
n = nnz(accumarray(id, 1) == 1);
end
