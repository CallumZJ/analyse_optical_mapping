function probe_segmentation_checkbox
%% Probe: the assisted area segmentation window's reconstruction checkbox
% Collin Snitchler
% 20.11.2026
% The user: keep the window as it was, with one checkbox for
% applying the same segmentation settings to the reconstruction images.
%   S1  no reconstruction preview or COLMAP mask button; the checkbox sits
%       in row 2, columns 7-9; no other control shares a cell with
%       Confirm polygon changes (the hidden-button regression)
%   S2  ticked, Confirm area records apply, threshold and smoothen
%   S3  the window opens again with the last choice; unticked is recorded
%   S4  ticked, a Run uses its own tissue masks (log Otsu) and records the
%       threshold, smoothen and outline, marked as not applied; unticked,
%       nothing is recorded and the recipe is unchanged
% Usage: matlab -batch "addpath('<repo>'); addpath('<repo>/tests/helpers'); probe_segmentation_checkbox"
pass = 0; fail = 0;
main = seg_main_double();
main.opticalmappingUIFigure = uifigure('Visible', 'off');
c1 = onCleanup(@() delete(main.opticalmappingUIFigure));
H = 40; W = 60;
st = zeros(H, W, 5);
st(10:30, 15:45, :) = 1;                                   % a bright "heart" on a dark background
main.processed_data = struct('image_stack', {{st}}, 'height', H, 'width', W, 'keep_area_poly', []);

s = segmentationAssist(main);
cb = s.ApplyToReconstructionCheckBox;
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
record('S1 window: checkbox in row 2, columns 7-9; no reconstruction buttons; Confirm polygon changes uncovered', ...
    isequal(cb.Layout.Row, 2) && isequal(cb.Layout.Column, [7 9]) && ~cb.Value && ~share && ...
    ~any(contains(txt, ["Preview on reconstruction", "COLMAP"])), strjoin(txt, ' | '));
cb.Value = true;
feval(s.ConfirmareaButton.ButtonPushedFcn, s.ConfirmareaButton, []);
rs = main.processed_data.reconstruction_segmentation;
record('S2 ticked: Confirm area records apply, threshold 0.83, smoothen 4', ...
    rs.apply && rs.threshold == 0.83 && rs.sigma_gauss == 4, jsonencode(rs));

s = segmentationAssist(main);
was = s.ApplyToReconstructionCheckBox.Value;
s.ApplyToReconstructionCheckBox.Value = false;
feval(s.ConfirmareaButton.ButtonPushedFcn, s.ConfirmareaButton, []);
record('S3 opens with the last choice; unticked is recorded', was && ~main.processed_data.reconstruction_segmentation.apply, '');

% S4: the run's masks and the segmentation record
recipe = struct('masks', struct('use', false, 'source', 'folder', 'gauss_sigma', 2, 'dilate_px', 8));
seg = struct('apply', true, 'threshold', 0.5, 'sigma_gauss', 1);
pd = struct('keep_area_poly_vertices', {{[1 1; 10 1; 10 10]}});
[r1, rec1] = rabbit_reconstruction_ui.segmentation_for_run(recipe, seg, pd);
[r0, rec0] = rabbit_reconstruction_ui.segmentation_for_run(recipe, [], pd);
record('S4 ticked: the run''s own log Otsu masks, the segmentation recorded and not applied; unticked: nothing', ...
    r1.masks.use && strcmp(r1.masks.source, 'log_otsu') && rec1.threshold == 0.5 && rec1.sigma_gauss == 1 && ...
    isequal(rec1.outline_vertices, pd.keep_area_poly_vertices) && ~rec1.applied_to_reconstruction_images && ...
    isequal(r0, recipe) && isempty(rec0), jsonencode(rec1));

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
