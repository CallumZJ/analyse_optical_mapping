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
% The image shown (02.12.2026: Single frame, Z-stack or Full stack), on the
% window opened on its own with a recording that counts its reads; the
% choice also sets what the outlines are found on (app.I0):
%   W8  the default is Single frame: the same pixels, I0 and mask as before
%       the choice existed
%   W9  Z-stack is each pixel's mean over all frames, shown normalised as
%       frame 1 is and segmented as segment(prepare_frame(raw mean)) (to
%       float error), read a chunk at a time (no read larger than a chunk,
%       every frame read once, no min / max over the whole stack)
%   W10 Full stack shows frame 1 normalised as before (one frame held, no
%       copy of the recording) and segments frame 1
%   W11 Full stack when the recording cannot be read (out of memory, or
%       another error): an alert, the choice, image and mask as they were,
%       and the window still works
%   W12 switching keeps the sliders, threshold, smoothing, saturation and
%       checkbox; the mask and outlines too while frame 1 stays the source
%   W13 on a recording whose mean and frame 1 differ, Z-stack finds the
%       mean's area, and Confirm area records the choice with the mask
% The full stack, on a recording whose bright area moves:
%   W14 the buttons and arrow keys go frame by frame ("Frame k / N"), one
%       frame read each, kept to 1..N
%   W15 the arrow keys do nothing while a polygon is drawn or a slider has
%       the keyboard
%   W16 Save frame keeps threshold, smoothing, edits, mask and outlines;
%       going back to the frame shows them exactly
%   W17 an unsaved frame shows the last saved segmentation replayed on it,
%       marked not saved, and nothing is stored for it
%   W18 Return values to default: the values and the frame on screen as at
%       opening; saved frames unchanged
%   W19 Save frame again replaces the record; Clear frame asks, Cancel
%       keeps it, Clear forgets it
%   W20 Confirm area: the pixels in at least half of the saved frames, after
%       asking about unsaved changes, with the records; with no saved frame
%       the frame shown
%   W21 a recording NaN outside an earlier area: the Z-stack and full stack
%       images are finite and as their formulas
%   W22 segmenting again a recording NaN outside an earlier area: the mask
%       is the whole earlier area (no band lost at its edge) and nothing
%       outside it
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
    strcmp(al(1).message, 'Not enough memory to open the segmentation window.') && isempty(left) && same, ...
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

%% W8-W13: the image shown, and what the outlines are found on
main = seg_main_double();
main.opticalmappingUIFigure = uifigure('Visible', 'off');
c3 = onCleanup(@() delete(main.opticalmappingUIFigure)); %#ok<NASGU>
cs = chunk_counting_stack(stack);
main.processed_data = struct('image_stack', {{cs}}, 'height', H, 'width', W, 'keep_area_poly', []);
s = segmentationAssist(main);
c4 = onCleanup(@() delete(s)); %#ok<NASGU>
s.segmentationAssistUIFigure.Visible = 'off';   % so its dialogs go to the headless stand-ins and are recorded
dd = s.ImageShownDropDown;
lowest = min(stack, [], 3);
lm = max(stack, [], 3) - lowest;
lm(lm == 0) = NaN;
range_mean = mean(lm(:), 'omitnan');
f1_today = (stack(:, :, 1) - lowest) ./ range_mean;              % frame 1 as the window made it before the choice
old = stack - lowest;                                            % and as it made it before 01.12.2026
old = old ./ mean(lm(:), 'omitnan');
f1_old = old(:, :, 1);
clear old
I0_f1 = rabbit_segmentation_core.prepare_frame(stack(:, :, 1));  % the outlines' image today: raw frame 1, over its maximum
I0_z = rabbit_segmentation_core.prepare_frame(mean(stack, 3));   % and the Z-stack's: the raw mean
c = s.image_handle.CData;
mask_ok = isequal(s.I0, I0_f1) && isequal(s.I_thr, rabbit_segmentation_core.segment(I0_f1, 0.83, 4)) && ...
    strcmp(s.segmented_from, 'frame 1');
record('W8 the default is Single frame: the same pixels, I0 and mask as before', strcmp(dd.Value, 'single') && ...
    isequal(c, 5 * (f1_today ./ max(f1_today(:)))) && max(abs(c(:) - want(:))) < 1e-12 && mask_ok, ...
    sprintf('value %s, pixels identical to today %d, max difference from W1''s %g, I0 and mask as today %d', dd.Value, ...
    isequal(c, 5 * (f1_today ./ max(f1_today(:)))), max(abs(c(:) - want(:))), mask_ok));

% The user's settings, then a snapshot of them
th = s.threshold_slider; th.Value = 0.6; feval(th.ValueChangedFcn, th, struct('Value', 0.6));
sm = s.smoothen_slider; sm.Value = 2; feval(sm.ValueChangedFcn, sm, struct('Value', 2));
sat = s.ImagesaturationauEditField; sat.Value = 3; feval(sat.ValueChangedFcn, sat, struct('Value', 3));
s.ApplyToReconstructionCheckBox.Value = true;
user0 = user_settings_of(s);

% W9: Z-stack, read 7 frames at a time; the outlines are found on the mean
s.zstack_chunk_bytes = 7 * 8 * H * W;
cs.reset_counts();
choose(dd, 'zstack');
z = (mean(stack, 3) - lowest) ./ range_mean;
z_want = 3 * (z ./ max(z(:)));
c = s.image_handle.CData;
zdiff = max(abs(c(:) - z_want(:)));
i0diff = max(abs(s.I0(:) - I0_z(:)));
zmask = isequal(s.I_thr, rabbit_segmentation_core.segment(I0_z, 0.6, 2)) && ...
    strcmp(s.segmented_from, 'mean of all frames') && numel(findobj(s.image_handle.Parent, 'Type', 'line')) > 0;
record('W9 Z-stack: shown and segmented from the mean of all frames, read a chunk at a time', strcmp(dd.Value, 'zstack') && ...
    zdiff < 1e-12 && i0diff < 1e-12 && zmask && isequal(size(s.stack), [H W]) && cs.largest_read == 7 && ...
    cs.frames_read == T && cs.whole_stack_ops == 0, sprintf(['shown: max difference %g; I0: max difference %g; ' ...
    'mask = segment(prepare_frame(mean)) and outlines drawn %d; stack %s; largest read %d frames (%d bytes as double), ' ...
    '%d read, %d whole-stack min/max'], zdiff, i0diff, zmask, mat2str(size(s.stack)), cs.largest_read, ...
    cs.largest_read * 8 * H * W, cs.frames_read, cs.whole_stack_ops));
z_shown = c;
user_z = user_settings_of(s);

% W11: Full stack when the recording cannot be read: out of memory, then another error
z_state = settings_of(s);
n_dlg = numel(getappdata(groot, 'om_headless_dialogs'));
cs.fail_id = 'MATLAB:nomem'; cs.fail_message = 'Out of memory.';
choose(dd, 'full');
al1 = new_alerts(n_dlg);
kept1 = strcmp(dd.Value, 'zstack') && isequal(s.image_handle.CData, z_shown) && isequal(size(s.stack), [H W]) && ...
    isequaln(settings_of(s), z_state) && strcmp(s.FrameGrid.Visible, 'off');
n_dlg = numel(getappdata(groot, 'om_headless_dialogs'));
cs.fail_id = 'probe:segmentation'; cs.fail_message = 'The test stack cannot be read.';
choose(dd, 'full');
al2 = new_alerts(n_dlg);
kept2 = strcmp(dd.Value, 'zstack') && isequal(s.image_handle.CData, z_shown) && isequal(size(s.stack), [H W]) && ...
    isequaln(settings_of(s), z_state);
cs.fail_id = '';
main.processed_data.image_stack{1} = stack;
th.Value = 0.6; feval(th.ValueChangedFcn, th, struct('Value', 0.6));   % the window still works
works = isvalid(s.segmentationAssistUIFigure) && numel(findobj(s.image_handle.Parent, 'Type', 'line')) > 0;
record('W11 Full stack when the recording cannot be read: an alert, choice, image and mask as they were, the window works', ...
    isscalar(al1) && strcmp(al1(1).title, 'Image shown') && ...
    strcmp(al1(1).message, 'Not enough memory to make this image. The image shown is unchanged.') && kept1 && ...
    isscalar(al2) && strcmp(al2(1).message, ['This image could not be made: The test stack cannot be read. ' ...
    'The image shown is unchanged.']) && kept2 && works, ...
    sprintf('out of memory: %s, kept %d; error: %s, kept %d; works %d', joined(al1), kept1, joined(al2), kept2, works));

% W10: Full stack, frame 1 (segmented from frame 1, as the window always did)
choose(dd, 'full');
c = s.image_handle.CData;
want3 = 3 * (f1_old ./ max(f1_old(:)));
fmask = isequal(s.I0, I0_f1) && isequal(s.I_thr, rabbit_segmentation_core.segment(I0_f1, 0.6, 2)) && ...
    strcmp(s.segmented_from, 'frame 1');
record('W10 Full stack shows frame 1 normalised as before, holds one frame, segments frame 1', ...
    strcmp(dd.Value, 'full') && isequal(c, want3) && isequal(size(s.stack), [H W]) && fmask && ...
    strcmp(s.FrameLabel.Text, sprintf('Frame 1 / %d', T)), ...
    sprintf('value %s, identical %d, max difference %g, stack %s, I0 and mask from frame 1 %d, label "%s"', dd.Value, ...
    isequal(c, want3), max(abs(c(:) - want3(:))), mat2str(size(s.stack)), fmask, s.FrameLabel.Text));
user_full = user_settings_of(s);
full_state = settings_of(s);

% W12: back to Single frame; the user's settings never changed, and the
% mask and outlines stay as they are when the image they come from does not
choose(dd, 'single');
user_single = user_settings_of(s);
back = isequal(s.image_handle.CData, 3 * (f1_today ./ max(f1_today(:)))) && isequal(size(s.stack), [H W]);
same_mask = isequaln(settings_of(s), full_state);
record('W12 switching keeps the sliders, threshold, smoothing, saturation and checkbox; mask and outlines while frame 1 stays', ...
    isequaln(user_z, user0) && isequaln(user_full, user0) && isequaln(user_single, user0) && same_mask && back, ...
    sprintf(['user settings same after Z-stack %d, Full stack %d, Single frame %d; Full to Single keeps mask and ' ...
    'outlines %d; single frame back %d'], isequaln(user_z, user0), isequaln(user_full, user0), ...
    isequaln(user_single, user0), same_mask, back));

%% W13: a recording whose mean and frame 1 give different areas; the choice is recorded at Confirm area
T2 = 20;
stack2 = 100 * ones(H, W, T2);
stack2(5:15, 5:20, 1) = 1000;           % bright in frame 1 only
stack2(25:35, 35:55, 2:end) = 1000;     % bright in every frame but frame 1
main2 = seg_main_double();
main2.opticalmappingUIFigure = uifigure('Visible', 'off');
c5 = onCleanup(@() delete(main2.opticalmappingUIFigure)); %#ok<NASGU>
main2.processed_data = struct('image_stack', {{stack2}}, 'height', H, 'width', W, 'keep_area_poly', []);
s2 = segmentationAssist(main2);
s2.segmentationAssistUIFigure.Visible = 'off';
m_f1 = s2.I_thr;
choose(s2.ImageShownDropDown, 'zstack');
m_z = s2.I_thr;
want_z = rabbit_segmentation_core.segment(rabbit_segmentation_core.prepare_frame(mean(stack2, 3)), 0.83, 4);
differ = ~isequal(m_f1, m_z) && m_f1(10, 10) && ~m_f1(30, 45) && ~m_z(10, 10) && m_z(30, 45);
feval(s2.ConfirmareaButton.ButtonPushedFcn, s2.ConfirmareaButton, []);
rs = main2.processed_data.reconstruction_segmentation;
kp = main2.processed_data.keep_area_poly;
recorded = strcmp(rs.image_source, 'zstack') && strcmp(rs.segmented_from, 'mean of all frames') && ...
    rs.threshold == 0.83 && rs.sigma_gauss == 4 && kp(30, 45) == 1 && isnan(kp(10, 10));
record('W13 Z-stack finds the area of the mean, not frame 1''s, and Confirm area records the choice with the mask', ...
    isequal(m_z, want_z) && differ && recorded, sprintf(['mask = segment(prepare_frame(mean)) %d; frame-1 mask: ' ...
    'frame-1 area %d, mean area %d; Z-stack mask: %d / %d; recorded %s'], isequal(m_z, want_z), m_f1(10, 10), ...
    m_f1(30, 45), m_z(10, 10), m_z(30, 45), jsonencode(rs)));

%% W14-W20: the full stack, frame by frame, on a recording whose bright area moves 5 px per frame
T3 = 6;
stack3 = 100 * ones(H, W, T3);
for k = 1:T3
    stack3(10:25, (8:22) + 5 * (k - 1), k) = 1000;
end
lowest3 = min(stack3, [], 3);
lm3 = max(stack3, [], 3) - lowest3;
lm3(lm3 == 0) = NaN;
range3 = mean(lm3(:), 'omitnan');
shown3 = @(k) frame_display(stack3(:, :, k), lowest3, range3);       % frame k as the window shows it (saturation 1)
seg3 = @(k, t, g) rabbit_segmentation_core.segment(rabbit_segmentation_core.prepare_frame(stack3(:, :, k)), t, g);
keep_pos = [5 5; 15 5; 15 12; 5 12];                                  % x (column), y (row)
remove_pos = [30 15; 40 15; 40 22; 30 22];
edited3 = @(k, t, g) edited_mask(seg3(k, t, g), keep_pos, remove_pos, H, W);
main3 = seg_main_double();
main3.opticalmappingUIFigure = uifigure('Visible', 'off');
c6 = onCleanup(@() delete(main3.opticalmappingUIFigure)); %#ok<NASGU>
cs3 = chunk_counting_stack(stack3);
main3.processed_data = struct('image_stack', {{cs3}}, 'height', H, 'width', W, 'keep_area_poly', []);
s3 = segmentationAssist(main3);
s3.segmentationAssistUIFigure.Visible = 'off';
fig3 = s3.segmentationAssistUIFigure;
choose(s3.ImageShownDropDown, 'full');
entered = strcmp(s3.FrameLabel.Text, sprintf('Frame 1 / %d', T3)) && strcmp(s3.FrameGrid.Visible, 'on') && ...
    strcmp(s3.FrameButtonsGrid.Visible, 'on') && s3.current_frame == 1 && isequal(size(s3.stack), [H W]);

% W14: buttons and keys, one frame read per flip, clamped at both ends
cs3.reset_counts();
press(s3.NextFrameButton);
on2 = s3.current_frame == 2 && strcmp(s3.FrameLabel.Text, sprintf('Frame 2 / %d', T3)) && ...
    isequal(s3.image_handle.CData, 5 * shown3(2)) && isequal(s3.I_thr, seg3(2, 0.83, 4));
one_read = cs3.largest_read == 1 && cs3.frames_read == 1 && cs3.whole_stack_ops == 0;
key(fig3, 'leftarrow');
on1 = s3.current_frame == 1;
press(s3.PrevFrameButton);
clamp_low = s3.current_frame == 1;
for k = 1:T3 + 3
    key(fig3, 'rightarrow');
end
clamp_high = s3.current_frame == T3 && strcmp(s3.FrameLabel.Text, sprintf('Frame %d / %d', T3, T3));
record('W14 full stack: buttons and arrow keys go frame by frame, one frame read each, kept to 1..N', ...
    entered && on2 && one_read && on1 && clamp_low && clamp_high, sprintf(['entered %d; frame 2 shown and segmented %d; ' ...
    'one read %d (largest %d, %d read, %d whole-stack); left to 1 %d; clamped at 1 %d, at %d %d'], entered, on2, ...
    one_read, cs3.largest_read, cs3.frames_read, cs3.whole_stack_ops, on1, clamp_low, T3, clamp_high));

% W15: the arrow keys do nothing while a polygon is drawn, or while a slider has the keyboard
s3.drawing = true;
key(fig3, 'leftarrow');
still_drawing = s3.current_frame == T3;
s3.drawing = false;
focus_set = true;
try
    fig3.CurrentObject = s3.threshold_slider;
catch
    focus_set = false;
end
if focus_set
    key(fig3, 'leftarrow');
    still_focus = s3.current_frame == T3;
    fig3.CurrentObject = s3.image_handle.Parent;   % the keyboard back to the image
else
    still_focus = true;
    fprintf('NOT RUN W15 slider focus: the figure''s CurrentObject cannot be set headless; check by hand\n');
end
record('W15 the arrow keys leave the frame while a polygon is drawn or a slider has the keyboard', ...
    still_drawing && still_focus, sprintf('drawing %d; slider focus %d (set %d)', still_drawing, still_focus, focus_set));

% W16: Save frame, then back to it: its stored segmentation, exactly
for k = 1:T3 - 2
    key(fig3, 'leftarrow');
end
th3 = s3.threshold_slider; th3.Value = 0.5; feval(th3.ValueChangedFcn, th3, struct('Value', 0.5));
headless_push('drawpolygon', keep_pos);
press(s3.KeepareaButton);
headless_push('drawpolygon', remove_pos);
press(s3.RemoveareaButton);
press(s3.SaveFrameButton);
rec2 = s3.frame_records(2);
state2 = settings_of(s3);
stored = rec2.saved && rec2.frame == 2 && rec2.threshold == 0.5 && rec2.sigma_gauss == 4 && numel(rec2.edits) == 2 && ...
    strcmp(rec2.edits{1}{1}, 'keep') && strcmp(rec2.edits{2}{1}, 'remove') && isequal(rec2.mask, edited3(2, 0.5, 4)) && ...
    strcmp(s3.FrameLabel.Tooltip, 'saved');
key(fig3, 'rightarrow'); key(fig3, 'rightarrow');
key(fig3, 'leftarrow'); key(fig3, 'leftarrow');
back2 = s3.current_frame == 2 && isequaln(settings_of(s3), state2) && strcmp(s3.FrameLabel.Tooltip, 'saved');
record('W16 Save frame keeps threshold, smoothing, edits, mask and outlines; going back shows them exactly', ...
    s3.current_frame == 2 && stored && back2, sprintf('stored %d (threshold %g, %d edits); back on frame 2 as saved %d', ...
    stored, rec2.threshold, numel(rec2.edits), back2));

% W17: an unsaved frame shows the last saved frame's segmentation replayed on it, marked not saved
key(fig3, 'rightarrow');
example = s3.current_frame == 3 && isequal(s3.I_thr, edited3(3, 0.5, 4)) && ~s3.frame_records(3).saved && ...
    strcmp(s3.FrameLabel.Tooltip, 'example from frame 2, not saved') && s3.threshold_slider.Value == 0.5;
record('W17 an unsaved frame shows the last saved segmentation replayed on it, marked not saved, nothing stored', ...
    example, sprintf('frame %d, tooltip "%s", saved %d', s3.current_frame, s3.FrameLabel.Tooltip, s3.frame_records(3).saved));

% W18: Return values to default: the frame on screen and the values only
sat3 = s3.ImagesaturationauEditField; sat3.Value = 2; feval(sat3.ValueChangedFcn, sat3, struct('Value', 2));
rec2_before = s3.frame_records(2);
press(s3.ResetDefaultsButton);
reset_ok = s3.current_frame == 3 && s3.threshold_slider.Value == 0.83 && s3.threshold == 0.83 && ...
    s3.smoothen_slider.Value == 4 && s3.sigma_gauss == 4 && s3.shrink_expand_slider.Value == 0 && ...
    s3.ImagesaturationauEditField.Value == 5 && isequal(s3.image_handle.CData, 5 * shown3(3)) && ...
    isequal(s3.I_thr, seg3(3, 0.83, 4)) && isequaln(s3.frame_records(2), rec2_before) && ...
    strcmp(s3.FrameLabel.Tooltip, 'not saved');
record('W18 Return values to default: values and the frame on screen as at opening; saved frames unchanged', reset_ok, ...
    sprintf('frame %d, threshold %g, smoothen %g, saturation %g, tooltip "%s", frame 2 unchanged %d', s3.current_frame, ...
    s3.threshold, s3.sigma_gauss, s3.ImagesaturationauEditField.Value, s3.FrameLabel.Tooltip, ...
    isequaln(s3.frame_records(2), rec2_before)));

% W19: Save again replaces; Clear asks, Cancel keeps it, Clear forgets it
key(fig3, 'leftarrow');
th3.Value = 0.7; feval(th3.ValueChangedFcn, th3, struct('Value', 0.7));
changed = strcmp(s3.FrameLabel.Tooltip, 'changed, not saved');
press(s3.SaveFrameButton);
replaced = s3.frame_records(2).threshold == 0.7 && isempty(s3.frame_records(2).edits) && ...
    isequal(s3.frame_records(2).mask, seg3(2, 0.7, 4)) && isequal(s3.save_order, 2);
headless_push('uiconfirm', 'Cancel');
press(s3.ClearFrameButton);
kept = s3.frame_records(2).saved;
headless_push('uiconfirm', 'Clear');
press(s3.ClearFrameButton);
cleared = ~s3.frame_records(2).saved && isempty(s3.save_order) && strcmp(s3.FrameLabel.Tooltip, 'not saved') && ...
    isequal(s3.I_thr, seg3(2, 0.7, 4));
record('W19 Save frame again replaces the record; Clear frame asks, Cancel keeps it, Clear forgets it', ...
    changed && replaced && kept && cleared, sprintf('changed shown %d; replaced %d; Cancel kept %d; cleared %d', ...
    changed, replaced, kept, cleared));

% W20: Confirm area: the pixels in at least half of the saved frames, and the records
press(s3.ResetDefaultsButton);
masks = cell(1, 3);
for k = 1:3
    while s3.current_frame > k, key(fig3, 'leftarrow'); end
    while s3.current_frame < k, key(fig3, 'rightarrow'); end
    if k > 1, press(s3.ResetDefaultsButton); end   % frames 2-3 would show frame 1's example; the same values
    press(s3.SaveFrameButton);
    masks{k} = seg3(k, 0.83, 4);
end
key(fig3, 'rightarrow');
th3.Value = 0.6; feval(th3.ValueChangedFcn, th3, struct('Value', 0.6));   % frame 4 changed, not to be saved
n_dlg = numel(getappdata(groot, 'om_headless_dialogs'));
headless_push('uiconfirm', 'Discard');
press(s3.ConfirmareaButton);
asked = getappdata(groot, 'om_headless_dialogs');
asked = asked(n_dlg + 1:end);
asked = asked(strcmp({asked.kind}, 'uiconfirm'));
asked_ok = isscalar(asked) && strcmp(asked(1).kind, 'uiconfirm') && strcmp(asked(1).title, 'Confirm area');
majority = 2 * (masks{1} + masks{2} + masks{3}) >= 3;
kp3 = main3.processed_data.keep_area_poly;
rs3 = main3.processed_data.reconstruction_segmentation;
sf3 = main3.processed_data.segmentation_frames;
want_kp = double(majority);
want_kp(want_kp == 0) = NaN;
handed = isequaln(kp3, want_kp) && numel(sf3) == 3 && isequal([sf3.frame], 1:3) && ...
    strcmp(rs3.image_source, 'full') && strcmp(rs3.segmented_from, 'majority of 3 saved frames') && ...
    isequal(rs3.frames_saved, 1:3) && rs3.threshold == 0.83 && rs3.sigma_gauss == 4 && ...
    ~isequal(majority, masks{1}) && ~isequal(majority, masks{3});
% Without a saved frame the frame shown is handed over, as in the other images
main5 = seg_main_double();
main5.opticalmappingUIFigure = uifigure('Visible', 'off');
c7 = onCleanup(@() delete(main5.opticalmappingUIFigure)); %#ok<NASGU>
main5.processed_data = struct('image_stack', {{stack3}}, 'height', H, 'width', W, 'keep_area_poly', []);
s5 = segmentationAssist(main5);
s5.segmentationAssistUIFigure.Visible = 'off';
choose(s5.ImageShownDropDown, 'full');
press(s5.NextFrameButton);
press(s5.ConfirmareaButton);
want5 = double(seg3(2, 0.83, 4));
want5(want5 == 0) = NaN;
rs5 = main5.processed_data.reconstruction_segmentation;
single5 = isequaln(main5.processed_data.keep_area_poly, want5) && isempty(main5.processed_data.segmentation_frames) && ...
    isempty(rs5.frames_saved) && strcmp(rs5.segmented_from, 'frame 2');
record('W20 Confirm area in the full stack: the majority of the saved frames (asked about unsaved changes), records kept; none saved: the frame shown', ...
    asked_ok && handed && single5, sprintf('asked %d; majority handed over with records %d (%s); no saved frame: frame 2 %d', ...
    asked_ok, handed, jsonencode(rmfield(rs3, 'frames_saved')), single5));

%% W21: the Z-stack and full stack on a recording that is NaN outside an earlier area
stackN = stack;
stackN(:, 1:10, :) = NaN;
mainN = seg_main_double();
mainN.opticalmappingUIFigure = uifigure('Visible', 'off');
c8 = onCleanup(@() delete(mainN.opticalmappingUIFigure)); %#ok<NASGU>
mainN.processed_data = struct('image_stack', {{stackN}}, 'height', H, 'width', W, 'keep_area_poly', []);
sN = segmentationAssist(mainN);
sN.segmentationAssistUIFigure.Visible = 'off';
choose(sN.ImageShownDropDown, 'zstack');
lowN = min(stackN, [], 3);
lmN = max(stackN, [], 3) - lowN;
lmN(lmN == 0) = NaN;
zN = (mean(stackN, 3) - lowN) ./ mean(lmN(:), 'omitnan');
zN(isnan(zN)) = 0;
cN = sN.image_handle.CData;
zN_want = 5 * (zN ./ max(zN(:)));
z_ok = all(isfinite(cN(:))) && max(abs(cN(:) - zN_want(:))) < 1e-12 && any(cN(:) > 0);
choose(sN.ImageShownDropDown, 'full');
fN = sN.image_handle.CData;
fN_want = 5 * frame_display(stackN(:, :, 1), lowN, mean(lmN(:), 'omitnan'));
f_ok = all(isfinite(fN(:))) && isequal(fN, fN_want);
record('W21 NaN outside an earlier area: the Z-stack and full stack images are finite and as their formulas', ...
    z_ok && f_ok, sprintf('Z-stack finite %d, max difference %g; full stack frame 1 identical %d', ...
    all(isfinite(cN(:))), max(abs(cN(:) - zN_want(:))), f_ok));
delete(sN);

%% W22: segmenting again a recording already masked (NaN outside the earlier area)
% Bright tissue everywhere inside columns 11-60, NaN in columns 1-10: the
% mask must be exactly the numbers. Left NaN, the blur took about 8 px
% (sigma 4) off the inside edge.
stackB = 500 + 20 * rand(H, W, T);
stackB(:, 1:10, :) = NaN;
mainB = seg_main_double();
mainB.opticalmappingUIFigure = uifigure('Visible', 'off');
c9 = onCleanup(@() delete(mainB.opticalmappingUIFigure)); %#ok<NASGU>
mainB.processed_data = struct('image_stack', {{stackB}}, 'height', H, 'width', W, 'keep_area_poly', []);
sB = segmentationAssist(mainB);
sB.segmentationAssistUIFigure.Visible = 'off';
area_B = isfinite(stackB(:, :, 1));
first_B = isequal(sB.I_thr, area_B);
want_B = rabbit_segmentation_core.segment(rabbit_segmentation_core.prepare_frame(stackB(:, :, 1)), 0.83, 4) & area_B;
same_B = isequal(sB.I_thr, want_B);
choose(sB.ImageShownDropDown, 'zstack');
z_B = isequal(sB.I_thr, area_B);
record('W22 segmenting a recording NaN outside an earlier area: the whole area, nothing outside, no edge band lost', ...
    first_B && same_B && z_B, sprintf(['frame 1: mask = the area %d (%d of %d area pixels, %d outside), = segment(prepare_frame) ' ...
    'and area %d; Z-stack mask = the area %d'], first_B, nnz(sB.I_thr & area_B), nnz(area_B), nnz(sB.I_thr & ~area_B), ...
    same_B, z_B));
delete(sB);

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

function choose(dd, value)
% Pick an item in the window's "Image shown" list as a user does
previous = dd.Value;
dd.Value = value;
feval(dd.ValueChangedFcn, dd, struct('Value', value, 'PreviousValue', previous));
end

function press(b)
% Press a button as a user does
feval(b.ButtonPushedFcn, b, []);
end

function key(fig, name)
% Press a key in the window as a user does
feval(fig.WindowKeyPressFcn, fig, struct('Key', name));
end

function img = frame_display(raw, lowest, range_mean)
% A frame as the window shows it, before the saturation: minus each pixel's
% minimum over time, over the mean range, then over its maximum
img = (double(raw) - lowest) ./ range_mean;
img(isnan(img)) = 0;
img = img ./ max(img(:));
end

function m = edited_mask(m, keep_pos, remove_pos, H, W)
% A mask with a Keep area and then a Remove area polygon, as the window applies them
m = double(m) + poly2mask(keep_pos(:, 1), keep_pos(:, 2), H, W);
m(m > 1) = 1;
m = m .* ~poly2mask(remove_pos(:, 1), remove_pos(:, 2), H, W);
end

function q = user_settings_of(s)
% What the user has set in the window
q = struct('threshold_slider', s.threshold_slider.Value, 'threshold', s.threshold, ...
    'smoothen_slider', s.smoothen_slider.Value, 'sigma', s.sigma_gauss, ...
    'saturation', s.ImagesaturationauEditField.Value, 'checkbox', s.ApplyToReconstructionCheckBox.Value);
end

function q = settings_of(s)
% What the user has set in the window, and the mask and outlines it gives
ax = s.image_handle.Parent;
polys = findall(ax, 'Type', 'images.roi.polygon');
q = struct('threshold_slider', s.threshold_slider.Value, 'threshold', s.threshold, ...
    'smoothen_slider', s.smoothen_slider.Value, 'sigma', s.sigma_gauss, ...
    'saturation', s.ImagesaturationauEditField.Value, 'shrink', s.shrink_expand_slider.Value, ...
    'checkbox', s.ApplyToReconstructionCheckBox.Value, 'mask', s.I_thr, ...
    'outlines', numel(findobj(ax, 'Type', 'line')), 'polygons', {arrayfun(@(p) p.Position, polys, 'UniformOutput', false)});
end

function s = joined(al)
if isempty(al), s = 'none'; else, s = strjoin(strcat({al.title}, ': ', {al.message}), ' || '); end
end
