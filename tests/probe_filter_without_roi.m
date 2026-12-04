function probe_filter_without_roi

%% Probe: the processing filters before any ROI
% Collin Snitchler
% 03.12.2026
% Checks (synthetic paced recording; keep area NaN outside as Confirm area
% leaves it; Invert, Local max normalisation and 2x2 binning through their
% callbacks; no ROI):
%   F1 binning without an ROI opens no figure
%   F2 Apply spatial filter (Gaussian 3x3, sigma 0.5) changes the stack,
%      adds its history line and opens no figure
%   F3 Apply temporal filter (Butterworth 30 Hz, order 5) changes the
%      stack, adds its history line ('Apply temporal filter: ...') and
%      opens no figure
%   F4 the Maps tab's spatial filter without an ROI alerts and leaves the
%      stack and the history as they were
%   F5 the spatial filter filters a 3-D reference stack frame by frame
%      (Box 5x5 and Gaussian 3x3 equal convn of the same kernel)
%   F6 Delete all ROIs with no ROI opens no figure; Delete ROI is off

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
cleanup = onCleanup(@() rmdir(root, 's'));
[c, r] = meshgrid(1:60, 1:40);
disc = hypot(c - 30, r - 20) < 14;                       % the heart
t = reshape(1:200, 1, 1, []);
stack = 1000 - 300 * double(disc) .* (mod(t, 50) < 10) + 100 * double(disc) + 5 * rand(40, 60, 200);   % paced, darker on activation
rec = fullfile(root, 'synthetic_recording.mat');
save(rec, 'stack');

a = analyse_optical_mapping;
close_app = onCleanup(@() delete(a));
headless_push('uigetfile', rec);
headless_push('inputdlg', {'500'});
headless_push('uiconfirm', 'Continue');
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);

% The confirmed keep area: NaN outside
keep = double(disc & c < 40); keep(keep == 0) = NaN;
a.processed_data.image_stack{1} = a.processed_data.image_stack{1} .* keep;
a.processed_data.keep_area_poly = keep;
a.processed_data.segmented = true;
a.invertdata.Value = 1;
feval(a.invertdata.ValueChangedFcn, a.invertdata, []);
a.localnormalise.Value = 1;
feval(a.localnormalise.ValueChangedFcn, a.localnormalise, []);

%% F1: binning
figs = findall(groot, 'Type', 'figure');
a.BinSpinner.Value = 2;
feval(a.binning.ButtonPushedFcn, a.binning, []);
new_figs = setdiff(findall(groot, 'Type', 'figure'), figs);
check('F1 binning without an ROI opens no figure', isempty(new_figs) && isempty(a.processed_data.signals) && ...
    isequal(size(a.processed_data.image_stack{1}, [1 2]), [20 30]), sprintf('%d new figure(s), stack %s', ...
    numel(new_figs), mat2str(size(a.processed_data.image_stack{1}))));

%% F2: spatial filter
a.spatialFilterType.Value = '2';
a.spatialkernelsize.Value = '3';
a.gaussiansigma.Value = 0.5;
before = a.processed_data.image_stack{1};
lines = numel(a.history_field.Value);
figs = findall(groot, 'Type', 'figure');
feval(a.spatialfilter.ButtonPushedFcn, a.spatialfilter, []);
new_figs = setdiff(findall(groot, 'Type', 'figure'), figs);
added = a.history_field.Value(lines + 1:end);
check('F2 spatial filter without an ROI', ~isequaln(before, a.processed_data.image_stack{1}) && isempty(new_figs) && ...
    any(contains(added, 'GAUSS(3x3, sigma=0.5)')), sprintf('%d new figure(s), history added: %s', numel(new_figs), ...
    strjoin(added, ' | ')));

%% F3: temporal filter
a.TemporalFilterType.Value = '1';
a.cutofffrequency.Value = 30;
a.filterorder.Value = 5;
before = a.processed_data.image_stack{1};
lines = numel(a.history_field.Value);
figs = findall(groot, 'Type', 'figure');
feval(a.temporalfilter.ButtonPushedFcn, a.temporalfilter, []);
new_figs = setdiff(findall(groot, 'Type', 'figure'), figs);
added = a.history_field.Value(lines + 1:end);
check('F3 temporal filter without an ROI', ~isequaln(before, a.processed_data.image_stack{1}) && isempty(new_figs) && ...
    any(startsWith(added, 'Apply temporal filter:  BUTTERWORTH(cutoff30, order=5)')), sprintf('%d new figure(s), history added: %s', numel(new_figs), ...
    strjoin(added, ' | ')));

%% F4: Maps tab filter, no ROI
a.spatialFilterType_maps.Value = '2';
before = a.processed_data.image_stack{1};
lines = numel(a.history_field.Value);
setappdata(groot, 'om_headless_dialogs', []);
err = '';
try
    feval(a.spatialfilter_maps.ButtonPushedFcn, a.spatialfilter_maps, []);
catch ME
    err = ME.message;
end
dialogs = getappdata(groot, 'om_headless_dialogs');
alerted = ~isempty(dialogs) && any(strcmp({dialogs.kind}, 'uialert') & contains({dialogs.message}, 'select a ROI'));
check('F4 Maps tab filter without an ROI: alert, stack unchanged', isempty(err) && alerted && ...
    isequaln(before, a.processed_data.image_stack{1}) && numel(a.history_field.Value) == lines, ...
    sprintf('error "%s", alerted %d, history lines added %d', err, alerted, numel(a.history_field.Value) - lines));

%% F6: Delete all ROIs, no ROI
figs = findall(groot, 'Type', 'figure');
err = '';
try
    feval(a.DeleteallROIsButton.ButtonPushedFcn, a.DeleteallROIsButton, []);
catch ME
    err = ME.message;
end
new_figs = setdiff(findall(groot, 'Type', 'figure'), figs);
check('F6 Delete all ROIs with no ROI opens no figure; Delete ROI is off', isempty(err) && isempty(new_figs) && ...
    strcmp(a.deleteROI.Enable, 'off'), sprintf('error "%s", %d new figure(s), Delete ROI %s', err, numel(new_figs), ...
    char(a.deleteROI.Enable)));

%% F5: a 3-D reference stack, Box 5x5 and Gaussian 3x3
% A stack without NaN: each filter widens the NaN outside the small keep area
a.processed_data.image_stack{1} = rand(size(a.processed_data.image_stack{1}));
ref = rand(20, 30, 8);
a.reference_stack = ref;
a.spatialFilterType.Value = '1';
a.spatialkernelsize.Value = '5';
feval(a.spatialfilter.ButtonPushedFcn, a.spatialfilter, []);
want = convn(ref, ones(5) / 25, 'same');
d_box = max(abs(a.reference_stack(:) - want(:)));
check('F5 Box 5x5 on the reference stack equals convn', isequal(size(a.reference_stack), size(ref)) && d_box < 1e-9, ...
    sprintf('size %s, max difference %g', mat2str(size(a.reference_stack)), d_box));
a.reference_stack = ref;
a.spatialFilterType.Value = '2';
a.spatialkernelsize.Value = '3';
a.gaussiansigma.Value = 0.5;
feval(a.spatialfilter.ButtonPushedFcn, a.spatialfilter, []);
[x, y] = meshgrid(-1:1, -1:1);
kernel = (1 / (0.5^2 * 2 * pi)) * exp(-(x.^2 + y.^2) ./ (2 * 0.5^2));
want = convn(ref, kernel, 'same');
d_gauss = max(abs(a.reference_stack(:) - want(:)));
check('F5 Gaussian 3x3 on the reference stack equals convn', isequal(size(a.reference_stack), size(ref)) && d_gauss < 1e-9, ...
    sprintf('size %s, max difference %g', mat2str(size(a.reference_stack)), d_gauss));

fprintf('PROBE_FILTER_WITHOUT_ROI RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_filter_without_roi %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_filter_without_roi\n');
    error('%d check(s) failed.', fail);
end
end
