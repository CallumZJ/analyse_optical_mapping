function probe_python_setup
%% Probe: File > Set up Python tools, its three choices, and the offer from Calibrate... and Check tools
% Collin Snitchler
% 27.11.2026
% Headless (OM_APP_HEADLESS=1, no window). The setup script is replaced by
% a small fake script run the same way (a separate process, its output in
% the log), and the import check by a function (om_python_setup_hooks).
%   Y1  the File menu has the item with its exact label, after Current app
%       screenshot
%   Y2  the question: its exact text, the three choices, each explained;
%       Not now changes nothing
%   Y3  Set up: the script's result line fills the pyCamSet Python and
%       checkout (preferences and the open dataset), the message shows both,
%       the log is kept in prefdir, the helper files are removed
%   Y4  Set up that fails: the message has the log path and its last lines;
%       nothing is set
%   Y5  Cancel stops the script and the process it started
%   Y6  Use my own Python: a working one is set; one that lacks packages is
%       not, and the message lists what is missing; a folder without the
%       pyCamSet package is refused before any check
%   Y7  Calibrate... (the calibration window's Run) with no pyCamSet Python
%       offers "Set up Python tools..."; taking it fills the window's fields
%   Y8  Check tools with no pyCamSet Python offers it once per session; with
%       usable paths it does not
% The probe changes MATLAB preferences, so it needs MATLAB_PREFDIR set to a
% throw-away folder.
% Usage: matlab -noFigureWindows -batch "addpath('<repo>/tests'); probe_python_setup"
pref_env = getenv('MATLAB_PREFDIR');
assert(~isempty(pref_env) && strcmpi(canon(prefdir), canon(pref_env)), ...
    'probe_python_setup:RealPrefs', 'Set MATLAB_PREFDIR to a throw-away folder: this probe changes MATLAB preferences.');
assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
addpath(fullfile(repo, 'tests', 'helpers'));
addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);
setappdata(groot, 'om_headless_cancel_after', []);
setappdata(groot, 'om_python_setup_hooks', []);

grp = rabbit_reconstruction_tab.tool_pref_group();
if ispref(grp), rmpref(grp); end
env_names = {'OM_PYCAMSET_PYTHON', 'OM_PYCAMSET_CHECKOUT'};
env_before = cellfun(@getenv, env_names, 'UniformOutput', false);
for k = 1:numel(env_names), setenv(env_names{k}, ''); end
work = tempname;
mkdir(work);
cleanup = onCleanup(@() tidy(work, grp, env_names, env_before));
results = struct('id', {}, 'ok', {}, 'detail', {});
ell = char(8230);

% A "Python" and a "checkout" the paths checks accept
good_py = make_file(fullfile(work, 'env', 'python.exe'));
good_co = fullfile(work, 'env-tools', 'pyCamSet');
mkdir(fullfile(good_co, 'pyCamSet'));

a = analyse_optical_mapping;
app_cleanup = onCleanup(@() close_app(a));
fig = a.opticalmappingUIFigure;
ds = open_dataset(a, work, 'ds1');

%% Y1 the menu item
menu = findall(a.FileMenu, 'Tag', 'PythonToolsSetupMenu');
shown = flipud(a.FileMenu.Children);
k_shot = find(shown == findall(a.FileMenu, 'Tag', 'CurrentAppScreenshotMenu'), 1);
label = ['Set up Python tools (calibration and reconstruction)' ell];
results = add(results, 'Y1 the menu item, with its exact label, after Current app screenshot', ...
    isscalar(menu) && strcmp(menu.Text, label) && ~isempty(k_shot) && numel(shown) > k_shot && shown(k_shot + 1) == menu, ...
    sprintf('%d found; File menu: %s', numel(menu), strjoin(arrayfun(@(m) char(m.Text), shown, 'UniformOutput', false), ' | ')));

%% Y2 the question, and Not now
headless_push('uiconfirm', 'Not now');
feval(menu.MenuSelectedFcn, menu, []);
q = last_dialog('uiconfirm');
want = ['Set up the Python version, the conda environment and the packages for calibration and reconstruction? ' ...
    'COLMAP and APDe-MVS are not included; install them separately (see the README''s "Reconstruction tab setup" section).'];
explained = contains(q.message, ['Set up: installs or updates everything in its own environment, touches no other Python on ' ...
    'this computer and needs internet.']) && ~contains(q.message, '15 min') && ...
    contains(q.message, ['Use my own Python' ell ': pick an existing Python or environment; the app checks it has what it needs.']) && ...
    contains(q.message, 'Not now: nothing is installed; it can be done later from this menu, or the tools installed by hand.');
results = add(results, 'Y2 the question has the exact text and the three choices explained; Not now sets nothing', ...
    strcmp(q.title, 'Python tools') && startsWith(q.message, want) && explained && strcmp(q.answer, 'Not now') && ...
    isempty(rabbit_reconstruction_tab.last_used_tool_path('pycamset_python')) && ...
    isempty(rabbit_reconstruction_tab.last_used_tool_path('pycamset_checkout')) && ~is_alert_after(q), ...
    q.message);

%% Y3 Set up, with a fake script that succeeds
fake_ok = fake_script(work, 'ok', {'Creating the environment', 'Installing pyCamSet'}, ...
    jsonencode(struct('ok', true, 'python', good_py, 'pycamset', good_co, 'pycamset_commit', 'abc', 'env', fileparts(good_py))), 0);
setappdata(groot, 'om_python_setup_hooks', struct('script', fake_ok));
headless_push('uiconfirm', 'Set up');
out = om_python_setup.from_app(a);
al = last_dialog('uialert');
logs = dir(fullfile(prefdir, 'om_python_setup', 'setup_*'));
helpers = logs(~endsWith({logs.name}, '.log'));
log_ok = ~isempty(out.log) && exist(out.log, 'file') == 2 && contains(fileread(out.log), 'Installing pyCamSet') && ...
    startsWith(canon(out.log), canon(prefdir));
results = add(results, 'Y3 Set up fills both paths (preferences), says so, keeps the log, removes its helper files', ...
    out.ok && strcmp(rabbit_reconstruction_tab.last_used_tool_path('pycamset_python'), good_py) && ...
    strcmp(rabbit_reconstruction_tab.last_used_tool_path('pycamset_checkout'), good_co) && ...
    contains(al.message, good_py) && contains(al.message, good_co) && log_ok && isempty(helpers), ...
    sprintf('ok %d | log %s | alert: %s | helper files %d', out.ok, out.log, al.message, numel(helpers)));
st = jsondecode(fileread(fullfile(ds, 'reconstruction', 'tab-state.json')));
results = add(results, 'Y3b the dataset''s tab-state keeps both paths', ...
    isfield(st.tool_paths, 'pycamset_python') && strcmp(st.tool_paths.pycamset_python, good_py) && ...
    strcmp(st.tool_paths.pycamset_checkout, good_co), jsonencode(st.tool_paths));

%% Y4 Set up that fails
rabbit_reconstruction_tab.remember_tool_path('pycamset_python', '');
rabbit_reconstruction_tab.remember_tool_path('pycamset_checkout', '');
fake_fail = fake_script(work, 'fail', {'Creating the environment', 'Solving: the last words of the failure'}, ...
    jsonencode(struct('ok', false, 'python', '', 'pycamset', '', 'error', 'conda failed')), 3);
setappdata(groot, 'om_python_setup_hooks', struct('script', fake_fail));
headless_push('uiconfirm', 'Set up');
out = om_python_setup.start(fig, [], []);
al = last_dialog('uialert');
results = add(results, 'Y4 a failed set-up shows the log path and its last lines and sets nothing', ...
    ~out.ok && contains(al.message, out.log) && contains(al.message, 'the last words of the failure') && ...
    contains(al.message, 'exit code 3') && isempty(rabbit_reconstruction_tab.last_used_tool_path('pycamset_python')), ...
    al.message);

%% Y5 Cancel stops the script and what it started
pid_file = fullfile(work, 'slow.pid');
fake_slow = fake_script(work, 'slow', {'Working'}, '', 0, pid_file);
setappdata(groot, 'om_python_setup_hooks', struct('script', fake_slow));
setappdata(groot, 'om_headless_cancel_after', 12);   % about 6 s of polling
headless_push('uiconfirm', 'Set up');
t0 = tic;
out = om_python_setup.start(fig, [], []);
took = toc(t0);
setappdata(groot, 'om_headless_cancel_after', []);
pid = NaN;
if exist(pid_file, 'file') == 2, pid = str2double(strtrim(fileread(pid_file))); end
gone = false;
for k = 1:20
    if ~isnan(pid) && ~om_python_setup.is_alive(pid), gone = true; break; end
    pause(0.5);
end
al = last_dialog('uialert');
results = add(results, 'Y5 Cancel stops the script and the process it started, and says how to finish', ...
    ~out.ok && contains(al.message, 'cancelled') && took < 40 && gone, ...
    sprintf('%.1f s; script pid %g gone %d; %s', took, pid, gone, al.message));

%% Y6 Use my own Python
rabbit_reconstruction_tab.remember_tool_path('pycamset_python', '');
rabbit_reconstruction_tab.remember_tool_path('pycamset_checkout', '');
setappdata(groot, 'om_python_setup_hooks', struct('check', @(p, c) check_ok(p, c)));
headless_push('uiconfirm', ['Use my own Python' ell]);
headless_push('uigetfile', good_py);
headless_push('uigetdir', good_co);
out = om_python_setup.start(fig, [], []);
al = last_dialog('uialert');
results = add(results, 'Y6 Use my own Python: a working one is checked and set', ...
    out.ok && strcmp(rabbit_reconstruction_tab.last_used_tool_path('pycamset_python'), good_py) && ...
    strcmp(rabbit_reconstruction_tab.last_used_tool_path('pycamset_checkout'), good_co) && contains(al.message, good_py), ...
    al.message);
rabbit_reconstruction_tab.remember_tool_path('pycamset_python', '');
rabbit_reconstruction_tab.remember_tool_path('pycamset_checkout', '');
setappdata(groot, 'om_python_setup_hooks', struct('check', @(p, c) check_missing(p, c)));
headless_push('uiconfirm', ['Use my own Python' ell]);
headless_push('uigetfile', good_py);
headless_push('uigetdir', good_co);
out = om_python_setup.start(fig, [], []);
al = last_dialog('uialert');
results = add(results, 'Y6b one that lacks packages is not set, and the message lists them', ...
    ~out.ok && contains(al.message, 'puzzle_board') && isempty(rabbit_reconstruction_tab.last_used_tool_path('pycamset_python')), ...
    al.message);
setappdata(groot, 'om_python_setup_hooks', struct('check', @(p, c) error('probe:NoCheck', 'the check must not run')));
headless_push('uiconfirm', ['Use my own Python' ell]);
headless_push('uigetfile', good_py);
headless_push('uigetdir', work);
out = om_python_setup.start(fig, [], []);
al = last_dialog('uialert');
results = add(results, 'Y6c a folder without the pyCamSet package is refused before the check', ...
    ~out.ok && contains(al.message, 'no pyCamSet package folder'), al.message);

%% Y7 Calibrate... with no pyCamSet Python
rec = fullfile(work, 'cube.fits');
fitswrite(zeros(30, 200, 2), rec);
fake_tab = struct('pycamset_python', '', 'pycamset_checkout', '', 'set_tool_path', @noop, ...
    'calibration_root', @() fullfile(work, 'cal'), 'record_calibration_failure', @noop, 'cancel_calibration', @noop);
fake_tab.run_calibration = @(s) deal(false, 'Choose the Python that runs pyCamSet (not found: '''').', '', {});
mkdir(fullfile(work, 'cal'));
w = rabbit_calibration_dialog(fake_tab, [1 1 30 40; 1 41 30 100; 1 101 30 160; 1 161 30 200], 8000, @() [], [30 200], [30 200]);
w_cleanup = onCleanup(@() close_window(w));
w.add_row(rec, 'fit', 'PuzzleBoardCube', 7, 30, 'x');
w.PythonField.Value = '';
w.CheckoutField.Value = '';
n0 = numel(getappdata(groot, 'om_headless_dialogs'));
w.run();
q = last_dialog('uiconfirm');
offered = numel(getappdata(groot, 'om_headless_dialogs')) > n0 && strcmp(q.title, 'pyCamSet Python') && ...
    startsWith(q.message, 'No Python for pyCamSet is set.') && contains(q.message, ['Set up Python tools' ell]) && ...
    strcmp(q.answer, 'Not now');
results = add(results, 'Y7 Calibrate... with no pyCamSet Python offers the set-up (Not now: nothing changes)', ...
    offered && isempty(w.PythonField.Value) && contains(w.ResultsArea.Value{1}, 'Choose the Python'), q.message);
setappdata(groot, 'om_python_setup_hooks', struct('script', fake_ok));
headless_push('uiconfirm', ['Set up Python tools' ell]);
headless_push('uiconfirm', 'Set up');
w.run();
results = add(results, 'Y7b taking the offer runs the set-up and fills the calibration window''s fields', ...
    strcmp(w.PythonField.Value, good_py) && strcmp(w.CheckoutField.Value, good_co) && ...
    strcmp(rabbit_reconstruction_tab.last_used_tool_path('pycamset_python'), good_py), ...
    sprintf('%s | %s', w.PythonField.Value, w.CheckoutField.Value));
clear w_cleanup

%% Y8 Check tools
close_app(a);
rabbit_reconstruction_tab.remember_tool_path('pycamset_python', '');
rabbit_reconstruction_tab.remember_tool_path('pycamset_checkout', '');
a = analyse_optical_mapping;
app_cleanup = onCleanup(@() close_app(a));
open_dataset(a, work, 'ds2');
btn = a.recon.ReconstructionCheckToolsButton;
n0 = count_offers();
feval(btn.ButtonPushedFcn, btn, []);
n1 = count_offers();
q = last_dialog('uiconfirm');
feval(btn.ButtonPushedFcn, btn, []);
n2 = count_offers();
results = add(results, 'Y8 Check tools with no pyCamSet Python offers the set-up, once per session', ...
    n1 == n0 + 1 && n2 == n1 && startsWith(q.message, 'Check tools: No Python for pyCamSet is set.') && ...
    contains(q.message, 'a run does not') && strcmp(q.answer, 'Not now'), sprintf('offers %d %d %d: %s', n0, n1, n2, q.message));
close_app(a);
rabbit_reconstruction_tab.remember_tool_path('pycamset_python', good_py);
rabbit_reconstruction_tab.remember_tool_path('pycamset_checkout', good_co);
a = analyse_optical_mapping;
app_cleanup = onCleanup(@() close_app(a));
open_dataset(a, work, 'ds3');
btn = a.recon.ReconstructionCheckToolsButton;
n0 = count_offers();
feval(btn.ButtonPushedFcn, btn, []);
results = add(results, 'Y8b with usable pyCamSet paths Check tools does not offer it', ...
    count_offers() == n0, sprintf('offers before %d, after %d', n0, count_offers()));

n_fail = 0;
for k = 1:numel(results)
    if results(k).ok, tag = 'PASS'; else, tag = 'FAIL'; n_fail = n_fail + 1; end
    fprintf('%s  %s  %s\n', tag, results(k).id, results(k).detail);
end
fprintf('%d of %d checks passed\n', numel(results) - n_fail, numel(results));
if n_fail > 0, error('probe_python_setup:Failed', '%d check(s) failed.', n_fail); end
fprintf('PROBE_OK probe_python_setup %d/0\n', numel(results));
end

function file = fake_script(folder, name, lines, result_json, code, pid_file)
%% A stand-in for setup_python.ps1/.sh: prints lines and a result line, or (with pid_file) waits
if nargin < 6, pid_file = ''; end
if ispc
    file = fullfile(folder, [name '.ps1']);
    body = '';
    if ~isempty(pid_file)
        body = sprintf('Set-Content -LiteralPath ''%s'' -Value $PID\r\n', pid_file);
    end
    for k = 1:numel(lines)
        body = [body sprintf('[Console]::Out.WriteLine(''%s'')\r\n', lines{k})]; %#ok<AGROW>
    end
    if ~isempty(pid_file)
        body = [body sprintf('& ping.exe -n 120 127.0.0.1 | Out-Null\r\n')];
    end
    if ~isempty(result_json)
        body = [body sprintf('[Console]::Out.WriteLine(''OM_PYTHON_SETUP_RESULT %s'')\r\n', result_json)];
    end
    body = [body sprintf('exit %d\r\n', code)];
else
    file = fullfile(folder, [name '.sh']);
    body = '';
    if ~isempty(pid_file)
        body = sprintf('echo $$ > ''%s''\n', pid_file);
    end
    for k = 1:numel(lines)
        body = [body sprintf('printf ''%%s\\n'' ''%s''\n', lines{k})]; %#ok<AGROW>
    end
    if ~isempty(pid_file)
        body = [body sprintf('sleep 120\n')];
    end
    if ~isempty(result_json)
        body = [body sprintf('printf ''%%s\\n'' ''OM_PYTHON_SETUP_RESULT %s''\n', result_json)];
    end
    body = [body sprintf('exit %d\n', code)];
end
write_text(file, body);
end

function [ok, info, text] = check_ok(python, checkout)
ok = true;
info = struct('ok', true, 'python', python, 'pycamset', checkout, 'failed', {{}});
text = 'OM_PYTHON_CHECK {}';
end

function [ok, info, text] = check_missing(python, checkout) %#ok<INUSD>
ok = false;
info = struct('ok', false, 'python', python, 'failed', {{'puzzle_board (the PuzzleBoardCube detector): ModuleNotFoundError'}});
text = 'FAILED puzzle_board';
end

function n = count_offers()
dl = getappdata(groot, 'om_headless_dialogs');
n = 0;
if ~isempty(dl), n = nnz(strcmp({dl.title}, 'pyCamSet Python')); end
end

function d = last_dialog(kind)
d = struct('kind', kind, 'title', '', 'message', '', 'answer', '');
dl = getappdata(groot, 'om_headless_dialogs');
if isempty(dl), return; end
k = find(strcmp({dl.kind}, kind), 1, 'last');
if ~isempty(k)
    d.title = char(dl(k).title);
    d.message = char(dl(k).message);
    if isfield(dl, 'answer'), d.answer = char(dl(k).answer); end
end
end

function tf = is_alert_after(q)
%% Whether an alert was recorded after the question q
dl = getappdata(groot, 'om_headless_dialogs');
k = find(strcmp({dl.kind}, 'uiconfirm') & strcmp({dl.message}, q.message), 1, 'last');
tf = any(strcmp({dl(k + 1:end).kind}, 'uialert'));
end

function ds = open_dataset(app, root, stem)
%% Bind the app to a dataset, as File > Load file does
ds = fullfile(root, [stem '.matom']);
app.file_info = struct('file', fullfile(root, [stem '.fits']), 'path', root, 'name', [stem '.fits'], 'type', '.fits');
app.recon.reconstruction_refresh();
end

function p = make_file(p)
if ~isfolder(fileparts(p)), mkdir(fileparts(p)); end
write_text(p, 'x');
end

function write_text(p, txt)
fid = fopen(p, 'w', 'n', 'UTF-8');
assert(fid >= 0, 'Could not write %s', p);
fwrite(fid, txt, 'char*1');
fclose(fid);
end

function results = add(results, id, ok, detail)
results(end+1) = struct('id', id, 'ok', logical(ok), 'detail', char(detail));
end

function noop(varargin)
end

function close_window(w)
if isvalid(w), w.close_window(); end
end

function close_app(app)
if isvalid(app), delete(app); end
end

function c = canon(p)
c = char(java.io.File(char(p)).getCanonicalPath());
end

function tidy(work, grp, env_names, env_before)
setappdata(groot, 'om_python_setup_hooks', []);
setappdata(groot, 'om_headless_cancel_after', []);
if ispref(grp), rmpref(grp); end
for k = 1:numel(env_names), setenv(env_names{k}, env_before{k}); end
if isfolder(work), rmdir(work, 's'); end
end
