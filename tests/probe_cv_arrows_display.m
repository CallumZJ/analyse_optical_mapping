function probe_cv_arrows_display
%% Probe: CV arrows on the CV map as before, over other maps only by choice; limits stay on the CV map; Show CV map; Save image as the screen
% Collin Snitchler
% 02.12.2026
% The owner: after New zero the CV arrows stayed over the activation map;
% Save image drew arrows very different from the screen; "the only way the
% CV arrows should be overlaid onto the activation map is if the user
% chooses to do so, and the user should be able to go back to the original
% CV map if desired. Setting the limit shouldn't change it to the
% activation map." On a short synthetic recording with a CV map (Bayly):
%   A1  the CV map is drawn with its arrows (Show CV arrows ticked), every
%       10th pixel as rabbit_cv_map.arrows gives them for the CV map's own
%       range, scale 0, magenta; "CV arrows on the activation map"
%       unticked; Show CV map enabled; colour bar CV (m/s)
%   A2  the CV tab's colour limits: the image is still the CV speed, with
%       the new colour range, and the arrows are unchanged
%   A3  the CV tab's New zero is disabled on the CV map and leaves the CV
%       map and the activation times as they are; the Activation Map tab's
%       New zero changes the activation times and keeps the CV map on screen
%   A4  isolines (Activation Map tab) over the CV map keep the CV map;
%       turned off, the tab shows the activation map: no arrows over it
%       unless "CV arrows on the activation map" is ticked; ticked, they are
%       over it and named in the colour bar; unticked, gone
%   A5  Show CV map after the activation map: the CV speed again, with the
%       colour limits set in A2 and its arrows; the isolines off
%   A7  Show activation map from the CV map: the activation map as it is
%       now (after New zero), with the Activation Map tab's limits, no
%       arrows unless "CV arrows on the activation map" is ticked; Show CV
%       map brings the CV map back with its limits and arrows
%   A6  Save image draws the arrows exactly as on screen (X, Y, U, V, scale
%       0): on the CV map, over the activation map when ticked (also after
%       Show activation map); none when none are shown
% Usage: OM_APP_HEADLESS=1, MATLAB_PREFDIR set to a throw-away folder:
%   matlab -noFigureWindows -batch "addpath('<repo>/tests'); probe_cv_arrows_display"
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

H = 40; W = 60;
stack = 1000 + 100 * rand(H, W, 30);
rec = fullfile(root, 'synthetic_recording.mat');
save(rec, 'stack');
a = analyse_optical_mapping;
app_cleanup = onCleanup(@() delete(a)); %#ok<NASGU>
headless_push('uigetfile', rec);
headless_push('inputdlg', {'204.0136'});
headless_push('uiconfirm', 'Continue');
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
a.processed_data.scale = 258;
a.CV_method.Value = 'Bayly Method';
out = fullfile(root, 'out');
mkdir(out);
a.SavetoEditField.Value = [out filesep];
a.IncludequiversButton.Value = true;
[cc, rr] = meshgrid(1:W, 1:H);
rng(3, 'twister');
act = 50 + (0.6 * cc + 0.3 * rr) * 0.258 / 0.6 + 0.2 * randn(H, W);   % about 0.6 m/s
g = a.GridLayout22;
show_box = findall(g, 'Tag', 'CvShowArrowsCheckBox');
over_box = findall(g, 'Tag', 'CvArrowsOnMapsCheckBox');
map_btn = findall(g, 'Tag', 'CvShowMapButton');
act_btn = findall(g, 'Tag', 'CvShowActivationButton');
    function tick(box, on)
        box.Value = on;
        feval(box.ValueChangedFcn, box, struct('Value', on));
    end
    function q = arrows_now()
        q = [];
        if isfield(a.display, 'quiver_handle') && ~isempty(a.display.quiver_handle) && all(isgraphics(a.display.quiver_handle))
            q = a.display.quiver_handle;
        end
    end
    function d = arrow_data(q)
        d = [];
        if ~isempty(q), d = struct('X', q.XData, 'Y', q.YData, 'U', q.UData, 'V', q.VData, 'AutoScale', q.AutoScale); end
    end
    function d = saved_arrows()
        setappdata(groot, 'probe_saved_quivers', {});
        feval(a.saveimage.ButtonPushedFcn, a.saveimage, []);
        k = getappdata(groot, 'probe_saved_quivers');
        d = 'nothing saved';
        if ~isempty(k), d = k{end}; end
    end
bar_of = @() reshape(cellstr(a.display.colourbar_handle.Label.String), 1, []);
on_cv = @() isequaln(a.display.image_handle.CData, a.processed_data.CV_map(:, :, 3));
old_delete = get(groot, 'DefaultFigureDeleteFcn');
set(groot, 'DefaultFigureDeleteFcn', @(f, ~) keep_quivers(f));
restore_delete = onCleanup(@() set(groot, 'DefaultFigureDeleteFcn', old_delete)); %#ok<NASGU>

%% A1: the CV map with its arrows
a.processed_data.activation_map = act;
a.display.image_handle.Parent.CLim = [0, max(act(:))];
headless_push('uiconfirm', 'Yes');
feval(a.CV_map.ButtonPushedFcn, a.CV_map, []);
cv = a.processed_data.CV_map;
[rows, cols] = meshgrid(1:10:H, 1:10:W);
rows = rows(:); cols = cols(:);
[u, v] = rabbit_cv_map.arrows(cv, rows, cols, 10, rabbit_cv_map.display_range(cv));
q = arrows_now();
a1 = isscalar(show_box) && show_box.Value && isscalar(over_box) && ~over_box.Value && isscalar(map_btn) && ...
    strcmp(map_btn.Enable, 'on') && on_cv() && isscalar(q) && isequal(q.XData(:), cols) && isequal(q.YData(:), rows) && ...
    isequaln(q.UData(:), u) && isequaln(q.VData(:), v) && strcmp(q.AutoScale, 'off') && isequal(q.Color, [1 0 1]) && ...
    isequal(bar_of(), {'CV (m/s)'});
record('A1 the CV map with its arrows (Show CV arrows ticked), over-map box unticked, Show CV map enabled', a1, ...
    sprintf('arrows %d, bar "%s"', ~isempty(q), strjoin(bar_of(), ' / ')));
saved_cv = saved_arrows();
before = arrow_data(arrows_now());

%% A2: the CV tab's colour limits
a.lowerylimit_traces.Value = 0.3;
a.upperylimit_traces.Value = 0.8;
feval(a.upperylimit_traces.ValueChangedFcn, a.upperylimit_traces, []);
a2 = on_cv() && isequal(a.display.image_handle.Parent.CLim, [0.3 0.8]) && isequaln(arrow_data(arrows_now()), before) && ...
    isequal(bar_of(), {'CV (m/s)'});
record('A2 CV tab limits: still the CV speed, the new colour range, the arrows unchanged', a2, ...
    sprintf('CV shown %d, CLim %s', on_cv(), mat2str(a.display.image_handle.Parent.CLim)));

%% A3: New zero on both tabs with the CV map shown
act_before = a.processed_data.activation_map;
dis = strcmp(a.newzeromap_traces.Enable, 'off');
feval(a.newzeromap_traces.ButtonPushedFcn, a.newzeromap_traces, []);   % disabled; pressed anyway
cv_tab_same = on_cv() && isequaln(a.processed_data.activation_map, act_before);
headless_push('inputdlg', {'5'});
feval(a.newzeromap.ButtonPushedFcn, a.newzeromap, []);
act_tab = on_cv() && max(abs(a.processed_data.activation_map(:) - (act_before(:) - 5))) < 1e-12 && ...
    isequaln(arrow_data(arrows_now()), before) && isequal(a.display.image_handle.Parent.CLim, [0.3 0.8]);
record('A3 New zero: the CV tab''s disabled on the CV map, nothing changed; the Activation Map tab''s shifts the times, the CV map stays', ...
    dis && cv_tab_same && act_tab, sprintf('disabled %d, CV tab unchanged %d, activation tab: CV kept and times shifted %d', ...
    dis, cv_tab_same, act_tab));

%% A4: the activation map: arrows over it only when ticked
a.mapisolines.Value = true;
feval(a.mapisolines.ValueChangedFcn, a.mapisolines, []);
iso_cv = on_cv() && isequaln(arrow_data(arrows_now()), before) && isequal(bar_of(), {'CV (m/s)'});
a.mapisolines.Value = false;
feval(a.mapisolines.ValueChangedFcn, a.mapisolines, []);   % the Activation Map tab shows its map
off_map = iso_cv && ~on_cv() && isempty(arrows_now()) && isequal(bar_of(), {'Activation time (ms)'}) && ...
    strcmp(a.newzeromap_traces.Enable, 'on');
saved_none_act = saved_arrows();
tick(over_box, true);
over_q = arrows_now();
over_bar = bar_of();
saved_over = saved_arrows();
over_now = arrow_data(over_q);
tick(over_box, false);
gone = isempty(arrows_now()) && isequal(bar_of(), {'Activation time (ms)'});
a4 = off_map && ~isempty(over_q) && isequal(over_bar, {'Activation time (ms)', ...
    'magenta arrows: conduction velocity direction (CV map)'}) && gone;
record('A4 the activation map: no arrows unless "CV arrows on the activation map" is ticked; ticked, named; unticked, gone', ...
    a4, sprintf('none at first %d, ticked %d (bar "%s"), unticked none %d', off_map, ~isempty(over_q), ...
    strjoin(over_bar, ' / '), gone));

%% A5: Show CV map
feval(map_btn.ButtonPushedFcn, map_btn, []);
a5 = on_cv() && isequal(a.display.image_handle.Parent.CLim, [0.3 0.8]) && isequaln(arrow_data(arrows_now()), before) && ...
    ~a.mapisolines.Value && isequal(bar_of(), {'CV (m/s)'});
record('A5 Show CV map: the CV speed again, its colour limits and arrows; the isolines off', a5, ...
    sprintf('CV shown %d, CLim %s, isolines %d', on_cv(), mat2str(a.display.image_handle.Parent.CLim), a.mapisolines.Value));

%% A7: Show activation map, then Show CV map
a.lowerylimit.Value = 52;
a.upperylimit.Value = 70;
feval(a.upperylimit.ValueChangedFcn, a.upperylimit, []);   % the Activation Map tab's limits, typed on the CV map
kept_cv = on_cv();
enabled = isscalar(act_btn) && strcmp(act_btn.Enable, 'on');
feval(act_btn.ButtonPushedFcn, act_btn, []);
act_shown = isequaln(a.display.image_handle.CData, a.processed_data.activation_map) && ...
    isequal(a.display.image_handle.Parent.CLim, [52 70]) && isempty(arrows_now()) && ...
    isequal(bar_of(), {'Activation time (ms)'});
saved_act_none = saved_arrows();
tick(over_box, true);
act_over = arrow_data(arrows_now());
saved_act_over = saved_arrows();
tick(over_box, false);
feval(map_btn.ButtonPushedFcn, map_btn, []);
back_cv = on_cv() && isequal(a.display.image_handle.Parent.CLim, [0.3 0.8]) && isequaln(arrow_data(arrows_now()), before);
record('A7 Show activation map: the activation map, its tab''s limits, arrows only when ticked; Show CV map back', ...
    kept_cv && enabled && act_shown && ~isempty(act_over) && back_cv, sprintf(['CV kept on typing %d, enabled %d, ' ...
    'activation map shown %d (CLim %s), arrows when ticked %d, CV map back %d'], kept_cv, enabled, act_shown, ...
    mat2str(a.display.image_handle.Parent.CLim), ~isempty(act_over), back_cv));

%% A6: Save image as the screen
tick(show_box, false);
none_cv = isempty(arrows_now()) && on_cv();
saved_none_cv = saved_arrows();
tick(show_box, true);
a6 = isstruct(saved_cv) && isequaln(saved_cv, before) && isstruct(saved_over) && ...
    isequaln(saved_over, over_now) && isempty(saved_none_act) && none_cv && isempty(saved_none_cv) && ...
    isempty(saved_act_none) && isstruct(saved_act_over) && isequaln(saved_act_over, act_over);
record('A6 Save image: the screen''s arrows (CV map; over the activation map when ticked); none when none are shown', a6, ...
    [sprintf('CV map %d, over the activation map %d, none on the activation map %d, none on the CV map %d', ...
    isstruct(saved_cv) && isequaln(saved_cv, before), isstruct(saved_over) && isequaln(saved_over, over_now), ...
    isempty(saved_none_act), isempty(saved_none_cv)), sprintf('; after Show activation map: none %d, over it %d', ...
    isempty(saved_act_none), isstruct(saved_act_over) && isequaln(saved_act_over, act_over))]);

fprintf('\nPROBE_CV_ARROWS_DISPLAY RESULT: %d passed, %d failed\n', pass, fail);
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

function keep_quivers(f)
% A figure being deleted (Save image's hidden one): its arrows, kept for the probe
q = findobj(f, 'Type', 'quiver');
k = getappdata(groot, 'probe_saved_quivers');
if isempty(q)
    k{end + 1} = [];
elseif isscalar(q)
    k{end + 1} = struct('X', q.XData, 'Y', q.YData, 'U', q.UData, 'V', q.VData, 'AutoScale', q.AutoScale);
else
    k{end + 1} = 'more than one quiver';
end
setappdata(groot, 'probe_saved_quivers', k);
end
