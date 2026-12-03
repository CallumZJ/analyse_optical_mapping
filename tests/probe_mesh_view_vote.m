function probe_mesh_view_vote

%% Probe: the mesh step's silhouette filter by a vote of the views
% Collin Snitchler
% 03.12.2026
% Checks (rabbit_mesh_cleanup.view_vote_filter on synthetic cameras, four
% views of three frames each, and the recipe setting):
%   V1 a point outside the masks of one view only (that view's masks are
%      tight) is kept by the vote and dropped by the rule over all images
%   V2 a point outside the masks of two views is dropped by the vote
%   V3 a point inside every mask is kept by both
%   V4 the record: points tested, kept and removed, outside votes per view
%      and the removed points per view
%   V5 a point that lands in no image is dropped
%   V6 the built-in recipe drops a point only when 2 views are outside; a
%      negative setting is refused; its description says the vote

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

% Four cameras round the origin at 10 units, looking at it; 101 x 101 px
w = 101;
cams = struct('name', {}, 'R', {}, 't', {}, 'f', {}, 'c', {}, 'width', {}, 'height', {}, 'mask', {}, 'band', {});
dirs = [1 0 0; 0 1 0; -1 0 0; 0 -1 0];
for v = 1:4
    C = 10 * dirs(v, :);
    z = -C / norm(C);
    x = cross(z, [0 0 1]);
    x = x / norm(x);
    y = cross(z, x);
    R = [x; y; z];
    mask = true(w, w);
    if v == 4, mask(:) = false; end              % view 4's masks are tight everywhere
    if v == 3, mask(:, 1:50) = false; end        % view 3: its left half is outside
    for f = 1:3
        cams(end + 1) = struct('name', sprintf('syn_view%d_frame_%04d.tiff', v, f), 'R', R, ...
            't', -R * C(:), 'f', [100 100], 'c', [50 50], 'width', w, 'height', w, 'mask', mask, 'band', []); %#ok<AGROW>
    end
end
R3 = cams(7).R;
A = [0 0 0];                       % outside only in view 4
B = -2 * R3(1, :);                 % left in view 3 and outside in view 4
D = [0 0 100];                     % lands in no image (behind none, but far outside every frame)
X = [A; B; D];
[keep, rec] = rabbit_mesh_cleanup.view_vote_filter(X, cams, 0.9, 2);
pooled = rabbit_sfm_build.silhouette_filter(X, cams, 0.9);
check('V1 one tight view: kept by the vote, dropped over all images', keep(1) && ~pooled(1), ...
    sprintf('vote %d, pooled %d', keep(1), pooled(1)));
check('V2 two views outside: dropped', ~keep(2), sprintf('vote %d', keep(2)));
mask_all = cams;
for i = 1:numel(mask_all), mask_all(i).mask(:) = true; end
[k3, ~] = rabbit_mesh_cleanup.view_vote_filter(A, mask_all, 0.9, 2);
p3 = rabbit_sfm_build.silhouette_filter(A, mask_all, 0.9);
check('V3 inside every mask: kept by both', k3 && p3, sprintf('vote %d, pooled %d', k3, p3));
check('V4 record counts', rec.n_tested == 3 && rec.n_kept == 1 && rec.n_removed == 2 && ...
    isequal(rec.outside_per_view, [0 0 1 2]) && isequal(rec.removed_outside_per_view, [0 0 1 1]) && ...
    isequal(rec.points_by_outside_votes(1:3), [1 1 1]) && rec.n_landing_nowhere == 1 && ...
    isequal(rec.views, {'View2 (images _view1_)', 'View3 (images _view2_)', 'View1 (images _view3_)', ...
    'View4 (images _view4_)'}), jsonencode(rec));
check('V5 a point in no image is dropped', ~keep(3), sprintf('vote %d', keep(3)));

R = rabbit_sfm_build.defaults('rabbit_4view_v1');
[ok_default, err_default] = rabbit_sfm_build.validate(R);
R2 = R;
R2.mesh.silhouette_filter_min_views = -1;
[ok_bad, err_bad] = rabbit_sfm_build.validate(R2);
lines = rabbit_sfm_build.describe(R);
said = any(contains(lines, 'outside the tissue silhouette in at least 2 views'));
check('V6 recipe: 2 views by default, a negative value refused, described', R.mesh.silhouette_filter_min_views == 2 && ...
    ok_default && ~ok_bad && contains(err_bad, 'silhouette_filter_min_views') && said, ...
    sprintf('%s | %s', err_default, err_bad));

fprintf('PROBE_MESH_VIEW_VOTE RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_mesh_view_vote %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_mesh_view_vote\n');
    error('%d check(s) failed.', fail);
end
end
