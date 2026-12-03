classdef rig_assembly_tab < handle

%% Assembly tab: put the vendors' own CAD models into a copy of the rig
% Collin Snitchler
% 03.12.2026
%
% The rig published with the paper is an Autodesk Inventor assembly in
% which every bought part (posts, rails, mirrors, camera, ...) is a
% stand-in: a plain block with the part's outer size, because the vendors'
% CAD models may not be shared. On this tab a user names the vendor models
% they have downloaded (a bought part left empty keeps its stand-in) and
% presses "Copy and re-assemble". That makes a NEW folder holding
%   inventor\  a copy of the assembly with the vendor models in place,
%   step\      the same assembly as a STEP file (if a STEP file is given),
%   guide\     a copy of the assembly guide whose first page lists which
%              bought parts are vendor models (if a guide is given),
% and shows their paths, each with a Copy path button. The published files
% are never changed.
%
% The work is done by the package's own swap_vendor_parts.py, run in the
% background with the Python chosen on the tab. It needs Windows, Autodesk
% Inventor (run hidden; an Inventor that is already open is not touched)
% and Python with pywin32 and pymupdf. rabbit_reconstruction_ui makes this
% tab, to the right of Reconstruction/Reprojection. Paths are remembered in
% the MATLAB preferences (group analyse_optical_mapping_assembly), never in
% the repository.
%
% Words used here:
%   bought part   one row of vendor_parts.csv (and of the table)
%   stand-in      the plain block for a bought part in the published rig
%   vendor model  the CAD file a user downloads for a bought part
%   re-assemble   one run of swap_vendor_parts.py into a new folder
%
% Inputs:
% tab_group: the app's TabGroup (rig_assembly_tab(tab_group))
%
% Test: tests/probe_rig_assembly_tab.m


    %% Components
    properties (Access = public)
        AssemblyTab                 matlab.ui.container.Tab
        GridLayout                  matlab.ui.container.GridLayout
        IntroLabel                  matlab.ui.control.Label
        AssemblyEditField           matlab.ui.control.EditField
        StepEditField               matlab.ui.control.EditField
        GuideEditField              matlab.ui.control.EditField
        PythonEditField             matlab.ui.control.EditField
        OutputEditField             matlab.ui.control.EditField
        PartsTable                  matlab.ui.control.Table
        CheckPythonButton           matlab.ui.control.Button
        CancelButton                matlab.ui.control.Button
        CopyAndReassembleButton     matlab.ui.control.Button
        StatusLabel                 matlab.ui.control.Label
        NewAssemblyEditField        matlab.ui.control.EditField
        NewStepEditField            matlab.ui.control.EditField
        NewGuideEditField           matlab.ui.control.EditField
        MessagesTextArea            matlab.ui.control.TextArea
    end

    %% State the test reads
    properties (Access = public)
        parts = struct([])      % the bought parts (read_parts), each with the vendor model named for it
        swap_process = []       % the running re-assemble (a .NET Process), empty when none
    end

    %% Other state
    properties (Access = private)
        package_folder = ''     % the published package (holds vendor_parts.csv)
        swap_timer = []         % calls check_swap every TIMER_PERIOD_S
        run_folder = ''         % the new folder of the last re-assemble
        log_file = ''           % its swap_log.txt
        last_log = ''           % the last log line seen
        last_change = []        % tic of when last_log last changed (for the stall hint)
    end

    %% Times
    properties (Constant)
        TIMER_PERIOD_S = 2      % how often the running re-assemble is checked
        STALL_LIMIT_S = 180     % no new log line for this long: say Inventor may be waiting for a dialog
        CANCEL_WAIT_MS = 30000  % after Cancel, how long the script gets to close Inventor before it is stopped
        PYTHON_CHECK_S = 60     % Check Python gives up after this long
    end


    methods (Access = public)

        function obj = rig_assembly_tab(tab_group)
            %% Make the tab and its components
            obj.AssemblyTab = uitab(tab_group);
            obj.AssemblyTab.Title = 'Assembly';
            % Closing the app stops a running re-assemble and its hidden Inventor
            addlistener(obj.AssemblyTab, 'ObjectBeingDestroyed', @(~, ~) obj.stop_swap());

            obj.GridLayout = uigridlayout(obj.AssemblyTab);
            obj.GridLayout.ColumnWidth = {175, '1x', 95, 95};
            obj.GridLayout.RowHeight = {62, 24, 24, 24, 24, 24, '1x', 28, 36, 24, 24, 24, 80};
            row = 1;

            % Introduction
            obj.IntroLabel = uilabel(obj.GridLayout, 'WordWrap', 'on', 'Text', rig_assembly_tab.intro_text(''));
            obj.IntroLabel.Layout.Row = row;
            obj.IntroLabel.Layout.Column = [1 4];
            row = row + 1;

            % Input paths
            obj.AssemblyEditField = obj.path_row(row, 'Rig assembly (Inventor .iam)', 'assembly', ...
                {'*.iam', 'Inventor assembly (*.iam)'}, ...
                ['The .iam in the inventor folder of the rig package you unzipped (keep the whole folder). ' ...
                'Choosing it fills in the fields below and the list of bought parts.']);
            row = row + 1;
            obj.StepEditField = obj.path_row(row, 'Rig assembly (STEP)', 'step', ...
                {'*.stp;*.step', 'STEP (*.stp, *.step)'}, ...
                ['The STEP file of the rig in the package''s step folder. When given, the new assembly is also ' ...
                'saved as STEP (a STEP file cannot be edited, so it is written again from the new assembly).']);
            row = row + 1;
            obj.GuideEditField = obj.path_row(row, 'Assembly guide (PDF)', 'guide', {'*.pdf', 'PDF (*.pdf)'}, ...
                'The package''s guide\assembly_guide.pdf. When given, a copy with a parts page goes into the new folder.');
            row = row + 1;
            obj.PythonEditField = obj.path_row(row, 'Python (python.exe)', 'python', {'*.exe', 'python.exe'}, ...
                ['A Python 3 with pywin32 and pymupdf (python -m pip install --user pywin32 pymupdf). ' ...
                'Check Python tests it.']);
            row = row + 1;
            obj.OutputEditField = obj.folder_row(row, 'New folder for the copy', ...
                'A folder that does not exist yet, or is empty, outside the package. The package is never changed.');
            row = row + 1;

            % The bought parts
            obj.PartsTable = uitable(obj.GridLayout);
            obj.PartsTable.Layout.Row = row;
            obj.PartsTable.Layout.Column = [1 4];
            obj.PartsTable.ColumnName = {'Vendor', 'Part number', 'Item', 'Note', 'Vendor model file (empty = stand-in)'};
            obj.PartsTable.ColumnWidth = {140, 120, 230, 200, 'auto'};
            obj.PartsTable.ColumnEditable = [false false false false true];
            obj.PartsTable.CellEditCallback = @(src, event) obj.PartsTableCellEdit(event);
            obj.PartsTable.Tooltip = ['Double-click a cell in the last column to type a path, ' ...
                'or select rows and use Browse for selected.'];
            row = row + 1;

            % Buttons under the table
            button_grid = uigridlayout(obj.GridLayout, [1 7], 'Padding', [0 0 0 0]);
            button_grid.Layout.Row = row;
            button_grid.Layout.Column = [1 4];
            button_grid.ColumnWidth = {150, 105, 140, 105, '1x', 80, 165};
            uibutton(button_grid, 'Text', 'Browse for selected', ...
                'Tooltip', 'Choose the vendor model file for each selected row.', ...
                'ButtonPushedFcn', @(src, event) obj.BrowseForSelectedButtonPushed());
            uibutton(button_grid, 'Text', 'Clear selected', 'Tooltip', 'Selected rows go back to stand-ins.', ...
                'ButtonPushedFcn', @(src, event) obj.ClearSelectedButtonPushed());
            uibutton(button_grid, 'Text', 'Open download page', ...
                'Tooltip', ['Open the vendor''s page for the selected bought part (some vendors only give their ' ...
                'home page: search for the part number there).'], ...
                'ButtonPushedFcn', @(src, event) obj.OpenDownloadPageButtonPushed());
            obj.CheckPythonButton = uibutton(button_grid, 'Text', 'Check Python', ...
                'Tooltip', 'Test that this Python has pywin32 and pymupdf.', ...
                'ButtonPushedFcn', @(src, event) obj.CheckPythonButtonPushed());
            uilabel(button_grid, 'Text', '');   % spacer
            obj.CancelButton = uibutton(button_grid, 'Text', 'Cancel', 'Enable', 'off', ...
                'Tooltip', 'Stop the running re-assemble (its hidden Inventor is closed too).', ...
                'ButtonPushedFcn', @(src, event) obj.CancelButtonPushed());
            obj.CopyAndReassembleButton = uibutton(button_grid, 'Text', 'Copy and re-assemble', 'FontWeight', 'bold', ...
                'Tooltip', 'Make the new folder, with the vendor models in place of their stand-ins.', ...
                'ButtonPushedFcn', @(src, event) obj.CopyAndReassembleButtonPushed());
            row = row + 1;

            % Status line
            obj.StatusLabel = uilabel(obj.GridLayout, 'WordWrap', 'on', 'Text', '');
            obj.StatusLabel.Layout.Row = row;
            obj.StatusLabel.Layout.Column = [1 4];
            row = row + 1;

            % The new files, each with a Copy path button
            obj.NewAssemblyEditField = obj.result_row(row, 'New assembly (Inventor)');
            row = row + 1;
            obj.NewStepEditField = obj.result_row(row, 'New assembly (STEP)');
            row = row + 1;
            obj.NewGuideEditField = obj.result_row(row, 'New assembly guide');
            row = row + 1;

            % Warnings and notes, and the buttons to open the new folder and the log
            obj.MessagesTextArea = uitextarea(obj.GridLayout, 'Editable', 'off', ...
                'Value', {'Warnings and notes from the last re-assemble appear here.'});
            obj.MessagesTextArea.Layout.Row = row;
            obj.MessagesTextArea.Layout.Column = [1 3];
            open_grid = uigridlayout(obj.GridLayout, [2 1], 'Padding', [0 0 0 0]);
            open_grid.Layout.Row = row;
            open_grid.Layout.Column = 4;
            uibutton(open_grid, 'Text', 'Open folder', 'ButtonPushedFcn', @(src, event) obj.open_path(obj.run_folder));
            uibutton(open_grid, 'Text', 'Open log', 'ButtonPushedFcn', @(src, event) obj.open_path(obj.log_file));

            obj.restore_paths();
        end

        function set_assembly(obj, iam)
            %% Use the package that holds iam: fill in the STEP file, the guide, the bought parts and a new folder
            obj.AssemblyEditField.Value = iam;
            obj.clear_results();
            [obj.package_folder, step_file, guide_file] = rig_assembly_tab.find_package(iam);
            if isempty(obj.package_folder)
                obj.parts = struct([]);
                obj.PartsTable.Data = {};
                obj.show_status(['This .iam is not in an unzipped rig package: its folder''s parent needs ' ...
                    'vendor_parts.csv, and its own folder standins.json. Choose the .iam in the package''s ' ...
                    'inventor folder.'], true);
                return
            end
            obj.StepEditField.Value = step_file;
            obj.GuideEditField.Value = guide_file;
            obj.OutputEditField.Value = rig_assembly_tab.default_output(obj.package_folder);
            obj.IntroLabel.Text = rig_assembly_tab.intro_text(rig_assembly_tab.inventor_version(obj.package_folder));

            % The bought parts, with the vendor models named last time
            saved = obj.get_pref('parts', struct());
            obj.parts = rig_assembly_tab.read_parts(fullfile(obj.package_folder, 'vendor_parts.csv'));
            for i = 1:numel(obj.parts)
                key = rig_assembly_tab.pref_key(obj.parts(i).file);
                if isstruct(saved) && isfield(saved, key)
                    obj.parts(i).path = saved.(key);
                end
            end
            obj.show_parts();
            obj.set_pref('assembly', iam);
            obj.show_status(sprintf(['%d bought parts. Name the vendor models you have, ' ...
                'then Copy and re-assemble.'], numel(obj.parts)), false);
        end


        %% Callbacks
        function CopyAndReassembleButtonPushed(obj)
            % Check the inputs, then run swap_vendor_parts.py in the background
            if ~isempty(obj.swap_process)
                obj.show_status('A re-assemble is still running; wait for it or press Cancel.', true);
                return
            end
            [ok, msg] = obj.check_inputs();
            if ok
                [ok, msg] = rig_assembly_tab.check_python(strtrim(obj.PythonEditField.Value));
            end
            if ~ok
                obj.show_status(msg, true);
                return
            end

            % The new folder, and the list of vendor models for the script
            out_folder = rig_assembly_tab.clean_folder(obj.OutputEditField.Value);
            try
                if ~exist(out_folder, 'dir')
                    mkdir(out_folder);
                end
            catch err
                obj.show_status(['Could not make the folder ' out_folder ': ' err.message], true);
                return
            end
            model_rows = obj.parts(~cellfun(@isempty, {obj.parts.path}));
            parts_file = fullfile(out_folder, 'swap_parts.json');
            rig_assembly_tab.write_text_file(parts_file, rig_assembly_tab.parts_json(model_rows));

            % Start the script
            obj.clear_results();
            obj.run_folder = out_folder;
            obj.log_file = fullfile(out_folder, 'swap_log.txt');
            [exe, args] = rig_assembly_tab.swap_command(strtrim(obj.PythonEditField.Value), obj.package_folder, ...
                parts_file, out_folder, strtrim(obj.StepEditField.Value), strtrim(obj.GuideEditField.Value), ...
                obj.log_file);
            try
                obj.swap_process = rig_assembly_tab.start_hidden(exe, args);
            catch err
                obj.swap_process = [];
                obj.show_status(['Could not start Python: ' err.message], true);
                return
            end
            obj.CopyAndReassembleButton.Enable = 'off';
            obj.CancelButton.Enable = 'on';
            obj.show_status(sprintf(['Copying the rig and putting in %d vendor model(s) in a hidden Inventor. ' ...
                'This takes a few minutes; you can keep using the app.'], numel(model_rows)), false);
            obj.last_log = '';
            obj.last_change = [];
            obj.swap_timer = timer('ExecutionMode', 'fixedSpacing', 'Period', rig_assembly_tab.TIMER_PERIOD_S, ...
                'TimerFcn', @(~, ~) obj.check_swap());
            start(obj.swap_timer);
        end

        function CancelButtonPushed(obj)
            % Stop the running re-assemble (the script, and the hidden Inventor it started)
            if isempty(obj.swap_process)
                return
            end
            obj.stop_swap();
            obj.finish_run();
            obj.OutputEditField.Value = rig_assembly_tab.default_output(obj.package_folder);
            obj.show_status(['Cancelled. ' obj.run_folder ' holds an unfinished copy you can delete; ' ...
                'the next one goes into a new folder.'], true);
        end

        function CheckPythonButtonPushed(obj)
            % Test the chosen Python for pywin32 and pymupdf
            [ok, msg] = rig_assembly_tab.check_python(strtrim(obj.PythonEditField.Value));
            obj.show_status(msg, ~ok);
        end

        function BrowseForSelectedButtonPushed(obj)
            % One file dialog per selected row; Cancel skips that row only
            for i = obj.selected_rows()
                [file_name, folder] = uigetfile({'*.step;*.stp;*.ipt;*.iam;*.zip', ...
                    'Vendor model (STEP, Inventor or zip)'}, ['Vendor model for ' obj.parts(i).part_number]);
                if ~isequal(file_name, 0)
                    obj.parts(i).path = fullfile(folder, file_name);
                end
            end
            obj.parts_changed();
        end

        function ClearSelectedButtonPushed(obj)
            for i = obj.selected_rows()
                obj.parts(i).path = '';
            end
            obj.parts_changed();
        end

        function OpenDownloadPageButtonPushed(obj)
            for i = obj.selected_rows()
                if ~isempty(obj.parts(i).download)
                    web(obj.parts(i).download, '-browser');
                end
            end
        end

        function PartsTableCellEdit(obj, event)
            obj.parts(event.Indices(1)).path = strtrim(char(event.NewData));
            obj.parts_changed();
        end
    end


    methods (Access = private)

        %% Layout helpers
        function edit_field = path_row(obj, row, label_text, key, file_filter, tip)
            % A label, an edit field and a Browse button for a file
            edit_field = obj.labelled_field(row, label_text, tip);
            edit_field.ValueChangedFcn = @(src, event) obj.path_changed(key, src.Value);
            button = uibutton(obj.GridLayout, 'Text', 'Browse');
            button.Layout.Row = row;
            button.Layout.Column = 4;
            button.ButtonPushedFcn = @(src, event) obj.browse_file(edit_field, key, file_filter);
        end

        function edit_field = folder_row(obj, row, label_text, tip)
            % A label, an edit field and a Browse button for a folder
            edit_field = obj.labelled_field(row, label_text, tip);
            edit_field.ValueChangedFcn = @(src, event) obj.clear_results();
            button = uibutton(obj.GridLayout, 'Text', 'Browse');
            button.Layout.Row = row;
            button.Layout.Column = 4;
            button.ButtonPushedFcn = @(src, event) obj.browse_folder(edit_field);
        end

        function edit_field = result_row(obj, row, label_text)
            % A label, a read-only path and a Copy path button
            edit_field = obj.labelled_field(row, label_text, '');
            edit_field.Editable = 'off';
            button = uibutton(obj.GridLayout, 'Text', 'Copy path');
            button.Layout.Row = row;
            button.Layout.Column = 4;
            button.ButtonPushedFcn = @(src, event) obj.copy_to_clipboard(edit_field);
        end

        function edit_field = labelled_field(obj, row, label_text, tip)
            label = uilabel(obj.GridLayout, 'Text', label_text);
            label.Layout.Row = row;
            label.Layout.Column = 1;
            edit_field = uieditfield(obj.GridLayout, 'text', 'Tooltip', tip);
            edit_field.Layout.Row = row;
            edit_field.Layout.Column = [2 3];
        end

        %% Inputs
        function browse_file(obj, edit_field, key, file_filter)
            [file_name, folder] = uigetfile(file_filter, 'Choose a file', rig_assembly_tab.start_folder(edit_field.Value));
            if isequal(file_name, 0)
                return
            end
            edit_field.Value = fullfile(folder, file_name);
            obj.path_changed(key, edit_field.Value);
        end

        function browse_folder(obj, edit_field)
            folder = uigetdir(rig_assembly_tab.start_folder(edit_field.Value), 'Choose a new, empty folder for the copy');
            if isequal(folder, 0)
                return
            end
            edit_field.Value = folder;
            obj.clear_results();
        end

        function path_changed(obj, key, value)
            value = strtrim(value);
            if strcmp(key, 'assembly') && ~isempty(value)
                obj.set_assembly(value);
                return
            end
            obj.clear_results();
            obj.set_pref(key, value);
        end

        function parts_changed(obj)
            % After a vendor model was named or cleared: show it, forget old results, remember it
            obj.show_parts();
            obj.clear_results();
            saved = struct();
            for i = 1:numel(obj.parts)
                if ~isempty(obj.parts(i).path)
                    saved.(rig_assembly_tab.pref_key(obj.parts(i).file)) = obj.parts(i).path;
                end
            end
            obj.set_pref('parts', saved);
        end

        function show_parts(obj)
            if isempty(obj.parts)
                obj.PartsTable.Data = {};
                return
            end
            obj.PartsTable.Data = [{obj.parts.vendor}' {obj.parts.part_number}' {obj.parts.item}' ...
                {obj.parts.note}' {obj.parts.path}'];
        end

        function rows = selected_rows(obj)
            rows = [];
            if ~isempty(obj.PartsTable.Selection)
                rows = unique(obj.PartsTable.Selection(:, 1))';
            end
            if isempty(rows)
                obj.show_status('Select one or more bought parts in the table first.', true);
            end
        end

        function [ok, msg] = check_inputs(obj)
            %% Everything the script needs, checked before it starts
            ok = false;
            iam = strtrim(obj.AssemblyEditField.Value);
            if isempty(iam) || ~isfile(iam) || isempty(obj.package_folder)
                msg = ['First choose the rig assembly: the .iam in the inventor folder of the rig package ' ...
                    'you unzipped (the whole unzipped folder is needed, not the .iam alone).'];
                return
            end
            if ~isfile(fullfile(obj.package_folder, 'swap_vendor_parts.py'))
                msg = 'This package has no swap_vendor_parts.py; download the current package.';
                return
            end
            out_folder = rig_assembly_tab.clean_folder(obj.OutputEditField.Value);
            if isempty(out_folder)
                msg = 'Choose a new folder for the copy.';
                return
            end
            if exist(out_folder, 'dir')
                listing = dir(out_folder);
                entries = setdiff({listing.name}, {'.', '..'});
                if ~isempty(entries)
                    msg = 'The folder for the copy is not empty; choose a new one.';
                    return
                end
            end
            if rig_assembly_tab.is_inside(out_folder, obj.package_folder)
                msg = 'Put the copy outside the package folder (the package is never changed).';
                return
            end
            for value = {strtrim(obj.StepEditField.Value), strtrim(obj.GuideEditField.Value)}
                if ~isempty(value{1}) && ~isfile(value{1})
                    msg = sprintf('%s was not found.', value{1});
                    return
                end
            end
            missing = {};
            for i = 1:numel(obj.parts)
                if ~isempty(obj.parts(i).path) && ~isfile(obj.parts(i).path)
                    missing{end + 1} = obj.parts(i).part_number; %#ok<AGROW>
                end
            end
            if ~isempty(missing)
                msg = ['These vendor model files were not found: ' strjoin(missing, ', ')];
                return
            end
            ok = true;
            msg = '';
        end

        %% The running re-assemble
        function check_swap(obj)
            % Timer callback: show progress; when the script has ended, show what it made
            if ~isvalid(obj) || ~isvalid(obj.StatusLabel)
                return      % the app was closed while the timer was due
            end
            running = false;
            try
                running = ~isempty(obj.swap_process) && ~obj.swap_process.HasExited;
            catch
                % HasExited throws once the process object is gone: count that as ended
            end
            last_line = rig_assembly_tab.last_line(obj.log_file);
            if running
                obj.show_progress(last_line);
                return
            end
            obj.finish_run();
            [ok, result, msg] = rig_assembly_tab.read_result(obj.run_folder);
            if ~ok
                obj.show_status(['Copy and re-assemble failed: ' msg], true);
                obj.MessagesTextArea.Value = rig_assembly_tab.log_tail(obj.log_file, 15);
                obj.OutputEditField.Value = rig_assembly_tab.default_output(obj.package_folder);   % for the next try
                return
            end
            obj.NewAssemblyEditField.Value = rig_assembly_tab.output_path(result, 'assembly');
            obj.NewStepEditField.Value = rig_assembly_tab.output_path(result, 'step');
            obj.NewGuideEditField.Value = rig_assembly_tab.output_path(result, 'guide');
            obj.MessagesTextArea.Value = rig_assembly_tab.result_messages(result);
            n_models = 0;
            if isfield(result, 'replaced') && isstruct(result.replaced)
                n_models = numel(fieldnames(result.replaced));
            end
            n_warnings = numel(rig_assembly_tab.as_cell(rig_assembly_tab.field_or(result, 'warnings', {})));
            if n_warnings
                obj.show_status(sprintf(['Done: %d vendor model(s) put in, with %d warning(s) below. ' ...
                    'Check them before using the copy.'], n_models, n_warnings), true);
            else
                obj.show_status(sprintf('Done: %d vendor model(s) put in.', n_models), false);
            end
        end

        function show_progress(obj, last_line)
            % The script's last log line; after STALL_LIMIT_S without a new one, a hint
            if ~strcmp(last_line, obj.last_log) || isempty(obj.last_change)
                obj.last_log = last_line;
                obj.last_change = tic;
            end
            quiet_s = toc(obj.last_change);
            if quiet_s > rig_assembly_tab.STALL_LIMIT_S
                obj.show_status(sprintf(['No progress for %d min (last: %s). Inventor may be waiting for a ' ...
                    'dialog it cannot show (licence or sign-in): press Cancel, start Inventor once by hand, ' ...
                    'close it, and try again.'], round(quiet_s / 60), last_line), true);
            elseif ~isempty(last_line)
                obj.show_status(['Working: ' last_line], false);
            end
        end

        function stop_swap(obj)
            % Stop the timer and end the script (Cancel, or the app closing). The script watches for the
            % file swap_cancel and then closes the hidden Inventor it started. Inventor is started through
            % COM, so it is not in the script's process tree: if the script has not ended after
            % CANCEL_WAIT_MS, it is stopped by force, and so is the Inventor whose PID it wrote down.
            if ~isempty(obj.swap_timer) && isvalid(obj.swap_timer)
                stop(obj.swap_timer);
                delete(obj.swap_timer);
            end
            obj.swap_timer = [];
            if isempty(obj.swap_process)
                return
            end
            try
                if ~obj.swap_process.HasExited
                    rig_assembly_tab.write_text_file(fullfile(obj.run_folder, 'swap_cancel'), '');
                    obj.swap_process.WaitForExit(rig_assembly_tab.CANCEL_WAIT_MS);
                end
                if ~obj.swap_process.HasExited
                    system(sprintf('taskkill /PID %d /T /F >nul 2>&1', obj.swap_process.Id));
                    pid_file = fullfile(obj.run_folder, 'swap_inventor_pid.txt');
                    if isfile(pid_file)
                        system(sprintf('taskkill /PID %d /T /F >nul 2>&1', str2double(fileread(pid_file))));
                    end
                end
            catch
                % the process object is gone: the script has already ended
            end
        end

        function finish_run(obj)
            if ~isempty(obj.swap_timer) && isvalid(obj.swap_timer)
                stop(obj.swap_timer);
                delete(obj.swap_timer);
            end
            obj.swap_timer = [];
            obj.swap_process = [];
            obj.CopyAndReassembleButton.Enable = 'on';
            obj.CancelButton.Enable = 'off';
        end

        function clear_results(obj)
            % The paths of the last re-assemble no longer belong to what is on the tab
            obj.NewAssemblyEditField.Value = '';
            obj.NewStepEditField.Value = '';
            obj.NewGuideEditField.Value = '';
        end

        function copy_to_clipboard(obj, edit_field)
            if ~isempty(edit_field.Value)
                clipboard('copy', edit_field.Value);
                obj.show_status(['Copied: ' edit_field.Value], false);
            end
        end

        function open_path(obj, path)
            if ~isempty(path) && (isfile(path) || isfolder(path))
                winopen(path);
            else
                obj.show_status('Nothing to open yet.', true);
            end
        end

        function show_status(obj, msg, is_error)
            % Errors and warnings in red and marked (!), so they do not rely on colour alone
            if is_error
                obj.StatusLabel.FontColor = [0.75 0.1 0.1];
                obj.StatusLabel.Text = ['(!) ' msg];
            else
                obj.StatusLabel.FontColor = [0.15 0.15 0.15];
                obj.StatusLabel.Text = msg;
            end
        end

        %% Remembered paths (MATLAB preferences)
        function set_pref(~, key, value)
            try
                setpref(rig_assembly_tab.pref_group(), key, value);
            catch
                % the preferences folder is not writable: the path is simply not remembered
            end
        end

        function value = get_pref(~, key, default)
            value = default;
            try
                if ispref(rig_assembly_tab.pref_group(), key)
                    value = getpref(rig_assembly_tab.pref_group(), key);
                end
            catch
                % unreadable preferences: use the default
            end
        end

        function restore_paths(obj)
            % The Python and the rig assembly of last time, if they still exist on this computer
            python = obj.get_pref('python', '');
            if ~(ischar(python) && isfile(python))
                python = '';
                try
                    python = rabbit_reconstruction_tab.last_used_tool_path('pycamset_python');
                catch
                    % the Reconstruction tab's Python is not set: leave the field empty
                end
            end
            obj.PythonEditField.Value = python;
            iam = obj.get_pref('assembly', '');
            if ischar(iam) && isfile(iam)
                obj.set_assembly(iam);
            end
        end
    end


    methods (Static)

        %% Texts and small helpers
        function text = intro_text(inventor_version)
            if isempty(inventor_version)
                inventor_version = '(the version in the package''s README)';
            end
            text = ['In the published rig every bought part is a stand-in: a plain block with the part''s outer ' ...
                'size. Download the vendor models you want (links in the table), name them below, and Copy and ' ...
                're-assemble makes a new folder with the assembly using your vendor models, its STEP file and a ' ...
                'copy of the assembly guide. Needs Windows, Autodesk Inventor ' inventor_version ' or newer, and ' ...
                'Python with pywin32 and pymupdf. The vendor models stay under their licences: keep the copy for ' ...
                'your own use.'];
        end

        function group = pref_group()
            group = 'analyse_optical_mapping_assembly';
        end

        function key = pref_key(file)
            % The preference field name of a bought part (its stand-in file name made a valid name)
            key = matlab.lang.makeValidName(file);
        end

        function folder = start_folder(path)
            % Where a file dialog opens: the folder of the current path, else the current folder
            folder = fileparts(path);
            if isempty(folder) || ~exist(folder, 'dir')
                folder = pwd;
            end
        end

        %% The package
        function [package_folder, step_file, guide_file] = find_package(iam)
            %% The package that holds iam (its inventor folder's parent), and its STEP file and guide
            package_folder = '';
            step_file = '';
            guide_file = '';
            inventor_folder = fileparts(char(iam));
            candidate = fileparts(inventor_folder);
            if ~isfile(fullfile(candidate, 'vendor_parts.csv')) || ~isfile(fullfile(inventor_folder, 'standins.json'))
                return
            end
            package_folder = candidate;
            % The rig's STEP file (step\ also holds one per part): the one named like the .iam
            [~, iam_name] = fileparts(char(iam));
            step_files = [dir(fullfile(package_folder, 'step', '*.stp')); dir(fullfile(package_folder, 'step', '*.step'))];
            if ~isempty(step_files)
                k = find(startsWith({step_files.name}, iam_name), 1);
                if isempty(k)
                    k = 1;
                end
                step_file = fullfile(step_files(k).folder, step_files(k).name);
            end
            if isfile(fullfile(package_folder, 'guide', 'assembly_guide.pdf'))
                guide_file = fullfile(package_folder, 'guide', 'assembly_guide.pdf');
            end
        end

        function version = inventor_version(package_folder)
            %% The Inventor release the package was saved in (from build_report.json), '' if unknown
            version = '';
            report_file = fullfile(package_folder, 'build_report.json');
            if isfile(report_file)
                report = jsondecode(fileread(report_file));
                version = char(rig_assembly_tab.field_or(report, 'inventor', ''));
            end
        end

        function out_folder = default_output(package_folder)
            %% A new folder beside the package: <package>_with_vendor_parts, then _2, _3, ...
            base = [char(package_folder) '_with_vendor_parts'];
            out_folder = base;
            n = 1;
            while exist(out_folder, 'dir')
                n = n + 1;
                out_folder = sprintf('%s_%d', base, n);
            end
        end

        function folder = clean_folder(folder)
            %% A typed folder trimmed, without a \ or / at its end (it would break the command line);
            % a drive root such as C:\ keeps its \
            folder = strtrim(char(folder));
            while numel(folder) > 3 && any(folder(end) == '\/')
                folder(end) = [];
            end
        end

        function inside = is_inside(folder, package_folder)
            %% True if folder is the package folder or inside it
            folder = lower(char(java.io.File(folder).getCanonicalPath()));
            package_folder = lower(char(java.io.File(package_folder).getCanonicalPath()));
            inside = strcmp(folder, package_folder) || startsWith(folder, [package_folder filesep]);
        end

        function parts = read_parts(csv_file)
            %% vendor_parts.csv -> the bought parts of this assembly: file, vendor, part_number, item, note,
            % download, path = ''
            t = readtable(csv_file, 'TextType', 'char', 'Delimiter', ',', 'VariableNamingRule', 'preserve');
            column = @(name) rig_assembly_tab.text_column(t, name);
            parts = struct('file', column('file'), 'vendor', column('vendor'), 'part_number', column('part_number'), ...
                'item', column('item'), 'note', column('note'), 'download', column('download'), ...
                'path', repmat({''}, height(t), 1));
            parts = parts(:)';
            % A row with an empty stand-in is a bought part this assembly does not have
            if ismember('standin', t.Properties.VariableNames)
                parts = parts(~cellfun(@isempty, column('standin'))');
            end
            % Some vendors give only their home page: say so in the note
            for i = 1:numel(parts)
                if rig_assembly_tab.is_home_page(parts(i).download)
                    parts(i).note = strtrim([parts(i).note ...
                        ' (link is the vendor''s home page: search for the part number)']);
                end
            end
        end

        function c = text_column(t, name)
            % One column of the table as a column of char (empty where the CSV has nothing)
            if ismember(name, t.Properties.VariableNames)
                c = t.(name);
                if ~iscell(c)
                    c = cellstr(string(c));
                end
                c(cellfun(@(x) isempty(x) || (isstring(x) && ismissing(x)), c)) = {''};
            else
                c = repmat({''}, height(t), 1);
            end
            c = c(:);
        end

        function home = is_home_page(url)
            % True for a link with no path (https://www.vendor.com or .../)
            home = false;
            tokens = regexp(char(url), '^https?://[^/]+(/[^?#]*)?', 'tokens', 'once');
            if ~isempty(tokens)
                home = isempty(tokens{1}) || strcmp(tokens{1}, '/');
            end
        end

        %% Running the script
        function txt = parts_json(parts)
            %% {stand-in file: vendor model file} for --parts, from the bought parts that have one
            models = containers.Map();
            for i = 1:numel(parts)
                if ~isempty(parts(i).path)
                    models(parts(i).file) = parts(i).path;
                end
            end
            if models.Count == 0
                txt = '{}';
            else
                txt = jsonencode(models);
            end
        end

        function write_text_file(file_name, txt)
            %% Write txt as UTF-8 (paths may hold any characters)
            fid = fopen(file_name, 'w', 'n', 'UTF-8');
            if fid < 0
                error('rig_assembly_tab:Write', 'Could not write %s', file_name);
            end
            fprintf(fid, '%s', txt);
            fclose(fid);
        end

        function [ok, msg] = check_python(python)
            %% Does this Python run, and does it have pywin32 and pymupdf?
            ok = false;
            if isempty(python) || ~isfile(python)
                msg = ['Choose python.exe of a Python 3 that has pywin32 and pymupdf. No Python yet? Install ' ...
                    'Python 3 from python.org (for your user only), then: python -m pip install --user pywin32 pymupdf.'];
                return
            end
            [status, out] = rig_assembly_tab.run_and_read(python, ...
                {'-c', 'import win32com.client, fitz; print("ok")'}, rig_assembly_tab.PYTHON_CHECK_S);
            if status == 0 && endsWith(strtrim(out), 'ok')
                ok = true;
                msg = 'This Python is ready (pywin32 and pymupdf found).';
            elseif contains(out, 'win32com') || contains(out, 'fitz') || contains(out, 'No module')
                msg = sprintf(['This Python is missing pywin32 or pymupdf. Install them with: ' ...
                    '"%s" -m pip install --user pywin32 pymupdf'], python);
            else
                msg = ['This Python did not run (' strtrim(out) '). If it is the Microsoft Store placeholder, ' ...
                    'install Python from python.org or Anaconda and choose its python.exe.'];
            end
        end

        function [status, out] = run_and_read(exe, args, seconds)
            %% Run exe with args (no cmd.exe, no window); its exit code and what it printed (a short answer)
            info = System.Diagnostics.ProcessStartInfo(exe, rig_assembly_tab.command_line(args));
            info.CreateNoWindow = true;
            info.UseShellExecute = false;
            info.RedirectStandardOutput = true;
            info.RedirectStandardError = true;
            status = -1;
            try
                process = System.Diagnostics.Process.Start(info);
                if process.WaitForExit(seconds * 1000)
                    status = process.ExitCode;
                    out = [char(process.StandardOutput.ReadToEnd()) char(process.StandardError.ReadToEnd())];
                else
                    process.Kill();
                    out = sprintf('no answer within %d s', seconds);
                end
            catch err
                out = err.message;
            end
        end

        function [exe, args] = swap_command(python, package_folder, parts_file, out_folder, step_file, guide_file, ...
                log_file)
            %% The program and its arguments (one per cell) for one re-assemble
            exe = char(python);
            args = {'-u', fullfile(package_folder, 'swap_vendor_parts.py'), '--package', char(package_folder), ...
                '--parts', char(parts_file), '--out-root', char(out_folder), '--log', char(log_file), ...
                '--cancel-file', fullfile(char(out_folder), 'swap_cancel')};
            if ~isempty(step_file)
                args{end + 1} = '--step';
            end
            if ~isempty(guide_file)
                args = [args {'--guide', char(guide_file)}];
            end
        end

        function line = command_line(args)
            %% The arguments as one Windows command line, each quoted so it arrives whole
            quoted = cellfun(@rig_assembly_tab.quote_argument, args, 'UniformOutput', false);
            line = strjoin(quoted, ' ');
        end

        function quoted = quote_argument(arg)
            % Windows rules: backslashes before a quote are doubled, and so are those at the end
            arg = char(arg);
            quoted = '"';
            n_slash = 0;
            for ch = arg
                if ch == '\'
                    n_slash = n_slash + 1;
                elseif ch == '"'
                    quoted = [quoted repmat('\', 1, 2 * n_slash + 1) '"']; %#ok<AGROW>
                    n_slash = 0;
                else
                    quoted = [quoted repmat('\', 1, n_slash) ch]; %#ok<AGROW>
                    n_slash = 0;
                end
            end
            quoted = [quoted repmat('\', 1, 2 * n_slash) '"'];
        end

        function process = start_hidden(exe, args)
            %% Start exe with args directly (no cmd.exe), with no window; the script writes its own log (--log)
            info = System.Diagnostics.ProcessStartInfo(exe, rig_assembly_tab.command_line(args));
            info.CreateNoWindow = true;
            info.UseShellExecute = false;
            % Python reads and prints file names with any characters
            env = info.EnvironmentVariables;
            names = {'PYTHONUTF8', 'PYTHONIOENCODING'};
            values = {'1', 'utf-8'};
            for i = 1:numel(names)
                if env.ContainsKey(names{i})
                    env.Remove(names{i});
                end
                env.Add(names{i}, values{i});
            end
            process = System.Diagnostics.Process.Start(info);
        end

        %% The result
        function [ok, result, msg] = read_result(folder)
            %% swap_result.json of a finished re-assemble: ok, the decoded result, and the error if it failed
            ok = false;
            result = struct();
            msg = '';
            result_file = fullfile(folder, 'swap_result.json');
            if ~isfile(result_file)
                msg = 'the script ended without a result (its log is below)';
                return
            end
            try
                result = jsondecode(fileread(result_file));
            catch err
                msg = ['its result could not be read: ' err.message];
                return
            end
            if isfield(result, 'ok') && isequal(result.ok, true)
                ok = true;
            elseif isfield(result, 'error')
                msg = char(result.error);
            else
                msg = 'the script reported a failure (its log is below)';
            end
        end

        function path = output_path(result, name)
            % One of the new files in a result ('' if the result has none)
            path = '';
            outputs = rig_assembly_tab.field_or(result, 'outputs', struct());
            if isfield(outputs, name)
                path = char(outputs.(name));
            end
        end

        function lines = result_messages(result)
            %% The warnings and notes of a result, one line each, for the messages box
            lines = {};
            for w = rig_assembly_tab.as_cell(rig_assembly_tab.field_or(result, 'warnings', {}))
                lines{end + 1} = ['Warning: ' char(w{1})]; %#ok<AGROW>
            end
            notes = rig_assembly_tab.field_or(result, 'notes', struct());
            if isstruct(notes)
                for f = fieldnames(notes)'
                    lines{end + 1} = ['Note: ' char(notes.(f{1}))]; %#ok<AGROW>
                end
            end
            lines{end + 1} = 'Full record: swap_result.json in the new folder (Open folder).';
        end

        function value = field_or(s, name, default)
            % s.(name) if s has it, else default
            value = default;
            if isstruct(s) && isfield(s, name)
                value = s.(name);
            end
        end

        function c = as_cell(value)
            % jsondecode gives a cell, a char array or [] for a JSON list: always a row of cells
            if iscell(value)
                c = value(:)';
            elseif isempty(value)
                c = {};
            else
                c = cellstr(string(value))';
            end
        end

        function line = last_line(file_name)
            line = '';
            lines = rig_assembly_tab.log_tail(file_name, 1);
            if ~isempty(lines)
                line = lines{end};
            end
        end

        function lines = log_tail(file_name, n)
            % The last n lines of a log ({} if it does not exist yet)
            lines = {};
            if ~isfile(file_name)
                return
            end
            txt = strtrim(fileread(file_name));
            if ~isempty(txt)
                all_lines = splitlines(txt);
                lines = all_lines(max(1, end - n + 1):end)';
            end
        end
    end
end
