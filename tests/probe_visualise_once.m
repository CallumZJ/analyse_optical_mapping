function probe_visualise_once

%% Probe: Visualise opens one viewer per run
% Collin Snitchler
% 03.12.2026
% Checks (the Visualise callback on two synthetic runs of one dataset):
%   V1 two Visualise calls leave exactly one viewer of the run, tagged
%      ReconstructionViewer_<run>; the second says the run is already open
%   V2 a call made while the first is still opening the viewer (from the
%      viewer figure's CreateFcn) opens nothing, and the button is off then
%   V3 the button follows the gate again afterwards
%   V4 the automatic visualise brings the open viewer forward
%   V5 after a file changes (e.g. a new projection) the open viewer is no
%      longer reused
%   V6 a different run opens its own viewer; the first stays open
% The real mouse double-click is not covered here.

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
cleanup = onCleanup(@() cleanup_case(root));
id_a = '20261203T100000_once0001';
id_b = '20261203T110000_once0002';
dir_a = make_run(root, id_a);
dir_b = make_run(fullfile(root, 'other'), id_b);

a = analyse_optical_mapping;
close_app = onCleanup(@() delete(a));
a.recon.test_manifest_pick = fullfile(dir_a, 'manifest.json');
a.recon.OpenReconstructionManifestMenuSelected();
drawnow;
% Start from no viewer: the open may have shown run A automatically
delete(viewers(id_a));
select_run(a, id_a);

% V1: two calls, one viewer
a.recon.ReconstructionVisualiseButtonPushed();
drawnow;
a.recon.ReconstructionVisualiseButtonPushed();
drawnow;
n1 = numel(viewers(id_a));
st1 = strjoin(cellstr(a.recon.VisualiseStatusText.Value), ' ');
check('V1 two calls leave one viewer', n1 == 1 && strcmp(st1, sprintf('Run %s is already open.', id_a)), ...
    sprintf('viewers=%d status=%s', n1, st1));

% V2: a call from inside the first, while its viewer is being built
delete(viewers(id_a));
nested_done = false;
nested_enable = '';
set(groot, 'DefaultFigureCreateFcn', @nested_click);
restore_default = onCleanup(@() set(groot, 'DefaultFigureCreateFcn', ''));
a.recon.ReconstructionVisualiseButtonPushed();
set(groot, 'DefaultFigureCreateFcn', '');
drawnow;
n2 = numel(viewers(id_a));
check('V2 a re-entrant call opens nothing', nested_done && n2 == 1 && strcmp(nested_enable, 'off'), ...
    sprintf('nested=%d viewers=%d enable_during=%s', nested_done, n2, nested_enable));

% V3: the button follows the gate again
en3 = char(a.recon.ReconstructionVisualiseButton.Enable);
check('V3 the button is on again afterwards', strcmp(en3, 'on'), sprintf('enable=%s', en3));

% V4: the automatic visualise reuses the open viewer
info = a.recon.last_open_info;
before = viewers(id_a);
a.recon.reconstruction_auto_visualise(info);
drawnow;
after = viewers(id_a);
st4 = strjoin(cellstr(a.recon.VisualiseStatusText.Value), ' ');
check('V4 automatic visualise reuses the open viewer', isscalar(after) && isequal(after, before) && ...
    contains(st4, 'visualised in figure'), sprintf('viewers=%d status=%s', numel(after), st4));

% V5: a changed file no longer matches the open viewer (checked at the
% lookup: Visualise itself refuses a file changed after the run recorded it)
a.recon.ReconstructionVisualiseButtonPushed();   % run A is already open: fills the path fields
vis = struct('fused_ply', a.recon.VisualiseFusedField.Value, ...
    'rebuilt_ply', a.recon.VisualiseRebuiltField.Value, ...
    'projected_ply', a.recon.VisualiseProjectedField.Value);
sig_before = a.recon.reconstruction_viewer_signature(vis);
found_before = a.recon.reconstruction_find_viewer(id_a, sig_before);
pause(1.1);   % a later file time than the open viewer's
write_text_utf8(fullfile(dir_a, 'outputs', 'reprojection', 'activation_projected.ply'), ...
    mesh_with_scalar_ply([20 0 0; 21 0 0; 20 1 0], [1 2 3], [12; 13; 14]));
sig_after = a.recon.reconstruction_viewer_signature(vis);
found_after = a.recon.reconstruction_find_viewer(id_a, sig_after);
check('V5 a changed file does not match the open viewer', isscalar(found_before) && isempty(found_after), ...
    sprintf('before=%d after=%d', numel(found_before), numel(found_after)));

% V6: a different run (opened from its own manifest) opens its own viewer
a.recon.test_manifest_pick = fullfile(dir_b, 'manifest.json');
a.recon.OpenReconstructionManifestMenuSelected();
drawnow;
delete(viewers(id_b));
select_run(a, id_b);
a.recon.ReconstructionVisualiseButtonPushed();
drawnow;
nb = numel(viewers(id_b));
na = numel(viewers(id_a));
check('V6 a different run opens its own viewer', nb == 1 && na == 1, sprintf('A=%d B=%d', na, nb));

if fail > 0
    error('probe_visualise_once:failed', '%d check(s) failed', fail);
end
fprintf('PROBE_OK probe_visualise_once %d/0\n', pass);

    function nested_click(~, ~)
        % One-shot: the first figure the click builds calls Visualise again
        if nested_done, return; end
        nested_done = true;
        nested_enable = char(a.recon.ReconstructionVisualiseButton.Enable);
        a.recon.ReconstructionVisualiseButtonPushed();
    end
end

function figs = viewers(run_id)
figs = findall(groot, 'Type', 'figure', 'Tag', ['ReconstructionViewer_' run_id]);
end

function select_run(a, run_id)
idx = find(contains(string(a.recon.ReconstructionRunList.Items), run_id), 1, 'first');
assert(~isempty(idx), 'run %s is not listed', run_id);
a.recon.ReconstructionRunList.Value = a.recon.ReconstructionRunList.Items{idx};
a.recon.reconstruction_update_enablement();
assert(strcmp(a.recon.ReconstructionVisualiseButton.Enable, 'on'), 'Visualise is off for run %s', run_id);
end

function run_dir = make_run(root, run_id)
% A finished-geometry run: point cloud, mesh and projected activation
run_dir = fullfile(root, 'once.matom', 'reconstruction', 'runs', run_id);
out = fullfile(run_dir, 'outputs');
mkdir(fullfile(out, 'reprojection'));
write_text_utf8(fullfile(out, 'fused-geometric.ply'), sprintf(['ply\nformat ascii 1.0\nelement vertex 3\n' ...
    'property float x\nproperty float y\nproperty float z\n' ...
    'element face 0\nproperty list uchar int vertex_indices\nend_header\n' ...
    '0 0 0\n1 0 0\n0 1 0\n']));
write_text_utf8(fullfile(out, 'alignment-rebuilt-mesh.ply'), sprintf(['ply\nformat ascii 1.0\nelement vertex 3\n' ...
    'property float x\nproperty float y\nproperty float z\n' ...
    'element face 1\nproperty list uchar int vertex_indices\nend_header\n' ...
    '10 0 0\n11 0 0\n10 1 0\n3 0 1 2\n']));
write_text_utf8(fullfile(out, 'reprojection', 'activation_projected.ply'), ...
    mesh_with_scalar_ply([20 0 0; 21 0 0; 20 1 0], [1 2 3], [1; 2; 3]));
m = struct();
m.manifest_schema = 'cd2.reconstruction.manifest.v1';
m.run_id = run_id;
m.state_schema_version = 1;
m.recipe_version = 1;
m.tool_versions = struct();
m.tool_provenance = [];
m.dataset = struct('role', 'reconstruction', 'path', root);
m.inputs = struct('files', []);
m.fov_mapping = struct();
m.image_discovery = struct();
m.stages = struct('name', 'stereo_fusion', 'status', 'PASSED');
m.deviations = [];
m.resource_checks = [];
m.touchups = [];
m.intensity_filters = [];
m.area_removals = [];
m.smoothings = [];
m.citations = [];
m.result = struct('status', 'FAILED');
write_text_utf8(fullfile(run_dir, 'manifest.json'), jsonencode(m, 'PrettyPrint', true));
end

function txt = mesh_with_scalar_ply(pts, faces, scalars)
body = '';
for k = 1:size(pts, 1)
    body = [body sprintf('%.6g %.6g %.6g %.6g\n', pts(k, :), scalars(k))]; %#ok<AGROW>
end
for k = 1:size(faces, 1)
    body = [body sprintf('3 %d %d %d\n', faces(k, :) - 1)]; %#ok<AGROW>
end
txt = sprintf(['ply\nformat ascii 1.0\nelement vertex %d\n' ...
    'property float x\nproperty float y\nproperty float z\nproperty float activation\n' ...
    'element face %d\nproperty list uchar int vertex_indices\nend_header\n%s'], ...
    size(pts, 1), size(faces, 1), body);
end

function write_text_utf8(path, text)
fid = fopen(path, 'wb');
assert(fid >= 0, 'Could not write %s', path);
closer = onCleanup(@() fclose(fid));
fwrite(fid, unicode2native(text, 'UTF-8'), 'uint8');
end

function cleanup_case(root)
set(groot, 'DefaultFigureCreateFcn', '');
try close all force; catch, end
if exist(root, 'dir'), rmdir(root, 's'); end
end
