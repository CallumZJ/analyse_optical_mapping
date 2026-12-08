classdef rabbit_mesh3d
    %% 3-D processing engine: the app's 2-D steps redone on the mesh surface
    % Collin Snitchler
    % 07.12.2026
    % Purpose: functions with no UI (and no files except source_reader)
    %          that project the raw frames onto the mesh with the WEIFR
    %          operator (rabbit_multiview_projection) and redo the recorded
    %          2-D steps on the surface. Pixel sizes become mm from the
    %          operator's own cameras. rabbit_mesh3d_stage runs them in
    %          order.
    % Terms:
    %   WEIFR   the multi-view weighted projection (rabbit_multiview_projection)
    %   op0     the WEIFR operator of the 2-D activation map, built before
    %           leave-one-out, so its weights are not changed by it
    %   F0      a pixel's resting (baseline) level; the Views are blended
    %           by F/F0 so that no View counts more for being brighter
    %   rim     the faces with data next to a face without data, or open
    %   lineage the steps a stack went through, as Undo keeps them
    %   source set  the files of one run (3-D, or its 2-D cross-check)
    % Conventions:
    %   - Face arrays are n_faces long (every face of the mesh); faces without
    %     data are NaN. Series X are n_faces x T, single.
    %   - The operator frame: each ROI row's view cut from the source frame
    %     (region_bounds_src), then FlipRows, left-right, up-down, as
    %     rabbit_rhythm_reproject.cv_split_flip. Arrays are indexed by ROI
    %     row; labels use View1..View4 (rabbit_om_recipe.view_of_row).
    %   - geo: struct with bounds (or region_bounds_src, N x 4 [r1 c1 r2
    %     c2] in ROI row order), flip_rows (1 x N logical), view_flips (1 x N
    %     cell of 'none'/'lr'/'ud'/'lrud') and src_hw ([H W] of the source
    %     frame; needed for linear source indices only).
    %   - Discs: the faces with data within Euclidean distance r of a face's
    %     centroid, on the same side (n_j . n_i > cos_min). On a sphere the
    %     surface within chord distance r has area pi r^2 exactly
    %     (Archimedes), so a disc of r = sqrt(A/pi) has the 2-D window's
    %     area A. Weights area x kernel, renormalised over faces with data.
    %   - Pixel sizes (pixel_sizes): pp, the smoothing class (2-D pixel
    %     count matched on tilted tissue), and pm, the physical class (mm).
    %   - progress: @(frac, msg) returning true to go on; false stops with
    %     the error rabbit_mesh3d:cancelled.

    properties (Constant)
        CHUNK_FRAMES = 64;        % frames per projection chunk
        CHUNK_FACES = 4000;       % faces per filter / xcorr block
        COS_CAP_DEG = 75;         % smoothing class: 1/sqrt(cos theta) capped here
        F0_FLOOR = 0.01;          % F0 floor: share of the View's median
        DARK_PRCTILE = 5;         % dark level: percentile of the background F0
        RMP_NAMES = {'Pre', 'Pre/post', 'Pre/post min', 'Min'};   % the app's rmpmethod items
    end

    methods (Static)

        %% Geometry and neighbourhoods

        function G = geometry(pts_mm, faces, has_data)
            %% Centroids, winding normals (one global sign), areas, adjacency, open edge, data faces
            pts = double(pts_mm);
            faces = double(faces);
            n_faces = size(faces, 1);
            if nargin < 3 || isempty(has_data), has_data = true(n_faces, 1); end
            has_data = logical(has_data(:));
            v1 = pts(faces(:, 1), :); v2 = pts(faces(:, 2), :); v3 = pts(faces(:, 3), :);
            cr = cross(v2 - v1, v3 - v1, 2);
            twice_area = vecnorm(cr, 2, 2);
            c = (v1 + v2 + v3) / 3;
            % One sign for the whole mesh: positive signed volume about the
            % mean of its vertices (a per-face centroid rule is wrong on folds)
            ctr = mean(pts(unique(faces(:)), :), 1);
            vol = sum(sum((v1 - ctr) .* cr, 2)) / 6;
            sgn = 1;
            if vol < 0, sgn = -1; end
            n = zeros(n_faces, 3);
            has_normal = twice_area > 0;
            n(has_normal, :) = sgn * cr(has_normal, :) ./ twice_area(has_normal);
            % Vertex normals: area-weighted face normals; zero ones guarded
            n_vertices = size(pts, 1);
            vn = zeros(n_vertices, 3);
            for a = 1:3
                vn = vn + [accumarray(faces(:, a), sgn * cr(:, 1), [n_vertices 1]), ...
                    accumarray(faces(:, a), sgn * cr(:, 2), [n_vertices 1]), accumarray(faces(:, a), sgn * cr(:, 3), [n_vertices 1])];
            end
            vl = vecnorm(vn, 2, 2);
            okv = vl > 0;
            vn(okv, :) = vn(okv, :) ./ vl(okv);
            % Edges: shared by two faces (adjacency) or one (open edge)
            E = sort([faces(:, [1 2]); faces(:, [2 3]); faces(:, [3 1])], 2);
            edge_face = repmat((1:n_faces)', 3, 1);
            [Eu, ~, edge_id] = unique(E, 'rows');
            cnt = accumarray(edge_id, 1);
            [ies, o] = sort(edge_id);
            face_sorted = edge_face(o);
            shared_pair = find(ies(1:end - 1) == ies(2:end));
            adj = sparse(face_sorted(shared_pair), face_sorted(shared_pair + 1), true, n_faces, n_faces);
            adj = adj | adj';
            bnd = find(cnt == 1);
            open_edge = false(n_faces, 1);
            open_edge(edge_face(ismember(edge_id, bnd))) = true;
            dist_open = inf(n_faces, 1);
            if ~isempty(bnd)
                % Points along the open edge (ends and three inner points)
                a = pts(Eu(bnd, 1), :); b = pts(Eu(bnd, 2), :);
                s = [0 0.25 0.5 0.75 1];
                P = zeros(numel(bnd) * numel(s), 3);
                for k = 1:numel(s)
                    P((k - 1) * numel(bnd) + (1:numel(bnd)), :) = a + s(k) * (b - a);
                end
                [~, dist_open] = knnsearch(P, c);
            end
            % Data faces on the rim of the data (next to a face without data, or open)
            no_data = ~has_data;
            data_edge = has_data & (open_edge | (adj * double(no_data)) > 0);
            G = struct();
            G.pts = pts;
            G.faces = faces;
            G.nF = n_faces;
            G.centroids = c;
            G.normals = n;
            G.zero_normal = ~has_normal;
            G.vertex_normals = vn;
            G.area = twice_area / 2;
            G.adj = adj;
            G.open_edge = open_edge;
            G.dist_open_edge = dist_open;
            G.data_edge = data_edge;
            G.has_data = has_data;
            G.idx = find(has_data);
            G.bbox_diag = norm(max(pts, [], 1) - min(pts, [], 1));
            G.sign = sgn;
            G.tree = [];
            if ~isempty(G.idx)
                G.tree = KDTreeSearcher(c(G.idx, :));   % the neighbour search of every disc
            end
        end

        function nb = disc(G, r_mm, cos_min)
            %% Neighbours per face with data: within r (scalar or per face) and on the same side
            % nb.i: centre face, nb.j: neighbour face (global numbers, self
            % included), nb.d: distance (mm); nb.r, nb.n: radius and count
            % per face (n_faces x 1)
            if nargin < 3 || isempty(cos_min), cos_min = 0; end
            n_faces = G.nF;
            r = rabbit_mesh3d.per_face(r_mm, n_faces);
            r(~isfinite(r) | r < 0) = 0;
            nb = struct('i', zeros(0, 1), 'j', zeros(0, 1), 'd', zeros(0, 1), 'r', r, 'n', zeros(n_faces, 1));
            if isempty(G.idx), return; end
            rc = r(G.idx);
            rmax = max(rc);
            [L, D] = rangesearch(G.tree, G.centroids(G.idx, :), rmax);
            nn = cellfun(@numel, L);
            ii = repelem((1:numel(G.idx))', nn);
            jj = [L{:}]';
            dd = [D{:}]';
            keep = dd <= rc(ii) * (1 + 1e-12);
            gi = G.idx(ii(keep));
            gj = G.idx(jj(keep));
            dd = dd(keep);
            side = sum(G.normals(gi, :) .* G.normals(gj, :), 2) > cos_min | gi == gj;
            nb.i = gi(side);
            nb.j = gj(side);
            nb.d = dd(side);
            nb.n = accumarray(nb.i, 1, [n_faces 1]);
        end

        function K = kernel(G, kind, r_mm, sigma_mm)
            %% Sparse smoothing matrix, rows sum 1 over faces with data; 'gauss' or 'box' (per-face r, sigma)
            n_faces = G.nF;
            nb = rabbit_mesh3d.disc(G, r_mm, 0);
            w = G.area(nb.j);
            switch lower(kind)
                case {'gauss', 'gaussian'}
                    s = rabbit_mesh3d.per_face(sigma_mm, n_faces);
                    si = s(nb.i);
                    g = exp(-nb.d .^ 2 ./ (2 * si .^ 2));
                    g(isinf(si)) = 1;                       % uniform limit
                    g(~(si > 0)) = double(nb.d(~(si > 0)) == 0);   % no smoothing: self only
                    w = w .* g;
                case 'box'   % area weights only
                otherwise
                    error('rabbit_mesh3d:BadKernel', 'Kernel kind must be ''gauss'' or ''box''.');
            end
            % Rows renormalised to sum 1
            K = sparse(nb.i, nb.j, w, n_faces, n_faces);
            rs = full(sum(K, 2));
            rs_inv = zeros(n_faces, 1);
            rs_inv(rs > 0) = 1 ./ rs(rs > 0);
            K = spdiags(rs_inv, 0, n_faces, n_faces) * K;
        end

        function Y = apply_kernel(K, X)
            %% K times a series, renormalised where frames have no value; faces without a row stay NaN
            n_faces = size(X, 1);
            T = size(X, 2);
            Y = nan(n_faces, T, 'single');
            has = full(sum(K, 2)) > 0;
            step = 256;
            for a = 1:step:T
                cols = a:min(T, a + step - 1);
                x = double(X(:, cols));
                ok = isfinite(x);
                x(~ok) = 0;
                num = K * x;
                if all(ok(:))
                    y = num;
                else
                    den = K * double(ok);
                    y = num ./ den;
                    y(den <= 0) = NaN;
                end
                y(~has, :) = NaN;
                Y(:, cols) = single(y);
            end
        end

        function Y = disc_median(G, X, r_mm)
            %% Area-weighted median over each face's disc (every column of X); NaN where no value
            % Equal weights give MATLAB's median (the two middle values
            % averaged when the half falls between them)
            n_faces = G.nF;
            T = size(X, 2);
            nb = rabbit_mesh3d.disc(G, r_mm, 0);
            Y = nan(n_faces, T, 'like', single(0));
            if isempty(nb.i), return; end
            [ic, o] = sort(nb.i);
            jc = nb.j(o);
            edges = [0; cumsum(accumarray(ic, 1, [n_faces 1]))];
            for f = G.idx(:)'
                rows = jc(edges(f) + 1:edges(f + 1));
                if isempty(rows), continue; end
                Y(f, :) = single(rabbit_mesh3d.wmedian(double(X(rows, :)), G.area(rows)));
            end
        end

        %% 2-D kernel sizes turned into the surface's

        function v = binning_variance(b)
            %% Per-axis second moment (input px^2) of one output pixel's row of imresize(., 1/b, 'bilinear')
            % b = 2: weights [1 3 3 1]/8, 0.75; b = 3: [1 2 3 2 1]/9, 4/3
            if b <= 1
                v = 0;
                return;
            end
            N = 16 * b;
            A = imresize(eye(N), [N / b, N], 'bilinear');
            w = A(N / (2 * b), :);
            x = 1:N;
            mu = sum(w .* x) / sum(w);
            v = sum(w .* (x - mu) .^ 2) / sum(w);
        end

        function v = kernel2d_variance(type, n, sigma)
            %% Per-axis variance (px^2) of the app's renormalised 2-D kernel
            % Gaussian: the app's meshgrid(fix(-n/2):fix(n/2)) grid
            % (n = 3, sigma = 0.5: 0.214); box (and median, for the record):
            % n x n uniform, (n^2 - 1)/12
            n = rabbit_mesh3d.num(n);
            switch lower(char(type))
                case {'gaussian', 'gauss'}
                    x = fix(-n / 2):fix(n / 2);
                    g = exp(-x .^ 2 / (2 * sigma ^ 2));   % separable: one axis is enough
                    v = sum(g .* x .^ 2) / sum(g);
                case {'box', 'median'}
                    v = (n ^ 2 - 1) / 12;
                otherwise
                    error('rabbit_mesh3d:BadKernel', 'Unknown 2-D kernel ''%s''.', type);
            end
        end

        function s = gauss_sigma_for_variance(var_mm2, r_mm)
            %% Sigma of the isotropic Gaussian, cut at radius r, whose per-axis variance is var (per face)
            % Per-axis variance of a 2-D Gaussian kept within r:
            % sigma^2 - (r^2/2) / (exp(r^2/(2 sigma^2)) - 1); it rises with
            % sigma to r^2/4 (uniform disc). var at or above that: Inf
            n = max(numel(var_mm2), numel(r_mm));
            v = double(var_mm2(:)); if isscalar(v), v = repmat(v, n, 1); end
            r = double(r_mm(:)); if isscalar(r), r = repmat(r, n, 1); end
            s = zeros(n, 1);
            f = @(sg, rr) sg .^ 2 - (rr .^ 2 / 2) ./ expm1(rr .^ 2 ./ (2 * sg .^ 2));
            uni = v >= (r .^ 2 / 4) * (1 - 1e-9);
            s(uni & v > 0) = Inf;
            q = find(v > 0 & ~uni & r > 0);
            if isempty(q), return; end
            lo = sqrt(v(q));
            hi = lo;
            for k = 1:200
                low = f(hi, r(q)) < v(q);
                if ~any(low), break; end
                hi(low) = 2 * hi(low);
            end
            for k = 1:80
                mid = sqrt(lo .* hi);
                up = f(mid, r(q)) < v(q);
                lo(up) = mid(up);
                hi(~up) = mid(~up);
            end
            s(q) = sqrt(lo .* hi);
        end

        function px = pixel_sizes(op0, G)
            %% Per face and View: mm per unbinned OM pixel from the operator's cameras; two classes
            % p_fv = z_fv scale_v / f_v (op0's weights, never post-LOO);
            % pp = sum_v w p / sqrt(max(cos theta, cos 75 deg)) (smoothing);
            % a pixel seen at tilt theta covers p^2/cos(theta) of tissue, so
            % a 2-D n x n kernel's area needs p/sqrt(cos theta) per pixel;
            % capped at 75 deg, where 1/cos grows without bound at the limb
            % pm = sum_v w p (physical); var_op = per-axis second moment of
            % op0's row of the face (pixel centres x p, plus p^2/12), frontal;
            % var_op_pp = the same in the smoothing class (each View's / cos)
            n_faces = G.nF;
            w0 = op0.weights;
            nv = size(w0, 2);
            cams = rabbit_mesh3d.cams_of(op0);
            p = nan(n_faces, nv);
            z = nan(n_faces, nv);
            var_v = zeros(n_faces, nv);
            for v = 1:nv
                c = cams(v);
                if isfield(op0, 'z') && size(op0.z, 2) >= v
                    zv = op0.z(:, v);
                else
                    pc = G.centroids * c.R' + c.t(:)';
                    zv = pc(:, 3);
                end
                sc = [1 1];
                if isfield(c, 'scale') && numel(c.scale) == 2, sc = double(c.scale(:)'); end
                pv = zv .* sqrt(sc(1) * sc(2)) ./ sqrt(c.fx * c.fy);
                use = w0(:, v) > 0;
                p(use, v) = pv(use);
                z(use, v) = zv(use);
                % Spread of the pixels feeding each face, in this View
                [i, j, s] = find(op0.S{v});
                nr = op0.sizes{v}(1);
                rr = mod(j - 1, nr) + 1;
                cc = floor((j - 1) / nr) + 1;
                sw = accumarray(i, s, [n_faces 1]);
                ok = sw > 0;
                mr = accumarray(i, s .* rr, [n_faces 1]);
                mc = accumarray(i, s .* cc, [n_faces 1]);
                qr = accumarray(i, s .* rr .^ 2, [n_faces 1]);
                qc = accumarray(i, s .* cc .^ 2, [n_faces 1]);
                vr = zeros(n_faces, 1); vc = zeros(n_faces, 1);
                vr(ok) = max(0, qr(ok) ./ sw(ok) - (mr(ok) ./ sw(ok)) .^ 2);
                vc(ok) = max(0, qc(ok) ./ sw(ok) - (mc(ok) ./ sw(ok)) .^ 2);
                vpx = (vr + vc) / 2;
                var_v(use, v) = vpx(use) .* pv(use) .^ 2 + pv(use) .^ 2 / 12;
            end
            th = op0.theta;
            cth = max(cosd(th), cosd(rabbit_mesh3d.COS_CAP_DEG));
            wz = w0;
            pz = p; pz(~isfinite(pz)) = 0;
            cz = cth; cz(~isfinite(cz)) = 1;
            asg = sum(w0, 2) > 0;
            pm = sum(wz .* pz, 2);
            pp = sum(wz .* pz ./ sqrt(cz), 2);
            vo = sum(wz .* var_v, 2);
            vop = sum(wz .* var_v ./ cz, 2);
            pm(~asg) = NaN; pp(~asg) = NaN; vo(~asg) = NaN; vop(~asg) = NaN;
            px = struct();
            px.p_fv = p;
            px.z_fv = z;
            px.theta_fv = th;
            px.pp = pp;
            px.pm = pm;
            px.var_op = vo;
            px.var_op_pp = vop;
            px.cos_cap_deg = rabbit_mesh3d.COS_CAP_DEG;
            px.view_median_p = arrayfun(@(v) median(p(isfinite(p(:, v)), v)), 1:nv);
            pc = @(x) struct('p5', prctile(x(isfinite(x)), 5), 'p50', prctile(x(isfinite(x)), 50), ...
                'p95', prctile(x(isfinite(x)), 95));
            px.pct = struct('smoothing', pc(pp), 'physical', pc(pm));
        end

        %% Source frames

        function rd = source_reader(source)
            %% rd(idx) -> frames (H x W x n double) as the app loaded them; idx index the loaded range
            % Checks bytes, mtime and frame1_sha when recorded; FITS only
            % (with the app's _X*.fits parts), rows flipped as the app
            % (flip(., 1)), polarity as recorded (max - x)
            file = char(source.file);
            if ~isfile(file)
                error('rabbit_mesh3d:SourceMissing', 'The recording file was not found: %s', file);
            end
            d = dir(file);
            changed = 'The recording file has changed since the 2-D steps were made';
            if isfield(source, 'bytes') && ~isempty(source.bytes) && double(source.bytes) ~= d.bytes
                error('rabbit_mesh3d:SourceChanged', '%s (size).', changed);
            end
            if isfield(source, 'mtime') && ~isempty(source.mtime) && ~rabbit_mesh3d.same_mtime(source.mtime, d.datenum)
                error('rabbit_mesh3d:SourceChanged', '%s (date).', changed);
            end
            [folder, name, ext] = fileparts(file);
            if ~strcmpi(ext, '.fits')
                error('rabbit_mesh3d:SourceType', ...
                    'Only FITS recordings can be read again for 3-D processing (this one is %s).', ext);
            end
            parts = {file};
            info = fitsinfo(file);
            kw = info.PrimaryData.Keywords;
            u = kw(strcmp(kw(:, 1), 'USERTXT1'), 2);
            if ~isempty(u) && ~isempty(u{1})
                l = dir(fullfile(folder, [name '_X*.fits']));
                parts = [parts, cellfun(@(n) fullfile(folder, n), {l.name}, 'UniformOutput', false)];
            end
            sz = info.PrimaryData.Size;
            nfr = zeros(1, numel(parts));
            for k = 1:numel(parts)
                if k == 1, s = sz; else, ik = fitsinfo(parts{k}); s = ik.PrimaryData.Size; end
                if numel(s) < 3, s(3) = 1; end
                nfr(k) = s(3);
            end
            first = 1;
            if isfield(source, 'first_loaded') && ~isempty(source.first_loaded), first = double(source.first_loaded); end
            rows_flipped = true;
            if isfield(source, 'rows_flipped') && ~isempty(source.rows_flipped), rows_flipped = logical(source.rows_flipped); end
            [pflip, pmax] = rabbit_mesh3d.polarity_of(source);
            rd = @(idx) rabbit_mesh3d.read_fits(parts, nfr, sz(1:2), first + double(idx(:)') - 1, rows_flipped, pflip, pmax);
            if isfield(source, 'frame1_sha') && ~isempty(source.frame1_sha)
                if ~strcmpi(rabbit_mesh3d.frame_sha(rd(1)), char(source.frame1_sha))
                    error('rabbit_mesh3d:SourceChanged', '%s (first frame).', changed);
                end
            end
        end

        function h = frame_sha(frame)
            %% sha256 (hex) of a frame as loaded: the bytes of double(frame(:)), column order
            md = java.security.MessageDigest.getInstance('SHA-256');
            md.update(typecast(double(frame(:))', 'int8'));
            h = lower(reshape(dec2hex(typecast(md.digest(), 'uint8'), 2)', 1, []));
        end

        function V = source_split_flip(frame, geo)
            %% 1 x nrows cell: each ROI row's view of the source frame(s), in the operator frame
            b = rabbit_mesh3d.bounds_of(geo);
            n = size(b, 1);
            [fr, vf] = rabbit_mesh3d.flips_of(geo, n);
            V = cell(1, n);
            for k = 1:n
                v = frame(b(k, 1):b(k, 3), b(k, 2):b(k, 4), :);
                V{k} = rabbit_mesh3d.flip_view(v, fr(k), vf{k});
            end
        end

        function F0 = pixel_baseline(rd_or_raw, idx, geo)
            %% 1 x nrows cell: temporal median of each source pixel over the frames idx (operator frame)
            b = rabbit_mesh3d.bounds_of(geo);
            n = size(b, 1);
            [fr, vf] = rabbit_mesh3d.flips_of(geo, n);
            F0 = cell(1, n);
            if isnumeric(rd_or_raw)
                for k = 1:n
                    rows = b(k, 1):b(k, 3);
                    cols = b(k, 2):b(k, 4);
                    m = zeros(numel(rows), numel(cols));
                    for a = 1:32:numel(rows)   % 32 rows at a time to limit memory
                        rr = a:min(numel(rows), a + 31);
                        m(rr, :) = median(double(rd_or_raw(rows(rr), cols, idx)), 3);
                    end
                    F0{k} = rabbit_mesh3d.flip_view(m, fr(k), vf{k});
                end
            else
                % A reader gives whole frames: keep the views' pixels of every frame
                sz = cell(1, n);
                for k = 1:n, sz{k} = [b(k, 3) - b(k, 1) + 1, b(k, 4) - b(k, 2) + 1]; end
                np = cellfun(@prod, sz);
                off = [0 cumsum(np)];
                A = zeros(off(end), numel(idx), 'single');
                step = rabbit_mesh3d.CHUNK_FRAMES;
                for a = 1:step:numel(idx)
                    c = a:min(numel(idx), a + step - 1);
                    V = rabbit_mesh3d.source_split_flip(rd_or_raw(idx(c)), geo);
                    for k = 1:n
                        A(off(k) + 1:off(k + 1), c) = reshape(single(V{k}), np(k), []);
                    end
                end
                for k = 1:n
                    m = zeros(np(k), 1);
                    for a = 1:20000:np(k)
                        rr = a:min(np(k), a + 19999);
                        m(rr) = median(double(A(off(k) + rr, :)), 2);
                    end
                    F0{k} = reshape(m, sz{k});   % already in the operator frame (a flip keeps the size)
                end
            end
        end

        %% Projection of the raw frames (F/F0 blend)

        function Mb = blend_matrix(op, F0, geo, dark) %#ok<INUSL>
            %% M' = sum_v diag(w_fv F0_f / F0_fv) S_v: each View counts by its WEIFR weight, not its brightness
            % F0_fv = S_v row . (F0 - D_v) (the View's mean baseline over the
            % face above its dark level D_v), F0_f = sum_v w_fv F0_fv; F0
            % floored at 1 % of the View's median. A one-View face keeps
            % factor 1. dark: 1 x nv counts, or omitted (view_baselines)
            if nargin < 4, dark = []; end
            nv = numel(op.S);
            n_faces = size(op.weights, 1);
            w = op.weights;
            [F0pix, D, dnote] = rabbit_mesh3d.view_baselines(op, F0, dark);
            F0fv = zeros(n_faces, nv);
            for v = 1:nv
                F0fv(:, v) = op.S{v} * F0pix{v};
            end
            F0f = sum(w .* F0fv, 2);
            eq = zeros(n_faces, nv);
            ok = w > 0 & F0fv > 0;
            F0r = repmat(F0f, 1, nv);
            eq(ok) = F0r(ok) ./ F0fv(ok);
            parts = cell(1, nv);
            for v = 1:nv
                parts{v} = spdiags(w(:, v) .* eq(:, v), 0, n_faces, n_faces) * op.S{v};
            end
            Mb = struct();
            Mb.M = [parts{:}];
            Mb.weights = w;
            Mb.factor = eq;                 % F0_f / F0_fv (1 on one-View faces)
            Mb.F0_fv = F0fv;
            Mb.F0_f = F0f;
            Mb.F0pix = F0pix;               % F0 - D, floored
            Mb.dark = D;
            Mb.dark_note = dnote;
            Mb.offsets = op.offsets;
            Mb.npix = op.npix;
            Mb.sizes = op.sizes;
            Mb.assigned = sum(w, 2) > 0;
            Mb.note = 'per-View F/F0 equalised (F0 above each View''s dark level)';
        end

        function [F0pix, D, note] = view_baselines(op, F0, dark)
            %% Each View's F0 above its dark level, floored at 1 % of its median (the blend's factors)
            % D_v (counts): given, or the 5th percentile of F0 over the
            % pixels the operator does not use (the background), when there
            % are >= 100 of them and it is below 0.8 x the used pixels'
            % median F0; else 0. The series keep D: it is constant in time
            nv = numel(op.S);
            F0pix = cell(1, nv);
            D = zeros(1, nv);
            how = cell(1, nv);
            for v = 1:nv
                f0 = double(F0{v}(:));
                used = full(sum(op.S{v}, 1))' > 0;
                if numel(used) ~= numel(f0), used = true(size(f0)); end
                if ~isempty(dark)
                    D(v) = double(dark(min(v, numel(dark))));
                    how{v} = 'given';
                else
                    bg = f0(~used & isfinite(f0));
                    fu = f0(used & isfinite(f0));
                    how{v} = 'none (too few background pixels)';
                    if numel(bg) >= 100 && ~isempty(fu)   % background pixels needed for a dark level
                        d = prctile(bg, rabbit_mesh3d.DARK_PRCTILE);
                        if d > 0 && d < 0.8 * median(fu)
                            D(v) = d;
                            how{v} = sprintf('background p%d', rabbit_mesh3d.DARK_PRCTILE);
                        else
                            how{v} = 'none (background not dark)';
                        end
                    end
                end
                f0 = f0 - D(v);
                good = isfinite(f0) & f0 > 0;
                med = median(f0(good));
                if isempty(med) || ~isfinite(med), med = 1; end
                f0(~isfinite(f0)) = med;
                F0pix{v} = max(f0, rabbit_mesh3d.F0_FLOOR * med);
            end
            note = strjoin(arrayfun(@(v) sprintf('View%d %.1f counts (%s)', v, D(v), how{v}), 1:nv, ...
                'UniformOutput', false), '; ');
        end

        function X = project_raw(Mb, rd_or_raw, idx, geo, progress)
            %% Faces x T (single): the blended raw frames, in chunks of 64 frames; NaN off the data
            if nargin < 5, progress = []; end
            n_faces = size(Mb.M, 1);
            T = numel(idx);
            X = nan(n_faces, T, 'single');
            step = rabbit_mesh3d.CHUNK_FRAMES;
            t0 = tic;
            for a = 1:step:T
                c = a:min(T, a + step - 1);
                V = rabbit_mesh3d.read_views(rd_or_raw, idx(c), geo, 1:numel(Mb.sizes));
                X(:, c) = single(Mb.M * rabbit_mesh3d.stack_views(V));
                rabbit_mesh3d.tick(progress, c(end) / T, t0, ...
                    sprintf('3-D: projecting raw frames (%d of %d)', c(end), T));
            end
            X(~Mb.assigned, :) = NaN;
        end

        function Yv = project_raw_view(op, v, faces, F0, rd_or_raw, idx, geo, progress)
            %% One View's own series on the faces given (F/F0 equalised as the blend); NaN where unseen
            if nargin < 8, progress = []; end
            faces = faces(:);
            nv = numel(op.S);
            w = op.weights(faces, :);
            F0pix = rabbit_mesh3d.view_baselines(op, F0, []);   % the blend's own (same dark level)
            F0fv = zeros(numel(faces), nv);
            for u = 1:nv
                F0fv(:, u) = op.S{u}(faces, :) * F0pix{u};
            end
            F0f = sum(w .* F0fv, 2);
            Sv = op.S{v}(faces, :);
            seen = full(sum(Sv, 2)) > 0 & F0fv(:, v) > 0;
            fac = zeros(numel(faces), 1);
            fac(seen) = F0f(seen) ./ F0fv(seen, v);
            fac(seen & ~(F0f > 0)) = 1;   % a face this View sees but the blend does not use
            Sv = spdiags(fac, 0, numel(faces), numel(faces)) * Sv;
            T = numel(idx);
            Yv = nan(numel(faces), T, 'single');
            step = rabbit_mesh3d.CHUNK_FRAMES;
            t0 = tic;
            for a = 1:step:T
                c = a:min(T, a + step - 1);
                V = rabbit_mesh3d.read_views(rd_or_raw, idx(c), geo, v);
                Yv(:, c) = single(Sv * reshape(double(V{v}), [], numel(c)));
                rabbit_mesh3d.tick(progress, c(end) / T, t0, ...
                    sprintf('3-D: projecting View frames (%d of %d)', c(end), T));
            end
            Yv(~seen, :) = NaN;
        end

        %% Footprints and back-projection (the operator's own coverage)

        function fp = footprint(op, G, src_px_per_row, geo)
            %% ROI / seed footprint: faces and pixel-equal weights from the operator's coverage
            % src_px_per_row{v}: the source pixels in ROI row v (linear
            % indices into the source frame, needing geo.src_hw, or n x 2
            % [row col]). w_f = sum_p area_f Sraw_v(f,p) / sum_f'
            % area_f' Sraw_v(f',p): each pixel counts once, spread over the
            % surface it sees. Rows are summed (overlap counted twice, as
            % the 2-D ROI mean). fp.area_mm2: the surface inside the pixels
            n_faces = G.nF;
            wsum = zeros(n_faces, 1);
            cover = zeros(n_faces, 1);
            n_px = 0;
            n_seen = 0;
            for v = 1:numel(src_px_per_row)
                P = src_px_per_row{v};
                if isempty(P), continue; end
                opix = rabbit_mesh3d.operator_pixels(P, v, geo, op.sizes{v});
                if isempty(opix), continue; end
                Sr = rabbit_mesh3d.sraw_of(op, G, v);
                Sp = Sr(:, opix);
                col = full(G.area' * Sp)';
                col_inv = zeros(numel(opix), 1);
                col_inv(col > 0) = 1 ./ col(col > 0);
                Wp = spdiags(G.area, 0, n_faces, n_faces) * Sp * spdiags(col_inv, 0, numel(opix), numel(opix));
                wsum = wsum + full(sum(Wp, 2));
                cover = cover + full(sum(Sp, 2));
                n_px = n_px + numel(opix);
                n_seen = n_seen + nnz(col > 0);
            end
            f = find(wsum > 0);
            fp = struct('face', f, 'w', wsum(f), 'area_mm2', sum(G.area .* cover), ...
                'n_px', n_px, 'n_px_seen', n_seen);
        end

        function s = footprint_signal(fp, X)
            %% Weighted mean over the footprint's faces with a value (1 x T, double)
            if isempty(fp.face)
                s = nan(1, size(X, 2));
                return;
            end
            x = double(X(fp.face, :));
            ok = isfinite(x);
            x(~ok) = 0;
            w = fp.w(:);
            den = sum(w .* ok, 1);
            s = sum(w .* x, 1) ./ den;
            s(den <= 0) = NaN;
        end

        function B = backprojection(op, G, v)
            %% ROI row v's back-projection: B (npix x n_faces) = Sraw_v' x face area (visible faces only)
            % A face quantity val lands on View v's operator-frame pixels as
            % (B * val) ./ (B * finite) (backproject_image)
            Sr = rabbit_mesh3d.sraw_of(op, G, v);
            B = struct('B', (spdiags(G.area, 0, G.nF, G.nF) * Sr)', 'size', op.sizes{v}, 'row', v);
        end

        function img = backproject_image(B, val)
            %% A face quantity as View B.row's operator-frame image (NaN where no face value)
            val = double(val(:));
            ok = isfinite(val);
            val(~ok) = 0;
            num = B.B * val;
            den = B.B * double(ok);
            img = nan(B.size);
            img(den > 0) = num(den > 0) ./ den(den > 0);
        end

        %% The chain: steps up to average beats, beats, map filters

        function [X, step_log] = pre_average(X, steps, G, px, ctx)
            %% The recorded steps up to Average beats, one by one, on the surface
            % steps: om_recipe steps (step, params, binning_before, fps, ...)
            % ctx (optional fields): clip_at_source (the clip was applied to
            % the projected frames), progress. step_log: one entry per step
            % (step, two_d, three_d, substituted)
            if nargin < 5 || isempty(ctx), ctx = struct(); end
            clip_src = isfield(ctx, 'clip_at_source') && logical(ctx.clip_at_source);
            progress = [];
            if isfield(ctx, 'progress'), progress = ctx.progress; end
            % Typed empty struct, so step_log(end + 1) keeps the entry's fields
            step_log = rabbit_mesh3d.log_entry('', '', '', false);
            step_log(1) = [];
            first_bin = true;
            data = G.has_data & any(isfinite(X), 2);
            n_steps = numel(steps);
            for k = 1:n_steps
                st = steps(k);
                name = lower(char(st.step));
                if strcmp(name, 'average_beats'), break; end
                pr = struct();
                if isfield(st, 'params') && isstruct(st.params), pr = st.params; end
                b = rabbit_mesh3d.field_or(st, 'binning_before', 1);
                fps = rabbit_mesh3d.field_or(st, 'fps', NaN);
                switch name
                    case 'invert'
                        m = max(X(data, :), [], 'all', 'omitnan');
                        X(data, :) = m - X(data, :);
                        step_log(end + 1) = rabbit_mesh3d.log_entry(name, 'invert (max - x)', ...
                            'invert over all faces and frames (max - x)', false); %#ok<AGROW>
                    case {'keep_area', 'remove_area', 'load_area', 'segment'}
                        step_log(end + 1) = rabbit_mesh3d.log_entry(name, strrep(name, '_', ' '), ...
                            'the same area on the surface (faces that no kept pixel sees have no value)', false); %#ok<AGROW>
                    case 'clip'
                        a = rabbit_mesh3d.field_or(pr, 'first', 1);
                        z = rabbit_mesh3d.field_or(pr, 'last', size(X, 2));
                        if clip_src
                            t3 = sprintf('frames %d-%d projected only', a, z);
                        else
                            X = X(:, a:z);
                            t3 = sprintf('frames %d-%d kept', a, z);
                        end
                        step_log(end + 1) = rabbit_mesh3d.log_entry(name, sprintf('clip frames %d-%d', a, z), t3, false); %#ok<AGROW>
                    case 'artefact_frames'
                        fr = double(pr.frames(:)');
                        X = rabbit_mesh3d.fill_frames(X, data, fr);
                        step_log(end + 1) = rabbit_mesh3d.log_entry(name, sprintf('optical artefact frames (%d)', numel(fr)), ...
                            'same frames, spline per face', false); %#ok<AGROW>
                    case 'bin'
                        bb = rabbit_mesh3d.num(rabbit_mesh3d.field_or(pr, 'b', 2));
                        vb = rabbit_mesh3d.binning_variance(bb);
                        % Target: the binned pixel's tissue variance (imresize
                        % row, plus the pixel's own box on the first bin) less
                        % the operator's, both in the smoothing class
                        if first_bin
                            vop = rabbit_mesh3d.field_or(px, 'var_op_pp', px.var_op);
                            vf = max(0, vb * (px.pp * b) .^ 2 + px.pp .^ 2 / 12 - vop);
                        else
                            vf = max(0, vb * (px.pp * b) .^ 2);
                        end
                        vf(~isfinite(vf)) = 0;
                        r = 3 * sqrt(vf);
                        s = rabbit_mesh3d.gauss_sigma_for_variance(vf, r);
                        K = rabbit_mesh3d.kernel(G, 'gauss', r, s);
                        X = rabbit_mesh3d.apply_kernel(K, X);
                        minus = '';
                        if first_bin, minus = ' (minus the blur the projection already adds)'; end
                        how = sprintf('surface Gaussian matching the %dx%d bin''s blur%s', bb, bb, minus);
                        first_bin = false;
                        q = vf(data & vf > 0);
                        step_log(end + 1) = rabbit_mesh3d.log_entry(name, sprintf('binning %dx%d', bb, bb), ...
                            sprintf('%s (median sigma %.3f mm, on %d %% of the faces)', how, median(sqrt(q)), ...
                            round(100 * numel(q) / max(1, nnz(data)))), true); %#ok<AGROW>
                    case 'spatial_filter'
                        if rabbit_mesh3d.field_or(pr, 'on_average', false), continue; end
                        [X, e] = rabbit_mesh3d.spatial_step(X, pr, b, G, px);
                        step_log(end + 1) = e; %#ok<AGROW>
                    case 'temporal_filter'
                        [X, e] = rabbit_mesh3d.temporal_step(X, data, pr, fps);
                        step_log(end + 1) = e; %#ok<AGROW>
                    case {'remove_bias_poly', 'remove_bias_slow', 'remove_bias_window'}
                        [X, e] = rabbit_mesh3d.bias_step(X, data, name, pr, fps, b, G, px);
                        step_log(end + 1) = e; %#ok<AGROW>
                    case 'normalisation'
                        step_log(end + 1) = rabbit_mesh3d.log_entry(name, sprintf('display normalisation: %s', ...
                            rabbit_mesh3d.normalisation_name(rabbit_mesh3d.field_or(pr, 'code', NaN))), ...
                            ['changes only the video and display; the maps use local normalisation, ' ...
                            'as in 2-D'], false); %#ok<AGROW>
                    case {'rotate', 'mirror', 'crop'}
                        error('rabbit_mesh3d:GeometryChanged', ...
                            'The canvas was rotated, mirrored or cropped after Define regions (%s).', name);
                    otherwise
                        step_log(end + 1) = rabbit_mesh3d.log_entry(name, strrep(name, '_', ' '), 'not in 3-D', true); %#ok<AGROW>
                end
                rabbit_mesh3d.tick(progress, k / n_steps, [], sprintf('3-D: %s', strrep(name, '_', ' ')));
            end
        end

        function [Xa, t] = average_beats(X, beats, fps_before)
            %% Beat averaging as beat_averaging.mlapp: doubled frame rate, windows from the 2-D beats, nanmean
            % beats: starts_final (on the final axis), L, n_doublings, and
            % kept (indices into starts_final) or first_beat, last_beat,
            % ap_length, deleted_beats. t: seconds from the window start
            Y = X;
            nd = rabbit_mesh3d.field_or(beats, 'n_doublings', 0);
            for d = 1:nd
                T = size(Y, 2);
                Y = interp1(1:T, single(Y)', 1:0.5:T + 1, 'linear')';   % NaN after the last frame, as the app
            end
            starts = double(beats.starts_final(:)');
            if isfield(beats, 'kept') && ~isempty(beats.kept)
                kept = double(beats.kept(:)');
            else
                ap = rabbit_mesh3d.field_or(beats, 'ap_length', 1);
                kept = beats.first_beat:ap:beats.last_beat;
                kept = kept(~ismember(kept, rabbit_mesh3d.field_or(beats, 'deleted_beats', [])));
            end
            L = double(beats.L);
            T = size(Y, 2);
            n_faces = size(Y, 1);
            Xa = nan(n_faces, L, 'single');
            for a = 1:rabbit_mesh3d.CHUNK_FACES:n_faces
                rows = a:min(n_faces, a + rabbit_mesh3d.CHUNK_FACES - 1);
                W = nan(numel(rows), L, numel(kept));
                for k = 1:numel(kept)
                    s = starts(kept(k));
                    cols = s:s + L - 1;
                    in = cols >= 1 & cols <= T;
                    W(:, in, k) = double(Y(rows, cols(in)));
                end
                Xa(rows, :) = single(rabbit_mesh3d.nan_mean(W, 3));
            end
            fps_after = fps_before * 2 ^ nd;
            if isfield(beats, 'fps_after') && ~isempty(beats.fps_after), fps_after = double(beats.fps_after); end
            t = 0:1 / fps_after:(L - 1) / fps_after;   % the app's time vector after averaging
        end

        function [X, step_log] = on_average(Xa, steps, last_idx, G, px)
            %% The map filters in force for one map: on_average spatial filters up to last_idx, minus undone ones
            X = Xa;
            step_log = rabbit_mesh3d.log_entry('', '', '', false);
            step_log(1) = [];
            if nargin < 3 || isempty(last_idx), last_idx = numel(steps); end
            names = lower(arrayfun(@(s) char(s.step), steps, 'UniformOutput', false));
            avg = find(strcmp(names, 'average_beats'), 1, 'last');
            if isempty(avg), avg = 0; end
            live = [];
            for k = avg + 1:min(last_idx, numel(steps))
                pr = struct();
                if isstruct(steps(k).params), pr = steps(k).params; end
                if strcmp(names{k}, 'spatial_filter') && rabbit_mesh3d.field_or(pr, 'on_average', false)
                    live(end + 1) = k; %#ok<AGROW>
                elseif strcmp(names{k}, 'undo_filtering_map') && ~isempty(live)
                    live(end) = [];
                end
            end
            for k = live
                b = rabbit_mesh3d.field_or(steps(k), 'binning_before', 1);
                [X, e] = rabbit_mesh3d.spatial_step(X, steps(k).params, b, G, px);
                e.two_d = [e.two_d ' (map filter)'];
                step_log(end + 1) = e; %#ok<AGROW>
            end
        end

        function V = normalise(X, code)
            %% The app's normalisations per face: 1 none, 2 global, 3 local, 4 global mean, 6 time average
            % 7 (reference) and others: local. Faces without data stay NaN
            % 6 gives n_faces x 1, a still image as in the 2-D app
            data = any(isfinite(X), 2);
            Xd = double(X(data, :));
            switch code
                case 1
                    Y = Xd;
                case 2
                    Y = Xd - min(Xd, [], 'all');
                    Y = Y ./ max(Y, [], 'all');
                case 4
                    Y = Xd - min(Xd, [], 2);
                    lm = max(Y, [], 2);
                    lm(lm == 0) = NaN;
                    Y = Y ./ max(lm, [], 'all', 'omitnan');
                    Y(isnan(Y)) = 0;
                case 6
                    Y = Xd - min(Xd, [], 2);
                    Y = Y ./ max(Y, [], 2);
                    Y(isnan(Y)) = 0;
                    Y = mean(Y, 2);
                otherwise
                    Y = Xd - min(Xd, [], 2);
                    Y = Y ./ max(Y, [], 2);
                    Y(isnan(Y)) = 0;
            end
            V = nan(size(X, 1), size(Y, 2), 'single');
            V(data, :) = single(Y);
        end

        function s = normalisation_name(code)
            %% The app's menu name for a normalisation code (display.normalisation)
            names = {'none', 'global', 'local', 'global mean', 'wavefront', 'time average', ...
                'reference', 'none (traces)', 'local (traces)'};
            if isnumeric(code) && isscalar(code) && code == round(code) && code >= 1 && code <= numel(names)
                s = names{code};
            else
                s = 'unknown';
            end
        end

        %% Activation, zero and APD (the app's code, per face)

        function [act, info] = activation(V, seed_sig, method, percent, fps, interp_factor, rmp_method)
            %% Activation per face by the app's method (df/dt, peak, cross-correlation, mid-point)
            % V: faces x L, locally normalised averaged series. act (ms):
            % df/dt and peak from the window start; cross-correlation the
            % delay against the seed (seed = 0); mid-point the crossing
            % time. zero() sets the map's zero. info keeps what the APD
            % needs (start_indices, the app's activation_times, index_shift)
            if nargin < 6 || isempty(interp_factor), interp_factor = 10; end
            if nargin < 7 || isempty(rmp_method), rmp_method = 1; end
            m = rabbit_mesh3d.method_name(method);
            V = double(V);
            [n_faces, L] = size(V);
            dt = 1 / fps;
            time = 0:1 / fps:(L - 1) / fps;   % the app's time vector (signals{1,1})
            act = nan(n_faces, 1);
            info = struct('method', m, 'percent', percent, 'fps', fps, 'interp_factor', interp_factor, ...
                'rmp_method', rabbit_mesh3d.rmp_code(rmp_method), 'time_s', time, 'seed_start_index', NaN, ...
                'index_shift', NaN, 'min_ms', NaN, 'n_skipped', 0, 'note', '');
            switch m
                case 'df/dt'   % generate_map case 1
                    d = diff(V, 1, 2) / dt;
                    d(d == 0) = NaN;
                    d = d - min(d, [], 2);
                    d = d ./ max(d, [], 2);
                    hit = d >= percent / 100;
                    [any_hit, s] = max(hit, [], 2);
                    s = double(s);
                    s(~any_hit) = NaN;
                    % +-10 samples and 1000 points, as generate_map case 1
                    for f = find(isfinite(s) & s ~= 1)'
                        a = max(1, s(f) - 10);
                        z = min(L - 1, s(f) + 10);
                        tf = linspace(time(a), time(z), 1000);
                        y = interp1(time(a:z), d(f, a:z), tf, 'spline');
                        [~, im] = max(y);
                        act(f) = 1000 * tf(im);
                    end
                    si = s;
                    info.act_app = act;
                case 'peak'   % generate_map case 2
                    [~, ai] = max(V, [], 2);
                    % +-10 samples and 10000 points, as generate_map case 2
                    for f = find(any(isfinite(V), 2) & ai ~= 1)'
                        delta1 = 10; delta2 = 10;
                        if ai(f) - delta1 <= 0, delta1 = ai(f) - 1; end
                        if ai(f) + delta2 > L, delta2 = L - ai(f); end
                        w = ai(f) - delta1:ai(f) + delta2;
                        pf = polyfit(time(w), V(f, w), 2);
                        tf = linspace(time(w(1)), time(w(end)), 10000);
                        [~, im] = max(polyval(pf, tf));
                        act(f) = 1000 * tf(im);
                    end
                    % The app has no start index after the peak method; the peak is used
                    si = double(ai);
                    si(~isfinite(act)) = NaN;
                    info.act_app = act;
                case 'cross-correlation'   % generate_map case 3
                    seed = double(seed_sig(:));
                    ss = rabbit_mesh3d.seed_start(seed, dt, percent);
                    up = interp(seed, interp_factor);
                    good = find(all(isfinite(V), 2) & mean(V, 2) ~= 0);
                    info.n_skipped = nnz(any(isfinite(V), 2)) - numel(good);
                    delay = nan(n_faces, 1);
                    for a = 1:rabbit_mesh3d.CHUNK_FACES:numel(good)
                        g = good(a:min(end, a + rabbit_mesh3d.CHUNK_FACES - 1));
                        U = zeros(numel(up), numel(g));
                        for q = 1:numel(g)
                            U(:, q) = interp(V(g(q), :)', interp_factor);
                        end
                        delay(g) = finddelay(up, U);
                    end
                    act = 1000 * delay * dt / interp_factor;          % vs the seed (the seed: 0)
                    mn = min(act);
                    act_app = act - mn;                                % the app's map (0 = earliest)
                    si = round(act_app / (1000 * dt));
                    seed_si = round((0 - mn) / (1000 * dt));           % the seed against itself: delay 0
                    ish = ss - seed_si;
                    si = si + ish;
                    info.seed_start_index = ss;
                    info.index_shift = ish;
                    if isfinite(ish) && (ish < 1 || ish > L)
                        info.note = sprintf(['index shift %d is outside the window (1-%d; 2-D would stop here): ' ...
                            'the APD origin uses 1000 (k - 1) / fps'], ish, L);
                    end
                    info.min_ms = mn;
                    info.act_app = act_app;
                case 'mid-point'   % generate_map case 4
                    seed = double(seed_sig(:));
                    ss = rabbit_mesh3d.seed_start(seed, dt, percent);
                    good = find(all(isfinite(V), 2) & mean(V, 2) ~= 0);
                    info.n_skipped = nnz(any(isfinite(V), 2)) - numel(good);
                    rmp = rabbit_mesh3d.rmp_code(rmp_method);
                    for a = 1:rabbit_mesh3d.CHUNK_FACES:numel(good)
                        g = good(a:min(end, a + rabbit_mesh3d.CHUNK_FACES - 1));
                        dl = finddelay(seed, V(g, :)');
                        for q = 1:numel(g)
                            v = V(g(q), :);
                            s0 = ss + dl(q);
                            resting_V = rabbit_mesh3d.rest_of(v, s0, rmp, fps);
                            cross_V = (max(v) + resting_V) / 2;
                            beat_signal = interp(v(:), interp_factor);
                            cross_index = find(beat_signal >= cross_V, 1, 'first');
                            if ~isempty(cross_index), act(g(q)) = 1000 * cross_index * dt / interp_factor; end
                        end
                    end
                    si = round(act / (1000 * dt));
                    mn = min(act);
                    info.seed_start_index = ss;
                    info.min_ms = mn;
                    info.act_app = act - mn;
                otherwise
                    error('rabbit_mesh3d:BadMethod', 'Unknown activation method ''%s''.', method);
            end
            info.start_indices = si;
        end

        function [act, zrec] = zero(act, info, map_step, seed_fp)
            %% The map's zero: seed-anchored to the 2-D map (cross-correlation, mid-point) or the window start
            % map_step: act2d_at_seed (the 2-D map at the seed when the map
            % was made), zero (rabbit_activation_zero record) and/or
            % new_zero_ms (the sum of New zero since). zrec.zero_offset_ms:
            % map value + offset = time in the averaged beat (ms)
            if nargin < 4, seed_fp = []; end
            nz = 0;
            if isfield(map_step, 'zero') && isstruct(map_step.zero) && isfield(map_step.zero, 'new_zero_ms')
                nz = double(map_step.zero.new_zero_ms);
            end
            if isfield(map_step, 'new_zero_ms') && ~isempty(map_step.new_zero_ms), nz = double(map_step.new_zero_ms); end
            if isempty(nz) || ~isfinite(nz), nz = 0; end
            a2 = NaN;
            if isfield(map_step, 'act2d_at_seed') && ~isempty(map_step.act2d_at_seed), a2 = double(map_step.act2d_at_seed); end
            raw = act;
            fb = '';
            seed_val = NaN;
            switch info.method
                case {'cross-correlation', 'mid-point'}
                    if strcmp(info.method, 'cross-correlation')
                        seed_val = 0;                                  % the delay against the seed itself
                    elseif ~isempty(seed_fp) && ~isempty(seed_fp.face)
                        s = raw(seed_fp.face);
                        ok = isfinite(s);
                        seed_val = sum(seed_fp.w(ok) .* s(ok)) / sum(seed_fp.w(ok));
                    end
                    if isfinite(a2) && isfinite(seed_val)
                        act = raw - seed_val + a2 - nz;
                        z = 'seed-anchored to the 2-D map';
                    else
                        act = raw - min(raw) - nz;
                        z = 'earliest activation';
                        fb = 'no 2-D value at the seed: the earliest face is 0';
                    end
                    if strcmp(info.method, 'cross-correlation')
                        bt = raw - info.min_ms + rabbit_mesh3d.shift_ms(info);
                    else
                        bt = raw;
                    end
                otherwise
                    act = raw - nz;
                    z = 'start of averaged window';
                    bt = raw;
            end
            d = bt - act;
            off = median(d(isfinite(d)));
            if isempty(off), off = NaN; end
            zrec = struct('method', info.method, 'zero', z, 'new_zero_ms', nz, 'zero_offset_ms', off, ...
                'act2d_at_seed', a2, 'seed_value_3d_ms', seed_val, 'fallback', fb);
        end

        function apd = apd(V, info, apd_percent, rmp_method, fps)
            %% APD<p> per face, the app's APD case (fixed 5 ms / 50 ms windows; xcorr's index shift)
            V = double(V);
            n_faces = size(V, 1);
            apd = nan(n_faces, 1);
            rmp = rabbit_mesh3d.rmp_code(rmp_method);
            sh = rabbit_mesh3d.shift_ms(info);
            if strcmp(info.method, 'cross-correlation') && ~isfinite(sh), return; end
            for f = find(isfinite(info.start_indices) & isfinite(info.act_app))'
                apd(f) = rabbit_mesh3d.apd_core(V(f, :), info.time_s, info.start_indices(f), ...
                    info.act_app(f) + sh, apd_percent, rmp, fps);
            end
        end

        function [apd_ms, m] = apd_trace(v, t_s, act_beat_ms, index_shift_s, apd_percent, rmp_method, start_index)
            %% APD<p> of ONE trace, with its marks (rest, amp, amp_level, t_act, t_end; ms)
            % t_act = act_beat_ms + 1000 index_shift_s (the app's APD
            % origin). start_index: the app's start index; default the
            % sample at t_act
            v = double(v(:)');
            t_s = double(t_s(:)');
            fps = 1 / (t_s(2) - t_s(1));
            if nargin < 4 || isempty(index_shift_s), index_shift_s = 0; end
            t_act = act_beat_ms + 1000 * index_shift_s;
            if nargin < 7 || isempty(start_index)
                start_index = round((t_act / 1000 - t_s(1)) * fps) + 1;
            end
            [apd_ms, m] = rabbit_mesh3d.apd_core(v, t_s, start_index, t_act, apd_percent, ...
                rabbit_mesh3d.rmp_code(rmp_method), fps);
        end

        function b = find_beats(sig, t)
            %% The app's beat finding on one signal (diagnostic): peaks of dx/dt, starts on the doubled axis
            x = double(sig(:));
            t = double(t(:));
            dfdt = diff(x) ./ t(2);
            [~, loc] = findpeaks(dfdt, 'MinPeakHeight', 0.5 * (max(dfdt) - mean(dfdt)), 'MinPeakDistance', 0.05 / t(2));
            act = nan(1, numel(loc));
            for k = 1:numel(loc)
                i0 = max(loc(k) - 10, 1);
                i1 = min(loc(k) + 10, numel(t) - 1);
                tf = linspace(t(i0), t(i1), 1000);
                [~, im] = max(interp1(t(i0:i1), dfdt(i0:i1), tf, 'spline'));
                act(k) = tf(im);
            end
            t2 = 0:t(2) / 2:t(end);
            l2 = [];
            L = NaN;
            if ~isempty(act)
                [~, l2] = min(abs(act - t2.'));
                l2 = l2 - ceil(0.2 * mean(diff(l2)));
                if numel(l2) > 1 && l2(1) < 1, l2 = l2 + 1 - l2(1); end
                if numel(l2) > 2, L = min(diff(l2(1:end - 1))); end
            end
            b = struct('act', act, 'locs', loc(:)', 'locs2', l2, 'L', L);
        end
    end

    methods (Static, Access = private)

        function x = per_face(v, n_faces)
            x = double(v(:));
            if isscalar(x), x = repmat(x, n_faces, 1); end
            if numel(x) ~= n_faces
                error('rabbit_mesh3d:BadSize', 'A per-face value must be scalar or one per face (%d).', n_faces);
            end
        end

        function m = wmedian(vals, w)
            %% Weighted median of each column (NaN skipped); equal weights: MATLAB's median
            [s, o] = sort(vals, 1);
            W = reshape(w(o), size(o));
            W(isnan(s)) = 0;
            cw = cumsum(W, 1);
            tot = cw(end, :);
            half = tot / 2;
            tol = 1e-9 * max(tot, eps);
            k = sum(cw < half - tol, 1) + 1;
            n = size(s, 1);
            k = min(k, n);
            lin = sub2ind(size(s), k, 1:size(s, 2));
            m = s(lin);
            tie = abs(cw(lin) - half) <= tol & k < n;
            if any(tie)
                l2 = sub2ind(size(s), k(tie) + 1, find(tie));
                nxt = s(l2);
                okn = isfinite(nxt);
                mm = m(tie);
                mm(okn) = (mm(okn) + nxt(okn)) / 2;
                m(tie) = mm;
            end
            m(tot <= 0) = NaN;
        end

        function n = num(x)
            if ischar(x) || isstring(x), n = str2double(x); else, n = double(x); end
        end

        function v = field_or(s, name, default)
            v = default;
            if isstruct(s) && isfield(s, name) && ~isempty(s.(name)), v = s.(name); end
        end

        function e = log_entry(step, two_d, three_d, substituted)
            e = struct('step', step, 'two_d', two_d, 'three_d', three_d, 'substituted', logical(substituted));
        end

        function b = bounds_of(geo)
            if isfield(geo, 'bounds'), b = double(geo.bounds); else, b = double(geo.region_bounds_src); end
            b = b(:, 1:4);
        end

        function [fr, vf] = flips_of(geo, n)
            fr = false(1, n);
            if isfield(geo, 'flip_rows') && ~isempty(geo.flip_rows)
                fr = logical(geo.flip_rows(:)');
                if isscalar(fr), fr = repmat(fr, 1, n); end
            end
            vf = repmat({'none'}, 1, n);
            if isfield(geo, 'view_flips') && ~isempty(geo.view_flips), vf = cellstr(geo.view_flips(:)'); end
        end

        function v = flip_view(v, fr, vf)
            %% FlipRows, then left-right, then up-down (cv_split_flip's order)
            if fr, v = flip(v, 1); end
            if contains(vf, 'lr'), v = flip(v, 2); end
            if contains(vf, 'ud'), v = flip(v, 1); end
        end

        function V = read_views(src, idx, geo, rows)
            %% Operator-frame views (only the ROI rows asked for) of the frames idx
            b = rabbit_mesh3d.bounds_of(geo);
            n = size(b, 1);
            [fr, vf] = rabbit_mesh3d.flips_of(geo, n);
            V = cell(1, n);
            if isnumeric(src)
                for k = rows
                    V{k} = rabbit_mesh3d.flip_view(src(b(k, 1):b(k, 3), b(k, 2):b(k, 4), idx), fr(k), vf{k});
                end
            else
                F = src(idx);
                for k = rows
                    V{k} = rabbit_mesh3d.flip_view(F(b(k, 1):b(k, 3), b(k, 2):b(k, 4), :), fr(k), vf{k});
                end
            end
        end

        function x = stack_views(V)
            %% The stacked pixels of the views (op.offsets order) x frames, double
            n = size(V{1}, 3);
            parts = cellfun(@(v) reshape(double(v), [], n), V, 'UniformOutput', false);
            x = vertcat(parts{:});
        end

        function opix = operator_pixels(P, v, geo, sz)
            %% Source pixels of ROI row v -> linear indices in its operator-frame view
            b = rabbit_mesh3d.bounds_of(geo);
            n = size(b, 1);
            [fr, vf] = rabbit_mesh3d.flips_of(geo, n);
            has_hw = isfield(geo, 'src_hw') && ~isempty(geo.src_hw);
            if size(P, 2) == 2 && (size(P, 1) > 1 || ~has_hw)   % [row col] pairs
                r = double(P(:, 1)); c = double(P(:, 2));
            else
                if ~has_hw
                    error('rabbit_mesh3d:NoSourceSize', 'Linear source pixels need geo.src_hw.');
                end
                [r, c] = ind2sub(double(geo.src_hw(1:2)), double(P(:)));
            end
            h = b(v, 3) - b(v, 1) + 1;
            w = b(v, 4) - b(v, 2) + 1;
            rr = r - b(v, 1) + 1;
            cc = c - b(v, 2) + 1;
            in = rr >= 1 & rr <= h & cc >= 1 & cc <= w;
            rr = rr(in); cc = cc(in);
            if fr(v), rr = h - rr + 1; end
            if contains(vf{v}, 'lr'), cc = w - cc + 1; end
            if contains(vf{v}, 'ud'), rr = h - rr + 1; end
            if ~isequal([h w], double(sz(1:2)))
                error('rabbit_mesh3d:ViewSize', 'ROI row %d: the View is %dx%d, the operator''s %dx%d.', ...
                    v, h, w, sz(1), sz(2));
            end
            opix = unique((cc - 1) * h + rr);
        end

        function cams = cams_of(op)
            if ~isfield(op, 'cams') || isempty(op.cams)
                error('rabbit_mesh3d:NoCams', 'The operator has no cameras (op.cams).');
            end
            cams = op.cams;
            if iscell(cams), cams = [cams{:}]; end
        end

        function Sr = sraw_of(op, G, v)
            %% The operator's coverage of ROI row v (face_pixels, before pixel weights and row normalisation)
            if isfield(op, 'Sraw') && numel(op.Sraw) >= v && ~isempty(op.Sraw{v})
                Sr = op.Sraw{v};
                return;
            end
            cams = rabbit_mesh3d.cams_of(op);
            c = cams(v);
            [U, V] = rabbit_multiview_projection.project(c, G.pts);
            if isfield(op, 'visible'), vis = op.visible(:, v); else, vis = op.depth_visible(:, v); end
            sz = op.sizes{v};
            Sr = rabbit_multiview_projection.face_pixels(c, G.pts, G.faces, find(vis), U, V, sz(1), sz(2));
        end

        function m = method_name(method)
            if isnumeric(method)
                names = {'df/dt', 'peak', 'cross-correlation', 'mid-point'};
                m = names{method};
                return;
            end
            switch lower(strtrim(char(method)))
                case {'df/dt', 'dfdt'}, m = 'df/dt';
                case 'peak', m = 'peak';
                case {'cross-correlation', 'xcorr', 'crosscorrelation'}, m = 'cross-correlation';
                case {'mid-point', 'midpoint'}, m = 'mid-point';
                otherwise, m = lower(char(method));
            end
        end

        function c = rmp_code(r)
            if isnumeric(r), c = double(r); return; end
            c = find(strcmpi(strtrim(char(r)), rabbit_mesh3d.RMP_NAMES), 1);
            if isempty(c), c = str2double(r); end
            if ~isfinite(c), error('rabbit_mesh3d:BadRmp', 'Unknown RMP method ''%s''.', char(r)); end
        end

        function s = shift_ms(info)
            %% 1000 time(index_shift) for cross-correlation (the app's APD origin), else 0
            % An index shift outside the window (2-D would stop with an
            % error) uses the time vector's own formula, 1000 (k - 1) / fps
            s = 0;
            if strcmp(info.method, 'cross-correlation')
                k = info.index_shift;
                if ~isfinite(k)
                    s = NaN;
                elseif k >= 1 && k <= numel(info.time_s)
                    s = 1000 * info.time_s(k);
                else
                    s = 1000 * (k - 1) / info.fps;
                end
            end
        end

        function ss = seed_start(seed, dt, percent)
            d = diff(seed) / dt;
            d = d - min(d);
            d = d ./ max(d);
            ss = find(d >= percent / 100, 1, 'first');
            if isempty(ss), ss = NaN; end
        end

        function rest = rest_of(v, s, rmp, fps)
            %% Resting level of one trace (the app's four RMP methods, start index s)
            L = numel(v);
            pre = ceil(0.005 * fps);   % rest ends 5 ms before the upstroke, as generate_map
            rest = NaN;
            if rmp ~= 4 && (~isfinite(s) || s < 1 || s > L), return; end
            switch rmp
                case 1 % Pre: mean from the start to 5 ms before the upstroke
                    rest = mean(v(1:(s - pre)), 'omitnan');
                case 2 % Pre/post: plus from when the trace falls back below it to the end
                    init_rmp = mean(v(1:(s - pre)), 'omitnan');
                    cross_index = min([s + find(v(s:end) <= init_rmp, 1) - 1, L]);
                    rest = mean(v([1:(s - pre), cross_index:L]), 'omitnan');
                case 3 % Pre/post min: plus from the post-AP minimum to 50 ms after it
                    [~, min_postap_loc] = min(v(s:end));
                    min_postap_loc = min_postap_loc + s - 1;
                    end_min_loc = min([min_postap_loc + ceil(0.05 * fps), L]);   % 50 ms after the post-AP minimum
                    rest = mean(v([1:(s - pre), min_postap_loc:end_min_loc]), 'omitnan');
                case 4 % Min: the trace's minimum
                    rest = min(v);
            end
        end

        function [apd, m] = apd_core(v, time, s, t_act_ms, p, rmp, fps)
            %% The app's APD of one trace: repolarisation at (100 - p) % of the amplitude, linear refinement
            L = numel(v);
            apd = NaN;
            m = struct('rest', NaN, 'amp', NaN, 'amp_level', NaN, 't_act', t_act_ms, 't_end', NaN, ...
                'start_index', s, 'repol_index', NaN);
            if ~isfinite(s) || s < 1 || s > L, return; end
            rest = rabbit_mesh3d.rest_of(v, s, rmp, fps);
            amp = max(v) - rest;
            lvl = ((100 - p) / 100) * amp + rest;
            ri = s + min([find(v(s + 1:end) <= lvl, 1, 'first'), numel(v(s:end))]);
            m.rest = rest; m.amp = amp; m.amp_level = lvl; m.repol_index = ri;
            if ri <= numel(time)
                tf = linspace(time(ri - 1), time(ri), 1000);
                vf = interp1(time(ri - 1:ri), v(ri - 1:ri), tf, 'linear');
                k = min([find(vf <= lvl, 1, 'first'), numel(tf)]);
                m.t_end = 1000 * tf(k);
                apd = m.t_end - t_act_ms;
            end
        end

        function X = fill_frames(X, data, fr)
            %% Frames fr re-made by a spline through the others, per face (the app's artefact removal)
            T = size(X, 2);
            keep = setdiff(1:T, fr);
            rows = find(data);
            for a = 1:rabbit_mesh3d.CHUNK_FACES:numel(rows)
                r = rows(a:min(end, a + rabbit_mesh3d.CHUNK_FACES - 1));
                y = interp1(keep, double(X(r, keep))', fr, 'spline');
                X(r, fr) = single(reshape(y, numel(fr), numel(r))');
            end
        end

        function [X, e] = spatial_step(X, pr, b, G, px)
            %% One spatial filter on the surface (Gaussian variance-matched, box disc mean, median disc median)
            type = lower(char(rabbit_mesh3d.field_or(pr, 'type', 'gaussian')));
            n = rabbit_mesh3d.num(rabbit_mesh3d.field_or(pr, 'n', 3));
            ppb = px.pp * b;
            r = n * ppb / sqrt(pi);
            r(~isfinite(r)) = 0;
            switch type
                case {'gaussian', 'gauss'}
                    sg = double(rabbit_mesh3d.field_or(pr, 'sigma', 0.5));
                    v2 = rabbit_mesh3d.kernel2d_variance('gaussian', n, sg);
                    s = rabbit_mesh3d.gauss_sigma_for_variance(v2 * ppb .^ 2, r);
                    X = rabbit_mesh3d.apply_kernel(rabbit_mesh3d.kernel(G, 'gauss', r, s), X);
                    two = sprintf('Gaussian %dx%d, sigma %g px', n, n, sg);
                    three = sprintf('surface Gaussian of the same variance (median sigma %.3f mm, disc r %.3f mm)', ...
                        median(s(isfinite(s) & G.has_data)), median(r(G.has_data)));
                    sub = false;
                case 'box'
                    X = rabbit_mesh3d.apply_kernel(rabbit_mesh3d.kernel(G, 'box', r, []), X);
                    two = sprintf('box %dx%d', n, n);
                    three = sprintf('disc mean of the same area (median r %.3f mm)', median(r(G.has_data)));
                    sub = true;
                case 'median'
                    X = rabbit_mesh3d.disc_median(G, X, r);
                    two = sprintf('median %dx%d', n, n);
                    three = sprintf('area-weighted disc median of the same area (median r %.3f mm)', median(r(G.has_data)));
                    sub = true;
                otherwise
                    error('rabbit_mesh3d:BadKernel', 'Unknown spatial filter ''%s''.', type);
            end
            e = rabbit_mesh3d.log_entry('spatial_filter', two, three, sub);
        end

        function [X, e] = temporal_step(X, data, pr, fps)
            %% Butterworth or FIR as the app designs it, filtfilt along time (double per chunk)
            type = lower(char(rabbit_mesh3d.field_or(pr, 'type', 'butterworth')));
            fc = double(pr.cutoff_hz);
            o = rabbit_mesh3d.num(pr.order);
            switch type
                case 'butterworth'
                    [bb, aa] = butter(o, fc / (fps / 2), 'low');
                    two = sprintf('Butterworth %g Hz, order %d', fc, o);
                case 'fir'
                    bb = firpm(o, [0, fc, fc * 1.25, fps / 2] ./ (fps / 2), [1, 1, 0, 0]);
                    aa = 1;
                    two = sprintf('FIR %g Hz, order %d', fc, o);
                otherwise
                    error('rabbit_mesh3d:BadFilter', 'Unknown temporal filter ''%s''.', type);
            end
            rows = find(data);
            for a = 1:rabbit_mesh3d.CHUNK_FACES:numel(rows)
                r = rows(a:min(end, a + rabbit_mesh3d.CHUNK_FACES - 1));
                X(r, :) = single(filtfilt(bb, aa, double(X(r, :))')');
            end
            e = rabbit_mesh3d.log_entry('temporal_filter', two, 'the same filter per face (filtfilt)', false);
        end

        function [X, e] = bias_step(X, data, name, pr, fps, b, G, px)
            %% The three bias removals per face (window: each face's own disc)
            T = size(X, 2);
            time = (0:T - 1) / fps;
            rows = find(data);
            switch name
                case 'remove_bias_poly'
                    deg = rabbit_mesh3d.num(pr.degree);
                    for a = 1:rabbit_mesh3d.CHUNK_FACES:numel(rows)
                        r = rows(a:min(end, a + rabbit_mesh3d.CHUNK_FACES - 1));
                        x = double(X(r, :))';
                        live = ~all(x == 0, 1) & ~all(isnan(x), 1);
                        x(:, live) = detrend(x(:, live), deg);
                        X(r, :) = single(x');
                    end
                    e = rabbit_mesh3d.log_entry(name, sprintf('remove bias, polynomial degree %d', deg), ...
                        'the same per face', false);
                case 'remove_bias_slow'
                    rabbit_mesh3d.need_msbackadj();
                    ws = double(pr.window_s); ss = double(pr.step_s);
                    for a = 1:rabbit_mesh3d.CHUNK_FACES:numel(rows)
                        r = rows(a:min(end, a + rabbit_mesh3d.CHUNK_FACES - 1));
                        x = double(X(r, :))';
                        live = find(~all(x == 0, 1) & ~all(isnan(x), 1));
                        y = msbackadj(time(:), x(:, live), 'WindowSize', ws, 'StepSize', ss);
                        y = y - min(y, [], 1);
                        x(:, live) = y ./ max(y, [], 1);
                        X(r, :) = single(x');
                    end
                    e = rabbit_mesh3d.log_entry(name, 'remove bias, slow (msbackadj)', 'the same per face', false);
                case 'remove_bias_window'
                    rabbit_mesh3d.need_msbackadj();
                    bx = rabbit_mesh3d.num(pr.box_px);
                    r = bx * px.pp * b / sqrt(pi);
                    r(~isfinite(r)) = 0;
                    Mx = rabbit_mesh3d.apply_kernel(rabbit_mesh3d.kernel(G, 'box', r, []), X);
                    for a = 1:rabbit_mesh3d.CHUNK_FACES:numel(rows)
                        q = rows(a:min(end, a + rabbit_mesh3d.CHUNK_FACES - 1));
                        m = double(Mx(q, :))';
                        live = find(~all(m == 0, 1) & ~all(isnan(m), 1));
                        y = msbackadj(time(:), m(:, live), 'WindowSize', double(pr.sub_window_s), ...
                            'StepSize', double(pr.sub_step_s));
                        base = zeros(size(m));
                        base(:, live) = m(:, live) - y;
                        X(q, :) = X(q, :) - single(base');
                    end
                    e = rabbit_mesh3d.log_entry(name, sprintf('remove bias, window %d px', bx), ...
                        sprintf(['each face''s own disc of the box''s area (median r %.3f mm); ' ...
                        'the box step is not needed'], median(r(G.has_data))), true);
            end
        end

        function need_msbackadj()
            if exist('msbackadj', 'file') ~= 2
                error('rabbit_mesh3d:Missing', ...
                    'Remove bias (slow or window) needs msbackadj (Bioinformatics Toolbox), which is not installed.');
            end
        end

        function m = nan_mean(W, dim)
            %% nanmean as beat_averaging uses it
            if exist('nanmean', 'file') == 2
                m = nanmean(W, dim); %#ok<NANMEAN>
            else
                m = mean(W, dim, 'omitnan');
            end
        end

        function [pflip, pmax] = polarity_of(source)
            pflip = false;
            pmax = NaN;
            if ~isfield(source, 'polarity_flipped') || isempty(source.polarity_flipped), return; end
            p = source.polarity_flipped;
            if isstruct(p)
                pflip = isfield(p, 'flipped') && logical(p.flipped);
                if isfield(p, 'max'), pmax = double(p.max); end
            else
                pflip = logical(p);
                if isfield(source, 'polarity_max'), pmax = double(source.polarity_max); end
            end
            if pflip && ~isfinite(pmax)
                error('rabbit_mesh3d:Polarity', 'The polarity flip at load has no recorded maximum.');
            end
        end

        function F = read_fits(parts, nfr, hw, fidx, rows_flipped, pflip, pmax)
            %% Frames fidx (file numbering over the parts) as the app loads them
            F = zeros(hw(1), hw(2), numel(fidx));
            off = [0 cumsum(nfr)];
            if any(fidx < 1 | fidx > off(end))
                error('rabbit_mesh3d:FrameRange', 'Frame %d is not in the recording (%d frames).', ...
                    max(fidx), off(end));
            end
            [fs, o] = sort(fidx);
            % Contiguous runs within one part
            pk = discretize(fs, off + 0.5);
            brk = [true, diff(fs) ~= 1 | diff(pk) ~= 0];
            st = find(brk);
            en = [st(2:end) - 1, numel(fs)];
            for k = 1:numel(st)
                p = pk(st(k));
                a = fs(st(k)) - off(p);
                z = fs(en(k)) - off(p);
                blk = fitsread(parts{p}, 'PixelRegion', {[1 hw(1)], [1 hw(2)], [a z]});
                F(:, :, o(st(k):en(k))) = blk;
            end
            if rows_flipped, F = flip(F, 1); end
            if pflip, F = pmax - F; end
        end

        function tf = same_mtime(rec, dn)
            try
                if isnumeric(rec)
                    tf = abs(double(rec) - dn) < 2 / 86400;
                elseif isdatetime(rec)
                    tf = abs(datenum(rec) - dn) < 2 / 86400; %#ok<DATNM>
                else
                    t = datetime(char(rec), 'InputFormat', 'yyyy-MM-dd''T''HH:mm:ss');
                    tf = abs(datenum(t) - dn) < 2 / 86400; %#ok<DATNM>
                end
            catch
                tf = true;   % a date that cannot be read is not checked (bytes and frame 1 still are)
            end
        end

        function tick(progress, frac, t0, msg)
            %% Progress with the time left; false from progress stops the run
            if isempty(progress), return; end
            if ~isempty(t0) && frac > 0.02
                left = toc(t0) * (1 - frac) / frac;
                if left >= 90
                    msg = sprintf('%s, about %d min left', msg, round(left / 60));
                elseif left >= 5
                    msg = sprintf('%s, about %d s left', msg, round(left / 5) * 5);
                end
            end
            if ~progress(frac, msg)
                error('rabbit_mesh3d:cancelled', 'Cancelled.');
            end
        end
    end
end
