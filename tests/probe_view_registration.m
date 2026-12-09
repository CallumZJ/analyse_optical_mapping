function probe_view_registration
%% Probe: View registration and the feathered blend (rabbit_multiview_projection)
% Collin Snitchler
% 09.12.2026
% Synthetic masks and operators only:
%   R1 best_shift finds a disc moved by [4 -3] px, IoU 1 after
%   R2 a shift that gains less than REGISTER_MIN_GAIN leaves the mask where it is
%   R3 the largest shift is kept to: a disc 12 px off is not moved past 5 px
%   W1 feathered weights: cos(theta) x ramp from MinEdgeEdge x angle taper, normalised
%   W2 a View at the edge threshold or at the angle cap has weight 0; capped-only faces skip the taper
%   W3 a face whose Views are all at weight 0 keeps RHYTHM's weights
%   W4 an operator saved without WeightRule blends with RHYTHM's rule
%   W5 a WeightRule other than feathered or rhythm is refused
%   W6 feathered: a face with one View below MinEdgeOneView is low confidence; two Views, or RHYTHM's rule, are not
% Usage: matlab -batch "addpath('<repo>/tests'); probe_view_registration"
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
pass = 0;
fail = 0;

%% Registration
[x, y] = meshgrid(1:120, 1:100);
disc = @(cx, cy) (x - cx) .^ 2 + (y - cy) .^ 2 <= 30 ^ 2;
[d, iou_before, iou_after] = rabbit_multiview_projection.best_shift(disc(56, 53), disc(60, 50), 10);
record('R1 a disc moved by [4 -3] px is found', isequal(d, [4 -3]) && iou_after == 1 && iou_before < 0.95, ...
    sprintf('shift %s, IoU %.3f -> %.3f', mat2str(d), iou_before, iou_after));
% One stray pixel outside the outline: a whole-pixel move towards it gains next to nothing
a = disc(60, 50);
b = a;
b(50, 95) = true;
[d2, iou_before_2, iou_after_2] = rabbit_multiview_projection.best_shift(a, b, 10);
record('R2 no move without a real gain', isequal(d2, [0 0]) && iou_before_2 == iou_after_2 && iou_before_2 < 1, ...
    sprintf('shift %s, IoU %.4f -> %.4f', mat2str(d2), iou_before_2, iou_after_2));
d3 = rabbit_multiview_projection.best_shift(disc(48, 50), disc(60, 50), 5);
record('R3 the largest shift is kept to', isequal(d3, [5 0]), sprintf('shift %s', mat2str(d3)));

%% Feathered blend on a hand-made operator: 4 faces, 2 Views
theta = [0 60; 30 70; 50 85; 86 88];
ledge = [1 0.775; 0.55 1; 1 1; 1 1];
o = rabbit_multiview_projection.defaults(struct());
op = struct('S', {{speye(4), speye(4)}}, 'theta', theta, 'ledge', ledge, 'capped_only', [false; false; false; true], ...
    'one_low_left', false(4, 1), 'params', o);
use = true(4, 2);
opf = rabbit_multiview_projection.blend(op, use);
ramp = min(1, max(0, (ledge - 0.55) / 0.45));
taper = min(1, max(0, (85 - theta) / 20));
taper(4, :) = 1;
w = cosd(theta) .* ramp .* taper;
w = w ./ sum(w, 2);
record('W1 feathered weights: cos(theta) x ramp x taper, normalised', max(abs(opf.weights(1:3, :) - w(1:3, :)), [], 'all') < 1e-12, ...
    sprintf('weights %s', mat2str(opf.weights, 3)));
record('W2 at the edge threshold or the angle cap a View has weight 0; capped-only faces skip the taper', ...
    opf.weights(2, 1) == 0 && opf.weights(3, 2) == 0 && all(opf.weights(4, :) > 0), ...
    sprintf('face 2 View1 %.3f, face 3 View2 %.3f, face 4 %s', opf.weights(2, 1), opf.weights(3, 2), ...
    mat2str(opf.weights(4, :), 3)));
op0 = op;
op0.ledge = [0.55 0.55; 1 1; 1 1; 1 1];
op0.capped_only = false(4, 1);
op0z = rabbit_multiview_projection.blend(op0, use);
w_rhythm = cosd(theta(1, :)) * 0.55;
record('W3 a face whose Views are all at weight 0 keeps RHYTHM''s weights', ...
    max(abs(op0z.weights(1, :) - w_rhythm / sum(w_rhythm))) < 1e-12, sprintf('face 1 %s', mat2str(op0z.weights(1, :), 3)));
opr = op;
opr.params = rmfield(o, 'WeightRule');
opr = rabbit_multiview_projection.blend(opr, use);
w_rhythm_all = cosd(theta) .* ledge;
w_rhythm_all = w_rhythm_all ./ sum(w_rhythm_all, 2);
record('W4 an operator saved without WeightRule blends with RHYTHM''s rule', ...
    max(abs(opr.weights - w_rhythm_all), [], 'all') < 1e-12, sprintf('max |diff| %.2g', max(abs(opr.weights - w_rhythm_all), [], 'all')));
refused = false;
try
    rabbit_multiview_projection.defaults(struct('WeightRule', 'linear'));
catch ME
    refused = strcmp(ME.identifier, 'analyse_om:Reprojection:BadWeightRule');
end
record('W5 an unknown WeightRule is refused', refused, 'analyse_om:Reprojection:BadWeightRule');
% Faces 1 and 2 one View (edge 0.65 and 0.8), face 3 two Views at 0.65
op1 = struct('S', {{speye(3), speye(3)}}, 'theta', zeros(3, 2), 'ledge', [0.65 0.65; 0.8 0.8; 0.65 0.65], ...
    'capped_only', false(3, 1), 'one_low_left', false(3, 1), 'params', o);
use1 = [true false; true false; true true];
op1f = rabbit_multiview_projection.blend(op1, use1);
op1.params = rmfield(o, 'WeightRule');
op1r = rabbit_multiview_projection.blend(op1, use1);
record('W6 one View near its rim is low confidence (feathered only)', ...
    isequal(op1f.low(:)', [true false false]) && ~any(op1r.low), ...
    sprintf('feathered %s, RHYTHM %s', mat2str(op1f.low(:)'), mat2str(op1r.low(:)')));

fprintf('PROBE_VIEW_REGISTRATION RESULT: %d passed, %d failed\n', pass, fail);
if fail > 0
    error('PROBE_FAIL probe_view_registration');
end
fprintf('PROBE_OK probe_view_registration %d/0\n', pass);

    function record(name, condition, detail)
        if condition
            pass = pass + 1;
            result = 'PASS';
        else
            fail = fail + 1;
            result = 'FAIL';
        end
        fprintf('%s %s %s\n', name, result, detail);
    end
end
