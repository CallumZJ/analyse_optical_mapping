function make_weifr_edge_baseline(out_folder)
%% Write the WEIFR baseline that probe_edge_threshold (E1b) and probe_cv_projection (C1b) compare with
% Collin Snitchler
% 01.12.2026
% Runs probe_edge_threshold in baseline mode (edge weight 0.55, "Map and
% video", on a copy of the run in OM_REDO_DS / OM_REDO_STEM / OM_REDO_RUN)
% and copies the projection folder to out_folder; then set
% OM_EDGE_BASELINE_WEIFR to out_folder. A non-empty folder is refused.
% provenance.txt records commit, date, run and WEIFR's settings.
% Needs OM_APP_HEADLESS=1, a throw-away MATLAB_PREFDIR and the OM_REDO_* variables
% Usage (from the app folder):
%   matlab -batch "addpath('tests', 'tests/helpers', 'tests/helpers/headless'); make_weifr_edge_baseline('<folder>')" -noFigureWindows
out_folder = char(out_folder);
if isfolder(out_folder) && numel(dir(out_folder)) > 2
    error('make_weifr_edge_baseline:Exists', '%s already holds files; choose an empty or new folder.', out_folder);
end
old_mode = getenv('OM_EDGE_MODE');
old_base = getenv('OM_EDGE_BASELINE_WEIFR');
restore = onCleanup(@() set_back(old_mode, old_base));
setenv('OM_EDGE_MODE', 'baseline');
setenv('OM_EDGE_BASELINE_WEIFR', out_folder);
probe_edge_threshold();
assert(isfile(fullfile(out_folder, 'activation_projected.cdf')), 'The baseline was not written.');
repo = fileparts(fileparts(fileparts(mfilename('fullpath'))));
[st, head] = system(sprintf('git -C "%s" rev-parse HEAD', repo));
if st ~= 0, head = 'unknown'; end
[st, dirty] = system(sprintf('git -C "%s" status --porcelain', repo));
if st ~= 0, dirty = ''; end
fid = fopen(fullfile(out_folder, 'provenance.txt'), 'w', 'n', 'UTF-8');
fprintf(fid, 'WEIFR edge baseline for probe_edge_threshold (E1b) and probe_cv_projection (C1b)\n');
fprintf(fid, 'commit %s\n', strtrim(head));
fprintf(fid, 'working tree changes: %s\n', yes_no(~isempty(strtrim(dirty))));
fprintf(fid, 'made %s\n', char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm')));
fprintf(fid, 'run %s / %s / %s, edge weight 0.55, Map and video\n', getenv('OM_REDO_DS'), ...
    getenv('OM_REDO_STEM'), getenv('OM_REDO_RUN'));
% WEIFR's recorded settings and the outlier filter variant, if any
mj = jsondecode(fileread(fullfile(out_folder, 'reprojection_manifest.json')));
prm = struct();
if isfield(mj, 'weifr') && isfield(mj.weifr, 'parameters'), prm = mj.weifr.parameters; end
names = fieldnames(prm);
filt = names(contains(lower(names), 'outlier'));
if isempty(filt)
    fprintf(fid, 'filter variant: none (this code records no outlier filter setting)\n');
else
    parts = cellfun(@(n) sprintf('%s = %s', n, value_text(prm.(n))), filt, 'UniformOutput', false);
    fprintf(fid, 'filter variant: %s(%s)\n', variant_label(prm), strjoin(parts, ', '));
end
for k = 1:numel(names)
    fprintf(fid, 'weifr.%s = %s\n', names{k}, value_text(prm.(names{k})));
end
fclose(fid);
fprintf('WEIFR baseline written to %s\n', out_folder);
end


function set_back(old_mode, old_base)
setenv('OM_EDGE_MODE', old_mode);
setenv('OM_EDGE_BASELINE_WEIFR', old_base);
end


function s = yes_no(tf)
if tf, s = 'yes (the baseline does not match the commit alone)'; else, s = 'none'; end
end


function s = variant_label(prm)
% "late-only 30 ", "symmetric 30 " or "off " from the recorded settings; '' when unclear
s = '';
if isfield(prm, 'outlier_filter') && ~logical(prm.outlier_filter)
    s = 'off ';
elseif isfield(prm, 'outlier_side') && isfield(prm, 'outlier_ms')
    if strcmp(char(prm.outlier_side), 'late'), side = 'late-only'; else, side = 'symmetric'; end
    s = sprintf('%s %g ', side, double(prm.outlier_ms));
end
end


function s = value_text(v)
if ischar(v) || isstring(v)
    s = char(v);
elseif islogical(v) || isnumeric(v)
    s = mat2str(v);
else
    s = jsonencode(v);
end
end
