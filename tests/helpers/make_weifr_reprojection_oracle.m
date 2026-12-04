function make_weifr_reprojection_oracle(out_folder)
%% Write the WEIFR oracle that probe_reprojection_reference (E6R5-E6R8) compares with
% Collin Snitchler
% 02.12.2026
% Runs probe_reprojection_reference in its baseline mode on the measured
% fixture (OM_TEST_REPROJECTION_GOLDEN_ROOT): the probe's generated mesh
% and map are projected with WEIFR and its record (counts, array hashes,
% projected_output, .cdf payload and .ply hashes) is written to
% out_folder/weifr_oracle.json, with the provenance: the projection
% ('weifr'), the commit, whether the tree had changes, the date, the
% fixture run and WEIFR's settings. A folder that already holds files is
% refused, so an oracle is never overwritten. Set
% OM_REPROJECTION_ORACLE_WEIFR to out_folder for the probe afterwards.
% Make it from the code whose output is to be the reference.
% Usage (from the app folder):
%   matlab -batch "addpath('tests', 'tests/helpers'); make_weifr_reprojection_oracle('<folder>')" -noFigureWindows
out_folder = char(out_folder);
if isfolder(out_folder) && numel(dir(out_folder)) > 2
    error('make_weifr_reprojection_oracle:Exists', '%s already holds files; choose an empty or new folder.', out_folder);
end
if isempty(getenv('OM_TEST_REPROJECTION_GOLDEN_ROOT'))
    error('make_weifr_reprojection_oracle:NoFixture', ...
        'Set OM_TEST_REPROJECTION_GOLDEN_ROOT to the measured fixture root first.');
end
old_mode = getenv('OM_REPROJECTION_REFERENCE_MODE');
old_dir = getenv('OM_REPROJECTION_ORACLE_WEIFR');
restore = onCleanup(@() set_back(old_mode, old_dir));
setenv('OM_REPROJECTION_REFERENCE_MODE', 'baseline');
setenv('OM_REPROJECTION_ORACLE_WEIFR', out_folder);
probe_reprojection_reference();
assert(isfile(fullfile(out_folder, 'weifr_oracle.json')), 'The oracle was not written.');
fprintf('WEIFR reprojection oracle written to %s\n', out_folder);
end


function set_back(old_mode, old_dir)
setenv('OM_REPROJECTION_REFERENCE_MODE', old_mode);
setenv('OM_REPROJECTION_ORACLE_WEIFR', old_dir);
end
