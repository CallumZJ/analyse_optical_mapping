function probe_reconstruction_keep_area

%% Probe: the assisted area segmentation's keep area for the reconstruction images
% Collin Snitchler
% 03.12.2026
% Checks:
%   K1 a bright centre and a dim rim: the segmentation threshold (0.83,
%      relative to the frame's maximum) cuts the dim rim off; the run's own
%      tissue mask (log Otsu) keeps it
%   K2 a keep area of a 2x2 binned stack comes back at the recording's
%      frame size, the same pixels (rabbit_segmentation_masks.keep_in_frame)
%   K3 an all-ones keep area with its outlines kept is rebuilt from them
%   K4 the app's binning keeps the area and its outlines, and keep_in_frame
%      gives the confirmed area at the recording's size again
%   K5 the views panel of Regions: a random recording frame through
%      apply_regions' layout and back (keep_crops_for) is the same, view by view
%   K6 a real paced area (OM_KEEP_AREA_MAT, saved from the app, and
%      OM_KEEP_CUT_DIR, the cut reconstruction images; skipped without
%      them): each outline's centre lands in its view's crop and on the
%      heart in that view's cut image

assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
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

%% K1: bright centre, dim rim
H = 200; W = 200;
[c, r] = meshgrid(1:W, 1:H);
d = hypot(c - 100, r - 100);
frame = 8 * ones(H, W);                          % dark background
frame(d < 70) = 40;                              % dim tissue rim
frame(d < 45) = 250;                             % bright centre
u8 = uint8(frame);
old = rabbit_segmentation_core.segment(rabbit_segmentation_core.prepare_frame(double(u8), []), 0.83, 4);
[own, ~] = rabbit_sfm_build.tissue_mask(u8, 2, 8);
rim = d > 50 & d < 65;                           % pixels of the dim rim
check('K1 the threshold cuts the dim rim, log Otsu keeps it', ...
    mean(old(rim)) < 0.2 && mean(own(rim)) > 0.95, ...
    sprintf('rim kept: threshold %.2f, log Otsu %.2f', mean(old(rim)), mean(own(rim))));

%% K2: a binned keep area back at the recording's size
full = false(40, 60);
full(11:30, 21:50) = true;                       % the confirmed area, recording pixels
binned = imresize(double(full), [20 30], 'nearest');
binned(binned == 0) = NaN;
pd = struct('keep_area_poly', binned, 'height', 20, 'width', 30);
kd = rabbit_segmentation_masks.keep_in_frame(pd, [40 60]);
check('K2 a 2x2 binned keep area comes back at the recording size', isequal(size(kd), [40 60]) && ...
    isequal(isfinite(kd), full), sprintf('size %s, differing pixels %d', mat2str(size(kd)), nnz(isfinite(kd) ~= full)));

%% K3: all ones, outlines kept
pd = struct('keep_area_poly', ones(20, 30), 'height', 20, 'width', 30, ...
    'keep_area_poly_vertices', {{[10.5 5.5; 25.5 5.5; 25.5 15.5; 10.5 15.5]}});
kd = rabbit_segmentation_masks.keep_in_frame(pd, [40 60]);
inside = isfinite(kd);
check('K3 an all-ones area is rebuilt from its outlines', isequal(size(kd), [40 60]) && ...
    inside(20, 35) && ~inside(5, 5) && nnz(inside) > 0.15 * numel(inside) && nnz(inside) < 0.35 * numel(inside), ...
    sprintf('%d of %d pixels kept', nnz(inside), numel(inside)));

%% K4: through the app's binning
a = analyse_optical_mapping;
close_app = onCleanup(@() delete(a)); %#ok<NASGU>
root = tempname; mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's')); %#ok<NASGU>
stack = 100 + 10 * rand(40, 60, 12);
rec = fullfile(root, 'synthetic_recording.mat');
save(rec, 'stack');
headless_push('uigetfile', rec);
headless_push('inputdlg', {'500'});
headless_push('uiconfirm', 'Continue');
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
area = double(full); area(area == 0) = NaN;
a.processed_data.keep_area_poly = area;          % as Confirm area leaves it
a.processed_data.keep_area_poly_vertices = {[20.5 10.5; 50.5 10.5; 50.5 30.5; 20.5 30.5]};
a.processed_data.segmented = true;
a.BinSpinner.Value = 2;
feval(a.binning.ButtonPushedFcn, a.binning, []);
kp = a.processed_data.keep_area_poly;
kd = rabbit_segmentation_masks.keep_in_frame(a.processed_data, [a.data.height a.data.width]);
check('K4 binning keeps the area and its outlines; back at the recording size it is the confirmed area', ...
    isequal(size(kp), [20 30]) && any(isnan(kp(:))) && isequal(size(kd), [40 60]) && nnz(isfinite(kd) ~= full) <= 0.02 * numel(full), ...
    sprintf('binned %s with %d NaN; back %s, differing %d', mat2str(size(kp)), nnz(isnan(kp)), mat2str(size(kd)), nnz(isfinite(kd) ~= full)));

%% K5: through the views panel and back
rb = [1 1 400 413 400 413; 1 622 361 972 361 351; 1 1660 367 1983 367 324; 26 1128 400 1481 375 354];
D = rand(400, 2000) > 0.5;
th = rb(:, 6); tw = rb(:, 5); Hp = max(th); P = false(Hp, sum(tw)); start = 1;
for k = 1:4
    C = D(rb(k, 1):rb(k, 3), rb(k, 2):rb(k, 4));
    if k == 1, T = rot90(C); elseif k == 3, T = fliplr(rot90(fliplr(C))); else, T = fliplr(rot90(fliplr(flipud(C)))); end
    P(1 + floor((Hp - th(k)) / 2) + (0:th(k) - 1), start:start + tw(k) - 1) = T;   % as apply_regions places it
    start = start + tw(k);
end
pk = double(P); pk(~P) = NaN;
data = struct('region_bounds', rb, 'rotation', 3, 'height', 400, 'width', 2000);
cr = rabbit_segmentation_masks.keep_crops_for(struct('keep_area_poly', pk, 'height', Hp, 'width', sum(tw), 'cropped', 1), data, rb(:, 1:4));
same = true;
for k = 1:4, same = same && isequal(cr{k}, D(rb(k, 1):rb(k, 3), rb(k, 2):rb(k, 4))); end
check('K5 the views panel and back is the same, view by view', same, 'a view differs');

%% K6: a real paced area
kfile = getenv('OM_KEEP_AREA_MAT'); cut = getenv('OM_KEEP_CUT_DIR');
if isempty(kfile) || isempty(cut) || ~isfile(kfile) || ~isfolder(cut)
    fprintf('PROBE_SKIP K6: OM_KEEP_AREA_MAT and OM_KEEP_CUT_DIR not set\n');
else
    K = load(kfile);
    data = struct('region_bounds', double(K.region_bounds), 'rotation', 3, 'height', 400, 'width', 2000);
    ok6 = true; words = {};
    % baseline: a dot outside every view (above View2's tile), so only the
    % strips the panel never covered remain; a view the dot reaches gains it
    base = nan(K.height, K.width); base(1, round(K.region_widths(1) / K.binning) + 10) = 1;
    cr0 = rabbit_segmentation_masks.keep_crops_for(struct('keep_area_poly', base, 'height', K.height, ...
        'width', K.width, 'cropped', 1), data, double(K.region_bounds_src), true);
    n0 = cellfun(@nnz, cr0);
    for p = 1:numel(K.kv)
        v = K.kv{p}; cxy = round(mean(v, 1));                       % the outline's centre, panel pixels
        one = nan(K.height, K.width); one(cxy(2) + (-1:1), cxy(1) + (-1:1)) = 1;
        cr = rabbit_segmentation_masks.keep_crops_for(struct('keep_area_poly', one, 'height', K.height, ...
            'width', K.width, 'cropped', 1), data, double(K.region_bounds_src), true);
        hit = find(cellfun(@nnz, cr) > n0);
        if ~isscalar(hit), ok6 = false; words{end + 1} = sprintf('outline %d: %d views', p, numel(hit)); continue; end %#ok<AGROW>
        b0 = cr0{hit};
        if isempty(b0), b0 = false(size(cr{hit})); end   % a view the baseline leaves fully excluded
        [r, c] = find(cr{hit} & ~b0); r = round(mean(r)); c = round(mean(c));
        f = dir(fullfile(cut, sprintf('*_view%d_frame_0001.tif*', hit)));
        T = double(imread(fullfile(cut, f(1).name))); T = T(:, :, 1);
        u8 = uint8(255 * min(max((T - prctile(T(:), 1)) / (prctile(T(:), 99.5) - prctile(T(:), 1)), 0), 1));
        [tis, ~] = rabbit_sfm_build.tissue_mask(u8, 2, 0);
        on = tis(r, c);
        ok6 = ok6 && on;
        words{end + 1} = sprintf('outline %d -> view %d (%d, %d) on the heart %d', p, hit, r, c, on); %#ok<AGROW>
    end
    check('K6 each paced outline lands in one view, on the heart', ok6, strjoin(words, ' | '));
    fprintf('  %s\n', strjoin(words, ' | '));
end

fprintf('PROBE_RECONSTRUCTION_KEEP_AREA RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_reconstruction_keep_area %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_reconstruction_keep_area\n');
    error('%d check(s) failed.', fail);
end
end
