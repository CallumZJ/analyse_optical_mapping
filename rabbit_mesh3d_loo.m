classdef rabbit_mesh3d_loo
    %% 3-D leave-one-out: which View to leave out of a face, decided on each View's own 3-D activation
    % Collin Snitchler
    % 07.12.2026
    % The 2-D leave-one-out (rabbit_multiview_projection.leave_one_out)
    % decides on the 2-D activation map and still builds the cross-check
    % projection. This one decides the 3-D maps: each View's own raw
    % series on the faces it shares with another View goes through the
    % 3-D chain up to activation (view_activations), then decide runs:
    %   1 Late filter: a face-View pair is left out when its value is more
    %     than OutlierMs later than the area-weighted median of that View
    %     within the area of the 2-D 5 x 5 unbinned window (r = 5 p /
    %     sqrt(pi)), or outside the beat window. Unlike the 2-D filter
    %     (single pixels) it drops the whole face-View pair. Never a
    %     face's last View
    %   2 Two-View faces apart by more than DisagreeMs: spatial consensus.
    %     Side of View v: the faces near f that op0 does not use v on. The
    %     disc starts at ConsensusMm and grows until each side holds
    %     MinConsensus faces, up to ConsensusMaxMm. The medians of the op0
    %     blend on the two sides, interpolated to f, give P, so a wave
    %     crossing the band counts against neither View. The View with the
    %     larger |A3(f,v) - P| is left out when the two differ by at least
    %     DisagreeMs/2
    %   3 Faces still undecided: Fallback 'loop' (default) gives them the
    %     2-D rule on the 3-D values (the lower-weight View is left out);
    %     'none' keeps both as undecided (low confidence). A whole-View
    %     delay cannot be told from the other View's, so away from the
    %     band edges it lands here
    %   4 Three or more Views: the existing loop
    %     (rabbit_multiview_projection.leave_one_out_values)
    % Arrays are indexed by ROI row; records name Views View1..View4.

    properties (Constant)
        CONSENSUS_MM = 2;       % disc of the spatial consensus (start)
        CONSENSUS_MAX_MM = 8;   % the disc grows up to this
        MIN_CONSENSUS = 10;     % faces needed on each side to decide
        DILATE_MM = 1;          % default margin round the multi-View faces
        LATE_WINDOW_PX = 5;     % the 2-D late filter's window (unbinned px)
        MIN_DROP_WEIGHT = 0.1;  % mode comparison: dropped View's op0 weight
    end

    methods (Static)

        function A3 = view_activations(op0, F0, rd_or_raw, idx, geo, G, chain_fn, progress, opts)
            %% Each View's own 3-D activation on the faces shared by two or more Views (n_faces x nv, NaN elsewhere)
            % op0: operator without leave-one-out. F0, rd_or_raw, idx, geo:
            % as rabbit_mesh3d.project_raw_view. chain_fn(Y, faces, v):
            % the 3-D chain up to activation on View v's own series Y
            % (numel(faces) x T, NaN rows where the View has no data), with
            % the seed signal of the op0 blend and the final map's zero
            % rule; returns numel(faces) x 1 ms. progress(frac, msg) ->
            % false cancels (error analyse_om:Mesh3d:Cancelled). opts:
            % DilateMm (the recipe's spatial kernel radii plus the late
            % filter's disc), ViewNames
            if nargin < 8, progress = []; end
            if nargin < 9, opts = struct(); end
            o = rabbit_mesh3d_loo.options(opts, op0);
            n_faces = size(op0.weights, 1);
            nv = size(op0.weights, 2);
            A3 = nan(n_faces, nv);
            multi = op0.assigned & sum(op0.used, 2) >= 2;
            if ~any(multi), return; end
            C = rabbit_mesh3d_loo.geom(G);
            in_set = rabbit_mesh3d_loo.dilate(C, multi, any(op0.candidate, 2), o.DilateMm);
            for v = 1:nv
                faces = find(in_set & op0.candidate(:, v));
                if isempty(faces), continue; end
                nm = rabbit_mesh3d_loo.view_name(o.ViewNames, v);
                tick = @(fr, msg) rabbit_mesh3d_loo.report(progress, (v - 1 + 0.8 * fr) / nv, ...
                    sprintf('3-D leave-one-out, %s: %s', nm, msg));
                Y = rabbit_mesh3d.project_raw_view(op0, v, faces, F0, rd_or_raw, idx, geo, tick);
                if ~rabbit_mesh3d_loo.report(progress, (v - 0.2) / nv, ...
                        sprintf('3-D leave-one-out, %s: activation of %d faces', nm, numel(faces)))
                    error('analyse_om:Mesh3d:Cancelled', 'Cancelled.');
                end
                a = chain_fn(Y, faces, v);
                A3(faces, v) = double(a(:));
                if ~rabbit_mesh3d_loo.report(progress, v / nv, sprintf('3-D leave-one-out: %s done', nm))
                    error('analyse_om:Mesh3d:Cancelled', 'Cancelled.');
                end
            end
        end

        function [use, rec] = decide(op0, A3, A_blend0, G, px, opts)
            %% The Views each face keeps (n_faces x nv), decided on the 3-D activation
            % A3: each View's own activation (view_activations). A_blend0:
            % the activation of the op0 blend (n_faces x 1, same zero). px:
            % rabbit_mesh3d.pixel_sizes (pp: smoothing class, unbinned).
            % opts: DisagreeMs, OutlierFilter, OutlierMs, OutlierSide,
            % Window ([lo hi] ms or []), ConsensusMm, ConsensusMaxMm,
            % MinConsensus, Fallback ('loop' | 'none'), ViewNames
            % (ROI row order). rec.undecided: faces kept with both Views
            % although they disagree (low confidence)
            if nargin < 6, opts = struct(); end
            o = rabbit_mesh3d_loo.options(opts, op0);
            n_faces = size(op0.weights, 1);
            nv = size(op0.weights, 2);
            [C, normals, area] = rabbit_mesh3d_loo.geom(G);
            pp = rabbit_mesh3d_loo.smoothing_px(px, n_faces);
            A_blend0 = double(A_blend0(:));
            lim = o.DisagreeMs;
            use0 = op0.used & op0.assigned;
            use = use0;
            multi = sum(use0, 2) >= 2;
            % Why a View was left out (rec.reason, uint8)
            REASON_LATE = 1; REASON_CONSENSUS = 2; REASON_LOOP = 3; REASON_FALLBACK = 4; REASON_WINDOW = 5;
            % Why the consensus could not decide a face (rec.why_undecided)
            WHY_TOO_FEW = 1;                      % too few faces across the seam
            WHY_TOO_CLOSE = 2;                    % the two distances too close to tell
            reason = zeros(n_faces, nv, 'uint8');

            %% Late filter per View
            late = false(n_faces, nv);
            outside = false(n_faces, nv);              % late by the beat window only
            n_late_all = 0;
            if o.OutlierFilter
                for v = 1:nv
                    has = find(isfinite(A3(:, v)));
                    q = find(multi & use0(:, v) & isfinite(A3(:, v)));
                    if isempty(q), continue; end
                    r = rabbit_mesh3d_loo.LATE_WINDOW_PX * pp(q) / sqrt(pi);
                    med = rabbit_mesh3d_loo.disc_wmedian(C, normals, area, has, A3(has, v), q, r, 0, false);
                    d = A3(q, v) - med;
                    if strcmp(o.OutlierSide, 'both')
                        lt = abs(d) > o.OutlierMs;
                    else
                        lt = d > o.OutlierMs;
                    end
                    win = false(size(lt));
                    if ~isempty(o.Window)
                        win = ~lt & (A3(q, v) < o.Window(1) | A3(q, v) > o.Window(2));
                    end
                    late(q(lt | win), v) = true;
                    outside(q(win), v) = true;
                end
                % Never a face's last View
                all_late = multi & ~any(use0 & ~late, 2);
                n_late_all = nnz(all_late & any(late, 2));
                late(all_late, :) = false;
                outside(all_late, :) = false;
                use = use & ~late;
                reason(late) = REASON_LATE;
                reason(late & outside) = REASON_WINDOW;
            end

            %% Two-View faces: spatial consensus
            nu = sum(use, 2);
            two = find(multi & nu == 2);
            undecided_consensus = false(n_faces, 1);    % consensus could not decide
            why = zeros(n_faces, 1, 'uint8');
            r_used = nan(n_faces, 1);
            n_noval = 0;
            n_disagree = 0;
            n_decided = 0;
            if ~isempty(two)
                [cc, ~] = find(use(two, :)');
                cc = reshape(cc, 2, [])';
                va = cc(:, 1); vb = cc(:, 2);
                Aa = A3(sub2ind([n_faces nv], two, va));
                Ab = A3(sub2ind([n_faces nv], two, vb));
                noval = ~isfinite(Aa) | ~isfinite(Ab);
                n_noval = nnz(noval);
                dis = ~noval & abs(Aa - Ab) > lim;
                n_disagree = nnz(dis);
                dis_idx = find(dis);
                if ~isempty(dis_idx)
                    f = two(dis_idx);
                    has = find(isfinite(A_blend0));
                    [~, ~, r, consensus_P] = rabbit_mesh3d_loo.consensus_pair(C, normals, area, has, A_blend0, f, ...
                        use0, va(dis_idx), vb(dis_idx), o);
                    r_used(f) = r;
                    dist_a = abs(Aa(dis_idx) - consensus_P);
                    dist_b = abs(Ab(dis_idx) - consensus_P);
                    few = ~(isfinite(dist_a) & isfinite(dist_b));
                    ok = ~few & abs(dist_a - dist_b) >= lim / 2;
                    drop_view = vb(dis_idx);
                    drop_view(dist_a > dist_b) = va(dis_idx(dist_a > dist_b));
                    fd = f(ok);
                    ix = sub2ind([n_faces nv], fd, drop_view(ok));
                    use(ix) = false;
                    reason(ix) = REASON_CONSENSUS;
                    undecided_consensus(f(~ok)) = true;
                    why(f(few)) = WHY_TOO_FEW;
                    why(f(~few & ~ok)) = WHY_TOO_CLOSE;
                    n_decided = nnz(ok);
                end
            end

            %% Undecided faces (fallback) and three or more Views: the existing loop
            three = multi & sum(use, 2) >= 3;
            n_three = nnz(three);
            fall = undecided_consensus & strcmp(o.Fallback, 'loop');
            use_loop = three | fall;
            n_fallback = 0;
            if any(use_loop)
                op = op0;
                op.used = use;
                op.dropped_view = zeros(n_faces, 1);
                op.n_dropped = zeros(n_faces, 1);
                A = A3;
                A(~use_loop, :) = NaN;
                op = rabbit_multiview_projection.leave_one_out_values(op, A);
                gone = use_loop & op.loo_dropped;
                use(gone) = false;
                reason(gone & three) = REASON_LOOP;
                reason(gone & fall) = REASON_FALLBACK;
                n_fallback = nnz(any(gone & fall, 2));
            end
            undecided = undecided_consensus & sum(use & use0, 2) >= 2;

            %% Record
            dropped = use0 & ~use;
            dropped_view = zeros(n_faces, 1);
            [ff, vv] = find(dropped);
            [ff, ia] = unique(ff);
            dropped_view(ff) = vv(ia);
            rec = struct();
            rec.mode = '3d';
            if strcmp(o.Fallback, 'loop')
                fb = 'the 2-D rule on the 3-D values (the lower-weight View is left out)';
            else
                fb = 'both kept (undecided, low confidence)';
            end
            rec.rule = sprintf(['3-D activation of each View; late filter > %g ms vs the median within the 2-D ' ...
                '%d x %d px window''s area; two Views apart by > %g ms: the View further from the faces across ' ...
                'the seam (both sides'' medians interpolated to the face) is left out when the two distances ' ...
                'differ by >= %g ms (disc from %g mm, grown to ' ...
                '%g mm at most until each side has >= %d faces); ' ...
                'else %s; three or more Views: the 2-D loop'], o.OutlierMs, ...
                rabbit_mesh3d_loo.LATE_WINDOW_PX, rabbit_mesh3d_loo.LATE_WINDOW_PX, lim, lim / 2, ...
                o.ConsensusMm, o.ConsensusMaxMm, o.MinConsensus, fb);
            rec.disagree_ms = lim;
            rec.outlier_filter = logical(o.OutlierFilter);
            rec.outlier_ms = o.OutlierMs;
            rec.outlier_side = o.OutlierSide;
            rec.window_ms = o.Window;
            rec.consensus_mm = o.ConsensusMm;
            rec.consensus_max_mm = o.ConsensusMaxMm;
            rec.min_consensus = o.MinConsensus;
            rec.fallback = o.Fallback;
            rec.n_faces_multi = nnz(multi);
            rec.n_two_view = numel(two);
            rec.n_three_plus = n_three;
            rec.n_disagree = n_disagree;
            rec.n_decided = n_decided;
            rec.n_too_few = nnz(why == WHY_TOO_FEW);
            rec.n_too_close = nnz(why == WHY_TOO_CLOSE);
            rec.n_fallback = n_fallback;
            rec.n_undecided = nnz(undecided);
            rec.n_no_value = n_noval;
            rec.n_late_all_kept = n_late_all;
            rr = r_used(isfinite(r_used));
            if isempty(rr), rr = NaN; end
            rec.consensus_r_mm_median = median(rr);
            rec.consensus_r_mm_max = max(rr);
            rec.warning = '';
            if n_disagree > 0 && n_decided < n_disagree
                rec.warning = sprintf(['3-D leave-one-out: on %d of %d faces where two Views disagree the ' ...
                    'faces across the seam could not tell which View is off (%d too few within %g mm, %d too ' ...
                    'close); %s'], n_disagree - n_decided, n_disagree, rec.n_too_few, o.ConsensusMaxMm, ...
                    rec.n_too_close, rabbit_mesh3d_loo.fallback_words(o.Fallback, n_fallback, nnz(undecided)));
            end
            rec.dropped = dropped;
            rec.reason = reason;
            rec.dropped_view = dropped_view;
            rec.undecided = undecided;
            rec.why_undecided = why;          % consensus only: 1 too few faces across, 2 too close
            rec.consensus_r_mm = r_used;      % disc radius used (NaN: not scored)
            vw = struct('row', {}, 'view', {}, 'n_late', {}, 'n_window', {}, 'n_consensus', {}, 'n_loop', {}, ...
                'n_fallback', {}, 'n_dropped', {}, 'n_undecided', {});
            for v = 1:nv
                vw(v).row = v;
                vw(v).view = rabbit_mesh3d_loo.view_name(o.ViewNames, v);
                vw(v).n_late = nnz(reason(:, v) == REASON_LATE);
                vw(v).n_window = nnz(reason(:, v) == REASON_WINDOW);
                vw(v).n_consensus = nnz(reason(:, v) == REASON_CONSENSUS);
                vw(v).n_loop = nnz(reason(:, v) == REASON_LOOP);
                vw(v).n_fallback = nnz(reason(:, v) == REASON_FALLBACK);
                vw(v).n_dropped = nnz(dropped(:, v));
                vw(v).n_undecided = nnz(undecided & use(:, v));
            end
            rec.views = vw;
            rec.n_dropped_per_view = [vw.n_dropped];
            rec.text = rabbit_mesh3d_loo.words(rec);
        end

        function [cmp, warn] = compare_modes(op2d, use3d, op0, view_names)
            %% Face-View pairs the 3-D decision left out and the 2-D one kept, and the other way, per View
            % Counted on faces where the dropped View's op0 weight is at
            % least MIN_DROP_WEIGHT; share over the faces with two or
            % more Views that View carries that weight on. warn: '' or the
            % sentence for the stage note
            if nargin < 4, view_names = {}; end
            nv = size(op0.weights, 2);
            use0 = op0.used & op0.assigned;
            heavy = op0.weights >= rabbit_mesh3d_loo.MIN_DROP_WEIGHT;
            d3 = use0 & ~use3d & heavy;
            if isfield(op2d, 'loo_dropped') && isequal(size(op2d.loo_dropped), size(use0))
                d2 = op2d.loo_dropped & heavy;
            else
                d2 = false(size(use0));
                f = find(op2d.dropped_view > 0);
                d2(sub2ind(size(d2), f, op2d.dropped_view(f))) = true;
                d2 = d2 & heavy;
            end
            multi = sum(use0, 2) >= 2;
            cmp = struct('view', {}, 'row', {}, 'n_3d_not_2d', {}, 'n_2d_not_3d', {}, 'n_faces', {}, 'share', {});
            warn = '';
            worst = 0;
            for v = 1:nv
                n32 = nnz(d3(:, v) & ~d2(:, v));
                n23 = nnz(d2(:, v) & ~d3(:, v));
                nf = nnz(multi & use0(:, v) & heavy(:, v));
                sh = (n32 + n23) / max(1, nf);
                nm = rabbit_mesh3d_loo.view_name(view_names, v);
                cmp(v) = struct('view', nm, 'row', v, 'n_3d_not_2d', n32, 'n_2d_not_3d', n23, ...
                    'n_faces', nf, 'share', sh);
                if sh > 0.01 && sh > worst     % mode comparison: warn above 1 % of the faces
                    worst = sh;
                    warn = sprintf(['Leave-one-out: the 3-D decision left out %s on %d faces the 2-D decision ' ...
                        'kept (and %d the other way); the 3-D decision is used.'], nm, n32, n23);
                end
            end
        end

        function t = words(rec)
            %% One line per View with drops or undecided faces
            t = {};
            wn = 'outside the beat window';
            if isfield(rec, 'window_ms') && numel(rec.window_ms) == 2
                wn = sprintf('outside the beat window %s-%s ms', num2str(rec.window_ms(1)), num2str(rec.window_ms(2)));
            end
            for v = 1:numel(rec.views)
                w = rec.views(v);
                if w.n_dropped == 0 && w.n_undecided == 0, continue; end
                nfb = 0;
                if isfield(w, 'n_fallback'), nfb = w.n_fallback; end
                nwin = 0;
                if isfield(w, 'n_window'), nwin = w.n_window; end
                t{end + 1} = sprintf(['3-D leave-one-out: %s left out of %d faces (late %d, %s %d, ' ...
                    'consensus %d, lower weight %d, three or more Views %d); kept undecided on %d'], ...
                    w.view, w.n_dropped, w.n_late, wn, nwin, w.n_consensus, nfb, w.n_loop, w.n_undecided); %#ok<AGROW>
            end
            if isempty(t)
                t = {sprintf('3-D leave-one-out: no View left out (%d faces with two or more Views)', ...
                    rec.n_faces_multi)};
            end
            if isfield(rec, 'warning') && ~isempty(rec.warning), t{end + 1} = rec.warning; end
        end

        function s = fallback_words(fallback, n_fallback, n_undecided)
            %% The end of the warning: what was done with the faces consensus could not decide
            if strcmp(fallback, 'loop')
                s = sprintf('the lower-weight View was left out on %d (the 2-D rule)', n_fallback);
                if n_undecided > 0, s = sprintf('%s, both kept on %d (low confidence)', s, n_undecided); end
                s = [s '.'];
            else
                s = sprintf('both Views kept on %d (low confidence).', n_undecided);
            end
        end

        function o = options(opts, op0)
            %% Settings with the defaults filled in (DisagreeMs from the operator)
            lim = rabbit_multiview_projection.DISAGREE_MS;
            if nargin >= 2 && isstruct(op0) && isfield(op0, 'params') && isfield(op0.params, 'DisagreeMs')
                lim = op0.params.DisagreeMs;
            end
            o = struct('DisagreeMs', lim, 'OutlierFilter', true, 'OutlierMs', 30, 'OutlierSide', 'late', ...
                'Window', [], 'ConsensusMm', rabbit_mesh3d_loo.CONSENSUS_MM, ...
                'ConsensusMaxMm', rabbit_mesh3d_loo.CONSENSUS_MAX_MM, 'Fallback', 'loop', ...
                'MinConsensus', rabbit_mesh3d_loo.MIN_CONSENSUS, 'DilateMm', rabbit_mesh3d_loo.DILATE_MM, ...
                'ViewNames', {{}});
            if nargin < 1 || ~isstruct(opts), return; end
            for f = fieldnames(opts)'
                if isfield(o, f{1}) && ~isempty(opts.(f{1})), o.(f{1}) = opts.(f{1}); end
            end
            o.OutlierFilter = logical(o.OutlierFilter);
            o.OutlierSide = lower(char(o.OutlierSide));
            if ~any(strcmp(o.OutlierSide, {'late', 'both'}))
                error('analyse_om:Mesh3d:BadOutlierSide', 'OutlierSide must be ''late'' or ''both''.');
            end
            o.Fallback = lower(char(o.Fallback));
            if ~any(strcmp(o.Fallback, {'loop', 'none'}))
                error('analyse_om:Mesh3d:BadFallback', 'Fallback must be ''loop'' or ''none''.');
            end
            o.ConsensusMaxMm = max(o.ConsensusMaxMm, o.ConsensusMm);
            o.ViewNames = cellstr(o.ViewNames);
        end

        function [C, N, area] = geom(G)
            %% Centroids, unit normals (one global sign) and areas of rabbit_mesh3d.geometry
            C = rabbit_mesh3d_loo.field_of(G, {'centroids', 'C'});
            N = rabbit_mesh3d_loo.field_of(G, {'normals', 'norms', 'N'});
            area = rabbit_mesh3d_loo.field_of(G, {'area', 'areas'});
            N = N ./ max(vecnorm(N, 2, 2), eps);
            area = double(area(:));
        end

        function x = field_of(G, names)
            %% The first of the names G has
            for k = 1:numel(names)
                if isfield(G, names{k}), x = double(G.(names{k})); return; end
            end
            error('analyse_om:Mesh3d:BadGeometry', 'The mesh geometry has no field %s.', names{1});
        end

        function pp = smoothing_px(px, n_faces)
            %% Per-face smoothing pixel size, unbinned (mm); faces without one take the median
            if isstruct(px), pp = double(px.pp(:, 1)); else, pp = double(px(:)); end
            if isscalar(pp), pp = repmat(pp, n_faces, 1); end
            bad = ~isfinite(pp) | pp <= 0;
            if all(bad)
                error('analyse_om:Mesh3d:BadPixelSize', 'No pixel size on any face.');
            end
            pp(bad) = median(pp(~bad));
        end

        function in_set = dilate(C, seed, allowed, r)
            %% Faces within r (mm, centroid distance) of a seed face, among the allowed ones
            in_set = seed;
            q = find(allowed & ~seed);
            if r <= 0 || isempty(q), return; end
            [~, d] = knnsearch(C(seed, :), C(q, :));
            in_set(q(d <= r)) = true;
        end

        function m = disc_wmedian(C, N, area, has, vals, q, r, cos_min, skip_self)
            %% Area-weighted median of vals (on faces has) within r of each query face, same side
            % r: scalar or one per query. Same side: n_j . n_q > cos_min
            m = nan(numel(q), 1);
            if isempty(has) || isempty(q), return; end
            if isscalar(r), r = repmat(r, numel(q), 1); end
            ns = KDTreeSearcher(C(has, :));
            [nbr, dst] = rangesearch(ns, C(q, :), max(r));
            for i = 1:numel(q)
                j = nbr{i}(dst{i} <= r(i));
                hj = has(j);
                keep = N(hj, :) * N(q(i), :)' > cos_min;
                if skip_self, keep = keep & hj(:) ~= q(i); end
                j = j(keep);
                if isempty(j), continue; end
                m(i) = rabbit_mesh3d_loo.wmedian(vals(j), area(has(j)));
            end
        end

        function [m, n] = consensus(C, N, area, has, A_blend0, f, use0, v, r)
            %% Weighted median of the op0 blend within r of each face f, over faces that do not use its View v
            % (fixed disc; decide uses consensus_pair, which grows it)
            m = nan(numel(f), 1);
            n = zeros(numel(f), 1);
            has = has(any(use0(has, :), 2));     % only faces some View sees
            if isempty(has), return; end
            ns = KDTreeSearcher(C(has, :));
            nbr = rangesearch(ns, C(f, :), r);
            for i = 1:numel(f)
                hj = has(nbr{i});
                hj = hj(:);
                keep = hj ~= f(i) & ~use0(hj, v(i)) & N(hj, :) * N(f(i), :)' > 0;
                hj = hj(keep);
                n(i) = numel(hj);
                if n(i) > 0, m(i) = rabbit_mesh3d_loo.wmedian(A_blend0(hj), area(hj)); end
            end
        end

        function [ma, mb, r, p] = consensus_pair(C, N, area, has, A_blend0, f, use0, va, vb, o)
            %% Consensus of both Views of each two-View face f, on a disc grown until each side has enough faces
            % Side of View v: faces (same side, not f) that op0 does not use
            % v on. The radius r starts at o.ConsensusMm and grows to the
            % distance of the o.MinConsensus-th face of the sparser side, at
            % most o.ConsensusMaxMm; the same r for both sides. p: the two
            % medians interpolated to f along the line between the two
            % sides' (area-weighted) centres, so a wave crossing the band
            % does not count against either View. ma, mb, r, p: NaN when a
            % side has too few faces
            n = numel(f);
            ma = nan(n, 1);
            mb = nan(n, 1);
            r = nan(n, 1);
            p = nan(n, 1);
            has = has(any(use0(has, :), 2));     % only faces some View sees
            if isempty(has) || n == 0, return; end
            ns = KDTreeSearcher(C(has, :));
            k = o.MinConsensus;
            chunk = 2000;                        % query faces per rangesearch, bounds memory
            for c0 = 1:chunk:n
                ii = c0:min(n, c0 + chunk - 1);
                [nbr, dst] = rangesearch(ns, C(f(ii), :), o.ConsensusMaxMm);
                for t = 1:numel(ii)
                    i = ii(t);
                    hj = has(nbr{t});
                    hj = hj(:);
                    dj = dst{t}(:);
                    keep = hj ~= f(i) & N(hj, :) * N(f(i), :)' > 0;
                    hj = hj(keep);
                    dj = dj(keep);
                    sa = ~use0(hj, va(i));
                    sb = ~use0(hj, vb(i));
                    if nnz(sa) < k || nnz(sb) < k, continue; end
                    ra = sort(dj(sa));
                    rb = sort(dj(sb));
                    ri = max([o.ConsensusMm, ra(k), rb(k)]);
                    in = dj <= ri;
                    sa = sa & in;
                    sb = sb & in;
                    y = A_blend0(hj);
                    wa = area(hj(sa));
                    wb = area(hj(sb));
                    ma(i) = rabbit_mesh3d_loo.wmedian(y(sa), wa);
                    mb(i) = rabbit_mesh3d_loo.wmedian(y(sb), wb);
                    ca = (wa' * C(hj(sa), :)) / sum(wa);
                    cb = (wb' * C(hj(sb), :)) / sum(wb);
                    u = cb - ca;
                    tt = 0.5;                    % sides' centres coincide: take the mean
                    if u * u' > eps, tt = min(1, max(0, ((C(f(i), :) - ca) * u') / (u * u'))); end
                    p(i) = ma(i) + tt * (mb(i) - ma(i));
                    r(i) = ri;
                end
            end
        end

        function m = wmedian(x, w)
            %% Weighted median (the lower one at an exact half)
            [x, o] = sort(x(:));
            w = w(o);
            c = cumsum(w(:));
            m = x(find(c >= c(end) / 2, 1, 'first'));
        end

        function nm = view_name(names, v)
            %% 'View2' for ROI row v (names in ROI order, e.g. 'view2'); 'ROI row v' without names
            nm = sprintf('ROI row %d', v);
            if numel(names) >= v && ~isempty(names{v})
                k = sscanf(lower(char(names{v})), 'view%d');
                if ~isempty(k), nm = sprintf('View%d', k); else, nm = char(names{v}); end
            end
        end

        function ok = report(progress, frac, msg)
            %% progress(frac, msg); true to go on
            ok = true;
            if isempty(progress), return; end
            r = progress(min(1, max(0, frac)), msg);
            if ~isempty(r), ok = logical(r); end
        end
    end
end
