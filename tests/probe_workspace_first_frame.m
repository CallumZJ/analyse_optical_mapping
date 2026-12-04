function probe_workspace_first_frame
%% Probe: a workspace keeps the first frame as loaded (the projection check's OM image)
% Collin Snitchler
% 03.12.2026
% Checks (headless, synthetic recording whose heart is a bright disc; a
% keep area leaves NaN outside it in the stack, as Confirm area does):
%   W1 Save workspace, then Load workspace: first_processed_frame is the
%      frame from before saving, with no NaN
%   W2 a workspace saved without it (older workspaces): Load workspace
%      takes the first frame from the stack it holds, as before
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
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
[c, r] = meshgrid(1:60, 1:40);
disc = hypot(c - 30, r - 20) < 14;                       % the heart
stack = repmat(100 + 900 * double(disc), 1, 1, 12) + rand(40, 60, 12); %#ok<NASGU>
rec = fullfile(root, 'synthetic_recording.mat');
save(rec, 'stack');
a = analyse_optical_mapping;
close_a = onCleanup(@() delete(a)); %#ok<NASGU>
headless_push('uigetfile', rec);
headless_push('inputdlg', {'500'});
headless_push('uiconfirm', 'Continue');
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
f0 = double(a.first_processed_frame);
keep = double(c < 35); keep(keep == 0) = NaN;           % a keep area: NaN outside it
a.processed_data.image_stack{1} = a.processed_data.image_stack{1} .* keep;
a.SavetoEditField.Value = [root filesep];
feval(a.saveworkspace.MenuSelectedFcn, a.saveworkspace, []);
ws = dir(fullfile(root, '*_workspace_*.mat'));
assert(isscalar(ws), 'No workspace saved in %s.', root);
ws_path = fullfile(root, ws(1).name);

%% W1
headless_push('uigetfile', ws_path);
feval(a.loadworkspace.MenuSelectedFcn, a.loadworkspace, []);
f1 = double(a.first_processed_frame);
check('W1 Load workspace: the first frame from before saving, no NaN', isequal(f1, f0) && all(isfinite(f1(:))), ...
    sprintf('size %s, NaN %d, max difference %g', mat2str(size(f1)), nnz(~isfinite(f1)), ...
    max(abs(f1(:) - f0(:)))));

%% W2
old = load(ws_path);
old = rmfield(old, 'first_frame_int');
old_path = fullfile(root, 'older_workspace.mat');
save(old_path, '-struct', 'old', '-v7.3');
headless_push('uigetfile', old_path);
feval(a.loadworkspace.MenuSelectedFcn, a.loadworkspace, []);
f2 = double(a.first_processed_frame);
s1 = double(a.processed_data.image_stack{1}(:, :, 1));
check('W2 an older workspace: the first frame from its stack, as before', isequaln(f2, s1) && any(isnan(f2(:))), ...
    sprintf('equal to the stack''s first frame %d, NaN %d', isequaln(f2, s1), nnz(isnan(f2))));

fprintf('PROBE_WORKSPACE_FIRST_FRAME RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_workspace_first_frame %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_workspace_first_frame\n');
    error('%d check(s) failed.', fail);
end
end
