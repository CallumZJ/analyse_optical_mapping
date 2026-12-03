function probe_new_zero_lower_limit
%% Probe: New zero takes the lower Y limit, keeps the chosen range and says so in History
% Collin Snitchler
% 03.12.2026
% Checks (headless, on a synthetic recording with an activation map set):
%   N1 Activation Map tab: the dialog comes up pre-filled with the lower Y
%      limit; OK on it subtracts that value, the limits become
%      [0, upper - lower] (map colours too) and History says
%      "New zero: <v> ms (lower Y limit)."; the record's zero moves
%   N2 Cancel changes nothing and adds no History line
%   N3 a typed value: both limits move by it (the lower one not below 0);
%      History "New zero: <v> ms."
%   N4 a map that is not an activation map (APD) is refused with
%      "New zero applies to activation maps only."; nothing changes
%   N5 a CV map made from the activation map stays current after New zero,
%      its activation cut moved by the same value; a stale one stays stale
%   N6 Conduction Velocity tab: its New zero does the same with its own
%      limits and writes History too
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
cleanup = onCleanup(@() rmdir(root, 's')); %#ok<NASGU>
stack = 1000 + 100 * rand(40, 30, 30); %#ok<NASGU>    % the app loads the variable 'stack'
rec = fullfile(root, 'synthetic_recording.mat');
save(rec, 'stack');
a = analyse_optical_mapping;
a_cleanup = onCleanup(@() delete(a)); %#ok<NASGU>
headless_push('uigetfile', rec);
headless_push('inputdlg', {'500'});
headless_push('uiconfirm', 'Continue');
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
m = repmat(linspace(10, 70, 30), 40, 1);
    function show(map, lo, hi)
        % An activation map on screen with the limits lo, hi
        a.processed_data.activation_map = map;
        rabbit_activation_zero.mark(a, 'df/dt');
        rabbit_activation_zero.set_type(a, 'Activation time');
        set(a.display.image_handle, 'CData', map);
        a.display.colourbar_handle = colorbar(a.display.image_handle.Parent);
        a.lowerylimit.Value = lo;
        a.upperylimit.Value = hi;
        caxis(a.display.image_handle.Parent, [lo hi]);
    end
    function t = last_history()
        t = a.history_field.Value{end};
    end
    function d = last_dialog()
        all_d = getappdata(groot, 'om_headless_dialogs');
        d = all_d(end);
    end
press = @() feval(a.newzeromap.ButtonPushedFcn, a.newzeromap, []);

%% N1
show(m, 12, 60);
headless_push('inputdlg', '<default>');
press();
dlg = last_dialog();
lim = [a.lowerylimit.Value, a.upperylimit.Value];
clim_now = a.display.image_handle.Parent.CLim;
r = rabbit_activation_zero.of(a);
check('N1 pre-filled with the lower Y limit; limits [0, upper - lower]; History', strcmp(dlg.kind, 'inputdlg') && ...
    strcmp(dlg.answer, '12') && max(abs(a.processed_data.activation_map(:) - (m(:) - 12))) < 1e-12 && ...
    isequal(lim, [0 48]) && max(abs(clim_now - [0 48])) < 1e-12 && ...
    strcmp(last_history(), 'New zero: 12 ms (lower Y limit).') && r.new_zero_ms == 12, ...
    sprintf('answer "%s", limits %s, CLim %s, History "%s"', dlg.answer, mat2str(lim), mat2str(clim_now), last_history()));

%% N2
show(m, 12, 60);
n_hist = numel(a.history_field.Value);
press();                                               % nothing queued: Cancel
check('N2 Cancel changes nothing', isequal(a.processed_data.activation_map, m) && ...
    isequal([a.lowerylimit.Value, a.upperylimit.Value], [12 60]) && numel(a.history_field.Value) == n_hist, ...
    sprintf('%d History lines added', numel(a.history_field.Value) - n_hist));

%% N3
show(m, 12, 60);
headless_push('inputdlg', {'5'});
press();
lim = [a.lowerylimit.Value, a.upperylimit.Value];
check('N3 a typed value moves both limits; History', max(abs(a.processed_data.activation_map(:) - (m(:) - 5))) < 1e-12 && ...
    isequal(lim, [7 55]) && strcmp(last_history(), 'New zero: 5 ms.'), ...
    sprintf('limits %s, History "%s"', mat2str(lim), last_history()));

%% N4
show(m, 12, 60);
rabbit_activation_zero.forget(a);
rabbit_activation_zero.set_type(a, 'APD');
n_hist = numel(a.history_field.Value);
headless_push('inputdlg', '<default>');
press();
dlg = last_dialog();
queue = getappdata(groot, 'om_headless_queue');
left = isfield(queue, 'inputdlg') && ~isempty(queue.inputdlg);
setappdata(groot, 'om_headless_queue', struct());
check('N4 an APD map is refused', isequal(a.processed_data.activation_map, m) && strcmp(dlg.kind, 'uialert') && ...
    strcmp(dlg.message, 'New zero applies to activation maps only.') && left && numel(a.history_field.Value) == n_hist, ...
    sprintf('last dialog %s "%s"', dlg.kind, dlg.message));

%% N5
show(m, 12, 60);
a.processed_data.CV_map = cat(3, ones(40, 30), ones(40, 30), 0.5 * ones(40, 30));
a.processed_data.CV_settings = struct('activation_sha256', rabbit_cv_map.map_hash(m), 'activation_cut_ms', 40);
current_before = rabbit_cv_map.current(a);
headless_push('inputdlg', '<default>');
press();
s = a.processed_data.CV_settings;
ok_current = current_before && rabbit_cv_map.current(a) && abs(s.activation_cut_ms - 28) < 1e-12;
show(m, 12, 60);
a.processed_data.CV_settings = struct('activation_sha256', rabbit_cv_map.map_hash(m + 1), 'activation_cut_ms', 40);
headless_push('inputdlg', '<default>');
press();
ok_stale = ~rabbit_cv_map.current(a) && a.processed_data.CV_settings.activation_cut_ms == 40;
check('N5 a current CV map stays current, its cut moved; a stale one stays stale', ok_current && ok_stale, ...
    sprintf('current before %d after %d, cut %g; stale case current %d', current_before, ...
    rabbit_cv_map.current(a), s.activation_cut_ms, ~ok_stale));
a.processed_data.CV_map = [];
a.processed_data = rmfield(a.processed_data, 'CV_settings');

%% N6
show(m, 0, 70);
a.lowerylimit_traces.Value = 8;
a.upperylimit_traces.Value = 50;
headless_push('inputdlg', '<default>');
feval(a.newzeromap_traces.ButtonPushedFcn, a.newzeromap_traces, []);
lim = [a.lowerylimit_traces.Value, a.upperylimit_traces.Value];
check('N6 Conduction Velocity tab: lower Y limit, limits [0, upper - lower], History', ...
    max(abs(a.processed_data.activation_map(:) - (m(:) - 8))) < 1e-12 && isequal(lim, [0 42]) && ...
    strcmp(last_history(), 'New zero: 8 ms (lower Y limit).'), ...
    sprintf('limits %s, History "%s"', mat2str(lim), last_history()));

fprintf('PROBE_NEW_ZERO_LOWER_LIMIT RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_new_zero_lower_limit %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_new_zero_lower_limit\n');
    error('%d check(s) failed.', fail);
end
end
