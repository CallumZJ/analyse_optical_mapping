classdef rabbit_mesh3d_cv
    %% Conduction velocity on the heart's surface (3-D processed), with the CV tab's outlier removal
    % Collin Snitchler
    % 07.12.2026
    % Purpose: the CV tab's two methods, its 3 x 3 median and its Remove
    %          local outliers, done on the mesh with the CV step recorded in
    %          2-D (there are no 3-D settings). Each 2-D pixel window becomes
    %          a disc on the surface with the same area: the faces with data
    %          within r of the face's centroid that face the same way (on a
    %          sphere the cap within chord r has area pi r^2). Fits and
    %          tests run straight across View seams.
    %          - median3: area-weighted median over the 3 x 3 pixels' area
    %          - Bayly: quadratic in the face's tangent plane over the disc
    %            with the area of the 2-D (2 d_max)^2 square; |dt| < time max,
    %            normals within 45 deg, >= 6 points, rcond in pixel units
    %          - nearest: a plane over the 3 x 3 pixels' area, only where the
    %            whole disc has values and lies inside the open edge
    %          - outliers ('none' removes nothing, as 2-D): with Bayly the
    %            global cut at area-weighted mean + 3 SD (as
    %            rabbit_cv_map.bayly), then 'mean ± 2 SD' (faces whose whole
    %            disc has a speed and lies inside the open edge) or 'median ±
    %            3 MAD, edges too' (over the neighbours with a speed, at least
    %            9 pixels' area, then a direction-reversal test); speed and
    %            direction go together. The disc: recorded window and pixel
    %            median s_med_mm
    %          - near_simultaneous: a flag only, never a removal. act_view:
    %            the times for the per-View record (default act; 2-D uses the
    %            CV step's map, not median-smoothed). spread: the
    %            activation_spread block of mesh3d_manifest.json (views,
    %            iqr_ms, warn_below_ms as simultaneous_record_spread reads
    %            them, plus the share of faces); per View as 2-D with
    %            G.view_cover (area x cos, its pixel area), approximate with
    %            G.face_view only (largest-weight View, surface area), else
    %            one record. ratio: the IQR ratio per face (mm/ms), NaN where
    %            not tested
    %          - simultaneous: near_simultaneous on the fit's own times and
    %            disc. act before the CV step's cuts; dir, speed after
    %            outlier removal. Bayly: median3 times over r = 2 d_max /
    %            sqrt(pi); nearest: the 3 x 3 pixels' disc. Without speed the
    %            spread test only; flag_spread is the spread test alone. The
    %            per-View record uses the CV step's times, not smoothed
    % Inputs:  G        face geometry (rabbit_mesh3d.geometry): centroids,
    %                   normals, area, has_data, dist_open_edge (or
    %                   open_edge); optional face_view (View of each face's
    %                   largest weight) and rim (logical) for the records;
    %                   optional view_cover (nF x 4, the Views that see each
    %                   face) and view_cos (nF x 4, cos of the viewing angle)
    %                   for the per-View near-simultaneous record
    %          act      activation per face (ms), NaN where none
    %          cv_step  the recorded CV step (recipe cv: CV_settings,
    %                   outlier_window_px, s_med_mm, binning) or CV_settings
    %                   itself; new_zero_ms (or zero.new_zero_ms): sub-zero
    %                   times are left out only when it is > 0, as 2-D; not
    %                   given: left out
    %          px       pixel sizes per face (rabbit_mesh3d.pixel_sizes): pm,
    %                   mm per unbinned pixel (physical class)
    % Outputs: speed per face in mm/ms (= m/s); dir per face, a unit vector
    %          in the face's tangent plane (mesh frame); NaN where none
    % Sources: Bayly P.V. et al. (1998) "Estimation of conduction velocity
    %          vector fields from epicardial mapping data", IEEE Trans Biomed
    %          Eng 45(5):563-571 (as rabbit_cv_map.bayly)

    properties (Constant)
        COS_FIT = cosd(45)          % normals of a fit's points within 45 deg of the face's
        DIR_MIN_R = 0.7             % direction test: neighbours' mean resultant length at least this
        DIR_MIN_ANGLE = 90          % and the arrow more than this (deg) from their mean direction
        DIR_MIN_N = 6               % and at least this many neighbours
        DIR_MIN_PROJ = 0.3          % a neighbour's direction shorter than this in the face's plane is left out
        MAX_PASSES = 20             % outlier removal passes at most
        SIMULTANEOUS_MM_PER_MS = 1.5    % faster than this across the disc: nearly at once
        BLOCK = 2000                % faces per neighbour search (memory)
    end

    methods (Static)

        function [speed, dir, rec] = bayly(G, act, cv_step, px)
            %% Bayly on the surface: a quadratic in each face's tangent plane over the 2-D window's area
            % The 2-D window is |dr|, |dc| < d_max, a (2 d_max)^2 square;
            % here the disc of that area, r = 2 d_max / sqrt(pi). Times are
            % median-smoothed first when the CV step had it on
            g = rabbit_mesh3d_cv.geo(G);
            s = rabbit_mesh3d_cv.settings_of(cv_step);
            [act, rec] = rabbit_mesh3d_cv.prepare(g, act, s);
            [b, rec.binning_source] = rabbit_mesh3d_cv.cv_binning(s, px, g);
            h = rabbit_mesh3d_cv.pixel_mm(px, g) * b;       % mm per CV-map pixel
            rec.method = 'bayly';
            rec.binning = b;
            rec.distance_max_mm = s.distance_max_mm;
            rec.time_max_ms = s.time_max_ms;
            rec.smooth = s.smooth_activation;
            tm = act;
            if s.smooth_activation
                tm = rabbit_mesh3d_cv.smooth(G, act, 3 * h / sqrt(pi));
                rec.median_r_mm = median(3 * h(isfinite(act)) / sqrt(pi));
            end
            r_fit = 2 * s.distance_max_mm / sqrt(pi);
            rec.disc_r_mm = r_fit;
            speed = nan(g.nF, 1);
            dir = nan(g.nF, 3);
            q = find(isfinite(tm));
            n_changed = 0;
            min_rc = rabbit_cv_map.BAYLY_MIN_RCOND;
            for b0 = 1:rabbit_mesh3d_cv.BLOCK:numel(q)
                qb = q(b0:min(b0 + rabbit_mesh3d_cv.BLOCK - 1, numel(q)));
                nb = rabbit_mesh3d_cv.balls(g.C, qb, q, r_fit);
                for k = 1:numel(qb)
                    i = qb(k);
                    j = nb{k};
                    n0 = g.N(i, :);
                    cs = g.N(j, :) * n0';
                    near_t = abs(tm(j) - tm(i)) < s.time_max_ms;
                    keep = near_t & cs > rabbit_mesh3d_cv.COS_FIT;
                    % Count the fits the 45 deg normal limit changes (record only)
                    if any(near_t & cs > 0 & ~keep), n_changed = n_changed + 1; end
                    if nnz(keep) < 6, continue; end
                    j = j(keep);
                    [e1, e2] = rabbit_mesh3d_cv.tangent(n0);
                    dp = g.C(j, :) - g.C(i, :);
                    u = (dp * e1') / h(i);                  % in CV-map pixels, as the 2-D fit
                    v = (dp * e2') / h(i);
                    A = [u .^ 2, v .^ 2, u .* v, u, v, ones(size(u))];
                    if ~(rcond(A' * A) > min_rc), continue; end
                    p = A \ double(tm(j));
                    [speed(i), dir(i, :)] = rabbit_mesh3d_cv.velocity(p(4:5), h(i), e1, e2);
                end
            end
            rec.n_faces = numel(q);
            rec.n_speed = nnz(isfinite(speed));
            rec.n_fits_changed_by_cos45 = n_changed;
        end

        function [speed, dir, rec] = nearest(G, act, cv_step, px)
            %% Nearest neighbour on the surface: a plane over the 3 x 3 pixels' area, complete discs only
            % 2-D needs all nine pixels with values in one View; here every
            % face in the disc must have a value and the disc must lie
            % inside the open edge. v = g / |g|^2 as rabbit_cv_map.nearest
            g = rabbit_mesh3d_cv.geo(G);
            s = rabbit_mesh3d_cv.settings_of(cv_step);
            [act, rec] = rabbit_mesh3d_cv.prepare(g, act, s);
            [b, rec.binning_source] = rabbit_mesh3d_cv.cv_binning(s, px, g);
            h = rabbit_mesh3d_cv.pixel_mm(px, g) * b;       % mm per CV-map pixel
            r = 3 * h / sqrt(pi);                           % disc of the 3 x 3 pixels' area
            rec.method = 'nearest';
            rec.binning = b;
            speed = nan(g.nF, 1);
            dir = nan(g.nF, 3);
            q = find(isfinite(act) & g.dE > r);
            rec.disc_r_mm = median(r(q));
            all_f = (1:g.nF)';
            min_rc = rabbit_cv_map.BAYLY_MIN_RCOND;
            for b0 = 1:rabbit_mesh3d_cv.BLOCK:numel(q)
                qb = q(b0:min(b0 + rabbit_mesh3d_cv.BLOCK - 1, numel(q)));
                [nb, dd] = rabbit_mesh3d_cv.balls(g.C, qb, all_f, max(r(qb)));
                for k = 1:numel(qb)
                    i = qb(k);
                    n0 = g.N(i, :);
                    j = nb{k}(dd{k} <= r(i));
                    j = j(g.N(j, :) * n0' > rabbit_mesh3d_cv.COS_FIT);
                    if numel(j) < 3 || any(~isfinite(act(j))), continue; end
                    [e1, e2] = rabbit_mesh3d_cv.tangent(n0);
                    dp = g.C(j, :) - g.C(i, :);
                    A = [(dp * e1') / h(i), (dp * e2') / h(i), ones(numel(j), 1)];
                    if ~(rcond(A' * A) > min_rc), continue; end
                    p = A \ double(act(j));
                    [speed(i), dir(i, :)] = rabbit_mesh3d_cv.velocity(p(1:2), h(i), e1, e2);
                end
            end
            rec.n_faces = nnz(isfinite(act));
            rec.n_speed = nnz(isfinite(speed));
        end

        function tm = smooth(G, act, r_mm)
            %% The 3 x 3 median on the surface: area-weighted median of the times in each face's disc
            % r_mm: scalar or per face. Faces without a time stay without
            % one and give nothing to their neighbours, as median3
            g = rabbit_mesh3d_cv.geo(G);
            act = double(act(:));
            act(~g.has) = NaN;
            if isscalar(r_mm), r_mm = repmat(r_mm, g.nF, 1); end
            r_mm = r_mm(:);
            tm = nan(g.nF, 1);
            q = find(isfinite(act));
            for b0 = 1:rabbit_mesh3d_cv.BLOCK:numel(q)
                qb = q(b0:min(b0 + rabbit_mesh3d_cv.BLOCK - 1, numel(q)));
                [nb, dd] = rabbit_mesh3d_cv.balls(g.C, qb, q, max(r_mm(qb)));
                for k = 1:numel(qb)
                    i = qb(k);
                    j = nb{k}(dd{k} <= r_mm(i));
                    j = j(g.N(j, :) * g.N(i, :)' > 0);
                    tm(i) = rabbit_mesh3d_cv.wmedian(act(j), g.a(j));
                end
            end
        end

        function [speed, dir, line, rec] = remove_outliers(speed, dir, G, cv_step, px)
            %% Remove local outliers on the surface, by the test recorded on the CV tab
            % 'none' removes nothing, as 2-D. Else the global cut (Bayly only),
            % then passes of the recorded test until nothing changes. The disc
            % has the one 2-D window's area; the CV fits use each face's size
            g = rabbit_mesh3d_cv.geo(G);
            s = rabbit_mesh3d_cv.settings_of(cv_step);
            speed = double(speed(:));
            speed(~g.has) = NaN;
            dir(~isfinite(speed), :) = NaN;
            test = rabbit_mesh3d_cv.test_of(s.outlier_test);
            [r, dxy, s_med] = rabbit_mesh3d_cv.outlier_radius(cv_step, px, G);
            rec = struct('test', s.outlier_test, 'kind', test, 'r_mm', r, 'window_px', dxy, 's_med_mm', s_med, ...
                'n_with_speed', nnz(isfinite(speed)), 'n_global', 0, 'global_cut_mm_per_ms', NaN, ...
                'n_speed', 0, 'n_direction', 0, 'n_removed', 0, 'area_mm2', 0, 'passes', 0, ...
                'zones', struct('open_edge', 0, 'view_seam', NaN, 'interior', 0, 'rim', NaN), 'removed', false(g.nF, 1));
            line = '';
            if strcmp(test, 'none'), return; end
            s0 = speed;
            % Global mean + 3 SD (Bayly only, as 2-D)
            if rabbit_mesh3d_cv.is_bayly(s)
                f = isfinite(speed);
                [mu, sd] = rabbit_mesh3d_cv.wmeanstd(speed(f), g.a(f));
                rec.global_cut_mm_per_ms = mu + 3 * sd;
                out = f & speed > mu + 3 * sd;
                rec.n_global = nnz(out);
                speed(out) = NaN;
            end
            % One neighbour list for every pass: faces with data, same side
            q = find(isfinite(s0));
            nb = rabbit_mesh3d_cv.balls(g.C, q, find(g.has), r);
            for k = 1:numel(q)
                j = nb{k};
                nb{k} = j(g.N(j, :) * g.N(q(k), :)' > 0);
            end
            if strcmp(test, 'sd')
                % Mean +- 2 SD: complete discs inside the open edge only
                inner = g.dE(q) > r;
                while rec.passes < rabbit_mesh3d_cv.MAX_PASSES
                    rec.passes = rec.passes + 1;
                    out = false(g.nF, 1);
                    for k = find(inner & isfinite(speed(q)))'
                        j = nb{k};
                        x = speed(j);
                        if numel(x) < 3 || any(~isfinite(x)), continue; end
                        [m, sd] = rabbit_mesh3d_cv.wmeanstd(x, g.a(j));
                        out(q(k)) = abs(speed(q(k)) - m) > 2 * sd;
                    end
                    if ~any(out), break; end
                    rec.n_speed = rec.n_speed + nnz(out);
                    speed(out) = NaN;
                end
            else
                % Median +- 3 MAD, edges too: any disc with enough area
                a_min = 9 * s_med ^ 2;                      % 9 pixels' area (2-D: n >= 9)
                while rec.passes < rabbit_mesh3d_cv.MAX_PASSES
                    rec.passes = rec.passes + 1;
                    out = false(g.nF, 1);
                    for k = find(isfinite(speed(q)))'
                        j = nb{k};
                        j = j(isfinite(speed(j)));
                        if sum(g.a(j)) < a_min, continue; end
                        x = speed(j);
                        m = rabbit_mesh3d_cv.wmedian(x, g.a(j));
                        mad = rabbit_mesh3d_cv.wmedian(abs(x - m), g.a(j));
                        out(q(k)) = mad > 0 && abs(speed(q(k)) - m) > 3 * 1.4826 * mad;   % 1.4826 MAD = 1 SD for normal data
                    end
                    % Direction reversal on the faces left
                    left = isfinite(speed) & ~out;
                    out_d = false(g.nF, 1);
                    for k = find(left(q))'
                        out_d(q(k)) = rabbit_mesh3d_cv.reversed(q(k), nb{k}, dir, left, g);
                    end
                    if ~any(out) && ~any(out_d), break; end
                    rec.n_speed = rec.n_speed + nnz(out);
                    rec.n_direction = rec.n_direction + nnz(out_d);
                    speed(out | out_d) = NaN;
                end
            end
            removed = isfinite(s0) & ~isfinite(speed);
            dir(~isfinite(speed), :) = NaN;
            rec.removed = removed;
            rec.n_removed = nnz(removed);
            rec.area_mm2 = sum(g.a(removed));
            rec.zones = rabbit_mesh3d_cv.zones(removed, g, q, nb, r);
            % History line
            words = sprintf('global mean+3SD %d, speed %d', rec.n_global, rec.n_speed);
            if ~rabbit_mesh3d_cv.is_bayly(s), words = sprintf('speed %d', rec.n_speed); end
            if strcmp(test, 'mad'), words = sprintf('%s, direction %d', words, rec.n_direction); end
            line = sprintf(['Remove local outliers on the surface (%s): %d faces blanked (%.1f mm^2; %s; disc r = ' ...
                '%.2f mm, the %d x %d px window''s area; %d passes).'], s.outlier_test, rec.n_removed, rec.area_mm2, ...
                words, r, dxy, dxy, rec.passes);
        end

        function [flag, spread, ratio] = near_simultaneous(G, act, dir, r_mm, act_view)
            %% Faces where activation is nearly at once: a flag for the speed's label, never a removal
            % IQR of the neighbours' positions along the CV direction / IQR of
            % their times; above 1.5 mm/ms is nearly at once (a plane wave at c
            % gives c for any disc). Time noise widens IQR(time), so pass the
            % times and disc the speed was fitted to, as simultaneous does
            g = rabbit_mesh3d_cv.geo(G);
            act = double(act(:));
            act(~g.has) = NaN;
            if nargin < 5 || isempty(act_view), act_view = act; end
            act_view = double(act_view(:));
            act_view(~g.has) = NaN;
            c_lim = rabbit_mesh3d_cv.SIMULTANEOUS_MM_PER_MS;
            ratio = nan(g.nF, 1);
            q = find(isfinite(act) & all(isfinite(dir), 2));
            pool = find(isfinite(act));
            for b0 = 1:rabbit_mesh3d_cv.BLOCK:numel(q)
                qb = q(b0:min(b0 + rabbit_mesh3d_cv.BLOCK - 1, numel(q)));
                nb = rabbit_mesh3d_cv.balls(g.C, qb, pool, r_mm);
                for k = 1:numel(qb)
                    i = qb(k);
                    j = nb{k};
                    j = j(g.N(j, :) * g.N(i, :)' > 0);
                    if numel(j) < 9, continue; end
                    w = g.a(j);
                    x = (g.C(j, :) - g.C(i, :)) * dir(i, :)';
                    iq_t = diff(rabbit_mesh3d_cv.wquantile(act(j), w, [0.25 0.75]));
                    iq_x = diff(rabbit_mesh3d_cv.wquantile(x, w, [0.25 0.75]));
                    if iq_t > 0
                        ratio(i) = iq_x / iq_t;
                    elseif iq_x > 0
                        ratio(i) = Inf;
                    end
                end
            end
            flag = isfinite(act) & ratio > c_lim;
            tested = ~isnan(ratio);
            a_t = sum(g.a(tested));
            c2 = rabbit_reconstruction_tab.SIMULTANEOUS_SPEED_MM_PER_MS;
            spread = struct('basis', sprintf(['3-D: per face, interquartile range of the positions along the CV ' ...
                'direction / of the activation times over a %.2f mm disc, above %.1f mm/ms = nearly at once'], ...
                r_mm, c_lim), 'view_basis', 'one record for the whole surface (no Views given)', ...
                'r_mm', r_mm, 'speed_mm_per_ms', c_lim, 'n_faces_tested', nnz(tested), 'n_faces_flagged', nnz(flag), ...
                'share_area_pct', 100 * sum(g.a(flag)) / max(a_t, eps), 'views', {{''}}, 'iqr_ms', NaN, ...
                'warn_below_ms', NaN, 'area_mm2', NaN);
            if a_t == 0, spread.share_area_pct = 0; end
            % Per View: IQR below sqrt(area) / 3 ms (2-D: sqrt(n_px) x pixel size / 3)
            f = isfinite(act_view);
            if ~isempty(g.cover) || ~isempty(g.view)
                names = {'View1', 'View2', 'View3', 'View4'};
                iq = nan(1, 4); lim = nan(1, 4); ar = zeros(1, 4);
                for v = 1:4
                    if ~isempty(g.cover)
                        if v > size(g.cover, 2), continue; end
                        w = g.a .* g.cosv(:, v);
                        in = f & g.cover(:, v) & w > 0;
                    else
                        w = g.a;
                        in = f & g.view == v;
                    end
                    if ~any(in), continue; end
                    ar(v) = sum(w(in));
                    iq(v) = diff(rabbit_mesh3d_cv.wquantile(act_view(in), w(in), [0.25 0.75]));
                    lim(v) = sqrt(ar(v)) / c2;
                end
                spread.views = names; spread.iqr_ms = iq; spread.warn_below_ms = lim; spread.area_mm2 = ar;
                if ~isempty(g.cover)
                    spread.view_basis = sprintf(['per View as the 2-D rule: IQR of the times of every face the ' ...
                        'View sees, weighted by area x cos (its pixel area), below sqrt(that area) / %g ms'], c2);
                else
                    spread.view_basis = sprintf(['per View, approximate (each face in its largest-weight View ' ...
                        'only, surface area; not the 2-D rule''s inputs): IQR below sqrt(area) / %g ms'], c2);
                end
            elseif any(f)
                spread.area_mm2 = sum(g.a(f));
                spread.iqr_ms = diff(rabbit_mesh3d_cv.wquantile(act_view(f), g.a(f), [0.25 0.75]));
                spread.warn_below_ms = sqrt(spread.area_mm2) / c2;
            end
        end

        function [flag, spread, flag_spread] = simultaneous(G, act, dir, cv_step, px, speed)
            %% The near-simultaneous flag on the speed's own inputs: the fit's times (median-smoothed if so) and disc
            % Flagged when the disc's spread or the fitted speed is above
            % 1.5 mm/ms: the spread misses a collision line or the flat bottom
            % of a breakthrough, where the gradient is near zero and the
            % fitted speed runs away
            g = rabbit_mesh3d_cv.geo(G);
            s = rabbit_mesh3d_cv.settings_of(cv_step);
            a_used = rabbit_mesh3d_cv.prepare(g, act, s);
            h = rabbit_mesh3d_cv.pixel_mm(px, g) * rabbit_mesh3d_cv.cv_binning(s, px, g);
            tm = a_used;
            sm = '';
            if contains(lower(s.method), 'nearest')        % as make_cv picks the method
                r = median(3 * h(isfinite(a_used)) / sqrt(pi));
                what = 'nearest-neighbour plane';
            else
                if s.smooth_activation
                    tm = rabbit_mesh3d_cv.smooth(G, a_used, 3 * h / sqrt(pi));
                    sm = 'median-smoothed ';
                end
                r = 2 * s.distance_max_mm / sqrt(pi);
                what = 'Bayly fit';
            end
            [flag, spread, ratio] = rabbit_mesh3d_cv.near_simultaneous(G, tm, dir, r, a_used);
            flag_spread = flag;
            spread.basis = sprintf('%s (the %s''s %stimes and disc)', spread.basis, what, sm);
            spread.n_flagged_spread = nnz(flag);
            spread.n_flagged_speed = 0;
            % Add the faces whose fitted speed runs away
            if nargin >= 6 && ~isempty(speed)
                c_lim = rabbit_mesh3d_cv.SIMULTANEOUS_MM_PER_MS;
                speed = double(speed(:));
                fast = isfinite(a_used) & isfinite(speed) & speed > c_lim;
                flag = flag | fast;
                tested = ~isnan(ratio) | (isfinite(a_used) & isfinite(speed));
                a_t = sum(g.a(tested));
                spread.n_flagged_speed = nnz(fast);
                spread.n_faces_tested = nnz(tested);
                spread.n_faces_flagged = nnz(flag);
                spread.share_area_pct = 0;
                if a_t > 0, spread.share_area_pct = 100 * sum(g.a(flag)) / a_t; end
                spread.basis = sprintf('%s; or its fitted speed above %.1f mm/ms', spread.basis, c_lim);
            end
        end

        function [r, dxy, s_med] = outlier_radius(cv_step, px, G)
            %% The outlier disc: r = dxy x s_med / sqrt(pi), the 2-D window's area
            % s_med (mm per binned pixel): the recorded 2-D pixel median,
            % else the median of pixel_um_views, else the faces' own size
            % at the CV binning. dxy: the recorded window, else as
            % rabbit_cv_map.outlier_window
            s = rabbit_mesh3d_cv.settings_of(cv_step);
            s_med = s.s_med_mm;
            if ~(isscalar(s_med) && isfinite(s_med) && s_med > 0) && ~isempty(s.pixel_um_views)
                s_med = median(double(s.pixel_um_views(:)), 'omitnan') / 1000;
            end
            if ~(isscalar(s_med) && isfinite(s_med) && s_med > 0)
                g = rabbit_mesh3d_cv.geo(G);
                pm = rabbit_mesh3d_cv.pixel_mm(px, g);
                s_med = median(pm(g.has), 'omitnan') * rabbit_mesh3d_cv.cv_binning(s, px, g);
            end
            dxy = s.outlier_window_px;
            if ~(isscalar(dxy) && isfinite(dxy) && dxy > 0)
                dxy = 2 * floor(ceil(s.distance_max_mm / s_med) / 2) + 1;
            end
            r = dxy * s_med / sqrt(pi);
        end

        function [act, rec] = times_used(G, act, cv_step)
            %% The activation times the CV uses: sub-zero (only after a New zero, as 2-D) and above the cut left out
            [act, rec] = rabbit_mesh3d_cv.prepare(rabbit_mesh3d_cv.geo(G), act, rabbit_mesh3d_cv.settings_of(cv_step));
        end

        function t = cut_line(rec)
            %% History words on the times left out (rec from a fit or times_used); '' when none
            t = '';
            if ~isstruct(rec) || ~isfield(rec, 'n_negative'), return; end
            if rec.n_negative > 0
                t = sprintf('Activation times below 0 ms left out: %d faces (%s).', rec.n_negative, rec.subzero_rule);
            end
            if rec.n_cut > 0
                t = strtrim(sprintf('%s Activation times above %s ms left out: %d faces.', t, ...
                    num2str(rec.activation_cut_ms, 5), rec.n_cut));
            end
        end

        function s = settings_of(cv_step)
            %% The recorded CV step as one flat struct with defaults
            % cv_step: the recipe's cv (CV_settings inside, with
            % outlier_window_px, s_med_mm, binning beside it) or CV_settings
            s = struct();
            if isstruct(cv_step) && isfield(cv_step, 'CV_settings') && isstruct(cv_step.CV_settings)
                s = cv_step.CV_settings;
                for f = {'outlier_window_px', 's_med_mm', 'binning', 'binning_before', 'new_zero_ms', 'zero'}
                    if isfield(cv_step, f{1}), s.(f{1}) = cv_step.(f{1}); end
                end
            elseif isstruct(cv_step)
                s = cv_step;
            end
            % Defaults; new_zero_ms is the activation map's summed New zero
            % (or its zero record's), empty = not given
            d = struct('method', '', 'outlier_test', 'none', 'distance_max_mm', 3, 'time_max_ms', 10, ...
                'smooth_activation', [], 'activation_cut_ms', Inf, 'pixel_um_views', [], ...
                'outlier_window_px', [], 's_med_mm', [], 'binning', [], 'new_zero_ms', []);
            for f = fieldnames(d)'
                if ~isfield(s, f{1}) || isempty(s.(f{1})), s.(f{1}) = d.(f{1}); end
            end
            if isempty(s.binning) && isfield(s, 'binning_before') && ~isempty(s.binning_before)
                s.binning = s.binning_before;
            end
            if isempty(s.new_zero_ms) && isfield(s, 'zero') && isstruct(s.zero) && isfield(s.zero, 'new_zero_ms')
                s.new_zero_ms = s.zero.new_zero_ms;
            end
            if isempty(s.new_zero_ms), s.new_zero_ms = NaN; end
            s.method = char(s.method);
            s.outlier_test = char(s.outlier_test);
            if isempty(s.smooth_activation), s.smooth_activation = rabbit_mesh3d_cv.is_bayly(s); end
            s.smooth_activation = logical(s.smooth_activation);
            for f = {'distance_max_mm', 'time_max_ms', 'activation_cut_ms', 'outlier_window_px', 's_med_mm', 'binning', ...
                    'new_zero_ms'}
                s.(f{1}) = double(s.(f{1}));
            end
        end
    end

    methods (Static, Access = private)

        function g = geo(G)
            %% The geometry fields used here (rabbit_mesh3d.geometry, or the same fields)
            g.C = double(G.centroids);
            g.nF = size(g.C, 1);
            if isfield(G, 'normals'), N = G.normals; else, N = G.norms; end
            N = double(N);
            n = vecnorm(N, 2, 2);
            n(~(n > 0)) = 1;                                % zero normals: left as zero
            g.N = N ./ n;
            if isfield(G, 'area'), g.a = double(G.area(:)); else, g.a = double(G.areas(:)); end
            g.has = true(g.nF, 1);
            if isfield(G, 'has_data') && ~isempty(G.has_data), g.has = logical(G.has_data(:)); end
            if isfield(G, 'dist_open_edge') && ~isempty(G.dist_open_edge)
                g.dE = double(G.dist_open_edge(:));
            elseif isfield(G, 'open_edge') && any(G.open_edge)
                [~, g.dE] = knnsearch(g.C(logical(G.open_edge), :), g.C);
            else
                g.dE = inf(g.nF, 1);
            end
            g.view = [];
            if isfield(G, 'face_view') && ~isempty(G.face_view), g.view = double(G.face_view(:)); end
            g.rim = [];
            if isfield(G, 'rim') && ~isempty(G.rim), g.rim = logical(G.rim(:)); end
            g.cover = [];
            g.cosv = [];
            if isfield(G, 'view_cover') && size(G.view_cover, 1) == g.nF
                g.cover = logical(G.view_cover);
                g.cosv = ones(size(g.cover));
                if isfield(G, 'view_cos') && isequal(size(G.view_cos), size(g.cover))
                    g.cosv = max(double(G.view_cos), 0);
                    g.cosv(~isfinite(g.cosv)) = 0;
                end
            end
        end

        function [act, rec] = prepare(g, act, s)
            %% As the app's CV button: sub-zero times and times above the recorded cut left out
            % The 2-D map is >= -New zero (min-subtracted, or from the window
            % start), so its sub-zero cut only bites after a New zero > 0.
            % 3-D faces at the breakthrough can come out a little before the
            % earliest 2-D pixel (< 0 with no New zero); they are kept unless
            % New zero > 0. New zero not given: cut at 0 as the 2-D button
            act = double(act(:));
            act(~g.has) = NaN;
            nz = s.new_zero_ms;
            if ~isfinite(nz)
                rule = 'New zero not given: cut at 0 as the 2-D button';
                cut0 = true;
            elseif nz > 0
                rule = sprintf('after New zero %s ms, as the 2-D button', num2str(nz, 5));
                cut0 = true;
            else
                rule = 'no New zero: the 2-D map has no sub-zero times, none cut';
                cut0 = false;
            end
            n_below = nnz(act < 0);
            n_neg = 0;
            if cut0
                n_neg = n_below;
                act(act < 0) = NaN;
            end
            cut = s.activation_cut_ms;
            n_cut = 0;
            if isscalar(cut) && isfinite(cut)
                n_cut = nnz(act > cut);
                act(act > cut) = NaN;
            end
            rec = struct('activation_cut_ms', cut, 'n_negative', n_neg, 'n_cut', n_cut, 'new_zero_ms', nz, ...
                'subzero_rule', rule, 'n_below_zero_kept', n_below - n_neg);
        end

        function [b, src] = cv_binning(s, px, g)
            %% The binning the CV map was made at: recorded, else s_med over the faces' unbinned size
            if isscalar(s.binning) && isfinite(s.binning) && s.binning >= 1
                b = s.binning; src = 'recorded';
                return;
            end
            b = 1; src = 'none recorded: 1';
            s_med = s.s_med_mm;
            if ~(isscalar(s_med) && isfinite(s_med)) && ~isempty(s.pixel_um_views)
                s_med = median(double(s.pixel_um_views(:)), 'omitnan') / 1000;
            end
            if isscalar(s_med) && isfinite(s_med) && s_med > 0
                pm = rabbit_mesh3d_cv.pixel_mm(px, g);
                b = max(1, round(s_med / median(pm(g.has), 'omitnan')));
                src = 'from the 2-D pixel size / the mesh pixel size';
            end
        end

        function p = pixel_mm(px, g)
            %% mm per unbinned pixel per face, physical class (pm); faces without one take the median
            if isstruct(px) && isfield(px, 'pm'), p = px.pm; else, p = px; end
            p = double(p(:));
            if isscalar(p), p = repmat(p, g.nF, 1); end
            bad = ~(p > 0 & isfinite(p));
            p(bad) = median(p(~bad & g.has));
        end

        function [nb, dd] = balls(C, q, pool, r)
            %% Faces of pool within r of each centroid of q (indices into all faces; distances)
            nb = cell(numel(q), 1);
            dd = cell(numel(q), 1);
            if isempty(q) || isempty(pool), return; end
            pool = pool(:);
            [id, d] = rangesearch(C(pool, :), C(q, :), r);
            for k = 1:numel(q)
                nb{k} = pool(id{k}(:));
                dd{k} = d{k}(:);
            end
        end

        function [e1, e2] = tangent(n0)
            %% Two unit vectors spanning the face's tangent plane
            if abs(n0(1)) < 0.9, e1 = cross(n0, [1 0 0]); else, e1 = cross(n0, [0 1 0]); end
            e1 = e1 / norm(e1);
            e2 = cross(n0, e1);
        end

        function [sp, d] = velocity(gr, h, e1, e2)
            %% v = g / |g|^2 (g in ms per pixel), in mm/ms, and its direction on the surface
            sp = NaN; d = nan(1, 3);
            gr = gr(:)';
            g2 = gr * gr';
            if ~(g2 > eps), return; end
            v = gr / g2 * h;
            sp = norm(v);
            d = v(1) * e1 + v(2) * e2;
            d = d / norm(d);
        end

        function out = reversed(i, j, dir, left, g)
            %% An arrow pointing back against a coherent neighbourhood
            % Neighbours' directions moved into the face's tangent plane
            % (shorter than 0.3 there: left out); mean resultant R >= 0.7
            % and angle > 90 deg, >= 6 neighbours. R >= 0.7 / 90 deg were
            % chosen on the two test recordings, not from a reference
            out = false;
            j = j(j ~= i & left(j));
            if numel(j) < rabbit_mesh3d_cv.DIR_MIN_N, return; end
            n0 = g.N(i, :);
            d = dir(j, :);
            d = d - (d * n0') * n0;
            L = vecnorm(d, 2, 2);
            ok = L >= rabbit_mesh3d_cv.DIR_MIN_PROJ;
            if nnz(ok) < rabbit_mesh3d_cv.DIR_MIN_N, return; end
            d = d(ok, :) ./ L(ok);
            w = g.a(j(ok));
            m = sum(w .* d, 1) / sum(w);
            R = norm(m);
            if R < rabbit_mesh3d_cv.DIR_MIN_R, return; end
            out = acosd(max(-1, min(1, dir(i, :) * m' / R))) > rabbit_mesh3d_cv.DIR_MIN_ANGLE;
        end

        function z = zones(removed, g, q, nb, r)
            %% Removed faces by zone: open edge (within r), View seam (a disc with another View), interior; rim apart
            edge = g.dE <= r;
            z = struct('open_edge', nnz(removed & edge), 'view_seam', NaN, 'interior', NaN, 'rim', NaN);
            if ~isempty(g.view)
                seam = false(g.nF, 1);
                for k = 1:numel(q)
                    seam(q(k)) = any(g.view(nb{k}) ~= g.view(q(k)));
                end
                z.view_seam = nnz(removed & seam & ~edge);
                z.interior = nnz(removed & ~seam & ~edge);
            else
                z.interior = nnz(removed & ~edge);
            end
            if ~isempty(g.rim), z.rim = nnz(removed & g.rim); end
        end

        function t = test_of(words)
            %% 'none', 'sd' or 'mad' from the recorded words
            w = lower(char(words));
            if contains(w, 'mad'), t = 'mad';
            elseif contains(w, 'sd'), t = 'sd';
            else, t = 'none';
            end
        end

        function tf = is_bayly(s)
            %% Bayly unless the recorded method says nearest (2-D nearest has no time window)
            if ~isempty(s.method)
                tf = contains(lower(s.method), 'bayly');
            else
                tf = isfield(s, 'time_max_ms') && ~isempty(s.time_max_ms) && isfinite(s.time_max_ms(1));
            end
        end

        function [m, sd] = wmeanstd(x, w)
            %% Weighted mean and unbiased weighted SD (reliability weights)
            V1 = sum(w);
            m = sum(w .* x) / V1;
            sd = sqrt(sum(w .* (x - m) .^ 2) / (V1 - sum(w .^ 2) / V1));
        end

        function m = wmedian(x, w)
            %% Weighted median: the smallest x with cumulative weight >= 1/2 (mean of two at an exact half)
            m = NaN;
            if isempty(x), return; end
            [x, o] = sort(x);
            c = cumsum(w(o)) / sum(w);
            k = find(c >= 0.5, 1);
            m = x(k);
            if abs(c(k) - 0.5) < 1e-12 && k < numel(x), m = (x(k) + x(k + 1)) / 2; end
        end

        function v = wquantile(x, w, p)
            %% Weighted quantiles (linear between the cumulative-weight midpoints)
            [x, o] = sort(x(:));
            w = w(o);
            c = (cumsum(w) - w / 2) / sum(w);
            if isscalar(x), v = repmat(x, size(p)); return; end
            v = interp1(c, x, min(max(p, c(1)), c(end)));
        end
    end
end
