classdef rabbit_fov_position
    %% Where one recording's frame sits in another's, measured or typed in
    % Collin Snitchler
    % 19.11.2026
    % Purpose: the optical mapping, reconstruction and calibration
    %          recordings come from one camera that does not move, but the
    %          camera's area of interest (the frame size and position on the
    %          sensor) may change between them. This finds the shift between
    %          two frames, says how far it can be trusted, and asks the user
    %          when it cannot, so the cut, the reconstruction and the
    %          calibration all take the same sensor pixels.
    %
    % How it measures. Camera software that changes only the size of the
    % area of interest usually keeps it centred, or anchored to a corner or
    % an edge of the sensor; some file headers also say where it is. Each of
    % these gives a prior position: the same centre, each of the four
    % corners, the middle of each of the four edges, and the header's
    % position when the header gives one. The images then decide: each
    % prior is refined within PRIOR_WINDOW px, and one free search covers
    % every shift. The best-scoring position wins, and the confidence is its
    % margin over the next best peak more than APART px away (a peak of its
    % own, so the slope of a broad peak does not count as a rival; where
    % there is none, the best place that far away). A prior is a window,
    % never the answer: the record says which prior the winner came from
    % and how far the images moved it. A position no prior explains needs
    % the larger margin MIN_MARGIN_FREE. A prior the images moved by more
    % than CLOSURE_TOL px is taken only when the move is at most REFINE_MAX
    % px and the score there is at least that at the prior position itself. When the app is not sure it offers its two best places, each
    % with where it came from. Three or more recordings of one scene can be
    % checked together (joint): their positions must add up, and a pair
    % that does not is asked about with the value the others imply. A
    % calibration recording shows a target, not the heart, so it shares no
    % scene with the others: it is placed by rule (place_calibration) and
    % kept out of these checks. When a reconstruction recording is lined up,
    % up to MAX_MEMBERS other recordings in the same folders give second
    % routes (assess): if any lands more than CLOSURE_TOL px away, a trusted
    % position becomes a question (its value is never changed), with their
    % value filled in when they agree among themselves. Summaries and
    % measurements are kept for the MATLAB session (summary_of, pair_cache).
    % What is compared. Each recording is summarised by the median of up to
    % N_FRAMES evenly spaced frames, each frame divided by its own mean
    % (a change of brightness does not count). When the frame means fall
    % into two separate groups (two lights taking turns) each group is
    % summarised on its own and the better-matching pair is used. Only
    % static structure counts: the median, at pixels that stay still through
    % the frames (interquartile range at most three times the frame's
    % median), leaving out the darkest DARK_PCT % of the frame (noise, and
    % the sensor's own row pattern, which would pull the match towards the
    % sensor position rather than the scene's) and the brightest 1 % of the
    % still pixels (a heart or an electrode that held still in one recording
    % only). The score is the masked normalised cross-correlation of
    % Padfield (2012). The gradient magnitude of the median can be compared
    % instead (FEATURE); on the reference rabbit recordings it located the
    % rows less well than the median itself.
    % Sources: Padfield 2012 (masked normalised cross-correlation),
    % rabbit_stack_io.measure_fov_offset.

    properties (Constant)
        N_FRAMES = 30          % frames sampled from each recording
        PRIOR_WINDOW = 16      % px searched around each prior position
        APART = 8              % the runner-up lies more than this many px from the winner
        MIN_MARGIN = 0.1       % margin over the runner-up needed to take a position without asking
        MIN_MARGIN_FREE = 0.15 % the margin needed when no prior explains the position
        MIN_SCORE = 0.3        % and the score it needs at least
        CLOSURE_TOL = 2        % px two routes between the same recordings may differ by
        MAX_MEMBERS = 3        % other recordings in the folder a line-up is checked against
        SKIP_MARGIN = 0.3      % a prior the images did not move, with this margin, is not cross-checked
        REFINE_MAX = 8         % px the images may move a prior position and still be trusted
        FEATURE = 'intensity'  % what is compared: 'intensity' (the median frame) or 'gradient' (its gradient magnitude)
        DARK_PCT = 15          % the darkest pixels of a frame left out (percent): sensor noise and the sensor's own row pattern
    end

    methods (Static)

        function st = sample_frames(input, n)
            %% Up to n evenly spaced frames of a recording, rows as stored (single)
            if nargin < 2, n = rabbit_fov_position.N_FRAMES; end
            input = char(input);
            if isfolder(input)
                names = rabbit_stack_io.frame_names(input);
                pick = rabbit_fov_position.pick(numel(names), n);
                st = [];
                for k = 1:numel(pick)
                    fr = single(rabbit_stack_io.read_folder_frame(fullfile(input, names{pick(k)}), []));
                    if isempty(st), st = zeros([size(fr) numel(pick)], 'single'); end
                    st(:, :, k) = fr;
                end
                return;
            end
            [~, ~, ext] = fileparts(input);
            if any(strcmpi(ext, {'.fits', '.fit'}))
                sz = fitsinfo(input).PrimaryData.Size;
                if numel(sz) == 2
                    st = single(fitsread(input));
                    return;
                end
                pick = rabbit_fov_position.pick(sz(3), n);
                st = zeros(sz(1), sz(2), numel(pick), 'single');
                for k = 1:numel(pick)
                    st(:, :, k) = single(fitsread(input, 'primary', 'PixelRegion', ...
                        {[1 sz(1)], [1 sz(2)], [pick(k) pick(k)]}));
                end
            else
                info = imfinfo(input);
                pick = rabbit_fov_position.pick(numel(info), n);
                st = zeros(info(1).Height, info(1).Width, numel(pick), 'single');
                for k = 1:numel(pick)
                    st(:, :, k) = single(imread(input, pick(k)));
                end
            end
        end

        function k = pick(total, n)
            %% n evenly spaced frame numbers out of total (all when fewer)
            k = unique(round(linspace(1, total, min(n, total))));
        end

        function st = sample_stack(stack, n)
            %% Up to n evenly spaced frames of a stack already in memory
            if nargin < 2, n = rabbit_fov_position.N_FRAMES; end
            k = rabbit_fov_position.pick(size(stack, 3), n);
            st = single(stack(:, :, k));
        end

        function groups = light_groups(mu)
            %% Frames whose mean brightness falls into two separate groups (two lights taking turns)
            % mu: the frame means. One group (all frames) unless the
            % widest gap between the sorted means is more than four times
            % the spread within either side, more than 2 % of the mean,
            % and each side has at least three frames.
            mu = double(mu(:));
            n = numel(mu);
            groups = {1:n};
            if n < 6, return; end
            [v, o] = sort(mu);
            [gap, i] = max(diff(v));
            if i < 3 || n - i < 3, return; end
            within = max(std(v(1:i)), std(v(i + 1:end)));
            if gap > 4 * within && gap > 0.02 * mean(v)
                groups = {sort(o(1:i))', sort(o(i + 1:end))'};
            end
        end

        function s = summarise(st, feature)
            %% The static structure of a recording, per group of frames lit alike
            % s(g).feature: the median of the frames, each divided by its
            % mean (or its gradient magnitude, feature 'gradient');
            % s(g).mask: the pixels that count;
            % s(g).frames: the frames used (positions in st).
            if nargin < 2, feature = rabbit_fov_position.FEATURE; end
            st = single(st);
            mu = squeeze(mean(mean(st, 1, 'omitnan'), 2, 'omitnan'));
            groups = rabbit_fov_position.light_groups(mu);
            s = struct('feature', {}, 'mask', {}, 'frames', {});
            for g = 1:numel(groups)
                k = groups{g};
                fr = st(:, :, k) ./ reshape(max(abs(mu(k)), eps), 1, 1, []);
                med = median(fr, 3);
                ok = isfinite(med);
                still = ok;
                if numel(k) >= 3
                    spread = iqr(fr, 3);
                    still = ok & spread <= 3 * median(spread(ok), 'omitnan');
                end
                if any(ok(:))
                    still = still & med > prctile(med(ok), rabbit_fov_position.DARK_PCT);
                end
                if nnz(still) >= 100
                    still = still & med < prctile(med(still), 99);
                end
                med(~ok) = 0;
                switch feature
                    case 'gradient'
                        img = imgradient(imgaussfilt(double(med), 1.5));
                    otherwise
                        img = double(med);
                end
                % A gradient spans a few pixels: most of its neighbours
                % must be still as well
                mask = still;
                if ~strcmp(feature, 'intensity')
                    mask = conv2(double(still), ones(5) / 25, 'same') >= 0.7 & still;
                end
                s(g).feature = img;
                s(g).mask = mask;
                s(g).frames = k;
            end
        end

        function c = priors(a_hw, b_hw, header)
            %% The prior positions of frame a in frame b, in order of preference
            % header (optional): [row column] from the files' headers.
            % c: struct name, off ([row column], 0-based); positions that
            % coincide are kept once, under the first name.
            if nargin < 3, header = []; end
            dh = b_hw(1) - a_hw(1);
            dw = b_hw(2) - a_hw(2);
            ch = fix(dh / 2);
            cw = fix(dw / 2);
            names = {'same centre', 'same top-left corner', 'same top-right corner', 'same bottom-left corner', ...
                'same bottom-right corner', 'same top edge', 'same bottom edge', 'same left edge', 'same right edge'};
            offs = [ch cw; 0 0; 0 dw; dh 0; dh dw; 0 cw; dh cw; ch 0; ch dw];
            if ~isempty(header)
                names = [{'header AOI'}, names];
                offs = [reshape(double(header), 1, 2); offs];
            end
            [~, first] = unique(offs, 'rows', 'stable');
            c = struct('name', names(first), 'off', num2cell(offs(first, :), 2)');
        end

        function off = header_offset(a_path, b_path)
            %% Position of recording a's frame in recording b's from their headers; [] when they do not say
            o1 = rabbit_fov_position.header_origin(a_path);
            o2 = rabbit_fov_position.header_origin(b_path);
            off = [];
            if ~isempty(o1) && ~isempty(o2)
                off = o1 - o2;
            end
        end

        function o = header_origin(path)
            %% Sensor row and column (0-based) of a recording's first stored pixel; [] when the header does not say
            % FITS only. XORGSUBF/YORGSUBF give the subframe origin
            % directly. SUBRECT (Andor: left, right, top, bottom, 1-based,
            % rows counted upwards, as the rows are stored) gives it when
            % it does more than restate the frame: when it starts at
            % column 1 and row 1 it cannot be told from a frame-relative
            % one, so it says nothing.
            o = [];
            try
                [~, ~, ext] = fileparts(char(path));
                if ~any(strcmpi(ext, {'.fits', '.fit'})), return; end
                kw = fitsinfo(char(path)).PrimaryData.Keywords;
                names = upper(strtrim(kw(:, 1)));
                x = kw(strcmp(names, 'XORGSUBF'), 2);
                y = kw(strcmp(names, 'YORGSUBF'), 2);
                if ~isempty(x) && ~isempty(y) && isnumeric(x{1}) && isnumeric(y{1})
                    o = double([y{1} x{1}]);
                    return;
                end
                r = kw(strcmp(names, 'SUBRECT'), 2);
                if ~isempty(r) && ischar(r{1})
                    v = sscanf(strrep(r{1}, ',', ' '), '%f')';
                    if numel(v) == 4 && (v(1) > 1 || min(v(3:4)) > 1)
                        o = [min(v(3:4)) - 1, v(1) - 1];
                    end
                end
            catch
                o = [];
            end
        end

        function est = measure(a_st, b_st, header, feature)
            %% Position of frame stack a in frame stack b, with a trust verdict
            % header (optional): [row column] of a in b from the files'
            % headers ([] = none), tried as one of the priors.
            % est: off, cols_off (0-based, rows as stored), ncc (the score),
            % overlap, edge (false; kept for older callers), hypothesis
            % (the prior the position came from, or 'image search'),
            % prior ([row column] or []), refinement (position - prior),
            % runner_up ([row column score]), margin (the confidence),
            % trusted, snapped, why (plain words when not trusted), method.
            if nargin < 3, header = []; end
            if nargin < 4, feature = rabbit_fov_position.FEATURE; end
            est = rabbit_fov_position.measure_summaries(rabbit_fov_position.summarise(a_st, feature), ...
                rabbit_fov_position.summarise(b_st, feature), [size(a_st, 1) size(a_st, 2)], ...
                [size(b_st, 1) size(b_st, 2)], header);
        end

        function est = measure_summaries(A, B, a_hw, b_hw, header, quick)
            %% measure, from summaries already made (summarise) and the frame sizes
            % quick (optional, default false): only the position and its
            % prior, without the runner-up, margin or verdict (trusted
            % false), for a route of the cross-check
            if nargin < 6, quick = false; end
            % Frames lit in turn: every pair of groups is searched, and the
            % best kept; for a quick route only the pair whose coarse match
            % is best (a quarter of the time with two lights in each)
            pairs_ij = [repelem((1:numel(A))', numel(B), 1), repmat((1:numel(B))', numel(A), 1)];
            if quick && size(pairs_ij, 1) > 1
                best = -Inf; keep = 1;
                for q = 1:size(pairs_ij, 1)
                    G = rabbit_fov_position.coarse_map(A(pairs_ij(q, 1)), B(pairs_ij(q, 2)));
                    if ~isempty(G) && max(G.cmap(:)) > best, best = max(G.cmap(:)); keep = q; end
                end
                pairs_ij = pairs_ij(keep, :);
            end
            est = [];
            for q = 1:size(pairs_ij, 1)
                i = pairs_ij(q, 1); j = pairs_ij(q, 2);
                    e = rabbit_fov_position.solve(A(i), B(j), a_hw, b_hw, header, quick);
                    if numel(A) > 1 || numel(B) > 1
                        e.method = sprintf('%s; frames lit in turn, groups %d and %d compared', e.method, i, j);
                    end
                    if isempty(est) || (isfinite(e.ncc) && ~(e.ncc <= est.ncc))
                        est = e;
                    end
            end
            est.snapped = false;
            before = [est.off est.cols_off];
            % Where frame b is large enough to hold frame a in a direction
            % but a sticks out by just 1 px, a is put inside: areas of
            % interest usually share an edge, and a box at that edge would
            % otherwise be refused for a pixel. A quick route is put where
            % the app would place it, so that routes and positions compare
            % alike
            placed = est.trusted || quick;
            if placed && b_hw(1) >= a_hw(1) && (est.off == -1 || est.off == b_hw(1) - a_hw(1) + 1)
                est.off = min(max(est.off, 0), b_hw(1) - a_hw(1));
                est.snapped = true;
            end
            if placed && b_hw(2) >= a_hw(2) && (est.cols_off == -1 || est.cols_off == b_hw(2) - a_hw(2) + 1)
                est.cols_off = min(max(est.cols_off, 0), b_hw(2) - a_hw(2));
                est.snapped = true;
            end
            for c = 1:numel(est.candidates)   % an offered place follows the snap
                if isequal(est.candidates(c).off, before), est.candidates(c).off = [est.off est.cols_off]; end
            end
        end

        function G = coarse_map(a, b)
            %% The score of every shift on 4 x 4 block means, and what the full-resolution search needs ([] when too little to compare)
            G = [];
            fa = a.feature; fb = b.feature;
            ma = a.mask & isfinite(fa); mb = b.mask & isfinite(fb);
            fa(~ma) = 0; fb(~mb) = 0;
            if min([size(fa) size(fb)]) < 16 || nnz(ma) < 256 || nnz(mb) < 256 || ...
                    max(fa(ma)) == min(fa(ma)) || max(fb(mb)) == min(fb(mb))
                return;
            end
            G.fa = fa; G.fb = fb; G.ma = ma; G.mb = mb;
            G.min_share = 0.25 * min(numel(fa), numel(fb));   % frames overlap by at least this many pixels
            G.min_used = 0.25 * min(nnz(ma), nnz(mb));        % and share at least this many counted pixels
            f = 4;
            G.f = f;
            na = rabbit_stack_io.block_mean(double(ma), f);
            nb = rabbit_stack_io.block_mean(double(mb), f);
            ac = rabbit_stack_io.block_mean(fa, f) ./ max(na, eps);
            bc = rabbit_stack_io.block_mean(fb, f) ./ max(nb, eps);
            [cmap, ov] = rabbit_stack_io.masked_ncc(ac, bc, na > 0.5, nb > 0.5);
            G.frames_c = rabbit_stack_io.masked_ncc_overlap(size(ac), size(bc));
            cmap(G.frames_c * f * f < G.min_share | ov * f * f < G.min_used) = -Inf;
            G.cmap = cmap;
            G.rows_c = ((1:size(cmap, 1))' - size(ac, 1)) * f;   % 0-based shift of each coarse row
            G.cols_c = ((1:size(cmap, 2)) - size(ac, 2)) * f;
        end

        function est = solve(a, b, a_hw, b_hw, header, quick)
            %% The search for one pair of summaries (see measure and measure_summaries for quick)
            if nargin < 6, quick = false; end
            est = struct('off', 0, 'cols_off', 0, 'ncc', NaN, 'overlap', NaN, 'edge', false, ...
                'hypothesis', '', 'prior', [], 'prior_score', NaN, 'refinement', [], 'runner_up', [NaN NaN NaN], ...
                'margin', NaN, 'candidates', struct('source', {}, 'off', {}, 'score', {}), ...
                'trusted', false, 'snapped', false, 'why', '', ...
                'method', 'median frames, masked normalised cross-correlation (Padfield 2012)');
            G = rabbit_fov_position.coarse_map(a, b);
            if isempty(G)
                est.why = 'the two recordings share too few still pixels to compare';
                return;
            end
            fa = G.fa; fb = G.fb; ma = G.ma; mb = G.mb; f = G.f; cmap = G.cmap; frames_c = G.frames_c;
            rows_c = G.rows_c; cols_c = G.cols_c; min_share = G.min_share; min_used = G.min_used;
            score = @(r, k) rabbit_fov_position.score_at(fa, fb, ma, mb, r, k, min_share, min_used);
            % Each prior, refined within its window
            pr = rabbit_fov_position.priors(a_hw, b_hw, header);
            W = rabbit_fov_position.PRIOR_WINDOW;
            found = zeros(0, 3);
            at_prior = nan(1, numel(pr));   % the score at each prior position itself
            for p = 1:numel(pr)
                in = abs(rows_c - pr(p).off(1)) <= W & abs(cols_c - pr(p).off(2)) <= W;
                start = pr(p).off;
                c = cmap; c(~in) = -Inf;
                [v, i] = max(c(:));
                if isfinite(v)
                    [ri, ki] = ind2sub(size(c), i);
                    start = [rows_c(ri) cols_c(ki)];
                end
                inside = @(r, k) abs(r - pr(p).off(1)) <= W && abs(k - pr(p).off(2)) <= W;
                best = rabbit_fov_position.refine(score, start, 4, inside);
                at = [pr(p).off score(pr(p).off(1), pr(p).off(2))];
                at_prior(p) = at(3);
                if at(3) > best(3), best = at; end
                found(end + 1, :) = best; %#ok<AGROW>
            end
            % One free search over every shift
            % (a shift no prior explains needs the frames to share at least
            % half of the smaller one: small overlaps match by chance)
            half = 0.5 * min(numel(fa), numel(fb));
            cfree = cmap; cfree(frames_c * f * f < half) = -Inf;
            [v, i] = max(cfree(:));
            if isfinite(v)
                [ri, ki] = ind2sub(size(cfree), i);
                free_score = @(r, k) rabbit_fov_position.score_at(fa, fb, ma, mb, r, k, half, min_used);
                found(end + 1, :) = rabbit_fov_position.refine(free_score, [rows_c(ri) cols_c(ki)], 6, @(r, k) true);
            end
            [best_v, w] = max(found(:, 3));
            if isempty(best_v) || ~isfinite(best_v)
                est.why = 'the two recordings share too few still pixels to compare';
                return;
            end
            win = found(w, 1:2);
            est.off = win(1);
            est.cols_off = win(2);
            est.ncc = best_v;
            r1 = max(1, 1 - win(1)); r2 = min(a_hw(1), b_hw(1) - win(1));
            c1 = max(1, 1 - win(2)); c2 = min(a_hw(2), b_hw(2) - win(2));
            est.overlap = max(0, r2 - r1 + 1) * max(0, c2 - c1 + 1) / prod(a_hw);
            % The hypothesis: the first prior whose window holds the winner
            est.hypothesis = 'image search';
            for p = 1:numel(pr)
                if all(abs(win - pr(p).off) <= W)
                    est.hypothesis = pr(p).name;
                    est.prior = pr(p).off;
                    est.refinement = win - pr(p).off;
                    est.prior_score = at_prior(p);
                    break;
                end
            end
            if quick
                est.why = 'not checked: a route of the cross-check';
                return;
            end
            % The runner-up: the best position more than APART px away
            D = rabbit_fov_position.APART;
            far = @(r, k) max(abs(r - win(1)), abs(k - win(2))) > D;
            % (a peak of its own, not the slope of the winner's peak: the
            % candidates found from the priors, and the five highest other
            % peaks of the coarse map, each kept only where no neighbouring
            % shift scores higher)
            cand = found(max(abs(found(:, 1) - win(1)), abs(found(:, 2) - win(2))) > D, :);
            c = cmap;
            c(abs(rows_c - win(1)) <= D & abs(cols_c - win(2)) <= D) = -Inf;
            c(c < imdilate(c, ones(3))) = -Inf;
            [v, i] = sort(c(:), 'descend');
            for q = find(isfinite(v(1:min(8, end))))'
                [ri, ki] = ind2sub(size(c), i(q));
                cand(end + 1, :) = rabbit_fov_position.refine(score, [rows_c(ri) cols_c(ki)], 4, far); %#ok<AGROW>
            end
            cand = cand(isfinite(cand(:, 3)), :);
            peak = false(size(cand, 1), 1);
            for q = 1:size(cand, 1)
                peak(q) = rabbit_fov_position.is_peak(score, cand(q, :));
            end
            if any(peak)
                cand = cand(peak, :);
            end   % else the best place away from the winner, though on its slope
            if isempty(cand)
                est.margin = best_v;   % nowhere else to be
            else
                [~, i] = max(cand(:, 3));
                est.runner_up = cand(i, :);
                est.margin = best_v - cand(i, 3);
            end
            % A position no prior explains needs a clearer margin: frames of
            % one camera rarely move that way, and look-alike views can match
            need = rabbit_fov_position.MIN_MARGIN;
            if isempty(est.prior), need = rabbit_fov_position.MIN_MARGIN_FREE; end
            est.trusted = est.margin >= need && best_v >= rabbit_fov_position.MIN_SCORE;
            % A prior the images moved is taken only when they moved it by
            % at most REFINE_MAX px and the match there is at least as good
            % as at the prior position itself; a move within CLOSURE_TOL px
            % is measurement noise and counts as confirming the prior
            moved = 0;
            if ~isempty(est.prior), moved = max(abs(est.refinement)); end
            refine_why = '';
            if moved > rabbit_fov_position.REFINE_MAX
                refine_why = sprintf('the images moved the %s position by %s, more than %d px', ...
                    est.hypothesis, rabbit_fov_position.move_text(est.refinement), rabbit_fov_position.REFINE_MAX);
            elseif moved > rabbit_fov_position.CLOSURE_TOL && ~(best_v >= est.prior_score)
                refine_why = sprintf(['moving the %s position by %s does not improve the match (score %.2f ' ...
                    'against %.2f)'], est.hypothesis, rabbit_fov_position.move_text(est.refinement), best_v, est.prior_score);
            end
            if est.trusted && ~isempty(refine_why)
                est.trusted = false;
            end
            est.candidates = rabbit_fov_position.candidates_of(est, pr);
            if est.trusted
                est.why = '';
            elseif ~isempty(refine_why)
                est.why = refine_why;
            elseif best_v < rabbit_fov_position.MIN_SCORE
                est.why = sprintf('the best match is weak (score %.2f; %.2f or more is needed)', best_v, ...
                    rabbit_fov_position.MIN_SCORE);
            else
                est.why = rabbit_fov_position.unsure_text(est);
            end
        end

        function c = candidates_of(est, pr)
            %% The two places to offer when the app is not sure, best first, each with where it came from
            % A prior the images moved: the moved position ('images') and
            % the prior position itself. Otherwise the winner (under its
            % prior's name when it is one) and the next best place.
            c = struct('source', {}, 'off', {}, 'score', {});
            if ~isempty(est.prior) && any(est.refinement ~= 0)
                c(1) = struct('source', 'images', 'off', [est.off est.cols_off], 'score', est.ncc);
                c(2) = struct('source', est.hypothesis, 'off', est.prior, 'score', est.prior_score);
            else
                src = 'images';
                if ~isempty(est.prior), src = est.hypothesis; end
                c(1) = struct('source', src, 'off', [est.off est.cols_off], 'score', est.ncc);
                if all(isfinite(est.runner_up))
                    src = 'images';
                    for p = 1:numel(pr)
                        if all(abs(est.runner_up(1:2) - pr(p).off) <= rabbit_fov_position.CLOSURE_TOL)
                            src = pr(p).name;
                            break;
                        end
                    end
                    c(2) = struct('source', src, 'off', est.runner_up(1:2), 'score', est.runner_up(3));
                end
            end
            [~, o] = sort([c.score], 'descend');
            c = c(o);
        end

        function off = suggested(est)
            %% The shift filled in when the app asks (without another recording to go through)
            % The prior position when the images moved it more than
            % REFINE_MAX px (too far to be the better guess), else the
            % better-scoring of the offered places.
            off = [est.off est.cols_off];
            if ~isempty(est.prior) && max(abs(est.refinement)) > rabbit_fov_position.REFINE_MAX
                off = est.prior;
            elseif isfield(est, 'candidates') && ~isempty(est.candidates)
                off = est.candidates(1).off;
            end
        end

        function t = unsure_text(est)
            %% Why a position with too small a margin is not trusted, naming the next best place
            t = '';
            if isempty(est.prior)
                t = 'it is not one of the usual places of an area of interest, and ';
            end
            t = [t sprintf(['the best place (%d px down, %d px right, score %.2f) is not clearly better ' ...
                'than the next best (%d px down, %d px right, score %.2f)'], est.off, est.cols_off, est.ncc, ...
                est.runner_up(1), est.runner_up(2), est.runner_up(3))];
        end

        function v = score_at(fa, fb, ma, mb, r, k, min_share, min_used)
            %% Score of one shift; -Inf where the frames share too little
            [v, n, nf] = rabbit_stack_io.ncc_at(fa, fb, r, k, ma, mb);
            if nf < min_share || n < min_used, v = -Inf; end
        end
        function tf = is_peak(score, c)
            %% No shift next to c scores higher than c (c: [row column score])
            tf = true;
            for dr = -1:1
                for dk = -1:1
                    if (dr ~= 0 || dk ~= 0) && score(c(1) + dr, c(2) + dk) > c(3)
                        tf = false;
                        return;
                    end
                end
            end
        end

        function best = refine(score, start, radius, keep)
            %% Best [row column score] within radius px of start, among the shifts keep allows
            best = [start -Inf];
            for dr = -radius:radius
                for dk = -radius:radius
                    r = start(1) + dr; k = start(2) + dk;
                    if ~keep(r, k), continue; end
                    v = score(r, k);
                    if v > best(3) + 1e-12
                        best = [r k v];
                    end
                end
            end
        end
        function t = hypothesis_text(est)
            %% The hypothesis in plain words, e.g. 'same centre, refined by images (-7 rows, 0 columns)'
            t = '';
            if ~isstruct(est) || ~isfield(est, 'hypothesis') || isempty(est.hypothesis), return; end
            t = est.hypothesis;
            if isempty(est.prior), return; end
            if all(est.refinement == 0)
                t = [t ', confirmed by images'];
            else
                t = sprintf('%s, refined by images (%s)', t, rabbit_fov_position.move_text(est.refinement));
            end
        end

        function t = move_text(d)
            %% A move in words without its zero parts: '7 rows', '-4 columns', '7 rows and -4 columns'
            parts = {};
            names = {'row', 'column'};
            for k = 1:2
                if d(k) ~= 0
                    s = 's'; if abs(d(k)) == 1, s = ''; end
                    parts{end + 1} = sprintf('%d %s%s', d(k), names{k}, s); %#ok<AGROW>
                end
            end
            t = strjoin(parts, ' and ');
            if isempty(t), t = 'nothing'; end
        end

        function c = closure(om_in_this, om_in_other, other_in_this)
            %% Do two routes from the optical mapping frame to this recording agree?
            % om_in_this: measured directly; om_in_other + other_in_this:
            % through another recording of the same scene. c.via: the second
            % route's position; c.agree: within CLOSURE_TOL px in rows and
            % columns.
            c.via = reshape(om_in_other, 1, 2) + reshape(other_in_this, 1, 2);
            c.agree = all(abs(c.via - reshape(om_in_this, 1, 2)) <= rabbit_fov_position.CLOSURE_TOL);
        end

        function J = joint(stacks, headers)
            %% Line up every pair of recordings that share the scene, and check that the positions add up
            % stacks: cell array of frame stacks (heart recordings only: a
            % calibration target shares no scene with them); headers
            % (optional): cell array, headers{i, j} the header position of
            % recording i in recording j ([] = none).
            % J.est{i, j}: the measurement of i in j (i < j); J.P(i, j, :)
            % and J.S(i, j): its position and score, both directions;
            % J.ask: the pairs to ask about (closure_check).
            n = numel(stacks);
            if nargin < 2, headers = cell(n); end
            J.est = cell(n);
            J.P = nan(n, n, 2);
            J.S = nan(n);
            for i = 1:n
                for j = i + 1:n
                    e = rabbit_fov_position.measure(stacks{i}, stacks{j}, headers{i, j});
                    J.est{i, j} = e;
                    if isfinite(e.ncc)
                        J.P(i, j, :) = [e.off e.cols_off];
                        J.P(j, i, :) = -[e.off e.cols_off];
                        J.S(i, j) = e.ncc;
                        J.S(j, i) = e.ncc;
                    end
                end
            end
            J.ask = rabbit_fov_position.closure_check(J.P, J.S);
        end

        function ask = closure_check(P, S)
            %% The pairs whose positions do not add up with the other recordings', and the value the others imply
            % P(i, j, :): position (rows, columns) of recording i in
            % recording j, both directions (P(j, i, :) = -P(i, j, :); NaN
            % where not measured); S(i, j): the score of that measurement.
            % For any three recordings, i in k must equal i in j plus j in
            % k to CLOSURE_TOL px. Where it does not, the measurement with
            % the lowest score is taken as the wrong one, and the other two
            % give its value.
            % ask: struct array i, j (i < j), measured (i in j), implied
            % (the median of the values the other recordings give).
            n = size(P, 1);
            pos = @(i, j) reshape(P(i, j, :), 1, 2);
            implied = cell(n);
            for i = 1:n
                for j = i + 1:n
                    for k = j + 1:n
                        ij = pos(i, j); jk = pos(j, k); ik = pos(i, k);
                        if any(isnan([ij jk ik])), continue; end
                        if all(abs(ik - (ij + jk)) <= rabbit_fov_position.CLOSURE_TOL), continue; end
                        [~, w] = min([S(i, j) S(j, k) S(i, k)]);
                        switch w
                            case 1, implied{i, j}(end + 1, :) = ik - jk;
                            case 2, implied{j, k}(end + 1, :) = ik - ij;
                            otherwise, implied{i, k}(end + 1, :) = ij + jk;
                        end
                    end
                end
            end
            ask = struct('i', {}, 'j', {}, 'measured', {}, 'implied', {});
            for i = 1:n
                for j = i + 1:n
                    if ~isempty(implied{i, j})
                        ask(end + 1) = struct('i', i, 'j', j, 'measured', pos(i, j), ...
                            'implied', round(median(implied{i, j}, 1))); %#ok<AGROW>
                    end
                end
            end
        end

        function t = progress_text(k, n, took)
            %% The progress message while member k of n is checked; took: seconds each member done so far took
            % What the app does and why, with the time left: 'estimating...'
            % until a member is done, then the mean time per member times
            % the members left, rounded (about 25 s, about 1 min 10 s)
            if isempty(took)
                left = 'estimating...';
            else
                s = mean(took) * (n - numel(took));
                if s < 60
                    left = sprintf('about %d s left', max(5, 5 * round(s / 5)));
                else
                    s = 10 * round(s / 10);
                    left = sprintf('about %d min', floor(s / 60));
                    if mod(s, 60) > 0, left = sprintf('%s %d s', left, mod(s, 60)); end
                    left = [left ' left'];
                end
            end
            t = sprintf(['Checking where the reconstruction recording sits against %d other recordings in this ' ...
                'folder (%d of %d, %s). Cancel skips this check.'], n, k, n, left);
        end

        function k = file_key(path)
            %% A recording's identity for the caches: its path, size and modification time ('' when not there)
            k = '';
            path = char(path);
            if isempty(path), return; end
            if isfolder(path)
                d = dir(path);
                k = sprintf('%s|folder|%d|%.6f', path, numel(d), max([d.datenum 0]));
            elseif isfile(path)
                d = dir(path);
                k = sprintf('%s|%d|%.6f', path, d.bytes, d.datenum);
            end
        end

        function [s, hw] = summary_of(path, cmd)
            %% The summary (summarise) of a recording, read once per MATLAB session and file version
            % cmd (optional): 'stats' returns the number of frames read so
            % far (s; hw []), 'clear' empties this cache and the pair cache.
            persistent cache reads
            if isempty(cache), cache = containers.Map(); reads = 0; end
            if nargin > 1
                if strcmp(cmd, 'clear')
                    cache = containers.Map();
                    reads = 0;
                    rabbit_fov_position.pair_cache('clear');
                end
                s = reads;
                hw = [];
                return;
            end
            k = rabbit_fov_position.file_key(path);
            if ~isempty(k) && isKey(cache, k)
                v = cache(k);
                s = v.s;
                hw = v.hw;
                return;
            end
            st = rabbit_fov_position.sample_frames(path);
            reads = reads + size(st, 3);
            s = rabbit_fov_position.summarise(st);
            hw = [size(st, 1) size(st, 2)];
            if ~isempty(k), cache(k) = struct('s', s, 'hw', hw); end
        end

        function est = pair_cache(key, est)
            %% Measurements kept for the MATLAB session, by the two recordings' keys
            % pair_cache(key) returns the kept one ([] if none);
            % pair_cache(key, est) keeps one; pair_cache('clear') empties it.
            persistent kept
            if isempty(kept), kept = containers.Map(); end
            if strcmp(key, 'clear')
                kept = containers.Map();
                est = [];
                return;
            end
            if nargin > 1
                kept(key) = est;
                return;
            end
            est = [];
            if isKey(kept, key), est = kept(key); end
        end

        function est = pair(ka, A, a_hw, kb, B, b_hw, header, quick)
            %% measure_summaries of a in b, kept by the recordings' keys (not kept when a key is '')
            % quick (optional): as measure_summaries; a full measurement
            % already kept serves a quick request too
            if nargin < 8, quick = false; end
            key = sprintf('%s>%s>%s', ka, kb, mat2str(header));
            if ~isempty(ka) && ~isempty(kb)
                est = rabbit_fov_position.pair_cache(key);
                if isempty(est) && quick, est = rabbit_fov_position.pair_cache([key '>quick']); end
                if ~isempty(est), return; end
            end
            est = rabbit_fov_position.measure_summaries(A, B, a_hw, b_hw, header, quick);
            if quick, key = [key '>quick']; end
            if ~isempty(ka) && ~isempty(kb), rabbit_fov_position.pair_cache(key, est); end
        end

        function l = link(ka, A, a_hw, pa, kb, B, b_hw, pb)
            %% [row column score usable] of recording a in recording b, from either direction when kept
            % usable: the score is MIN_SCORE or more and the position is
            % trusted, or comes from a prior the images moved by at most
            % REFINE_MAX px (an image-search match, or a prior moved
            % further, says too little to check another position with). A
            % route is measured quickly (no runner-up, so never trusted by
            % itself) unless a full measurement of the pair is kept.
            back = [];
            if ~isempty(ka) && ~isempty(kb)
                bk = sprintf('%s>%s>%s', kb, ka, mat2str(rabbit_fov_position.header_offset(pb, pa)));
                back = rabbit_fov_position.pair_cache(bk);
                if isempty(back), back = rabbit_fov_position.pair_cache([bk '>quick']); end
            end
            if ~isempty(back)
                e = back;
                p = -[e.off e.cols_off];
            else
                e = rabbit_fov_position.pair(ka, A, a_hw, kb, B, b_hw, rabbit_fov_position.header_offset(pa, pb), true);
                p = [e.off e.cols_off];
            end
            moved = Inf;
            if ~isempty(e.prior), moved = max(abs(e.refinement)); end
            ok = isfinite(e.ncc) && e.ncc >= rabbit_fov_position.MIN_SCORE && ...
                (e.trusted || moved <= rabbit_fov_position.REFINE_MAX);
            l = [p e.ncc ok];
        end

        function [paths, skipped] = folder_members(om_path, rec_path, exclude, n)
            %% Other recordings of the same scene to check a line-up against
            % Files (.fits, .fit, .tif, .tiff) directly in the optical
            % mapping recording's folder and, when it differs, the
            % reconstruction recording's folder; not those two, nor the
            % paths in exclude (the loaded calibration recording). Left
            % out as calibration recordings, which show a target and share
            % no scene with the heart: anything under a folder named
            % calibration (cut folders are folders and are not listed
            % either). Kept: the same binning as the optical mapping
            % recording, nearest in acquisition time first (FITS FRAME or
            % DATE, else the file time), at most n.
            % skipped: one phrase per reason, e.g. '1 under a calibration folder'.
            skipped = {};
            om_path = char(om_path); rec_path = char(rec_path);
            folders = {};
            if ~isempty(om_path), folders{end + 1} = fileparts(om_path); end
            if ~isempty(rec_path)
                rf = rec_path;
                if isfile(rec_path), rf = fileparts(rec_path); end
                if ~any(strcmp(folders, rf)), folders{end + 1} = rf; end
            end
            own = [{om_path, rec_path}, cellstr(exclude)];
            cand = {};
            for f = 1:numel(folders)
                if isempty(folders{f}) || ~isfolder(folders{f}), continue; end
                d = dir(folders{f});
                d = d(~[d.isdir]);
                for k = 1:numel(d)
                    [~, ~, ext] = fileparts(d(k).name);
                    if ~any(strcmpi(ext, {'.fits', '.fit', '.tif', '.tiff'})), continue; end
                    p = fullfile(d(k).folder, d(k).name);
                    if any(cellfun(@(x) ~isempty(x) && rabbit_stack_io.same_file(x, p), own)), continue; end
                    cand{end + 1} = p; %#ok<AGROW>
                end
            end
            cand = unique(cand, 'stable');
            is_cal = cellfun(@(p) any(strcmpi(regexp(fileparts(p), '[\\/]', 'split'), 'calibration')), cand);
            if any(is_cal), skipped{end + 1} = sprintf('%d under a calibration folder', nnz(is_cal)); end
            cand = cand(~is_cal);
            bins = rabbit_stack_io.read_binning(om_path);
            same = true(size(cand));
            for k = 1:numel(cand)
                b = rabbit_stack_io.read_binning(cand{k});
                same(k) = ~(all(isfinite(bins)) && all(isfinite(b)) && ~isequal(bins, b));
            end
            if any(~same), skipped{end + 1} = sprintf('%d of another binning', nnz(~same)); end
            cand = cand(same);
            t0 = rabbit_fov_position.acquired(om_path);
            dt = cellfun(@(p) abs(rabbit_fov_position.acquired(p) - t0), cand);
            [~, o] = sort(dt);
            cand = cand(o);
            if numel(cand) > n
                skipped{end + 1} = sprintf('%d further away in time', numel(cand) - n);
                cand = cand(1:n);
            end
            paths = cand;
        end

        function t = acquired(path)
            %% When a recording was made (seconds): its FITS FRAME or DATE, else the file time; NaN when unknown
            t = NaN;
            try
                [~, ~, ext] = fileparts(char(path));
                if any(strcmpi(ext, {'.fits', '.fit'}))
                    kw = fitsinfo(char(path)).PrimaryData.Keywords;
                    names = strtrim(kw(:, 1));
                    for key = {'FRAME', 'DATE'}
                        v = kw(strcmpi(names, key{1}), 2);
                        if ~isempty(v) && ischar(v{1})
                            n = sscanf(strrep(strrep(v{1}, 'T', ' '), ':', ' '), '%d-%d-%d %d %d %f')';
                            if numel(n) >= 6
                                t = posixtime(datetime(n(1:6)));
                                return;
                            end
                        end
                    end
                end
                d = dir(char(path));
                if isscalar(d), t = posixtime(datetime(d.datenum, 'ConvertFrom', 'datenum')); end
            catch
                t = NaN;
            end
        end

        function [est, cc] = assess(om_st, om_path, rec_path, exclude, n_loaded, fig)
            %% The optical mapping frames' position in a reconstruction recording, checked against the folder
            % om_st: frames of the optical mapping recording (rows as
            % stored); om_path: its file ('' when not known); rec_path:
            % the reconstruction recording; exclude: paths that are not
            % members (the loaded calibration recording); n_loaded: the
            % frames of the optical mapping recording loaded, for the cache.
            % Each other recording of the scene (folder_members) gives a
            % second route: optical mapping in it, and it in the
            % reconstruction recording. When a route lands more than
            % CLOSURE_TOL px away the position is no longer trusted (its
            % value is not changed). cc: n (routes used), names, via (one
            % row per route), disagree, implied (the routes' median when
            % they agree among themselves within CLOSURE_TOL px, else
            % []), skipped (why recordings were left out), cancelled and
            % text (for History). Each other recording is measured against
            % the optical mapping and the reconstruction recordings only.
            % fig (optional): a figure for a progress dialog with Cancel;
            % Cancel keeps the position's own verdict. No check is made
            % when the position is a prior the images did not move, with a
            % margin of SKIP_MARGIN or more.
            if nargin < 4, exclude = {}; end
            if nargin < 5, n_loaded = size(om_st, 3); end
            if nargin < 6, fig = []; end
            O = rabbit_fov_position.summarise(om_st);
            o_hw = [size(om_st, 1) size(om_st, 2)];
            ko = rabbit_fov_position.file_key(om_path);
            if ~isempty(ko), ko = sprintf('%s|%d frames', ko, n_loaded); end
            [R, r_hw] = rabbit_fov_position.summary_of(rec_path);
            kr = rabbit_fov_position.file_key(rec_path);
            est = rabbit_fov_position.pair(ko, O, o_hw, kr, R, r_hw, rabbit_fov_position.header_offset(om_path, rec_path));
            cc = struct('n', 0, 'names', {{}}, 'via', zeros(0, 2), 'disagree', false, 'implied', [], ...
                'skipped', '', 'cancelled', false, 'text', '');
            if est.trusted && ~isempty(est.prior) && all(est.refinement == 0) && ...
                    est.margin >= rabbit_fov_position.SKIP_MARGIN
                cc.text = sprintf(['cross-check not needed: the position is exactly the %s, with a margin of %.2f ' ...
                    'over the next best place'], est.hypothesis, est.margin);
                return;
            end
            [paths, skipped] = rabbit_fov_position.folder_members(om_path, rec_path, exclude, ...
                rabbit_fov_position.MAX_MEMBERS);
            dlg = [];
            if ~isempty(fig) && ~isempty(paths)
                dlg = uiprogressdlg(fig, 'Title', 'Line up the reconstruction recording', 'Cancelable', 'on', ...
                    'Message', rabbit_fov_position.progress_text(1, numel(paths), []), 'Value', 0);
                closer = onCleanup(@() close(dlg));
            end
            n_bad = 0;
            took = [];   % seconds each member took, for the time left
            started = [];
            for p = 1:numel(paths)
                if ~isempty(started), took(end + 1) = toc(started); end %#ok<AGROW>
                started = tic;
                if ~isempty(dlg)
                    if dlg.CancelRequested
                        cc.cancelled = true;
                        break;
                    end
                    dlg.Message = rabbit_fov_position.progress_text(p, numel(paths), took);
                    dlg.Value = (p - 1) / numel(paths);
                end
                try
                    [M, m_hw] = rabbit_fov_position.summary_of(paths{p});
                catch
                    n_bad = n_bad + 1;   % not readable
                    continue;
                end
                if ~any(arrayfun(@(g) nnz(g.mask) >= 256, M))
                    n_bad = n_bad + 1;   % too few still pixels
                    continue;
                end
                km = rabbit_fov_position.file_key(paths{p});
                l1 = rabbit_fov_position.link(ko, O, o_hw, om_path, km, M, m_hw, paths{p});
                l2 = rabbit_fov_position.link(km, M, m_hw, paths{p}, kr, R, r_hw, rec_path);
                if l1(4) && l2(4)
                    cc.via(end + 1, :) = l1(1:2) + l2(1:2);
                    [~, nm, ex] = fileparts(paths{p});
                    cc.names{end + 1} = [nm ex];
                end
            end
            if cc.cancelled
                cc.via = zeros(0, 2);
                cc.names = {};
                cc.text = 'cross-check cancelled; position not checked against other recordings';
                return;
            end
            if n_bad > 0, skipped{end + 1} = sprintf('%d not readable or without enough still pixels', n_bad); end
            cc.skipped = strjoin(skipped, ', ');
            cc.n = size(cc.via, 1);
            if cc.n == 0
                cc.text = 'no other recordings to check against';
            else
                cc.text = sprintf('checked against %s in this folder', ...
                    rabbit_stack_io.count_words(cc.n, 'other recording', 'other recordings'));
                if max(range(cc.via, 1)) <= rabbit_fov_position.CLOSURE_TOL
                    cc.implied = round(median(cc.via, 1));
                end
                if isfinite(est.ncc)
                    cc.disagree = any(any(abs(cc.via - [est.off est.cols_off]) > rabbit_fov_position.CLOSURE_TOL, 2));
                end
            end
            if cc.disagree
                cc.text = [cc.text ', which put it elsewhere, so the app asked'];
                if est.trusted
                    est.trusted = false;
                    if isempty(cc.implied)
                        est.why = 'the other recordings in this folder do not agree with it';
                    else
                        est.why = sprintf('the other recordings in this folder put it %d px down and %d px right', ...
                            cc.implied(1), cc.implied(2));
                    end
                end
            end
            if ~isempty(cc.skipped)
                cc.text = sprintf('%s (left out: %s)', cc.text, cc.skipped);
            end
        end

        function [res, est] = line_up(main, fig, which, stack)
            %% The region dialog's line-up of a reconstruction or calibration recording with the optical mapping one
            % main: the main app (data, file_info, history_field); fig:
            % the dialog's figure; which: 'reconstruction' or
            % 'calibration'; stack: from rabbit_stack_io.load_stack_preview.
            % A reconstruction recording shows the heart, as the optical
            % mapping one does: its position is measured (frames of the
            % app's optical mapping stack against frames of the file) and
            % the user is asked when the app is not sure. A calibration
            % recording shows a target, not the heart, so it is placed by
            % rule (place_calibration). One History line either way.
            % res as ask_om_position. Binning is checked by the caller.
            H = main.data.height;
            W = main.data.width;
            try
                om_path = fullfile(main.file_info.path, main.file_info.file);
            catch
                om_path = '';
            end
            est = [];
            if strcmp(which, 'calibration')
                res = rabbit_fov_position.place_calibration(main, fig, stack, om_path);
                return;
            end
            % The app shows FITS recordings upside down (flip(fitsread, 1))
            % but this class keeps the rows as stored, so the OM frames are
            % flipped back to compare like with like; the offset is then
            % in the stored row order, as the cut and the reprojection expect.
            cc = [];
            if ~isempty(main.data.image_stack)
                om_st = rabbit_fov_position.sample_stack(main.data.image_stack);
                if isfield(main.file_info, 'type') && strcmpi(main.file_info.type, '.fits')
                    om_st = flip(om_st, 1);
                end
                exclude = {};
                if isfield(main.data, 'calibration_source') && ~isempty(main.data.calibration_source)
                    exclude = {char(main.data.calibration_source)};
                end
                try
                    [est, cc] = rabbit_fov_position.assess(om_st, om_path, stack.source, exclude, ...
                        size(main.data.image_stack, 3), fig);
                catch
                    est = [];   % not measurable: asked below as untrusted
                end
            end
            % A calibration recording of this one's size loaded before may
            % lend its placement: the same area of interest is the usual case
            d = main.data;
            alt = [];
            if isfield(d, 'calibration_loaded') && d.calibration_loaded && isfield(d, 'calibration_mip') && ...
                    isequal(size(d.calibration_mip), [stack.height stack.width])
                m = [];
                if isfield(d, 'calibration_fov_mapping'), m = d.calibration_fov_mapping; end
                if ~isempty(m) && isstruct(m)
                    m.provenance = sprintf('taken from the calibration recording (same frame size): %s', m.provenance);
                    m.position_source = 'assumed';
                    m.follows = 'calibration';   % kept in step with that recording (Load ROI JSON)
                end
                alt = struct('label', 'Same area as the calibration recording', 'mapping', m, ...
                    'note', ['It has the size of the calibration recording loaded before: if both were recorded with ' ...
                    'the same area of interest, it lines up as that one does.']);
            end
            % The other recordings in the folder: when they put it elsewhere
            % the user is asked, with their value filled in when they agree
            extra = [];
            if isstruct(cc) && cc.disagree
                extra = struct('other', 'the other recordings in this folder', 'via', cc.implied, 'agree', false);
            end
            res = rabbit_fov_position.ask_om_position(fig, which, [H W], [stack.height stack.width], est, alt, extra);
            if isstruct(cc), res.check = cc.text; end
            if res.ok
                rabbit_fov_position.history(main, rabbit_fov_position.history_line(which, res, est));
            end
        end

        function res = place_calibration(main, fig, stack, om_path)
            %% A calibration recording placed by rule: it shows a target, not the heart, so no image can check it
            % Of the reconstruction recording's size: its placement (the
            % same area of interest). Of another size: the headers'
            % position when they give one, else the same centre. The user
            % sees the rule and can type the shift instead. res as
            % ask_om_position (how 'rule' or 'typed').
            H = main.data.height;
            W = main.data.width;
            hw = [stack.height stack.width];
            d = main.data;
            res = struct('ok', false, 'mapping', [], 'how', '', 'note', '');
            if isfield(d, 'reconstruction_loaded') && d.reconstruction_loaded && isfield(d, 'reconstruction_mip') && ...
                    isequal(size(d.reconstruction_mip), hw)
                m = [];
                if isfield(d, 'reconstruction_fov_mapping'), m = d.reconstruction_fov_mapping; end
                off = [0 0];
                if ~isempty(m) && isstruct(m)
                    off = [m.om_window_in_rec.off, rabbit_cut_tiffs.cols_off_of(m)];
                    m.provenance = sprintf(['taken from the reconstruction recording (same frame size; not checked ' ...
                        'against images: no shared scene): %s'], m.provenance);
                    m.position_source = 'assumed';
                    m.follows = 'reconstruction';   % kept in step with that recording (Load ROI JSON)
                end
                rule = 'the reconstruction recording''s placement (same area)';
                label = 'Same area as the reconstruction recording';
            else
                off = rabbit_fov_position.header_offset(om_path, stack.source);
                rule = 'the header position';
                if isempty(off)
                    off = fix((hw - [H W]) / 2);
                    rule = 'same centre';
                end
                m = [];
                if ~isequal(hw, [H W]) || any(off ~= 0)
                    m = rabbit_fov_position.mapping(off(1), off(2), [H W], 'assumed', NaN, sprintf(['placed by %s ' ...
                        'when the calibration stack was loaded; not checked against images (no shared scene)'], rule));
                    m.position_hypothesis = rule;
                end
                label = 'Use it';
            end
            title = 'Line up the calibration recording';
            msg = sprintf(['The calibration recording shows the target, not the heart, so the app cannot check its ' ...
                'position on the images. It is placed by %s: the optical mapping image starts %d px down and %d px ' ...
                'right in it.'], rule, off(1), off(2));
            while true
                answer = uiconfirm(fig, msg, title, 'Options', {label, 'Enter the shift...', 'Cancel'}, ...
                    'DefaultOption', 1, 'CancelOption', 3, 'Icon', 'info');
                switch answer
                    case label
                        res.mapping = m;
                        res.ok = true;
                        res.how = 'rule';
                        rabbit_fov_position.history(main, sprintf(['Calibration recording placed by %s; not checked ' ...
                            'against images (no shared scene): the optical mapping image starts %d px down and %d px ' ...
                            'right in it.'], rule, off(1), off(2)));
                        return;
                    case 'Enter the shift...'
                        rc = rabbit_fov_position.ask_typed(fig, title, ...
                            rabbit_fov_position.shift_prompts('the optical mapping image', 'calibration'), ...
                            {num2str(off(1)), num2str(off(2))});
                        if isempty(rc), continue; end
                        if startsWith(rabbit_stack_io.overlap_text(H, W, hw(1), hw(2), rc(1), rc(2)), 'no part')
                            uialert(fig, ['With that shift the optical mapping image lies outside the calibration ' ...
                                'recording, so no region could be cut from it.'], 'Shift not used');
                            continue;
                        end
                        res.mapping = rabbit_fov_position.mapping(rc(1), rc(2), [H W], 'typed', NaN, ...
                            sprintf(['typed in by the user when the calibration stack was loaded: the optical mapping ' ...
                            'image starts %d pixels down and %d right of the calibration image''s top-left (row order ' ...
                            'stored in the files)'], rc(1), rc(2)));
                        res.ok = true;
                        res.how = 'typed';
                        rabbit_fov_position.history(main, rabbit_fov_position.history_line('calibration', res, []));
                        return;
                    otherwise
                        return;   % Cancel
                end
            end
        end

        function res = ask_om_position(fig, which, om_hw, other_hw, est, alt, extra)
            %% How the optical mapping recording lines up with another one, as the user accepts it
            % fig: the dialog's figure; which: 'reconstruction' or
            % 'calibration'; est: from measure (OM frames as a, the other
            % recording as b; [] when it could not be measured).
            % res.ok: false when the user cancelled; res.mapping: [] when
            % the two line up as they are, else an offset mapping with
            % position_source 'measured' or 'typed', match_score,
            % position_hypothesis and confidence; res.how: 'measured',
            % 'chosen' (one of the offered places), 'typed', 'same', 'alt'
            % or ''; res.note: what was offered, for History.
            % When the app is not sure it offers its two best places, each
            % with where it came from, and fills the typed shift with the
            % value the other recordings imply, else as suggested says.
            % alt (optional): struct label, mapping, note: another
            % loaded recording of the same frame size whose alignment can be
            % reused; offered first when the app is not sure of its own
            % measurement.
            % extra (optional): struct other (in words, e.g. 'the other
            % heart recordings'), via, agree: the position the other
            % recordings imply; when it disagrees the user is asked and it
            % is filled in.
            if nargin < 6, alt = []; end
            if nargin < 7, extra = []; end
            res = struct('ok', false, 'mapping', [], 'how', '', 'note', '');
            same_size = isequal(om_hw, other_hw);
            measured = isstruct(est) && isfinite(est.ncc);
            trusted = measured && est.trusted;
            closes = isstruct(extra) && ~isempty(extra);
            if closes && ~extra.agree
                trusted = false;   % the routes disagree: ask
            end
            if trusted && same_size && est.off == 0 && est.cols_off == 0
                res.ok = true;   % they line up, measured
                res.how = 'same';
                return;
            end
            title = sprintf('Line up the %s recording', which);
            cands = struct('source', {}, 'off', {}, 'score', {});
            labels = {};
            prefill_off = [];
            if measured
                prefill_off = [est.off est.cols_off];
            end
            while true
                if trusted
                    msg = sprintf(['The %s recording and the optical mapping recording show different parts of ' ...
                        'the camera image. The app found where they overlap (%s), and is sure of it.'], which, ...
                        rabbit_fov_position.hypothesis_text(est));
                    over = rabbit_stack_io.overlap_text(om_hw(1), om_hw(2), other_hw(1), other_hw(2), est.off, est.cols_off);
                    if ~startsWith(over, 'the whole')
                        msg = [msg ' Only part of the optical mapping image is in the ' which ' recording, so the ' ...
                            'regions must stay inside that part (the ROI editor outlines it).'];
                    end
                    if closes
                        msg = [msg sprintf(' Going through %s gives the same place.', extra.other)];
                    end
                    msg = [msg ' Use it?'];
                    options = {'Use it', 'Enter the shift...', 'Cancel'};
                    default = 1;
                    icon = 'question';
                else
                    if measured && isfield(est, 'candidates') && ~isempty(est.candidates)
                        cands = est.candidates;
                    elseif measured
                        cands = struct('source', 'images', 'off', [est.off est.cols_off], 'score', est.ncc);
                    end
                    labels = arrayfun(@(c) sprintf('%s: (%d, %d)', c.source, c.off(1), c.off(2)), cands, ...
                        'UniformOutput', false);
                    [labels, keep] = unique(labels, 'stable');
                    cands = cands(keep);
                    if measured, prefill_off = rabbit_fov_position.suggested(est); end
                    if isempty(cands)
                        msg = sprintf('The app could not compare the %s recording with the optical mapping recording.', which);
                    else
                        words = arrayfun(@(c) sprintf('%s: %d px down, %d px right (score %.2f)', c.source, ...
                            c.off(1), c.off(2), c.score), cands, 'UniformOutput', false);
                        msg = sprintf('The app could not decide between these. Choose or type the shift. %s.', ...
                            strjoin(words, '; '));
                        if ~isempty(est.why), msg = [msg sprintf(' Why: %s.', est.why)]; end
                    end
                    if closes && ~extra.agree && ~isempty(extra.via)
                        prefill_off = extra.via;
                        msg = [msg sprintf([' Going through %s, it starts %d px down and %d px right; that is ' ...
                            'filled in when you enter the shift.'], extra.other, extra.via(1), extra.via(2))];
                    elseif closes && ~extra.agree && ~contains(msg, extra.other)
                        msg = [msg sprintf(' %s do not agree with it.', [upper(extra.other(1)) extra.other(2:end)])];
                    end
                    options = [reshape(labels, 1, []), {'Enter the shift...'}];
                    if same_size
                        msg = [msg ' The two are the same size: they are taken to line up unless you choose or ' ...
                            'enter a shift.'];
                        options = [options {'They line up'}]; %#ok<AGROW>
                    end
                    options = [options {'Cancel'}]; %#ok<AGROW>
                    default = find(strcmp(options, 'Enter the shift...'));
                    if same_size, default = find(strcmp(options, 'They line up')); end
                    icon = 'warning';
                end
                if isstruct(alt) && ~trusted
                    msg = sprintf('%s %s', msg, alt.note);
                    options = [{alt.label}, options(~strcmp(options, 'They line up'))];
                    default = 1;
                elseif isstruct(alt)
                    % A sure measurement is offered first; the other
                    % recording's position stays on offer, and when the
                    % two disagree the message says so
                    ao = [0 0];
                    if isstruct(alt.mapping)
                        ao = [alt.mapping.om_window_in_rec.off, rabbit_cut_tiffs.cols_off_of(alt.mapping)];
                    end
                    if any(abs(ao - [est.off est.cols_off]) > 1)
                        msg = [msg sprintf([' Note: %s, of the same size, was lined up %d px further down and %d px ' ...
                            'further right; if both were recorded with the same area of interest, one of them is wrong: ' ...
                            'check it in the ROI editor''s colour view.'], lower(strrep(alt.label, 'Same area as the ', '')), ...
                            ao(1) - est.off, ao(2) - est.cols_off)];
                    end
                    options = [options(1:end - 1), {alt.label}, options(end)];
                end
                answer = uiconfirm(fig, msg, title, 'Options', options, ...
                    'DefaultOption', default, 'CancelOption', numel(options), 'Icon', icon);
                if isstruct(alt) && strcmp(answer, alt.label)
                    res.mapping = alt.mapping;
                    res.ok = true;
                    res.how = 'alt';
                    return;
                end
                pick = find(strcmp(labels, answer), 1);
                if ~isempty(pick)
                    c = cands(pick);
                    res.note = strjoin(labels, ' and ');
                    res.mapping = rabbit_fov_position.mapping(c.off(1), c.off(2), om_hw, 'measured', c.score, ...
                        sprintf(['chosen by the user when the %s stack was loaded, from the places the app could not ' ...
                        'decide between (%s): row offset %d, column offset %d (%s; score %.3f; offsets in the row ' ...
                        'order stored in the files)'], which, res.note, c.off(1), c.off(2), c.source, c.score), est);
                    res.mapping.position_hypothesis = sprintf('%s, chosen by the user', c.source);
                    res.ok = true;
                    res.how = 'chosen';
                    return;
                end
                switch answer
                    case 'Use it'
                        res.mapping = rabbit_fov_position.mapping(est.off, est.cols_off, om_hw, 'measured', est.ncc, ...
                            sprintf(['measured when the %s stack was loaded: the static structure of up to %d ' ...
                            'frames of each recording matches at row offset %d, column offset %d (%s; score %.3f; ' ...
                            'margin %.3f over the next best place%s; offsets in the row order stored in the files)'], ...
                            which, rabbit_fov_position.N_FRAMES, est.off, est.cols_off, ...
                            rabbit_fov_position.hypothesis_text(est), est.ncc, est.margin, ...
                            rabbit_fov_position.runner_up_text(est)), est);
                        res.ok = true;
                        res.how = 'measured';
                        return;
                    case 'They line up'
                        res.ok = true;
                        res.how = 'same';
                        return;
                    case 'Enter the shift...'
                        prefill = {'', ''};
                        if ~isempty(prefill_off), prefill = {num2str(prefill_off(1)), num2str(prefill_off(2))}; end
                        rc = rabbit_fov_position.ask_typed(fig, title, ...
                            rabbit_fov_position.shift_prompts('the optical mapping image', which), prefill);
                        if isempty(rc), continue; end   % back to the question
                        over = rabbit_stack_io.overlap_text(om_hw(1), om_hw(2), other_hw(1), other_hw(2), rc(1), rc(2));
                        if startsWith(over, 'no part')
                            uialert(fig, sprintf(['With that shift the optical mapping image lies outside the %s ' ...
                                'recording, so no region could be cut from it.'], which), 'Shift not used');
                            continue;
                        end
                        score = NaN;
                        if measured, score = est.ncc; end
                        res.mapping = rabbit_fov_position.mapping(rc(1), rc(2), om_hw, 'typed', score, ...
                            sprintf(['typed in by the user when the %s stack was loaded: the optical mapping image ' ...
                            'starts %d pixels down and %d right of the %s image''s top-left (row order stored in ' ...
                            'the files)'], which, rc(1), rc(2), which));
                        res.ok = true;
                        res.how = 'typed';
                        return;
                    otherwise
                        return;   % Cancel
                end
            end
        end

        function t = runner_up_text(est)
            %% '; next best ...' for the record, or '' when there was none
            t = '';
            if isstruct(est) && isfield(est, 'runner_up') && all(isfinite(est.runner_up))
                t = sprintf('; next best at row offset %d, column offset %d, score %.3f', est.runner_up(1), ...
                    est.runner_up(2), est.runner_up(3));
            end
        end

        function t = history_line(which, res, est)
            %% One History line on how a recording was lined up
            what = [upper(which(1)) which(2:end) ' recording'];
            m = res.mapping;
            if isempty(m) || ~isstruct(m)
                t = sprintf('%s lined up with the optical mapping image as it is (same frame).', what);
                if isfield(res, 'check') && ~isempty(res.check)
                    t = sprintf('%s %s%s.', t, upper(res.check(1)), res.check(2:end));
                end
                return;
            end
            pos = sprintf('the optical mapping image starts %d px down and %d px right in it', ...
                m.om_window_in_rec.off, rabbit_cut_tiffs.cols_off_of(m));
            switch res.how
                case 'measured'
                    t = sprintf('%s lined up: %s (%s; confidence %.2f, the margin over the next best place).', ...
                        what, pos, rabbit_fov_position.hypothesis_text(est), est.margin);
                case 'chosen'
                    t = sprintf('%s lined up: %s (chosen by the user between %s; the app could not decide).', ...
                        what, pos, res.note);
                case 'typed'
                    t = sprintf('%s lined up: %s (typed in).', what, pos);
                otherwise
                    t = sprintf('%s lined up: %s (as the %s recording, same frame size).', what, pos, m.follows);
            end
            if isfield(res, 'check') && ~isempty(res.check)
                t = sprintf('%s %s%s.', t, upper(res.check(1)), res.check(2:end));
            end
        end

        function history(main, line)
            %% Add a line to the main app's History, if it has one
            try
                main.history_field.Value{length(main.history_field.Value) + 1, 1} = line;
            catch
                % a test double without a History tab
            end
        end

        function p = shift_prompts(what, which)
            %% The two questions for a shift typed in: down and right, in pixels
            % what is shifted inside the image of recording which; down and
            % right as the ROI editor's colour view shows the images (rows
            % as stored in the files)
            p = {sprintf(['Shift down, in pixels: how far below the top of the %s image %s starts (negative if ' ...
                'above). Take it from the areas of interest set in the camera software; the ROI editor''s ' ...
                'colour view shows afterwards whether it lines up.'], which, what), ...
                sprintf('Shift right, in pixels: how far right of the left edge of the %s image it starts (negative if left).', which)};
        end

        function rc = ask_typed(fig, title, prompts, prefill)
            %% Two whole numbers typed in, asked again after a mistake; [] when cancelled
            rc = [];
            while true
                answer = inputdlg(prompts, title, 1, prefill);
                if isempty(answer), return; end
                r = str2double(answer{1});
                c = str2double(answer{2});
                if isfinite(r) && isfinite(c) && r == round(r) && c == round(c)
                    rc = [r c];
                    return;
                end
                uialert(fig, 'Type two whole numbers of pixels, down and right.', 'Shift not used');
                prefill = answer(:)';
            end
        end

        function m = mapping(off, cols_off, om_hw, source, score, provenance, est)
            %% An offset mapping that records how its position was found
            % est (optional): the measurement, whose hypothesis and margin
            % (the confidence) are kept
            m = rabbit_stack_io.offset_mapping(off, cols_off, provenance);
            m.om_window_in_rec.rows = sprintf('%d:%d', off, off + om_hw(1));
            m.om_window_in_rec.cols = sprintf('%d:%d', cols_off, cols_off + om_hw(2));
            m.position_source = source;
            m.match_score = score;
            if nargin >= 7 && isstruct(est)
                m.position_hypothesis = rabbit_fov_position.hypothesis_text(est);
                m.confidence = est.margin;
            end
        end
    end
end
