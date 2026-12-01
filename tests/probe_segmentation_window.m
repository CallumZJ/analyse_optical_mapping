function probe_segmentation_window
%% Probe: the assisted area segmentation window shows the recording, and says why when it cannot open
% Collin Snitchler
% 01.12.2026
% The user: the window opened with an empty image area on a long
% recording. It ran out of memory while making a normalised copy of the
% whole recording to show frame 1, and was left half built. On a short
% synthetic recording loaded with File > Load file, pressing Assisted
% area segmentation as a user does:
%   W1  the window's image has the recording's frame size, is not empty,
%       and is the same frame the normalisation of the whole recording
%       gave (saturation 5)
%   W2  outlines are drawn, and are drawn again after Threshold
%   W3  the reconstruction checkbox exists (the window finished starting)
%   W4  the keep area is one frame's size (height x width) while the
%       window is open, not a copy of the whole recording; Confirm area
%       leaves it so (NaN outside), and the stack keeps its size
%   W5  out of memory while the window starts: an alert in plain words, no
%       window left, and the stack, the keep area and Undo as before
%   W6  another start-up error: the alert gives its message, no window left
%   W7  the window itself closes when its start-up fails, and the error
%       reaches the caller
% Usage: OM_APP_HEADLESS=1, MATLAB_PREFDIR set to a throw-away folder:
%   matlab -noFigureWindows -batch "addpath('<repo>/tests'); probe_segmentation_window"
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

% A bright "heart" whose brightness changes over time on a dim background
rng(5, 'twister');
H = 40; W = 60; T = 30;
heart = zeros(H, W); heart(10:30, 15:45) = 1;
t = reshape(1:T, 1, 1, T);
stack = 100 + heart .* (500 + 300 * sin(2 * pi * t / 10)) + 20 * rand(H, W, T);
rec = fullfile(root, 'synthetic_recording.mat');
save(rec, 'stack');
a = analyse_optical_mapping;
app_cleanup = onCleanup(@() delete(a)); %#ok<NASGU>
headless_push('uigetfile', rec);                            % File selector
headless_push('inputdlg', {'500'});                         % Enter fps
headless_push('uiconfirm', 'Continue');                     % no regions
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);

% The frame the window showed before: the whole recording normalised
S = a.processed_data.image_stack{1};
old = S - min(S, [], 3);
lm = max(old, [], 3);
lm(lm == 0) = NaN;
old = old ./ mean(lm(:), 'omitnan');
old(isnan(old)) = 0;
f1 = old(:, :, 1);
want = 5 * (f1 ./ max(f1(:)));
clear old

%% W1-W4: the window opened by its button, inspected by a timer while the app waits for it
setappdata(groot, 'seg_probe', struct('done', false, 'cdata_size', [0 0], 'nnz', 0, 'n_nan', 0, 'max_diff', Inf, ...
    'identical', false, 'lines_before', 0, 'checkbox', false, 'lines_after', 0, 'polygons_after', 0, ...
    'keep_while_open', [0 0]));
tm = timer('ExecutionMode', 'fixedSpacing', 'Period', 0.5, 'StartDelay', 1, 'TasksToExecute', 240, ...
    'TimerFcn', @(tt, ~) inspect_and_confirm(tt, a));
start(tm);
threw = '';
try
    feval(a.AssistedareasegmentationButton.ButtonPushedFcn, a.AssistedareasegmentationButton, []);
catch ME
    threw = getReport(ME, 'basic');
end
stop(tm); delete(tm);
r = getappdata(groot, 'seg_probe');
ok1 = r.done && isequal(r.cdata_size, [H W]) && r.nnz > 0 && r.n_nan == 0;
record('W1 the image is the recording''s frame 1, its size, not empty', ok1 && r.max_diff < 1e-12, ...
    sprintf('%s; size %s, nonzero %d, NaN %d, max difference from the old normalisation %g, identical %d', ...
    threw, mat2str(r.cdata_size), r.nnz, r.n_nan, r.max_diff, r.identical));
record('W2 outlines drawn, and drawn again after Threshold', r.done && r.lines_before > 0 && r.lines_after > 0 && ...
    r.polygons_after > 0, sprintf('lines %d before, %d after; polygons %d', r.lines_before, r.lines_after, r.polygons_after));
record('W3 the reconstruction checkbox exists', r.done && r.checkbox, '');
kp = a.processed_data.keep_area_poly;
record('W4 a height x width keep area while the window is open and after Confirm area; the stack keeps its size', ...
    isequal(r.keep_while_open, [H W]) && isequal(size(kp), [H W]) && any(isnan(kp(:))) && any(kp(:) == 1) && ...
    isequal(size(a.processed_data.image_stack{1}), [H W T]) && a.processed_data.segmented, ...
    sprintf('keep area %s while open, %s after; stack %s', mat2str(r.keep_while_open), mat2str(size(kp)), mat2str(size(a.processed_data.image_stack{1}))));

%% W5: out of memory while the window starts
real_stack = a.processed_data.image_stack{1};
a.processed_data.image_stack{1} = failing_stack_double([H W T]);
before = a.processed_data;
n_hist = numel(a.history_field.Value);
n_dlg = numel(getappdata(groot, 'om_headless_dialogs'));
threw = '';
try
    feval(a.AssistedareasegmentationButton.ButtonPushedFcn, a.AssistedareasegmentationButton, []);
catch ME
    threw = getReport(ME, 'basic');
end
al = new_alerts(n_dlg);
left = findall(groot, 'Type', 'figure', 'Name', 'Assisted area segmentation');
same = isequaln(a.processed_data, before) && numel(a.history_field.Value) == n_hist;   % Undo's fields included
record('W5 out of memory: a plain alert, no window left, stack, area and Undo as before', isempty(threw) && ...
    isscalar(al) && strcmp(al(1).title, 'Assisted area segmentation') && ...
    strcmp(al(1).message, ['Not enough memory to open the segmentation window. Close other programs, ' ...
    'or bin or crop the recording first.']) && isempty(left) && same, ...
    sprintf('%s; alerts: %s; windows left %d; as before %d', threw, joined(al), numel(left), same));

%% W6: another error while the window starts
a.processed_data.image_stack{1} = failing_stack_double([H W T], 'probe:segmentation', 'The test stack cannot be read.');
n_dlg = numel(getappdata(groot, 'om_headless_dialogs'));
threw = '';
try
    feval(a.AssistedareasegmentationButton.ButtonPushedFcn, a.AssistedareasegmentationButton, []);
catch ME
    threw = getReport(ME, 'basic');
end
al = new_alerts(n_dlg);
left = findall(groot, 'Type', 'figure', 'Name', 'Assisted area segmentation');
record('W6 another start-up error: the alert gives its message, no window left', isempty(threw) && isscalar(al) && ...
    strcmp(al(1).message, 'The segmentation window could not be opened: The test stack cannot be read.') && isempty(left), ...
    sprintf('%s; alerts: %s; windows left %d', threw, joined(al), numel(left)));
a.processed_data.image_stack{1} = real_stack;

%% W7: the window on its own closes when its start-up fails
main = seg_main_double();
main.opticalmappingUIFigure = uifigure('Visible', 'off');
c2 = onCleanup(@() delete(main.opticalmappingUIFigure)); %#ok<NASGU>
main.processed_data = struct('image_stack', {{failing_stack_double([H W T])}}, 'height', H, 'width', W, 'keep_area_poly', []);
err = '';
try
    s = segmentationAssist(main); %#ok<NASGU>
catch ME
    err = ME.identifier;
end
left = findall(groot, 'Type', 'figure', 'Name', 'Assisted area segmentation');
record('W7 the window closes itself and passes the error on', strcmp(err, 'MATLAB:nomem') && isempty(left), ...
    sprintf('error "%s", windows left %d', err, numel(left)));

fprintf('\nPROBE_SEGMENTATION_WINDOW RESULT: %d passed, %d failed\n', pass, fail);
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

    function inspect_and_confirm(tt, app)
        % Once the window has finished starting: its image and outlines,
        % Threshold, then Confirm area
        try
            cb = findall(groot, 'Type', 'uicheckbox', 'Text', 'Apply these settings to the reconstruction images');
            if isempty(cb), return; end   % made last in the window's start-up
            stop(tt);
            fig = ancestor(cb(1), 'figure');
            ax = findall(fig, 'Type', 'axes');
            im = findobj(ax, 'Type', 'image');
            c = im(1).CData;
            q = struct('done', true, 'cdata_size', size(c), 'nnz', nnz(c), 'n_nan', nnz(isnan(c)), ...
                'max_diff', max(abs(c(:) - want(:))), 'identical', isequal(c, want), ...
                'lines_before', numel(findobj(ax, 'Type', 'line')), 'checkbox', true, ...
                'keep_while_open', size(app.processed_data.keep_area_poly));
            sl = findall(fig, 'Type', 'uislider');
            sl = sl(arrayfun(@(x) isequal(x.Limits, [0.2 1]), sl));   % Threshold
            sl.Value = 0.6;
            feval(sl.ValueChangedFcn, sl, struct('Value', 0.6));
            q.lines_after = numel(findobj(ax, 'Type', 'line'));
            q.polygons_after = numel(findall(ax, 'Type', 'images.roi.polygon'));
            setappdata(groot, 'seg_probe', q);
            b = findall(fig, 'Type', 'uibutton');
            b = b(startsWith(string(get(b, {'Text'})), 'Confirm area'));   % its text ends with an icon
            feval(b(1).ButtonPushedFcn, b(1), []);
        catch ME
            fprintf('inspect_and_confirm: %s\n', getReport(ME, 'basic'));
            delete(findall(groot, 'Type', 'figure', 'Name', 'Assisted area segmentation'));
        end
    end
end

function al = new_alerts(n0)
% The alerts recorded by the headless stand-in since n0 dialogs
d = getappdata(groot, 'om_headless_dialogs');
d = d(n0 + 1:end);
if isempty(d)
    al = d;
else
    al = d(strcmp({d.kind}, 'uialert'));
end
end

function s = joined(al)
if isempty(al), s = 'none'; else, s = strjoin(strcat({al.title}, ': ', {al.message}), ' || '); end
end
