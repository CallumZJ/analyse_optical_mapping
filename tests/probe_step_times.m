function probe_step_times

%% Probe: step times and the total in the Reconstruction Steps list
% Collin Snitchler
% 02.12.2026
% On run records read with jsondecode, as a run's manifest.json is:
%   T1 the time words: 42 s, 4 min 12 s, 1 h 02 min
%   T2 a run whose steps all passed or warned: each step's time, and the
%      total as the sum of the step times
%   T3 a failed step: "stopped after ...", a step with no record: no
%      time, and no total
%   T4 a passed step whose record has no time: "time not recorded", and
%      the total "Total not available"
%   T5 the Steps list of a real run (OM_REDO_DS, OM_REDO_STEM, OM_REDO_RUN;
%      skipped without them): each step shows its recorded time and the
%      total is under the last step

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

w = @rabbit_reconstruction_tab.duration_words;
check('T1 time words', strcmp(w(42), '42 s') && strcmp(w(252), '4 min 12 s') && strcmp(w(3720), '1 h 02 min') && ...
    strcmp(w(63), '1 min 03 s'), strjoin({w(42), w(252), w(3720), w(63)}, ' | '));

stages = {'a', 'b', 'c'};
m = jsondecode(['{"stages": [{"name": "a", "status": "PASSED", "elapsed_s": 42}, ' ...
    '{"name": "b", "status": "WARNED", "elapsed_s": 252}, {"name": "c", "status": "PASSED", "elapsed_s": 3426}]}']);
[t, total] = rabbit_reconstruction_tab.step_time_words(m, stages);
check('T2 all steps finished: each time and the total', isequal(t, {'42 s', '4 min 12 s', '57 min 06 s'}) && ...
    strcmp(total, 'Total 1 h 02 min'), sprintf('%s || %s', strjoin(t, ' | '), total));

m = jsondecode(['{"stages": [{"name": "a", "status": "PASSED", "elapsed_s": 42}, ' ...
    '{"name": "b", "status": "FAILED", "elapsed_s": 63}]}']);
[t, total] = rabbit_reconstruction_tab.step_time_words(m, stages);
check('T3 a failed step and one not started: no total', isequal(t, {'42 s', 'stopped after 1 min 03 s', ''}) && ...
    isempty(total), sprintf('%s || %s', strjoin(t, ' | '), total));

m = jsondecode(['{"stages": [{"name": "a", "status": "PASSED", "elapsed_s": 42}, ' ...
    '{"name": "b", "status": "PASSED"}, {"name": "c", "status": "WARNED", "elapsed_s": 5}]}']);
[t, total] = rabbit_reconstruction_tab.step_time_words(m, stages);
check('T4 a step with no recorded time', isequal(t, {'42 s', 'time not recorded', '5 s'}) && ...
    strcmp(total, 'Total not available'), sprintf('%s || %s', strjoin(t, ' | '), total));

%% T5: the Steps list of a real run
stem = getenv('OM_REDO_STEM');
run_id = getenv('OM_REDO_RUN');
if isempty(getenv('OM_REDO_DS')) || isempty(stem) || isempty(run_id)
    fprintf('PROBE_SKIP T5: OM_REDO_DS, OM_REDO_STEM and OM_REDO_RUN not set\n');
else
    assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');
    repo = fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(repo, 'tests', 'helpers'));
    addpath(fullfile(repo, 'tests', 'helpers', 'headless'));
    setappdata(groot, 'om_headless_queue', struct());
    setappdata(groot, 'om_headless_dialogs', []);
    [root, cleanup] = om_redo_copy('probe_step_times', 'OM_REDO_DS', stem, run_id); %#ok<ASGLU>
    run_dir = fullfile(root, [stem '.matom'], 'reconstruction', 'runs', run_id);
    m = jsondecode(fileread(fullfile(run_dir, 'manifest.json')));
    tab = rabbit_reconstruction_tab();
    [ok, err] = tab.load_state(root, stem);
    assert(ok, err);
    app = analyse_optical_mapping;
    app_cleanup = onCleanup(@() delete(app)); %#ok<NASGU>
    app.bind_reconstruction_tab_for_test(tab);
    app.recon.ReconstructionDatasetField.Value = fullfile(root, stem);
    app.file_info.path = root;
    app.file_info.name = [rabbit_reconstruction_tab.recording_stem(root, stem) '.fits'];
    app.file_info.type = '.fits';
    app.recon.reconstruction_update_run_list();
    items = app.recon.ReconstructionRunList.Items;
    app.recon.ReconstructionRunList.Value = items{find(contains(items, run_id), 1)};
    app.recon.ReconstructionRunListValueChanged();
    stages = app.recon.ReconstructionStageList.ItemsData;
    [want, want_total] = rabbit_reconstruction_tab.step_time_words(m, stages);
    labels = findall(app.recon.StageRowsGrid, 'Type', 'uilabel');   % chips (column 1), times (3), total (2-3)
    col = arrayfun(@(h) mat2str(h.Layout.Column), labels, 'UniformOutput', false);
    row = arrayfun(@(h) h.Layout.Row, labels);
    tm = labels(strcmp(col, '3'));
    [~, order] = sort(row(strcmp(col, '3')));
    shown = reshape(arrayfun(@(h) h.Text, tm(order), 'UniformOutput', false), 1, []);
    total = labels(strcmp(col, '[2 3]')).Text;
    check('T5 a real run: each step''s time and the total under the last step', isequal(shown, want) && ...
        all(~cellfun(@isempty, shown)) && strcmp(total, want_total) && startsWith(total, 'Total ') && ...
        app.recon.StageRowsGrid.RowHeight{numel(stages) + 1} > 0, ...
        sprintf('%s || %s', strjoin(shown, ' | '), total));
    fprintf('  %s || %s\n', strjoin(shown, ' | '), total);
end

fprintf('PROBE_STEP_TIMES RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_step_times %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_step_times\n');
end
end
