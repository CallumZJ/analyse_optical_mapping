function probe_fov_priors
%% Probe: lining up recordings whose camera area of interest differs, on synthetic scenes
% Collin Snitchler
% 30.11.2026
% One still scene on a sensor; each recording is a window of it (its area
% of interest), with its own moving "heart", noise and brightness. The
% scene repeats a structure about 1000 px to the side, as mirror views do.
% Checks:
%   P1-P9 each prior is found and named: same centre, the four corners,
%         the four edges
%   S1    centred but snapped 8 rows: same centre, refined by images
%   H1-H2 the header's position (FITS SUBRECT) is a prior and is named;
%         a SUBRECT that only restates the frame says nothing
%   F1    a position no prior explains: image search
%   L1    two lights taking turns in one recording, a brightness change
%         in the other: still found
%   L2    light_groups splits frames lit in turn, not frames that merely
%         vary
%   N1    unrelated scenes are not trusted, and the reason names the next
%         best place or a weak match
%   C1    closure: two routes that agree within 2 px, and two that do not
%   Q1    a prior the images move more than 8 px is not trusted; the
%         moved place and the prior are both offered, the prior filled in
%   J1-J2 three recordings of one scene: positions that add up are not
%         asked about; one wrong measurement is, with the value the other
%         two imply
%   D1-D3 the question: when unsure, the two best places are offered with
%         their sources and the reason; routes that disagree are asked
%         about; a sure one is used by default
%   R1    the record keeps the hypothesis and the confidence through JSON
%   G1    line_up on a stand-in app: History names the hypothesis
%   G2-G3 a calibration recording is placed by rule (same centre; the
%         reconstruction's placement at its size), and History says it was
%         not checked against images
%   X1-X4 the cross-check against the other recordings in the folder:
%         they agree and the position stays trusted; a mis-measured
%         position is asked about with their value filled in; an unrelated
%         recording changes no value silently; a second check reads no
%         frames (cache)
%   X5-X8 Cancel in the progress dialog keeps the position's verdict and
%         History says so; at most three other recordings are used; a
%         prior the images did not move, with a clear margin, is not checked;
%         the progress shows estimating..., then the time left
% Needs OM_APP_HEADLESS=1 (no windows). No data files.
% Usage: matlab -batch "addpath('<repo>/tests'); probe_fov_priors" -noFigureWindows
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
addpath(fullfile(repo, 'tests', 'helpers'));
addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);
pass = 0; fail = 0;
root = tempname(tempdir);
mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's'));

    function check(id, ok, detail)
        fprintf('%s: %s -> %s\n', id, detail, char(70 + 14 * logical(ok)));
        if ok, pass = pass + 1; else, fail = fail + 1; end
    end

%% The sensor: a still rig with structure in both directions, repeated 1000 px to the side
rng(11);
SH = 420; SW = 1500;
sensor = imgaussfilt(rand(SH, SW), 3) * 600 + 100;      % faint texture everywhere
block = zeros(200, 300);
block([20:24 176:180], 20:280) = 1;                     % a frame: two bars across
block(20:180, [20:24 276:280]) = 1;                     % and two up and down
block(60:140, 140:146) = 1;                             % a post
block = imgaussfilt(block, 1) * 2500;
sensor(101:300, 201:500) = sensor(101:300, 201:500) + block;
look = block; look(60:140, 140:146) = 0;                % the lookalike lacks the post
sensor(101:300, 1201:1500) = sensor(101:300, 1201:1500) + look;

    function st = record(r0, c0, h, w, n, opts)
        % n frames of the window starting at sensor row r0, column c0 (0-based)
        st = zeros(h, w, n, 'single');
        for fr = 1:n
            img = sensor;
            hr = 150 + round(40 * sin(fr + opts.phase)); hc = 600 + 23 * fr;   % the heart moves
            img(hr + (1:60), hc + (1:80)) = img(hr + (1:60), hc + (1:80)) + opts.heart;
            gain = opts.gain;
            if opts.alternate && mod(fr, 2) == 0, gain = gain * 0.35; end
            img = img * gain + opts.offset + randn(SH, SW) * opts.noise;
            st(:, :, fr) = img(r0 + (1:h), c0 + (1:w));
        end
    end
base = struct('phase', 0, 'heart', 3000, 'gain', 1, 'offset', 0, 'alternate', false, 'noise', 15);
other = base; other.phase = 2; other.heart = 4000; other.gain = 1.6; other.offset = 40; other.noise = 25;

% The large frame: 300 x 1300 at (40, 100); the small one 200 x 1000
B = [40 100 300 1300];
b_st = record(B(1), B(2), B(3), B(4), 16, base);
cases = { ...
    'P1', 'same centre', [50 150]; ...
    'P2', 'same top-left corner', [0 0]; ...
    'P3', 'same top-right corner', [0 300]; ...
    'P4', 'same bottom-left corner', [100 0]; ...
    'P5', 'same bottom-right corner', [100 300]; ...
    'P6', 'same top edge', [0 150]; ...
    'P7', 'same bottom edge', [100 150]; ...
    'P8', 'same left edge', [50 0]; ...
    'P9', 'same right edge', [50 300]};
for k = 1:size(cases, 1)
    off = cases{k, 3};
    a_st = record(B(1) + off(1), B(2) + off(2), 200, 1000, 16, other);
    e = rabbit_fov_position.measure(a_st, b_st);
    check(cases{k, 1}, e.trusted && isequal([e.off e.cols_off], off) && strcmp(e.hypothesis, cases{k, 2}) && ...
        isequal(e.refinement, [0 0]), sprintf('%s: expected %s, got %s (%s), score %.3f, margin %.3f', ...
        cases{k, 2}, mat2str(off), mat2str([e.off e.cols_off]), rabbit_fov_position.hypothesis_text(e), e.ncc, e.margin));
end

%% S1: centred, but the camera snapped the area of interest 8 rows up
a_st = record(B(1) + 42, B(2) + 150, 200, 1000, 16, other);
e = rabbit_fov_position.measure(a_st, b_st);
check('S1', e.trusted && isequal([e.off e.cols_off], [42 150]) && ...
    strcmp(rabbit_fov_position.hypothesis_text(e), 'same centre, refined by images (-8 rows)'), ...
    rabbit_fov_position.hypothesis_text(e));

%% Q1: the images move the centre by 12 rows: too far to take without asking
a_st = record(B(1) + 62, B(2) + 150, 200, 1000, 16, other);
e = rabbit_fov_position.measure(a_st, b_st);
check('Q1', ~e.trusted && isequal([e.off e.cols_off], [62 150]) && contains(e.why, 'more than 8 px') && ...
    numel(e.candidates) == 2 && strcmp(e.candidates(1).source, 'images') && ...
    strcmp(e.candidates(2).source, 'same centre') && isequal(e.candidates(2).off, [50 150]) && ...
    isequal(rabbit_fov_position.suggested(e), [50 150]) && contains(e.why, 'by 12 rows,'), ...
    sprintf('%s; %s', e.why, strjoin(arrayfun(@(c) sprintf('%s %s', c.source, mat2str(c.off)), e.candidates, ...
    'UniformOutput', false), ', ')));

%% H1, H2: the header's position
a_off = [71 233];
fa = fullfile(root, 'a.fits'); fb = fullfile(root, 'b.fits'); fc = fullfile(root, 'c.fits');
write_fits(fa, '334, 1333, 311, 112');                  % left, right, top, bottom (1-based, rows upwards)
write_fits(fb, '101, 1400, 340, 41');
write_fits(fc, '1, 1000, 200, 1');                      % only restates the frame
hdr = rabbit_fov_position.header_offset(fa, fb);
a_st = record(B(1) + a_off(1), B(2) + a_off(2), 200, 1000, 16, other);
e = rabbit_fov_position.measure(a_st, b_st, hdr);
check('H1', isequal(hdr, a_off) && e.trusted && isequal([e.off e.cols_off], a_off) && strcmp(e.hypothesis, 'header AOI'), ...
    sprintf('header %s, found %s (%s)', mat2str(hdr), mat2str([e.off e.cols_off]), rabbit_fov_position.hypothesis_text(e)));
check('H2', isempty(rabbit_fov_position.header_offset(fc, fb)) && isempty(rabbit_fov_position.header_origin(fullfile(root, 'none.tif'))), ...
    'a frame-relative SUBRECT and a file without a header give no prior');

%% F1: no prior explains it
e = rabbit_fov_position.measure(a_st, b_st);
check('F1', e.trusted && isequal([e.off e.cols_off], a_off) && strcmp(e.hypothesis, 'image search') && isempty(e.prior), ...
    sprintf('%s (%s), margin %.3f', mat2str([e.off e.cols_off]), rabbit_fov_position.hypothesis_text(e), e.margin));

%% L1, L2: lights taking turns, and a brightness change
alt_l = other; alt_l.alternate = true;
a_st = record(B(1) + 50, B(2) + 150, 200, 1000, 16, alt_l);
bright = base; bright.gain = 0.5; bright.offset = 300;
b2 = record(B(1), B(2), B(3), B(4), 16, bright);
e = rabbit_fov_position.measure(a_st, b2);
check('L1', e.trusted && isequal([e.off e.cols_off], [50 150]) && contains(e.method, 'lit in turn'), ...
    sprintf('%s (%s), %s', mat2str([e.off e.cols_off]), rabbit_fov_position.hypothesis_text(e), e.method));
g1 = rabbit_fov_position.light_groups([100 40 101 41 99 40 102 39]);
g2 = rabbit_fov_position.light_groups(380 + 6 * sin(1:30));
check('L2', numel(g1) == 2 && isequal(g1{1}, [2 4 6 8]) && isscalar(g2), 'lights in turn split; a beating heart does not');

%% N1: unrelated scenes
rng(12);
u_st = single(repmat(imgaussfilt(rand(200, 1000), 3) * 600, 1, 1, 8) + randn(200, 1000, 8) * 15);
e = rabbit_fov_position.measure(u_st, b_st);
check('N1', ~e.trusted && (contains(e.why, 'next best') || contains(e.why, 'weak')), e.why);

%% C1: closure
c1 = rabbit_fov_position.closure([193 0], [193 1], [1 -2]);
c2 = rabbit_fov_position.closure([193 0], [190 0], [0 0]);
check('C1', c1.agree && isequal(c1.via, [194 -1]) && ~c2.agree, 'within 2 px agrees, 3 px does not');

%% D1-D3: the question
fig = uifigure('Visible', 'off');
figc = onCleanup(@() delete(fig));
a_st = record(B(1) + 50, B(2) + 150, 200, 1000, 16, other);
sure = rabbit_fov_position.measure(a_st, b_st);
unsure = sure; unsure.trusted = false; unsure.why = rabbit_fov_position.unsure_text(sure);
setappdata(groot, 'om_headless_dialogs', []);
headless_push('uiconfirm', 'same centre: (50, 150)');
r1 = rabbit_fov_position.ask_om_position(fig, 'reconstruction', [200 1000], [300 1300], unsure);
dlg = getappdata(groot, 'om_headless_dialogs');
check('D1', r1.ok && strcmp(r1.how, 'chosen') && ...
    isequal([r1.mapping.om_window_in_rec.off r1.mapping.om_window_in_rec.cols_off], [50 150]) && ...
    contains(dlg(end).message, 'could not decide between these') && ...
    contains(dlg(end).message, 'same centre: 50 px down, 150 px right') && contains(dlg(end).message, 'Why:'), ...
    dlg(end).message);
setappdata(groot, 'om_headless_dialogs', []);
headless_push('inputdlg', {'50', '150'});
r2 = rabbit_fov_position.ask_om_position(fig, 'calibration', [200 1000], [300 1300], sure, [], ...
    struct('other', 'the other heart recordings', 'via', [58 150], 'agree', false));
dlg = getappdata(groot, 'om_headless_dialogs');
q = dlg(strcmp({dlg.kind}, 'uiconfirm'));
check('D2', r2.ok && strcmp(r2.how, 'typed') && isscalar(q) && contains(q(1).message, '58 px down') && ~contains(q(1).message, ': .') && ...
    strcmp(q(1).answer, 'Enter the shift...'), q(1).message);
r3 = rabbit_fov_position.ask_om_position(fig, 'reconstruction', [200 1000], [300 1300], sure, [], ...
    struct('other', 'the other heart recordings', 'via', [51 149], 'agree', true));
check('D3', r3.ok && strcmp(r3.how, 'measured') && strcmp(r3.mapping.position_source, 'measured'), ...
    'a sure position that the other route agrees with is used by default');

%% J1, J2: closure over three recordings of one scene
c_st = record(B(1) + 25, B(2) + 100, 250, 1100, 16, base);   % a third area of interest
a_st = record(B(1) + 50, B(2) + 150, 200, 1000, 16, other);
J = rabbit_fov_position.joint({a_st, b_st, c_st});
check('J1', isempty(J.ask) && isequal(squeeze(J.P(1, 3, :))', [25 50]) && isequal(squeeze(J.P(3, 2, :))', [25 100]), ...
    sprintf('a in c %s, c in b %s: the three add up', mat2str(squeeze(J.P(1, 3, :))'), mat2str(squeeze(J.P(3, 2, :))')));
P = J.P; S = J.S;
P(1, 3, :) = P(1, 3, :) + reshape([10 0], 1, 1, 2); P(3, 1, :) = -P(1, 3, :);   % one measurement goes wrong
S(1, 3) = 0.5; S(3, 1) = 0.5;                                                     % and matched less well
ask = rabbit_fov_position.closure_check(P, S);
check('J2', isscalar(ask) && ask.i == 1 && ask.j == 3 && isequal(ask.measured, [35 50]) && isequal(ask.implied, [25 50]), ...
    sprintf('%d pair(s) to ask; a in c measured %s, the others imply %s', numel(ask), mat2str([ask.measured]), ...
    mat2str([ask.implied])));

%% R1: the record
j = rabbit_stack_io.validate_fov_mapping(jsondecode(jsonencode(r3.mapping)));
check('R1', strcmp(j.position_hypothesis, 'same centre, confirmed by images') && abs(j.confidence - sure.margin) < 1e-9, ...
    sprintf('%s, confidence %.3f', j.position_hypothesis, j.confidence));

%% G1: line_up on a stand-in app writes History
rec_file = fullfile(root, 'rec.tif');
for f = 1:size(b_st, 3)
    mode = 'overwrite'; if f > 1, mode = 'append'; end
    imwrite(uint16(b_st(:, :, f)), rec_file, 'WriteMode', mode);
end
app = om_app_double();
app.file_info = struct('file', 'om.tif', 'name', 'om.tif', 'path', root, 'type', '.tif');
app.data = struct('image_stack', a_st, 'height', 200, 'width', 1000, 'calibration_loaded', false, ...
    'reconstruction_loaded', false, 'reconstruction_fov_mapping', [], 'calibration_fov_mapping', []);
main = struct('data', app.data, 'file_info', app.file_info, 'history_field', []);
main.history_field = uitextarea(fig, 'Value', {'File Loaded'});
res = rabbit_fov_position.line_up(main, fig, 'reconstruction', struct('source', rec_file, 'height', 300, 'width', 1300));
lines = cellstr(main.history_field.Value);
check('G1', res.ok && strcmp(res.how, 'measured') && numel(lines) == 2 && ...
    contains(lines{2}, 'same centre, confirmed by images') && contains(lines{2}, 'confidence'), strjoin(lines, ' | '));

%% G2, G3: a calibration recording is placed by rule, not measured
cal_file = fullfile(root, 'cal.tif');
for f = 1:4
    mode = 'overwrite'; if f > 1, mode = 'append'; end
    imwrite(uint16(rand(260, 1100) * 1000), cal_file, 'WriteMode', mode);   % a target: nothing of the heart scene
end
res = rabbit_fov_position.line_up(main, fig, 'calibration', struct('source', cal_file, 'height', 260, 'width', 1100));
lines = cellstr(main.history_field.Value);
check('G2', res.ok && strcmp(res.how, 'rule') && isequal([res.mapping.om_window_in_rec.off ...
    res.mapping.om_window_in_rec.cols_off], [30 50]) && strcmp(res.mapping.position_source, 'assumed') && ...
    contains(lines{end}, 'placed by same centre; not checked against images (no shared scene)'), lines{end});
main.data.reconstruction_loaded = true;
main.data.reconstruction_mip = zeros(300, 1300);
main.data.reconstruction_fov_mapping = rabbit_stack_io.offset_mapping(50, 150, 'measured');
res = rabbit_fov_position.line_up(main, fig, 'calibration', struct('source', rec_file, 'height', 300, 'width', 1300));
lines = cellstr(main.history_field.Value);
check('G3', res.ok && strcmp(res.mapping.follows, 'reconstruction') && res.mapping.om_window_in_rec.off == 50 && ...
    contains(lines{end}, 'placed by the reconstruction recording''s placement (same area)'), lines{end});

%% X1-X4: the cross-check against the other recordings in the folder
xdir = fullfile(root, 'folder');
mkdir(xdir);
    function write_stack(path, st)
        for fr = 1:size(st, 3)
            wm = 'overwrite'; if fr > 1, wm = 'append'; end
            imwrite(uint16(st(:, :, fr)), path, 'WriteMode', wm);
        end
    end
a_st = record(B(1) + 50, B(2) + 150, 200, 1000, 16, other);
om_x = fullfile(xdir, 'om.tif'); write_stack(om_x, a_st);
rec_x = fullfile(xdir, 'rec.tif'); write_stack(rec_x, b_st);
write_stack(fullfile(xdir, 'm1.tif'), record(B(1) + 25, B(2) + 100, 250, 1100, 12, base));
write_stack(fullfile(xdir, 'm2.tif'), record(B(1) + 40, B(2) + 50, 220, 1200, 12, other));
mkdir(fullfile(xdir, 'calibration'));
write_stack(fullfile(xdir, 'calibration', 'cube.tif'), single(rand(260, 1100, 4) * 1000));
a_mem = single(uint16(a_st));                       % the frames as the app holds them
rabbit_fov_position.summary_of('', 'clear');
tic; [e, cc] = rabbit_fov_position.assess(a_mem, om_x, rec_x); t1 = toc;
check('X1', e.trusted && isequal([e.off e.cols_off], [50 150]) && cc.n == 2 && ~cc.disagree && ...
    isequal(cc.implied, [50 150]) && contains(cc.text, 'checked against 2 other recordings in this folder'), ...
    sprintf('%s (%s); %s', mat2str([e.off e.cols_off]), rabbit_fov_position.hypothesis_text(e), cc.text));
reads = rabbit_fov_position.summary_of('', 'stats');
tic; [e2, cc2] = rabbit_fov_position.assess(a_mem, om_x, rec_x); t2 = toc;
check('X4', rabbit_fov_position.summary_of('', 'stats') == reads && isequal(e2.off, e.off) && cc2.n == 2, ...
    sprintf('second check read no frames (%d read by the first); %.1f s then %.1f s', reads, t1, t2));
% a mis-measured position: kept as if the measurement had said 10 rows lower
ko = sprintf('%s|%d frames', rabbit_fov_position.file_key(om_x), size(a_mem, 3));
wrong = e; wrong.off = 60;
rabbit_fov_position.pair_cache(sprintf('%s>%s>%s', ko, rabbit_fov_position.file_key(rec_x), mat2str([])), wrong);
[e3, cc3] = rabbit_fov_position.assess(a_mem, om_x, rec_x);
app_x = struct('data', struct('image_stack', a_mem, 'height', 200, 'width', 1000, 'calibration_loaded', false, ...
    'reconstruction_loaded', false, 'reconstruction_fov_mapping', [], 'calibration_fov_mapping', []), ...
    'file_info', struct('file', 'om.tif', 'name', 'om.tif', 'path', [xdir filesep], 'type', '.tif'), ...
    'history_field', uitextarea(fig, 'Value', {''}));
setappdata(groot, 'om_headless_dialogs', []);
headless_push('inputdlg', {'50', '150'});
res = rabbit_fov_position.line_up(app_x, fig, 'reconstruction', struct('source', rec_x, 'height', 300, 'width', 1300));
dlg = getappdata(groot, 'om_headless_dialogs');
q = dlg(strcmp({dlg.kind}, 'uiconfirm'));
hl = cellstr(app_x.history_field.Value);
check('X2', ~e3.trusted && e3.off == 60 && cc3.disagree && isequal(cc3.implied, [50 150]) && res.ok && ...
    isscalar(q) && contains(q.message, 'it starts 50 px down and 150 px right; that is filled in') && ...
    contains(hl{end}, 'which put it elsewhere, so the app asked'), sprintf('%s | %s', q.message, hl{end}));
% an unrelated recording in the folder: no value changes silently
rng(13);
write_stack(fullfile(xdir, 'unrelated.tif'), single(repmat(imgaussfilt(rand(300, 1300), 3) * 2000, 1, 1, 6)));
rabbit_fov_position.pair_cache('clear');
[e4, cc4] = rabbit_fov_position.assess(a_mem, om_x, rec_x);
check('X3', isequal([e4.off e4.cols_off], [50 150]) && e4.trusted == ~cc4.disagree && ...
    ~any(strcmp(cc4.names, 'cube.tif')), sprintf('%s, trusted %d; %s', mat2str([e4.off e4.cols_off]), ...
    e4.trusted, cc4.text));
% X5: Cancel in the progress dialog keeps the position's own verdict, and History says so
setappdata(groot, 'om_headless_cancel_after', 1);
[e5, cc5] = rabbit_fov_position.assess(a_mem, om_x, rec_x, {}, size(a_mem, 3), fig);
prog = getappdata(groot, 'om_headless_last_progress');
res5 = rabbit_fov_position.line_up(app_x, fig, 'reconstruction', struct('source', rec_x, 'height', 300, 'width', 1300));
rmappdata(groot, 'om_headless_cancel_after');
hl = cellstr(app_x.history_field.Value);
check('X5', cc5.cancelled && e5.trusted && cc5.n == 0 && res5.ok && strcmp(res5.how, 'measured') && ...
    contains(prog.MessageHistory{1}, 'against 3 other recordings in this folder (1 of 3, estimating...)') && ...
    contains(hl{end}, 'Cross-check cancelled; position not checked against other recordings'), ...
    sprintf('%s | %s', prog.MessageHistory{1}, hl{end}));
% X8: the time left: estimating until a member is done, then about ... left
rabbit_fov_position.pair_cache('clear');
[~, cc8] = rabbit_fov_position.assess(a_mem, om_x, rec_x, {}, size(a_mem, 3), fig);
prog = getappdata(groot, 'om_headless_last_progress');
mh = prog.MessageHistory;
t1 = rabbit_fov_position.progress_text(2, 3, 12);
t2 = rabbit_fov_position.progress_text(2, 3, 35);
t3 = rabbit_fov_position.progress_text(3, 3, [20 22]);
check('X8', contains(mh{1}, '(1 of 3, estimating...)') && any(contains(mh, '(2 of 3, about ')) && ...
    contains(mh{end}, '(3 of 3, about ') && contains(mh{1}, 'Cancel skips this check') && ...
    contains(t1, '(2 of 3, about 25 s left)') && contains(t2, '(2 of 3, about 1 min 10 s left)') && ...
    contains(t3, 'about 20 s left') && cc8.n >= 1, sprintf('%s | %s | %s | %s', mh{1}, mh{end}, t1, t2));

% X6: at most three other recordings, the nearest in time
write_stack(fullfile(xdir, 'm3.tif'), record(B(1) + 30, B(2) + 120, 240, 1060, 8, base));
write_stack(fullfile(xdir, 'm4.tif'), record(B(1) + 20, B(2) + 80, 260, 1140, 8, other));
[~, cc6] = rabbit_fov_position.assess(a_mem, om_x, rec_x);
[paths6, skipped6] = rabbit_fov_position.folder_members(om_x, rec_x, {}, rabbit_fov_position.MAX_MEMBERS);
check('X6', numel(paths6) == 3 && cc6.n <= 3 && any(contains(skipped6, '2 further away in time')) && ...
    contains(cc6.text, 'further away in time'), sprintf('%s | %s', strjoin(paths6, ', '), cc6.text));
% X7: a prior the images did not move, with a clear margin, is not cross-checked
a7 = record(B(1) + 100, B(2), 200, 1000, 16, other);
[e7, cc7] = rabbit_fov_position.assess(a7, '', rec_x);
check('X7', e7.trusted && e7.margin >= 0.3 && isequal(e7.refinement, [0 0]) && cc7.n == 0 && ...
    contains(cc7.text, 'cross-check not needed'), cc7.text);

fprintf('RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_fov_priors %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_fov_priors %d/%d\n', pass, fail);
    error('probe_fov_priors: %d check(s) failed', fail);
end
end

function write_fits(path, subrect)
% A small FITS file whose header names an area of interest
fptr = matlab.io.fits.createFile(path);
matlab.io.fits.createImg(fptr, 'int16', [4 4]);
matlab.io.fits.writeImg(fptr, int16(ones(4, 4)));
matlab.io.fits.writeKey(fptr, 'SUBRECT', subrect, 'left, right, top, bottom');
matlab.io.fits.closeFile(fptr);
end
