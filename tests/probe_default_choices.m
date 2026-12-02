function probe_default_choices

%% Probe: the choices pre-selected in a fresh app
% Collin Snitchler
% 02.12.2026
% Pre-selected only: nothing runs until the user presses its button.
%   P1 FILTERING: Gaussian filter, 3x3, sigma 0.5 (sigma enabled);
%      Butterworth, 30 Hz, order 5; binning 2
%   P2 activation map: cross-correlation; CV: Bayly, distance max 3 mm,
%      time max 10 ms
%   P3 Reconstruction, sparse model built in the app: clouds to compute
%      "APDe-MVS + COLMAP", the mesh from the APDe-MVS cloud
% Usage: OM_APP_HEADLESS=1, MATLAB_PREFDIR set to a throw-away folder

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

a = analyse_optical_mapping;
close_app = onCleanup(@() delete(a)); %#ok<NASGU>
check('P1 FILTERING: Gaussian 3x3, sigma 0.5; Butterworth 30 Hz, order 5; binning 2', ...
    strcmp(a.spatialFilterType.Value, '2') && strcmp(a.spatialkernelsize.Value, '3') && a.gaussiansigma.Value == 0.5 && ...
    strcmp(char(a.gaussiansigma.Enable), 'on') && strcmp(a.TemporalFilterType.Value, '1') && ...
    a.cutofffrequency.Value == 30 && a.filterorder.Value == 5 && a.BinSpinner.Value == 2, ...
    sprintf('filter %s, kernel %s, sigma %g (%s); temporal %s, %g Hz, order %g; bin %g', a.spatialFilterType.Value, ...
    a.spatialkernelsize.Value, a.gaussiansigma.Value, char(a.gaussiansigma.Enable), a.TemporalFilterType.Value, ...
    a.cutofffrequency.Value, a.filterorder.Value, a.BinSpinner.Value));
check('P2 activation: cross-correlation; CV: Bayly, 3 mm, 10 ms', strcmp(a.mapmethod.Value, '3') && ...
    strcmp(a.CV_method.Value, 'Bayly Method') && a.distancemax.Value == 3 && a.timemax.Value == 10, ...
    sprintf('map method %s, CV %s, %g mm, %g ms', a.mapmethod.Value, a.CV_method.Value, a.distancemax.Value, a.timemax.Value));
r = a.recon;
r.ReconstructionSparseSourceDropDown.Value = 'built';
r.reconstruction_sparse_source_changed();
check('P3 Reconstruction: APDe-MVS + COLMAP, the mesh from the APDe-MVS cloud', ...
    strcmp(r.ReconstructionDenseDropDown.Value, 'both') && strcmp(r.ReconstructionCloudSourceDropDown.Value, 'apd') && ...
    strcmp(char(r.ReconstructionCloudSourceDropDown.Enable), 'on'), ...
    sprintf('%s, %s (%s)', r.ReconstructionDenseDropDown.Value, r.ReconstructionCloudSourceDropDown.Value, ...
    char(r.ReconstructionCloudSourceDropDown.Enable)));

fprintf('PROBE_DEFAULT_CHOICES RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_default_choices %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_default_choices\n');
end
end
