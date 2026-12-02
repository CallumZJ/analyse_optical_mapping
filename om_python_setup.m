classdef om_python_setup
    %% File > Set up Python tools (calibration and reconstruction)...
    % Collin Snitchler
    % 27.11.2026
    % Sets up, or lets the user choose, the Python and pyCamSet checkout the
    % rig calibration uses (tool paths pycamset_python, pycamset_checkout).
    % Set up runs setup/setup_python.ps1 (Windows) or setup_python.sh
    % (macOS, Linux) as a separate process with a log; its last line,
    % OM_PYTHON_SETUP_RESULT {json}, gives the paths.
    % Tests: getappdata(groot, 'om_python_setup_hooks') may hold script and
    % check, used instead of the setup script and the import check.

    properties (Constant)
        MENU_TEXT = ['Set up Python tools (calibration and reconstruction)' char(8230)]
        SET_UP = 'Set up'
        USE_OWN = ['Use my own Python' char(8230)]
        NOT_NOW = 'Not now'
        OFFER = ['Set up Python tools' char(8230)]
        TITLE = 'Python tools'
    end

    methods (Static)

        function menu = attach_menu(app, file_menu)
            %% File > Set up Python tools..., right after Current app screenshot
            menu = findall(file_menu, 'Tag', 'PythonToolsSetupMenu');
            if ~isempty(menu), return; end
            menu = uimenu(file_menu, 'Text', om_python_setup.MENU_TEXT, 'Tag', 'PythonToolsSetupMenu', ...
                'Tooltip', {'Install or choose the Python, the conda environment and the packages that the rig calibration (pyCamSet) needs.'}, ...
                'MenuSelectedFcn', @(~, ~) om_python_setup.from_app(app));
            try
                % a menu lists its children last-made first: in the order shown
                kids = flipud(file_menu.Children);
                kids(kids == menu) = [];
                k = find(kids == findall(file_menu, 'Tag', 'CurrentAppScreenshotMenu'), 1);
                if ~isempty(k)
                    kids = [kids(1:k); menu; kids(k + 1:end)];
                    file_menu.Children = flipud(kids);
                end
            catch
                % left at the end of the menu
            end
        end

        function outcome = from_app(app)
            %% The menu item: through the Reconstruction tab, which knows its dataset and calibration window
            if isprop(app, 'recon') && ~isempty(app.recon) && ismethod(app.recon, 'reconstruction_python_setup')
                outcome = app.recon.reconstruction_python_setup();
            else
                outcome = om_python_setup.start(app.opticalmappingUIFigure, [], []);
            end
        end

        function outcome = start(fig, tab, dlg)
            %% Ask what to do, then do it
            % tab: the dataset's rabbit_reconstruction_tab ([] for none); dlg:
            % an open calibration window whose two fields are filled ([] for
            % none). outcome: choice, ok, python, checkout, log, message.
            if nargin < 2, tab = []; end
            if nargin < 3, dlg = []; end
            outcome = om_python_setup.no_outcome(om_python_setup.NOT_NOW);
            msg = sprintf(['Set up the Python version, the conda environment and the packages for calibration and ' ...
                'reconstruction? COLMAP and APDe-MVS are not included; install them separately (see the README''s ' ...
                '"Reconstruction tab setup" section).\n\n' ...
                '%s: installs or updates everything in its own environment, touches no other Python on this ' ...
                'computer and needs internet.\n' ...
                '%s: pick an existing Python or environment; the app checks it has what it needs.\n' ...
                '%s: nothing is installed; it can be done later from this menu, or the tools installed by hand.'], ...
                om_python_setup.SET_UP, om_python_setup.USE_OWN, om_python_setup.NOT_NOW);
            choice = uiconfirm(fig, msg, om_python_setup.TITLE, ...
                'Options', {om_python_setup.SET_UP, om_python_setup.USE_OWN, om_python_setup.NOT_NOW}, ...
                'DefaultOption', 1, 'CancelOption', 3);
            switch choice
                case om_python_setup.SET_UP
                    outcome = om_python_setup.run_setup(fig);
                case om_python_setup.USE_OWN
                    outcome = om_python_setup.use_own(fig);
                otherwise
                    return;
            end
            outcome.choice = choice;
            if outcome.ok
                lines = om_python_setup.apply(tab, dlg, outcome.python, outcome.checkout);
                outcome.message = strjoin(lines, newline);
                uialert(fig, outcome.message, om_python_setup.TITLE, 'Icon', 'success');
            elseif ~isempty(outcome.message)
                uialert(fig, outcome.message, om_python_setup.TITLE);
            end
        end

        function outcome = offer(fig, why, tab, dlg)
            %% At the point of need: say what is missing and offer the set-up
            if nargin < 3, tab = []; end
            if nargin < 4, dlg = []; end
            outcome = om_python_setup.no_outcome(om_python_setup.NOT_NOW);
            msg = sprintf(['%s\n\n%s sets up a Python with pyCamSet and its packages in an environment of its own, ' ...
                'or checks a Python you choose (also in File > %s).'], why, om_python_setup.OFFER, om_python_setup.MENU_TEXT);
            choice = uiconfirm(fig, msg, 'pyCamSet Python', 'Options', {om_python_setup.OFFER, om_python_setup.NOT_NOW}, ...
                'DefaultOption', 2, 'CancelOption', 2);
            if strcmp(choice, om_python_setup.OFFER)
                outcome = om_python_setup.start(fig, tab, dlg);
            end
        end

        function why = pycamset_problem(python, checkout, log_file)
            %% Why the pyCamSet Python and checkout cannot run the calibration ('' if they look usable)
            % Paths only, and the calibration log when given: an import
            % error there means the Python lacks a package.
            if nargin < 3, log_file = ''; end
            python = strtrim(char(python));
            checkout = strtrim(char(checkout));
            why = '';
            if isempty(python)
                why = 'No Python for pyCamSet is set.';
            elseif exist(python, 'file') ~= 2
                why = sprintf('The Python for pyCamSet was not found (%s).', python);
            elseif isempty(checkout)
                why = 'No pyCamSet checkout is set.';
            elseif ~isfolder(fullfile(checkout, 'pyCamSet'))
                why = sprintf('The pyCamSet checkout has no pyCamSet package folder (%s).', checkout);
            elseif ~isempty(log_file) && exist(log_file, 'file') == 2
                try
                    txt = fileread(log_file);
                catch
                    txt = '';
                end
                if contains(txt, 'ModuleNotFoundError') || contains(txt, 'No module named')
                    why = sprintf('The Python for pyCamSet lacks a package it needs (see %s).', log_file);
                end
            end
        end

        function lines = apply(tab, dlg, python, checkout)
            %% Fill the pyCamSet Python and checkout: preferences, dataset, calibration window
            % lines: what was set, for the message.
            rabbit_reconstruction_tab.remember_tool_path('pycamset_python', python);
            rabbit_reconstruction_tab.remember_tool_path('pycamset_checkout', checkout);
            lines = {'Set for the rig calibration (remembered on this computer):', ...
                ['pyCamSet Python: ' python], ['pyCamSet checkout: ' checkout]};
            try
                if isa(tab, 'rabbit_reconstruction_tab') && isvalid(tab)
                    tab.set_tool_path('pycamset_python', python);
                    tab.set_tool_path('pycamset_checkout', checkout);
                    lines{end + 1} = 'Also set for the dataset that is open.';
                end
            catch
                % the preferences are set; the dataset takes them when it is opened again
            end
            try
                if ~isempty(dlg) && isvalid(dlg) && ~isempty(dlg.PythonField) && isvalid(dlg.PythonField)
                    dlg.PythonField.Value = python;
                    dlg.CheckoutField.Value = checkout;
                end
            catch
                % no calibration window open
            end
        end

        function outcome = run_setup(fig, args)
            %% Run the setup script with a progress window; read its result line
            % args: extra script arguments (cell of char), e.g. {'-Locked'}.
            if nargin < 2, args = {}; end
            outcome = om_python_setup.no_outcome(om_python_setup.SET_UP);
            here = fileparts(mfilename('fullpath'));
            if ispc
                exe = 'powershell.exe';
                script = fullfile(here, 'setup', 'setup_python.ps1');
            else
                exe = '/bin/bash';
                script = fullfile(here, 'setup', 'setup_python.sh');
            end
            hooks = om_python_setup.hooks();
            if isfield(hooks, 'script') && ~isempty(hooks.script)
                script = char(hooks.script);
            end
            if ispc
                cmd = [{exe, '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', script}, args];
            else
                cmd = [{exe, script}, args];
            end
            [job, err] = om_python_setup.new_job('setup');
            if ~isempty(err)
                outcome.message = err;
                return;
            end
            outcome.log = job.log;
            [code, cancelled, err] = om_python_setup.run_job(fig, job, cmd, 'Setting up the Python tools', ...
                sprintf('Setting up the Python tools. The log: %s', job.log));
            text = om_python_setup.read_text(job.log);
            res = om_python_setup.result_of(text, 'OM_PYTHON_SETUP_RESULT ');
            if cancelled
                outcome.message = sprintf(['The set-up was cancelled. Run it again to finish it: it carries on ' ...
                    'from what is there.\nThe log: %s'], job.log);
            elseif ~isempty(err)
                outcome.message = sprintf('%s\nThe log: %s', err, job.log);
            elseif code == 0 && isstruct(res) && isfield(res, 'ok') && isequal(res.ok, true)
                outcome.ok = true;
                outcome.python = char(res.python);
                outcome.checkout = char(res.pycamset);
            else
                outcome.message = sprintf('The set-up failed (exit code %d). The log: %s\nIts last lines:\n%s', ...
                    code, job.log, om_python_setup.last_lines(text, 8));
            end
        end

        function outcome = use_own(fig)
            %% Choose a Python and a pyCamSet checkout; check that they work
            outcome = om_python_setup.no_outcome(om_python_setup.USE_OWN);
            if ispc
                filter = {'python.exe', 'Python (python.exe)'; '*.exe', 'Programs (*.exe)'};
            else
                filter = {'python*', 'Python (python*)'; '*', 'All files'};
            end
            [f, p] = uigetfile(filter, 'The Python to run pyCamSet with');
            if isequal(f, 0)
                return;
            end
            python = fullfile(p, f);
            checkout = uigetdir('', 'The pyCamSet checkout (the folder that holds the pyCamSet package)');
            if isequal(checkout, 0)
                return;
            end
            checkout = char(checkout);
            why = om_python_setup.pycamset_problem(python, checkout);
            if ~isempty(why)
                outcome.message = why;
                return;
            end
            [ok, info, text] = om_python_setup.check_python(fig, python, checkout);
            if ok
                outcome.ok = true;
                outcome.python = python;
                outcome.checkout = checkout;
            elseif isstruct(info) && isfield(info, 'failed') && ~isempty(info.failed)
                outcome.message = sprintf('This Python lacks what the calibration needs:\n%s', strjoin(cellstr(info.failed), newline));
            else
                outcome.message = sprintf('The check of this Python failed. Its last lines:\n%s', om_python_setup.last_lines(text, 8));
            end
        end

        function [ok, info, text] = check_python(fig, python, checkout)
            %% The import check of setup/om_python_check.py, with a progress window
            hooks = om_python_setup.hooks();
            if isfield(hooks, 'check') && ~isempty(hooks.check)
                [ok, info, text] = hooks.check(python, checkout);
                return;
            end
            ok = false;
            info = [];
            [job, err] = om_python_setup.new_job('check');
            if ~isempty(err)
                text = err;
                return;
            end
            script = fullfile(fileparts(mfilename('fullpath')), 'setup', 'om_python_check.py');
            [code, cancelled, err] = om_python_setup.run_job(fig, job, {python, '-I', script, '--checkout', checkout}, ...
                'Checking the Python', 'Checking that pyCamSet and its packages import with this Python.');
            text = om_python_setup.read_text(job.log);
            if ~isempty(err), text = [err newline text]; end
            info = om_python_setup.result_of(text, 'OM_PYTHON_CHECK ');
            ok = ~cancelled && code == 0 && isstruct(info) && isfield(info, 'ok') && isequal(info.ok, true);
        end

        function [code, cancelled, err] = run_job(fig, job, cmd, title, message)
            %% Run cmd (program and arguments) in the background; follow its log until it ends or Cancel
            code = -1;
            cancelled = false;
            [pid, err] = om_python_setup.spawn(job, cmd);
            if ~isempty(err), return; end
            dlg = uiprogressdlg(fig, 'Title', title, 'Message', message, 'Indeterminate', 'on', 'Cancelable', 'on');
            closer = onCleanup(@() close(dlg));
            polls = 0;
            while exist(job.exit_file, 'file') ~= 2
                if dlg.CancelRequested
                    om_python_setup.kill_tree(pid);
                    cancelled = true;
                    break;
                end
                polls = polls + 1;
                % every few seconds: a process that died without its exit file
                if mod(polls, 10) == 0 && ~om_python_setup.is_alive(pid) && exist(job.exit_file, 'file') ~= 2
                    pause(1);
                    if exist(job.exit_file, 'file') ~= 2
                        err = 'The set-up process ended without an exit code.';
                        break;
                    end
                end
                last = om_python_setup.last_lines(om_python_setup.read_text(job.log), 1);
                if ~isempty(last)
                    dlg.Message = sprintf('%s\n%s', message, last);
                end
                pause(0.5);
            end
            if ~cancelled && isempty(err)
                code = str2double(strtrim(om_python_setup.read_text(job.exit_file)));
                if isnan(code), code = -1; end
            end
            clear closer
            om_python_setup.remove_job_files(job);
        end

        function [job, err] = new_job(kind)
            %% The log and helper files of one run, in prefdir (else tempdir)
            err = '';
            stamp = char(datetime('now', 'Format', 'yyyyMMdd-HHmmss'));
            folder = fullfile(prefdir, 'om_python_setup');
            if ~isfolder(folder) && ~mkdir(folder)
                folder = fullfile(tempdir, 'om_python_setup');
                if ~isfolder(folder) && ~mkdir(folder)
                    job = struct();
                    err = sprintf('Could not make a folder for the log in %s.', tempdir);
                    return;
                end
            end
            base = fullfile(folder, sprintf('%s_%s', kind, stamp));
            k = 1;
            while exist([base '.log'], 'file') == 2
                k = k + 1;
                base = fullfile(folder, sprintf('%s_%s_%d', kind, stamp, k));
            end
            job = struct('log', [base '.log'], 'exit_file', [base '.exit'], ...
                'exit_tmp', [base '.exit.tmp'], 'launcher', '', 'starter', '');
            if ispc
                job.launcher = [base '_run.cmd'];
                job.starter = [base '_start.ps1'];
            else
                job.launcher = [base '_run.sh'];
            end
        end

        function [pid, err] = spawn(job, cmd)
            %% Start cmd detached: output into job.log, its exit code into job.exit_file
            pid = NaN;
            err = '';
            try
                if ispc
                    % Exit code echoed in brackets: "echo 3> file" would redirect stream 3
                    % Start-Process gives cmd.exe's process id, for Cancel
                    parts = cellfun(@(a) ['"' a '"'], cmd, 'UniformOutput', false);
                    om_python_setup.write_text(job.launcher, sprintf(['@echo off\r\n%s > "%s" 2>&1\r\n' ...
                        '(echo %%ERRORLEVEL%%)> "%s"\r\nmove /y "%s" "%s" > nul\r\n'], ...
                        strjoin(parts, ' '), job.log, job.exit_tmp, job.exit_tmp, job.exit_file));
                    q = @(s) strrep(s, '''', '''''');
                    om_python_setup.write_text(job.starter, sprintf(['$p = Start-Process -FilePath $env:ComSpec ' ...
                        '-ArgumentList ''/d /s /c ""%s""'' -WindowStyle Hidden -PassThru\r\n' ...
                        '[Console]::Out.WriteLine($p.Id)\r\n'], q(job.launcher)));
                    [s, out] = system(sprintf('powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%s"', job.starter));
                else
                    % sh runs the program and writes the exit code; set -m
                    % gives it a process group of its own, for Cancel
                    q = @(s) ['''' strrep(s, '''', '''\''''') ''''];
                    parts = cellfun(q, cmd, 'UniformOutput', false);
                    om_python_setup.write_text(job.launcher, sprintf(['#!/bin/sh\n%s > %s 2>&1\n' ...
                        'echo $? > %s && mv %s %s\n'], strjoin(parts, ' '), q(job.log), q(job.exit_tmp), ...
                        q(job.exit_tmp), q(job.exit_file)));
                    [s, out] = system(['/bin/bash -c ' q(['set -m; /bin/sh ' q(job.launcher) ' </dev/null >/dev/null 2>&1 & echo $!'])]);
                end
                tok = regexp(out, '(\d+)\s*$', 'tokens', 'once');
                if s ~= 0 || isempty(tok)
                    err = sprintf('The set-up could not be started: %s', strtrim(out));
                    return;
                end
                pid = str2double(tok{1});
            catch ME
                err = sprintf('The set-up could not be started: %s', ME.message);
            end
        end

        function tf = is_alive(pid)
            %% Whether the process pid still runs
            try
                if ispc
                    [~, out] = system(sprintf('tasklist /FI "PID eq %d" /NH', pid));
                    tf = ~isempty(regexp(out, sprintf('\\s%d\\s', pid), 'once'));
                else
                    tf = system(sprintf('kill -0 %d 2>/dev/null', pid)) == 0;
                end
            catch
                tf = true;   % not known: keep waiting for the exit file
            end
        end

        function kill_tree(pid)
            %% Stop pid and every process it started
            if isnan(pid), return; end
            if ispc
                system(sprintf('taskkill /PID %d /T /F >nul 2>&1', pid));
            else
                % the launcher leads its own process group (set -m): signal the group
                system(sprintf('kill -TERM -- -%d 2>/dev/null', pid));
                pause(1);
                system(sprintf('kill -KILL -- -%d 2>/dev/null', pid));
            end
        end

        function res = result_of(text, prefix)
            %% The JSON of the last line starting with prefix ([] if none)
            res = [];
            lines = regexp(text, '\r?\n', 'split');
            k = find(startsWith(lines, prefix), 1, 'last');
            if isempty(k), return; end
            try
                res = jsondecode(strtrim(extractAfter(lines{k}, strlength(prefix))));
            catch
                res = [];
            end
        end

        function t = last_lines(text, n)
            %% The last n non-empty lines of text, joined with newlines
            lines = regexp(char(text), '\r?\n|\r', 'split');
            lines = strtrim(lines);
            lines = lines(~cellfun(@isempty, lines));
            t = strjoin(lines(max(1, end - n + 1):end), newline);
        end

        function t = read_text(file)
            %% A file's text ('' when it cannot be read)
            t = '';
            try
                if exist(file, 'file') == 2
                    t = fileread(file);
                end
            catch
                t = '';
            end
        end

        function write_text(file, text)
            fid = fopen(file, 'w', 'n', 'UTF-8');
            if fid < 0
                error('analyse_om:PythonSetup:Write', 'Could not write %s.', file);
            end
            closer = onCleanup(@() fclose(fid));
            fwrite(fid, text, 'char');
        end

        function remove_job_files(job)
            %% The helper files of a run (the log is kept)
            names = {job.launcher, job.starter, job.exit_tmp, job.exit_file};
            for k = 1:numel(names)
                if ~isempty(names{k}) && exist(names{k}, 'file') == 2
                    delete(names{k});
                end
            end
        end

        function h = hooks()
            h = getappdata(groot, 'om_python_setup_hooks');
            if ~isstruct(h), h = struct(); end
        end

        function o = no_outcome(choice)
            o = struct('choice', choice, 'ok', false, 'python', '', 'checkout', '', 'log', '', 'message', '');
        end
    end
end
