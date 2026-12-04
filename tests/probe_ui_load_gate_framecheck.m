function probe_ui_load_gate_framecheck

%% Probe: a failed Define regions gives the File menu back; the Run gate follows the map; a missing frame check is no error
% Collin Snitchler
% 03.12.2026
% Checks (headless, synthetic recordings):
%   U1 File > Load file, Define regions, and applying the regions runs out
%      of memory: File and Settings are enabled again, Regions chosen and
%      Match region 1 size are hidden, and the alert gives the memory that
%      can still be allocated
%   U2 Generate map with an ROI: without reconstruction_refresh, the
%      Reconstruction tab's gate has the map and the Run tooltip no longer
%      asks for an activation map
%   U3 selecting the Reconstruction tab re-evaluates the Run tooltip
%   U4 report_frame_check gives [] for a fresh manifest's placeholder
%      (also after a JSON round trip) and for a manifest without
%      result.reprojection, the record itself when there is one, and
%      lasterror stays clean; so do the Results' projection lines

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
cleanup = onCleanup(@() rmdir(root, 's'));
map_tip = 'Compute an activation map for the loaded dataset (run the OM analysis) first.';

%% U1: Define regions, then out of memory while the regions are applied
[c, r] = meshgrid(1:60, 1:40);
frame = uint16(100 + 900 * double(abs(c - 30) < 12 & abs(r - 20) < 10));   % one bright view
tif = fullfile(root, 'synthetic_recording.tif');
for k = 1:6
    if k == 1, how = 'overwrite'; else, how = 'append'; end
    imwrite(frame, tif, 'WriteMode', how);
end
a = analyse_optical_mapping;
close_a = onCleanup(@() delete(a));
headless_push('uigetfile', tif);
headless_push('inputdlg', {'500'});
headless_push('uiconfirm', 'Define regions');
setappdata(groot, 'u1_step', 'dialog');
t = timer('Period', 0.2, 'ExecutionMode', 'fixedSpacing', 'BusyMode', 'drop', ...
    'TasksToExecute', 1500, 'TimerFcn', @(~, ~) drive_regions(a));
start(t);
threw = '';
try
    feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
catch ME
    threw = ME.message;
end
stop(t); delete(t);
d = getappdata(groot, 'om_headless_dialogs');
alerts = d(strcmp({d.kind}, 'uialert'));
msg = '';
if ~isempty(alerts), msg = alerts(end).message; end
on = @(x) strcmp(char(x), 'on');
check('U1 out of memory in Define regions: File and Settings enabled, the region items hidden, allocatable memory given', ...
    isempty(threw) && strcmp(getappdata(groot, 'u1_step'), 'resumed') && on(a.FileMenu.Enable) && ...
    on(a.SettingsMenu.Enable) && ~on(a.RegionsChosenMenu.Visible) && ~on(a.MatchRegion1SizeMenu.Visible) && ...
    contains(msg, 'Not enough memory') && (~ispc || contains(msg, 'can still be allocated')), ...
    sprintf('threw "%s" | step %s | File %s Settings %s | chosen %s match %s | %s', threw, ...
    getappdata(groot, 'u1_step'), char(a.FileMenu.Enable), char(a.SettingsMenu.Enable), ...
    char(a.RegionsChosenMenu.Visible), char(a.MatchRegion1SizeMenu.Visible), msg));
clear close_a

%% U2: Generate map without reconstruction_refresh
fps = 1000; n = 60;
[~, cc] = ndgrid(1:20, 1:20);
centre = 15 + cc;
stack = zeros(20, 20, n);
for k = 1:n
    stack(:, :, k) = 100 + 1000 * exp(-((k - centre) / 4) .^ 2);
end
rec = fullfile(root, 'synthetic_map.mat');
save(rec, 'stack');
b = analyse_optical_mapping;
close_b = onCleanup(@() delete(b));
headless_push('uigetfile', rec);
headless_push('inputdlg', {num2str(fps)});
headless_push('uiconfirm', 'Continue');
feval(b.LoadfileMenu.MenuSelectedFcn, b.LoadfileMenu, []);
b.signalregiontype.Value = 'Rectangle';
headless_push('drawrectangle', [5 5 6 6]);
feval(b.signalregion.ButtonPushedFcn, b.signalregion, []);
b.localnormalise.Value = true;
feval(b.localnormalise.ValueChangedFcn, b.localnormalise, []);
g0 = b.recon.reconstruction_gate_state();
b.recon.ReconstructionRunButton.Tooltip = {map_tip};   % as the gate left it before any map
headless_push('uiconfirm', 'Yes');
feval(b.generatemap.ButtonPushedFcn, b.generatemap, []);
g = b.recon.reconstruction_gate_state();
tip = b.recon.ReconstructionRunButton.Tooltip;
check('U2 Generate map: the gate has the map and the Run tooltip no longer asks for it', ...
    ~isempty(b.recon.ReconstructionDatasetField.Value) && ~g0.map_ok && g.map_ok && ...
    isequal(cellstr(tip), {g.run_tip}) && ~contains(strjoin(cellstr(tip), ' '), 'activation map'), ...
    sprintf('dataset "%s" | map_ok %d -> %d | tooltip "%s" | gate "%s"', b.recon.ReconstructionDatasetField.Value, ...
    g0.map_ok, g.map_ok, strjoin(cellstr(tip), ' '), g.run_tip));

%% U3: selecting the Reconstruction tab
b.recon.ReconstructionRunButton.Tooltip = {map_tip};
b.TabGroup.SelectedTab = b.recon.ReconstructionTab;
b.recon.ReconstructionHelpFreshShownThisSelection = true;   % no first-run help
b.recon.TabGroupSelectionChanged([]);
tip = b.recon.ReconstructionRunButton.Tooltip;
check('U3 selecting the Reconstruction tab: the Run tooltip from the gate', isequal(cellstr(tip), {g.run_tip}), ...
    strjoin(cellstr(tip), ' '));

%% U4: frame check absent or a placeholder
tab = rabbit_reconstruction_tab();
fresh = struct('result', struct('status', 'CREATED', 'canonical_output', '', ...
    'reprojection', struct('cdf', '', 'ply', '', 'manifest', '', 'n_faces', 0, 'n_assigned', 0, 'frame_check', [])));
round_trip = jsondecode(jsonencode(fresh));
no_rep = struct('result', struct('status', 'CREATED', 'canonical_output', ''));
fc_rec = struct('verdict', 'PASS', 'summary', 'ok');
with_fc = fresh;
with_fc.result.reprojection.frame_check = fc_rec;
lasterror('reset'); %#ok<LERR>
f1 = tab.report_frame_check(fresh);
f2 = tab.report_frame_check(round_trip);
f3 = tab.report_frame_check(no_rep);
f4 = tab.report_frame_check(struct());
f5 = tab.report_frame_check(with_fc);
lines = b.recon.reconstruction_projection_lines(no_rep, 1:4, '');
le = lasterror; %#ok<LERR>
check('U4 report_frame_check: [] without a record, the record when there is one; lasterror clean', ...
    isempty(f1) && isempty(f2) && isempty(f3) && isempty(f4) && isequal(f5, fc_rec) && isempty(lines) && ...
    isfield(round_trip.result.reprojection, 'frame_check') && isempty(le.message), ...
    sprintf('%d %d %d %d %d %d | lasterror "%s"', isempty(f1), isempty(f2), isempty(f3), isempty(f4), ...
    isequal(f5, fc_rec), isempty(lines), le.message));

fprintf('PROBE_UI_LOAD_GATE_FRAMECHECK RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_ui_load_gate_framecheck %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_ui_load_gate_framecheck\n');
    error('%d check(s) failed.', fail);
end
end

function drive_regions(a)
%% Answer the region dialog (OK), then replace the stack by one that runs out of memory and choose the regions
try
    switch getappdata(groot, 'u1_step')
        case 'dialog'
            cb = findall(groot, 'Type', 'uicheckbox', 'Text', 'Rabbit panoramic system');
            if isempty(cb), return; end
            ok = findall(ancestor(cb(1), 'figure'), 'Type', 'uibutton', 'Text', 'OK');
            setappdata(groot, 'u1_step', 'regions');
            feval(ok.ButtonPushedFcn, ok, []);
        case 'regions'
            if ~isappdata(a.opticalmappingUIFigure, 'om_headless_waiting') || ...
                    ~getappdata(a.opticalmappingUIFigure, 'om_headless_waiting') || ...
                    ~strcmp(char(a.RegionsChosenMenu.Visible), 'on')
                return;
            end
            a.data.image_stack = failing_stack_double(size(a.data.image_stack));   % apply_regions: out of memory
            setappdata(groot, 'u1_step', 'resumed');
            feval(a.RegionsChosenMenu.MenuSelectedFcn, a.RegionsChosenMenu, []);
    end
catch ME
    fprintf('driver error: %s\n', ME.message);
    setappdata(groot, 'u1_step', 'failed');
    uiresume(a.opticalmappingUIFigure);
end
end
