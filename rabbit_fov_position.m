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
    % the larger margin MIN_MARGIN_FREE.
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
            A = rabbit_fov_position.summarise(a_st, feature);
            B = rabbit_fov_position.summarise(b_st, feature);
            a_hw = [size(a_st, 1) size(a_st, 2)];
            b_hw = [size(b_st, 1) size(b_st, 2)];
            est = [];
            for i = 1:numel(A)
                for j = 1:numel(B)
                    e = rabbit_fov_position.solve(A(i), B(j), a_hw, b_hw, header);
                    if numel(A) > 1 || numel(B) > 1
                        e.method = sprintf('%s; frames lit in turn, groups %d and %d compared', e.method, i, j);
                    end
                    if isempty(est) || (isfinite(e.ncc) && ~(e.ncc <= est.ncc))
                        est = e;
                    end
                end
            end
            est.snapped = false;
            % Where frame b is large enough to hold frame a in a direction
            % but a sticks out by just 1 px, a is put inside: areas of
            % interest usually share an edge, and a box at that edge would
            % otherwise be refused for a pixel
            if est.trusted && b_hw(1) >= a_hw(1) && (est.off == -1 || est.off == b_hw(1) - a_hw(1) + 1)
                est.off = min(max(est.off, 0), b_hw(1) - a_hw(1));
                est.snapped = true;
            end
            if est.trusted && b_hw(2) >= a_hw(2) && (est.cols_off == -1 || est.cols_off == b_hw(2) - a_hw(2) + 1)
                est.cols_off = min(max(est.cols_off, 0), b_hw(2) - a_hw(2));
                est.snapped = true;
            end
        end

        function est = solve(a, b, a_hw, b_hw, header)
            %% The search for one pair of summaries (see measure)
            est = struct('off', 0, 'cols_off', 0, 'ncc', NaN, 'overlap', NaN, 'edge', false, ...
                'hypothesis', '', 'prior', [], 'refinement', [], 'runner_up', [NaN NaN NaN], 'margin', NaN, ...
                'trusted', false, 'snapped', false, 'why', '', ...
                'method', 'median frames, masked normalised cross-correlation (Padfield 2012)');
            fa = a.feature; fb = b.feature;
            ma = a.mask & isfinite(fa); mb = b.mask & isfinite(fb);
            fa(~ma) = 0; fb(~mb) = 0;
            if min([size(fa) size(fb)]) < 16 || nnz(ma) < 256 || nnz(mb) < 256 || ...
                    max(fa(ma)) == min(fa(ma)) || max(fb(mb)) == min(fb(mb))
                est.why = 'the two recordings share too few still pixels to compare';
                return;
            end
            min_share = 0.25 * min(numel(fa), numel(fb));   % frames overlap by at least this many pixels
            min_used = 0.25 * min(nnz(ma), nnz(mb));        % and share at least this many counted pixels
            % Coarse map of every shift on 4 x 4 block means
            f = 4;
            na = rabbit_stack_io.block_mean(double(ma), f);
            nb = rabbit_stack_io.block_mean(double(mb), f);
            ac = rabbit_stack_io.block_mean(fa, f) ./ max(na, eps);
            bc = rabbit_stack_io.block_mean(fb, f) ./ max(nb, eps);
            [cmap, ov] = rabbit_stack_io.masked_ncc(ac, bc, na > 0.5, nb > 0.5);
            frames_c = rabbit_stack_io.masked_ncc_overlap(size(ac), size(bc));
            cmap(frames_c * f * f < min_share | ov * f * f < min_used) = -Inf;
            rows_c = ((1:size(cmap, 1))' - size(ac, 1)) * f;   % 0-based shift of each coarse row
            cols_c = ((1:size(cmap, 2)) - size(ac, 2)) * f;
            score = @(r, k) rabbit_fov_position.score_at(fa, fb, ma, mb, r, k, min_share, min_used);
            % Each prior, refined within its window
            pr = rabbit_fov_position.priors(a_hw, b_hw, header);
            W = rabbit_fov_position.PRIOR_WINDOW;
            found = zeros(0, 3);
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
                    break;
                end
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
            for q = find(isfinite(v(1:min(20, end))))'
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
            if est.trusted
                est.why = '';
            elseif best_v < rabbit_fov_position.MIN_SCORE
                est.why = sprintf('the best match is weak (score %.2f; %.2f or more is needed)', best_v, ...
                    rabbit_fov_position.MIN_SCORE);
            else
                est.why = rabbit_fov_position.unsure_text(est);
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
                t = sprintf('%s, refined by images (%d rows, %d columns)', t, est.refinement(1), est.refinement(2));
            end
        end

        function c = closure(om_in_this, om_in_other, other_in_this)
            %% Do two routes from the optical mapping frame to this recording agree?
            % om_in_this: measured directly; om_in_other + other_in_this:
            % through the other loaded recording. c.via: the second route's
            % position; c.agree: within CLOSURE_TOL px in rows and columns.
            c.via = reshape(om_in_other, 1, 2) + reshape(other_in_this, 1, 2);
            c.agree = all(abs(c.via - reshape(om_in_this, 1, 2)) <= rabbit_fov_position.CLOSURE_TOL);
        end

        function [res, est] = line_up(main, fig, which, stack)
            %% The region dialog's line-up of a reconstruction or calibration recording with the optical mapping one
            % main: the main app (data, file_info, history_field); fig:
            % the dialog's figure; which: 'reconstruction' or
            % 'calibration'; stack: from rabbit_stack_io.load_stack_preview.
            % Measures the position (frames of the app's optical mapping
            % stack against frames of the file), checks it against the
            % other loaded recording when there is one (the two routes must
            % agree), asks the user when it is not sure, and writes one
            % History line. res as ask_om_position. Binning is checked by
            % the caller.
            H = main.data.height;
            W = main.data.width;
            try
                om_path = fullfile(main.file_info.path, main.file_info.file);
            catch
                om_path = '';
            end
            % The app shows FITS recordings upside down (flip(fitsread, 1))
            % but this class keeps the rows as stored, so the OM frames are
            % flipped back to compare like with like; the offset is then
            % in the stored row order, as the cut and the reprojection expect.
            est = [];
            other_st = [];
            if ~isempty(main.data.image_stack)
                om_st = rabbit_fov_position.sample_stack(main.data.image_stack);
                if isfield(main.file_info, 'type') && strcmpi(main.file_info.type, '.fits')
                    om_st = flip(om_st, 1);
                end
                try
                    other_st = rabbit_fov_position.sample_frames(stack.source);
                    est = rabbit_fov_position.measure(om_st, other_st, ...
                        rabbit_fov_position.header_offset(om_path, stack.source));
                catch
                    est = [];   % not measurable: asked below as untrusted
                end
            end
            d = main.data;
            if strcmp(which, 'calibration'), other = 'reconstruction'; else, other = 'calibration'; end
            other_path = '';
            if isfield(d, [other '_loaded']) && d.([other '_loaded'])
                if strcmp(other, 'calibration') && isfield(d, 'calibration_source'), other_path = d.calibration_source; end
                if strcmp(other, 'reconstruction') && isfield(d, 'reconstruction_path'), other_path = d.reconstruction_path; end
            end
            other_map = [];
            if isfield(d, [other '_fov_mapping']), other_map = d.([other '_fov_mapping']); end
            % A recording of another loaded recording's size may reuse its
            % alignment: the same area of interest is the usual case
            alt = [];
            if isfield(d, [other '_loaded']) && d.([other '_loaded']) && isfield(d, [other '_mip']) && ...
                    isequal(size(d.([other '_mip'])), [stack.height stack.width])
                m = other_map;
                if ~isempty(m) && isstruct(m)
                    m.provenance = sprintf('taken from the %s recording (same frame size): %s', other, m.provenance);
                    m.position_source = 'assumed';
                    m.follows = other;   % kept in step with that recording (Load ROI JSON)
                end
                alt = struct('label', sprintf('Same area as the %s recording', other), 'mapping', m, ...
                    'note', sprintf(['It has the size of the %s recording loaded before: if both were recorded with ' ...
                    'the same area of interest, it lines up as that one does.'], other));
            end
            % The second route: the optical mapping frame in the other
            % recording, and the other recording in this one
            extra = [];
            if isstruct(est) && isfinite(est.ncc) && ~isempty(other_path) && ~isempty(other_st)
                try
                    o = [0 0];
                    if isstruct(other_map)
                        o = [other_map.om_window_in_rec.off, rabbit_cut_tiffs.cols_off_of(other_map)];
                    end
                    x = rabbit_fov_position.measure(rabbit_fov_position.sample_frames(other_path), other_st, ...
                        rabbit_fov_position.header_offset(other_path, stack.source));
                    if x.trusted
                        c = rabbit_fov_position.closure([est.off est.cols_off], o, [x.off x.cols_off]);
                        extra = struct('other', other, 'via', c.via, 'agree', c.agree, 'link', x);
                    end
                catch
                    extra = [];
                end
            end
            res = rabbit_fov_position.ask_om_position(fig, which, [H W], [stack.height stack.width], est, alt, extra);
            if res.ok
                rabbit_fov_position.history(main, rabbit_fov_position.history_line(which, res, est));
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
            % 'typed', 'same', 'alt' or ''.
            % The questions are in plain words; the numbers go into the
            % record, and into the fields when the shift is typed in.
            % alt (optional): struct label, mapping, note: another
            % loaded recording of the same frame size whose alignment can be
            % reused; offered first when the app is not sure of its own
            % measurement.
            % extra (optional): struct other, via, agree: the position
            % found through the other loaded recording; when it disagrees
            % with the direct one the user is asked.
            if nargin < 6, alt = []; end
            if nargin < 7, extra = []; end
            res = struct('ok', false, 'mapping', [], 'how', '');
            same_size = isequal(om_hw, other_hw);
            measured = isstruct(est) && isfinite(est.ncc);
            trusted = measured && est.trusted;
            closes = isstruct(extra) && ~isempty(extra);
            if closes && ~extra.agree
                trusted = false;   % two routes disagree: ask
            end
            if trusted && same_size && est.off == 0 && est.cols_off == 0
                res.ok = true;   % they line up, measured
                res.how = 'same';
                return;
            end
            title = sprintf('Line up the %s recording', which);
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
                        msg = [msg sprintf(' The %s recording loaded before agrees.', extra.other)];
                    end
                    msg = [msg ' Use it?'];
                    options = {'Use it', 'Enter the shift...', 'Cancel'};
                    default = 1;
                    icon = 'question';
                else
                    if measured
                        reason = {};
                        if ~isempty(est.why), reason{end + 1} = est.why; end
                        if closes && ~extra.agree
                            reason{end + 1} = sprintf(['through the %s recording loaded before, it would start %d px ' ...
                                'down and %d px right instead'], extra.other, extra.via(1), extra.via(2));
                        end
                        msg = sprintf(['The app''s best estimate is that the optical mapping image starts %d px down ' ...
                            'and %d px right in the %s image (%s), but it is not sure: %s.'], est.off, est.cols_off, ...
                            which, rabbit_fov_position.hypothesis_text(est), strjoin(reason, '; and '));
                        if all(isfinite(est.runner_up)) && ~contains(est.why, 'next best')
                            msg = [msg sprintf(' The next best place is %d px down and %d px right (score %.2f).', ...
                                est.runner_up(1), est.runner_up(2), est.runner_up(3))];
                        end
                        options = {'Use it', 'Enter the shift...'};
                    else
                        msg = sprintf('The app could not compare the %s recording with the optical mapping recording.', which);
                        options = {'Enter the shift...'};
                    end
                    if same_size
                        msg = [msg ' The two are the same size: they are taken to line up unless you use the ' ...
                            'estimate or enter a shift.'];
                        options = [options {'They line up'}];   %#ok<AGROW>
                    else
                        msg = [msg ' Use the estimate, or enter the shift (it starts from the estimate).'];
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
                switch answer
                    case 'Use it'
                        how = 'the app''s best estimate, not sure';
                        if trusted, how = 'sure'; end
                        res.mapping = rabbit_fov_position.mapping(est.off, est.cols_off, om_hw, 'measured', est.ncc, ...
                            sprintf(['measured when the %s stack was loaded (%s): the static structure of up to %d ' ...
                            'frames of each recording matches at row offset %d, column offset %d (%s; score %.3f; ' ...
                            'margin %.3f over the next best place%s; offsets in the row order stored in the files)'], ...
                            which, how, rabbit_fov_position.N_FRAMES, est.off, est.cols_off, ...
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
                        if measured, prefill = {num2str(est.off), num2str(est.cols_off)}; end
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
                return;
            end
            pos = sprintf('the optical mapping image starts %d px down and %d px right in it', ...
                m.om_window_in_rec.off, rabbit_cut_tiffs.cols_off_of(m));
            switch res.how
                case 'measured'
                    sure = '';
                    if ~est.trusted, sure = ', accepted although the app was not sure'; end
                    t = sprintf('%s lined up: %s (%s; confidence %.2f, the margin over the next best place%s).', ...
                        what, pos, rabbit_fov_position.hypothesis_text(est), est.margin, sure);
                case 'typed'
                    t = sprintf('%s lined up: %s (typed in).', what, pos);
                otherwise
                    t = sprintf('%s lined up: %s (as the %s recording, same frame size).', what, pos, m.follows);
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
