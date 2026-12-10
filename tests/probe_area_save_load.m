function probe_area_save_load
%% Probe: Save area keeps how the area was made; Load area gives the stack Confirm area gives
% Collin Snitchler
% 02.12.2026
% The owner (Q10): Load area put 0 outside the area where Confirm area puts
% NaN, and the steps that skip NaN then counted those zeros (global
% normalisation, the signals of ROIs on the edge, the baseline of edge
% boxes, pixel info). On a short synthetic recording loaded with File >
% Load file:
%   A1  an area saved as polygons, loaded with Load area and confirmed:
%       the area is NaN outside and 1 inside, and the stack is NaN outside
%       and equal, bit for bit, to the stack times that area (as Confirm
%       area gives it)
%   A2  an area stored as a 0/1 mask (an older file): the same
% The owner (Q8): Save area also saves how the area was made.
%   A3  Save area writes keep_area_poly (the polygons), the segmentation
%       record and the full stack's saved frames, as they are, and the
%       canvas order of the Views (10 Dec 2026)
%   A4  Load area restores the record and the saved frames, and says so in
%       the history; the record here is an older one, with apply ticked
%       (saved before the checkbox was removed): it loads, apply dropped
%   A5  an older file (only keep_area_poly) still loads; the record and
%       the saved frames are left as they were
%   A6  a workspace whose record has apply ticked loads; nothing reads
%       apply (probe_segmentation_checkbox S3, S4)
% Usage: OM_APP_HEADLESS=1, MATLAB_PREFDIR set to a throw-away folder:
%   matlab -noFigureWindows -batch "addpath('<repo>/tests'); probe_area_save_load"
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
addpath(fullfile(repo_dir, 'tests', 'helpers'));
addpath(fullfile(repo_dir, 'tests', 'helpers', 'headless'));
pass = 0; fail = 0;
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);
root = tempname;
mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's')); %#ok<NASGU>

rng(7, 'twister');
H = 40; W = 60; T = 20;
stack = 100 + 500 * rand(H, W, T);
rec = fullfile(root, 'synthetic_recording.mat');
save(rec, 'stack');
a = analyse_optical_mapping;
app_cleanup = onCleanup(@() delete(a)); %#ok<NASGU>
headless_push('uigetfile', rec);                            % File selector
headless_push('inputdlg', {'500'});                         % Enter fps
headless_push('uiconfirm', 'Continue');                     % no regions
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
S0 = a.processed_data.image_stack{1};
poly = [12 8; 50 8; 50 32; 12 32];                          % x (column), y (row)
inside = poly2mask(poly(:, 1), poly(:, 2), H, W);
want_keep = double(inside);
want_keep(want_keep == 0) = NaN;
want_stack = S0 .* want_keep;                               % as Confirm area masks the stack

%% A1: polygons
file1 = fullfile(root, 'area_polygons.mat');
keep_area_poly = {poly}; %#ok<NASGU>
save(file1, 'keep_area_poly');
load_area_as_user(a, file1);
kp = a.processed_data.keep_area_poly;
st = a.processed_data.image_stack{1};
record('A1 an area loaded from polygons: NaN outside, and the stack as Confirm area makes it', ...
    isequaln(kp, want_keep) && all(isnan(st(repmat(~inside, 1, 1, T)))) && isequaln(st, want_stack), ...
    sprintf('area NaN outside %d, 1 inside %d; stack NaN outside %d, equal to stack .* area %d', ...
    all(isnan(kp(~inside))), all(kp(inside) == 1), all(isnan(st(repmat(~inside, 1, 1, T)))), isequaln(st, want_stack)));

%% A2: a stored 0/1 mask
a.processed_data.image_stack{1} = S0;
file2 = fullfile(root, 'area_mask.mat');
keep_area_poly = double(inside); %#ok<NASGU>
save(file2, 'keep_area_poly');
load_area_as_user(a, file2);
kp = a.processed_data.keep_area_poly;
st = a.processed_data.image_stack{1};
record('A2 an area stored as a 0/1 mask: NaN outside, and the stack as Confirm area makes it', ...
    isequaln(kp, want_keep) && isequaln(st, want_stack), ...
    sprintf('area as wanted %d; stack equal to stack .* area %d', isequaln(kp, want_keep), isequaln(st, want_stack)));

%% A3-A5: the record saved with the area and loaded again (an older record, apply ticked)
a.processed_data.image_stack{1} = S0;
rs_saved = struct('apply', true, 'threshold', 0.6, 'sigma_gauss', 2, 'image_source', 'full', ...
    'segmented_from', 'majority of 2 saved frames', 'frames_saved', [3 7]);
frames_saved = struct('saved', {true, true}, 'frame', {3, 7}, 'threshold', {0.6, 0.6}, 'sigma_gauss', {2, 2}, ...
    'shrink', {0, 0}, 'edits', {{}, {}}, 'mask', {inside, inside}, 'outlines', {{poly}, {poly}});
a.processed_data.keep_area_poly_vertices = {poly};
a.processed_data.reconstruction_segmentation = rs_saved;
a.processed_data.segmentation_frames = frames_saved;
a.SavetoEditField.Value = [root filesep];
before_files = dir(fullfile(root, '*_area_*.mat'));
feval(a.SaveareaButton.ButtonPushedFcn, a.SaveareaButton, []);
after_files = dir(fullfile(root, '*_area_*.mat'));
written = setdiff({after_files.name}, {before_files.name});
saved_ok = isscalar(written);
if saved_ok
    file3 = fullfile(root, written{1});
    on_disk = load(file3);
    saved_ok = isequal(sort(fieldnames(on_disk)), sort({'keep_area_poly'; 'reconstruction_segmentation'; 'segmentation_frames'; 'canvas_order'})) && ...
        isequal(on_disk.keep_area_poly, {poly}) && isequaln(on_disk.reconstruction_segmentation, rs_saved) && ...
        isequaln(on_disk.segmentation_frames, frames_saved);
end
record('A3 Save area writes the polygons, the segmentation record and the saved frames', saved_ok, ...
    sprintf('files written: %s', strjoin(written, ', ')));

a.processed_data.reconstruction_segmentation = struct('threshold', 0.83, 'sigma_gauss', 4);
a.processed_data.segmentation_frames = [];
n_hist = numel(a.history_field.Value);
if saved_ok
    load_area_as_user(a, file3);
end
rs_loaded = a.processed_data.reconstruction_segmentation;
want_rs = rmfield(rs_saved, 'apply');
hist = a.history_field.Value(n_hist + 1:end);
restored = saved_ok && isequaln(rs_loaded, want_rs) && isequaln(a.processed_data.segmentation_frames, frames_saved) && ...
    any(startsWith(hist, 'Segmentation of the loaded area: threshold 0.6, smoothen 2, image full')) && ...
    ~any(contains(hist, 'Apply')) && ...
    any(strcmp(hist, 'Saved frames of the loaded area: [3 7]'));
record('A4 Load area restores an older record (apply dropped) and the saved frames, and says so in the history', restored, ...
    sprintf('record %s; history: %s', jsonencode(rs_loaded), strjoin(hist, ' | ')));

a.processed_data.image_stack{1} = S0;
rs_before = a.processed_data.reconstruction_segmentation;
frames_before = a.processed_data.segmentation_frames;
n_hist = numel(a.history_field.Value);
threw = '';
try
    load_area_as_user(a, file1);   % A1's file: keep_area_poly only
catch ME
    threw = getReport(ME, 'basic');
end
hist = a.history_field.Value(n_hist + 1:end);
old_ok = isempty(threw) && isequaln(a.processed_data.keep_area_poly, want_keep) && ...
    isequaln(a.processed_data.reconstruction_segmentation, rs_before) && ...
    isequaln(a.processed_data.segmentation_frames, frames_before) && ~any(startsWith(hist, 'Segmentation of the loaded area'));
record('A5 an older area file (polygons only) still loads; the record and saved frames are left as they were', old_ok, ...
    sprintf('%s; history: %s', threw, strjoin(hist, ' | ')));

%% A6: a workspace whose record has apply ticked
a.processed_data.image_stack{1} = S0;
a.processed_data.reconstruction_segmentation = rs_saved;
threw = '';
try
    before_files = dir(fullfile(root, '*.mat'));
    feval(a.saveworkspace.MenuSelectedFcn, a.saveworkspace, []);
    after_files = dir(fullfile(root, '*.mat'));
    ws = setdiff({after_files.name}, {before_files.name});
    a.processed_data.reconstruction_segmentation = struct('threshold', 0.83, 'sigma_gauss', 4);
    headless_push('uigetfile', fullfile(root, ws{1}));
    feval(a.loadworkspace.MenuSelectedFcn, a.loadworkspace, []);
catch ME
    threw = getReport(ME, 'basic');
end
record('A6 a workspace whose record has apply ticked loads', isempty(threw) && ...
    isequaln(a.processed_data.reconstruction_segmentation, rs_saved), threw);

fprintf('\nPROBE_AREA_SAVE_LOAD RESULT: %d passed, %d failed\n', pass, fail);
if fail > 0
    error('%d check(s) failed.', fail);
end

    function record(name, ok, detail)
        if ok
            fprintf('PASS %s\n', name); pass = pass + 1;
        else
            fprintf('FAIL %s: %s\n', name, detail); fail = fail + 1;
        end
    end
end

function load_area_as_user(a, file)
% Load area as a user does: choose the file; for polygons, confirm them
% with the menu that appears (pressed by a timer while the app waits)
headless_push('uigetfile', file);
tm = timer('ExecutionMode', 'fixedSpacing', 'Period', 0.3, 'StartDelay', 0.5, 'TasksToExecute', 200, ...
    'TimerFcn', @(tt, ~) confirm_when_shown(tt, a));
start(tm);
feval(a.LoadareaButton.ButtonPushedFcn, a.LoadareaButton, []);
stop(tm); delete(tm);
end

function confirm_when_shown(tt, a)
% Press Confirm (extract background) once Load area shows it
if strcmp(a.ConfirmExtractBackgroundMenu.Visible, 'on')
    stop(tt);
    feval(a.ConfirmExtractBackgroundMenu.MenuSelectedFcn, a.ConfirmExtractBackgroundMenu, []);
end
end
