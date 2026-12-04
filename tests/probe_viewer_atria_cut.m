function probe_viewer_atria_cut(run_dir)
%% Probe: the viewer's atria cut (rabbit_reconstruction_tab.viewer_data_cut)
% Collin Snitchler
% 04.12.2026
% Checks:
%   A1 a tube open at the top, data on its lower part: the faces without
%      data above the data are left out, every face with data is kept
%   A2 a hole without data inside the data is kept (it does not reach the
%      open edge)
%   A3 all data, or no faces: nothing is left out
%   A4 (with run_dir) a real run's mesh with its OM video coverage: no face without
%      data reaches the open edge after the cut, and no face with data is
%      left out
% Usage: probe_viewer_atria_cut  or  probe_viewer_atria_cut('<run folder>')

repo = fileparts(fileparts(mfilename('fullpath')));
addpath(repo);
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

% A tube: nr rings of nc vertices, open at both ends
nc = 24; nr = 20;
[a, z] = meshgrid(2 * pi * (0:nc-1) / nc, 1:nr);
P = [cos(a(:)) sin(a(:)) z(:)];
id = @(r, c) (c - 1) * nr + r;
F = zeros(0, 3);
for r = 1:nr-1
    for c = 1:nc
        c2 = mod(c, nc) + 1;
        F(end+1, :) = [id(r, c) id(r+1, c) id(r+1, c2)]; %#ok<AGROW>
        F(end+1, :) = [id(r, c) id(r+1, c2) id(r, c2)]; %#ok<AGROW>
    end
end
% Data up to ring 12; the bottom ring is an open edge too, but has data
has = P(:, 3) <= 12;
keep = rabbit_reconstruction_tab.viewer_data_cut(F, has);
face_data = all(has(F), 2);
check('A1 faces without data above the data left out, all with data kept', ...
    all(keep(face_data)) && ~any(keep(~face_data)), sprintf('%d kept of %d', nnz(keep), numel(keep)));

% A hole: ring 6, columns 5-8 without data
has2 = has;
has2(ismember(P(:, 3), 6) & ismember(round(a(:) / (2 * pi / nc)) + 1, 5:8)) = false;
keep2 = rabbit_reconstruction_tab.viewer_data_cut(F, has2);
hole = ~all(has2(F), 2) & face_data;   % lost their data to the hole
check('A2 a hole inside the data is kept', all(keep2(hole)) && nnz(hole) > 0 && ~any(keep2(~face_data & ~hole)), ...
    sprintf('%d hole faces, %d kept', nnz(hole), nnz(keep2(hole))));

k3 = rabbit_reconstruction_tab.viewer_data_cut(F, true(size(P, 1), 1));
k4 = rabbit_reconstruction_tab.viewer_data_cut(zeros(0, 3), true(3, 1));
check('A3 all data or no faces: nothing left out', all(k3) && isempty(k4), '');

if nargin >= 1 && ~isempty(run_dir)
    m = rabbit_rhythm_reproject.read_ply_mesh(fullfile(run_dir, 'outputs', 'reprojection', 'activation_projected.ply'));
    s = load(fullfile(run_dir, 'outputs', 'reprojection', 'om_video_projected.mat'), 'vertex_series');
    hv = any(isfinite(s.vertex_series), 2);
    if numel(hv) == size(m.pts, 1)
        k = rabbit_reconstruction_tab.viewer_data_cut(double(m.faces), hv);
        Fk = double(m.faces(k, :));
        E = sort([Fk(:, [1 2]); Fk(:, [2 3]); Fk(:, [3 1])], 2);
        [~, ~, e] = unique(E, 'rows');
        n = accumarray(e, 1);
        fk = repmat((1:size(Fk, 1))', 3, 1);
        edge_face = unique(fk(n(e) == 1));
        nd = ~all(hv(Fk), 2);
        fd = all(hv(double(m.faces)), 2);
        check(sprintf('A4 real run (OM video coverage): %d of %d faces left out; none on the edge without data', nnz(~k), numel(k)), ...
            ~any(nd(edge_face)) && all(k(fd)), sprintf('%d edge faces without data', nnz(nd(edge_face))));
    end
end

fprintf('PROBE_VIEWER_ATRIA_CUT RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_viewer_atria_cut %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_viewer_atria_cut\n');
    error('%d check(s) failed.', fail);
end
end
