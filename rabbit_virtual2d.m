classdef rabbit_virtual2d
    %% 3D to 2D: the real 2D maps against the virtual recording's, and the zero gap between them
    % Collin Snitchler
    % 08.12.2026
    % Purpose: the virtual recording is the 3D mesh data imaged back
    %          through View1..View4. The app processes it like the real
    %          recording, so its run has an om2d.mat with the same fields.
    %          Each activation map counts from its own zero (earliest
    %          pixel or a typed New zero). The zero gap is the part of the
    %          map difference that is not a difference in upstroke time:
    %            D = median(map_virtual - map_real)
    %            U = median(u_virtual - u_real)
    %            zero gap = median((map_virtual - map_real) - (u_virtual - u_real))
    %          over the pixels both maps have. u is the sub-sample peak of
    %          the first difference of the averaged trace (ms from the
    %          window start). Same numbers as the paper figure's Python
    % Calls:
    %   C = rabbit_virtual2d.compare(real_run_dir, virtual_run_dir)
    %   rabbit_virtual2d.link(real_run_dir, virtual_run_dir)   '' removes the link
    %   virtual_run_dir = rabbit_virtual2d.linked(real_run_dir)   '' when none
    %   [C, why] = rabbit_virtual2d.cached(real_run_dir)   [] with why when it cannot be made
    %   lines = rabbit_virtual2d.zero_text(C);  t = rabbit_virtual2d.zero_line(C)
    %   fig = rabbit_virtual2d.zero_figure(C, why)
    %   u_ms = rabbit_virtual2d.upstroke_times(time_s, stack_raw)
    % Files: <real run>/outputs/reprojection/virtual2d.json (the link);
    % <real run>/outputs/reprojection/mesh3d/virtual2d_compare.mat (C) and
    % virtual2d_compare.json (its numbers), remade when either om2d.mat is
    % newer or the link names another run

    properties (Constant)
        LABEL = '3D to 2D (virtual)';
        LINK_FILE = 'virtual2d.json';
        CACHE_FILE = 'virtual2d_compare.mat';
        CACHE_JSON = 'virtual2d_compare.json';
    end

    methods (Static)

        function C = compare(real_run_dir, virtual_run_dir)
            %% Shared pixels, map and upstroke-time differences, zero gap, APD<p> and the ROI 1 curves of both runs
            real_run_dir = char(real_run_dir);
            virtual_run_dir = char(virtual_run_dir);
            [Or, fr] = rabbit_virtual2d.load_om2d(real_run_dir);
            [Ov, fv] = rabbit_virtual2d.load_om2d(virtual_run_dir);
            if ~isequal(size(Or.activation), size(Ov.activation))
                error('analyse_om:Virtual2d:Canvas', 'The two activation maps differ in size (%s and %s).', ...
                    mat2str(size(Or.activation)), mat2str(size(Ov.activation)));
            end
            ur = rabbit_virtual2d.upstroke_times(Or.time_s, Or.stack_raw);
            uv = rabbit_virtual2d.upstroke_times(Ov.time_s, Ov.stack_raw);
            ir = double(Or.stack_idx(:));
            iv = double(Ov.stack_idx(:));
            if numel(ir) ~= numel(ur) || numel(iv) ~= numel(uv)
                error('analyse_om:Virtual2d:Stack', 'stack_idx and stack_raw do not match in one of the runs.');
            end
            % Shared canvas pixels, sorted, first occurrence in each stack
            [common, i1, i2] = intersect(ir, iv);
            ar = Or.activation(:);
            av = Ov.activation(:);
            mr = ar(common);
            mv = av(common);
            u_r = ur(i1);
            u_v = uv(i2);
            ok = isfinite(mr) & isfinite(mv);
            dm = mv - mr;
            du = u_v - u_r;
            C = struct();
            C.real_run_dir = real_run_dir;
            C.virtual_run_dir = virtual_run_dir;
            C.n = nnz(ok);
            C.D_ms = double(median(dm(ok)));
            C.U_ms = double(median(du(ok)));
            C.C_ms = double(median(double(dm(ok)) - du(ok)));
            C.corr_map_upstroke_real = rabbit_virtual2d.corr_of(mr(ok), u_r(ok));
            C.corr_map_upstroke_virtual = rabbit_virtual2d.corr_of(mv(ok), u_v(ok));
            % Per shared pixel (ok: both maps have a value)
            C.idx = common(:);
            C.ok = ok(:);
            C.map_real = double(mr(:));
            C.map_virtual = double(mv(:));
            C.u_real = u_r(:);
            C.u_virtual = u_v(:);
            C.zero_real_ms = double(rabbit_virtual2d.field_or(Or, 'zero_offset_ms', NaN));
            C.zero_virtual_ms = double(rabbit_virtual2d.field_or(Ov, 'zero_offset_ms', NaN));
            % APD<p> over the kept map pixels
            C.apd_real = rabbit_virtual2d.apd_of(Or);
            C.apd_virtual = rabbit_virtual2d.apd_of(Ov);
            C.apd_median_real_ms = median(C.apd_real);
            C.apd_median_virtual_ms = median(C.apd_virtual);
            % ROI 1 averaged AP of each run, by the AP tab's own code
            [C.ap_real, C.apd_name] = rabbit_virtual2d.roi1_curve(real_run_dir);
            C.ap_virtual = rabbit_virtual2d.roi1_curve(virtual_run_dir);
            % The files compared, for the cache
            C.om2d_real = fr;
            C.om2d_virtual = fv;
            C.date_real = rabbit_virtual2d.file_date(fr);
            C.date_virtual = rabbit_virtual2d.file_date(fv);
            C.from_cache = false;
        end

        function link(real_run_dir, virtual_run_dir)
            %% Record the virtual run of a real run (virtual2d.json); an empty virtual_run_dir removes the link
            proj = fullfile(char(real_run_dir), 'outputs', 'reprojection');
            f = fullfile(proj, rabbit_virtual2d.LINK_FILE);
            if isempty(virtual_run_dir)
                if exist(f, 'file') == 2, delete(f); end
                return;
            end
            if ~isfolder(proj)
                error('analyse_om:Virtual2d:NoRun', 'No reprojection folder in %s.', char(real_run_dir));
            end
            if exist(rabbit_virtual2d.om2d_file(virtual_run_dir), 'file') ~= 2
                error('analyse_om:Virtual2d:NoOm2d', 'The virtual run has no om2d.mat (%s).', ...
                    rabbit_virtual2d.om2d_file(virtual_run_dir));
            end
            J = struct('schema', 'virtual2d.v1', 'virtual_run_dir', char(virtual_run_dir));
            fid = fopen(f, 'w');
            if fid < 0, error('analyse_om:Virtual2d:Write', 'Cannot write %s.', f); end
            fprintf(fid, '%s', jsonencode(J, 'PrettyPrint', true));
            fclose(fid);
        end

        function virtual_run_dir = linked(real_run_dir)
            %% The virtual run recorded for this run, '' when none
            virtual_run_dir = '';
            f = fullfile(char(real_run_dir), 'outputs', 'reprojection', rabbit_virtual2d.LINK_FILE);
            if exist(f, 'file') ~= 2, return; end
            try
                J = jsondecode(fileread(f));
            catch
                return;
            end
            if isstruct(J) && isfield(J, 'virtual_run_dir') && (ischar(J.virtual_run_dir) || isstring(J.virtual_run_dir))
                virtual_run_dir = char(J.virtual_run_dir);
            end
        end

        function [C, why] = cached(real_run_dir)
            %% The comparison of the linked runs, from the cache when it is newer than both om2d.mat; [] with why if not made
            C = [];
            why = '';
            real_run_dir = char(real_run_dir);
            virtual_run_dir = rabbit_virtual2d.linked(real_run_dir);
            if isempty(virtual_run_dir)
                why = 'no 3D to 2D run is linked to this run';
                return;
            end
            fr = rabbit_virtual2d.om2d_file(real_run_dir);
            fv = rabbit_virtual2d.om2d_file(virtual_run_dir);
            if exist(fr, 'file') ~= 2
                why = sprintf('this run has no 2D results (%s)', fr);
                return;
            end
            if exist(fv, 'file') ~= 2
                why = sprintf('the 3D to 2D run has no 2D results (%s)', fv);
                return;
            end
            m3 = fileparts(fr);
            cache = fullfile(m3, rabbit_virtual2d.CACHE_FILE);
            if exist(cache, 'file') == 2 && ...
                    rabbit_virtual2d.file_date(cache) >= max(rabbit_virtual2d.file_date(fr), rabbit_virtual2d.file_date(fv))
                W = load(cache, 'C');
                if isfield(W, 'C') && isstruct(W.C) && isfield(W.C, 'C_ms') && isfield(W.C, 'virtual_run_dir') && ...
                        strcmp(W.C.virtual_run_dir, virtual_run_dir)
                    C = W.C;
                    C.from_cache = true;
                    return;
                end
            end
            C = rabbit_virtual2d.compare(real_run_dir, virtual_run_dir);
            save(cache, 'C');
            J = struct('schema', 'virtual2d_compare.v1', 'real_run_dir', C.real_run_dir, ...
                'virtual_run_dir', C.virtual_run_dir, 'n', C.n, 'D_ms', C.D_ms, 'U_ms', C.U_ms, 'C_ms', C.C_ms, ...
                'corr_map_upstroke_real', C.corr_map_upstroke_real, ...
                'corr_map_upstroke_virtual', C.corr_map_upstroke_virtual, 'apd_name', C.apd_name, ...
                'apd_median_real_ms', C.apd_median_real_ms, 'apd_median_virtual_ms', C.apd_median_virtual_ms);
            fid = fopen(fullfile(m3, rabbit_virtual2d.CACHE_JSON), 'w');
            if fid >= 0
                fprintf(fid, '%s', jsonencode(J, 'PrettyPrint', true));
                fclose(fid);
            end
        end

        function lines = zero_text(C)
            %% The zero gap in words, one sentence a line
            lines = {sprintf('Shared pixels: %d (in both stacks, with a value on both activation maps)', C.n), ...
                'Each activation map counts from its own zero (its earliest pixel, or a typed New zero)', ...
                sprintf('Map difference (virtual - real), median: %+.2f ms', C.D_ms), ...
                sprintf('Upstroke-time difference (virtual - real), median: %+.2f ms', C.U_ms), ...
                sprintf('Zero gap = map difference - upstroke-time difference (per pixel, then median): %+.2f ms', ...
                C.C_ms), ...
                'The virtual activation is shifted by the zero gap so both maps count from the same zero;', ...
                'the upstroke-time difference is a real timing difference and is kept'};
        end

        function t = zero_line(C)
            %% The zero gap in one line, for the AP tab's note
            t = sprintf(['Zero gap %.2f ms, the constant between the two maps'' zeros: per shared pixel the map ' ...
                'difference minus the upstroke-time difference, median over %d pixels (medians of the two: %.2f and %.2f ms)'], ...
                C.C_ms, C.n, C.D_ms, C.U_ms);
        end

        function fig = zero_figure(C, why)
            %% Window with the zero gap in words and its per-pixel histogram
            if nargin < 2, why = ''; end
            vis = 'on';
            if strcmp(getenv('OM_APP_HEADLESS'), '1'), vis = 'off'; end
            delete(findall(groot, 'Tag', 'viewer_virtual_zero_fig'));
            fig = figure('Name', '3D to 2D: zero', 'NumberTitle', 'off', 'Tag', 'viewer_virtual_zero_fig', ...
                'Visible', vis, 'Color', 'w', 'MenuBar', 'none', 'ToolBar', 'none', 'Position', [100 100 760 560]);
            if isempty(C)
                lines = {'The 3D to 2D comparison could not be made:', why};
            else
                lines = rabbit_virtual2d.zero_text(C);
            end
            uicontrol(fig, 'Style', 'text', 'String', lines, 'Units', 'normalized', 'Position', [0.05 0.70 0.90 0.27], ...
                'HorizontalAlignment', 'left', 'BackgroundColor', 'w', 'Tag', 'viewer_virtual_zero_text');
            if isempty(C), return; end
            ax = axes(fig, 'Position', [0.10 0.12 0.85 0.50], 'Tag', 'viewer_virtual_zero_ax');
            hold(ax, 'on');
            gap = (C.map_virtual(C.ok) - C.map_real(C.ok)) - (C.u_virtual(C.ok) - C.u_real(C.ok));
            gap = gap(isfinite(gap));
            if ~isempty(gap)
                % Axis over the middle 99 % of the pixels
                lim = rabbit_viewer3d.weighted_prctile(gap, ones(size(gap)), [0.5 99.5]);
                edges = (floor(lim(1) * 4) / 4):0.25:(ceil(lim(2) * 4) / 4 + 0.25);
                n = histcounts(gap, edges);
                stairs(ax, edges, [n n(end)], 'Color', rabbit_viewer3d.COL_VIRTUAL, 'LineWidth', 1.2, ...
                    'Tag', 'viewer_virtual_zero_hist');
                line(ax, C.C_ms * [1 1], [0 max(n)], 'Color', [0 0 0], 'LineStyle', ':', 'LineWidth', 1.2, ...
                    'Tag', 'viewer_virtual_zero_median', 'UserData', C.C_ms);
                xlim(ax, edges([1 end]));
            end
            xlabel(ax, 'Map difference - upstroke-time difference (ms), 0.25 ms bins');
            ylabel(ax, 'Pixels');
            title(ax, sprintf('Zero gap per pixel; dotted: median %+.2f ms', C.C_ms), 'FontWeight', 'normal', ...
                'Interpreter', 'none');
            % Saved as PNG, JPG or PDF, and the per-pixel numbers as CSV (om_export)
            om_export.attach(ax, struct('name', 'zero_gap', 'csv', @(path) rabbit_virtual2d.zero_csv(C, path)));
        end

        function zero_csv(C, path)
            %% Per shared pixel: both maps, both upstroke times and the zero gap (ms)
            p = find(C.ok(:));
            gap = (C.map_virtual(p) - C.map_real(p)) - (C.u_virtual(p) - C.u_real(p));
            om_export.write_table(path, {'pixel', 'map_raw_to_2d_ms', 'map_3d_to_2d_ms', 'upstroke_raw_to_2d_ms', ...
                'upstroke_3d_to_2d_ms', 'zero_gap_ms'}, {p, C.map_real(p), C.map_virtual(p), C.u_real(p), C.u_virtual(p), gap});
        end

        function u_ms = upstroke_times(time_s, stack_raw)
            %% Sub-sample upstroke time of each stack column (ms from the window start)
            % Peak of the first difference, moved to the vertex of the
            % parabola through it and its neighbours (at most one sample),
            % plus half a sample because a difference sits between samples.
            % Double precision, as in the figure's Python
            t = double(time_s(:));
            sr = double(stack_raw);
            if size(sr, 1) ~= numel(t), sr = sr.'; end
            d = diff(sr, 1, 1);
            [n, c] = size(d);
            [~, k] = max(d, [], 1);
            k0 = k - 1; % 0-based, as in the figure's Python
            kk = min(max(k0, 1), n - 2) + 1; % centre row, kept off the ends
            cols = 1:c;
            a = d(sub2ind([n c], kk - 1, cols));
            b = d(sub2ind([n c], kk, cols));
            cc = d(sub2ind([n c], kk + 1, cols));
            den = a - 2 * b + cc;
            big = abs(den) > 1e-12;
            den_safe = den;
            den_safe(~big) = 1;
            off = 0.5 * (a - cc) ./ den_safe;
            off(~big) = 0;
            off(off < -1) = -1; % NaN kept
            off(off > 1) = 1;
            u_ms = ((double(k0) + double(off)) + 0.5) * double(t(2) - t(1)) * 1000;
            u_ms = u_ms(:);
        end

    end

    methods (Static, Access = private)

        function f = om2d_file(run_dir)
            f = fullfile(char(run_dir), 'outputs', 'reprojection', 'mesh3d', 'om2d.mat');
        end

        function [O, f] = load_om2d(run_dir)
            %% A run's om2d.mat with the fields the comparison needs
            f = rabbit_virtual2d.om2d_file(run_dir);
            if exist(f, 'file') ~= 2
                error('analyse_om:Virtual2d:NoOm2d', 'No om2d.mat in %s.', char(run_dir));
            end
            O = load(f);
            if isfield(O, 'om2d') && isstruct(O.om2d), O = O.om2d; end
            need = {'activation', 'stack_raw', 'stack_idx', 'time_s'};
            for k = 1:numel(need)
                if ~isfield(O, need{k}) || isempty(O.(need{k}))
                    error('analyse_om:Virtual2d:Fields', 'om2d.mat has no %s (%s).', need{k}, f);
                end
            end
        end

        function r = corr_of(x, y)
            %% Pearson r, NaN for fewer than two pixels
            r = NaN;
            if numel(x) < 2, return; end
            R = corrcoef(double(x(:)), double(y(:)));
            r = R(1, 2);
        end

        function v = apd_of(O)
            %% APD<p> of the kept map pixels with a value, as a column
            v = zeros(0, 1);
            if ~isfield(O, 'apd') || isempty(O.apd), return; end
            a = double(O.apd);
            keep = true(size(a));
            if isfield(O, 'keep') && isequal(size(O.keep), size(a)), keep = logical(O.keep); end
            v = a(keep & isfinite(a));
            v = v(:);
        end

        function [cu, apd_name] = roi1_curve(run_dir)
            %% ROI 1 averaged AP of the 2D map, by rabbit_viewer3d.roi_curves (t in s, v rescaled 0-1)
            S = rabbit_viewer3d.signals_model(run_dir);
            apd_name = S.apd_name;
            cu = struct('t', [], 'v', [], 'apd', NaN, 'zero', NaN, 'beat_ms', NaN, 'name', '');
            curves = rabbit_viewer3d.roi_curves(S, 1);
            k = find(strcmp({curves.tag}, '2d'), 1);
            if isempty(k), return; end
            c = curves(k);
            cu.t = double(c.t(:)');
            cu.v = double(c.v(:)');
            cu.apd = double(c.apd);
            cu.zero = double(c.zero);
            cu.beat_ms = double(c.beat_ms);
            cu.name = c.name;
        end

        function d = file_date(f)
            d = NaN;
            s = dir(f);
            if isscalar(s), d = s.datenum; end
        end

        function v = field_or(s, name, default)
            if isstruct(s) && isfield(s, name) && ~isempty(s.(name))
                v = s.(name);
            else
                v = default;
            end
        end

    end
end
