function probe_projection_om_image

%% Probe: the OM image the projection check takes the heart outline from
% Collin Snitchler
% 03.12.2026
% Checks (rabbit_rhythm_reproject.om_image_from_app, on a synthetic recording
% whose heart is a bright disc):
%   O1 after a keep area (NaN outside, as Confirm area leaves the stack) and
%      2x2 binning, the image is the first loaded frame binned the same way:
%      the whole disc, not only the keep area
%   O2 without binning it is the first loaded frame itself
%   O3 after a workspace load (the first frame taken from the segmented,
%      2x2 binned stack, so NaN outside the keep area): the image is frame 1
%      of the four-view FITS recording laid out as Regions does, binned -
%      the whole heart. The loaded app is stood in for by its fields.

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

root = tempname; mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's')); %#ok<NASGU>
[c, r] = meshgrid(1:60, 1:40);
disc = hypot(c - 30, r - 20) < 14;                       % the heart
stack = repmat(100 + 900 * double(disc), 1, 1, 12) + rand(40, 60, 12);
rec = fullfile(root, 'synthetic_recording.mat');
save(rec, 'stack');

a = analyse_optical_mapping;
close_app = onCleanup(@() delete(a)); %#ok<NASGU>
headless_push('uigetfile', rec);
headless_push('inputdlg', {'500'});
headless_push('uiconfirm', 'Continue');
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
first = double(a.first_processed_frame);

%% O2: no binning
img = rabbit_rhythm_reproject.om_image_from_app(a);
check('O2 without binning: the first loaded frame', isequal(img, first), sprintf('size %s', mat2str(size(img))));

%% O1: a keep area, then 2x2 binning
keep = double(c < 35); keep(keep == 0) = NaN;           % the left part of the heart only
a.processed_data.image_stack{1} = a.processed_data.image_stack{1} .* keep;
a.processed_data.keep_area_poly = keep;
a.processed_data.segmented = true;
a.BinSpinner.Value = 2;
feval(a.binning.ButtonPushedFcn, a.binning, []);
img = rabbit_rhythm_reproject.om_image_from_app(a);
want = imresize(first, [20 30], 'bilinear');
right = img(:, 20:30) > 500;                            % the heart's right part, outside the keep area
check('O1 after a keep area and binning: the first frame binned, the whole heart', isequal(size(img), [20 30]) && ...
    max(abs(img(:) - want(:))) < 1e-9 && any(right(:)), sprintf('size %s, max difference %g', mat2str(size(img)), ...
    max(abs(img(:) - want(:)))));

%% O3: a workspace load
rb = [1 1 40 30 40 30; 1 31 40 60 40 30; 1 61 40 90 40 30; 1 91 40 120 40 30];   % four 40x30 views
[cc, rr] = meshgrid(1:120, 1:40);
D = 100 + 900 * double(hypot(mod(cc - 1, 30) + 1 - 15, rr - 20) < 10);         % a bright disc in each view
fits = fullfile(root, 'synthetic_recording.fits');
fitswrite(flipud(D), fits);                                                    % the app reads FITS upside down
P = nan(30, 160); start = 1;                                                   % the views panel, as apply_regions lays it
for k = 1:4
    C = D(rb(k, 1):rb(k, 3), rb(k, 2):rb(k, 4));
    if k == 1, T = rot90(C); elseif k == 3, T = fliplr(rot90(fliplr(C))); else, T = fliplr(rot90(fliplr(flipud(C)))); end %#ok<FLUDLR> as apply_regions writes it
    P(:, start:start + 39) = T; start = start + 40;
end
keep = double(P > 0); keep(:, 1:80) = NaN;                                     % a keep area over View3 and View4 only
binned = imresize(P .* keep, [15 80], 'bilinear');
ws = struct();                                                                 % what a loaded workspace leaves
ws.data = struct('regions', 4, 'region_bounds', rb, 'rotation', 1);
ws.file_info = struct('path', [root filesep], 'file', 'synthetic_recording.fits');
ws.processed_data = struct('image_stack', {{repmat(binned, 1, 1, 3)}}, 'binning', 2);
ws.history = struct('current', '');
ws.display = struct('inversion', 0);
img = rabbit_rhythm_reproject.om_image_from_app(ws);
want = imresize(P, [15 80], 'bilinear');
check('O3 after a workspace load: frame 1 of the recording, laid out and binned, the whole heart', ...
    isequal(size(img), [15 80]) && max(abs(img(:) - want(:))) < 1e-6 && ...
    any(img(:, 1:20) > 500, 'all'), sprintf('size %s, max difference %g', mat2str(size(img)), max(abs(img(:) - want(:)))));

fprintf('PROBE_PROJECTION_OM_IMAGE RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_projection_om_image %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_projection_om_image\n');
    error('%d check(s) failed.', fail);
end
end
