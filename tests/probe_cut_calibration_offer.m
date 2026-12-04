function probe_cut_calibration_offer()
%PROBE_CUT_CALIBRATION_OFFER The first load of a session: the cut's Step 2 is kept and the calibration is offered
% Collin Snitchler
% 02.12.2026
% Purpose: the owner loaded a recording with its calibration and
%          reconstruction recordings in a fresh session, chose the regions
%          and cut: no calibration question, and the Reconstruction tab's
%          tab-state kept the day before's Step 2 paths. File > Load runs
%          the cut before it binds the Reconstruction tab to the new
%          recording. Here the app is in that state (a fresh app, the
%          recording's file_info set, nothing bound; its tab-state holds
%          older Step 2 paths that no longer exist) and the steps after
%          the cut run as regions_chosen and load_selected_file run them:
%          report_folders, reconstruction_fill_from_cut, offer_after_cut,
%          then reconstruction_refresh.
%
%   C1  the dialogs, in order: "TIFF copies made" (waits for OK), then
%       "Rig calibration" (the question); no alert
%   C2  tab-state.json holds the cut's Step 2 paths, also after the refresh
%       that ends the load, and the fields show them
%   C3  when the Reconstruction tab cannot be set up for the recording (an
%       unreadable tab-state), the user is told so, and the calibration
%       offer says it cannot calibrate yet; never silence
%   C4  without a calibration recording nothing is asked after the report
%   C5  loading another recording does not give it the previous one's
%       Step 2: B keeps its own paths (and shows them), and C, which has
%       none, is not given A's
% Usage: OM_APP_HEADLESS=1, MATLAB_PREFDIR set to a throw-away folder:
%   matlab -noFigureWindows -batch "addpath('<repo>/tests'); probe_cut_calibration_offer"

assert(strcmp(getenv('OM_APP_HEADLESS'), '1'), 'Run with OM_APP_HEADLESS=1.');   % the app must stay hidden
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
addpath(fullfile(repo_dir, 'tests', 'helpers'));
addpath(fullfile(repo_dir, 'tests', 'helpers', 'headless'));
pass = 0; fail = 0;
setappdata(groot, 'om_headless_queue', struct());
setappdata(groot, 'om_headless_dialogs', []);
root = tempname;
mkdir(root);
cleanup = onCleanup(@() rmdir(root, 's')); %#ok<NASGU>

%% C1, C2: a fresh session's first load
rec_dir = fullfile(root, 'recordings');
mkdir(rec_dir);
old_images = fullfile(rec_dir, '20261201_pacing', 'cut_tiffs_reconstruction_old');   % gone
old_roi = fullfile(rec_dir, '20261201_pacing', 'regions_rec1_01.json');              % gone
prior = rabbit_reconstruction_tab();
[ok0, err0] = prior.load_state(rec_dir, 'rec1');
assert(ok0, err0);
prior.set_step2_inputs(struct('images_dir', old_images, 'roi_json', old_roi));
cut_root = fullfile(rec_dir, '20261202_pacing');
new_images = fullfile(cut_root, 'cut_tiffs_reconstruction_rec1');
mkdir(new_images);
new_roi = fullfile(cut_root, 'regions_rec1.json');
fid = fopen(new_roi, 'w', 'n', 'UTF-8'); fwrite(fid, '{"schema_version": 1}', 'char'); fclose(fid);

a = analyse_optical_mapping;
app_cleanup = onCleanup(@() delete(a)); %#ok<NASGU>
a.file_info.path = [rec_dir filesep];
a.file_info.name = 'rec1.fits';
a.file_info.file = fullfile(rec_dir, 'rec1.fits');
a.data.calibration_source = fullfile(rec_dir, 'cal1.fits');
a.data.cut_folders_made = struct('reconstruction', struct('stem', 'rec1', 'path', new_images));
a.data.cut_roi_json = new_roi;
n0 = numel(getappdata(groot, 'om_headless_dialogs'));
rabbit_cut_tiffs.report_folders(a);
a.recon.reconstruction_fill_from_cut();
rabbit_calibration_scale.offer_after_cut(a);
on_disk_mid = read_step2(rec_dir, 'rec1');
a.recon.reconstruction_refresh();                     % the end of load_selected_file
d = new_dialogs(n0);
kinds = {d.kind}; titles = {d.title};
order_ok = numel(d) == 2 && strcmp(titles{1}, 'TIFF copies made') && strcmp(kinds{1}, 'uiconfirm') && ...
    strcmp(titles{2}, 'Rig calibration') && strcmp(kinds{2}, 'uiconfirm');
record('C1 "TIFF copies made" (waits for OK), then the "Rig calibration" question; nothing else', order_ok, ...
    joined(d));
on_disk = read_step2(rec_dir, 'rec1');
fields_ok = strcmp(a.recon.ReconstructionImagesField.Value, new_images) && strcmp(a.recon.ReconstructionRoiField.Value, new_roi);
record('C2 tab-state.json keeps the cut''s Step 2 paths, also after the refresh that ends the load; the fields show them', ...
    isequal(on_disk_mid, {new_images, new_roi}) && isequal(on_disk, {new_images, new_roi}) && fields_ok, ...
    sprintf('after the offer: %s; after the refresh: %s; fields %d', strjoin(on_disk_mid, ' | '), strjoin(on_disk, ' | '), fields_ok));

%% C3: the tab-state cannot be read: the user is told, and the offer says it cannot calibrate yet
rec3_dir = fullfile(root, 'recordings3');
mkdir(fullfile(rec3_dir, 'rec3.matom', 'reconstruction'));
fid = fopen(fullfile(rec3_dir, 'rec3.matom', 'reconstruction', 'tab-state.json'), 'w', 'n', 'UTF-8');
fwrite(fid, 'this is not json', 'char'); fclose(fid);
b = analyse_optical_mapping;
b_cleanup = onCleanup(@() delete(b)); %#ok<NASGU>
b.file_info.path = [rec3_dir filesep];
b.file_info.name = 'rec3.fits';
b.file_info.file = fullfile(rec3_dir, 'rec3.fits');
b.data.calibration_source = fullfile(rec3_dir, 'cal3.fits');
b.data.cut_folders_made = struct('reconstruction', struct('stem', 'rec3', 'path', new_images));
b.data.cut_roi_json = new_roi;
n0 = numel(getappdata(groot, 'om_headless_dialogs'));
b.recon.reconstruction_fill_from_cut();
rabbit_calibration_scale.offer_after_cut(b);
d = new_dialogs(n0);
told = any(strcmp({d.title}, 'Reconstruction state'));
offer = d(strcmp({d.title}, 'Rig calibration'));
said = isscalar(offer) && contains(offer(1).message, 'cannot be calibrated yet');
record('C3 the Reconstruction tab cannot be set up: the user is told, and the offer says it cannot calibrate yet', ...
    told && said, joined(d));

%% C4: no calibration recording: the report only
c = analyse_optical_mapping;
c_cleanup = onCleanup(@() delete(c)); %#ok<NASGU>
c.file_info.path = [rec_dir filesep];
c.file_info.name = 'rec1.fits';
c.file_info.file = fullfile(rec_dir, 'rec1.fits');
c.data.cut_folders_made = struct('reconstruction', struct('stem', 'rec1', 'path', new_images));
c.data.cut_roi_json = new_roi;
n0 = numel(getappdata(groot, 'om_headless_dialogs'));
rabbit_cut_tiffs.report_folders(c);
c.recon.reconstruction_fill_from_cut();
rabbit_calibration_scale.offer_after_cut(c);
d = new_dialogs(n0);
record('C4 without a calibration recording only the report is shown', ...
    isscalar(d) && strcmp(d(1).title, 'TIFF copies made'), joined(d));

%% C5: another recording does not get the previous one's Step 2
dirs = struct();
for nm = {'A', 'B', 'C'}
    dirs.(nm{1}) = fullfile(root, ['rec' nm{1}]);
    mkdir(dirs.(nm{1}));
end
xA = {fullfile(dirs.A, 'cut_tiffs_reconstruction_A'), fullfile(dirs.A, 'regions_A.json')};
yB = {fullfile(dirs.B, 'cut_tiffs_reconstruction_B'), fullfile(dirs.B, 'regions_B.json')};
for p = {xA, yB}
    mkdir(p{1}{1});
    fid = fopen(p{1}{2}, 'w', 'n', 'UTF-8'); fwrite(fid, '{"schema_version": 1}', 'char'); fclose(fid);
end
for pair = {{dirs.A, 'A', xA}, {dirs.B, 'B', yB}}
    tb = rabbit_reconstruction_tab();
    [okp, errp] = tb.load_state(pair{1}{1}, pair{1}{2});
    assert(okp, errp);
    tb.set_step2_inputs(struct('images_dir', pair{1}{3}{1}, 'roi_json', pair{1}{3}{2}));
end
e = analyse_optical_mapping;
e_cleanup = onCleanup(@() delete(e)); %#ok<NASGU>
bind_to(e, dirs.A, 'A');                                % recording A: its Step 2 in the fields
shows_A = strcmp(e.recon.ReconstructionImagesField.Value, xA{1});
bind_to(e, dirs.B, 'B');                                % then B, with no cut
b_state = read_step2(dirs.B, 'B');
b_fields = {e.recon.ReconstructionImagesField.Value, e.recon.ReconstructionRoiField.Value};
bind_to(e, dirs.A, 'A');
bind_to(e, dirs.C, 'C');                                % C has no Step 2 of its own
c_state = read_step2(dirs.C, 'C');
c_fields = {e.recon.ReconstructionImagesField.Value, e.recon.ReconstructionRoiField.Value};
record('C5 another recording keeps its own Step 2 (B) or none (C), never the previous one''s', ...
    shows_A && isequal(b_state, yB) && isequal(b_fields, yB) && ~any(strcmp(c_state, xA{1}) | strcmp(c_state, xA{2})) && ...
    all(cellfun(@isempty, c_fields)), sprintf('A shown %d; B state %s, fields %s; C state %s, fields %s', shows_A, ...
    strjoin(b_state, ' | '), strjoin(b_fields, ' | '), strjoin(c_state, ' | '), strjoin(c_fields, ' | ')));

fprintf('\nPROBE_CUT_CALIBRATION_OFFER RESULT: %d passed, %d failed\n', pass, fail);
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

function bind_to(app, rec_dir, stem)
% The recording app loads (its file_info), then the Reconstruction tab bound
% to it, as File > Load ends
app.file_info.path = [rec_dir filesep];
app.file_info.name = [stem '.fits'];
app.file_info.file = fullfile(rec_dir, [stem '.fits']);
app.recon.reconstruction_refresh();
end

function p = read_step2(rec_dir, stem)
% The Step 2 paths in the recording's tab-state.json
s = jsondecode(fileread(fullfile(rec_dir, [stem '.matom'], 'reconstruction', 'tab-state.json')));
p = {'', ''};
if isfield(s, 'step2_inputs')
    p = {char(s.step2_inputs.images_dir), char(s.step2_inputs.roi_json)};
end
end

function d = new_dialogs(n0)
% The dialogs the headless stand-ins recorded since n0
d = getappdata(groot, 'om_headless_dialogs');
d = d(n0 + 1:end);
if isempty(d)
    d = struct('kind', {}, 'title', {}, 'message', {}, 'answer', {});
end
end

function s = joined(d)
if isempty(d)
    s = 'no dialogs';
else
    s = strjoin(strcat({d.kind}, ' "', {d.title}, '": ', {d.message}), ' || ');
end
end
