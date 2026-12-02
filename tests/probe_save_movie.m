function probe_save_movie
%% Probe: Save movie writes the recording as the Viewing tab shows it, as AVI or MP4
% Collin Snitchler
% 02.12.2026
% On a short synthetic recording loaded with File > Load file, colour map
% jet and the colour map saturation at 80 %:
%   M1  Save movie is shown in the Viewing tab, under Play movie, and enabled
%   M2  AVI: a <recording>_movie_<start>-<end>_1.avi in the Save to folder
%       (start and end in whole ms: 0-22 for 12 frames at 500 fps), one frame per
%       recording frame, the recording's size, in colour: away from the
%       time stamp each frame is the frame through the colour map (Motion
%       JPEG, so to a few levels); the log file is written; History says so
%   M3  MP4, where this MATLAB writes MPEG-4: the same (frames of even size)
%   M4  Cancel during the writing: no movie file left, no log file
%   M5  Cancel at the question: nothing written
% Usage: OM_APP_HEADLESS=1, MATLAB_PREFDIR set to a throw-away folder:
%   matlab -noFigureWindows -batch "addpath('<repo>/tests'); probe_save_movie"
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
addpath(fullfile(repo_dir, 'tests', 'helpers'));
addpath(fullfile(repo_dir, 'tests', 'helpers', 'headless'));
pass = 0; fail = 0;
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);
setappdata(groot, 'om_headless_cancel_after', []);
root = tempname;
mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's')); %#ok<NASGU>

% A bright block moving across a dim background
H = 240; W = 320; T = 12;   % at 48 x 64 VideoReader on Windows reads 4 of an MP4's 12 frames
stack = 100 * ones(H, W, T);
for k = 1:T
    stack(8:30, (2:14) + 4 * (k - 1), k) = 900;
end
rec = fullfile(root, 'synthetic_recording.mat');
save(rec, 'stack');
a = analyse_optical_mapping;
app_cleanup = onCleanup(@() delete(a)); %#ok<NASGU>
headless_push('uigetfile', rec);                            % File selector
headless_push('inputdlg', {'500'});                         % Enter fps
headless_push('uiconfirm', 'Continue');                     % no regions
feval(a.LoadfileMenu.MenuSelectedFcn, a.LoadfileMenu, []);
out = fullfile(root, 'out');
mkdir(out);
a.SavetoEditField.Value = [out filesep];
a.display.colour_map = jet(256);
a.MaxColourmap.Value = 80;
S = a.processed_data.image_stack{a.display.normalisation};
lo = min(S(:), [], 'omitnan');
hi = max(S(:), [], 'omitnan') * 0.8;
b = a.savemovie;
stem = 'movie_0-22';                                        % 12 frames at 500 fps from the first: 0 to 22 ms

record('M1 Save movie is shown in the Viewing tab, under Play movie, and enabled', ...
    strcmp(b.Visible, 'on') && strcmp(b.Enable, 'on') && b.Parent == a.playmovie.Parent && ...
    isequal(b.Layout.Row, 5) && isequal(b.Layout.Column, [11 13]), ...
    sprintf('visible %s, enabled %s, row %s, column %s', b.Visible, b.Enable, mat2str(b.Layout.Row), mat2str(b.Layout.Column)));

%% M2: AVI
n_hist = numel(a.history_field.Value);
headless_push('uiconfirm', 'AVI');
feval(b.ButtonPushedFcn, b, []);
[ok2, detail2] = check_movie(out, '.avi', S, lo, hi, a.display.colour_map, false, stem);
logs = dir(fullfile(out, '*log_file_movie*.dat'));
hist = a.history_field.Value(n_hist + 1:end);
record('M2 AVI: every frame as shown, the log file, History', ok2 && isscalar(logs) && ...
    any(startsWith(hist, 'Movie saved: ')), sprintf('%s; logs %d; history: %s', detail2, numel(logs), strjoin(hist, ' | ')));

%% M3: MP4 where it can be written
if any(strcmp(om_movie.formats(), 'MP4'))
    headless_push('uiconfirm', 'MP4');
    feval(b.ButtonPushedFcn, b, []);
    [ok3, detail3] = check_movie(out, '.mp4', S, lo, hi, a.display.colour_map, true, stem);
    record('M3 MP4: every frame as shown', ok3, detail3);
else
    fprintf('NOT RUN M3: this MATLAB cannot write MPEG-4 (AVI is offered alone)\n');
end

%% M4: Cancel while writing
before = dir(fullfile(out, '*'));
setappdata(groot, 'om_headless_cancel_after', 4);           % Cancel at the 4th check
headless_push('uiconfirm', 'AVI');
feval(b.ButtonPushedFcn, b, []);
setappdata(groot, 'om_headless_cancel_after', []);
after = dir(fullfile(out, '*'));
record('M4 Cancel while writing: no movie file and no log file left', ...
    isequal(sort({after.name}), sort({before.name})), sprintf('new files: %s', ...
    strjoin(setdiff({after.name}, {before.name}), ', ')));

%% M5: Cancel at the question
headless_push('uiconfirm', 'Cancel');
feval(b.ButtonPushedFcn, b, []);
after2 = dir(fullfile(out, '*'));
record('M5 Cancel at the question: nothing written', isequal(sort({after2.name}), sort({before.name})), '');

fprintf('\nPROBE_SAVE_MOVIE RESULT: %d passed, %d failed\n', pass, fail);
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

function [ok, detail] = check_movie(out, ext, S, lo, hi, cmap, even, stem)
% The newest movie file of this kind: frame count, size, and colours away
% from the time stamp (the bottom tenth)
f = dir(fullfile(out, ['*movie_*' ext]));                    % <recording>_movie_..._1<ext>
ok = isscalar(f) && endsWith(f(1).name, ['_' stem '_1' ext]);
detail = sprintf('%d %s file(s): %s (wanted *_%s_1%s)', numel(f), ext, strjoin({f.name}, ', '), stem, ext);
if ~ok, return; end
v = VideoReader(fullfile(out, f(1).name));
frames = {};
while hasFrame(v)
    frames{end + 1} = readFrame(v); %#ok<AGROW>
end
[h, w, n] = size(S);
want_h = h + (even && mod(h, 2)); want_w = w + (even && mod(w, 2));
sized = ~isempty(frames) && all(cellfun(@(q) isequal(size(q), [want_h want_w 3]), frames));
worst = 0;
for k = 1:min(n, numel(frames))
    idx = round((S(:, :, k) - lo) ./ (hi - lo) .* (size(cmap, 1) - 1)) + 1;
    idx = min(max(idx, 1), size(cmap, 1));
    want = im2uint8(ind2rgb(idx, cmap));
    rows = 1:floor(0.85 * h);                                        % above the time stamp
    d = abs(double(frames{k}(rows, 1:w, :)) - double(want(rows, :, :)));
    worst = max(worst, mean(d(:)));
end
ok = numel(frames) == n && sized && worst < 6;
detail = sprintf('%s: %d frames of %d, sized %d, worst mean colour difference %.2f of 255', ...
    f(1).name, numel(frames), n, sized, worst);
end
