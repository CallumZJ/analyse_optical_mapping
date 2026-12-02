function probe_binning_keeps_rois
%% Probe: binning keeps the ROIs and the segmentation area, and Undo restores them
% Collin Snitchler
% 20.11.2026
% The user: binning after selecting an ROI in the Processing tab removed
% that ROI. Binning now rescales the ROIs and the segmentation area to the
% binned image, and Undo puts the earlier ones back. On a synthetic
% recording (20 x 20 pixels, 200 frames), pressing the buttons a user
% presses:
%   N1  2x2 binning keeps the rectangle ROI, at half the size (pixel
%       centres: x_new = (x - 0.5) / 2 + 0.5), with a 10 x 10 mask, its
%       trace and the dropdowns; the history says the ROI was rescaled
%   N2  the ROI trace is the mean of the binned stack over the ROI's pixels
%   N3  the segmentation area is 10 x 10 too (NaN = excluded, the same
%       part of the image) and multiplies the binned stack without error
%   N4  Undo: the 20 x 20 stack, the ROI at its first position and size,
%       a 20 x 20 mask and the first segmentation area
%   N5  seven rectangles and a freehand ROI survive binning, redrawn by
%       createROI (the 7th in colour row 7); an ellipse, which the app
%       does not make (drawellipse ignores a Position), is left out
%   N6  Undo puts the binning back to 1, a second Undo (the binned image
%       again) to 2, and a third to 1 with the first ROI
%   F1-F4 on a fresh load with one ROI: binning, the spatial filter and the
%       temporal filter (no normalisation), and the spatial filter under
%       global normalisation each keep the ROI on the preview (valid, on the
%       image axes, shown) and redraw its curve: the trace is the mean of the
%       processed stack over the ROI's pixels, and a line in the intensity
%       axes shows that trace
%   F5  binning under time average and under reference normalisation:
%       the view stays in that normalisation and the image is drawn again at
%       the binned size from it; the ROI stays; under reference
%       normalisation (the reference recording binned too) its curve is the
%       binned data's, under time average (no curves there) its trace is
%       the mean of the binned stack
% Usage: OM_APP_HEADLESS=1, MATLAB_PREFDIR set to a throw-away folder:
%   matlab -batch "addpath('<repo>/tests'); probe_binning_keeps_rois"
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');   % the app must stay hidden
repo_dir = fileparts(fileparts(mfilename('fullpath')));    % the repository folder (this file is in tests/)
addpath(repo_dir);                                          % the app and its helpers
addpath(fullfile(repo_dir, 'tests', 'helpers', 'headless'));   % dialog stand-ins
pass = 0; fail = 0;                                         % check counters
root = tempname;                                            % throw-away folder for the recording
mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's')); %#ok<NASGU>     % removed when the probe ends

rng(3, 'twister');                                          % repeatable values
stack = 1000 + 100 * rand(20, 20, 200);                     % a small recording
rec = fullfile(root, 'synthetic_recording.mat');
save(rec, 'stack');                                         % the app loads the variable 'stack'
a = analyse_optical_mapping;                                % start the app (hidden)
app_cleanup = onCleanup(@() delete(a)); %#ok<NASGU>
headless_push('uigetfile', rec);                            % File selector
headless_push('inputdlg', {'500'});                         % Enter fps
headless_push('uiconfirm', 'Continue');                     % no regions
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
a.signalregiontype.Value = 'Rectangle';
headless_push('drawrectangle', [6 6 8 8]);                  % ROI in the middle of the field
feval(a.signalregion.ButtonPushedFcn, a.signalregion, []);
keep = ones(20, 20); keep(:, 1:4) = NaN;                    % a segmentation area: the left 4 columns excluded
a.processed_data.keep_area_poly = keep;
a.processed_data.keep_area_poly_vertices = {[4.5 0.5; 20.5 0.5; 20.5 20.5; 4.5 20.5]};

threw = '';
try
    a.BinSpinner.Value = 2;
    feval(a.binning.ButtonPushedFcn, a.binning, []);
catch ME
    threw = getReport(ME, 'basic');
end
pd = a.processed_data;
h = a.display.ROI_handle;
hist = a.history_field.Value;
record('N1 binning keeps the ROI at half size with its mask, trace and dropdowns', isempty(threw) && ...
    numel(h) == 1 && max(abs(h{1}.Position - [3.25 3.25 4 4])) < 1e-9 && isequal(size(a.display.ROI_mask{1}), [10 10]) && ...
    size(pd.signals, 1) == 1 && numel(a.ROIdropdown.Items) == 1 && contains(hist{end}, '1 ROI rescaled'), ...
    sprintf('%s | %s', threw, hist{end}));
m = a.display.ROI_mask{1};
binned = pd.image_stack{1};
ref = squeeze(mean(binned .* m, [1 2], 'omitnan'));
record('N2 the ROI trace is the mean of the binned stack over the ROI', ...
    numel(pd.signals{1, 2}) == numel(ref) && max(abs(pd.signals{1, 2}(:) - ref(:))) < 1e-6 * max(abs(ref)), '');
ok3 = isequal(size(pd.keep_area_poly), [10 10]) && all(isnan(pd.keep_area_poly(:, 1:2)), 'all') && ...
    all(pd.keep_area_poly(:, 3:end) == 1, 'all');
try
    x = pd.image_stack{1} .* pd.keep_area_poly; %#ok<NASGU>
catch ME
    ok3 = false; threw = ME.message;
end
record('N3 the segmentation area is 10 x 10 and multiplies the binned stack', ok3, threw);

threw = '';
try
    feval(a.undolast.ButtonPushedFcn, a.undolast, []);
catch ME
    threw = getReport(ME, 'basic');
end
pd = a.processed_data;
h = a.display.ROI_handle;
record('N4 Undo: the first stack, ROI and segmentation area', isempty(threw) && pd.height == 20 && ...
    numel(h) == 1 && max(abs(h{1}.Position - [6 6 8 8])) < 1e-9 && isequal(size(a.display.ROI_mask{1}), [20 20]) && ...
    isequaln(pd.keep_area_poly, keep), threw);

% N6: the binning follows Undo both ways (the pixel size of the
% Conduction Velocity tab follows it, rabbit_calibration_scale)
threw = '';
b = nan(1, 3); hh = nan(1, 3);
try
    b(1) = a.processed_data.binning; hh(1) = a.processed_data.height;
    feval(a.undolast.ButtonPushedFcn, a.undolast, []);
    b(2) = a.processed_data.binning; hh(2) = a.processed_data.height;
    feval(a.undolast.ButtonPushedFcn, a.undolast, []);
    b(3) = a.processed_data.binning; hh(3) = a.processed_data.height;
catch ME
    threw = getReport(ME, 'basic');
end
h = a.display.ROI_handle;
record('N6 Undo restores the binning; a second Undo the binned one; a third the first again', isempty(threw) && ...
    isequal(b, [1 2 1]) && isequal(hh, [20 10 20]) && numel(h) == 1 && max(abs(h{1}.Position - [6 6 8 8])) < 1e-9, ...
    sprintf('%s | binning %s, height %s', threw, mat2str(b), mat2str(hh)));

% N5: seven ROIs (the 7th took colour row 0 in createROI before), a
% freehand ROI and an ellipse; binning redraws them through createROI
for k = 2:7
    headless_push('drawrectangle', [1 + k, 2, 2, 2]);
    feval(a.signalregion.ButtonPushedFcn, a.signalregion, []);
end
fh_pos = [12 12; 16 12; 16 16; 12 16];
fh = drawfreehand(a.display.ROI_handle{1}.Parent, 'Position', fh_pos);
a.display.ROI_handle{end + 1} = fh;
a.display.ROI_mask{end + 1} = double(createMask(fh, 20, 20));
a.display.ROI_handle{end + 1} = drawellipse(a.display.ROI_handle{1}.Parent, 'Center', [15 5], 'SemiAxes', [2 1]);
threw = '';
try
    a.BinSpinner.Value = 2;
    feval(a.binning.ButtonPushedFcn, a.binning, []);
catch ME
    threw = getReport(ME, 'basic');
end
h = a.display.ROI_handle;
types = cellfun(@class, h, 'UniformOutput', false);
ok5 = isempty(threw) && numel(h) == 8 && sum(strcmp(types, 'images.roi.Rectangle')) == 7 && ...
    strcmp(types{8}, 'images.roi.Freehand') && max(abs(h{8}.Position - ((fh_pos - 0.5) / 2 + 0.5)), [], 'all') < 1e-9 && ...
    max(abs(h{7}.Color - [0.6350 0.0780 0.1840])) < 1e-9;
record('N5 seven rectangles and a freehand ROI survive binning through createROI; the ellipse is left out', ok5, ...
    sprintf('%s | %d ROI: %s', threw, numel(h), strjoin(types, ', ')));

% F1-F4: each processing step on a fresh load with one ROI
steps = {'F1 binning (2x2)', 'bin', 1; 'F2 spatial filter (Gaussian 3x3, sigma 0.5)', 'spatial', 1; ...
    'F3 temporal filter (Butterworth, 30 Hz)', 'temporal', 1; 'F4 spatial filter under global normalisation', 'spatial', 2; ...
    'F5a binning under time average', 'bin', 6; 'F5b binning under reference normalisation', 'bin', 7};
for s = 1:size(steps, 1)
    delete(a);
    a = analyse_optical_mapping;                                % a fresh app for each step
    headless_push('uigetfile', rec);
    headless_push('inputdlg', {'500'});
    headless_push('uiconfirm', 'Continue');
    feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
    a.signalregiontype.Value = 'Rectangle';
    headless_push('drawrectangle', [6 6 8 8]);
    feval(a.signalregion.ButtonPushedFcn, a.signalregion, []);
    switch steps{s, 3}
        case 2
            a.globalnormalise.Value = 1;                        % global normalisation shown
            feval(a.globalnormalise.ValueChangedFcn, a.globalnormalise, []);
        case 6
            a.localnormalise.Value = 1;                         % time average needs the local normalisation
            feval(a.localnormalise.ValueChangedFcn, a.localnormalise, []);
            a.timeaverage.Value = 1;
            feval(a.timeaverage.ValueChangedFcn, a.timeaverage, []);
        case 7
            a.reference_stack = 900 + 100 * rand(20, 20, 200);  % a reference recording of the same size
            a.spikes = false;
            a.display.renorm(5) = 1;
            a.ReferencenormalisationButton.Value = 1;
            feval(a.ReferencenormalisationButton.ValueChangedFcn, a.ReferencenormalisationButton, []);
    end
    threw = '';
    try
        switch steps{s, 2}
            case 'bin'
                a.BinSpinner.Value = 2;
                feval(a.binning.ButtonPushedFcn, a.binning, []);
            case 'spatial'
                feval(a.spatialfilter.ButtonPushedFcn, a.spatialfilter, []);
            case 'temporal'
                feval(a.temporalfilter.ButtonPushedFcn, a.temporalfilter, []);
        end
    catch ME
        threw = getReport(ME, 'basic');
    end
    if steps{s, 3} >= 6
        [ok, detail] = binned_view(a, steps{s, 3});
    else
        [ok, detail] = roi_and_curve(a);
    end
    record(sprintf('%s keeps the ROI on the preview and redraws its curve from the processed data', steps{s, 1}), ...
        isempty(threw) && ok, sprintf('%s | %s', threw, detail));
end
delete(a);                                                  % the last app

fprintf('\nPROBE_BINNING_KEEPS_ROIS RESULT: %d passed, %d failed\n', pass, fail);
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

function [ok, detail] = roi_and_curve(a)
% The first ROI is a valid graphic on the image axes and shown; its trace
% is the mean of the shown normalisation's stack over the ROI's pixels; a
% line in the intensity axes has that trace as its data
ok = false;
h = a.display.ROI_handle;
if isempty(h) || ~isvalid(h{1})
    detail = sprintf('%d ROI handle(s), the first valid: %d', numel(h), ~isempty(h) && isvalid(h{1}));
    return;
end
on_image = isequal(h{1}.Parent, a.display.image_handle.Parent) && strcmp(h{1}.Visible, 'on');   % the preview's axes (private in the app)
n = a.display.normalisation;                                    % the normalisation shown
stack = a.processed_data.image_stack{n};
m = a.display.ROI_mask{1};                                      % 1 inside the ROI, NaN outside
ref = squeeze(mean(stack .* m, [1 2], 'omitnan'));              % the trace the processed data gives
sig = [];
if ~isempty(a.processed_data.signals) && size(a.processed_data.signals, 2) >= n + 1
    sig = a.processed_data.signals{1, n + 1};
end
tol = 1e-9 * max(1, max(abs(ref)));
trace_ok = numel(sig) == numel(ref) && max(abs(sig(:) - ref(:))) <= tol;
curve_ok = false;
sax = findall(a.opticalmappingUIFigure, 'Type', 'axes');       % the intensity axes: the app's private signal axes, 'Time (s)'
sax = sax(arrayfun(@(x) strcmp(x.XLabel.String, 'Time (s)'), sax));
lines = findobj(sax, 'Type', 'line');
for k = 1:numel(lines)
    y = lines(k).YData;
    if numel(y) == numel(ref) && max(abs(y(:) - ref(:))) <= tol && strcmp(lines(k).Visible, 'on')
        curve_ok = true;
    end
end
ok = on_image && trace_ok && curve_ok;
detail = sprintf(['ROI on the image and shown %d; trace = mean of the processed stack %d; curve with that trace ' ...
    'shown %d (%d line(s)); normalisation %d'], on_image, trace_ok, curve_ok, numel(lines), n);
end

function [ok, detail] = binned_view(a, norm)
% Binning under time average (6) or reference normalisation (7): the view
% stays in it, the image is that normalisation's binned frame, the ROI
% stays; under 7 its curve is the binned data's, under 6 (no curves shown
% there) its unnormalised trace is the mean of the binned stack
ok = false;
n = a.display.normalisation;
img = a.display.image_handle.CData;
stack = a.processed_data.image_stack{n};
if ndims(stack) == 3
    frame = stack(:, :, a.display.current_frame);
else
    frame = stack;                                              % time average: one image
end
image_ok = n == norm && isequal(size(img), [10 10]) && isequal(size(frame), [10 10]) && ...
    max(abs(double(img(:)) - double(frame(:)))) < 1e-12;
if norm == 7
    [roi_ok, d2] = roi_and_curve(a);
else
    h = a.display.ROI_handle;
    roi_ok = ~isempty(h) && isvalid(h{1}) && isequal(h{1}.Parent, a.display.image_handle.Parent) && strcmp(h{1}.Visible, 'on');
    ref = squeeze(mean(a.processed_data.image_stack{1} .* a.display.ROI_mask{1}, [1 2], 'omitnan'));
    sig = a.processed_data.signals{1, 2};
    roi_ok = roi_ok && numel(sig) == numel(ref) && max(abs(sig(:) - ref(:))) <= 1e-9 * max(abs(ref));
    d2 = sprintf('ROI kept and its trace the binned stack''s %d', roi_ok);
end
ok = image_ok && roi_ok;
detail = sprintf('normalisation %d (wanted %d); image %s, the binned normalised frame %d | %s', n, norm, ...
    mat2str(size(img)), image_ok, d2);
end
