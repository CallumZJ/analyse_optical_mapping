classdef rabbit_viewer3d
    %% The 3D viewer's parts: cut style, Align with 2D, the AP tab, the source sets and their labels
    % Collin Snitchler
    % 07.12.2026
    % Purpose: drawing and maths the Visualise window needs for the 3D
    %          processed set. The window
    %          (rabbit_reconstruction_tab) places the controls and calls:
    %   src_set = rabbit_viewer3d.source_set(run_dir, name)   files and labels of one set
    %   h   = rabbit_viewer3d.cut_style(ax, verts, faces_kept, G_or_normals, opts)
    %   A   = rabbit_viewer3d.align_model(run_dir)        Align with 2D (cached per run)
    %   rabbit_viewer3d.align_on(fig, A) / align_show(fig, layer) / align_refresh(fig) / align_off(fig)
    %   rabbit_viewer3d.align_info_refresh(fig)   the aligned CV note in the CV panel's (i) tooltip
    %   rabbit_viewer3d.signals_tab(tab, run_dir, main_camera)   the AP and APD<p> tab
    %   rabbit_viewer3d.signals_virtual(tab, tf)   Compare with 3D to 2D on the AP tab, shown when
    %                   a virtual run is linked (rabbit_virtual2d); tf omitted: the checkbox's value
    %   name = rabbit_viewer3d.apd_name(p)
    % Files read from outputs/reprojection/mesh3d/:
    %   om2d.mat        canvas_hw, binning, activation, apd, cv_speed, roi_masks,
    %                   seed_rc, stack_idx, stack_raw, time_s, video_normalisation,
    %                   detect_signal, detect_time, beats, map_method,
    %                   apd_percent, rmp_method, index_shift_s, zero_offset_ms
    %   align_3d.mat    rows (struct: view, canvas_idx, B), canvas_hw (unbinned),
    %                   canvas_hw_binned, binning, act_canvas_3d, apd_canvas_3d,
    %                   cv_image_plane_3d
    %   series_3d.mat   V_act, V_apd (faces x L), time_s, zero_offset_ms
    %   signals_3d.mat  roi (face, w, averaged, pre_average), seed (face, w),
    %                   time_pre_s or fps_pre, map_method, rmp_method
    %   *_3d.cdf / *_projected.cdf face values (0 = no value, as in RHYTHM's
    %   files; the confidence classes say which faces have one)
    % Time base: map value + zero_offset_ms = time in the averaged beat (ms)
    % Align options: appdata viewer3d_align_view (0 = All Views, k = View k)
    % and viewer3d_align_only2d, set by the window before align_refresh

    properties (Constant)
        % Fixed names used in every label, popup, legend, caption and CSV
        LABELS = struct( ...
            'app2d', '2D (app)', ...
            'cross', '2D projected (cross-check)', ...
            'd3', '3D processed', ...
            'd3_first', '3D processed (on the heart''s surface)', ...
            'showing_3d', 'Showing: 3D processed (on the heart''s surface)', ...
            'showing_cross', 'Showing: 2D projected (cross-check)', ...
            'speed_image', 'image-plane speed (m/s)', ...
            'speed_tilt', 'image-plane speed, tilt-corrected (m/s)', ...
            'speed_surface', 'speed on the surface (m/s)', ...
            'speed_apparent', 'apparent speed on the surface (m/s), not CV', ...
            'cv_title_3d', 'CV: speed on the surface', ...
            'cut_legend', 'Black line: atria cut. Dark grey: inside of the wall. Light grey: no value.', ...
            'align_status', '3D: Views blended, on the surface, rim kept; 2D: each View alone, image plane.', ...
            'seed_same', 'The seed has the same time in both by construction.', ...
            'seed_differs', 'Both maps start at the averaged window (df/dt or peak); the seed times may differ.', ...
            'align_no_data', 'grey/blank: no data or cut away', ...
            'align_cv_3d', 'from 3D activation', ...
            'align_cv_3d_full', 'image-plane speed from the 3D activation, computed as in the 2D app', ...
            'align_tip_head', 'While aligned with 2D:', ...
            'arrows_hidden', 'arrows hidden while aligned', ...
            'ap_x', 'Time in the averaged beat (ms, 0 = map zero)', ...
            'ap_y', 'Mean of locally normalised traces, rescaled 0-1', ...
            'no_om2d', ['No 2D results were saved with this run; Redo projection with the recording loaded ' ...
                'to compare.'], ...
            'real', 'Raw to 2D', ...
            'raw3d', 'Raw to 3D', ...
            'virtual', '3D to 2D', ...
            'virtual_what', '3D to 2D: the 3D data imaged back into the Views and processed as a recording.', ...
            'virtual_box', 'Compare with 3D to 2D', ...
            'virtual_title', 'Averaged AP, ROI 1: Raw to 2D, Raw to 3D and 3D to 2D', ...
            'versions_title', 'Raw to 2D, Raw to 3D and 3D to 2D', ...
            'virtual_x', 'Time in the averaged window (ms, 0 = window start)', ...
            'views', {{'View1', 'View2', 'View3', 'View4'}})
        COL_2D = [0 0 0];               % 2D (app) curves
        COL_VIRTUAL = [0.9 0.62 0];     % 3D to 2D curves (as the paper figure)
        COL_3D = [0 0.45 0.74];         % 3D processed curves
        COL_CROSS = [0.5 0.5 0.5];      % cross-check curves (dashed)
        INSIDE_GREY = [0.45 0.45 0.45]; % inside of the wall, darker than the no-value grey
        NO_VALUE_GREY = [0.75 0.75 0.75];
        LAYERS = {'2d', 'cross', '3d'};
        ALIGN_ROLES = {'video', 'projected', 'apd_map', 'cv'};
        ALIGN_QUANTITY = {'video', 'activation', 'apd', 'cv'};
        ALIGN_LABEL_ROOM = 0.18;        % label room before the labels are drawn (then their measured height)
    end

    methods (Static)

        %% Names and source sets

        function name = apd_name(p)
            %% "APD<p>" from the recorded apd_percent (a number or a record with it); "APD80" without one
            name = 'APD80';
            if isstruct(p)
                if isfield(p, 'apd_percent'), p = p.apd_percent; else, return; end
            end
            if ischar(p) || isstring(p), p = str2double(p); end
            if isnumeric(p) && isscalar(p) && isfinite(p) && p > 0 && p < 100
                name = ['APD' num2str(double(p))];
            end
        end

        function t = layer_label(layer)
            %% The fixed name of a layer: '2d', 'cross', '3d'
            L = rabbit_viewer3d.LABELS;
            switch layer
                case '2d', t = L.app2d;
                case 'cross', t = L.cross;
                otherwise, t = L.d3;
            end
        end

        function src_set = source_set(run_dir, name)
            %% Folder, files and labels of one face-data set: '3d' or 'cross'; '' = the one shown by default
            % The 3D set is the default when mesh3d_manifest.json says
            % 'made' and its projection_id is the current projection's;
            % else the cross-check, with note "3D maps: not made (<why>)"
            if nargin < 2 || isempty(name), name = ''; end
            L = rabbit_viewer3d.LABELS;
            proj = fullfile(char(run_dir), 'outputs', 'reprojection');
            m3 = fullfile(proj, 'mesh3d');
            [ok3, why3, man] = rabbit_viewer3d.mesh3d_state(run_dir);
            name = lower(char(name));
            if any(strcmp(name, {'3d', lower(L.d3)}))
                name = '3d';
            elseif any(strcmp(name, {'cross', lower(L.cross)}))
                name = 'cross';
            elseif ok3
                name = '3d';
            else
                name = 'cross';
            end
            src_set = struct('name', name, 'run_dir', char(run_dir), 'proj_dir', proj, 'mesh3d_dir', m3);
            src_set.om2d = fullfile(m3, 'om2d.mat');
            src_set.align = fullfile(m3, 'align_3d.mat');
            src_set.series = fullfile(m3, 'series_3d.mat');
            src_set.signals = fullfile(m3, 'signals_3d.mat');
            src_set.mesh3d_manifest = fullfile(m3, 'mesh3d_manifest.json');
            src_set.made_3d = ok3;
            src_set.why_3d = why3;
            src_set.note = '';
            if ~ok3, src_set.note = sprintf('3D maps: not made (%s)', why3); end
            if strcmp(name, '3d')
                src_set.label = L.d3;
                src_set.header = L.showing_3d;
                src_set.folder = m3;
                src_set.activation_ply = fullfile(m3, 'activation_3d.ply');
                src_set.activation_cdf = fullfile(m3, 'activation_3d.cdf');
                src_set.apd_ply = fullfile(m3, 'apd_3d.ply');
                src_set.apd_cdf = fullfile(m3, 'apd_3d.cdf');
                src_set.cv_ply = fullfile(m3, 'cv_3d.ply');
                src_set.cv_cdf = fullfile(m3, 'cv_3d.cdf');
                src_set.cv_direction = fullfile(m3, 'cv_direction_3d.mat');
                src_set.confidence = repmat({fullfile(m3, 'confidence_3d.mat')}, 1, 3);
                src_set.video = fullfile(m3, 'om_video_3d.mat');
                src_set.manifest = src_set.mesh3d_manifest;
                src_set.cv_title = L.cv_title_3d;
                src_set.cv_bar = L.speed_surface;
                src_set.cv_bar_apparent = L.speed_apparent;
                src_set.csv_suffix = '_3d';
                src_set.available = ok3;
            else
                src_set.label = L.cross;
                src_set.header = L.showing_cross;
                src_set.folder = proj;
                src_set.activation_ply = fullfile(proj, 'activation_projected.ply');
                src_set.activation_cdf = fullfile(proj, 'activation_projected.cdf');
                src_set.apd_ply = fullfile(proj, 'apd_projected.ply');
                src_set.apd_cdf = fullfile(proj, 'apd_projected.cdf');
                src_set.cv_ply = fullfile(proj, 'cv_projected.ply');
                src_set.cv_cdf = fullfile(proj, 'cv_projected.cdf');
                src_set.cv_direction = fullfile(proj, 'cv_direction.mat');
                src_set.confidence = {fullfile(proj, 'activation_confidence.mat'), ...
                    fullfile(proj, 'apd_confidence.mat'), fullfile(proj, 'cv_confidence.mat')};
                src_set.video = fullfile(proj, 'om_video_projected.mat');
                src_set.manifest = fullfile(proj, 'reprojection_manifest.json');
                src_set.cv_title = '';   % the window's own title
                src_set.cv_bar = L.speed_image;
                src_set.cv_bar_apparent = rabbit_reconstruction_tab.CV_APPARENT_BAR();
                src_set.csv_suffix = '';
                src_set.available = exist(src_set.activation_ply, 'file') == 2;
            end
            src_set.apd_name = rabbit_viewer3d.apd_name(rabbit_viewer3d.apd_percent_of(run_dir, man));
        end

        function t = seed_sentence(src)
            %% The Align line on the seed: same time only when the 3D zero is seed-anchored ('' when not recorded)
            % src: a run folder or the mesh3d manifest (struct)
            L = rabbit_viewer3d.LABELS;
            t = '';
            man = src;
            if ~isstruct(src)
                [~, ~, man] = rabbit_viewer3d.mesh3d_state(src);
            end
            z = '';
            try
                z = char(man.seed.zero.zero);
            catch
            end
            if isempty(z), return; end
            if contains(lower(z), 'seed-anchored'), t = L.seed_same; else, t = L.seed_differs; end
        end

        function [ok, why, man] = mesh3d_state(run_dir)
            %% Is the 3D set made, and made for the current projection? why: short reason when not
            % The rule is rabbit_reconstruction_tab.mesh3d_state (the Results row uses it too)
            st = rabbit_reconstruction_tab.mesh3d_state(run_dir);
            ok = st.made;
            why = st.why;
            man = st.manifest;
        end

        function p = apd_percent_of(run_dir, man)
            %% The run's recorded APD percent: the 3D record, om2d.mat, then the APD projection's record
            p = [];
            if nargin >= 2 && isstruct(man) && isfield(man, 'apd_percent'), p = man.apd_percent; end
            if isempty(p)
                f = fullfile(char(run_dir), 'outputs', 'reprojection', 'mesh3d', 'om2d.mat');
                if exist(f, 'file') == 2
                    try
                        w = load(f, 'apd_percent');
                        if isfield(w, 'apd_percent'), p = w.apd_percent; end
                    catch
                    end
                end
            end
            if isempty(p)
                f = fullfile(char(run_dir), 'outputs', 'reprojection', 'apd_reprojection_manifest.json');
                if exist(f, 'file') == 2
                    try
                        j = jsondecode(fileread(f));
                        if isfield(j, 'apd_percent'), p = j.apd_percent; end
                    catch
                    end
                end
            end
        end

        %% Black cut rim, dark-grey inside

        function h = cut_style(ax, verts, faces_kept, G_or_normals, opts)
            %% Black line along the atria cut and a dark-grey inside, for a mesh panel after the cut
            % faces_kept: k x 3 vertex indices. G_or_normals: [] (winding
            % normals, one global sign), vertex normals (nV x 3) or a struct
            % with vertex_normals. Inside moved inwards by 0.002 x the box
            % diagonal, rim outwards by half that (no z-fighting); both are
            % hidden from findobj and take no clicks
            if nargin < 5 || isempty(opts), opts = struct(); end
            off_frac = rabbit_viewer3d.field_or(opts, 'inside_offset', 0.002);
            colour = rabbit_viewer3d.field_or(opts, 'inside_colour', rabbit_viewer3d.INSIDE_GREY);
            lw = rabbit_viewer3d.field_or(opts, 'line_width', 1.5);
            h = struct('rim', gobjects(0), 'inside', gobjects(0));
            verts = double(verts);
            F = double(faces_kept);
            if isempty(F) || isempty(verts), return; end
            used = unique(F(:));
            diag_len = norm(max(verts(used, :), [], 1) - min(verts(used, :), [], 1));
            off = off_frac * diag_len;
            N = [];
            if isnumeric(G_or_normals) && size(G_or_normals, 1) == size(verts, 1) && size(G_or_normals, 2) == 3
                N = double(G_or_normals);
            elseif isstruct(G_or_normals) && isfield(G_or_normals, 'vertex_normals') && ...
                    size(G_or_normals.vertex_normals, 1) == size(verts, 1)
                N = double(G_or_normals.vertex_normals);
            end
            if isempty(N), N = rabbit_viewer3d.vertex_normals(verts, F); end
            len = vecnorm(N, 2, 2);
            N = N ./ len;
            N(~(len > 0), :) = 0;   % zero normals: not moved
            h.inside = patch(ax, 'Faces', F, 'Vertices', verts - off * N, 'FaceColor', colour, ...
                'EdgeColor', 'none', 'FaceLighting', 'gouraud', 'BackFaceLighting', 'reverselit', ...
                'AmbientStrength', 0.6, 'DiffuseStrength', 0.4, 'SpecularStrength', 0, ...
                'Tag', 'viewer_inside', 'HandleVisibility', 'off', 'PickableParts', 'none', 'HitTest', 'off');
            E = rabbit_viewer3d.boundary_edges(F);
            P = verts + 0.5 * off * N;
            n = size(E, 1);
            xyz = nan(3 * n, 3);
            xyz(1:3:end, :) = P(E(:, 1), :);
            xyz(2:3:end, :) = P(E(:, 2), :);
            h.rim = line(ax, xyz(:, 1), xyz(:, 2), xyz(:, 3), 'Color', 'k', 'LineWidth', lw, ...
                'Clipping', 'off', 'Tag', 'viewer_cut_rim', 'HandleVisibility', 'off', ...
                'PickableParts', 'none', 'HitTest', 'off');
        end

        function E = boundary_edges(F)
            %% Edges used by one face only (sorted vertex pairs)
            E = sort([F(:, [1 2]); F(:, [2 3]); F(:, [3 1])], 2);
            [u, ~, e] = unique(E, 'rows');
            n = accumarray(e, 1);
            E = u(n == 1, :);
        end

        function N = vertex_normals(verts, F)
            %% Area-weighted winding normals at the vertices, one global sign (outward)
            % The sign: the area-weighted normals point away from the centre
            % of the used vertices on the whole (signed volume > 0), so
            % every face keeps its winding and only the sign of all is set
            p1 = verts(F(:, 1), :); p2 = verts(F(:, 2), :); p3 = verts(F(:, 3), :);
            n = cross(p2 - p1, p3 - p1, 2);   % twice the area, winding direction
            c0 = mean(verts(unique(F(:)), :), 1);
            if sum(sum(n .* ((p1 + p2 + p3) / 3 - c0), 2)) < 0, n = -n; end
            nv = size(verts, 1);
            N = zeros(nv, 3);
            for k = 1:3
                N = N + [accumarray(F(:, k), n(:, 1), [nv 1]), accumarray(F(:, k), n(:, 2), [nv 1]), ...
                    accumarray(F(:, k), n(:, 3), [nv 1])];
            end
        end

        %% Align with 2D

        function A = align_model(run_dir)
            %% Per-View images of every map panel and layer on the app's binned canvas (cached per run)
            % A.ok false with A.why (a tooltip sentence) when om2d.mat or
            % align_3d.mat is missing. Layers: '2d' the app's maps, 'cross'
            % and '3d' face values back-projected through the operator
            % (the projection operator) then NaN-mean over each b x b block
            persistent cache
            L = rabbit_viewer3d.LABELS;
            s3 = rabbit_viewer3d.source_set(run_dir, '3d');
            sx = rabbit_viewer3d.source_set(run_dir, 'cross');
            A = struct('ok', false, 'why', '', 'run_dir', char(run_dir));
            if exist(s3.om2d, 'file') ~= 2
                A.why = 'Align needs the 2D results saved with the run (om2d.mat); Redo projection with the recording loaded.';
                return;
            end
            if exist(s3.align, 'file') ~= 2
                A.why = 'Align needs the 3D processed set (align_3d.mat); Redo projection.';
                return;
            end
            cv_man = fullfile(sx.proj_dir, 'cv_reprojection_manifest.json');
            key = rabbit_viewer3d.files_key({s3.om2d, s3.align, s3.activation_cdf, s3.apd_cdf, s3.cv_cdf, ...
                sx.activation_cdf, sx.apd_cdf, sx.cv_cdf, s3.video, sx.video, s3.series, cv_man});
            if isstruct(cache) && isfield(cache, 'key') && strcmp(cache.key, key)
                A = cache.A;
                return;
            end
            O = load(s3.om2d);
            W = load(s3.align);
            [hw, b, hwu] = rabbit_viewer3d.canvas_sizes(O, W);
            rows = rabbit_viewer3d.binned_pixels(rabbit_viewer3d.align_rows(W), hwu, hw, b);
            n_faces = 0;
            for k = 1:numel(rows)
                n_faces = max(n_faces, size(rows(k).B, 2));
            end
            A.hw = hw;
            A.binning = b;
            A.rows = rows;
            A.n_faces = n_faces;
            vm = zeros(hw);
            for k = 1:numel(rows)
                p = rows(k).pix(rows(k).pix > 0);
                vm(p) = rows(k).view;
            end
            A.view_map = vm;
            A.views = unique(vm(vm > 0))';
            % Face values of both mesh sets (NaN where no value)
            act3 = rabbit_viewer3d.face_values(s3, 1, n_faces);
            apd3 = rabbit_viewer3d.face_values(s3, 2, n_faces);
            actx = rabbit_viewer3d.face_values(sx, 1, n_faces);
            apdx = rabbit_viewer3d.face_values(sx, 2, n_faces);
            cvx = rabbit_viewer3d.face_values(sx, 3, n_faces);
            img = @(v) rabbit_viewer3d.canvas_from_faces(A, v);
            stored = @(f, v) rabbit_viewer3d.stored_or(W, f, hw, v, A);
            A.q = struct();
            A.q.activation = struct('l2d', rabbit_viewer3d.canvas_of(O, 'activation', hw), 'lcross', img(actx), ...
                'l3d', stored('act_canvas_3d', act3));
            A.q.apd = struct('l2d', rabbit_viewer3d.canvas_of(O, 'apd', hw), 'lcross', img(apdx), ...
                'l3d', stored('apd_canvas_3d', apd3));
            A.q.cv = struct('l2d', rabbit_viewer3d.canvas_of(O, 'cv_speed', hw), 'lcross', img(cvx), ...
                'l3d', stored('cv_image_plane_3d', []));
            % The video: 2D frames from the averaged stack, 3D and
            % cross-check frames back-projected one at a time
            A.video = rabbit_viewer3d.align_video(O, s3, sx, hw);
            A.mask2d = struct('activation', isfinite(A.q.activation.l2d), 'apd', isfinite(A.q.apd.l2d), ...
                'cv', isfinite(A.q.cv.l2d), 'video', A.video.l2d_mask);
            p = rabbit_viewer3d.apd_name(rabbit_viewer3d.field_or(O, 'apd_percent', []));
            % CV while aligned: every layer is image-plane speed, so the
            % range is the 2D app's (recorded), else 5-95 % of the 2D map;
            % the bar names the quantity only (the range is in the panel label)
            [A.cv_clim, A.cv_note] = rabbit_viewer3d.cv_range_2d(O, A.q.cv.l2d);
            A.bar = struct('activation', 'activation (ms)', 'apd', [p ' (ms)'], ...
                'cv', L.speed_image, 'video', 'OM signal (normalised)');
            % Views the 2D CV record flags as nearly simultaneous (0: the whole map)
            A.cv_apparent = rabbit_viewer3d.cv_apparent_views(cv_man);
            A.has_cross = any(isfinite(actx));
            A.seed_note = rabbit_viewer3d.seed_sentence(run_dir);
            A.ok = true;
            cache = struct('key', key, 'A', A);
        end

        function img = canvas_from_faces(A, vals)
            %% Face values to the app's binned canvas: back-projection per View, then NaN-mean per b x b block
            N = prod(A.hw);
            img = nan(A.hw);
            vals = double(vals(:));
            if isempty(vals) || numel(vals) ~= A.n_faces, return; end
            ok = isfinite(vals);
            v0 = vals;
            v0(~ok) = 0;
            s = zeros(N, 1);
            n = zeros(N, 1);
            for k = 1:numel(A.rows)
                B = A.rows(k).B;
                den = full(B * double(ok));
                pv = full(B * v0) ./ den;
                p = A.rows(k).pix;
                use = p > 0 & den > 0 & isfinite(pv);
                s = s + accumarray(p(use), pv(use), [N 1]);
                n = n + accumarray(p(use), 1, [N 1]);
            end
            img(n > 0) = s(n > 0) ./ n(n > 0);
        end

        function align_on(fig, A)
            %% Show each data panel as the app's 2D canvas: hide the 3D panels, one overlay axes per panel
            % Saves the Visible of every child of the four data axes and of
            % their colour bars (restored exactly by align_off), turns off
            % Rotate/Pan/Zoom first, and sets the f key (2D <-> 3D)
            if ~isstruct(A) || ~A.ok, return; end
            if isappdata(fig, 'viewer3d_align'), rabbit_viewer3d.align_off(fig); end
            try
                rotate3d(fig, 'off'); pan(fig, 'off'); zoom(fig, 'off');
            catch
            end
            roles = rabbit_viewer3d.ALIGN_ROLES;
            qs = rabbit_viewer3d.ALIGN_QUANTITY;
            drawnow;   % the panels' positions as laid out (a colour bar shrinks its axes only when drawn)
            saved = struct('h', {}, 'vis', {});
            ov = struct('role', {}, 'q', {}, 'src', {}, 'ax', {}, 'img', {}, 'outline', {}, 'label', {}, 'cb', {}, ...
                'names', {});
            for t = 1:numel(roles)
                % No OM video on the mesh: the video panel keeps its own message
                if strcmp(qs{t}, 'video') && ~rabbit_viewer3d.has_video(fig), continue; end
                src = findobj(fig, 'Type', 'axes', 'Tag', ['panel_' roles{t}]);
                if isempty(src), continue; end
                src = src(1);
                hh = findall(src);
                if isprop(src, 'Colorbar') && ~isempty(src.Colorbar) && isgraphics(src.Colorbar)
                    hh = [hh; findall(src.Colorbar)]; %#ok<AGROW>
                end
                if isprop(src, 'Legend') && ~isempty(src.Legend) && isgraphics(src.Legend)
                    hh = [hh; findall(src.Legend)]; %#ok<AGROW>
                end
                hh = hh(isprop(hh, 'Visible'));
                saved(end+1) = struct('h', hh, 'vis', {get(hh, 'Visible')}); %#ok<AGROW>
                set(hh, 'Visible', 'off');
                a = axes('Parent', src.Parent, 'Units', src.Units, 'Position', src.Position, ...
                    'Tag', ['viewer_align_' roles{t}], 'Color', rabbit_viewer3d.NO_VALUE_GREY, ...
                    'XTick', [], 'YTick', [], 'YDir', 'reverse', 'Box', 'on', 'Layer', 'top', ...
                    'DataAspectRatio', [1 1 1], 'NextPlot', 'add');
                im = struct();
                for l = rabbit_viewer3d.LAYERS
                    im.(['l' l{1}]) = image(a, 'CData', nan(A.hw), 'CDataMapping', 'scaled', ...
                        'AlphaData', zeros(A.hw), 'Tag', ['viewer_align_layer_' l{1}], 'Visible', 'off', ...
                        'HitTest', 'off');
                end
                o = line(a, NaN, NaN, 'Color', 'k', 'LineWidth', 0.5, 'Tag', 'viewer_align_outline', ...
                    'HitTest', 'off');
                lab = text(a, 0.01, 0.99, '', 'Units', 'normalized', 'VerticalAlignment', 'top', ...
                    'Interpreter', 'none', 'FontSize', 9, 'BackgroundColor', [1 1 1], 'Margin', 1, ...
                    'Tag', 'viewer_align_label', 'HitTest', 'off');
                cb = colorbar(a, 'Location', 'eastoutside');
                set(a, 'Position', src.Position);
                if isprop(src, 'Colorbar') && ~isempty(src.Colorbar) && isgraphics(src.Colorbar)
                    cb.Position = src.Colorbar.Position;
                end
                ov(end+1) = struct('role', roles{t}, 'q', qs{t}, 'src', src, 'ax', a, 'img', im, ...
                    'outline', o, 'label', lab, 'cb', cb, 'names', gobjects(0)); %#ok<AGROW>
            end
            if isempty(ov)
                for k = 1:numel(saved), set(saved(k).h, {'Visible'}, rabbit_viewer3d.as_cell(saved(k).vis)); end
                return;
            end
            st = struct('A', A, 'saved', saved, 'ov', ov, 'layer', '3d', 'view', 0, 'only2d', true, ...
                'framed', NaN, 'link', [], 'prev_key', {get(fig, 'WindowKeyPressFcn')}, ...
                'mosaic', rabbit_viewer3d.align_mosaic(A, NaN, 1), 'cv_note', A.cv_note, 'cv_typed', false);
            if numel(ov) > 1, st.link = linkprop([ov.ax], {'XLim', 'YLim'}); end
            setappdata(fig, 'viewer3d_align', st);
            set(fig, 'WindowKeyPressFcn', @(f, e) rabbit_viewer3d.align_key(f, e));
            rabbit_viewer3d.align_refresh(fig);
            rabbit_viewer3d.align_show(fig, st.layer);
        end

        function align_show(fig, layer)
            %% Show one layer ('2d' | 'cross' | '3d') in every overlay: a Visible toggle and the labels
            if ~isappdata(fig, 'viewer3d_align'), return; end
            st = getappdata(fig, 'viewer3d_align');
            if ~any(strcmp(layer, rabbit_viewer3d.LAYERS)), return; end
            for k = 1:numel(st.ov)
                o = st.ov(k);
                for l = rabbit_viewer3d.LAYERS
                    set(o.img.(['l' l{1}]), 'Visible', rabbit_viewer3d.on_off(strcmp(l{1}, layer)));
                end
                set(o.label, 'String', rabbit_viewer3d.align_label_parts(st, o.q, layer));   % wrapped below
                rabbit_viewer3d.fit_label(o.label);
                % The CV bar names the quantity only (the layer is in the
                % panel label); apparent speed when the 2D CV record says so
                if strcmp(o.q, 'cv')
                    bar = st.A.bar.cv;
                    if rabbit_viewer3d.cv_apparent_at(st.A.cv_apparent, st.view)
                        bar = rabbit_reconstruction_tab.CV_APPARENT_BAR;
                    end
                else
                    bar = sprintf('%s: %s', rabbit_viewer3d.layer_label(layer), st.A.bar.(o.q));
                end
                ylabel(o.cb, bar, 'Interpreter', 'none');
            end
            st.layer = layer;
            setappdata(fig, 'viewer3d_align', st);
            rabbit_viewer3d.align_info_refresh(fig);
        end

        function align_info_refresh(fig)
            %% While aligned: what the short CV panel label leaves out, at the end of the CV panel's (i) tooltip
            % Call again after the window rewrites the (i) tooltips
            if ~isappdata(fig, 'viewer3d_align'), return; end
            st = getappdata(fig, 'viewer3d_align');
            if ~any(strcmp({st.ov.q}, 'cv')), return; end
            L = rabbit_viewer3d.LABELS;
            extra = {};
            if strcmp(st.layer, '3d'), extra{end+1} = L.align_cv_3d_full; end
            if ~isempty(st.cv_note), extra{end+1} = st.cv_note; end
            extra{end+1} = L.arrows_hidden;
            rabbit_viewer3d.align_info_tip(fig, 'cv', strjoin(extra, '; '));
        end

        function parts = align_label_parts(st, q, layer)
            %% Lines of an aligned panel's label: the layer and where; the CV panel adds one short line
            L = rabbit_viewer3d.LABELS;
            if st.view == 0, where = 'All Views'; else, where = sprintf('View%d', st.view); end
            parts = {sprintf('%s, %s', rabbit_viewer3d.layer_label(layer), where)};
            if strcmp(layer, 'cross') && ~st.A.has_cross, parts{1} = [parts{1} ' (not available)']; end
            if strcmp(q, 'cv')
                % One short line, e.g. 'from 3D activation; range 5-95 % of 2D'
                % (the bar names the quantity: image-plane speed)
                note = strrep(st.cv_note, 'of the 2D map', 'of 2D');
                line2 = {};
                if strcmp(layer, '3d'), line2{end+1} = L.align_cv_3d; end
                if ~isempty(note), line2{end+1} = note; end
                if ~isempty(line2), parts{end+1} = strjoin(line2, '; '); end
            end
            if strcmp(q, 'video') && strcmp(layer, '3d') && st.A.video.l3d_series
                parts{1} = [parts{1} '; averaged-beat series (no 3D video)'];
            end
        end

        function align_info_tip(fig, role, txt)
            %% Add (or with txt '' remove) the aligned note at the end of a panel's (i) tooltip
            h = findobj(fig, 'Tag', ['ReconstructionPanelInfo_' role]);
            head = rabbit_viewer3d.LABELS.align_tip_head;
            for k = 1:numel(h)
                tip = char(get(h(k), 'TooltipString'));
                at = strfind(tip, [newline head]);
                if ~isempty(at), tip = tip(1:at(1) - 1); end
                if ~isempty(txt), tip = sprintf('%s\n%s %s.', tip, head, txt); end
                set(h(k), 'TooltipString', tip);
            end
        end

        function room = label_room(st)
            %% Share of a panel's height the tallest aligned label needs (measured Extent, every layer's line count)
            room = 0;
            for k = 1:numel(st.ov)
                lab = st.ov(k).label;
                if ~isgraphics(lab), continue; end
                e = get(lab, 'Extent');   % normalised to the axes
                shown = numel(cellstr(get(lab, 'String')));
                if e(4) <= 0 || shown == 0, continue; end
                % Lines of the tallest layer (wrapped as the shown one)
                cur = numel(rabbit_viewer3d.align_label_parts(st, st.ov(k).q, st.layer));
                most = max(cellfun(@(l) numel(rabbit_viewer3d.align_label_parts(st, st.ov(k).q, l)), ...
                    rabbit_viewer3d.LAYERS));
                room = max(room, e(4) / shown * ceil(shown * most / max(cur, 1)) + 0.02);
            end
            if room == 0, room = rabbit_viewer3d.ALIGN_LABEL_ROOM; end
            room = min(room, 0.5);
        end

        function align_refresh(fig)
            %% Recolour the overlays as their panels: colour map, range, relative zero, video frame, View, mask
            % Called by the window after any change of range, colours,
            % zero or frame while aligned. Reads the View popup and the
            % "Only where 2D has data" checkbox when they exist
            if ~isappdata(fig, 'viewer3d_align'), return; end
            st = getappdata(fig, 'viewer3d_align');
            A = st.A;
            if isappdata(fig, 'viewer3d_align_view'), st.view = double(getappdata(fig, 'viewer3d_align_view')); end
            if isappdata(fig, 'viewer3d_align_only2d'), st.only2d = logical(getappdata(fig, 'viewer3d_align_only2d')); end
            in_view = true(A.hw);
            if st.view > 0, in_view = A.view_map == st.view; end
            act = getappdata(fig, 'reconstruction_activation');
            offset = 0;
            if isstruct(act) && isfield(act, 'offset') && ~isempty(act.offset), offset = act.offset; end
            video = getappdata(fig, 'reconstruction_video');
            % The CV range: the 2D app's (A.cv_clim) unless the user typed one
            src_range = getappdata(fig, 'reconstruction_range_source');
            st.cv_typed = isstruct(src_range) && isfield(src_range, 'cv') && strcmp(src_range.cv, 'typed');
            st.cv_note = A.cv_note;
            if st.cv_typed, st.cv_note = 'range as typed'; end
            % All Views: the Views side by side or 2 x 2 (whichever fills
            % the panel best), each cut to its tissue; View k: the canvas
            reframe = ~isequal(st.framed, st.view);
            if reframe
                % Labels first: the layout is chosen for the room they need
                setappdata(fig, 'viewer3d_align', st);
                rabbit_viewer3d.align_show(fig, st.layer);
                st = getappdata(fig, 'viewer3d_align');
                st.mosaic = rabbit_viewer3d.align_mosaic(A, st.view, rabbit_viewer3d.panel_aspect(st), ...
                    rabbit_viewer3d.label_room(st));
            end
            M = st.mosaic;
            for k = 1:numel(st.ov)
                o = st.ov(k);
                m2 = A.mask2d.(o.q);
                if strcmp(o.q, 'video')
                    [lay, cl, cm] = rabbit_viewer3d.align_video_frame(A, video);
                else
                    lay = A.q.(o.q);
                    cl = clim(o.src);
                    if strcmp(o.q, 'cv') && ~st.cv_typed && numel(A.cv_clim) == 2, cl = A.cv_clim; end
                    cm = colormap(o.src);
                end
                for l = rabbit_viewer3d.LAYERS
                    v = lay.(['l' l{1}]);
                    if strcmp(o.q, 'activation'), v = v - offset; end
                    v(~in_view) = NaN;
                    if st.only2d && ~strcmp(l{1}, '2d'), v(~m2) = NaN; end
                    d = rabbit_viewer3d.to_mosaic(M, v);
                    % UserData: the layer on the app's canvas (as the 2D maps)
                    set(o.img.(['l' l{1}]), 'CData', d, 'AlphaData', double(isfinite(d)), ...
                        'XData', [1 size(d, 2)], 'YData', [1 size(d, 1)], 'UserData', v);
                end
                colormap(o.ax, cm);
                if numel(cl) == 2 && cl(2) > cl(1), clim(o.ax, cl); end
                [x, y] = rabbit_viewer3d.mask_outline(rabbit_viewer3d.to_mosaic(M, double(m2 & in_view)) > 0.5);
                set(o.outline, 'XData', x, 'YData', y);
            end
            setappdata(fig, 'viewer3d_align', st);
            rabbit_viewer3d.align_show(fig, st.layer);   % labels first: the framing keeps room for them
            if reframe
                st = getappdata(fig, 'viewer3d_align');
                if isempty(M.idx)
                    m = (A.mask2d.activation | isfinite(A.q.activation.l3d)) & in_view;
                    if ~any(m(:)), m = in_view & A.view_map > 0; end
                else
                    m = M.idx > 0 | M.name_mask;   % the whole mosaic, View names included
                end
                lim = rabbit_viewer3d.align_frame(st, m, ~isempty(M.idx));
                set([st.ov.ax], 'XLim', lim(1:2), 'YLim', lim(3:4));
                for k = 1:numel(st.ov)
                    delete(st.ov(k).names(isgraphics(st.ov(k).names)));
                    st.ov(k).names = gobjects(0);
                    for j = 1:numel(M.views)
                        st.ov(k).names(j) = text(st.ov(k).ax, M.name_xy(j, 1), M.name_xy(j, 2), ...
                            sprintf('View%d', M.views(j)), 'VerticalAlignment', 'top', 'FontSize', 8, ...
                            'Color', [0.15 0.15 0.15], 'Interpreter', 'none', 'Clipping', 'on', ...
                            'Tag', 'viewer_align_view_name', 'HitTest', 'off');
                    end
                end
                st.framed = st.view;
                setappdata(fig, 'viewer3d_align', st);
            end
        end

        function align_options(fig, name, value)
            %% Set 'view' (0 = All Views, k = View k) or 'only_2d' without controls, then refresh
            if ~isappdata(fig, 'viewer3d_align'), return; end
            st = getappdata(fig, 'viewer3d_align');
            switch name
                case 'view'
                    st.view = value;
                    setappdata(fig, 'viewer3d_align_view', value);
                case 'only_2d'
                    st.only2d = logical(value);
                    setappdata(fig, 'viewer3d_align_only2d', logical(value));
            end
            setappdata(fig, 'viewer3d_align', st);
            rabbit_viewer3d.align_refresh(fig);
        end

        function align_reset(fig)
            %% Reset view while aligned: back to the fitted box
            if ~isappdata(fig, 'viewer3d_align'), return; end
            st = getappdata(fig, 'viewer3d_align');
            st.framed = NaN;
            setappdata(fig, 'viewer3d_align', st);
            rabbit_viewer3d.align_refresh(fig);
        end

        function align_off(fig)
            %% Back to the 3D panels: delete the overlays, restore every saved Visible and the key handler
            if ~isappdata(fig, 'viewer3d_align'), return; end
            st = getappdata(fig, 'viewer3d_align');
            rmappdata(fig, 'viewer3d_align');
            rabbit_viewer3d.align_info_tip(fig, 'cv', '');
            for k = 1:numel(st.ov)
                if isgraphics(st.ov(k).ax), delete(st.ov(k).ax); end
            end
            for k = 1:numel(st.saved)
                h = st.saved(k).h;
                vis = rabbit_viewer3d.as_cell(st.saved(k).vis);
                ok = isgraphics(h);
                if any(ok), set(h(ok), {'Visible'}, vis(ok)); end
            end
            set(fig, 'WindowKeyPressFcn', st.prev_key);
        end

        function align_key(fig, evt)
            %% The f key while aligned: 2D (app) <-> 3D processed (not in an edit field)
            if ~isappdata(fig, 'viewer3d_align') || ~strcmpi(evt.Key, 'f'), return; end
            co = get(fig, 'CurrentObject');
            if ~isempty(co) && isprop(co, 'Style') && strcmp(get(co, 'Style'), 'edit'), return; end
            st = getappdata(fig, 'viewer3d_align');
            if strcmp(st.layer, '2d'), nxt = '3d'; else, nxt = '2d'; end
            rabbit_viewer3d.align_show(fig, nxt);
        end

        %% The AP and APD<p> tab

        function signals_tab(tab, run_dir, main_camera)
            %% Build the AP tab in tab: small mesh, Signal popup, averaged AP, APD<p> per beat, APD<p> over the tissue
            % main_camera: the Maps tab's camera (an axes, or a struct with
            % CameraPosition, CameraTarget, CameraUpVector, CameraViewAngle)
            if nargin < 3, main_camera = []; end
            L = rabbit_viewer3d.LABELS;
            delete(allchild(tab));
            bg = rabbit_viewer3d.bg_of(tab);
            wait = uicontrol(tab, 'Style', 'text', 'String', 'Loading...', 'Units', 'normalized', ...
                'Position', [0.4 0.48 0.2 0.04], 'BackgroundColor', bg, 'Tag', 'viewer_signals_loading');
            drawnow limitrate;
            S = rabbit_viewer3d.signals_model(run_dir);
            if isgraphics(wait), delete(wait); end
            if ~S.has2d && ~S.has3d
                why = {L.no_om2d};
                if ~isempty(S.why3), why{end+1} = sprintf('3D maps: not made (%s).', S.why3); end
                uicontrol(tab, 'Style', 'text', 'String', why, 'Units', 'normalized', ...
                    'Position', [0.1 0.45 0.8 0.1], 'BackgroundColor', bg, 'Tag', 'viewer_signals_empty');
                setappdata(tab, 'viewer3d_signals', struct('S', S, 'empty', true));
                return;
            end
            st = struct('S', S, 'empty', false, 'picked', NaN, 'camera', main_camera, 'keep', true(size(S.faces, 1), 1), ...
                'mesh_values', []);
            % Left 30 %: the mesh in activation colours, own Rotate and Reset
            st.mesh_ax = axes(tab, 'Position', [0.02 0.14 0.24 0.78], 'Tag', 'viewer_signals_mesh');
            st.patch = gobjects(0);
            if ~isempty(S.faces)
                [col, lim, cm, vv] = rabbit_viewer3d.mesh_colours(S);
                keep = rabbit_reconstruction_tab.viewer_data_cut(S.faces, isfinite(vv));
                st.keep = keep;
                st.mesh_values = vv;
                st.patch = patch(st.mesh_ax, 'Faces', S.faces(keep, :), 'Vertices', S.pts, ...
                    'FaceVertexCData', col, 'FaceColor', 'interp', 'EdgeColor', 'none', ...
                    'FaceLighting', 'gouraud', 'SpecularStrength', 0, 'Tag', 'viewer_signals_patch', ...
                    'ButtonDownFcn', @(h, e) rabbit_viewer3d.signals_click(tab));
                rabbit_viewer3d.cut_style(st.mesh_ax, S.pts, S.faces(keep, :), []);
                colormap(st.mesh_ax, cm);
                if numel(lim) == 2 && lim(2) > lim(1), clim(st.mesh_ax, lim); end
                axis(st.mesh_ax, 'equal', 'off');
                view(st.mesh_ax, 3);
                rabbit_viewer3d.set_camera(st.mesh_ax, main_camera);
                camlight(st.mesh_ax, 'headlight');
                title(st.mesh_ax, sprintf('Activation, %s', S.mesh_label), 'FontWeight', 'normal', ...
                    'Interpreter', 'none');
                hold(st.mesh_ax, 'on');
                st.marker = plot3(st.mesh_ax, NaN, NaN, NaN, 'o', 'MarkerSize', 10, 'MarkerFaceColor', 'm', ...
                    'MarkerEdgeColor', 'w', 'LineWidth', 1.5, 'Clipping', 'off', 'Tag', 'viewer_signals_marker', ...
                    'HitTest', 'off', 'PickableParts', 'none');
            end
            uicontrol(tab, 'Style', 'togglebutton', 'String', 'Rotate', 'Units', 'normalized', ...
                'Position', [0.02 0.06 0.06 0.04], 'Tag', 'viewer_signals_rotate', ...
                'Callback', @(h, e) rabbit_viewer3d.signals_rotate(tab, h));
            uicontrol(tab, 'Style', 'pushbutton', 'String', 'Reset view', 'Units', 'normalized', ...
                'Position', [0.085 0.06 0.07 0.04], 'Tag', 'viewer_signals_reset', ...
                'Callback', @(h, e) rabbit_viewer3d.signals_reset(tab));
            num_ROI = num2cell(1:max(1, S.n_roi));
            items = [cellfun(@(x) sprintf('ROI %d', x), num_ROI, 'UniformOutput', false), ...
                {'Seed', 'Picked face'}];
            uicontrol(tab, 'Style', 'text', 'String', 'Signal:', 'Units', 'normalized', ...
                'Position', [0.165 0.06 0.04 0.035], 'BackgroundColor', bg, 'HorizontalAlignment', 'right');
            st.popup = uicontrol(tab, 'Style', 'popupmenu', 'String', items, 'Units', 'normalized', ...
                'Position', [0.21 0.06 0.08 0.04], 'Tag', 'viewer_signals_popup', ...
                'Callback', @(h, e) rabbit_viewer3d.signals_draw(tab));
            % Compare with 3D to 2D: only when a virtual run is linked; its numbers are made on the first tick
            st.virtual_dir = rabbit_virtual2d.linked(run_dir);
            st.virtual = [];
            st.virtual_why = '';
            st.virtual_tried = false;
            st.virtual_box = gobjects(0);
            if ~isempty(st.virtual_dir)
                st.virtual_box = uicontrol(tab, 'Style', 'checkbox', 'String', L.virtual_box, 'Units', 'normalized', ...
                    'Position', [0.02 0.015 0.15 0.035], 'BackgroundColor', bg, 'Value', 0, ...
                    'Tag', 'viewer_signals_virtual', 'Callback', @(h, e) rabbit_viewer3d.signals_virtual(tab));
                uicontrol(tab, 'Style', 'pushbutton', 'String', 'Zero...', 'Units', 'normalized', ...
                    'Position', [0.21 0.015 0.08 0.035], 'Tag', 'viewer_signals_zero', ...
                    'Callback', @(h, e) rabbit_viewer3d.signals_zero(tab));
            end
            % Middle: averaged AP and APD per beat; right: the maps of the three versions by View and the APD shares
            st.ap_ax = axes(tab, 'Position', [0.31 0.58 0.33 0.34], 'Tag', 'viewer_signals_ap');
            st.beat_ax = axes(tab, 'Position', [0.31 0.08 0.30 0.30], 'Tag', 'viewer_signals_beats');
            st.hist_ax = axes(tab, 'Position', [0.70 0.08 0.27 0.30], 'Tag', 'viewer_signals_hist');
            st.note = uicontrol(tab, 'Style', 'text', 'String', '', 'Units', 'normalized', ...
                'Position', [0.31 0.455 0.34 0.075], 'BackgroundColor', bg, 'HorizontalAlignment', 'left', ...
                'Tag', 'viewer_signals_note');
            uicontrol(tab, 'Style', 'text', 'String', L.versions_title, 'Units', 'normalized', ...
                'Position', [0.68 0.955 0.15 0.03], 'BackgroundColor', bg, 'HorizontalAlignment', 'left', ...
                'Tag', 'viewer_versions_title');
            st.ver_popup = uicontrol(tab, 'Style', 'popupmenu', 'String', {S.apd_name, 'Activation'}, ...
                'Units', 'normalized', 'Position', [0.83 0.955 0.08 0.035], 'Tag', 'viewer_versions_popup', ...
                'Callback', @(h, e) rabbit_viewer3d.versions_draw(tab));
            st.ver_ax = gobjects(1, 3);
            for k = 1:3
                st.ver_ax(k) = axes(tab, 'Position', [0.73 0.80 - 0.135 * (k - 1) 0.20 0.125], ...
                    'Tag', sprintf('viewer_versions_ax%d', k));
            end
            st.versions = rabbit_viewer3d.versions_model(S, st.virtual_dir);
            % The maps have no axes toolbar (it sat over the View names): a button of their own, as the Maps panels
            uicontrol(tab, 'Style', 'pushbutton', 'String', 'Save maps...', 'Units', 'normalized', ...
                'Position', [0.915 0.955 0.065 0.035], 'Tag', 'viewer_versions_save', ...
                'TooltipString', 'Save the three rows as PNG, JPG or PDF, or the maps as CSV...', ...
                'Callback', @(h, e) om_export.save_dialog(st.ver_ax(1), 'any'));
            setappdata(tab, 'viewer3d_signals', st);
            rabbit_viewer3d.signals_draw(tab);
            rabbit_viewer3d.signals_hist(tab);
            rabbit_viewer3d.versions_draw(tab);
            rabbit_viewer3d.signals_exports(tab);
        end

        function signals_select(tab, item)
            %% Choose the signal: 'ROI k', 'Seed' or 'Picked face'
            st = getappdata(tab, 'viewer3d_signals');
            if ~isstruct(st) || st.empty, return; end
            k = find(strcmp(get(st.popup, 'String'), item), 1);
            if isempty(k), return; end
            set(st.popup, 'Value', k);
            rabbit_viewer3d.signals_draw(tab);
        end

        function signals_virtual(tab, tf)
            %% Compare with 3D to 2D on or off (tf omitted: the checkbox's value); off draws the tab as before
            st = getappdata(tab, 'viewer3d_signals');
            if ~isstruct(st) || st.empty || ~isfield(st, 'virtual_box') || isempty(st.virtual_box) || ...
                    ~isgraphics(st.virtual_box)
                return;
            end
            if nargin >= 2, set(st.virtual_box, 'Value', double(logical(tf))); end
            if get(st.virtual_box, 'Value'), rabbit_viewer3d.virtual_get(tab); end
            rabbit_viewer3d.signals_draw(tab);
            rabbit_viewer3d.signals_hist(tab);
        end

        function signals_pick(tab, f)
            %% Set the picked face (also from a click on a Maps-tab panel) and show it
            st = getappdata(tab, 'viewer3d_signals');
            if ~isstruct(st) || st.empty || ~isfinite(f), return; end
            st.picked = f;
            if isfield(st, 'marker') && isgraphics(st.marker)
                % The marker sits just outside the surface (no depth fight);
                % a face turned away from the camera turns the mesh to it
                c = st.S.centroids(f, :);
                n = rabbit_viewer3d.face_normal(st.S, st.keep, f);
                used = unique(st.S.faces(st.keep, :));
                diag_len = norm(max(st.S.pts(used, :), [], 1) - min(st.S.pts(used, :), [], 1));
                p = c + 0.01 * diag_len * n;
                set(st.marker, 'XData', p(1), 'YData', p(2), 'ZData', p(3));
                ax = st.mesh_ax;
                cam = get(ax, 'CameraPosition');
                if any(n) && dot(n, cam - c) <= 0
                    tgt = get(ax, 'CameraTarget');
                    set(ax, 'CameraPosition', tgt + norm(cam - tgt) * n);
                    up = get(ax, 'CameraUpVector');
                    if norm(cross(up / max(norm(up), eps), n)) < 0.1
                        set(ax, 'CameraUpVector', (null(n) * [1; 0])');   % up not along the line of sight
                    end
                    lt = findobj(ax, 'Type', 'light');
                    if ~isempty(lt), camlight(lt(1), 'headlight'); end
                end
            end
            setappdata(tab, 'viewer3d_signals', st);
            rabbit_viewer3d.signals_select(tab, 'Picked face');
        end

        function signals_click(tab)
            %% A click without drag on the small mesh picks the face under the pointer
            st = getappdata(tab, 'viewer3d_signals');
            if ~isstruct(st) || st.empty, return; end
            r = findobj(tab, 'Tag', 'viewer_signals_rotate');
            if ~isempty(r) && get(r, 'Value'), return; end
            f = rabbit_viewer3d.pick_face(st.mesh_ax, st.S, st.keep);
            if isfinite(f), rabbit_viewer3d.signals_pick(tab, f); end
        end

        function f = pick_face(ax, S, keep)
            %% The kept face nearest the viewer along the pointer's line of sight
            f = NaN;
            cp = get(ax, 'CurrentPoint');
            d = cp(2, :) - cp(1, :);
            if norm(d) == 0, return; end
            d = d / norm(d);
            idx = find(keep);
            C = S.centroids(idx, :) - cp(1, :);
            t = C * d';
            perp = vecnorm(C - t * d, 2, 2);
            tol = 1.5 * sqrt(median(S.area(idx)) * 2);
            near = find(perp <= tol);
            if isempty(near), [~, near] = min(perp); end
            % CurrentPoint(1,:) is the front of the box: smallest t is nearest
            [~, j] = min(t(near));
            f = idx(near(j));
        end

        function n = face_normal(S, keep, f)
            %% Unit normal of face f, outward by the global sign of the kept faces (as vertex_normals)
            F = S.faces;
            P = S.pts;
            nf = cross(P(F(f, 2), :) - P(F(f, 1), :), P(F(f, 3), :) - P(F(f, 1), :), 2);
            K = F(keep, :);
            p1 = P(K(:, 1), :); p2 = P(K(:, 2), :); p3 = P(K(:, 3), :);
            c0 = mean(P(unique(K(:)), :), 1);
            if sum(sum(cross(p2 - p1, p3 - p1, 2) .* ((p1 + p2 + p3) / 3 - c0), 2)) < 0, nf = -nf; end
            n = nf / max(norm(nf), eps);
        end

        function signals_draw(tab)
            %% Redraw the averaged AP and the per-beat panel for the chosen signal
            st = getappdata(tab, 'viewer3d_signals');
            if ~isstruct(st) || st.empty, return; end
            S = st.S;
            L = rabbit_viewer3d.LABELS;
            items = get(st.popup, 'String');
            sel = items{get(st.popup, 'Value')};
            [on, C, why] = rabbit_viewer3d.virtual_state(st);
            if on && ~isempty(C)
                rabbit_viewer3d.virtual_ap(tab, C);
                rabbit_viewer3d.signals_beats(tab, sel);
                return;
            end
            ax = st.ap_ax;
            delete(allchild(ax));   % the marks are hidden handles: cla would leave them
            legend(ax, 'off');
            hold(ax, 'on');
            if strcmp(sel, 'Picked face')
                [curves, note] = rabbit_viewer3d.picked_curves(S, st.picked);
                ttl = 'Averaged AP: picked face';
            else
                if strcmp(sel, 'Seed'), k = 0; else, k = sscanf(sel, 'ROI %d'); end
                [curves, note] = rabbit_viewer3d.roi_curves(S, k);
                if k == 0, what = 'seed'; else, what = 'ROI-mean'; end
                ttl = sprintf('Averaged AP: %s (%s of the %s signal)', sel, S.apd_name, what);
            end
            ylim(ax, [-0.05 1.15]);
            h = gobjects(0);
            n_marked = 0;
            for c = 1:numel(curves)
                cu = curves(c);
                x = cu.t * 1000 - cu.zero;
                name = cu.name;
                if isfinite(cu.apd), name = sprintf('%s: %s %.0f ms', name, S.apd_name, cu.apd); end
                h(end+1) = plot(ax, x, cu.v, 'Color', cu.colour, 'LineStyle', cu.style, 'LineWidth', 1.3, ...
                    'Tag', ['viewer_ap_curve_' cu.tag], 'DisplayName', name); %#ok<AGROW>
                if isfinite(cu.beat_ms)
                    n_marked = n_marked + 1;
                    rabbit_viewer3d.ap_marks(ax, cu, S, n_marked);
                end
            end
            if ~isempty(h)
                h(end+1) = plot(ax, NaN, NaN, 'w', 'DisplayName', ...
                    sprintf('rest: %s', rabbit_viewer3d.rmp_label(S.rmp_method)));
                legend(ax, h, 'Location', 'northeast', 'Interpreter', 'none', 'AutoUpdate', 'off');
            end
            xlabel(ax, L.ap_x);
            ylabel(ax, L.ap_y);
            title(ax, ttl, 'FontWeight', 'normal', 'Interpreter', 'none');
            rabbit_viewer3d.stack_apd_labels(ax);
            if on, note = sprintf('%s: not available (%s)', L.virtual_box, why); end
            set(st.note, 'String', note);
            rabbit_viewer3d.signals_beats(tab, sel);
        end

        function signals_beats(tab, sel)
            %% APD<p> per beat of ROI 1, 2D and 3D, from the pre-average signals at the file fps
            st = getappdata(tab, 'viewer3d_signals');
            S = st.S;
            ax = st.beat_ax;
            delete(allchild(ax));   % the marks are hidden handles: cla would leave them
            legend(ax, 'off');
            hold(ax, 'on');
            title(ax, sprintf('%s per beat, ROI 1', S.apd_name), 'FontWeight', 'normal', 'Interpreter', 'none');
            sub = 'computed by the viewer from the unaveraged signal';
            if ~strcmp(sel, 'ROI 1'), sub = [sub '; per-beat APD: ROI 1 only']; end
            subtitle(ax, sub, 'FontSize', 8, 'Interpreter', 'none');
            xlabel(ax, 'beat');
            ylabel(ax, sprintf('%s (ms)', S.apd_name));
            ref = rabbit_viewer3d.roi_curves(S, 1);
            h = gobjects(0);
            sets = {'2d', S.detect_signal, S.detect_time, rabbit_viewer3d.COL_2D, rabbit_viewer3d.LABELS.app2d; ...
                '3d', S.pre_signal, S.pre_time, rabbit_viewer3d.COL_3D, rabbit_viewer3d.LABELS.d3};
            for r = 1:2
                sig = sets{r, 2};
                if isempty(sig), continue; end
                cu = ref(strcmp({ref.tag}, sets{r, 1}));
                apd = rabbit_viewer3d.per_beat_apd(S, sig, sets{r, 3}, cu);
                if isempty(apd), continue; end
                h(end+1) = plot(ax, 1:numel(apd), apd, 'o-', 'Color', sets{r, 4}, 'MarkerSize', 4, ...
                    'Tag', ['viewer_beats_' sets{r, 1}], 'DisplayName', sets{r, 5}); %#ok<AGROW>
                if ~isempty(cu) && isfinite(cu.apd)
                    line(ax, [0.5 numel(apd) + 0.5], cu.apd * [1 1], 'Color', sets{r, 4}, 'LineStyle', '--', ...
                        'Tag', ['viewer_beats_avg_' sets{r, 1}], 'HandleVisibility', 'off');
                end
            end
            if ~isempty(findall(ax, '-regexp', 'Tag', '^viewer_beats_avg_'))
                h(end+1) = plot(ax, NaN, NaN, 'k--', 'DisplayName', sprintf('dashed: %s of the averaged beat', ...
                    S.apd_name));
            end
            % Legends below the axes, never on the points
            if ~isempty(h), legend(ax, h, 'Location', 'southoutside', 'Interpreter', 'none', 'FontSize', 7); end
        end

        function signals_hist(tab)
            %% APD<p> over the tissue: share of map pixels (2D) and of surface area (3D, cross-check), 2 ms bins
            st = getappdata(tab, 'viewer3d_signals');
            S = st.S;
            L = rabbit_viewer3d.LABELS;
            [on, C] = rabbit_viewer3d.virtual_state(st);
            if on && ~isempty(C)
                % Compare with 3D to 2D: the map pixels of both runs (Raw to 2D filled) and the surface between
                sets = {C.apd_real(:), ones(numel(C.apd_real), 1), [L.real ': share of map pixels'], ...
                    rabbit_viewer3d.COL_2D, '-', '2d', true; ...
                    S.apd3(:), S.area(:), [L.raw3d ': share of surface area'], rabbit_viewer3d.COL_3D, '-', '3d', false; ...
                    C.apd_virtual(:), ones(numel(C.apd_virtual), 1), [L.virtual ': share of map pixels'], ...
                    rabbit_viewer3d.COL_VIRTUAL, '-', 'virtual', false};
                who = {'Raw to 2D', '% of pixels'; 'Raw to 3D', '% of area'; '3D to 2D', '% of pixels'};
            else
                sets = {S.apd2d(:), ones(numel(S.apd2d), 1), [L.app2d ': share of map pixels (all Views)'], ...
                    rabbit_viewer3d.COL_2D, '-', '2d', false; ...
                    S.apd3(:), S.area(:), [L.d3 ': share of surface area'], rabbit_viewer3d.COL_3D, '-', '3d', false; ...
                    S.apdx(:), S.area(:), [L.cross ': share of surface area'], rabbit_viewer3d.COL_CROSS, '--', 'cross', false};
                who = {'2D', '% of pixels'; '3D', '% of area'; 'cross-check', '% of area'};
            end
            rabbit_viewer3d.hist_draw(st.hist_ax, sets, who, S.apd_name);
        end

        function S = signals_model(run_dir)
            %% Everything the AP tab draws, from the run's files (missing parts empty)
            s3 = rabbit_viewer3d.source_set(run_dir, '3d');
            sx = rabbit_viewer3d.source_set(run_dir, 'cross');
            S = struct('run_dir', char(run_dir), 'has2d', exist(s3.om2d, 'file') == 2, ...
                'has3d', s3.made_3d, 'why3', s3.why_3d);
            O = struct();
            if S.has2d, O = load(s3.om2d); end
            S.O = O;
            S.apd_name = rabbit_viewer3d.apd_name(rabbit_viewer3d.apd_percent_of(run_dir));
            S.apd_percent = str2double(S.apd_name(4:end));
            G = struct();
            if S.has3d && exist(s3.signals, 'file') == 2, G = load(s3.signals); end
            S.G = G;
            S.method = rabbit_viewer3d.method_key(rabbit_viewer3d.field_or(O, 'map_method', ...
                rabbit_viewer3d.field_or(G, 'map_method', 'dfdt')));
            S.rmp_method = char(rabbit_viewer3d.field_or(O, 'rmp_method', rabbit_viewer3d.field_or(G, 'rmp_method', 'pre')));
            [S.percent, S.interp] = rabbit_viewer3d.activation_params(s3);
            % Mesh: the 3D set's, else the cross-check's
            S.pts = []; S.faces = zeros(0, 3); S.mesh_label = '';
            if S.has3d && exist(s3.activation_ply, 'file') == 2
                m = rabbit_rhythm_reproject.read_ply_mesh(s3.activation_ply);
                S.mesh_label = rabbit_viewer3d.LABELS.d3;
            elseif exist(sx.activation_ply, 'file') == 2
                m = rabbit_rhythm_reproject.read_ply_mesh(sx.activation_ply);
                S.mesh_label = rabbit_viewer3d.LABELS.cross;
            else
                m = struct('pts', zeros(0, 3), 'faces', zeros(0, 3));
            end
            S.pts = double(m.pts);
            S.faces = double(m.faces);
            n_faces = size(S.faces, 1);
            if n_faces > 0
                p1 = S.pts(S.faces(:, 1), :); p2 = S.pts(S.faces(:, 2), :); p3 = S.pts(S.faces(:, 3), :);
                S.centroids = (p1 + p2 + p3) / 3;
                S.area = vecnorm(cross(p2 - p1, p3 - p1, 2), 2, 2) / 2;
            else
                S.centroids = zeros(0, 3); S.area = zeros(0, 1);
            end
            S.act3 = []; S.apd3 = [];
            if S.has3d
                S.act3 = rabbit_viewer3d.face_values(s3, 1, n_faces);
                S.apd3 = rabbit_viewer3d.face_values(s3, 2, n_faces);
            end
            S.actx = rabbit_viewer3d.face_values(sx, 1, n_faces);
            S.apdx = rabbit_viewer3d.face_values(sx, 2, n_faces);
            % 2D maps and stack
            S.apd2d = rabbit_viewer3d.field_or(O, 'apd', []);
            S.act2d = rabbit_viewer3d.field_or(O, 'activation', []);
            S.zero2 = double(rabbit_viewer3d.field_or(O, 'zero_offset_ms', 0));
            % 3D series: the activation map's (its times and zero go with it)
            S.V3 = []; S.t3 = []; S.zero3 = S.zero2; S.apd_own_series = false;
            if S.has3d && exist(s3.series, 'file') == 2
                Z = load(s3.series);
                S.V3 = rabbit_viewer3d.first_field(Z, {'V_act', 'V'});
                S.t3 = double(rabbit_viewer3d.field_or(Z, 'time_s', []));
                S.zero3 = double(rabbit_viewer3d.field_or(Z, 'zero_offset_ms', S.zero2));
                S.apd_own_series = ~isempty(rabbit_viewer3d.field_or(Z, 'V_apd', []));
            end
            if isfield(G, 'zero_offset_ms') && ~isempty(G.zero_offset_ms), S.zero3 = double(G.zero_offset_ms); end
            % Cross-check series: the old video's face series
            S.Vx = []; S.tx = [];
            if exist(sx.video, 'file') == 2
                try
                    w = load(sx.video, 'face_series', 'time_s', 'fps');
                    if isfield(w, 'face_series') && size(w.face_series, 1) == n_faces
                        S.Vx = w.face_series;
                        S.tx = double(rabbit_viewer3d.field_or(w, 'time_s', ...
                            (0:size(w.face_series, 2) - 1) / rabbit_viewer3d.field_or(w, 'fps', 1)));
                    end
                catch
                end
            end
            % Face -> 2D pixels per View (align_3d.mat), for a picked face
            S.rows = [];
            S.hw = double(rabbit_viewer3d.field_or(O, 'canvas_hw', [0 0]));
            S.b = double(rabbit_viewer3d.field_or(O, 'binning', 1));
            if exist(s3.align, 'file') == 2 && S.has2d
                W = load(s3.align);
                [~, ~, hwu] = rabbit_viewer3d.canvas_sizes(O, W);
                S.rows = rabbit_viewer3d.binned_pixels(rabbit_viewer3d.align_rows(W), hwu, S.hw, S.b);
            end
            % View weights of the 3D blend (ROI-row columns) and the View left out per face
            S.vw = []; S.vw_view = []; S.dropped_view = [];
            if S.has3d && exist(s3.confidence{1}, 'file') == 2
                try
                    c = load(s3.confidence{1}, 'view_weights', 'row_views', 'dropped_view');
                    if isfield(c, 'view_weights') && isfield(c, 'row_views') && size(c.view_weights, 1) == n_faces
                        rv = cellstr(c.row_views);
                        vv = cellfun(@(s) sscanf(s, 'View%d'), rv, 'UniformOutput', false);
                        if numel(rv) == size(c.view_weights, 2) && all(cellfun(@isscalar, vv))
                            S.vw = c.view_weights;
                            S.vw_view = cell2mat(vv(:)');
                        end
                    end
                    if isfield(c, 'dropped_view') && numel(c.dropped_view) == n_faces
                        S.dropped_view = double(c.dropped_view(:));
                    end
                catch
                end
            end
            % ROIs
            S.roi_masks = rabbit_viewer3d.roi_masks(O, S.hw);
            n3 = 0;
            if isfield(G, 'roi'), n3 = numel(G.roi); end
            S.n_roi = max(numel(S.roi_masks), n3);
            % Pre-average signals (per-beat panel)
            S.detect_signal = double(rabbit_viewer3d.field_or(O, 'detect_signal', []));
            S.detect_time = double(rabbit_viewer3d.field_or(O, 'detect_time', []));
            S.pre_signal = []; S.pre_time = [];
            if isfield(G, 'roi') && ~isempty(G.roi) && isfield(G.roi, 'pre_average')
                S.pre_signal = double(G.roi(1).pre_average(:)');
                if isfield(G, 'time_pre_s') && numel(G.time_pre_s) == numel(S.pre_signal)
                    S.pre_time = double(G.time_pre_s(:)');
                elseif isfield(G, 'fps_pre') && ~isempty(G.fps_pre)
                    S.pre_time = (0:numel(S.pre_signal) - 1) / double(G.fps_pre);
                elseif numel(S.detect_time) == numel(S.pre_signal)
                    S.pre_time = S.detect_time;
                end
            end
            S.beats = rabbit_viewer3d.field_or(O, 'beats', rabbit_viewer3d.field_or(G, 'beats', struct()));
        end

        function [curves, note] = roi_curves(S, k)
            %% Averaged AP of ROI k (k = 0: the seed) in 2D, 3D and the cross-check, with APD of the mean trace
            % Each curve: mean of the per-element locally normalised
            % averaged traces over the footprint (2D pixels equal; 3D
            % and cross-check faces by the footprint weights), rescaled 0-1
            L = rabbit_viewer3d.LABELS;
            curves = rabbit_viewer3d.no_curves();
            note = '';
            O = S.O;
            % 2D
            pix = [];
            if S.has2d
                if k == 0
                    rc = double(rabbit_viewer3d.field_or(O, 'seed_rc', []));
                    if numel(rc) >= 2, pix = sub2ind(S.hw, rc(1), rc(2)); end
                elseif k <= numel(S.roi_masks)
                    pix = find(S.roi_masks{k});
                end
            end
            seed_pix = rabbit_viewer3d.seed_pixels(S);
            seed2 = rabbit_viewer3d.trace_2d(S, seed_pix);
            [v2, n2] = rabbit_viewer3d.trace_2d(S, pix);
            if ~isempty(v2)
                % Seed time on the 2D map, in the averaged beat (ms)
                seed_beat = NaN;
                if ~isempty(S.act2d) && ~isempty(seed_pix), seed_beat = median(S.act2d(seed_pix), 'omitnan'); end
                seed_beat = seed_beat + S.zero2;
                curves(end+1) = rabbit_viewer3d.make_curve(S, '2d', double(O.time_s(:)'), v2, seed2, ...
                    seed_beat, S.zero2, sprintf('%s (%d px)', L.app2d, n2), rabbit_viewer3d.COL_2D, '-');
            end
            % 3D and cross-check, same footprint
            [fw, fs] = rabbit_viewer3d.footprint_3d(S, k);
            [fws, fss] = rabbit_viewer3d.footprint_3d(S, 0);
            if ~isempty(fw) && ~isempty(S.V3)
                v3 = rabbit_viewer3d.trace_faces(S.V3, fw, fs);
                s3 = rabbit_viewer3d.trace_faces(S.V3, fws, fss);
                seed_beat = rabbit_viewer3d.wmean(S.act3, fws, fss) + S.zero3;
                curves(end+1) = rabbit_viewer3d.make_curve(S, '3d', S.t3(:)', v3, s3, seed_beat, S.zero3, ...
                    sprintf('%s (%d faces)', L.d3, numel(fw)), rabbit_viewer3d.COL_3D, '-');
            end
            if ~isempty(fw) && ~isempty(S.Vx)
                vx = rabbit_viewer3d.trace_faces(S.Vx, fw, fs);
                sx = rabbit_viewer3d.trace_faces(S.Vx, fws, fss);
                seed_beat = rabbit_viewer3d.wmean(S.actx, fws, fss) + S.zero2;
                curves(end+1) = rabbit_viewer3d.make_curve(S, 'cross', S.tx(:)', vx, sx, seed_beat, S.zero2, ...
                    L.cross, rabbit_viewer3d.COL_CROSS, '--');
            end
            % Map medians beside the mean-trace APD
            if k > 0
                m2 = NaN; m3 = NaN;
                if ~isempty(pix) && ~isempty(S.apd2d), m2 = median(S.apd2d(pix), 'omitnan'); end
                if ~isempty(fw) && ~isempty(S.apd3), m3 = rabbit_viewer3d.weighted_median(S.apd3(fw), fs); end
                note = sprintf('map median over ROI %d: 2D %s ms / 3D %s ms', k, ...
                    rabbit_viewer3d.num_text(m2), rabbit_viewer3d.num_text(m3));
            end
            if ~S.has2d, note = strtrim([note ' ' L.no_om2d]); end
            if ~S.has3d && ~isempty(S.why3), note = strtrim(sprintf('%s 3D maps: not made (%s).', note, S.why3)); end
        end

        function [curves, note] = picked_curves(S, f)
            %% The picked face: 3D with the map's own activation; 2D per View that sees it
            L = rabbit_viewer3d.LABELS;
            curves = rabbit_viewer3d.no_curves();
            note = '';
            if ~isfinite(f)
                note = 'Click a face on the mesh to pick it.';
                return;
            end
            % Views the 3D blend used at this face (weight > 0); without
            % the weights, the Views that see it (coverage) are named
            known = ~isempty(S.vw) && f <= size(S.vw, 1);
            used = [];
            if known, used = unique(S.vw_view(full(S.vw(f, :)) > 0)); end
            views = [];
            for k = 1:numel(S.rows)
                B = S.rows(k).B;
                if size(B, 2) < f, continue; end
                p = unique(S.rows(k).pix(full(B(:, f)) ~= 0 & S.rows(k).pix > 0));
                [v2, n2] = rabbit_viewer3d.trace_2d(S, p);
                if isempty(v2), continue; end
                vk = S.rows(k).view;
                views(end+1) = vk; %#ok<AGROW>
                beat = median(S.act2d(p), 'omitnan') + S.zero2;
                name = sprintf('2D: View%d pixels (%d)', vk, n2);
                if known && ~any(used == vk)
                    why = 'angle or mask';
                    if numel(S.dropped_view) >= f && S.dropped_view(f) == vk, why = 'left out'; end
                    name = sprintf('%s, not used in 3D (%s)', name, why);
                end
                cu = rabbit_viewer3d.make_curve(S, '2d', double(S.O.time_s(:)'), v2, [], beat, S.zero2, ...
                    name, rabbit_viewer3d.COL_2D, rabbit_viewer3d.pick_style(numel(views)));
                cu.tag = sprintf('2d_view%d', S.rows(k).view);
                curves(end+1) = cu; %#ok<AGROW>
            end
            if ~isempty(S.V3) && f <= size(S.V3, 1) && f <= numel(S.act3)
                v3 = rabbit_viewer3d.local_norm(double(S.V3(f, :)));
                cu = rabbit_viewer3d.make_curve(S, '3d', S.t3(:)', rabbit_viewer3d.rescale01(v3), [], ...
                    S.act3(f) + S.zero3, S.zero3, sprintf('%s, face %d', L.d3, f), ...
                    rabbit_viewer3d.COL_3D, '-');
                cu.map_ms = S.act3(f);
                curves(end+1) = cu;
                apd_f = NaN;
                if numel(S.apd3) >= f, apd_f = S.apd3(f); end
                note = sprintf('%s = %s ms on the 3D map at this face', S.apd_name, rabbit_viewer3d.num_text(apd_f));
                if S.apd_own_series, note = [note ' (the APD map has map filters of its own)']; end
            end
            % View names joined with and; add appends a sentence to the note
            vnames = @(v) strjoin(cellfun(@(x) sprintf('View%d', x), num2cell(sort(v)), 'UniformOutput', false), ' and ');
            add = @(n, s) strtrim(regexprep([regexprep(n, '\.\s*$', '') '. ' s], '^\. ', ''));
            if isempty(views), note = add(note, 'No 2D pixel at this face.'); end
            if known && numel(used) >= 2
                note = add(note, sprintf('3D blends %s.', vnames(used)));
            elseif known && isscalar(used)
                note = add(note, sprintf('3D uses %s.', vnames(used)));
            elseif known
                note = add(note, 'No View weight at this face in 3D.');
            elseif numel(views) >= 2
                note = add(note, sprintf('Seen by %s.', vnames(views)));
            end
        end

        function ap_marks(ax, cu, S, i)
            %% Marks of curve i: repolarisation level, activation line, end dot, APD double arrow
            % The level and activation labels are drawn once (curve 1);
            % stack_apd_labels stacks the APD texts of all curves
            if nargin < 4, i = 1; end
            x_act = cu.m.t_act - cu.zero;
            x_end = cu.m.t_end - cu.zero;
            y = cu.m.amp_level;
            x = cu.t * 1000 - cu.zero;
            xl = [min(x) max(x)];
            tg = cu.tag;
            line(ax, xl, [y y], 'Color', cu.colour, 'LineStyle', '--', 'LineWidth', 0.5, ...
                'Tag', ['viewer_ap_level_' tg], 'HandleVisibility', 'off', 'UserData', cu.m);
            line(ax, [x_act x_act], [0 1], 'Color', cu.colour, 'LineStyle', ':', 'Tag', ['viewer_ap_act_' tg], ...
                'HandleVisibility', 'off', 'UserData', cu.m);
            if i == 1
                text(ax, xl(2), y, sprintf('%g %% repolarised ', S.apd_percent), 'Color', [0 0 0], ...
                    'HorizontalAlignment', 'right', 'VerticalAlignment', 'bottom', 'FontSize', 7, ...
                    'Tag', 'viewer_ap_text_level', 'HandleVisibility', 'off');
                text(ax, x_act, 1.02, sprintf('activation: %s', rabbit_viewer3d.method_label(S.method)), ...
                    'Color', [0 0 0], 'FontSize', 7, 'HorizontalAlignment', 'left', 'VerticalAlignment', 'bottom', ...
                    'Tag', 'viewer_ap_text_act', 'HandleVisibility', 'off');
            end
            if isfinite(x_end)
                line(ax, x_end, y, 'Marker', 'o', 'MarkerFaceColor', cu.colour, 'MarkerEdgeColor', cu.colour, ...
                    'MarkerSize', 5, 'LineStyle', 'none', 'Tag', ['viewer_ap_end_' tg], 'HandleVisibility', 'off', ...
                    'UserData', cu.m);
                line(ax, [x_act x_end], [y y], 'Color', cu.colour, 'LineWidth', 1, 'Marker', 'none', ...
                    'Tag', ['viewer_ap_arrow_' tg], 'HandleVisibility', 'off');
                line(ax, x_act, y, 'Marker', '<', 'Color', cu.colour, 'MarkerFaceColor', cu.colour, ...
                    'MarkerSize', 4, 'HandleVisibility', 'off');
                line(ax, x_end, y, 'Marker', '>', 'Color', cu.colour, 'MarkerFaceColor', cu.colour, ...
                    'MarkerSize', 4, 'HandleVisibility', 'off');
                text(ax, (x_act + x_end) / 2, y, sprintf('%s = %.0f ms', S.apd_name, cu.apd), ...
                    'Color', cu.colour, 'FontSize', 8, 'HorizontalAlignment', 'center', ...
                    'VerticalAlignment', 'top', 'Tag', ['viewer_ap_apd_' tg], 'HandleVisibility', 'off', ...
                    'UserData', i);
            end
        end

        function stack_apd_labels(ax)
            %% Stack the APD texts of all curves under the highest one, one text height apart (no overprint)
            t = findall(ax, 'Type', 'text', '-regexp', 'Tag', '^viewer_ap_apd_');
            if isempty(t), return; end
            [~, o] = sort(cellfun(@(u) double(u), get(t, {'UserData'})));
            t = t(o);
            y0 = max(arrayfun(@(h) h.Position(2), t));
            yl = ylim(ax);
            for pass = 1:2   % twice: a lower axis limit changes the text height in data units
                e = get(t(1), 'Extent');
                dy = 1.15 * e(4);
                for k = 1:numel(t)
                    p = t(k).Position;
                    t(k).Position = [p(1), y0 - (k - 1) * dy, p(3)];
                end
                low = y0 - numel(t) * dy - 0.02;
                ylim(ax, [min(yl(1), low), yl(2)]);
            end
        end

        %% Traces, weighted statistics and .cdf files

        function v = local_norm(X)
            %% Local normalisation per row (the app's code 3: min-max of each trace over the beat)
            X = double(X);
            lo = min(X, [], 2);
            hi = max(X, [], 2);
            v = (X - lo) ./ (hi - lo);
            v(~(hi > lo), :) = NaN;
        end

        function v = rescale01(v)
            %% A curve rescaled to 0-1 (NaN kept)
            lo = min(v, [], 'omitnan');
            hi = max(v, [], 'omitnan');
            if hi > lo, v = (v - lo) / (hi - lo); end
        end

        function m = weighted_median(v, w)
            %% Weighted median (area weights); NaN without values
            v = double(v(:)); w = double(w(:));
            ok = isfinite(v) & isfinite(w) & w > 0;
            m = NaN;
            if ~any(ok), return; end
            [v, o] = sort(v(ok));
            w = w(ok);
            c = cumsum(w(o));
            m = v(find(c >= c(end) / 2, 1));
        end

        function q = weighted_prctile(v, w, p)
            %% Weighted percentiles p (%) of v (the value where the cumulative weight first reaches p)
            v = double(v(:)); w = double(w(:));
            ok = isfinite(v) & isfinite(w) & w > 0;
            q = nan(size(p));
            if ~any(ok), return; end
            [v, o] = sort(v(ok));
            w = w(ok);
            c = cumsum(w(o)) / sum(w);
            for k = 1:numel(p)
                q(k) = v(min(numel(v), find(c >= p(k) / 100 - 1e-12, 1)));
            end
        end

        function v = read_cdf(path, n)
            %% Face values of a projection .cdf (float32 after its 8 header lines); [] if absent or not n values
            v = [];
            if exist(path, 'file') ~= 2, return; end
            fid = fopen(path, 'rb');
            if fid < 0, return; end
            c = onCleanup(@() fclose(fid));
            for k = 1:8, fgetl(fid); end
            v = double(fread(fid, Inf, 'float32'));
            if nargin >= 2 && n > 0 && numel(v) ~= n, v = []; end
        end

    end

    methods (Static, Access = private)

        function v = field_or(s, name, default)
            if isstruct(s) && isfield(s, name) && ~isempty(s.(name))
                v = s.(name);
            else
                v = default;
            end
        end

        function v = first_field(s, names)
            v = [];
            for k = 1:numel(names)
                if isfield(s, names{k}) && ~isempty(s.(names{k})), v = s.(names{k}); return; end
            end
        end

        function t = on_off(tf)
            if tf, t = 'on'; else, t = 'off'; end
        end

        function c = as_cell(v)
            if iscell(v), c = v; else, c = {v}; end
        end

        function t = num_text(x)
            if isfinite(x), t = sprintf('%.0f', x); else, t = '-'; end
        end

        function s = pick_style(n)
            styles = {'-', '-.', ':', '--'};
            s = styles{min(n, 4)};
        end

        function bg = bg_of(h)
            bg = [1 1 1];
            try
                if isprop(h, 'BackgroundColor'), bg = get(h, 'BackgroundColor'); else, bg = get(h, 'Color'); end
            catch
            end
        end

        function key = files_key(files)
            key = '';
            for k = 1:numel(files)
                d = dir(files{k});
                if isscalar(d)
                    key = sprintf('%s|%s|%d|%.6f', key, files{k}, d.bytes, d.datenum);
                else
                    key = sprintf('%s|%s|-', key, files{k});
                end
            end
        end

        function rows = align_rows(W)
            %% Per ROI row: view, canvas_idx, B (struct array rows, or cells view/canvas_idx/B)
            rows = struct('view', {}, 'canvas_idx', {}, 'B', {});
            if isfield(W, 'rows') && isstruct(W.rows)
                for k = 1:numel(W.rows)
                    rows(k).view = double(W.rows(k).view);
                    rows(k).canvas_idx = W.rows(k).canvas_idx;
                    rows(k).B = W.rows(k).B;
                end
            elseif isfield(W, 'B') && iscell(W.B)
                for k = 1:numel(W.B)
                    rows(k).view = double(W.view(k));
                    rows(k).canvas_idx = W.canvas_idx{k};
                    rows(k).B = W.B{k};
                end
            end
        end

        function rows = binned_pixels(rows, hwu, hw, b)
            %% rows(k).pix: the binned canvas pixel of each row pixel (0 = off the canvas)
            % canvas_idx is on the unbinned canvas hwu; one binned pixel
            % covers a b x b block, as the app's binning
            for k = 1:numel(rows)
                idx = double(rows(k).canvas_idx(:));
                pix = zeros(numel(idx), 1);
                ok = isfinite(idx) & idx >= 1 & idx <= prod(hwu);
                [r, c] = ind2sub(hwu, idx(ok));
                rb = ceil(r / b); cb = ceil(c / b);
                in = rb <= hw(1) & cb <= hw(2);
                okf = find(ok);
                pix(okf(in)) = sub2ind(hw, rb(in), cb(in));
                rows(k).pix = pix;
            end
        end

        function [hw, b, hwu] = canvas_sizes(O, W)
            %% Binned canvas (om2d), binning, unbinned canvas (align_3d's canvas_hw when it also has canvas_hw_binned)
            b = double(rabbit_viewer3d.field_or(O, 'binning', rabbit_viewer3d.field_or(W, 'binning', 1)));
            hw = double(rabbit_viewer3d.field_or(O, 'canvas_hw', rabbit_viewer3d.field_or(W, 'canvas_hw_binned', [])));
            hw = hw(:)';
            if isfield(W, 'canvas_hw_unbinned')
                hwu = double(W.canvas_hw_unbinned(:)');
            elseif isfield(W, 'canvas_hw_binned') && isfield(W, 'canvas_hw')
                hwu = double(W.canvas_hw(:)');
            else
                hwu = hw * b;
            end
        end

        function v = face_values(src_set, k, n)
            %% Face values of quantity k (1 activation, 2 APD, 3 CV) of a set; NaN where no value
            % The .cdf keeps 0 for no value; the confidence classes (1-4 =
            % assigned) say which faces have one, else 0 is taken as none
            % APD and CV: values of 0 or less are no value too
            files = {src_set.activation_cdf, src_set.apd_cdf, src_set.cv_cdf};
            v = rabbit_viewer3d.read_cdf(files{k}, n);
            if isempty(v), return; end
            cls = [];
            f = src_set.confidence{k};
            if exist(f, 'file') == 2
                try
                    w = load(f, 'face_class');
                    if isfield(w, 'face_class') && numel(w.face_class) == numel(v), cls = double(w.face_class(:)); end
                catch
                end
            end
            if isempty(cls)
                v(v == 0) = NaN;
            else
                v(~(cls >= 1 & cls <= 4)) = NaN;
            end
            if k >= 2, v(~(v > 0)) = NaN; end
        end

        function m = method_key(name)
            %% The activation method as rabbit_mesh3d takes it: dfdt, peak, xcorr, midpoint
            n = lower(char(name));
            if contains(n, 'cross') || contains(n, 'xcorr')
                m = 'xcorr';
            elseif contains(n, 'mid')
                m = 'midpoint';
            elseif contains(n, 'peak')
                m = 'peak';
            else
                m = 'dfdt';
            end
        end

        function t = method_label(key)
            %% The app's name of an activation method key (mapmethod items)
            switch rabbit_viewer3d.method_key(key)
                case 'xcorr', t = 'cross-correlation';
                case 'midpoint', t = 'mid-point';
                case 'peak', t = 'peak';
                otherwise, t = 'df/dt';
            end
        end

        function t = rmp_label(name)
            %% The app's name of a resting-level method (rmpmethod items: Pre, Pre/post, Pre/post min, Min)
            t = strtrim(char(name));
            if ~isempty(t), t(1) = upper(t(1)); end
        end

        function img = canvas_of(O, name, hw)
            img = nan(hw);
            if isfield(O, name) && isequal(size(O.(name)), hw), img = double(O.(name)); end
        end

        function [cl, note] = cv_range_2d(O, cv2)
            %% CV range for the aligned CV panel: om2d limits.cv when recorded, else 5-95 % of the 2D map
            cl = [];
            note = '';
            lim = rabbit_viewer3d.field_or(O, 'limits', struct());
            if isstruct(lim) && isfield(lim, 'cv'), cl = double(lim.cv(:)'); end
            if numel(cl) == 2 && all(isfinite(cl)) && cl(2) > cl(1)
                note = 'range of the 2D app';
                return;
            end
            cl = [];
            v = cv2(isfinite(cv2));
            if isempty(v), return; end
            cl = prctile(v, [5 95]);
            if ~(cl(2) > cl(1)), cl = cl(1) + max(0.05 * abs(cl(1)), 0.01) * [-1 1]; end
            note = 'range 5-95 % of the 2D map';
        end

        function img = stored_or(W, name, hw, vals, A)
            %% A canvas the stage stored (exact), else the face values back-projected here
            if isfield(W, name) && isequal(size(W.(name)), hw)
                img = double(W.(name));
            else
                img = rabbit_viewer3d.canvas_from_faces(A, vals);
            end
        end

        function V = align_video(O, s3, sx, hw)
            %% Video sources for Align: 2D averaged stack (video normalisation), 3D and cross-check face series
            V = struct('l2d', [], 'l2d_idx', [], 't2d', [], 'l3d', [], 't3d', [], 'l3d_series', false, ...
                'cross', [], 'tcross', []);
            V.l2d_mask = false(hw);
            if isfield(O, 'stack_raw') && isfield(O, 'stack_idx') && ~isempty(O.stack_raw)
                code = double(rabbit_viewer3d.field_or(O, 'video_normalisation', 3));
                if code == 7, code = 3; end   % reference (7) -> local, as the 3D video; 6 = time average
                V.l2d = single(rabbit_mesh3d.normalise(double(O.stack_raw), code));
                V.l2d_idx = double(O.stack_idx(:));
                V.t2d = 1000 * double(rabbit_viewer3d.field_or(O, 'time_s', (0:size(O.stack_raw, 2) - 1)));
                V.l2d_mask(V.l2d_idx) = true;
            end
            [V.l3d, V.t3d] = rabbit_viewer3d.face_series_of(s3.video, s3.series);
            V.l3d_series = ~isempty(V.l3d) && exist(s3.video, 'file') ~= 2;   % no 3D video: averaged-beat series
            [V.cross, V.tcross] = rabbit_viewer3d.face_series_of(sx.video, '');
        end

        function [X, t_ms] = face_series_of(video_file, series_file)
            X = []; t_ms = [];
            try
                if exist(video_file, 'file') == 2
                    w = load(video_file, 'face_series', 'time_s', 'fps');
                    X = w.face_series;
                    if isfield(w, 'time_s'), t_ms = 1000 * double(w.time_s(:)');
                    else, t_ms = 1000 * (0:size(X, 2) - 1) / double(w.fps); end
                elseif ~isempty(series_file) && exist(series_file, 'file') == 2
                    w = load(series_file);
                    X = rabbit_viewer3d.first_field(w, {'V_act', 'V'});
                    t_ms = 1000 * double(w.time_s(:)');
                end
            catch
                X = []; t_ms = [];
            end
        end

        function tf = has_video(fig)
            %% Does the window's video panel show an OM video (frames to step through)?
            v = getappdata(fig, 'reconstruction_video');
            tf = isstruct(v) && isfield(v, 'time_ms') && ~isempty(v.time_ms);
        end

        function [lay, cl, cm] = align_video_frame(A, video)
            %% The three layers of the video panel at the shown frame's time
            lay = struct('l2d', nan(A.hw), 'lcross', nan(A.hw), 'l3d', nan(A.hw));
            cl = [0 1];
            cm = hot(256);
            t = 0;
            if isstruct(video) && isfield(video, 'frame')
                if isfield(video, 'limits'), cl = video.limits; end
                if isfield(video, 'cmap'), cm = video.cmap; end
                if isfield(video, 'time_ms') && ~isempty(video.time_ms)
                    t = video.time_ms(min(max(1, round(video.frame)), numel(video.time_ms)));
                end
            end
            V = A.video;
            if ~isempty(V.l2d)
                [~, j] = min(abs(V.t2d - t));
                if size(V.l2d, 2) == 1, j = 1; end   % one column (time average): every frame
                img = nan(A.hw);
                img(V.l2d_idx) = V.l2d(:, j);
                lay.l2d = img;
            end
            if ~isempty(V.l3d)
                [~, j] = min(abs(V.t3d - t));
                if size(V.l3d, 2) == 1, j = 1; end   % one column (time average): every frame
                lay.l3d = rabbit_viewer3d.canvas_from_faces(A, V.l3d(:, j));
            end
            if ~isempty(V.cross)
                [~, j] = min(abs(V.tcross - t));
                if size(V.cross, 2) == 1, j = 1; end   % one column (time average): every frame
                lay.lcross = rabbit_viewer3d.canvas_from_faces(A, V.cross(:, j));
            end
        end

        function lim = align_frame(st, m, tight)
            %% Axes limits: box of the shown data m (display pixels) + 5 %, fitted to the panel
            % 2 % pad for the All Views layout (it has its own gaps). Room
            % above for the tallest panel label (label_room); the slack of
            % the aspect fit also goes above the data, where the label is
            if ~any(m(:)), m = true(size(m)); end
            [r, c] = find(m);
            x = [min(c) - 0.5, max(c) + 0.5];
            y = [min(r) - 0.5, max(r) + 0.5];
            if nargin < 3, tight = false; end
            pad = (0.05 - 0.03 * tight) * max(diff(x), diff(y));   % the layout has its own gaps
            x = x + [-pad pad];
            y = y + [-pad pad];
            room = rabbit_viewer3d.label_room(st);
            y(1) = y(1) - diff(y) * room / (1 - room);
            aspect = rabbit_viewer3d.panel_aspect(st);
            w = diff(x); h = diff(y);
            if w / h < aspect
                x = mean(x) + [-0.5 0.5] * h * aspect;
            else
                y = y(2) - [w / aspect, 0];
            end
            lim = [x y];
        end

        function a = panel_aspect(st)
            %% Width / height of the aligned panels (pixels)
            a = 1;
            if isempty(st.ov) || ~isgraphics(st.ov(1).ax), return; end
            pos = getpixelposition(st.ov(1).ax);
            a = pos(3) / max(pos(4), 1);
        end

        function M = align_mosaic(A, view, aspect, room)
            %% All Views: each View cut to its tissue, laid out in canvas order (side by side, 2 x 2, ...)
            % M.idx: display pixel -> canvas index (0 = none); empty for the
            % canvas itself (one View chosen, or fewer than two Views). The
            % layout best fills a panel of the given aspect once the label
            % room (share of the height) is taken off
            if nargin < 4, room = rabbit_viewer3d.ALIGN_LABEL_ROOM; end
            M = struct('idx', [], 'size', A.hw, 'views', [], 'name_xy', zeros(0, 2), 'name_mask', []);
            if ~(view == 0), return; end
            tissue = A.mask2d.activation | A.mask2d.apd | A.mask2d.cv;
            for q = {'activation', 'apd', 'cv'}
                tissue = tissue | isfinite(A.q.(q{1}).l3d) | isfinite(A.q.(q{1}).lcross);
            end
            box = zeros(0, 4);
            vs = [];
            for k = A.views(:)'
                [r, c] = find(tissue & A.view_map == k);
                if isempty(r), [r, c] = find(A.view_map == k); end
                if isempty(r), continue; end
                box(end+1, :) = [min(r) max(r) min(c) max(c)]; %#ok<AGROW>
                vs(end+1) = k; %#ok<AGROW>
            end
            n = numel(vs);
            if n < 2, return; end
            h0 = max(box(:, 2) - box(:, 1) + 1);
            w0 = max(box(:, 4) - box(:, 3) + 1);
            top = max(3, round(0.12 * h0));   % room for the View name
            gap = max(2, round(0.04 * max(h0, w0)));
            ch = h0 + top;
            target = aspect / (1 - room);
            best = -Inf; nr = 1; nc = n;
            for r = 1:n
                c = ceil(n / r);
                if (r - 1) * c >= n, continue; end
                ratio = (c * w0 + (c - 1) * gap) / (r * ch + (r - 1) * gap);
                fill = min(ratio / target, target / ratio);
                if fill > best + 1e-9, best = fill; nr = r; nc = c; end
            end
            H = nr * ch + (nr - 1) * gap;
            W = nc * w0 + (nc - 1) * gap;
            idx = zeros(H, W);
            M.name_xy = zeros(n, 2);
            M.name_mask = false(H, W);
            for j = 1:n
                row = floor((j - 1) / nc);
                col = mod(j - 1, nc);
                y0 = row * (ch + gap);
                x0 = col * (w0 + gap);
                b = box(j, :);
                hb = b(2) - b(1) + 1; wb = b(4) - b(3) + 1;
                oy = y0 + top + floor((h0 - hb) / 2);
                ox = x0 + floor((w0 - wb) / 2);
                [rr, cc] = ndgrid(b(1):b(2), b(3):b(4));
                lin = sub2ind(A.hw, rr(:), cc(:));
                own = A.view_map(lin) == vs(j) | A.view_map(lin) == 0;
                dest = sub2ind([H W], rr(:) - b(1) + 1 + oy, cc(:) - b(3) + 1 + ox);
                idx(dest(own)) = lin(own);
                M.name_xy(j, :) = [x0 + 1, y0 + 0.5];
                M.name_mask(y0 + 1:y0 + top, x0 + 1:x0 + w0) = true;
            end
            M.idx = idx;
            M.size = [H W];
            M.views = vs;
        end

        function d = to_mosaic(M, v)
            %% A canvas image on the display grid of align_mosaic (NaN where no canvas pixel)
            if isempty(M.idx), d = v; return; end
            d = nan(M.size);
            ok = M.idx > 0;
            d(ok) = v(M.idx(ok));
        end

        function fit_label(lab)
            %% Keep an aligned panel's label inside its axes: smaller font (down to 7), then words wrapped
            if ~isgraphics(lab), return; end
            set(lab, 'FontSize', 9);
            e = get(lab, 'Extent');
            while e(3) > 0.98 && get(lab, 'FontSize') > 7
                set(lab, 'FontSize', get(lab, 'FontSize') - 1);
                e = get(lab, 'Extent');
            end
            if e(3) <= 0.98, return; end
            lines = cellstr(get(lab, 'String'));
            n = max(cellfun(@numel, lines));
            for pass = 1:4
                n = max(10, floor(n * 0.97 / e(3)));
                out = {};
                for k = 1:numel(lines)
                    out = [out, rabbit_viewer3d.wrap_words(lines{k}, n)]; %#ok<AGROW>
                end
                set(lab, 'String', out);
                e = get(lab, 'Extent');
                if e(3) <= 0.98, return; end
                n = max(cellfun(@numel, out));
            end
        end

        function out = wrap_words(t, n)
            %% Split t at spaces into lines of at most n characters (a longer word stays whole)
            w = strsplit(strtrim(t), ' ');
            out = {};
            cur = '';
            for k = 1:numel(w)
                if isempty(cur)
                    cur = w{k};
                elseif numel(cur) + 1 + numel(w{k}) <= n
                    cur = [cur ' ' w{k}]; %#ok<AGROW>
                else
                    out{end+1} = cur; %#ok<AGROW>
                    cur = w{k};
                end
            end
            if ~isempty(cur), out{end+1} = cur; end
        end

        function hit = cv_apparent_views(manifest_file)
            %% Views the 2D CV record (cv_reprojection_manifest.json activation_spread) flags as nearly simultaneous
            % The rule of the window's CV alert (simultaneous_hits). View
            % numbers; 0 for a single-map record (the whole map); [] when
            % none fires or there is no record
            hit = [];
            if exist(manifest_file, 'file') ~= 2, return; end
            try
                m = jsondecode(fileread(manifest_file));
                [names, v, lim] = rabbit_reconstruction_tab.simultaneous_record_spread(m);
                if isempty(names) || numel(names) ~= numel(v), return; end
                h = rabbit_reconstruction_tab.simultaneous_hits(v, lim);
                for k = h(:)'
                    tok = regexp(char(names{k}), '(\d+)\s*$', 'tokens', 'once');
                    if isempty(tok), hit(end+1) = 0; else, hit(end+1) = str2double(tok{1}); end %#ok<AGROW>
                end
            catch
                hit = [];
            end
        end

        function tf = cv_apparent_at(hit, view)
            %% Is the aligned CV apparent speed for the View(s) shown (0 = All Views)?
            tf = ~isempty(hit) && (any(hit == 0) || view == 0 || any(hit == view));
        end

        function [x, y] = mask_outline(m)
            %% The outline of a mask as one NaN-separated line (pixel coordinates)
            x = NaN; y = NaN;
            if ~any(m(:)) || all(m(:)), return; end
            C = contourc(double(m), [0.5 0.5]);
            xs = {}; ys = {};
            k = 1;
            while k < size(C, 2)
                n = C(2, k);
                xs{end+1} = [C(1, k+1:k+n) NaN]; %#ok<AGROW>
                ys{end+1} = [C(2, k+1:k+n) NaN]; %#ok<AGROW>
                k = k + n + 1;
            end
            x = [xs{:}];
            y = [ys{:}];
        end

        function [p, ip] = activation_params(s3)
            %% Activation percent and interpolation factor of the projected map (om_recipe.json), else defaults
            p = 50; ip = 10;
            f = fullfile(s3.mesh3d_dir, 'om_recipe.json');
            if exist(f, 'file') ~= 2, return; end
            try
                r = jsondecode(fileread(f));
                a = r.maps.activation;
                if isfield(a, 'step'), a = a.step; elseif isfield(a, 'params'), a = a.params; end
                if isfield(a, 'percent') && ~isempty(a.percent), p = double(a.percent); end
                if isfield(a, 'interp_factor') && ~isempty(a.interp_factor), ip = double(a.interp_factor); end
            catch
            end
        end

        function [col, lim, cm, vv] = mesh_colours(S)
            %% Per-vertex activation colours of the small mesh (turbo, 1st-99th percentile)
            cm = turbo(256);
            fv = S.act3;
            if isempty(fv), fv = S.actx; end
            nv = size(S.pts, 1);
            n_faces = size(S.faces, 1);
            vv = nan(nv, 1);
            if numel(fv) == n_faces
                ok = isfinite(fv);
                inc = sparse(S.faces(:), repmat((1:n_faces)', 3, 1), 1, nv, n_faces);
                f0 = fv; f0(~ok) = 0;
                cnt = full(inc * double(ok));
                vv = full(inc * f0) ./ cnt;
                vv(cnt == 0) = NaN;
            end
            lim = [0 1];
            if any(isfinite(vv)), lim = prctile(vv(isfinite(vv)), [1 99]); end
            if ~(lim(2) > lim(1)), lim = lim(1) + [-1 1]; end
            f = (vv - lim(1)) / (lim(2) - lim(1));
            idx = round(min(max(f, 0), 1) * 255) + 1;
            col = repmat(rabbit_viewer3d.NO_VALUE_GREY, nv, 1);
            ok = isfinite(vv);
            col(ok, :) = cm(idx(ok), :);
        end

        function set_camera(ax, cam)
            %% Copy the Maps tab's camera (an axes or a struct of camera properties)
            % capture_camera_state's struct: position, target, up, view_angle
            props = {'CameraPosition', 'CameraTarget', 'CameraUpVector', 'CameraViewAngle'};
            short = {'position', 'target', 'up', 'view_angle'};
            if isempty(cam), return; end
            for k = 1:numel(props)
                try
                    if ~isstruct(cam) && isgraphics(cam) && isprop(cam, props{k})
                        set(ax, props{k}, get(cam, props{k}));
                    elseif isstruct(cam) && isfield(cam, props{k}) && ~isempty(cam.(props{k}))
                        set(ax, props{k}, cam.(props{k}));
                    elseif isstruct(cam) && isfield(cam, short{k}) && ~isempty(cam.(short{k}))
                        set(ax, props{k}, cam.(short{k}));
                    end
                catch
                end
            end
        end

        function [on, C, why] = virtual_state(st)
            %% Whether Compare with 3D to 2D is ticked, and its numbers ([] with why when not made)
            on = isfield(st, 'virtual_box') && ~isempty(st.virtual_box) && isgraphics(st.virtual_box) && ...
                get(st.virtual_box, 'Value') == 1;
            C = [];
            why = '';
            if isfield(st, 'virtual'), C = st.virtual; why = st.virtual_why; end
        end

        function [C, why] = virtual_get(tab)
            %% The 3D to 2D numbers of the tab's run, made (or read from the cache) once per tab
            st = getappdata(tab, 'viewer3d_signals');
            if ~st.virtual_tried
                try
                    [C, why] = rabbit_virtual2d.cached(st.S.run_dir);
                catch e
                    C = [];
                    why = e.message;
                end
                if isempty(C) && isempty(why), why = 'no numbers were made'; end
                st.virtual = C;
                st.virtual_why = why;
                st.virtual_tried = true;
                setappdata(tab, 'viewer3d_signals', st);
            end
            C = st.virtual;
            why = st.virtual_why;
        end

        function virtual_ap(tab, C)
            %% ROI 1 averaged AP of the real and the virtual 2D runs, from the window start; zero gap in the note
            st = getappdata(tab, 'viewer3d_signals');
            L = rabbit_viewer3d.LABELS;
            ax = st.ap_ax;
            delete(allchild(ax));   % the marks are hidden handles: cla would leave them
            legend(ax, 'off');
            hold(ax, 'on');
            ylim(ax, [-0.05 1.15]);
            % Raw to 3D: ROI 1 on the surface, on the same window start
            ap_3d = struct('t', [], 'v', [], 'apd', NaN);
            curves = rabbit_viewer3d.roi_curves(st.S, 1);
            curves = curves(strcmp({curves.tag}, '3d'));
            if ~isempty(curves)
                ap_3d = struct('t', double(curves(1).t(:)'), 'v', double(curves(1).v(:)'), 'apd', double(curves(1).apd));
            end
            sets = {C.ap_real, L.real, rabbit_viewer3d.COL_2D, '-', '2d'; ...
                ap_3d, L.raw3d, rabbit_viewer3d.COL_3D, '-', '3d'; ...
                C.ap_virtual, L.virtual, rabbit_viewer3d.COL_VIRTUAL, '--', 'virtual'};
            h = gobjects(0);
            for r = 1:size(sets, 1)
                cu = sets{r, 1};
                if isempty(cu.v) || numel(cu.t) ~= numel(cu.v), continue; end
                name = sets{r, 2};
                if isfinite(cu.apd), name = sprintf('%s: %s %.0f ms', name, C.apd_name, cu.apd); end
                h(end+1) = plot(ax, cu.t * 1000, cu.v, 'Color', sets{r, 3}, 'LineStyle', sets{r, 4}, ...
                    'LineWidth', 1.6, 'Tag', ['viewer_ap_curve_' sets{r, 5}], 'DisplayName', name); %#ok<AGROW>
            end
            if ~isempty(h), legend(ax, h, 'Location', 'northeast', 'Interpreter', 'none', 'AutoUpdate', 'off'); end
            xlabel(ax, L.virtual_x);
            ylabel(ax, L.ap_y);
            title(ax, L.virtual_title, 'FontWeight', 'normal', 'Interpreter', 'none');
            note = [L.virtual_what ' ' rabbit_virtual2d.zero_line(C)];
            if numel(h) < size(sets, 1), note = [note '; a ROI 1 curve is missing']; end
            set(st.note, 'String', note);
        end

        function signals_zero(tab)
            %% Zero...: the zero gap in words and per pixel, in a window of its own
            [C, why] = rabbit_viewer3d.virtual_get(tab);
            rabbit_virtual2d.zero_figure(C, why);
        end

        function hist_draw(ax, sets, who, apd_name)
            %% Shares of the sets (rows: values, weights, name, colour, style, tag, filled) in 2 ms bins, medians dashed
            % who: per set, the short name and the weighting used in the
            % note on values outside the axis
            delete(allchild(ax));   % the marks are hidden handles: cla would leave them
            legend(ax, 'off');
            xlim(ax, 'auto');
            hold(ax, 'on');
            n_sets = size(sets, 1);
            allv = [];
            allw = [];
            nset = zeros(1, n_sets);
            for r = 1:n_sets
                v = sets{r, 1};
                w = sets{r, 2};
                if numel(w) ~= numel(v), continue; end
                ok = isfinite(v) & w > 0;
                if ~any(ok), continue; end
                allv = [allv; v(ok)]; %#ok<AGROW>
                allw = [allw; w(ok) / sum(w(ok))]; %#ok<AGROW>   % each set counts the same
                nset(r) = nnz(ok);
            end
            h = gobjects(0);
            out_txt = {};
            xr = [];
            if ~isempty(allv)
                % The axis spans the pooled 0.5-99.5 % (weighted); bins stay global
                xr = rabbit_viewer3d.weighted_prctile(allv, allw, [0.5 99.5]);
                xr = [floor(xr(1) / 2) * 2, ceil(xr(2) / 2) * 2 + 2];
                % Share of each set outside the axis, in its own weighting
                for r = find(nset > 0)
                    v = sets{r, 1}; w = sets{r, 2};
                    ok = isfinite(v) & w > 0;
                    out = ok & (v < xr(1) | v > xr(2));
                    sh = 100 * sum(w(out)) / sum(w(ok));
                    if sh > 0
                        if sh < 0.1, num = '<0.1'; else, num = sprintf('%.1f', sh); end
                        out_txt{end+1} = sprintf('%s %s %s', who{r, 1}, num, who{r, 2}); %#ok<AGROW>
                    end
                end
                edges = (floor(min(allv) / 2) * 2):2:(ceil(max(allv) / 2) * 2 + 2);
                for r = 1:n_sets
                    v = sets{r, 1};
                    w = sets{r, 2};
                    if numel(w) ~= numel(v), continue; end
                    ok = isfinite(v) & w > 0;
                    if ~any(ok), continue; end
                    [~, ~, bin] = histcounts(v(ok), edges);
                    wo = w(ok);
                    share = 100 * accumarray(bin(bin > 0), wo(bin > 0), [numel(edges) - 1, 1]) / sum(wo);
                    if size(sets, 2) >= 7 && sets{r, 7}
                        [xs, ys] = stairs(edges, [share; share(end)]);
                        patch(ax, [xs(1); xs; xs(end)], [0; ys; 0], [0.79 0.79 0.79], 'EdgeColor', 'none', ...
                            'HandleVisibility', 'off', 'Tag', ['viewer_hist_fill_' sets{r, 6}]);
                    end
                    h(end+1) = stairs(ax, edges, [share; share(end)], 'Color', sets{r, 4}, ...
                        'LineStyle', sets{r, 5}, 'LineWidth', 1.4, 'DisplayName', sets{r, 3}, ...
                        'Tag', ['viewer_hist_' sets{r, 6}]); %#ok<AGROW>
                    md = rabbit_viewer3d.weighted_median(v(ok), w(ok));
                    xl = line(ax, md * [1 1], [0 1.1 * max(share)], 'Color', sets{r, 4}, 'LineStyle', '--', ...
                        'Tag', ['viewer_hist_median_' sets{r, 6}], 'HandleVisibility', 'off');
                    xl.UserData = md;
                end
            end
            if ~isempty(h), legend(ax, h, 'Location', 'southoutside', 'Interpreter', 'none', 'FontSize', 7); end
            xlab = sprintf('%s (ms); 2 ms bins, dashed: medians', apd_name);
            if numel(xr) == 2 && xr(2) > xr(1)
                xlim(ax, xr);
                if ~isempty(out_txt)
                    xlab = {xlab, sprintf('outside the axis (not shown): %s', strjoin(out_txt, ', '))};
                    if numel(out_txt) > 2
                        % Three sets: the list on a line of its own, to fit under the axes
                        xlab = {xlab{1}, 'outside the axis (not shown):', strjoin(out_txt, ', ')};
                    end
                end
            end
            xlabel(ax, xlab);
            ylabel(ax, 'share (%)');
            title(ax, sprintf('%s over the tissue', apd_name), 'FontWeight', 'normal', 'Interpreter', 'none');
        end

        %% Raw to 2D, Raw to 3D and 3D to 2D by View, and the AP tab's saves

        function V = versions_model(S, virtual_dir)
            %% The three versions' activation and APD maps on the app's binned canvas, and where each View is
            % Raw to 2D: the run's 2D maps (om2d.mat) on its kept pixels.
            % Raw to 3D: the 3D maps imaged into each View's image plane
            % (align_3d.mat, as Align with 2D). 3D to 2D: the linked
            % virtual run's 2D maps on its kept pixels. A version without
            % maps is empty, with the reason in why
            L = rabbit_viewer3d.LABELS;
            hw = S.hw;
            V = struct('names', {{L.real, L.raw3d, L.virtual}}, 'tags', {{'raw2d', 'raw3d', 'virtual'}}, ...
                'hw', hw, 'apd', {cell(1, 3)}, 'act', {cell(1, 3)}, 'why', {{'', '', ''}}, ...
                'view_of', zeros(hw), 'view_cols', zeros(0, 3), 'render', [], 'perm', 1:hw(2), ...
                'shift', zeros(0, 2), 'view_cols_shown', zeros(0, 3));
            if ~S.has2d || prod(hw) == 0
                V.why = repmat({L.no_om2d}, 1, 3);
                return;
            end
            V.apd{1} = rabbit_viewer3d.kept_map(S.O, 'apd', hw);
            V.act{1} = rabbit_viewer3d.kept_map(S.O, 'activation', hw);
            % Raw to 3D: the stage's stored canvases, else the face values imaged here
            if S.has3d && ~isempty(S.rows)
                s3 = rabbit_viewer3d.source_set(S.run_dir, '3d');
                W = load(s3.align);
                A = struct('hw', hw, 'n_faces', size(S.faces, 1), 'rows', S.rows);
                V.apd{2} = rabbit_viewer3d.stored_or(W, 'apd_canvas_3d', hw, S.apd3, A);
                V.act{2} = rabbit_viewer3d.stored_or(W, 'act_canvas_3d', hw, S.act3, A);
                % The mesh through each View's camera, drawn in place of the Raw to 3D canvas
                try
                    V.render = rabbit_viewer3d.versions_render_model(S, W, s3);
                catch
                    V.render = [];
                end
            else
                V.why{2} = 'no 3D maps';
                if ~isempty(S.why3), V.why{2} = sprintf('no 3D maps (%s)', S.why3); end
            end
            % 3D to 2D: the linked virtual run's maps
            if isempty(virtual_dir)
                V.why{3} = 'no 3D to 2D run is linked to this run';
            else
                f = fullfile(char(virtual_dir), 'outputs', 'reprojection', 'mesh3d', 'om2d.mat');
                O_virtual = struct();
                if exist(f, 'file') == 2
                    % The maps only, not the stack
                    O_virtual = load(f, '-regexp', '^(apd|activation|keep|canvas_hw|om2d)$');
                    if isfield(O_virtual, 'om2d') && isstruct(O_virtual.om2d), O_virtual = O_virtual.om2d; end
                end
                if ~isfield(O_virtual, 'apd') && ~isfield(O_virtual, 'activation')
                    V.why{3} = sprintf('the 3D to 2D run has no 2D results (%s)', f);
                elseif ~isequal(double(rabbit_viewer3d.field_or(O_virtual, 'canvas_hw', [0 0])), hw)
                    V.why{3} = 'the 3D to 2D maps are on another canvas';
                else
                    V.apd{3} = rabbit_viewer3d.kept_map(O_virtual, 'apd', hw);
                    V.act{3} = rabbit_viewer3d.kept_map(O_virtual, 'activation', hw);
                end
            end
            % Each canvas pixel's View, and each View's columns
            for k = 1:numel(S.rows)
                p = S.rows(k).pix;
                V.view_of(p(p > 0)) = S.rows(k).view;
            end
            for k = unique(V.view_of(V.view_of > 0))'
                [~, c] = find(V.view_of == k);
                V.view_cols(end+1, :) = [k, min(c), max(c)];
            end
            V = rabbit_viewer3d.versions_order(V);
        end

        function V = versions_order(V)
            %% Show the Views as View1..View4 from left to right: each View's block of canvas columns moved, its pixels kept
            % Canvases made before 10 Dec 2026 hold them View1, View2,
            % View4, View3 (rabbit_rhythm_reproject.canvas_slots); newer
            % ones are already in order. A block runs from the View's first
            % column to the column before the next View's; the first block
            % starts at column 1, the last ends at the canvas edge.
            % V.perm: canvas column of each shown column; V.shift: the
            % column shift of each View; V.view_cols_shown: [view, first,
            % last] as shown
            n = V.hw(2);
            V.perm = 1:n;
            V.shift = zeros(0, 2);
            V.view_cols_shown = V.view_cols;
            if isempty(V.view_cols), return; end
            [~, o] = sort(V.view_cols(:, 2));
            vc = V.view_cols(o, :);
            first = [1; vc(2:end, 2)];
            last = [vc(2:end, 2) - 1; n];
            [~, by_view] = sort(vc(:, 1));
            V.perm = cell2mat(cellfun(@(k) first(k):last(k), num2cell(by_view(:)'), 'UniformOutput', false));
            starts = cumsum([1; last(by_view) - first(by_view) + 1]);
            V.shift = [vc(by_view, 1), starts(1:end-1) - first(by_view)];
            V.view_cols_shown = [vc(by_view, 1), vc(by_view, 2:3) + V.shift(:, 2)];
        end

        function R = versions_render_model(S, W, s3)
            %% The 3D mesh (atria cut) through each View's camera, on the binned canvas
            % R.views(k): xy (binned canvas col, row per vertex), z (camera
            % depth, mm), centre (camera centre), cols (the View's canvas
            % columns). The camera pixel goes to the canvas by the affine
            % fit of the row's canvas index (the split, rotation and flips)
            R = [];
            f = fullfile(fileparts(s3.align), 'cameras_3d.mat');
            if exist(f, 'file') ~= 2 || isempty(S.faces) || numel(S.act3) ~= size(S.faces, 1), return; end
            C = load(f, 'cams');
            cams = C.cams;
            if iscell(cams), cams = [cams{:}]; end
            [~, b, hwu] = rabbit_viewer3d.canvas_sizes(S.O, W);
            keep = rabbit_reconstruction_tab.viewer_data_cut(S.faces, isfinite(S.act3));
            F = S.faces(keep, :);
            P = S.pts;
            % Outward normals: the winding's sign that points away from the mesh centre
            fn = cross(P(F(:, 2), :) - P(F(:, 1), :), P(F(:, 3), :) - P(F(:, 1), :), 2);
            cen = (P(F(:, 1), :) + P(F(:, 2), :) + P(F(:, 3), :)) / 3;
            mid = mean(P(unique(F(:)), :), 1);
            sgn = sign(sum(sum(fn .* (cen - mid), 2)));
            if sgn == 0, sgn = 1; end
            vn = rabbit_viewer3d.vertex_normals(P, F);
            vn = vn ./ max(vecnorm(vn, 2, 2), eps);
            R = struct('keep', keep, 'F', F, 'fn', sgn * fn, 'cen', cen, 'vn', vn, ...
                'E', rabbit_viewer3d.boundary_edges(F), 'views', struct('view', {}, 'xy', {}, 'z', {}, 'centre', {}));
            for k = 1:numel(W.rows)
                r = double(W.rows(k).row);
                if r < 1 || r > numel(cams), continue; end
                m = reshape(double(W.rows(k).canvas_idx), double(W.rows(k).size));
                ok = m >= 1 & m <= prod(hwu);
                if nnz(ok) < 3, continue; end
                [rr, cc] = ndgrid(1:size(m, 1), 1:size(m, 2));
                [cr, ccn] = ind2sub(hwu, m(ok));
                T = [cc(ok) rr(ok) ones(nnz(ok), 1)] \ [cr ccn];
                c = cams(r);
                [u, v, z] = rabbit_multiview_projection.project(c, P);
                q = [u v ones(numel(u), 1)] * T;
                R.views(end+1) = struct('view', double(W.rows(k).view), ...
                    'xy', [(q(:, 2) - 0.5) / b + 0.5, (q(:, 1) - 0.5) / b + 0.5], 'z', z, ...
                    'centre', reshape(-c.R' * c.t(:), 1, 3));
            end
            if isempty(R.views), R = []; end
        end

        function versions_render(ax, V, S, vals, lim)
            %% The Raw to 3D row as the figure: each View's render on white, grey inside, black atria cut
            R = V.render;
            nv = size(S.pts, 1);
            % Face values to the vertices of the kept faces
            fv = vals(R.keep);
            ok = isfinite(fv);
            nf = size(R.F, 1);
            inc = sparse(R.F(:), repmat((1:nf)', 3, 1), 1, nv, nf);
            f0 = fv;
            f0(~ok) = 0;
            cnt = full(inc * double(ok));
            vv = full(inc * f0) ./ cnt;
            vv(cnt == 0) = NaN;
            cm = jet(256);
            idx = round(min(max((vv - lim(1)) / (lim(2) - lim(1)), 0), 1) * 255) + 1;
            base = repmat(rabbit_viewer3d.NO_VALUE_GREY, nv, 1);
            base(isfinite(vv), :) = cm(idx(isfinite(vv)), :);
            for k = 1:numel(R.views)
                w = R.views(k);
                % Headlight shading from this View's camera; faces of this View's columns only
                d = w.centre - S.pts;
                d = d ./ max(vecnorm(d, 2, 2), eps);
                shade = min(max(0.45 + 0.6 * abs(sum(R.vn .* d, 2)), 0), 1);
                cols = V.view_cols(V.view_cols(:, 1) == w.view, 2:3);
                in = true(nv, 1);
                if ~isempty(cols), in = w.xy(:, 1) >= cols(1) - 0.5 & w.xy(:, 1) <= cols(2) + 0.5; end
                use = any(in(R.F), 2);
                % Inner surface: the outward normal turned away from the camera
                inner = sum(R.fn .* (w.centre - R.cen), 2) < 0;
                % Moved with its View's columns (View1..View4 from left to right)
                dx = V.shift(V.shift(:, 1) == w.view, 2);
                if isempty(dx), dx = 0; end
                xyz = [w.xy(:, 1) + dx, w.xy(:, 2), -w.z];
                patch(ax, 'Faces', R.F(use & ~inner, :), 'Vertices', xyz, 'FaceVertexCData', base .* shade, ...
                    'FaceColor', 'interp', 'EdgeColor', 'none', 'FaceLighting', 'none', 'Tag', 'viewer_versions_raw3d');
                patch(ax, 'Faces', R.F(use & inner, :), 'Vertices', xyz, ...
                    'FaceVertexCData', rabbit_viewer3d.INSIDE_GREY .* shade, 'FaceColor', 'interp', ...
                    'EdgeColor', 'none', 'FaceLighting', 'none', 'Tag', 'viewer_versions_raw3d_inside');
                % The atria cut, a little towards the camera so the surface it borders does not hide it
                E = R.E(all(in(R.E), 2), :);
                n = size(E, 1);
                p = nan(3 * n, 3);
                p(1:3:end, :) = xyz(E(:, 1), :);
                p(2:3:end, :) = xyz(E(:, 2), :);
                p(:, 3) = p(:, 3) + 0.8;
                line(ax, p(:, 1), p(:, 2), p(:, 3), 'Color', 'k', 'LineWidth', 1.2, 'Tag', 'viewer_versions_raw3d_rim');
            end
        end

        function img = kept_map(O, name, hw)
            %% A 2D map on its kept pixels (keep of om2d.mat when it is there), NaN elsewhere
            img = rabbit_viewer3d.canvas_of(O, name, hw);
            if isfield(O, 'keep') && isequal(size(O.keep), hw), img(~logical(O.keep)) = NaN; end
        end

        function versions_draw(tab)
            %% The three versions' maps (popup: APD or activation) on one colour scale, View1..View4 over the columns
            st = getappdata(tab, 'viewer3d_signals');
            V = st.versions;
            if get(st.ver_popup, 'Value') == 2
                maps = V.act;
                label = 'Activation time (ms)';
            else
                maps = V.apd;
                label = sprintf('%s (ms)', st.S.apd_name);
            end
            % One scale: the 1st-99th percentile of all three, in whole ms
            pooled = cellfun(@(m) m(isfinite(m)), maps, 'UniformOutput', false);
            pooled = vertcat(pooled{:});
            lim = [0 1];
            if ~isempty(pooled), lim = [floor(prctile(pooled, 1)), ceil(prctile(pooled, 99))]; end
            if lim(2) <= lim(1), lim(2) = lim(1) + 1; end
            for k = 1:3
                ax = st.ver_ax(k);
                delete(allchild(ax));
                hold(ax, 'on');
                img = maps{k};
                if k == 2 && ~isempty(V.render) && ~isempty(img)
                    % Raw to 3D: the mesh through each View's camera, on white
                    fv = st.S.apd3;
                    if get(st.ver_popup, 'Value') == 2, fv = st.S.act3; end
                    rabbit_viewer3d.versions_render(ax, V, st.S, fv, lim);
                    set(ax, 'Color', 'w', 'YDir', 'reverse', 'XLim', [0.5 V.hw(2) + 0.5], 'YLim', [0.5 V.hw(1) + 0.5], ...
                        'DataAspectRatio', [1 1 1], 'XTick', [], 'YTick', [], 'Box', 'off', 'XColor', 'none', ...
                        'YColor', 'none');
                    colormap(ax, jet(256));
                    clim(ax, lim);
                    ylabel(ax, V.names{k}, 'Rotation', 0, 'HorizontalAlignment', 'right', ...
                        'VerticalAlignment', 'middle', 'FontSize', 9, 'Color', 'k');
                    continue;
                end
                if isempty(img)
                    text(ax, 0.5, 0.5, sprintf('not available: %s', V.why{k}), 'Units', 'normalized', ...
                        'HorizontalAlignment', 'center', 'Color', 'w', 'FontSize', 7, 'Interpreter', 'none', ...
                        'Tag', ['viewer_versions_why_' V.tags{k}]);
                    img = nan(V.hw);
                end
                img = img(:, V.perm);
                image(ax, 'CData', img, 'CDataMapping', 'scaled', 'AlphaData', double(isfinite(img)), ...
                    'Tag', ['viewer_versions_' V.tags{k}]);
                % Black where there is no value, as the 2D maps
                set(ax, 'Color', 'k', 'YDir', 'reverse', 'XLim', [0.5 V.hw(2) + 0.5], 'YLim', [0.5 V.hw(1) + 0.5], ...
                    'DataAspectRatio', [1 1 1], 'XTick', [], 'YTick', [], 'Box', 'on', 'Layer', 'top');
                colormap(ax, jet(256));
                clim(ax, lim);
                ylabel(ax, V.names{k}, 'Rotation', 0, 'HorizontalAlignment', 'right', 'VerticalAlignment', 'middle', ...
                    'FontSize', 9);
            end
            % View1..View4 over their columns, above the first row
            for k = 1:size(V.view_cols_shown, 1)
                text(st.ver_ax(1), mean(V.view_cols_shown(k, 2:3)), 0.5, sprintf('View%d', V.view_cols_shown(k, 1)), ...
                    'HorizontalAlignment', 'center', 'VerticalAlignment', 'bottom', 'FontSize', 8, ...
                    'Clipping', 'off', 'Tag', 'viewer_versions_view');
            end
            delete(findall(tab, 'Tag', 'viewer_versions_colourbar'));
            cb = colorbar(st.ver_ax(2), 'Tag', 'viewer_versions_colourbar');
            cb.Units = 'normalized';
            cb.Position = [0.945 0.53 0.01 0.395];
            cb.Label.String = label;
        end

        function signals_exports(tab)
            %% Save button and right-click menu (om_export) on every visual of the AP tab: PNG, JPG, PDF and the data as CSV
            % The window's names, folder and status line come from the
            % appdata viewer3d_export of the tab (fields name @(word),
            % folder @() and after @(path)) when the window sets it
            st = getappdata(tab, 'viewer3d_signals');
            parts = {st.ap_ax, 'averaged_ap', 'vector', @(path) rabbit_viewer3d.csv_ap(st.ap_ax, path); ...
                st.beat_ax, 'apd_per_beat', 'vector', @(path) rabbit_viewer3d.csv_beats(st.beat_ax, st.S.apd_name, path); ...
                st.hist_ax, 'apd_over_tissue', 'vector', @(path) rabbit_viewer3d.csv_hist(st.hist_ax, st.S.apd_name, path); ...
                st.mesh_ax, 'activation_mesh', 'image', @(path) rabbit_viewer3d.csv_mesh(tab, path)};
            for k = 1:size(parts, 1)
                word = parts{k, 2};
                om_export.attach(parts{k, 1}, struct('name', @() rabbit_viewer3d.export_name(tab, word), ...
                    'folder', @() rabbit_viewer3d.export_folder(tab), 'content', parts{k, 3}, 'csv', parts{k, 4}, ...
                    'after', @(path) rabbit_viewer3d.export_after(tab, path)));
            end
            % The three versions' maps: one picture of the three rows, one CSV
            for k = 1:3
                om_export.attach(st.ver_ax(k), struct('name', @() rabbit_viewer3d.export_name(tab, 'versions'), ...
                    'folder', @() rabbit_viewer3d.export_folder(tab), 'content', 'image', 'toolbar', 'none', ...
                    'targets', @() st.ver_ax, 'csv', @(path) rabbit_viewer3d.csv_versions(tab, path), ...
                    'after', @(path) rabbit_viewer3d.export_after(tab, path)));
            end
        end

        function name = export_name(tab, word)
            ex = getappdata(tab, 'viewer3d_export');
            name = word;
            if isstruct(ex) && isfield(ex, 'name'), name = ex.name(word); end
        end

        function folder = export_folder(tab)
            ex = getappdata(tab, 'viewer3d_export');
            folder = '';
            if isstruct(ex) && isfield(ex, 'folder'), folder = ex.folder(); end
        end

        function export_after(tab, path)
            ex = getappdata(tab, 'viewer3d_export');
            if isstruct(ex) && isfield(ex, 'after'), ex.after(path); end
        end

        function csv_ap(ax, path)
            %% The averaged AP curves as drawn: per curve its times (ms) and its normalised values
            h = flipud(findobj(ax, '-regexp', 'Tag', '^viewer_ap_curve_'));
            if isempty(h), error('om_export:Empty', 'Nothing to save yet: no AP curve is shown.'); end
            header = {};
            cols = {};
            for k = 1:numel(h)
                tag = erase(h(k).Tag, 'viewer_ap_curve_');
                header = [header, {['time_ms_' tag], ['ap_normalised_' tag]}]; %#ok<AGROW>
                cols = [cols, {double(h(k).XData(:)), double(h(k).YData(:))}]; %#ok<AGROW>
            end
            om_export.write_table(path, header, cols);
        end

        function csv_beats(ax, apd_name, path)
            %% APD per beat as drawn: set, beat, APD (ms)
            h = flipud(findobj(ax, '-regexp', 'Tag', '^viewer_beats_(2d|3d)$'));
            if isempty(h), error('om_export:Empty', 'Nothing to save yet: no APD per beat is shown.'); end
            set_col = {};
            beat = [];
            apd = [];
            for k = 1:numel(h)
                n = numel(h(k).XData);
                set_col = [set_col; repmat({h(k).DisplayName}, n, 1)]; %#ok<AGROW>
                beat = [beat; double(h(k).XData(:))]; %#ok<AGROW>
                apd = [apd; double(h(k).YData(:))]; %#ok<AGROW>
            end
            om_export.write_table(path, {'set', 'beat', sprintf('%s_ms', lower(apd_name))}, {set_col, beat, apd});
        end

        function csv_hist(ax, apd_name, path)
            %% The APD shares as drawn: bin edges (ms) and each set's share (%)
            h = flipud(findobj(ax, '-regexp', 'Tag', '^viewer_hist_[a-z0-9]+$'));
            if isempty(h), error('om_export:Empty', 'Nothing to save yet: no APD shares are shown.'); end
            edges = double(h(1).XData(:));
            q = lower(apd_name);
            header = {sprintf('bin_lower_%s_ms', q), sprintf('bin_upper_%s_ms', q)};
            cols = {edges(1:end - 1), edges(2:end)};
            for k = 1:numel(h)
                y = double(h(k).YData(:));
                header{end+1} = ['share_percent_' erase(h(k).Tag, 'viewer_hist_')]; %#ok<AGROW>
                cols{end+1} = y(1:end - 1); %#ok<AGROW>
            end
            om_export.write_table(path, header, cols);
        end

        function csv_mesh(tab, path)
            %% The small mesh's activation per face (ms), NaN where it has none
            st = getappdata(tab, 'viewer3d_signals');
            if ~isfield(st, 'mesh_values') || isempty(st.mesh_values)
                error('om_export:Empty', 'Nothing to save yet: the mesh has no activation.');
            end
            v = double(st.mesh_values(:));
            om_export.write_table(path, {'face', 'activation_ms'}, {(1:numel(v))', v});
        end

        function csv_versions(tab, path)
            %% The three versions' maps as shown (APD or activation): version, View, canvas row and column, value (ms)
            st = getappdata(tab, 'viewer3d_signals');
            V = st.versions;
            if get(st.ver_popup, 'Value') == 2
                maps = V.act;
                q = 'activation_ms';
            else
                maps = V.apd;
                q = sprintf('%s_ms', lower(st.S.apd_name));
            end
            name = {};
            view_col = [];
            row = [];
            col = [];
            val = [];
            for k = 1:3
                if isempty(maps{k}), continue; end
                idx = find(isfinite(maps{k}));
                [r, c] = ind2sub(V.hw, idx);
                name = [name; repmat(V.names(k), numel(idx), 1)]; %#ok<AGROW>
                view_col = [view_col; V.view_of(idx)]; %#ok<AGROW>
                row = [row; r]; %#ok<AGROW>
                col = [col; c]; %#ok<AGROW>
                val = [val; maps{k}(idx)]; %#ok<AGROW>
            end
            if isempty(val), error('om_export:Empty', 'Nothing to save yet: no map is shown.'); end
            view_name = cellfun(@(v) sprintf('View%d', v), num2cell(view_col), 'UniformOutput', false);
            view_name(view_col == 0) = {''};
            om_export.write_table(path, {'version', 'view', 'canvas_row', 'canvas_col', q}, ...
                {name, view_name, row, col, val});
        end

        function signals_rotate(tab, h)
            st = getappdata(tab, 'viewer3d_signals');
            r = rotate3d(st.mesh_ax);
            r.Enable = rabbit_viewer3d.on_off(get(h, 'Value'));
        end

        function signals_reset(tab)
            st = getappdata(tab, 'viewer3d_signals');
            view(st.mesh_ax, 3);
            rabbit_viewer3d.set_camera(st.mesh_ax, st.camera);
        end

        function masks = roi_masks(O, hw)
            %% ROI masks on the binned canvas, one cell each
            masks = {};
            if ~isfield(O, 'roi_masks') || isempty(O.roi_masks), return; end
            r = O.roi_masks;
            if iscell(r)
                masks = r(:)';
            elseif islogical(r) || isnumeric(r)
                for k = 1:size(r, 3), masks{k} = logical(r(:, :, k)); end %#ok<AGROW>
            end
            masks = masks(cellfun(@(m) isequal(size(m), hw), masks));
        end

        function pix = seed_pixels(S)
            pix = [];
            rc = double(rabbit_viewer3d.field_or(S.O, 'seed_rc', []));
            if numel(rc) >= 2 && all(S.hw > 0), pix = sub2ind(S.hw, rc(1), rc(2)); end
        end

        function [v, n] = trace_2d(S, pix)
            %% Mean of the locally normalised averaged 2D traces over canvas pixels pix, rescaled 0-1
            v = []; n = 0;
            if isempty(pix) || ~isfield(S.O, 'stack_raw'), return; end
            [in, r] = ismember(pix(:), double(S.O.stack_idx(:)));
            r = r(in);
            n = numel(r);
            if n == 0, return; end
            X = rabbit_viewer3d.local_norm(S.O.stack_raw(r, :));
            v = rabbit_viewer3d.rescale01(mean(X, 1, 'omitnan'));
        end

        function [f, w] = footprint_3d(S, k)
            %% Faces and weights of ROI k (k = 0: the seed) from signals_3d.mat
            f = []; w = [];
            G = S.G;
            if k == 0
                if isfield(G, 'seed') && isfield(G.seed, 'face'), f = G.seed.face; w = G.seed.w; end
            elseif isfield(G, 'roi') && numel(G.roi) >= k && isfield(G.roi, 'face')
                f = G.roi(k).face; w = G.roi(k).w;
            end
            f = double(f(:)); w = double(w(:));
            if numel(w) ~= numel(f), w = ones(size(f)); end
        end

        function v = trace_faces(X, f, w)
            %% Weighted mean of the locally normalised face traces (faces with data), rescaled 0-1
            Y = rabbit_viewer3d.local_norm(X(f, :));
            ok = all(isfinite(Y), 2);
            v = [];
            if ~any(ok), return; end
            v = rabbit_viewer3d.rescale01((w(ok)' * Y(ok, :)) / sum(w(ok)));
        end

        function m = wmean(v, f, w)
            m = NaN;
            if isempty(v) || isempty(f), return; end
            x = v(f);
            ok = isfinite(x);
            if any(ok), m = sum(w(ok) .* x(ok)) / sum(w(ok)); end
        end

        function c = no_curves()
            c = struct('tag', {}, 't', {}, 'v', {}, 'beat_ms', {}, 'zero', {}, 'shift', {}, 'name', {}, ...
                'colour', {}, 'style', {}, 'm', {}, 'apd', {}, 'map_ms', {});
        end

        function cu = make_curve(S, tag, t, v, seed_v, beat_or_seed_ms, zero, name, colour, style)
            %% One curve with its activation (beat time, ms) and its APD marks
            % seed_v empty: beat_or_seed_ms is the curve's own activation (a
            % picked face: the map's). Else the mean trace's activation by
            % the map's method, cross-correlation as a delay from the seed
            % (beat time beat_or_seed_ms). Beat times already hold the index
            % shift, so apd_trace gets a shift of 0
            cu = struct('tag', tag, 't', t, 'v', v, 'beat_ms', NaN, 'zero', zero, 'shift', 0, ...
                'name', name, 'colour', colour, 'style', style, ...
                'm', struct('rest', NaN, 'amp', NaN, 'amp_level', NaN, 't_act', NaN, 't_end', NaN), ...
                'apd', NaN, 'map_ms', NaN);
            if isempty(v) || numel(t) ~= numel(v), return; end
            if isempty(seed_v)
                cu.beat_ms = beat_or_seed_ms;
            else
                cu.beat_ms = rabbit_viewer3d.trace_activation(S, v, t, seed_v, beat_or_seed_ms);
            end
            cu.map_ms = cu.beat_ms - zero;
            if ~isfinite(cu.beat_ms), return; end
            try
                [cu.apd, m] = rabbit_mesh3d.apd_trace(v, t, cu.beat_ms, 0, S.apd_percent, S.rmp_method);
                f = fieldnames(cu.m);
                for k = 1:numel(f)
                    if isfield(m, f{k}), cu.m.(f{k}) = double(m.(f{k})); end
                end
            catch
                cu.apd = NaN;
            end
        end

        function beat_ms = trace_activation(S, v, t, seed_v, seed_beat_ms)
            %% Activation of one mean trace by the map's method, as a time in the averaged beat (ms)
            beat_ms = NaN;
            fps = 1 / median(diff(t));
            try
                if isempty(seed_v) || numel(seed_v) ~= numel(v), seed_v = v; end
                a = rabbit_mesh3d.activation(v(:)', seed_v(:)', S.method, S.percent, fps, S.interp, S.rmp_method);
                if strcmp(S.method, 'xcorr')
                    beat_ms = seed_beat_ms + a(1);     % delay from the seed trace
                else
                    beat_ms = 1000 * t(1) + a(1);      % from the window start
                end
            catch
            end
        end

        function apd = per_beat_apd(S, sig, t, ref)
            %% APD<p> of every kept beat of a pre-average signal (windows from the 2D beats, file axis)
            apd = [];
            b = S.beats;
            if isstruct(b) && ~isfield(b, 'L') && isfield(b, 'window_length'), b.L = b.window_length; end
            if isempty(sig) || isempty(t) || ~isstruct(b) || ~isfield(b, 'starts_final') || ~isfield(b, 'L') || ...
                    isempty(b.L)
                return;
            end
            nd = double(rabbit_viewer3d.field_or(b, 'n_doublings', 0));
            starts = 1 + (double(b.starts_final(:)') - 1) / 2^nd;
            if isfield(b, 'kept') && ~isempty(b.kept)
                k = b.kept(:)';
                if islogical(k) && numel(k) == numel(starts), starts = starts(k);
                elseif isnumeric(k) && all(k >= 1 & k <= numel(starts)), starts = starts(k); end
            end
            Lf = round(double(b.L) / 2^nd);   % L: the window on the doubled axis
            if isempty(ref) || ~isfinite(ref.beat_ms), return; end
            % Reference trace on this time base, for xcorr/midpoint delays
            ref_t = ref.t - ref.t(1);
            apd = nan(1, numel(starts));
            for i = 1:numel(starts)
                idx = round(starts(i)) + (0:Lf - 1);
                if idx(1) < 1 || idx(end) > numel(sig), continue; end
                ti = t(idx) - t(idx(1));
                v = rabbit_viewer3d.rescale01(rabbit_viewer3d.local_norm(sig(idx)));
                rv = interp1(ref_t, ref.v, ti, 'linear', NaN);
                rv(~isfinite(rv)) = 0;
                beat = rabbit_viewer3d.trace_activation(S, v, ti + ref.t(1), rv, ref.beat_ms);
                if ~isfinite(beat), continue; end
                try
                    apd(i) = rabbit_mesh3d.apd_trace(v, ti + ref.t(1), beat, 0, S.apd_percent, S.rmp_method);
                catch
                end
            end
        end

    end
end
