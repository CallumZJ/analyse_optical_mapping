function probe_viewer_fps

%% Probe: the OM video plays at the typed speed, timed by the clock
% Collin Snitchler
% 03.12.2026
% Checks (the Visualise window on a synthetic run whose video has 400
% frames recorded at 1000 fps):
%   V1 the frame from the clock (viewer_frame_at): f0 + floor(elapsed * fps),
%      on from the first frame with Loop, else the last frame and ended
%   V2 the speed bounds: 1 to the recording's rate, or 1000 fps when it is
%      not known; the timer ticks once a frame, at most 60 times a second
%   V3 opened at 80 fps: the speed field and the stored speed are 80, the
%      caption says "playing at 80 fps"; 5000 typed becomes 1000 (the
%      recording's rate), 80 typed back is 80 again
%   V4 about 1 s of play at 80 fps moves about 80 frames (50 to 110)
%   V5 Loop off: playing past the last frame stops on it and the button
%      says Play; Loop on: it goes on from the first frame
%   V6 a frame chosen on the slider while playing: playing goes on from it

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

% V1 the frame from the clock, given elapsed times
f = @(f0, e, fps, n, loop) rabbit_reconstruction_tab.viewer_frame_at(f0, e, fps, n, loop);
[i1, e1] = f(1, 0, 80, 400, true);
[i2, e2] = f(1, 1.0, 80, 400, true);
i3 = f(1, 0.02, 80, 400, true);                         % 1.6 frames: one step
i4 = f(10, 0.5, 8, 400, false);                         % 4 frames
[i5, e5] = f(390, 0.25, 80, 400, true);                 % 410: on from frame 1
[i6, e6] = f(390, 0.25, 80, 400, false);                % past the end: stops
[i7, e7] = f(400, 0, 80, 400, false);                   % on the last frame, not past it
i8 = f(1, 2.5, 1000, 400, true);                        % 2501: wraps more than once
check('V1 frame from the clock', i1 == 1 && ~e1 && i2 == 81 && ~e2 && i3 == 2 && i4 == 14 && ...
    i5 == 10 && ~e5 && i6 == 400 && e6 && i7 == 400 && ~e7 && i8 == 101, ...
    sprintf('%d %d %d %d %d %d %d %d', i1, i2, i3, i4, i5, i6, i7, i8));

% V2 bounds and timer period
cap = @(r) rabbit_reconstruction_tab.viewer_fps_cap(r);
tick = @(fps) rabbit_reconstruction_tab.viewer_tick_s(fps);
check('V2 speed bounds and timer period', cap(1000) == 1000 && cap(2500) == 2500 && cap([]) == 1000 && ...
    cap(NaN) == 1000 && cap(0.4) == 1 && cap(499.6) == 500 && tick(8) == 0.125 && tick(80) == 0.017 && ...
    tick(1000) == 0.017 && tick(1) == 1, sprintf('cap %g %g %g, tick %g %g', cap(1000), cap([]), ...
    cap(0.4), tick(8), tick(80)));

% A synthetic run: mesh, activation map and OM video (400 frames at 1000 fps)
root = tempname; mkdir(root);
cleanup = onCleanup(@() cleanup_case(root));
run_id = '20261203T120000_f05ae101';
run_dir = fullfile(root, 'test.matom', 'reconstruction', 'runs', run_id);
out_dir = fullfile(run_dir, 'outputs');
reproj_dir = fullfile(out_dir, 'reprojection');
mkdir(reproj_dir);
pts = [10 0 0; 11 0 0; 10 1 0];
rebuilt_path = fullfile(out_dir, 'alignment-rebuilt-mesh.ply');
projected_path = fullfile(reproj_dir, 'activation_projected.ply');
fused_path = fullfile(out_dir, 'fused-geometric.ply');
write_text_utf8(fused_path, ply_text(pts, zeros(0, 3), []));
write_text_utf8(rebuilt_path, ply_text(pts, [1 2 3], []));
write_text_utf8(projected_path, ply_text(pts, [1 2 3], [10; 20; 30]));
n = 400;
fps = 1000;
vertices = pts;
faces = [1 2 3];
vertex_series = single(repmat(sin((1:n) / 20), 3, 1));
face_series = single(sin((1:n) / 20));
assigned = true;
time_s = (0:n - 1) / 1000;
method = 'synthetic';
save(fullfile(reproj_dir, 'om_video_projected.mat'), 'face_series', 'vertex_series', 'faces', ...
    'vertices', 'assigned', 'fps', 'time_s', 'method');

tab = rabbit_reconstruction_tab();
tab.load_state(root, 'test');
v1 = struct('manifest_schema', 'cd2.reconstruction.manifest.v1', 'run_id', run_id, ...
    'state_schema_version', 1, 'recipe_version', 1, 'tool_versions', struct(), 'tool_provenance', [], ...
    'dataset', struct('role', 'reconstruction', 'path', root), 'inputs', struct('files', []), ...
    'fov_mapping', struct(), 'image_discovery', struct(), 'stages', struct('name', {}, 'status', {}), ...
    'deviations', [], 'resource_checks', [], 'touchups', [], 'intensity_filters', [], ...
    'area_removals', [], 'smoothings', [], 'citations', [], 'result', struct('status', 'RUNNING'));
v1_path = fullfile(run_dir, 'manifest.json');
write_text_utf8(v1_path, jsonencode(v1, 'PrettyPrint', true));
tab.convert_v1_to_v2(v1_path, run_dir);
tab.load_state(root, 'test');
vis = struct('run_id', run_id, 'run_dir', run_dir, 'fused_ply', fused_path, 'rebuilt_ply', rebuilt_path, ...
    'projected_ply', projected_path, 'camera_state', [], 'camera_origin_sha256', '', ...
    'camera_origin_revision', '', 'projected_output', [], 'active_manifest', v1, 'video_fps', 80);
[ok, err, fig] = tab.visualise_artifacts(vis);
assert(ok, ['visualise_artifacts failed: ' err]);
video = getappdata(fig, 'reconstruction_video');
assert(isstruct(video) && isfield(video, 'controls'), 'The video panel was not drawn.');
c = video.controls;
tmr = getappdata(fig, 'reconstruction_video_timer');

% V3 the speed: opened at 80, then typed
s_open = get(c.fps, 'String');
cap_open = caption_has(fig, 'playing at 80 fps');
period_open = tmr.Period;
type_fps(c.fps, '5000');
s_hi = get(c.fps, 'String');
v_hi = getappdata(fig, 'reconstruction_video');
type_fps(c.fps, '80');
v80 = getappdata(fig, 'reconstruction_video');
check('V3 80 fps kept; 5000 bounded to the recording''s 1000', strcmp(s_open, '80') && video.fps == 80 && ...
    cap_open && period_open == 0.017 && strcmp(s_hi, '1000') && v_hi.fps == 1000 && v80.fps == 80 && ...
    strcmp(get(c.fps, 'String'), '80') && caption_has(fig, 'playing at 80 fps') && ...
    contains(get(c.fps, 'TooltipString'), '1 to 1000'), ...
    sprintf('open %s (stored %g, caption %d, period %g), 5000 -> %s, back %g', s_open, video.fps, ...
    cap_open, period_open, s_hi, v80.fps));

% V4 about 1 s of play at 80 fps
tab.viewer_show_frame(fig, 1);
t0 = tic;
tab.viewer_toggle_play(fig);
playing = strcmp(get(c.play, 'String'), 'Pause') && strcmp(tmr.Running, 'on');
pause(1.0);
tab.viewer_toggle_play(fig);
el = toc(t0);
v = getappdata(fig, 'reconstruction_video');
moved = v.frame - 1;
check('V4 about 80 frames in about 1 s', playing && moved >= 50 && moved <= 110 && ...
    strcmp(tmr.Running, 'off') && strcmp(get(c.play, 'String'), 'Play'), ...
    sprintf('%d frames in %.2f s (playing %d)', moved, el, playing));

% V5 the end: stop with Loop off, on from frame 1 with Loop on
set(c.loop, 'Value', 0);
seek(c.slider, 390);
tab.viewer_toggle_play(fig);
pause(0.5);                                                % 390 + 40 > 400
v = getappdata(fig, 'reconstruction_video');
stopped = v.frame == 400 && strcmp(tmr.Running, 'off') && strcmp(get(c.play, 'String'), 'Play');
set(c.loop, 'Value', 1);
seek(c.slider, 390);
tab.viewer_toggle_play(fig);
pause(0.5);
v = getappdata(fig, 'reconstruction_video');
looped = v.frame < 390 && strcmp(tmr.Running, 'on');
tab.viewer_toggle_play(fig);
check('V5 stops on the last frame; Loop goes on from the first', stopped && looped, ...
    sprintf('stopped %d, looped %d (frame %d)', stopped, looped, v.frame));

% V6 the slider while playing: on from the frame chosen
tab.viewer_show_frame(fig, 1);
tab.viewer_toggle_play(fig);
pause(0.5);
seek(c.slider, 200);
pause(0.25);                                               % about 20 frames on
v = getappdata(fig, 'reconstruction_video');
tab.viewer_toggle_play(fig);
check('V6 playing goes on from the slider''s frame', v.frame >= 205 && v.frame <= 240, ...
    sprintf('frame %d', v.frame));

close(fig);
fprintf('PROBE_VIEWER_FPS RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_viewer_fps %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_viewer_fps\n');
    error('%d check(s) failed.', fail);
end
end

function type_fps(h, txt)
% Type a speed into the field, as the user does
set(h, 'String', txt);
cb = get(h, 'Callback');
cb(h, []);
end

function seek(h, i)
% Choose a frame on the slider, as the user does
set(h, 'Value', i);
cb = get(h, 'Callback');
cb(h, []);
end

function ok = caption_has(fig, txt)
% Any text in the window (captions, labels, controls) containing txt
ok = false;
for h = findall(fig, '-property', 'String')'
    s = get(h, 'String');
    if iscell(s), s = strjoin(cellfun(@char, s(:)', 'UniformOutput', false), ' '); end
    if contains(char(s(:)'), txt), ok = true; return; end
end
end

function txt = ply_text(pts, faces, scalars)
% An ASCII PLY: points, faces and an optional activation per vertex
prop = '';
if ~isempty(scalars), prop = 'property float activation\n'; end
txt = sprintf(['ply\nformat ascii 1.0\nelement vertex %d\nproperty float x\nproperty float y\n' ...
    'property float z\n' prop 'element face %d\nproperty list uchar int vertex_indices\nend_header\n'], ...
    size(pts, 1), size(faces, 1));
for k = 1:size(pts, 1)
    txt = [txt sprintf('%.6g %.6g %.6g', pts(k, :))]; %#ok<AGROW>
    if ~isempty(scalars), txt = [txt sprintf(' %.6g', scalars(k))]; end %#ok<AGROW>
    txt = [txt newline]; %#ok<AGROW>
end
for k = 1:size(faces, 1)
    txt = [txt sprintf('3 %d %d %d\n', faces(k, :) - 1)]; %#ok<AGROW>
end
end

function write_text_utf8(path, text)
fid = fopen(path, 'wb');
assert(fid >= 0, 'Could not write file: %s', path);
closer = onCleanup(@() fclose(fid));
fwrite(fid, unicode2native(text, 'UTF-8'), 'uint8');
end

function cleanup_case(root)
try close all force; catch, end
if exist(root, 'dir'), rmdir(root, 's'); end
end
