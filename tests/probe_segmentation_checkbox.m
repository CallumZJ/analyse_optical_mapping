function probe_segmentation_checkbox
%% Probe: the assisted area segmentation window has no reconstruction checkbox; runs use their own masks
% Collin Snitchler
% 03.12.2026
% The owner: "Remove the tick, it should just use its own masks".
%   S1  the window has no checkbox, no reconstruction preview or COLMAP
%       mask button; no other control shares a cell with Confirm polygon
%       changes (the hidden-button regression)
%   S2  Confirm area records threshold and smoothen, with no apply field
%   S3  an older record with apply ticked (a saved workspace): the window
%       opens, and Confirm area replaces it with one without apply
%   S4  a run uses its own masks: the default recipe makes its own tissue
%       masks (log Otsu), and the reconstruction tab neither reads the
%       segmentation record nor writes inputs/segmentation.json
% Usage: OM_APP_HEADLESS=1:
%   matlab -noFigureWindows -batch "addpath('<repo>'); addpath('<repo>/tests/helpers'); probe_segmentation_checkbox"
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
pass = 0; fail = 0;
main = seg_main_double();
main.opticalmappingUIFigure = uifigure('Visible', 'off');
c1 = onCleanup(@() delete(main.opticalmappingUIFigure));
H = 40; W = 60;
st = zeros(H, W, 5);
st(10:30, 15:45, :) = 1;                                   % a bright "heart" on a dark background
main.processed_data = struct('image_stack', {{st}}, 'height', H, 'width', W, 'keep_area_poly', []);

s = segmentationAssist(main);
ctl = findall(s.GridLayout.Children, 'flat');
txt = arrayfun(@(c) string(get_text(c)), ctl);
cp = s.ConfirmpolygonchangesButton.Layout;
share = false;
for k = 1:numel(ctl)
    if ctl(k) == s.ConfirmpolygonchangesButton, continue; end
    L = ctl(k).Layout;
    share = share || (any(ismember(L.Row(1):L.Row(end), cp.Row(1):cp.Row(end))) && ...
        any(ismember(L.Column(1):L.Column(end), cp.Column(1):cp.Column(end))));
end
boxes = findall(s.segmentationAssistUIFigure, 'Type', 'uicheckbox');
record('S1 window: no checkbox; no reconstruction buttons; Confirm polygon changes uncovered', ...
    isempty(boxes) && ~isprop(s, 'ApplyToReconstructionCheckBox') && ~share && ...
    ~any(contains(txt, ["Preview on reconstruction", "COLMAP", "reconstruction images"])), strjoin(txt, ' | '));
feval(s.ConfirmareaButton.ButtonPushedFcn, s.ConfirmareaButton, []);
rs = main.processed_data.reconstruction_segmentation;
record('S2 Confirm area records threshold 0.83 and smoothen 4, no apply field', ...
    ~isfield(rs, 'apply') && rs.threshold == 0.83 && rs.sigma_gauss == 4, jsonencode(rs));

main.processed_data.reconstruction_segmentation = struct('apply', true, 'threshold', 0.6, 'sigma_gauss', 2);
main.processed_data.segmented = true;
threw = '';
try
    s = segmentationAssist(main);
    feval(s.ConfirmareaButton.ButtonPushedFcn, s.ConfirmareaButton, []);
catch ME
    threw = getReport(ME, 'basic');
end
rs = main.processed_data.reconstruction_segmentation;
record('S3 an older record with apply ticked: the window opens; Confirm area records one without apply', ...
    isempty(threw) && ~isfield(rs, 'apply') && rs.threshold == 0.83, sprintf('%s %s', threw, jsonencode(rs)));

% S4: the run's masks
R = rabbit_sfm_build.defaults();
ui_src = fileread(which('rabbit_reconstruction_ui'));
tab_src = fileread(which('rabbit_reconstruction_tab'));
gone = ~any(ismember({'segmentation_for_run', 'reconstruction_segmentation_choice'}, methods('rabbit_reconstruction_ui'))) && ...
    ~contains(ui_src, 'reconstruction_segmentation') && ~contains(tab_src, 'segmentation.json');
record('S4 a run uses its own masks: default recipe log Otsu; the segmentation record is not read, segmentation.json not written', ...
    logical(R.masks.use) && strcmp(R.masks.source, 'log_otsu') && gone, ...
    sprintf('masks.use %d, source %s; tick path gone %d', logical(R.masks.use), R.masks.source, gone));

fprintf('\nPROBE_SEGMENTATION_CHECKBOX RESULT: %d passed, %d failed\n', pass, fail);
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

function t = get_text(c)
% A control's text, or its type when it has none
if isprop(c, 'Text'), t = char(c.Text); else, t = class(c); end
end
