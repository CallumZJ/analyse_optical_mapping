function probe_resume_video_choice

%% Probe: Resume projects the OM video as chosen at Run
% Collin Snitchler
% 03.12.2026
% Checks (start_run on synthetic runs without images, and the app's
% reconstruction_resume_video_choice and reconstruction_video_choice):
%   V1 start_run records the answer as manifest pipeline.om_video
%      (map_and_video, map_only); the run keeps the eight driver steps
%   V2 without the answer no pipeline is recorded (as older runs)
%   V3 an unknown answer is refused and leaves no run folder
%   V4 Resume of a "Map and video" run: the OM frames shown now, no question
%   V5 Resume of a "Map only" run: no frames, no question
%   V6 Resume of a run without the answer: the Run question (title
%      Reconstruction resume); "Map and video" gives the frames, Cancel
%      cancels
%   V7 Resume of a "Map and video" run whose frames are not the map's size:
%      asked; Cancel cancels, "Map only" gives no frames
%   V8 Run's question is unchanged: "Map only" and no-frames notes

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
    function n = n_dialogs()
        n = numel(getappdata(groot, 'om_headless_dialogs'));
    end
    function d = last_dialog()
        all_d = getappdata(groot, 'om_headless_dialogs');
        d = all_d(end);
    end

root = tempname; mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's'));
stem = 'synthetic';
runs_dir = fullfile(root, [stem '.matom'], 'reconstruction', 'runs');
mkdir(runs_dir);
tab = rabbit_reconstruction_tab();
[ok, err] = tab.load_state(root, stem);
assert(ok, err);

%% V1-V3: the answer recorded at start
[ok_v, err_v] = tab.start_run('run_video', struct('om_video', 'map_and_video'));
[ok_m, err_m] = tab.start_run('run_map', struct('om_video', 'map_only'));
[ok_o, err_o] = tab.start_run('run_old', struct());
[ok_b, err_b] = tab.start_run('run_bad', struct('om_video', 'video'));
m_v = tab.read_manifest(fullfile(runs_dir, 'run_video'));
m_m = tab.read_manifest(fullfile(runs_dir, 'run_map'));
m_o = tab.read_manifest(fullfile(runs_dir, 'run_old'));
check('V1 start_run records pipeline.om_video', ok_v && ok_m && isfield(m_v, 'pipeline') && ...
    strcmp(m_v.pipeline.om_video, 'map_and_video') && isfield(m_m, 'pipeline') && ...
    strcmp(m_m.pipeline.om_video, 'map_only') && numel(tab.stage_order_for_run('run_video')) == 8, ...
    sprintf('%s | %s', err_v, err_m));
check('V2 without the answer: no pipeline', ok_o && ~isfield(m_o, 'pipeline'), err_o);
check('V3 unknown answer refused, no run folder', ~ok_b && contains(err_b, 'OM video') && ...
    exist(fullfile(runs_dir, 'run_bad'), 'dir') ~= 7, err_b);

%% The app with the runs' dataset, a map and OM frames of its size
app = analyse_optical_mapping;
close_app = onCleanup(@() delete(app));
app.bind_reconstruction_tab_for_test(tab);
app.recon.ReconstructionDatasetField.Value = fullfile(root, stem);
stack = rand(8, 10, 5);
app.processed_data.activation_map = rand(8, 10);
app.processed_data.image_stack = {stack};
app.display.normalisation = 1;
app.data.fps = 500;
first = 'image_undistorter';

%% V4
n0 = n_dialogs();
[f, fps, note, go] = app.recon.reconstruction_resume_video_choice('run_video', first);
check('V4 "Map and video" run: the frames, no question', go && isequal(f, stack) && fps == 500 && ...
    isempty(note) && n_dialogs() == n0, sprintf('go %d, %d frames, note "%s"', go, size(f, 3), note));

%% V5
n0 = n_dialogs();
[f, ~, note, go] = app.recon.reconstruction_resume_video_choice('run_map', first);
check('V5 "Map only" run: no frames, no question', go && isempty(f) && contains(note, '"Map only"') && ...
    n_dialogs() == n0, sprintf('go %d, note "%s"', go, note));

%% V6
headless_push('uiconfirm', 'Map and video');
n0 = n_dialogs();
[f, fps, ~, go] = app.recon.reconstruction_resume_video_choice('run_old', first);
d = last_dialog();
asked = n_dialogs() == n0 + 1 && strcmp(d.title, 'Reconstruction resume') && contains(d.message, 'Also project the OM video');
headless_push('uiconfirm', 'Cancel');
[f2, ~, ~, go2] = app.recon.reconstruction_resume_video_choice('run_old', first);
check('V6 run without the answer: asked; video gives frames, Cancel cancels', asked && go && ...
    isequal(f, stack) && fps == 500 && ~go2 && isempty(f2), sprintf('asked %d, go %d, go2 %d', asked, go, go2));

%% V7
app.processed_data.image_stack = {rand(4, 5, 5)};
headless_push('uiconfirm', 'Cancel');
n0 = n_dialogs();
[~, ~, ~, go] = app.recon.reconstruction_resume_video_choice('run_video', first);
d = last_dialog();
asked = n_dialogs() == n0 + 1 && contains(d.message, '"Map and video"') && contains(d.message, 'not the activation map''s size');
headless_push('uiconfirm', 'Map only');
[f2, ~, note2, go2] = app.recon.reconstruction_resume_video_choice('run_video', first);
check('V7 frames not the map''s size: asked; Cancel cancels, Map only gives none', asked && ~go && ...
    go2 && isempty(f2) && contains(note2, 'not the activation map''s size'), sprintf('asked %d, go %d, go2 %d, "%s"', ...
    asked, go, go2, note2));

%% V8
app.processed_data.image_stack = {stack};
headless_push('uiconfirm', 'Map only');
[f, ~, note, go] = app.recon.reconstruction_video_choice('Reconstruction run');
app.processed_data.image_stack = {[]};
[f2, ~, note2, go2] = app.recon.reconstruction_video_choice('Reconstruction run');
check('V8 Run''s question unchanged', go && isempty(f) && strcmp(note, '"Map only" was chosen when the run started.') && ...
    go2 && isempty(f2) && strcmp(note2, 'no OM frames were loaded when the run started.'), ...
    sprintf('"%s" | "%s"', note, note2));

fprintf('PROBE_RESUME_VIDEO_CHOICE RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_resume_video_choice %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_resume_video_choice\n');
    error('%d check(s) failed.', fail);
end
end
