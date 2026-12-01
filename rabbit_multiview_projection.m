classdef rabbit_multiview_projection
    %% Multi-view angle-weighted projection of OM views onto a mesh
    % Collin Snitchler
    % 01.12.2026
    % Projects per-view optical mapping maps (activation, conduction
    % velocity speed, OM frames) onto a reconstruction mesh with the COLMAP
    % cameras at each view's native resolution. rabbit_rhythm_reproject.run
    % calls it with Method 'multiview'; it does not use the vendored RHYTHM
    % files.
    %
    % Method lineage: the view assignment of RHYTHM (Gloschat C et al. Sci
    % Rep 2018;8:2921, PMID 29440763) and Laughner JI et al. (Am J Physiol
    % Heart Circ Physiol 2012;303(7):H753-65, PMID 22821993); the cone
    % filtered silhouette edge weight is RHYTHM's.
    %
    % For each view:
    %   - the cameras are the undistorted-workspace pinhole cameras (a
    %     distortion model, if any, is applied with COLMAP's own formula);
    %     a map pixel j is centred at j, the per-view shift [dx dy] is added
    %     and the scale [sv sh] divides about pixel edges, as in
    %     rabbit_rhythm_reproject.rhythm_pred;
    %   - a face is a candidate when it faces the camera (theta, the angle
    %     between its normal and the ray from its centroid to the camera
    %     centre, below 90 degrees), its centroid is inside the view, and it
    %     passes the depth test: the mesh is z-buffered at the view's native
    %     resolution (barycentric fill of every face's bounding box at the
    %     pixel centres) and the face's centroid depth must not lie behind
    %     the farthest of the four pixel centres around it by more than
    %     DepthTolerance times its depth (0.5 % of the camera distance);
    %   - the face's pixels are found by supersampling: n x n equal-area
    %     sub-triangle centroids (n so that samples are at most half a
    %     pixel apart, at most MAX_SAMPLE_LEVEL), each sent through the
    %     camera to its nearest pixel; a face takes the area-weighted mean
    %     of the data pixels it covers and counts only when at least
    %     MIN_MASK_FRACTION of its samples land on the view's tissue mask
    %     (the pixels with data);
    %   - the edge weight is RHYTHM's: the view's silhouette (pixels the
    %     mesh covers that have data) filtered with a cone
    %     (rabbit_mesh_cleanup.conefilt) whose width is
    %     EDGE_FILTER_FRACTION of the view's larger side (16 px on RHYTHM's
    %     100 x 100 grid), read at the face centroid.
    % Blend: a view contributes when theta <= AngleCap and its edge weight
    % is at least the edge threshold (MinEdgeEdge); its weight is
    % cos(theta) times the edge weight, normalised over the contributing
    % views. A face seen only past the angle cap is filled from those views
    % in the same way and is low confidence. Optionally each pixel is
    % weighted by its SNR (upstroke amplitude over baseline noise of the OM
    % frames).
    % All of this is one sparse face x pixel matrix M (pixels of the four
    % views stacked); the activation map, the CV maps and every OM frame
    % are M times the stacked pixels.
    %
    % Classes (rabbit_rhythm_reproject.CLASS_NAMES): 1 DIRECT (one view
    % has at least DIRECT_SHARE of the weight), 2 OVERLAP, 3 EDGE (no
    % contributing view has an edge weight of at least 0.9), 4 low
    % confidence (edge weight below 0.55, seen only past the angle cap, or
    % views disagreeing by more than DisagreeMs), 5 unassigned.

    properties (Constant)
        METHOD_NAME = 'multi-view angle-weighted projection';
        ANGLE_CAP_DEG = 85;          % views past this angle give no value
        DEPTH_TOLERANCE = 0.005;     % depth test, fraction of the face's camera depth
        DISAGREE_MS = 5;             % views further apart than this: low confidence
        DIRECT_SHARE = 0.9;          % one view with this share of the weight: DIRECT
        EDGE_FILTER_FRACTION = 0.16; % cone width over the view's larger side
        MIN_MASK_FRACTION = 0.5;     % share of a face's samples on data pixels
        MAX_SAMPLE_LEVEL = 64;       % at most 64 x 64 samples per face
        CHUNK = 4e6;                 % face-pixel pairs per rasterisation chunk
    end

    methods (Static)

        function op = build(views, cams, pts, cells, centroids, norms, opts)
            %% The projection operator of one mesh and four views
            % views: 1 x nv cell of maps (NaN = no data; the tissue mask is
            % the finite pixels). cams: struct array (camera_from_colmap).
            % pts: vertices, cells: faces (1-based), centroids, norms:
            % outward unit normals, all in the cameras' units. opts: struct
            % with AngleCap, DepthTolerance, MinEdgeEdge, MinEdgeDefault,
            % DisagreeMs, PixelWeights (1 x nv cell or {}).
            % op: struct with M (nF x sum of pixels), the per-view parts,
            % weights, theta, edge weights, flags and timings.
            t0 = tic;
            nv = numel(views);
            nF = size(cells, 1);
            o = rabbit_multiview_projection.defaults(opts);
            theta = nan(nF, nv);
            ledge = zeros(nF, nv);
            cand = false(nF, nv);
            S = cell(1, nv);
            npix = zeros(1, nv);
            vis_depth = false(nF, nv);
            front_all = false(nF, nv);
            for v = 1:nv
                [nr, nc] = size(views{v});
                npix(v) = nr * nc;
                c = cams(v);
                [U, V, Z] = rabbit_multiview_projection.project(c, pts);
                zbuf = rabbit_multiview_projection.zbuffer(U, V, Z, cells, nr, nc);
                [uc, vc, zc] = rabbit_multiview_projection.project(c, centroids);
                ray = c.centre(:)' - centroids;
                ray = ray ./ vecnorm(ray, 2, 2);
                cth = sum(norms .* ray, 2);
                theta(:, v) = acosd(max(-1, min(1, cth)));
                front = cth > 0 & zc > 0;
                front_all(:, v) = front;
                inside = uc >= 0.5 & uc <= nc + 0.5 & vc >= 0.5 & vc <= nr + 0.5;
                % Depth test against the farthest of the four pixel
                % centres around the centroid (a face beside an occluder's
                % outline keeps its own surface's pixel)
                zs = rabbit_multiview_projection.zbuffer_far(zbuf, uc, vc);
                deep = isfinite(zs) & zc > zs + o.DepthTolerance * zc;
                vis = front & inside & ~deep;
                vis_depth(:, v) = vis;
                % Edge weight: cone-filtered silhouette with data
                valid = isfinite(views{v});
                sil = double(isfinite(zbuf) & valid);
                width = max(2, round(o.EdgeFilterFraction * max(nr, nc)));
                cone = rabbit_mesh_cleanup.conefilt(sil, width, 1);
                le = zeros(nF, 1);
                if any(vis)
                    le(vis) = interp2(cone, uc(vis), vc(vis), 'linear', 0);
                end
                ledge(:, v) = le;
                % Pixels of the candidate faces
                Sv = rabbit_multiview_projection.face_pixels(c, pts, cells, find(vis), U, V, nr, nc);
                pw = double(valid);
                if ~isempty(o.PixelWeights) && numel(o.PixelWeights) >= v && ~isempty(o.PixelWeights{v})
                    q = o.PixelWeights{v};
                    q(~isfinite(q) | q < 0) = 0;
                    pw = pw .* q;
                end
                in_frame = full(sum(Sv, 2));
                on_mask = Sv * double(valid(:));
                frac = zeros(nF, 1);
                frac(in_frame > 0) = on_mask(in_frame > 0) ./ in_frame(in_frame > 0);
                cand(:, v) = vis & frac >= o.MinMaskFraction;
                % Rows: area-weighted mean over the data pixels
                Sw = Sv * spdiags(pw(:), 0, npix(v), npix(v));
                den = full(sum(Sw, 2));
                keep = cand(:, v) & den > 0;
                cand(:, v) = keep;
                r = zeros(nF, 1);
                r(keep) = 1 ./ den(keep);
                S{v} = spdiags(r, 0, nF, nF) * Sw;
            end
            t_geom = toc(t0);

            % ---- blend weights ----
            ok_edge = ledge >= o.MinEdgeEdge;
            cosw = cosd(theta);
            within = cand & ok_edge & theta <= o.AngleCap;
            past = cand & ok_edge & theta > o.AngleCap;
            capped_only = ~any(within, 2) & any(past, 2);
            use = within;
            use(capped_only, :) = past(capped_only, :);
            b = zeros(nF, nv);
            b(use) = cosw(use) .* ledge(use);
            sb = sum(b, 2);
            assigned = sb > 0;
            b(assigned, :) = b(assigned, :) ./ sb(assigned);
            b(~assigned, :) = 0;

            % ---- the one matrix ----
            parts = cell(1, nv);
            for v = 1:nv
                parts{v} = spdiags(b(:, v), 0, nF, nF) * S{v};
            end
            M = [parts{:}];

            % ---- per-face record ----
            [share, dom] = max(b, [], 2);
            max_edge = max(ledge .* use, [], 2);
            base = zeros(nF, 1);
            base(assigned & share >= o.DirectShare) = 1;
            base(assigned & share < o.DirectShare) = 2;
            base(assigned & max_edge < o.MinEdgeDirect) = 3;
            low = assigned & (max_edge < o.MinEdgeDefault | capped_only);
            viewi = zeros(nF, nv + 1);
            viewi(:, 1:nv) = double(b > 0);
            last = zeros(nF, 1);
            last(base == 1) = dom(base == 1);
            last(base == 2) = nv + 1;
            last(base == 3) = nv + 2;
            viewi(:, end) = last;

            op = struct();
            op.M = M;
            op.S = S;
            op.npix = npix;
            op.offsets = [0 cumsum(npix)];
            op.sizes = cellfun(@size, views, 'UniformOutput', false);
            op.weights = b;
            op.theta = theta;
            op.ledge = ledge;
            op.candidate = cand;
            op.depth_visible = vis_depth;
            op.front = front_all;
            op.used = use;
            op.assigned = assigned;
            op.capped_only = capped_only;
            op.low_edge = assigned & max_edge < o.MinEdgeDefault;
            op.base_class = base;
            op.low = low;
            op.viewi = viewi;
            op.params = o;
            op.timing = struct('build_s', toc(t0), 'geometry_s', t_geom);
        end

        function x = stack(op, views)
            %% The stacked pixel vector (or matrix, rows x cols x T views) of four views; NaN -> 0
            nv = numel(views);
            T = size(views{1}, 3);
            x = zeros(op.offsets(end), T);
            for v = 1:nv
                d = reshape(double(views{v}), [], T);
                d(~isfinite(d)) = 0;
                x(op.offsets(v) + 1:op.offsets(v + 1), :) = d;
            end
        end

        function [vals, cover] = apply(op, views)
            %% Face values of a quantity on the four views, normalised by its own coverage
            % vals = (M * x) ./ (M * valid): with the map the operator was
            % built from, M * valid is 1 for every assigned face, so this is
            % M * x; a quantity with fewer data pixels (a CV map) is the
            % same blend over the pixels it has. NaN where no data.
            nv = numel(views);
            valid = cell(1, nv);
            for v = 1:nv, valid{v} = double(isfinite(views{v})); end
            num = op.M * rabbit_multiview_projection.stack(op, views);
            cover = op.M * rabbit_multiview_projection.stack(op, valid);
            vals = nan(size(num));
            ok = cover > 1e-9;
            vals(ok) = num(ok) ./ cover(ok);
        end

        function A = per_view(op, views)
            %% Each view's own area-mean value of each face (nF x nv; NaN where the view does not see it)
            nv = numel(views);
            nF = size(op.M, 1);
            A = nan(nF, nv);
            for v = 1:nv
                d = double(views{v}(:));
                ok = isfinite(d);
                d(~ok) = 0;
                num = op.S{v} * d;
                den = op.S{v} * double(ok);
                g = op.candidate(:, v) & den > 1e-9;
                A(g, v) = num(g) ./ den(g);
            end
        end

        function [spread, A] = view_spread(op, views)
            %% Between-view spread of each face: max - min of its contributing views' own values
            A = rabbit_multiview_projection.per_view(op, views);
            Au = A;
            Au(~op.used) = NaN;
            spread = max(Au, [], 2) - min(Au, [], 2);
            spread(sum(isfinite(Au), 2) < 2) = 0;
            spread(~op.assigned) = NaN;
        end

        function cls = classes(op, spread, disagree)
            %% Confidence class 1-5 per face (rabbit_rhythm_reproject.CLASS_NAMES)
            cls = repmat(uint8(5), size(op.base_class));
            cls(op.base_class == 1) = 1;
            cls(op.base_class == 2) = 2;
            cls(op.base_class == 3) = 3;
            bad = op.low;
            if nargin >= 3 && ~isempty(spread) && isfinite(disagree)
                bad = bad | (op.assigned & spread > disagree);
            end
            cls(op.assigned & bad) = 4;
        end

        function q = dir_series(op, cv_views)
            %% The CV direction's inputs in the layout cv_face_directions reads (nF x 3 nv)
            % Per view k: column 3k-2 the face's weight of view k (zero where
            % view k has no CV vector under it), 3k-1 and 3k that weight
            % times view k's mean x and y component over the face.
            nv = numel(cv_views);
            nF = size(op.M, 1);
            q = zeros(nF, 3 * nv);
            for k = 1:nv
                c = cv_views{k};
                ok = all(isfinite(c), 3);
                cx = c(:, :, 1); cy = c(:, :, 2);
                cx(~ok) = 0; cy(~ok) = 0;
                den = op.S{k} * double(ok(:));
                g = op.used(:, k) & den > 1e-9;
                w = zeros(nF, 1);
                w(g) = op.weights(g, k);
                mx = zeros(nF, 1); my = zeros(nF, 1);
                nx = op.S{k} * cx(:);
                ny = op.S{k} * cy(:);
                mx(g) = nx(g) ./ den(g);
                my(g) = ny(g) ./ den(g);
                q(:, 3 * k - 2) = w;
                q(:, 3 * k - 1) = w .* mx;
                q(:, 3 * k) = w .* my;
            end
        end

        function Q = snr_weights(frame_fn, n_t, nv)
            %% Per-pixel SNR of the OM frames: upstroke amplitude over baseline noise
            % frame_fn(t) gives the four views of frame t. Amplitude: the
            % 95th minus the 5th percentile over time; noise: the median
            % absolute frame-to-frame difference / (0.6745 sqrt 2). One
            % pass over the frames is kept in memory per view.
            Q = cell(1, nv);
            fv = frame_fn(1);
            stacks = cell(1, nv);
            for v = 1:nv
                stacks{v} = zeros(numel(fv{v}), n_t, 'single');
            end
            for t = 1:n_t
                if t > 1, fv = frame_fn(t); end
                for v = 1:nv, stacks{v}(:, t) = single(fv{v}(:)); end
            end
            for v = 1:nv
                s = double(stacks{v});
                amp = prctile(s, 95, 2) - prctile(s, 5, 2);
                noise = median(abs(diff(s, 1, 2)), 2, 'omitnan') / (0.6745 * sqrt(2));
                q = amp ./ noise;
                q(~isfinite(q)) = 0;
                Q{v} = reshape(q, size(fv{v}));
            end
        end

        function c = camera_from_colmap(cm, qvec, tvec, unit_scale, shift, scale)
            %% One view's camera: COLMAP intrinsics, pose (unit_scale applied), shift and scale
            p = cm.params;
            c = struct('model', cm.model, 'fx', p(1), 'fy', p(1), 'cx', 0, 'cy', 0, ...
                'k1', 0, 'k2', 0, 'p1', 0, 'p2', 0);
            switch cm.model
                case 'SIMPLE_PINHOLE'
                    c.cx = p(2); c.cy = p(3);
                case 'PINHOLE'
                    c.fy = p(2); c.cx = p(3); c.cy = p(4);
                case 'SIMPLE_RADIAL'
                    c.cx = p(2); c.cy = p(3); c.k1 = p(4);
                case 'RADIAL'
                    c.cx = p(2); c.cy = p(3); c.k1 = p(4); c.k2 = p(5);
                case {'OPENCV', 'FULL_OPENCV'}
                    c.fy = p(2); c.cx = p(3); c.cy = p(4); c.k1 = p(5); c.k2 = p(6);
                    c.p1 = p(7); c.p2 = p(8);
                otherwise
                    error('analyse_om:Reprojection:CameraModel', ...
                        'Camera model %s is not supported by the multi-view projection.', cm.model);
            end
            qw = qvec(1); qx = qvec(2); qy = qvec(3); qz = qvec(4);
            R = [1 - 2 * (qy^2 + qz^2), 2 * (qx * qy - qz * qw), 2 * (qx * qz + qy * qw);
                2 * (qx * qy + qz * qw), 1 - 2 * (qx^2 + qz^2), 2 * (qy * qz - qx * qw);
                2 * (qx * qz - qy * qw), 2 * (qy * qz + qx * qw), 1 - 2 * (qx^2 + qy^2)];
            c.R = R;
            c.t = tvec(:) * unit_scale;
            c.centre = -R' * c.t;
            if nargin < 5 || isempty(shift), shift = [0 0]; end
            if nargin < 6 || isempty(scale), scale = [1 1]; end
            c.shift = double(shift(:)');
            c.scale = double(scale(:)');
        end

        function [u, v, z] = project(c, X)
            %% Map pixel coordinates (1-based, pixel j centred at j) and camera depth of points
            pc = X * c.R' + c.t(:)';
            z = pc(:, 3);
            x = pc(:, 1) ./ z;
            y = pc(:, 2) ./ z;
            if c.k1 ~= 0 || c.k2 ~= 0 || c.p1 ~= 0 || c.p2 ~= 0
                r2 = x .^ 2 + y .^ 2;
                rad = 1 + c.k1 * r2 + c.k2 * r2 .^ 2;
                xd = x .* rad + 2 * c.p1 * x .* y + c.p2 * (r2 + 2 * x .^ 2);
                yd = y .* rad + c.p1 * (r2 + 2 * y .^ 2) + 2 * c.p2 * x .* y;
                x = xd; y = yd;
            end
            % COLMAP pixel k is centred at k + 0.5 (0-based); MATLAB's
            % pixel j at j, so +0.5; then the shift, then the scale about
            % pixel edges
            u = (c.fx * x + c.cx + 0.5 + c.shift(1) - 0.5) / c.scale(2) + 0.5;
            v = (c.fy * y + c.cy + 0.5 + c.shift(2) - 0.5) / c.scale(1) + 0.5;
        end

        function [Jx, Jy] = jacobian(c, X, h)
            %% Gradients of the map pixel x and y of points with respect to the point (central differences, step h)
            n = size(X, 1);
            Jx = zeros(n, 3);
            Jy = zeros(n, 3);
            for a = 1:3
                e = zeros(1, 3);
                e(a) = h;
                [xp, yp] = rabbit_multiview_projection.project(c, X + e);
                [xm, ym] = rabbit_multiview_projection.project(c, X - e);
                Jx(:, a) = (xp - xm) / (2 * h);
                Jy(:, a) = (yp - ym) / (2 * h);
            end
        end

        function zbuf = zbuffer(U, V, Z, cells, nr, nc)

            %% Nearest camera depth of the mesh at every pixel centre (Inf where none)
            % Every face in front of the camera fills its bounding box's
            % pixel centres that lie inside it (barycentric test), with
            % 1/z interpolated (exact under perspective). Vectorised in
            % chunks of face-pixel pairs.
            zbuf = inf(nr * nc, 1);
            u = reshape(U(cells), [], 3); v = reshape(V(cells), [], 3); z = reshape(Z(cells), [], 3);
            ok = all(z > 0, 2);
            x0 = max(1, ceil(min(u, [], 2)));
            x1 = min(nc, floor(max(u, [], 2)));
            y0 = max(1, ceil(min(v, [], 2)));
            y1 = min(nr, floor(max(v, [], 2)));
            ok = ok & x1 >= x0 & y1 >= y0;
            f = find(ok);
            if isempty(f), zbuf = reshape(zbuf, nr, nc); return; end
            bw = x1(f) - x0(f) + 1;
            bh = y1(f) - y0(f) + 1;
            n = bw .* bh;
            edges = [0; cumsum(n)];
            lo = 1;
            while lo <= numel(f)
                hi = find(edges(lo + 1:end) - edges(lo) <= rabbit_multiview_projection.CHUNK, 1, 'last');
                if isempty(hi), hi = lo; else, hi = lo + hi - 1; end
                idx = lo:hi;
                nn = n(idx);
                fi = repelem(idx(:), nn);
                k = (1:sum(nn))' - repelem(edges(idx) - edges(lo), nn) - 1;
                px = x0(f(fi)) + mod(k, bw(fi));
                py = y0(f(fi)) + floor(k ./ bw(fi));
                ff = f(fi);
                ax = u(ff, 1); ay = v(ff, 1);
                bx = u(ff, 2); by = v(ff, 2);
                cx = u(ff, 3); cy = v(ff, 3);
                den = (by - cy) .* (ax - cx) + (cx - bx) .* (ay - cy);
                l1 = ((by - cy) .* (px - cx) + (cx - bx) .* (py - cy)) ./ den;
                l2 = ((cy - ay) .* (px - cx) + (ax - cx) .* (py - cy)) ./ den;
                l3 = 1 - l1 - l2;
                tol = -1e-9;
                in = l1 >= tol & l2 >= tol & l3 >= tol & isfinite(l1) & isfinite(l2);
                iz = l1(in) ./ z(ff(in), 1) + l2(in) ./ z(ff(in), 2) + l3(in) ./ z(ff(in), 3);
                pix = (px(in) - 1) * nr + py(in);
                d = accumarray(pix, 1 ./ iz, [nr * nc 1], @min, Inf);
                zbuf = min(zbuf, d);
                lo = hi + 1;
            end
            zbuf = reshape(zbuf, nr, nc);
        end

        function zs = zbuffer_far(zbuf, uc, vc)
            %% The farthest finite z-buffer depth of the four pixel centres around each point (Inf if none)
            [nr, nc] = size(zbuf);
            zs = -inf(numel(uc), 1);
            xs = [floor(uc) floor(uc) ceil(uc) ceil(uc)];
            ys = [floor(vc) ceil(vc) floor(vc) ceil(vc)];
            for k = 1:4
                x = xs(:, k); y = ys(:, k);
                in = x >= 1 & x <= nc & y >= 1 & y <= nr;
                d = -inf(numel(uc), 1);
                d(in) = zbuf((x(in) - 1) * nr + y(in));
                d(~isfinite(d)) = -inf;
                zs = max(zs, d);
            end
            zs(zs == -inf) = Inf;
        end

        function S = face_pixels(c, pts, cells, faces, U, V, nr, nc)
            %% Supersampled pixel coverage of faces in one view (nF x pixels, rows sum to the share in frame)
            % n x n equal-area sub-triangle centroids per face, n so that
            % samples are at most half a pixel apart; each 3-D sample is
            % sent through the camera to its nearest pixel.
            nF = size(cells, 1);
            if isempty(faces)
                S = sparse(nF, nr * nc);
                return;
            end
            faces = faces(:);
            uu = reshape(U(cells(faces, :)), [], 3); vv = reshape(V(cells(faces, :)), [], 3);
            e = max([hypot(uu(:, 1) - uu(:, 2), vv(:, 1) - vv(:, 2)), ...
                hypot(uu(:, 2) - uu(:, 3), vv(:, 2) - vv(:, 3)), ...
                hypot(uu(:, 3) - uu(:, 1), vv(:, 3) - vv(:, 1))], [], 2);
            lev = min(max(1, ceil(e / 0.5)), rabbit_multiview_projection.MAX_SAMPLE_LEVEL);
            I = cell(0, 1); J = cell(0, 1); W = cell(0, 1);
            for n = unique(lev)'
                fs = faces(lev == n);
                bary = rabbit_multiview_projection.subtriangle_centroids(n);
                ns = size(bary, 1);
                V1 = pts(cells(fs, 1), :); V2 = pts(cells(fs, 2), :); V3 = pts(cells(fs, 3), :);
                nf = numel(fs);
                % Process in blocks so a few large faces cannot exhaust memory
                blk = max(1, floor(rabbit_multiview_projection.CHUNK / ns));
                for a = 1:blk:nf
                    r = a:min(nf, a + blk - 1);
                    P = kron(bary(:, 1), V1(r, :)) + kron(bary(:, 2), V2(r, :)) + kron(bary(:, 3), V3(r, :));
                    [su, sv] = rabbit_multiview_projection.project(c, P);
                    x = round(su); y = round(sv);
                    fi = repmat(fs(r), ns, 1);
                    in = x >= 1 & x <= nc & y >= 1 & y <= nr;
                    I{end + 1, 1} = fi(in); %#ok<AGROW>
                    J{end + 1, 1} = (x(in) - 1) * nr + y(in); %#ok<AGROW>
                    W{end + 1, 1} = repmat(1 / ns, nnz(in), 1); %#ok<AGROW>
                end
            end
            S = sparse(vertcat(I{:}), vertcat(J{:}), vertcat(W{:}), nF, nr * nc);
        end

        function B = subtriangle_centroids(n)
            %% Barycentric centroids of the n^2 equal sub-triangles of a triangle
            [i, j] = meshgrid(0:n - 1, 0:n - 1);
            up = i + j <= n - 1;
            dn = i + j <= n - 2;
            a = [i(up) + 1 / 3; i(dn) + 2 / 3] / n;
            b = [j(up) + 1 / 3; j(dn) + 2 / 3] / n;
            B = [a, b, 1 - a - b];
        end

        function o = defaults(opts)
            %% The projection's settings, with the defaults filled in
            o = struct('AngleCap', rabbit_multiview_projection.ANGLE_CAP_DEG, ...
                'DepthTolerance', rabbit_multiview_projection.DEPTH_TOLERANCE, ...
                'DisagreeMs', rabbit_multiview_projection.DISAGREE_MS, ...
                'DirectShare', rabbit_multiview_projection.DIRECT_SHARE, ...
                'EdgeFilterFraction', rabbit_multiview_projection.EDGE_FILTER_FRACTION, ...
                'MinMaskFraction', rabbit_multiview_projection.MIN_MASK_FRACTION, ...
                'MinEdgeEdge', 0.55, 'MinEdgeDefault', 0.55, 'MinEdgeDirect', 0.9, ...
                'PixelWeights', {{}}, 'SnrWeight', false);
            if nargin < 1 || ~isstruct(opts), return; end
            for f = fieldnames(opts)'
                if isfield(o, f{1}) && ~isempty(opts.(f{1})), o.(f{1}) = opts.(f{1}); end
            end
        end

        function rec = record(op, cls, spread, quantity)
            %% The manifest's record of the method, its settings and what it did
            o = op.params;
            nv = size(op.weights, 2);
            rec = struct();
            rec.name = rabbit_multiview_projection.METHOD_NAME;
            rec.parameters = struct('angle_cap_deg', o.AngleCap, ...
                'depth_tolerance', o.DepthTolerance, ...
                'depth_tolerance_basis', 'fraction of the face''s depth from the camera', ...
                'disagree_ms', o.DisagreeMs, 'direct_share', o.DirectShare, ...
                'edge_filter_fraction', o.EdgeFilterFraction, ...
                'min_mask_fraction', o.MinMaskFraction, 'min_edge_edge', o.MinEdgeEdge, ...
                'min_edge_direct', o.MinEdgeDirect, 'snr_weight', logical(o.SnrWeight), ...
                'sampling', 'supersampled sub-triangle centroids, at most half a pixel apart, nearest pixel', ...
                'visibility', 'front-facing, z-buffer depth test at native resolution, inside the tissue mask', ...
                'weights', 'cos(theta) x edge weight, normalised over the contributing views');
            rec.n_faces = size(op.M, 1);
            rec.n_assigned = nnz(op.assigned);
            rec.n_per_view = sum(op.weights > 0, 1);
            rec.weight_share_per_view = sum(op.weights, 1) / max(1, nnz(op.assigned));
            rec.n_capped_only = nnz(op.capped_only);
            rec.n_low_edge = nnz(op.low_edge);
            rec.n_disagree = 0;
            if strcmp(quantity, 'activation') && ~isempty(spread)
                rec.n_disagree = nnz(op.assigned & spread > o.DisagreeMs);
                s = spread(op.assigned & sum(op.weights > 0, 2) >= 2);
                if isempty(s)
                    rec.spread_ms = struct('median', NaN, 'p95', NaN, 'n_faces', 0);
                else
                    rec.spread_ms = struct('median', median(s), 'p95', prctile(s, 95), 'n_faces', numel(s));
                end
            end
            rec.class_counts = arrayfun(@(k) nnz(cls == k), 1:5);
            rec.matrix = struct('rows', size(op.M, 1), 'columns', size(op.M, 2), 'nonzeros', nnz(op.M), ...
                'pixels_per_view', op.npix);
            rec.n_views = nv;
            rec.timing = op.timing;
        end
    end
end
