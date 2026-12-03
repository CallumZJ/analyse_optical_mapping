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

fprintf('PROBE_PROJECTION_OM_IMAGE RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_projection_om_image %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_projection_om_image\n');
    error('%d check(s) failed.', fail);
end
end
