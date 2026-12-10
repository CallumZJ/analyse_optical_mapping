function probe_view_order
%% Probe: the canvas order of the four Views (define_regions, apply_regions, split_canvas)
% Collin Snitchler
% 10.12.2026
% Synthetic frame only (rotation 3, each pixel holding its own row and column):
%   O1 the legacy rows (View1, View2, View4, View3) with the turn by View give the canvas of the old turn by slot
%   O2 the rabbit rows give View1..View4 from left to right
%   O3 each View's tile is the same in both orders
%   O4 split_canvas gives each ROI row's crop back, in both orders
%   O5 the order a canvas is read with matters: the new canvas read in the legacy order is wrong
%   O6 canvas_order_of and canvas_order_for: given, else the ROI JSON's, else the legacy order
%   O7 rabbit_om_recipe.canvas_split follows the recorded order
%   O8 an order that is not an order of the regions is refused
%   O9 canvas_reorder: a legacy canvas image (area, ROI mask) becomes the new canvas; binned and logical too
%   O10 canvas_reorder: a rectangle and a polygon move with their View; same order: unchanged
%   O11 canvas_reorder: an ellipse's or a circle's Center (1x2) moves with its View
% Usage: matlab -batch "addpath('<repo>/tests'); probe_view_order"
repo_dir = fileparts(fileparts(mfilename('fullpath')));
addpath(repo_dir);
pass = 0;
fail = 0;

%% Source frame: four regions of different sizes, View1..View4 from left to right
[cc, rr] = meshgrid(1:200, 1:70);
frame = rr + 1000 * cc;
by_view = [6 5 55 44; 4 50 61 89; 8 95 58 139; 3 145 64 190];   % View1..View4: r1 c1 r2 c2
src = by_view([2 3 1 4], :);                                      % ROI rows: View2; View3; View1; View4
rb_view = [by_view, by_view(:, 3) - by_view(:, 1) + 1, by_view(:, 4) - by_view(:, 2) + 1];
rb_legacy = rb_view([1 2 4 3], :);                                % define_regions before 10 Dec 2026
rb_new = rb_view;                                                 % the rabbit panoramic rig from 10 Dec 2026

legacy = assemble(frame, rb_legacy, true);
old_rule = assemble(frame, rb_legacy, false);
record('O1 legacy rows: the turn by View gives the old canvas', isequaln(legacy, old_rule), ...
    sprintf('canvas %s', mat2str(size(legacy))));

%% Columns of each View on the canvas
new = assemble(frame, rb_new, true);
cols_new = view_of_cols(new);
cols_legacy = view_of_cols(legacy);
record('O2 rabbit rows: View1..View4 from left to right', issorted(cols_new) && isequal(unique(cols_new), 1:4), ...
    sprintf('order new %s, legacy %s', mat2str(run_order(cols_new)), mat2str(run_order(cols_legacy))));

same = true;
for v = 1:4
    same = same && isequaln(new(:, cols_new == v), legacy(:, cols_legacy == v));
end
record('O3 each View looks the same in both orders', same, '');

%% Split back
order_new = rabbit_rhythm_reproject.canvas_order_of(rb_new);
order_legacy = rabbit_rhythm_reproject.canvas_order_of(rb_legacy);
v_new = rabbit_rhythm_reproject.split_canvas(new, src, 3, order_new);
v_legacy = rabbit_rhythm_reproject.split_canvas(legacy, src, 3, []);
ok = true;
for j = 1:4
    crop = frame(src(j, 1):src(j, 3), src(j, 2):src(j, 4));
    ok = ok && isequal(v_new{j}, crop) && isequal(v_legacy{j}, crop);
end
record('O4 split_canvas gives each ROI row its crop, in both orders', ok, '');

wrong = false;
try
    v_wrong = rabbit_rhythm_reproject.split_canvas(new, src, 3, []);
    for j = 1:4
        crop = frame(src(j, 1):src(j, 3), src(j, 2):src(j, 4));
        wrong = wrong || ~isequal(v_wrong{j}, crop);
    end
catch
    wrong = true;
end
record('O5 the new canvas read in the legacy order is wrong', wrong, '');

payload = struct('region_bounds_src', src);
payload_new = payload;
payload_new.canvas_order = [1 2 3 4];
record('O6 canvas_order_of, canvas_order_for: given, else JSON, else legacy', ...
    isequal(order_new, 1:4) && isequal(order_legacy, [1 2 4 3]) && ...
    isequal(rabbit_rhythm_reproject.canvas_order_for(payload, [], 3), [1 2 4 3]) && ...
    isequal(rabbit_rhythm_reproject.canvas_order_for(payload_new, [], 3), 1:4) && ...
    isequal(rabbit_rhythm_reproject.canvas_order_for(payload, 1:4, 3), 1:4), ...
    sprintf('of new %s, of legacy %s', mat2str(order_new), mat2str(order_legacy)));

%% The recipe's split
geo = struct('region_bounds_src', src, 'rotation', 3, 'canvas_hw_unbinned', size(new), 'canvas_order', order_new);
split = rabbit_om_recipe.canvas_split(geo);
geo_legacy = rmfield(geo, 'canvas_order');
split_legacy = rabbit_om_recipe.canvas_split(geo_legacy);
ok = true;
for j = 1:4
    crop = frame(src(j, 1):src(j, 3), src(j, 2):src(j, 4));
    ok = ok && isequal(new(split{j}), crop) && isequal(legacy(split_legacy{j}), crop);
end
record('O7 rabbit_om_recipe.canvas_split follows the recorded order', ok, '');

refused = false;
try
    rabbit_rhythm_reproject.split_canvas(new, src, 3, [1 2 2 4]);
catch me
    refused = strcmp(me.identifier, 'analyse_om:Reprojection:BadCanvasOrder');
end
record('O8 an order that is not an order of the regions is refused', refused, '');

%% Saved areas and ROIs
moved = rabbit_rhythm_reproject.canvas_reorder(legacy, rb_new, 3, [], size(new, 2));
back = rabbit_rhythm_reproject.canvas_reorder(new, rb_legacy, 3, 1:4, size(new, 2));
lb = legacy(1:2:end, 1:2:end);                       % a 2x binned image, block widths kept
nb = rabbit_rhythm_reproject.canvas_reorder(lb, rb_new, 3, [], size(lb, 2));
views_b = view_of_cols(nb);
logical_moved = rabbit_rhythm_reproject.canvas_reorder(isfinite(legacy), rb_new, 3, [], size(new, 2));   % a 0/1 mask stored as logical
record('O9 a legacy canvas image becomes the new one (and back); binned too', isequaln(moved, new) && isequaln(back, legacy) && ...
    issorted(views_b) && isequal(logical_moved, isfinite(new)), sprintf('binned order %s', mat2str(run_order(views_b))));

c3 = find(cols_legacy == 3);
c3n = find(cols_new == 3);
rect = [c3(1) + 4, 10, 6, 5];
poly = [c3(1) + 3, 12; c3(1) + 9, 12; c3(1) + 6, 20];
rect_n = rabbit_rhythm_reproject.canvas_reorder(rect, rb_new, 3, [], size(new, 2));
poly_n = rabbit_rhythm_reproject.canvas_reorder({poly}, rb_new, 3, [], size(new, 2));
same_order = rabbit_rhythm_reproject.canvas_reorder(rect, rb_new, 3, 1:4, size(new, 2));
record('O10 a rectangle and a polygon move with their View; same order unchanged', ...
    isequal(rect_n, rect + [c3n(1) - c3(1) 0 0 0]) && isequal(poly_n{1}(:, 1), poly(:, 1) + c3n(1) - c3(1)) && ...
    isequal(poly_n{1}(:, 2), poly(:, 2)) && isequal(same_order, rect), ...
    sprintf('View3 starts at column %d (legacy) and %d (new)', c3(1), c3n(1)));

centre = [c3(1) + 5, 14];                            % Center of an ellipse or circle ROI (no Position)
centre_n = rabbit_rhythm_reproject.canvas_reorder(centre, rb_new, 3, [], size(new, 2));
record('O11 an ellipse''s Center moves with its View', isequal(centre_n, centre + [c3n(1) - c3(1) 0]), ...
    sprintf('Center %s becomes %s', mat2str(centre), mat2str(centre_n)));

fprintf('PROBE_VIEW_ORDER RESULT: %d passed, %d failed\n', pass, fail);
if fail > 0
    error('PROBE_FAIL probe_view_order');
end
fprintf('PROBE_OK probe_view_order %d/0\n', pass);

    function C = assemble(frame, rb, by_view)
        % apply_regions for four views, rotation 3: by View (now) or by slot (before 10 Dec 2026)
        if by_view
            [~, turn] = rabbit_rhythm_reproject.canvas_slots(rb, 3, rabbit_rhythm_reproject.canvas_order_of(rb));
        else
            turn = 1:4;
        end
        H = max(rb(:, 6));
        C = nan(H, sum(rb(:, 5)));
        start = 1;
        for k = 1:4
            R = frame(rb(k, 1):rb(k, 3), rb(k, 2):rb(k, 4));
            switch turn(k)
                case 1
                    T = rot90(R);
                case 3
                    T = fliplr(rot90(fliplr(R)));
                otherwise
                    T = fliplr(rot90(fliplr(flipud(R))));
            end
            C(1 + floor((H - size(T, 1)) / 2) + (0:size(T, 1) - 1), start:start + size(T, 2) - 1) = T;
            start = start + size(T, 2);
        end
    end

    function v = view_of_cols(C)
        % The View whose region holds each canvas column's pixels
        v = zeros(1, size(C, 2));
        for k = 1:size(C, 2)
            x = C(isfinite(C(:, k)), k);
            c = floor(x(1) / 1000);
            v(k) = find(c >= by_view(:, 2) & c <= by_view(:, 4), 1);
        end
    end

    function o = run_order(cols)
        o = cols([true, diff(cols) ~= 0]);
    end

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
