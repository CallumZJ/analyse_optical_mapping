function probe_apd_store
%% Probe: Generate map keeps the APD map beside the activation map
% Collin Snitchler
% 03.12.2026
% D50: an APD map (Type APD) must exist before a run, and a run projects
% the activation map and the APD map both. Generate map shows every type in
% activation_map, so the APD map is also kept as processed_data.apd_map
% (rabbit_apd_map), and the activation map it replaced as activation_kept.
% Checks (headless, synthetic recording: 16 x 16 pixels, 120 frames at
% 1000 fps, one AP per pixel, later column by column):
%   S1 Type Activation time, then Type APD (80 %): the APD is shown and
%      kept with its record (APD %, methods, size); the activation map is
%      kept with its zero record; a run would take that activation map
%   S2 Type Activation time again: the kept copy goes, the APD map stays;
%      a run takes the activation map shown and the APD map
%   S3 a map filter (mode) on the APD shown: the APD map kept follows;
%      Undo filtering puts the map back as an APD map, kept again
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
fps = 1000; n = 120;
[~, c] = ndgrid(1:16, 1:16);
up = 30 + 2 * (c - 1);
stack = zeros(16, 16, n);
for k = 1:n
    t = k - up;
    ap = min(max(t / 4, 0), 1) .* min(max((29 - t) / 10, 0), 1);
    stack(:, :, k) = 100 + 1000 * ap;
end
rec = fullfile(root, 'synthetic_apd.mat');
save(rec, 'stack');
a = analyse_optical_mapping;
app_cleanup = onCleanup(@() delete(a)); %#ok<NASGU>
headless_push('uigetfile', rec);
headless_push('inputdlg', {num2str(fps)});
headless_push('uiconfirm', 'Continue');
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
a.signalregiontype.Value = 'Rectangle';
headless_push('drawrectangle', [5 5 6 6]);
feval(a.signalregion.ButtonPushedFcn, a.signalregion, []);
a.localnormalise.Value = true;
feval(a.localnormalise.ValueChangedFcn, a.localnormalise, []);
a.mapmethod.Value = '1';   % df/dt
    function generate(type)
        a.maptype.Value = type;
        if ~isempty(a.maptype.ValueChangedFcn), feval(a.maptype.ValueChangedFcn, a.maptype, []); end
        headless_push('uiconfirm', 'Yes');
        feval(a.generatemap.ButtonPushedFcn, a.generatemap, []);
    end

%% S1
generate('1');
act = a.processed_data.activation_map;
generate('2');
pd = a.processed_data;
r = pd.apd_record;
[run_map, run_zero] = rabbit_apd_map.activation_of(a);
check('S1 APD shown and kept with its record; the activation map kept for a run', ...
    isequaln(pd.apd_map, pd.activation_map) && ~isequaln(pd.apd_map, act) && any(isfinite(pd.apd_map(:))) && ...
    r.apd_percent == a.apdpercentage.Value && r.apd_percent == 80 && strcmp(r.map_method, 'df/dt') && ...
    ~isempty(r.rmp_method) && strcmp(r.units, 'ms') && isequal(r.size, size(act)) && ...
    strcmp(rabbit_activation_zero.type_of(a), 'apd') && isequaln(pd.activation_kept.map, act) && ...
    isequaln(run_map, act) && ~isempty(run_zero) && strcmp(run_zero.method, 'df/dt'), ...
    sprintf('type %s, APD %g %%, %s/%s, median APD %.1f ms', rabbit_activation_zero.type_of(a), r.apd_percent, ...
    r.map_method, r.rmp_method, median(pd.apd_map(:), 'omitnan')));
apd = pd.apd_map;

%% S2
generate('1');
pd = a.processed_data;
run_map = rabbit_apd_map.activation_of(a);
[run_apd, run_rec, why] = rabbit_apd_map.apd_of(a, run_map);
check('S2 Activation time again: no kept copy; a run takes it and the APD map', ...
    ~isfield(pd, 'activation_kept') && isequaln(run_map, pd.activation_map) && isequaln(run_apd, apd) && ...
    isstruct(run_rec) && run_rec.apd_percent == 80 && isempty(why) && strcmp(rabbit_activation_zero.type_of(a), 'activation time'), ...
    sprintf('kept %d, why "%s"', isfield(pd, 'activation_kept'), why));

%% S3
generate('2');
a.spatialFilterType_maps.Value = '4';   % mode
feval(a.spatialfilter_maps.ButtonPushedFcn, a.spatialfilter_maps, []);
filtered = a.processed_data.activation_map;
follow = isequaln(a.processed_data.apd_map, filtered);
feval(a.undofiltering.ButtonPushedFcn, a.undofiltering, []);
back = isequaln(a.processed_data.activation_map, apd) && isequaln(a.processed_data.apd_map, apd) && ...
    strcmp(rabbit_activation_zero.type_of(a), 'apd');
check('S3 a filter on the APD: the APD map follows; Undo puts the APD back', follow && back, ...
    sprintf('follows %d, back %d', follow, back));

fprintf('PROBE_APD_STORE RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_apd_store %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_apd_store\n');
    error('%d check(s) failed.', fail);
end
end
