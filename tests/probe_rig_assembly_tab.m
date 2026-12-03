function probe_rig_assembly_tab

%% Probe: the Assembly tab (swap the rig's stand-in parts for vendor models)
% Collin Snitchler
% 03.12.2026
% Checks:
%   A1  read_parts reads every row of vendor_parts.csv with its note, and
%       says when a download link is only a vendor's home page
%   A2  find_package finds the package from its inventor\<rig>.iam, with
%       its STEP assembly and guide; an .iam outside a package gives none
%   A3  parts_json lists only the parts that have a path
%   A4  swap_command and the Windows quoting: each argument arrives whole,
%       also with spaces, a trailing backslash, a quote or a percent sign
%   A5  read_result: ok with outputs, a failure's message, no file
%   A6  the tab: choosing the assembly fills STEP, guide, the parts and a
%       new output folder, and choosing it again resets them; the button
%       refuses a non-empty folder, a folder inside the package, a missing
%       model and a missing Python, and never starts a run then
%   A7  through the app: the Assembly tab sits right of
%       Reconstruction/Reprojection
%   A8  (only with OM_RIG_PYTHON) a real copy through the tab with one
%       vendor model, and Cancel stopping a second copy with its Inventor
% Usage (MATLAB_PREFDIR set to a throw-away folder):
%   OM_RIG_PACKAGE = the unzipped rig package (e.g. ...\public\v3.19)
%   OM_RIG_PYTHON  = (optional) a python.exe with pywin32 and pymupdf
%   OM_RIG_MODEL   = (optional, with OM_RIG_PYTHON) a vendor model for TR150_M-Step.ipt
%   matlab -batch "addpath('<repo>/tests'); probe_rig_assembly_tab"


%% Set up
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
package_folder = getenv('OM_RIG_PACKAGE');
assert(~isempty(package_folder) && isfile(fullfile(package_folder, 'vendor_parts.csv')), ...
    'Set OM_RIG_PACKAGE to an unzipped rig package.');
standins = jsondecode(fileread(fullfile(package_folder, 'inventor', 'standins.json')));
iam = fullfile(package_folder, 'inventor', standins.top);
n_fail = 0;

%% A1 the parts list
parts = rig_assembly_tab.read_parts(fullfile(package_folder, 'vendor_parts.csv'));
t = readtable(fullfile(package_folder, 'vendor_parts.csv'), 'TextType', 'char', 'VariableNamingRule', 'preserve');
has_note = ~cellfun(@isempty, {parts.note});
home = cellfun(@rig_assembly_tab.is_home_page, {parts.download});
n_rows = nnz(~cellfun(@isempty, cellstr(string(t.standin))));   % the rows this assembly has
n_fail = n_fail + check('A1', numel(parts) == n_rows && all(cellfun(@isempty, {parts.path})) ...
    && all(has_note(home)) && rig_assembly_tab.is_home_page('https://www.newport.com/') ...
    && ~rig_assembly_tab.is_home_page('https://www.thorlabs.com/thorproduct.cfm?partnumber=TR150/M'), ...
    sprintf('%d rows of %d; %d with a home-page link', numel(parts), n_rows, nnz(home)));

%% A2 the package
[found_package, step_file, guide_file] = rig_assembly_tab.find_package(iam);
no_package = rig_assembly_tab.find_package(fullfile(tempdir, 'x', 'y.iam'));
n_fail = n_fail + check('A2', strcmp(found_package, package_folder) && isfile(step_file) && isempty(no_package) ...
    && (isempty(guide_file) || isfile(guide_file)), sprintf('STEP %s, guide %s', step_file, guide_file));

%% A3 the named models
named = parts;
named(2).path = 'C:\cad\two.step';
named(5).path = 'C:\cad\five.zip';
decoded = jsondecode(rig_assembly_tab.parts_json(named));
n_fail = n_fail + check('A3', numel(fieldnames(decoded)) == 2 && strcmp(rig_assembly_tab.parts_json(parts), '{}'), ...
    rig_assembly_tab.parts_json(named));

%% A4 the command line
[exe, args] = rig_assembly_tab.swap_command('C:\py\python.exe', package_folder, 'p.json', 'C:\out', '', '', 'C:\out\log.txt');
[~, args_all] = rig_assembly_tab.swap_command('C:\py\python.exe', package_folder, 'p.json', 'C:\out', 's.stp', 'g.pdf', 'l.txt');
cases = {'C:\a b\c', 'D:\new\', 'x"y', '100% sure', ''};
round_trip = all(cellfun(@(a) isequal(string(argv_of(rig_assembly_tab.quote_argument(a))), string(a)), cases));
n_fail = n_fail + check('A4', strcmp(exe, 'C:\py\python.exe') && strcmp(args{1}, '-u') && any(strcmp(args, '--log')) ...
    && ~any(strcmp(args, '--step')) && any(strcmp(args_all, '--step')) ...
    && strcmp(args_all{find(strcmp(args_all, '--guide')) + 1}, 'g.pdf') && round_trip ...
    && strcmp(rig_assembly_tab.clean_folder(' D:\new\ '), 'D:\new'), rig_assembly_tab.command_line(cases));

%% A5 the result file
result_folder = tempname;
mkdir(result_folder);
[ok_none, ~, msg_none] = rig_assembly_tab.read_result(result_folder);
rig_assembly_tab.write_text_file(fullfile(result_folder, 'swap_result.json'), '{"ok": false, "error": "no Inventor"}');
[ok_fail, ~, msg_fail] = rig_assembly_tab.read_result(result_folder);
rig_assembly_tab.write_text_file(fullfile(result_folder, 'swap_result.json'), ...
    '{"ok": true, "outputs": {"assembly": "C:\\o\\inventor\\a.iam"}, "replaced": {}, "warnings": ["w1"], "notes": {"a": "n1"}}');
[ok_done, result, ~] = rig_assembly_tab.read_result(result_folder);
messages = rig_assembly_tab.result_messages(result);
rmdir(result_folder, 's');
n_fail = n_fail + check('A5', ~ok_none && ~isempty(msg_none) && ~ok_fail && strcmp(msg_fail, 'no Inventor') && ok_done ...
    && strcmp(result.outputs.assembly, 'C:\o\inventor\a.iam') && any(contains(messages, 'w1')) && any(contains(messages, 'n1')), ...
    strjoin(messages, ' | '));

%% A6 the tab
fig = uifigure('Visible', 'off');
close_fig = onCleanup(@() delete(fig));
tab = rig_assembly_tab(uitabgroup(fig));
tab.set_assembly(iam);
filled = size(tab.PartsTable.Data, 1) == numel(parts) && strcmp(tab.StepEditField.Value, step_file) ...
    && strcmp(tab.OutputEditField.Value, rig_assembly_tab.default_output(package_folder)) ...
    && ~rig_assembly_tab.is_inside(tab.OutputEditField.Value, package_folder);
tab.StepEditField.Value = 'C:\other\package.stp';           % a second package chosen: its own STEP replaces this
tab.set_assembly(iam);
reset_ok = strcmp(tab.StepEditField.Value, step_file);

tab.PythonEditField.Value = '';
tab.OutputEditField.Value = tempname;
tab.CopyAndReassembleButtonPushed();
msg_python = tab.StatusLabel.Text;
tab.PythonEditField.Value = fullfile(matlabroot, 'bin', 'matlab.exe');   % any existing file: the next checks fail first, so it is never run
non_empty = tempname;
mkdir(non_empty);
fclose(fopen(fullfile(non_empty, 'x.txt'), 'w'));
tab.OutputEditField.Value = non_empty;
tab.CopyAndReassembleButtonPushed();
msg_non_empty = tab.StatusLabel.Text;
tab.OutputEditField.Value = fullfile(package_folder, 'copy_here');
tab.CopyAndReassembleButtonPushed();
msg_inside = tab.StatusLabel.Text;
tab.OutputEditField.Value = tempname;
tab.parts(1).path = fullfile(tempdir, 'no_such_model.step');
tab.CopyAndReassembleButtonPushed();
msg_missing = tab.StatusLabel.Text;
rmdir(non_empty, 's');
n_fail = n_fail + check('A6', filled && reset_ok && contains(msg_python, 'python.exe') && contains(msg_non_empty, 'not empty') ...
    && contains(msg_inside, 'outside the package') && contains(msg_missing, parts(1).part_number) ...
    && isempty(tab.swap_process) && ~isfolder(fullfile(package_folder, 'copy_here')), ...
    sprintf('"%s" / "%s" / "%s" / "%s"', msg_python, msg_non_empty, msg_inside, msg_missing));
clear close_fig

%% A7 the tab in the app
app = analyse_optical_mapping();
close_app = onCleanup(@() delete(app));
titles = arrayfun(@(c) c.Title, app.TabGroup.Children, 'UniformOutput', false);
k_recon = find(strcmp(titles, 'Reconstruction/Reprojection'));
k_assembly = find(strcmp(titles, 'Assembly'));
n_fail = n_fail + check('A7', ~isempty(k_recon) && ~isempty(k_assembly) && k_assembly == k_recon + 1 ...
    && isa(app.recon.assembly, 'rig_assembly_tab'), strjoin(titles, ' | '));
clear close_app

%% A8 a real copy, and Cancel (only with OM_RIG_PYTHON)
python = getenv('OM_RIG_PYTHON');
model = getenv('OM_RIG_MODEL');
if ~isempty(python) && ~isempty(model)
    fig = uifigure('Visible', 'off');
    close_fig = onCleanup(@() delete(fig));
    tab = rig_assembly_tab(uitabgroup(fig));
    tab.set_assembly(iam);
    tab.PythonEditField.Value = python;
    tab.parts = rig_assembly_tab.read_parts(fullfile(package_folder, 'vendor_parts.csv'));
    tab.parts(strcmp({tab.parts.file}, 'TR150_M-Step.ipt')).path = model;
    out_folder = [tempname ' with spaces'];
    tab.OutputEditField.Value = out_folder;
    tab.CopyAndReassembleButtonPushed();
    wait_for(tab, 1200);
    done_ok = isfile(tab.NewAssemblyEditField.Value) && isfile(tab.NewStepEditField.Value) ...
        && isfile(tab.NewGuideEditField.Value) && contains(tab.StatusLabel.Text, 'Done');

    inventors_before = inventor_pids();
    tab.OutputEditField.Value = tempname;
    tab.CopyAndReassembleButtonPushed();
    t0 = tic;                                  % cancel as soon as the copy's own Inventor runs
    while isempty(setdiff(inventor_pids(), inventors_before)) && toc(t0) < 120
        pause(0.5);
    end
    started = ~isempty(setdiff(inventor_pids(), inventors_before));
    tab.CancelButtonPushed();
    pause(10);
    left_over = setdiff(inventor_pids(), inventors_before);
    n_fail = n_fail + check('A8', done_ok && started && isempty(tab.swap_process) && isempty(left_over) ...
        && contains(tab.StatusLabel.Text, 'Cancelled'), sprintf('%s; Inventor left after Cancel: %d', ...
        tab.NewAssemblyEditField.Value, numel(left_over)));
    clear close_fig
else
    fprintf('SKIP A8  set OM_RIG_PYTHON and OM_RIG_MODEL to run it\n');
end

%% Report
if n_fail
    error('probe_rig_assembly_tab: %d check(s) failed', n_fail);
end
fprintf('probe_rig_assembly_tab: all checks passed\n');
end


function bad = check(id, ok, detail)
% Print one check's result; 1 if it failed
if ok
    fprintf('PASS %s  %s\n', id, detail);
    bad = 0;
else
    fprintf('FAIL %s  %s\n', id, detail);
    bad = 1;
end
end


function arg = argv_of(quoted)
% How a Windows program reads one quoted argument back (CommandLineToArgvW rules)
arg = '';
k = 2;                                 % after the opening quote
while k <= numel(quoted)
    n_slash = 0;
    while quoted(k) == '\'
        n_slash = n_slash + 1;
        k = k + 1;
    end
    if quoted(k) == '"'
        arg = [arg repmat('\', 1, floor(n_slash / 2))]; %#ok<AGROW>
        if mod(n_slash, 2) == 1
            arg = [arg '"']; %#ok<AGROW>
            k = k + 1;
        else
            return                     % the closing quote
        end
    else
        arg = [arg repmat('\', 1, n_slash) quoted(k)]; %#ok<AGROW>
        k = k + 1;
    end
end
end


function wait_for(tab, seconds)
% Wait until the running copy has ended (the timer fires while we pause)
t0 = tic;
while ~isempty(tab.swap_process) && toc(t0) < seconds
    pause(2);
end
end


function pids = inventor_pids()
% The process ids of every Inventor.exe running now
[~, out] = system('tasklist /FI "IMAGENAME eq Inventor.exe" /FO CSV /NH');
tokens = regexp(out, '"Inventor\.exe","(\d+)"', 'tokens');
pids = cellfun(@(c) str2double(c{1}), tokens);
end
