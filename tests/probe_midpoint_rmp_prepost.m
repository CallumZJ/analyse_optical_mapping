function probe_midpoint_rmp_prepost
%% Probe: Generate map, mid-point method with the RMP method "Pre/post"
% Collin Snitchler
% 03.12.2026
% The mid-point method with RMP "Pre/post" read the after-AP crossing from
% the pixel (k, l), which that loop never sets, so Generate map failed.
% Checks (headless, synthetic recording: 16 x 16 pixels, 120 frames at
% 1000 fps, one AP per pixel that returns exactly to its baseline, its
% upstroke later column by column):
%   M1 Generate map with mid-point and "Pre/post" makes a map: finite
%      times on every pixel, later along each row
%   M2 the map equals the one made with RMP "Pre" (the signals return to
%      the same baseline, so both resting potentials are the same)
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
addpath(fullfile(repo, 'tests', 'helpers'));
addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);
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

root = tempname; mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's')); %#ok<NASGU>
fps = 1000; n = 120;
[~, c] = ndgrid(1:16, 1:16);
up = 30 + 2 * (c - 1);                                 % upstroke frame, later along each row
stack = zeros(16, 16, n);
for k = 1:n
    t = k - up;                                        % frames since the upstroke began
    ap = min(max(t / 4, 0), 1) .* min(max((29 - t) / 10, 0), 1);   % 4-frame rise, plateau, 10-frame fall
    stack(:, :, k) = 100 + 1000 * ap;                  % exactly the baseline before and after
end
rec = fullfile(root, 'synthetic_midpoint.mat');
save(rec, 'stack');
a = analyse_optical_mapping;
app_cleanup = onCleanup(@() delete(a)); %#ok<NASGU>
headless_push('uigetfile', rec);
headless_push('inputdlg', {num2str(fps)});
headless_push('uiconfirm', 'Continue');
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
a.signalregiontype.Value = 'Rectangle';
headless_push('drawrectangle', [5 5 6 6]);
feval(a.signalregion.ButtonPushedFcn, a.signalregion, []);
a.localnormalise.Value = true;
feval(a.localnormalise.ValueChangedFcn, a.localnormalise, []);
a.maptype.Value = '1';
if ~isempty(a.maptype.ValueChangedFcn), feval(a.maptype.ValueChangedFcn, a.maptype, []); end
a.mapmethod.Value = '4';   % mid-point

maps = cell(1, 2);
errs = {'', ''};
rmp = {'2', '1'};                                      % Pre/post, then Pre
for r = 1:2
    a.rmpmethod.Value = rmp{r};
    a.processed_data.activation_map = [];
    headless_push('uiconfirm', 'Yes');
    try
        feval(a.generatemap.ButtonPushedFcn, a.generatemap, []);
        maps{r} = a.processed_data.activation_map;
    catch ME
        errs{r} = ME.message;
    end
end

m1 = maps{1};
later = ~isempty(m1) && all(all(diff(m1, 1, 2) > 0));
check('M1 mid-point with Pre/post makes a map, later along each row', isempty(errs{1}) && ...
    isequal(size(m1), [16 16]) && all(isfinite(m1(:))) && later, ...
    sprintf('error "%s", size %s, finite %d, later %d', errs{1}, mat2str(size(m1)), ...
    nnz(isfinite(m1)), later));
same = isempty(errs{2}) && isequal(size(maps{1}), size(maps{2})) && ~isempty(maps{2}) && ...
    max(abs(maps{1}(:) - maps{2}(:))) < 1e-9;
d = NaN;
if isequal(size(maps{1}), size(maps{2})) && ~isempty(maps{2}), d = max(abs(maps{1}(:) - maps{2}(:))); end
check('M2 Pre/post equals Pre when the signals return to the same baseline', same, ...
    sprintf('error "%s", max difference %g ms', errs{2}, d));

fprintf('PROBE_MIDPOINT_RMP_PREPOST RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_midpoint_rmp_prepost %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_midpoint_rmp_prepost\n');
    error('%d check(s) failed.', fail);
end
end
