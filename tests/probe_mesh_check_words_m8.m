function probe_mesh_check_words_m8

%% Probe: the M8 holes check in the Results rows and the gates notes
% Collin Snitchler
% 03.12.2026
% Checks (rabbit_reconstruction_tab.mesh_check_words, rabbit_mesh_cleanup.membrane_verdicts):
%   H1 a failing M8 record as the failed run 803e26b3 saved it (two boundary
%      loops, the open edge the second, 91.3 mm; a hole of 75.8 mm) names the
%      loops, the open edge and the hole's share, with the pass limit; no
%      trailing colon
%   H1b a synthetic record whose open edge is the first loop
%   H2 a passing M8 record (one loop) gives the code and name only
%   H3 an M8 record with a reason gives the reason
%   H4 another check with no note: the code and name, no trailing colon
%   H5 membrane_verdicts writes an M8 note when M8 fails, none when it passes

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

tab = rabbit_reconstruction_tab();
le = char(8804);
% The failed run 803e26b3: loop 2 is the open edge (91.3 mm), loop 1 a hole of 75.8 mm
p = [75.8; 91.3];
m8 = struct('n_boundary_edges', 45, 'n_loops', 2, 'watertight', false, 'rim_loop', 2, ...
    'rim_perimeter', 91.3, 'total_boundary_perimeter', sum(p), 'hole_fraction_by_perimeter', 0.4537, ...
    'loop_perimeters', p, 'loop_edge_counts', [20; 25]);
g_fail = struct('pass', false, 'verdict', 'FAIL', 'measured', m8);

%% H1: failing M8, as a gates JSON read back gives it
gj = jsondecode(jsonencode(g_fail));
[t1, l1] = tab.mesh_check_words('M8', gj, '', ' mm');
want1 = 'M8 holes: 2 boundary loops; besides the open edge (91.3 mm), a loop of 75.8 mm (45.4 % of the boundary)';
check('H1 failing M8 (run 803e26b3): the loops and their share, with the limit', strcmp(t1, want1) && ...
    strcmp(l1, sprintf('pass %s 5 %% of the boundary besides the open edge', le)) && ~endsWith(t1, ':'), ...
    sprintf('"%s" / "%s"', t1, l1));

%% H1b: synthetic, the open edge is loop 1
ps = [300; 75.8];
ms = struct('n_boundary_edges', 120, 'n_loops', 2, 'watertight', false, 'rim_loop', 1, ...
    'rim_perimeter', 300, 'total_boundary_perimeter', sum(ps), 'hole_fraction_by_perimeter', 1 - 300 / sum(ps), ...
    'loop_perimeters', ps, 'loop_edge_counts', [100; 20]);
t1b = tab.mesh_check_words('M8', struct('pass', false, 'verdict', 'FAIL', 'measured', ms), '', ' mm');
want1b = 'M8 holes: 2 boundary loops; besides the open edge (300.0 mm), a loop of 75.8 mm (20.2 % of the boundary)';
check('H1b synthetic, open edge loop 1', strcmp(t1b, want1b), sprintf('"%s"', t1b));

%% H2: passing M8 (one loop)
m2 = struct('n_boundary_edges', 100, 'n_loops', 1, 'watertight', false, 'rim_loop', 1, ...
    'rim_perimeter', 300, 'total_boundary_perimeter', 300, 'hole_fraction_by_perimeter', 0, ...
    'loop_perimeters', 300, 'loop_edge_counts', 100);
[t2, l2] = tab.mesh_check_words('M8', struct('pass', true, 'verdict', 'PASS', 'measured', m2), '', ' mm');
check('H2 passing M8: the code and name only', strcmp(t2, 'M8 holes') && isempty(l2), sprintf('"%s" / "%s"', t2, l2));

%% H3: a record with a reason
[t3, l3] = tab.mesh_check_words('M8', struct('pass', false, 'verdict', 'FAIL', ...
    'measured', struct('n_boundary_edges', 0, 'reason', 'no faces')), '', ' mm');
check('H3 M8 with a reason: the reason', strcmp(t3, 'M8 holes: no faces') && isempty(l3), sprintf('"%s" / "%s"', t3, l3));

%% H4: another check with no note
[t4, l4] = tab.mesh_check_words('M5', struct('pass', false, 'verdict', 'FAIL', 'measured', struct()), '', ' mm');
[t4b, ~] = tab.mesh_check_words('M5', struct('pass', false, 'verdict', 'FAIL', 'measured', struct()), '3 pieces', ' mm');
check('H4 another check without a note: no trailing colon', strcmp(t4, 'M5 pieces') && isempty(l4) && ...
    strcmp(t4b, 'M5 pieces: 3 pieces'), sprintf('"%s" / "%s" / "%s"', t4, l4, t4b));

%% H5: membrane_verdicts' M8 note
g = struct();
for k = 1:10
    g.(sprintf('M%d', k)) = struct('pass', true, 'measured', struct());
end
g.M4.measured = struct('agreement', 0.995, 'agreement_within_10deg_of_grazing', 0.999, 'n_observations', 1000);
g.M7.measured = struct('reason', '', 'support', 0.5, 'med_cloud_to_surface', 0.05, ...
    'p95_cloud_to_surface', 0.25, 'vertices_within_support', 0.99);
g.M9.measured = struct('aggregate_direct', 0.99, 'cameras_below_95', [], 'n_vertices_observed', 100, ...
    'vertices_with_direct_fraction', 1);
g.M8 = struct('pass', false, 'measured', m8);
[v5, n5] = rabbit_mesh_cleanup.membrane_verdicts(g);
j5 = find(strcmp({n5.code}, 'M8'), 1);
note5 = '';
if ~isempty(j5), note5 = n5(j5).text; end
g.M8 = struct('pass', true, 'measured', m2);
[~, n5p] = rabbit_mesh_cleanup.membrane_verdicts(g);
% The tab takes the limit from the note
[t5, l5] = tab.mesh_check_words('M8', jsondecode(jsonencode(v5.M8)), note5, ' mm');
check('H5 membrane_verdicts: an M8 note when M8 fails, none when it passes', strcmp(v5.M8.verdict, 'FAIL') && ...
    contains(note5, '2 boundary loops') && contains(note5, '75.8') && contains(note5, '45.4 %') && ...
    contains(note5, '(5 % for PASS)') && ~any(strcmp({n5p.code}, 'M8')) && strcmp(t5, want1) && ...
    strcmp(l5, sprintf('pass %s 5 %% of the boundary besides the open edge', le)), ...
    sprintf('"%s" / "%s"', note5, l5));

fprintf('PROBE_MESH_CHECK_WORDS_M8 RESULT: %d passed, %d failed\n', pass, fail);
if fail == 0
    fprintf('PROBE_OK probe_mesh_check_words_m8 %d/0\n', pass);
else
    fprintf('PROBE_FAIL probe_mesh_check_words_m8\n');
    error('%d check(s) failed.', fail);
end
end
