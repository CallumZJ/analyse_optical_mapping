classdef rabbit_mesh3d_stage
    %% The 3D processing stage: the recorded 2D steps redone on the heart's surface
    % Collin Snitchler
    % 07.12.2026
    % Runs in the Reconstruction step's reprojection stage, after the
    % cross-check projection (the 2D maps projected as before; never
    % changed here). The raw frames go onto the mesh with F/F0-equalised
    % WEIFR weights (rabbit_mesh3d), leave-one-out is decided on each
    % View's own 3D activation (rabbit_mesh3d_loo), and the steps chosen
    % in 2D (the recipe, rabbit_om_recipe) are redone on the surface, with
    % every pixel size in mm from the operator's own cameras. CV on the
    % surface: rabbit_mesh3d_cv
    %
    % [rec, res, warn] = rabbit_mesh3d_stage.run(ctx), never throws
    % ctx: run_dir, proj_dir (outputs/reprojection), roi_json, mesh_file,
    %   r (run()'s result; r.weifr_operator holds cams and Sraw), p (run()'s
    %   resolved projection parameters), recipe (rabbit_om_recipe.snapshot),
    %   results_2d (rabbit_om_recipe.results_2d), raw (the loaded source
    %   frames, or [] to read the recording file), make_video (Map and
    %   video), progress (@(frac, msg), false = cancel), display_limits
    %   (optional), engine_version (tests only).
    % rec: status 'made' | 'skipped' | 'failed', why, timing, cache, loo,
    %   checks, pixel_check, steps_text. res: folder, files, manifest_path.
    % warn: '' or the stage's warnings in one line
    %
    % Files go into proj_dir/mesh3d. They are written in mesh3d.tmp_<time>,
    % manifest last, then renamed, so the viewer never sees half a set and
    % a Redo archive moves them with their projection. A skipped or failed
    % run leaves a manifest that says why (and om2d.mat for the AP tab).
    % The cache (run_dir/stages/reprojection3d/cache/<part>.mat) keeps each
    % part with the key of all it depends on, so an unchanged recipe reuses
    % every part. Colour limits are in no key
    %
    % geo, the frame layout handed to the engine: bounds (region_bounds_src,
    % ROI row order), rotation, flip_rows, view_flips, src_hw (source frame
    % size), canvas_hw (unbinned canvas), binning (final), roi_rows (View
    % name of each ROI row), view_of_row (View number of each ROI row),
    % loo_dilate_mm (how far the 3D leave-one-out widens its face set)

    properties (Constant)
        ENGINE_VERSION = '3d.3';          % bumped with any change of the maths (3d.3: xcorr origin from 2D)
        LOO_MODE = '3d';                  % the leave-one-out that decides the 3D maps
        SCHEMA = 'rabbit_mesh3d.manifest.v2';
        FOLDER = 'mesh3d';
        PARTS = {'operator', 'projection', 'series_act', 'series_apd', 'activation', 'apd', 'cv', 'video'};
        RECIPE_KEY_PARTS = {'source', 'operator', 'projection', 'series_act', 'series_apd', 'activation', 'apd', ...
            'cv', 'video', 'display'};
        ENGINE_FILES = {'rabbit_mesh3d', 'rabbit_mesh3d_cv', 'rabbit_mesh3d_loo', ...
            'rabbit_multiview_projection', 'rabbit_mesh3d_stage'};
        PIXEL_SKIP = 0.30;                % and skip the 3D chain above
        RIM_MM = 1;                       % comparisons leave out faces this close to the open edge
        LABEL_SET = '3D processed';
        LABEL_HEADER = '3D processed (on the heart''s surface)';
        LABEL_CV = 'speed on the surface (m/s)';
        LABEL_CV_APPARENT = 'apparent speed on the surface (m/s), not CV';
        EDGE_RIM_NOTE = ['3D keeps the rim of the tissue that the 2D maps lose to their spatial filters; a keep ' ...
            'area drawn after a 2D Gaussian also mixed background into the 2D rim. Comparisons with the ' ...
            'cross-check leave out the faces within 1 mm of the open edge.'];
        NOT_IN_3D = {'map types other than activation and APD', 'beat-by-beat maps', 'fits', 'isochrones', ...
            'BioPAC', 'exports of the 2D tabs'};
    end

    methods (Static)

        function [rec, res, warn] = run(ctx)
            %% The whole 3D chain for one projection; never throws
            t_all = tic;
            rec = rabbit_mesh3d_stage.empty_record();
            res = struct('folder', '', 'files', {{}}, 'manifest_path', '');
            warns = {};
            man = struct();                  % what goes into the manifest
            cancelled = false;
            ctx_ok = isstruct(ctx) && isscalar(ctx);
            if ~ctx_ok, ctx = struct(); end
            prog = rabbit_mesh3d_stage.field(ctx, 'progress', []);
            snap = rabbit_mesh3d_stage.field(ctx, 'recipe', []);
            res2d = rabbit_mesh3d_stage.field(ctx, 'results_2d', []);
            % Shared with the nested functions. main sets them; X is the
            % raw face series, which make_series moves to xbuf. chain_pre
            % frees xbuf after its steps, so beat averaging runs with one
            % faces x T array less. chain fills xbuf with one View's series.
            % pre is chain_pre's result, made once for every map
            % Names in main: oper = the operator products (op0, G, px, the
            % ROI and seed footprints); proj = the projection products (op,
            % the leave-one-out record, the raw face series X); act_ser and
            % apd_ser = the averaged face series of the activation and APD
            % maps; act_out, apd_out and cv_out = the maps made from them;
            % align = the products on the 2D canvas. op0 = the operator
            % without leave-one-out, op = the one the leave-one-out
            % decided, G = the mesh geometry, px = the pixel sizes in mm
            frac_now = 0;
            X = []; G = []; px = []; oper = []; geo = []; act_step = []; steps_pre = []; pre = []; beats = [];
            xbuf = [];
            try
                if ~ctx_ok
                    error('analyse_om:Mesh3d:BadContext', 'The 3D stage was called without its inputs.');
                end
                main();
                rec.status = 'made';
            catch err
                switch err.identifier
                    case {'analyse_om:Mesh3d:Cancelled', 'rabbit_mesh3d:cancelled'}
                        rec.status = 'skipped';
                        rec.why = 'cancelled';
                    case 'analyse_om:Mesh3d:Skip'
                        rec.status = 'skipped';
                        rec.why = err.message;
                    otherwise
                        rec.status = 'failed';
                        rec.why = err.message;
                        rec.error = struct('identifier', err.identifier, 'where', rabbit_mesh3d_stage.where_of(err));
                end
            end
            rec.timing.total_s = toc(t_all);
            if ~strcmp(rec.status, 'made')
                % The skipped/failed set: the reason, the recipe and the
                % 2D results (the AP tab shows 2D with the reason)
                try
                    man.status = rec.status;
                    man.why = rec.why;
                    [res, wfail] = rabbit_mesh3d_stage.write_set(ctx, snap, man, rec, struct(), {});
                    if ~isempty(wfail), warns{end + 1} = wfail; end
                catch werr
                    warns{end + 1} = ['3D: the record of the skipped run was not written (' werr.message ').'];
                end
            end
            res.status = rec.status;
            if ~strcmp(rec.status, 'made') && ~strcmp(rec.why, 'cancelled') && ~isempty(rec.why)
                warns{end + 1} = ['3D processing ' rec.status ': ' rec.why];
            end
            warn = strjoin(warns, ' ');

            function main()
                %% The chain; any error leaves through run's catch
                need = {'run_dir', 'proj_dir', 'mesh_file', 'r'};
                for q = 1:numel(need)
                    if ~isfield(ctx, need{q}) || isempty(ctx.(need{q}))
                        error('analyse_om:Mesh3d:BadContext', 'The 3D stage was called without %s.', need{q});
                    end
                end
                tick(0, 'checking the recorded 2D steps');

                %% Recipe
                [ok, why] = rabbit_mesh3d_stage.recipe_check(snap);
                if ~ok, skip(why); end
                r = ctx.r;
                if ~isfield(r, 'weifr_operator') || ~isstruct(r.weifr_operator) || ~isfield(r.weifr_operator, 'cams')
                    skip(['the projection''s operator does not keep its cameras (made before 3D processing); ' ...
                        'Redo projection.']);
                end
                op_old = r.weifr_operator;
                ev = rabbit_mesh3d_stage.field(ctx, 'engine_version', rabbit_mesh3d_stage.ENGINE_VERSION);
                base_key = {ev, rabbit_mesh3d_stage.engine_shas()};
                rk = rabbit_mesh3d_stage.recipe_keys(snap);
                steps = rabbit_mesh3d_stage.steps_of(snap);
                i_avg = find(strcmp({steps.step}, 'average_beats'));
                [idx, steps_pre, moved] = rabbit_mesh3d_stage.frames_plan(snap, steps(1:i_avg - 1));
                beats = rabbit_mesh3d_stage.beats_of(snap);
                act_step = rabbit_mesh3d_stage.map_step(snap, 'activation');
                [apd_step, apd_why] = rabbit_mesh3d_stage.map_step(snap, 'apd');
                if ~isempty(apd_why), warns{end + 1} = ['3D: ' apd_why]; end
                man.frames = struct('n_projected', numel(idx), 'first', idx(1), 'last', idx(end), ...
                    'clip_moved_to_source', moved);

                %% Frames: the loaded array, or the recording file
                [src, src_hw, src_note] = rabbit_mesh3d_stage.frame_source(ctx, snap, idx);
                if ~isempty(src_note), man.source_note = src_note; end
                geo = rabbit_mesh3d_stage.geo_of(r, snap, src_hw);
                nrow = size(geo.bounds, 1);

                %% Operator, geometry, pixel sizes, footprints and F0 (cached)
                tick(0.02, 'building the 3D operator');
                t_oper = tic;
                keep_px = rabbit_mesh3d_stage.rows_px(snap, 'keep', rabbit_mesh3d_stage.field(snap, 'keep', []), nrow);
                rois = rabbit_mesh3d_stage.field(snap, 'roi', struct('views', {}));
                roi_px = cell(1, numel(rois));
                for k = 1:numel(rois)
                    roi_px{k} = rabbit_mesh3d_stage.rows_px(snap, sprintf('roi_%d', k), rois(k), nrow);
                end
                seed_px_act = rabbit_mesh3d_stage.rows_px(snap, 'seed_activation', ...
                    rabbit_mesh3d_stage.seed_of(snap, 'activation'), nrow);
                seed_px_apd = rabbit_mesh3d_stage.rows_px(snap, 'seed_apd', rabbit_mesh3d_stage.seed_of(snap, 'apd'), nrow);
                p_rec = rabbit_mesh3d_stage.plain(rabbit_mesh3d_stage.field(ctx, 'p', struct()));
                k_op = rabbit_mesh3d_stage.hash({base_key, rk.operator, rabbit_mesh3d_stage.file_sha(ctx.mesh_file), ...
                    op_old.cams, p_rec, op_old.params.DisagreeMs, geo.bounds, geo.rotation, geo.flip_rows, ...
                    geo.view_flips, keep_px, roi_px, seed_px_act, seed_px_apd, ...
                    rabbit_mesh3d_stage.source_id(snap), idx, src_hw, geo.canvas_hw});
                [hit, oper] = part_get('operator', k_op);
                if ~hit
                    oper = rabbit_mesh3d_stage.make_operator(r, op_old, geo, src, idx, src_hw, keep_px, roi_px, ...
                        seed_px_act, seed_px_apd, @(f, m) tick(0.02 + 0.04 * f, m));
                    part_put('operator', k_op, oper);
                end
                op0 = oper.op0; G = oper.G; px = oper.px;
                rec.timing.operator_s = toc(t_oper);

                %% Mesh pixel size against the 2D calibration
                [rec.pixel_check, pw, pskip] = rabbit_mesh3d_stage.pixel_check(op0, px, snap, geo);
                man.pixel_check = rec.pixel_check;
                man.px = rabbit_mesh3d_stage.px_record(px, op0);
                if ~isempty(pw), warns = [warns, pw]; end
                if ~isempty(pskip), skip(pskip); end
                geo.loo_dilate_mm = rabbit_mesh3d_stage.dilate_mm(steps, px);
                for k = 1:numel(oper.fp_roi)
                    if isempty(oper.fp_roi{k}.face)
                        warns{end + 1} = sprintf('3D: ROI %d has no face with data on the mesh.', k); %#ok<AGROW>
                    end
                end

                %% Projection and the 3D leave-one-out (cached)
                t_proj = tic;
                % The late filter as in 2D: its switch, and its beat window
                % from rabbit_rhythm_reproject.outlier_window (none when no
                % pacing cycle was given)
                pacing = rabbit_mesh3d_stage.field(p_rec, 'PacingCycleMs', ...
                    rabbit_mesh3d_stage.field(r, 'pacing_cycle_ms', []));
                ow = struct('OutlierWindowMs', rabbit_mesh3d_stage.field(p_rec, 'OutlierWindowMs', 'auto'), ...
                    'PacingCycleMs', pacing);
                try
                    [win, win_src] = rabbit_rhythm_reproject.outlier_window(ow);
                catch
                    win = [];
                    win_src = 'none (the recorded window was not read)';
                end
                [win3, win_rule] = rabbit_mesh3d_stage.loo_window(win, ...
                    rabbit_mesh3d_stage.new_zero_of(rabbit_mesh3d_stage.field(act_step, 'zero', struct())));
                outlier = struct('OutlierFilter', logical(rabbit_mesh3d_stage.field(p_rec, 'OutlierFilter', true)), ...
                    'OutlierMs', rabbit_mesh3d_stage.field(p_rec, 'OutlierMs', 30), ...
                    'OutlierSide', rabbit_mesh3d_stage.field(p_rec, 'OutlierSide', 'late'), ...
                    'Window', win3, 'window_2d', win, 'window_source', win_src, 'window_rule', win_rule);
                k_proj = rabbit_mesh3d_stage.hash({k_op, rk.projection, rabbit_mesh3d_stage.LOO_MODE, steps_pre, ...
                    beats, act_step, rabbit_mesh3d_stage.seed_of(snap, 'activation'), op_old.used, outlier, ...
                    geo.loo_dilate_mm});
                [hit, proj] = part_get('projection', k_proj);
                if ~hit
                    [proj, pre] = rabbit_mesh3d_stage.make_projection(op0, op_old, oper, G, px, geo, src, idx, ...
                        outlier, @chain, @tick);
                    part_put('projection', k_proj, proj);
                end
                X = proj.X;
                proj.X = [];                   % the face series is held in X now, freed once the averaged series are made
                op = proj.op;
                rec.loo = proj.loo;
                man.loo = proj.loo;
                loo_warn = rabbit_mesh3d_stage.field(proj.loo, 'warning', '');
                if ~isempty(loo_warn), warns{end + 1} = loo_warn; end
                man.blend = 'per-View F/F0 equalised';
                man.blend_dark = rabbit_mesh3d_stage.field(oper.Mb0, 'dark', []);
                man.blend_dark_note = rabbit_mesh3d_stage.field(oper.Mb0, 'dark_note', '');
                rec.timing.projection_s = toc(t_proj);

                %% Averaged series per map (cached)
                tick(0.65, 'redoing the 2D steps on the surface');
                t_chain = tic;
                oa_act = rabbit_mesh3d_stage.on_average_steps(act_step.steps, act_step.last);
                k_sa = rabbit_mesh3d_stage.hash({k_proj, oa_act, rk.series_act});
                [hit_sa, act_ser] = part_get('series_act', k_sa);
                if ~hit_sa
                    act_ser = make_series(act_step.steps, act_step.last);
                    part_put('series_act', k_sa, act_ser);
                end
                apd_ser = [];
                k_sp = '';
                if ~isempty(apd_step)
                    oa_apd = rabbit_mesh3d_stage.on_average_steps(apd_step.steps, apd_step.last);
                    k_sp = rabbit_mesh3d_stage.hash({k_proj, oa_apd, rk.series_act});
                    if strcmp(k_sp, k_sa)
                        apd_ser = act_ser;
                        rec.cache.series_apd = 'same as series_act';
                    else
                        [hit_sp, apd_ser] = part_get('series_apd', k_sp);
                        if ~hit_sp
                            apd_ser = make_series(apd_step.steps, apd_step.last);
                            part_put('series_apd', k_sp, apd_ser);
                        end
                    end
                elseif ~isempty(apd_why)
                    rec.cache.series_apd = ['not made: ' apd_why];
                else
                    rec.cache.series_apd = 'not needed: no APD map in 2D';
                end
                X = [];                      % raw and pre-average face series no longer needed
                pre = [];
                rec.timing.chain_s = toc(t_chain);

                %% Activation (cached)
                tick(0.80, 'activation on the surface');
                t_maps = tic;
                mode_act = rabbit_mesh3d_stage.mode_filter(snap, 'activation');
                k_act = rabbit_mesh3d_stage.hash({k_sa, rk.activation, act_step, mode_act});
                [hit, act_out] = part_get('activation', k_act);
                if ~hit
                    act_out = rabbit_mesh3d_stage.make_activation(act_ser, act_step, mode_act, oper.fp_seed_act, G, px, ...
                        geo.binning);
                    part_put('activation', k_act, act_out);
                end
                man.seed = rabbit_mesh3d_stage.seed_record(snap, oper, act_out);
                % Where 2D would have stopped here (e.g. an index shift
                % outside the window)
                an = rabbit_mesh3d_stage.field(act_out.info, 'note', '');
                if ~isempty(an)
                    man.activation_note = char(an);
                    warns{end + 1} = ['3D activation: ' char(an)];
                end

                %% APD (cached)
                apd_out = [];
                if ~isempty(apd_step)
                    tick(0.85, 'APD on the surface');
                    mode_apd = rabbit_mesh3d_stage.mode_filter(snap, 'apd');
                    k_apd = rabbit_mesh3d_stage.hash({k_sp, rk.apd, apd_step, mode_apd});
                    [hit, apd_out] = part_get('apd', k_apd);
                    if ~hit
                        apd_out = rabbit_mesh3d_stage.make_apd(apd_ser, apd_step, mode_apd, oper.fp_seed_apd, G, px, ...
                            geo.binning);
                        part_put('apd', k_apd, apd_out);
                    end
                    an = rabbit_mesh3d_stage.field(apd_out.info, 'note', '');
                    if ~isempty(an)
                        man.apd_note = char(an);
                        warns{end + 1} = ['3D APD: ' char(an)];
                    end
                elseif ~isempty(apd_why)
                    rec.cache.apd = ['not made: ' apd_why];
                else
                    rec.cache.apd = 'not needed: no APD map in 2D';
                end
                rec.timing.maps_s = toc(t_maps);

                %% CV on the surface (cached)
                tick(0.90, 'CV on the surface');
                t_cv = tic;
                [cv_ok, cv_why] = rabbit_mesh3d_stage.cv_wanted(snap, res2d);
                cv_out = [];
                if cv_ok
                    k_cv = rabbit_mesh3d_stage.hash({k_act, rk.cv, snap.cv, geo.binning, 'spread mask'});
                    [hit, cv_out] = part_get('cv', k_cv);
                    if ~hit
                        cv_out = rabbit_mesh3d_stage.make_cv(act_out.act, snap.cv, ...
                            rabbit_mesh3d_stage.cv_geometry(G, op, geo.view_of_row), px, geo.binning, ...
                            rabbit_mesh3d_stage.field(act_out.zrec, 'new_zero_ms', 0));
                        part_put('cv', k_cv, cv_out);
                    end
                    man.activation_spread = cv_out.spread;
                    man.cv = struct('made', true, 'line', cv_out.line, 'label', rabbit_mesh3d_stage.LABEL_CV, ...
                        'rec', rabbit_mesh3d_stage.cv_rec_lean(cv_out.rec));
                else
                    rec.cache.cv = ['not made: ' cv_why];
                    man.cv = struct('made', false, 'why', ['3D CV not made: ' cv_why]);
                end
                rec.timing.cv_s = toc(t_cv);

                %% 3D video (Map and video only; cached)
                vid = [];
                if logical(rabbit_mesh3d_stage.field(ctx, 'make_video', false))
                    vnorm = rabbit_mesh3d_stage.field(snap, 'video_normalisation', 3);
                    vnote = '';
                    if isequal(vnorm, 7)                   % the app's 7 = reference (6 = time average)
                        vnorm = 3;
                        vnote = 'The 2D video used reference normalisation; the 3D video uses local normalisation.';
                    end
                    % The video shows the activation map's series (its steps)
                    k_vid = rabbit_mesh3d_stage.hash({k_sa, rk.video, vnorm});
                    [hit, vid] = part_get('video', k_vid);
                    if ~hit
                        vid = struct('V', single(rabbit_mesh3d.normalise(act_ser.Xs, vnorm)), 'fps', act_ser.fps, ...
                            'normalisation', vnorm, 'note', vnote);
                        part_put('video', k_vid, vid);
                    end
                    man.video = struct('made', true, 'normalisation', vid.normalisation, 'note', vid.note);
                else
                    rec.cache.video = 'not needed: Map only';
                    man.video = struct('made', false, 'why', 'Map only: no 3D video file (the face series are kept).');
                end

                %% Align products and the checks
                tick(0.94, 'back-projecting onto the 2D canvas');
                align = rabbit_mesh3d_stage.align_products(oper, geo, res2d, act_out, apd_out, snap);
                rec.checks = rabbit_mesh3d_stage.cross_checks(r, ctx.proj_dir, G, act_out, apd_out, cv_out);
                man.checks = rec.checks;
                man.display_limits = rabbit_mesh3d_stage.display_limits(ctx, snap, G, act_out, apd_out, cv_out);
                man.beats = beats;
                man.steps = rabbit_mesh3d_stage.steps_table(act_step.steps, moved, px, geo.binning, act_ser, act_out);
                rec.steps_text = strjoin(man.steps, newline);
                man.not_in_3d = rabbit_mesh3d_stage.not_in_3d(steps);
                man.edge_rim_note = rabbit_mesh3d_stage.EDGE_RIM_NOTE;

                %% Files
                tick(0.96, 'writing the files');
                man.status = 'made';
                man.why = '';
                rec.timing.total_s = toc(t_all);
                data = struct('r', r, 'op', op, 'op0', op0, 'd', oper, 'sa', act_ser, 'sp', apd_ser, ...
                    'apd_same', isempty(apd_ser) || strcmp(k_sp, k_sa), 'da', act_out, 'dd', apd_out, 'dc', cv_out, 'vid', vid, ...
                    'al', align, 'geo', geo, 'undecided', proj.undecided, 'loo_mode', proj.loo.mode_used, ...
                    'view_spread', rabbit_mesh3d_stage.field(proj, 'view_spread', []));
                [res, wfail] = rabbit_mesh3d_stage.write_set(ctx, snap, man, rec, data, warns);
                if ~isempty(wfail), error('analyse_om:Mesh3d:Write', '%s', wfail); end
                tick(1, 'done');
            end

            function s = make_series(st, last)
                %% Averaged series of one map: the pre-average series once, then that map's filters
                if isempty(pre)
                    xbuf = X;                % pre covers every map, so the raw series goes after its steps
                    X = [];
                    pre = chain_pre();
                end
                [Xs, lg] = rabbit_mesh3d.on_average(pre.Xa, st, last, G, px);
                s = struct('Xs', single(Xs), 't', pre.t, 'fps', pre.fps, 'roi_pre', {pre.roi_pre}, ...
                    'fps_pre', pre.fps_pre, 'log', {rabbit_mesh3d_stage.log_lines([pre.log(:); lg(:)])});
            end

            function c = chain_pre(Xin)
                %% The recorded steps up to the averaged beat, and the ROI signals before averaging
                % Called with no input it takes the series in xbuf (set by
                % make_series or chain) and frees it after the steps
                cctx = struct('progress', @(f, m) tick(frac_now, m), 'clip_at_source', false);
                if nargin < 1
                    [Xp, lg] = rabbit_mesh3d.pre_average(xbuf, steps_pre, G, px, cctx);
                    xbuf = [];
                else
                    [Xp, lg] = rabbit_mesh3d.pre_average(Xin, steps_pre, G, px, cctx);
                end
                check_cancel();
                roi_pre = cell(1, numel(oper.fp_roi));
                for kk = 1:numel(oper.fp_roi)
                    roi_pre{kk} = single(rabbit_mesh3d.footprint_signal(oper.fp_roi{kk}, Xp));
                end
                fb = beats.fps_before;
                [Xa, t] = rabbit_mesh3d.average_beats(Xp, beats, fb);
                c = struct('Xa', Xa, 't', t, 'fps', 1 / (t(2) - t(1)), 'roi_pre', {roi_pre}, ...
                    'fps_pre', fb, 'log', {lg});
            end

            function out = chain(Xin, seed_sig, offset)
                %% Raw face series -> activation with the activation map's own steps (the 3D leave-one-out's chain)
                % seed_sig [] = the seed's footprint on this series. offset
                % [] = the map's zero on this series, else the blend's zero
                % (map value - raw time), so a View whose faces miss the
                % seed is zeroed as the blend is (mid-point, fallbacks)
                % Xin {Yf, faces, n_faces}: one View's series, made full here
                % and freed after the steps
                if iscell(Xin)
                    xbuf = rabbit_mesh3d_stage.embed(Xin{:});
                    Xin = []; %#ok<NASGU>
                    c = chain_pre();
                else
                    c = chain_pre(Xin);
                end
                Xs = rabbit_mesh3d.on_average(c.Xa, act_step.steps, act_step.last, G, px);
                V = rabbit_mesh3d.normalise(Xs, 3);
                if isempty(seed_sig)
                    seed_sig = rabbit_mesh3d.footprint_signal(oper.fp_seed_act, V);
                end
                [raw, info] = rabbit_mesh3d_stage.activation_of(V, seed_sig, act_step, c.fps);
                if isempty(offset) || ~isfinite(offset)
                    a = rabbit_mesh3d.zero(raw, info, act_step.zero, oper.fp_seed_act);
                    dz = a(:) - raw(:);
                    offset = median(dz(isfinite(dz)));
                    if isempty(offset), offset = NaN; end
                else
                    a = raw + offset;
                end
                out = struct('act', a, 'seed_sig', seed_sig, 'offset', offset, 'pre', c);
            end

            function go = tick(frac, msg)
                %% Progress in the run's display; false from it = cancel
                go = true;
                if cancelled, go = false; return; end
                frac_now = frac;
                if isempty(prog), return; end
                el = toc(t_all);
                left = '';
                if frac > 0.05 && frac < 1
                    left = [', ' rabbit_mesh3d_stage.time_left(el * (1 - frac) / frac)];
                end
                try
                    go = logical(prog(min(1, max(0, frac)), ['3D: ' char(msg) left]));
                catch
                    go = true;
                end
                if ~go
                    cancelled = true;
                    error('analyse_om:Mesh3d:Cancelled', 'cancelled');
                end
            end

            % Cancel, skip and the cache parts
            function check_cancel()
                if cancelled, error('analyse_om:Mesh3d:Cancelled', 'cancelled'); end
            end

            function skip(why)
                error('analyse_om:Mesh3d:Skip', '%s', why);
            end

            function [hit, data] = part_get(part, key)
                t0 = tic;
                [hit, data] = rabbit_mesh3d_stage.cache_get(rabbit_mesh3d_stage.cache_dir(ctx.run_dir), part, key);
                if hit
                    rec.cache.(part) = 'hit';
                    rec.timing.([part '_load_s']) = toc(t0);
                else
                    rec.cache.(part) = 'made';
                end
                rec.keys.(part) = key;
            end

            function part_put(part, key, data)
                check_cancel();
                try
                    rabbit_mesh3d_stage.cache_put(rabbit_mesh3d_stage.cache_dir(ctx.run_dir), part, key, data);
                catch perr
                    warns{end + 1} = sprintf('3D: the cache of %s was not saved (%s).', part, perr.message);
                end
            end
        end

        %% Parts: operator, projection, maps, CV, Align

        function d = make_operator(r, op_old, geo, src, idx, src_hw, keep_px, roi_px, seed_act, seed_apd, prog)
            %% op0 (the run's own settings, no leave-one-out, the keep-area mask), geometry, pixel sizes, footprints, F0
            % views: the keep-area mask in the operator frame (all of each
            % View without one). Only the mask matters, not the values
            K = false(src_hw);
            if any(cellfun(@numel, keep_px))
                K(vertcat(keep_px{:})) = true;
            else
                K(:) = true;
            end
            Kv = rabbit_mesh3d.source_split_flip(double(K), geo);
            views = cell(1, numel(Kv));
            for v = 1:numel(Kv)
                views{v} = double(Kv{v});
                views{v}(~(Kv{v} > 0.5)) = NaN;
            end
            if ~isequal(cellfun(@numel, views), op_old.npix)
                error('analyse_om:Mesh3d:Frame', ['The source frames do not split into the projection''s Views ' ...
                    '(%s pixels against %s).'], mat2str(cellfun(@numel, views)), mat2str(op_old.npix));
            end
            % The run's resolved settings; only these change
            o = op_old.params;
            o.WeightRule = rabbit_multiview_projection.weight_rule(op_old.params); % an operator saved before the feathered rule keeps RHYTHM's
            o.LeaveOneOut = false;
            o.TissueMasks = {};
            o.PixelWeights = {};
            if logical(o.SnrWeight)
                ff = @(t) rabbit_mesh3d.source_split_flip(rabbit_mesh3d_stage.frame_at(src, idx(t)), geo);
                o.PixelWeights = rabbit_multiview_projection.snr_weights(ff, numel(idx), numel(views));
            end
            prog(0.1, 'building the 3D operator');
            op0 = rabbit_multiview_projection.build(views, op_old.cams, r.mesh_pts_mm, r.cells, r.centroids, ...
                r.norms, o);
            op0.cams = op_old.cams;
            G = rabbit_mesh3d.geometry(r.mesh_pts_mm, r.cells, op0.assigned);
            px = rabbit_mesh3d.pixel_sizes(op0, G);
            prog(0.4, 'footprints of the ROIs and the seed');
            d = struct('op0', op0, 'G', G, 'px', px);
            d.fp_roi = cell(1, numel(roi_px));
            for k = 1:numel(roi_px)
                d.fp_roi{k} = rabbit_mesh3d.footprint(op0, G, roi_px{k}, geo);
            end
            d.fp_seed_act = rabbit_mesh3d.footprint(op0, G, seed_act, geo);
            d.fp_seed_apd = d.fp_seed_act;
            if any(cellfun(@numel, seed_apd)) && ~isequal(seed_apd, seed_act)
                d.fp_seed_apd = rabbit_mesh3d.footprint(op0, G, seed_apd, geo);
            end
            prog(0.6, 'baseline F0 of each pixel');
            d.F0 = rabbit_mesh3d.pixel_baseline(src, idx, geo);
            d.Mb0 = rabbit_mesh3d.blend_matrix(op0, d.F0, geo);
            % The back-projection of each ROI row (Align, the AP tab)
            prog(0.9, 'back-projection');
            d.B = cell(1, numel(views));
            for v = 1:numel(views)
                d.B{v} = rabbit_mesh3d.backprojection(op0, G, v);
            end
        end

        function [dp, pre] = make_projection(op0, op_old, d, G, px, geo, src, idx, outlier, chain, tick)
            %% The raw frames blended with op0, the 3D leave-one-out, and the final blend
            pre = [];
            tick(0.08, 'projecting raw frames');
            X0 = rabbit_mesh3d.project_raw(d.Mb0, src, idx, geo, @(f, m) tick(0.08 + 0.32 * f, m));
            tick(0.40, 'projecting raw frames');
            vrow = geo.view_of_row;
            loo = struct('mode', rabbit_mesh3d_stage.LOO_MODE, 'mode_used', rabbit_mesh3d_stage.LOO_MODE, ...
                'reason', '', 'views', {arrayfun(@(k) sprintf('View%d', k), vrow, 'UniformOutput', false)}, ...
                'rec', []);
            use = op0.used;
            undecided = false(size(use, 1), 1);
            spread = [];
            multi = sum(op0.used, 2) >= 2;
            c0 = [];
            if ~any(multi)
                loo.reason = 'no face is seen by two Views: nothing to decide';
            else
                try
                    tick(0.42, 'leave-one-out: each View''s own 3D activation');
                    c0 = chain(X0, [], []);
                    n_faces = size(X0, 1);
                    % Each View with the blend's seed signal and zero (the
                    % same offset), so all share one time origin
                    chain_fn = @(Y, faces, v) rabbit_mesh3d_stage.pick_rows( ...
                        chain({Y, faces, n_faces}, c0.seed_sig, c0.offset), faces);
                    names = arrayfun(@(k) sprintf('View%d', k), vrow, 'UniformOutput', false);
                    lo = struct('DisagreeMs', op0.params.DisagreeMs, 'OutlierFilter', outlier.OutlierFilter, ...
                        'OutlierMs', outlier.OutlierMs, 'OutlierSide', outlier.OutlierSide, ...
                        'Window', outlier.Window, 'DilateMm', geo.loo_dilate_mm, 'ViewNames', {names});
                    A3 = rabbit_mesh3d_loo.view_activations(op0, d.F0, src, idx, geo, G, chain_fn, ...
                        @(f, m) tick(0.44 + 0.16 * f, m), lo);
                    [use, lrec] = rabbit_mesh3d_loo.decide(op0, A3, c0.act, G, px, lo);
                    loo.rec = rabbit_mesh3d_stage.plain(rmfield(lrec, intersect(fieldnames(lrec), ...
                        {'dropped', 'reason', 'dropped_view', 'undecided', 'why_undecided', 'consensus_r_mm'})));
                    loo.rec.window_ms = outlier.window_2d;          % as recorded (the 3D lower bound: window_rule)
                    loo.rec.window_source = outlier.window_source;
                    loo.rec.window_rule = outlier.window_rule;
                    undecided = logical(lrec.undecided(:));
                    % Between-View spread of the Views kept (confidence class 4)
                    A3(~(use & op0.used)) = NaN;
                    spread = max(A3, [], 2) - min(A3, [], 2);
                    spread(sum(isfinite(A3), 2) < 2) = 0;
                    spread(~op0.assigned) = NaN;
                    clear A3 lrec
                catch err
                    if any(strcmp(err.identifier, {'analyse_om:Mesh3d:Cancelled', 'rabbit_mesh3d:cancelled'}))
                        rethrow(err);
                    end
                    loo.mode_used = '2d';
                    loo.reason = ['the 3D decision could not be made (' err.message '); the 2D decision is used'];
                    use = op_old.used;
                    spread = [];
                    undecided(:) = false;
                end
            end
            use = use & op0.used;                     % never a View op0 does not use
            chg = any(use ~= op0.used, 2);
            op = op0;
            if any(chg)
                % Only the changed faces are projected again, into X0 in
                % place (no second faces x T copy; op0's chain freed first)
                c0 = []; %#ok<NASGU> frees the chain before the re-blend
                op = rabbit_multiview_projection.blend(op0, use);
                op.cams = op0.cams;
                Mb = rabbit_mesh3d_stage.rows_sub(rabbit_mesh3d.blend_matrix(op, d.F0, geo), chg);
                X0(chg, :) = rabbit_mesh3d.project_raw(Mb, src, idx, geo, @(f, m) tick(0.60 + 0.02 * f, m));
                clear Mb
            elseif ~isempty(c0)
                pre = c0.pre;                         % the blend is op0's: its chain is reused
            end
            tick(0.62, 'leave-one-out decided');
            loo = rabbit_mesh3d_stage.loo_record(loo, op0, op_old, use, undecided, vrow);
            dp = struct('X', X0, 'op', op, 'use', use, 'loo', loo, 'undecided', undecided, ...
                'view_spread', spread);
        end

        function da = make_activation(sa, act_step, mode_n, fp_seed, G, px, b)
            %% 3D activation with the map's own method, its zero and its mode filter (as a disc median)
            V = rabbit_mesh3d.normalise(sa.Xs, 3);
            seed_sig = rabbit_mesh3d.footprint_signal(fp_seed, V);
            pa = act_step.params;
            [act, info] = rabbit_mesh3d_stage.activation_of(V, seed_sig, act_step, sa.fps);
            [act, zrec] = rabbit_mesh3d.zero(act, info, act_step.zero, fp_seed);
            zrec = rabbit_mesh3d_stage.zero_from_2d(zrec, info, act_step);
            mode_note = '';
            if ~isempty(mode_n)
                act = rabbit_mesh3d.disc_median(G, act, mode_n * b * px.pp / sqrt(pi));
                mode_note = sprintf('mode filter %d x %d -> disc median (substituted: mode -> median)', mode_n, mode_n);
            end
            da = struct('act', act(:), 'info', info, 'zrec', zrec, 'seed_sig', single(seed_sig), ...
                'zero_offset_ms', rabbit_mesh3d_stage.field(zrec, 'zero_offset_ms', 0), 'mode_note', mode_note, ...
                'method', info.method, 'method_2d', char(rabbit_mesh3d_stage.field(pa, 'method', '')));
        end

        function dd = make_apd(sp, apd_step, mode_n, fp_seed, G, px, b)
            %% 3D APD<p> with the APD map's own activation, percent and RMP method
            V = rabbit_mesh3d.normalise(sp.Xs, 3);
            seed_sig = rabbit_mesh3d.footprint_signal(fp_seed, V);
            pa = apd_step.params;
            [act, info] = rabbit_mesh3d_stage.activation_of(V, seed_sig, apd_step, sp.fps);
            [~, zrec] = rabbit_mesh3d.zero(act, info, apd_step.zero, fp_seed);
            zrec = rabbit_mesh3d_stage.zero_from_2d(zrec, info, apd_step);
            info_apd = info;
            if zrec.from_2d
                % APD origin = map value + the 2D offset. act_app + shift
                % = map value + own offset on every face, so the origin
                % moves by (2D - own). The 3D start index still sets the
                % rest and repolarisation search
                info_apd.act_app = info.act_app + (zrec.zero_offset_ms - zrec.zero_offset_own_ms);
            end
            apd = rabbit_mesh3d.apd(V, info_apd, rabbit_mesh3d_stage.field(pa, 'apd_percent', 80), ...
                rabbit_mesh3d_stage.rmp_of(pa), sp.fps);
            mode_note = '';
            if ~isempty(mode_n)
                apd = rabbit_mesh3d.disc_median(G, apd, mode_n * b * px.pp / sqrt(pi));
                mode_note = sprintf('mode filter %d x %d -> disc median (substituted: mode -> median)', mode_n, mode_n);
            end
            dd = struct('apd', apd(:), 'info', info, 'zrec', zrec, 'seed_sig', single(seed_sig), ...
                'apd_percent', rabbit_mesh3d_stage.field(pa, 'apd_percent', 80), ...
                'rmp_method', rabbit_mesh3d_stage.rmp_of(pa), ...
                'zero_offset_ms', rabbit_mesh3d_stage.field(zrec, 'zero_offset_ms', 0), 'mode_note', mode_note);
        end

        function G = cv_geometry(G, op, vrow)
            %% G with face_view (View number of the face's largest weight in the final blend, 0 without) and rim
            % (the faces within RIM_MM of the open edge), for the per-View
            % near-simultaneous record and the outliers' counts by zone
            [wmax, kmax] = max(op.weights, [], 2);
            fv = zeros(size(op.weights, 1), 1);
            ok = op.assigned(:) & wmax(:) > 0;
            fv(ok) = vrow(kmax(ok));
            G.face_view = fv;
            % Every View that sees a face and the cos of its viewing angle
            % (by View number), for the per-View near-simultaneous record
            n_faces = size(op.weights, 1);
            G.view_cover = false(n_faces, 4);
            G.view_cos = zeros(n_faces, 4);
            for k = 1:size(op.weights, 2)
                v = vrow(k);
                if v < 1 || v > 4, continue; end
                c = logical(op.candidate(:, k));
                cs = cosd(op.theta(:, k));
                cs(~c | ~isfinite(cs)) = 0;
                G.view_cover(:, v) = G.view_cover(:, v) | c;
                G.view_cos(:, v) = max(G.view_cos(:, v), cs);
            end
            G.rim = false(size(fv));
            if ~isempty(rabbit_mesh3d_stage.field(G, 'dist_open_edge', []))
                G.rim = G.dist_open_edge(:) <= rabbit_mesh3d_stage.RIM_MM;
            end
        end

        function dc = make_cv(act, cv, G, px, b, new_zero_ms)
            %% CV on the surface with the 2D CV map's settings, its activation cut, outliers and the apparent-speed flag
            % The cuts (sub-zero after a New zero, above activation_cut_ms)
            % and the median3 are rabbit_mesh3d_cv's own (prepare, smooth
            % inside bayly). new_zero_ms: the activation map's zero record
            cs = cv;
            if ~isfield(cs, 'binning') || isempty(cs.binning), cs.binning = b; end
            if nargin >= 6, cs.new_zero_ms = new_zero_ms; end
            s = rabbit_mesh3d_cv.settings_of(cs);
            cut = s.activation_cut_ms;
            a = act(:);
            if contains(lower(s.method), 'nearest')
                [speed, dirn, crec] = rabbit_mesh3d_cv.nearest(G, a, cs, px);
            else
                [speed, dirn, crec] = rabbit_mesh3d_cv.bayly(G, a, cs, px);
            end
            [speed, dirn, line, orec] = rabbit_mesh3d_cv.remove_outliers(speed, dirn, G, cs, px);
            line = strtrim([char(line) ' ' rabbit_mesh3d_cv.cut_line(crec)]);
            % Near-simultaneous flag on the speed's own inputs (the fit's
            % times and disc, the speed after outlier removal). flag_spread
            % is the spread test alone (no fitted-speed part): the faces
            % that activate nearly at once, left out of the auto colour range
            [flag, spread, flag_spread] = rabbit_mesh3d_cv.simultaneous(G, a, dirn, cs, px, speed);
            % The per-face outlier mask goes to cv_direction_3d.mat, not
            % into the manifest's record (one logical per face)
            removed = false(numel(speed), 1);
            if isfield(orec, 'removed') && numel(orec.removed) == numel(speed), removed = logical(orec.removed(:)); end
            dc = struct('speed', speed(:), 'direction', dirn, 'near_simultaneous', logical(flag(:)), ...
                'near_simultaneous_spread', logical(flag_spread(:)), ...
                'outlier_removed', removed, 'spread', rabbit_mesh3d_stage.plain(spread), 'line', char(line), ...
                'rec', rabbit_mesh3d_stage.cv_rec_lean(struct('fit', crec, 'outliers', orec)), 'cut_ms', cut);
        end

        function al = align_products(d, geo, res2d, da, dd, snap)
            %% Per ROI row: the canvas index of each operator-frame pixel and B; the 3D maps on the app's canvas
            nrow = numel(d.B);
            Ci = rabbit_mesh3d_stage.canvas_index_views(geo, geo.canvas_hw);
            rows = struct('row', {}, 'view', {}, 'view_name', {}, 'canvas_idx', {}, 'size', {}, 'B', {});
            for v = 1:nrow
                rows(v).row = v;
                rows(v).view = geo.view_of_row(v);
                rows(v).view_name = sprintf('View%d', geo.view_of_row(v));
                rows(v).canvas_idx = uint32(Ci{v});
                rows(v).size = size(Ci{v});
                rows(v).B = d.B{v}.B;
            end
            b = geo.binning;
            hwb = rabbit_mesh3d_stage.field(res2d, 'canvas_hw', ceil(geo.canvas_hw / b));
            al = struct('rows', rows, 'canvas_hw', geo.canvas_hw, 'canvas_hw_binned', hwb, 'binning', b);
            al.act_canvas_3d = rabbit_mesh3d_stage.to_canvas(da.act, rows, geo.canvas_hw, b, hwb);
            al.apd_canvas_3d = [];
            if ~isempty(dd)
                al.apd_canvas_3d = rabbit_mesh3d_stage.to_canvas(dd.apd, rows, geo.canvas_hw, b, hwb);
            end
            % Image-plane speed of the 3D activation: the app's own 2D CV
            % with the recorded settings, on the back-projected canvas
            al.cv_image_plane_3d = [];
            al.cv_image_plane_note = '';
            [ok, why] = rabbit_mesh3d_stage.cv_wanted(snap, res2d);
            if ok
                try
                    al.cv_image_plane_3d = rabbit_mesh3d_stage.cv_image_plane(al.act_canvas_3d, rows, geo, hwb, ...
                        snap.cv, rabbit_mesh3d_stage.field(da.zrec, 'new_zero_ms', 0));
                catch err
                    al.cv_image_plane_note = ['not made: ' err.message];
                end
            else
                al.cv_image_plane_note = ['not made: ' why];
            end
        end

        function img = to_canvas(val, rows, canvas_hw, b, hwb)
            %% Face values on the app's binned canvas: back-projected per View, NaN-mean over each b x b block
            C = nan(canvas_hw);
            val = double(val(:));
            fin = isfinite(val);
            val(~fin) = 0;
            for v = 1:numel(rows)
                num = rows(v).B * val;
                den = rows(v).B * double(fin);
                p = full(num) ./ full(den);
                p(~(full(den) > 0)) = NaN;
                ci = double(rows(v).canvas_idx(:));
                ok = ci >= 1 & isfinite(p(:));
                C(ci(ok)) = p(ok);
            end
            img = rabbit_mesh3d_stage.block_mean(C, b, hwb);
        end

        function out = block_mean(C, b, hwb)
            %% NaN-mean of each b x b block (binned pixel (i, j) covers rows (i-1)b+1..ib), as unbin_canvas reads it
            if b == 1
                out = C;
                return;
            end
            P = nan(hwb(1) * b, hwb(2) * b);
            h = min(size(C, 1), size(P, 1));
            w = min(size(C, 2), size(P, 2));
            P(1:h, 1:w) = C(1:h, 1:w);
            P = reshape(P, b, hwb(1), b, hwb(2));
            fin = isfinite(P);
            P(~fin) = 0;
            out = reshape(sum(sum(P, 1), 3), hwb) ./ reshape(sum(sum(fin, 1), 3), hwb);   % 0/0 = NaN
        end

        function cvi = cv_image_plane(act_canvas, rows, geo, hwb, cv, new_zero_ms)
            %% The app's CV button on a canvas map: cuts, median3, Bayly or nearest, outlier removal (speed layer)
            % Sub-zero times are cut only after a New zero (new_zero_ms > 0),
            % as in rabbit_mesh3d_cv. The 2D map has none before one
            s = cv.CV_settings;
            b = geo.binning;
            Vm = zeros(geo.canvas_hw);
            for v = 1:numel(rows)
                ci = double(rows(v).canvas_idx(:));
                Vm(ci(ci >= 1)) = rows(v).view;
            end
            Vb = Vm(1:b:end, 1:b:end);
            Vb = Vb(1:hwb(1), 1:hwb(2));
            um = rabbit_mesh3d_stage.field(s, 'pixel_um_views', []);
            if numel(um) < 4, error('analyse_om:Mesh3d:CvSizes', 'the CV settings hold no pixel sizes'); end
            S = nan(hwb);
            for k = 1:4
                S(Vb == k) = um(k);
            end
            a = act_canvas;
            if nargin >= 6 && isfinite(new_zero_ms) && new_zero_ms > 0, a(a < 0) = NaN; end
            cut = rabbit_mesh3d_stage.field(s, 'activation_cut_ms', Inf);
            if isempty(cut), cut = Inf; end
            a(a > cut) = NaN;
            test = lower(char(rabbit_mesh3d_stage.field(s, 'outlier_test', 'none')));
            outl = ~strcmp(test, 'none');
            if contains(lower(char(rabbit_mesh3d_stage.field(s, 'method', 'Bayly Method'))), 'nearest')
                c = rabbit_cv_map.nearest(a, S, Vb, NaN);
            else
                if logical(rabbit_mesh3d_stage.field(s, 'smooth_activation', false))
                    a = rabbit_cv_map.median3(a, Vb);
                end
                c = rabbit_cv_map.bayly(a, S, Vb, s.distance_max_mm, s.time_max_ms, outl);
            end
            if outl
                dxy = rabbit_mesh3d_stage.field(cv, 'outlier_window_px', []);
                if isempty(dxy)
                    dxy = rabbit_cv_map.outlier_window(S, Vb, rabbit_mesh3d_stage.field(s, 'distance_max_mm', 1));
                end
                if contains(test, 'mad')
                    c = rabbit_cv_map.remove_local_outliers_mad(c, dxy, Vb);
                else
                    c = rabbit_cv_map.remove_local_outliers(c, dxy, Vb);
                end
            end
            cvi = c(:, :, 3);
        end

        %% Files

        function [res, fail] = write_set(ctx, snap, man, rec, data, warns)
            %% Write the set in a temporary folder (manifest last), then swap it in for proj_dir/mesh3d
            fail = '';
            res = struct('folder', '', 'files', {{}}, 'manifest_path', '');
            proj = rabbit_mesh3d_stage.field(ctx, 'proj_dir', '');
            if isempty(proj), fail = '3D: no projection folder.'; return; end
            if ~isfolder(proj), mkdir(proj); end
            final = fullfile(proj, rabbit_mesh3d_stage.FOLDER);
            tmp = fullfile(proj, sprintf('%s.tmp_%s', rabbit_mesh3d_stage.FOLDER, datestr(now, 'yyyymmddTHHMMSSFFF')));
            mkdir(tmp);
            files = {};
            try
                man.schema = rabbit_mesh3d_stage.SCHEMA;
                man.made = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
                man.engine_version = rabbit_mesh3d_stage.field(ctx, 'engine_version', rabbit_mesh3d_stage.ENGINE_VERSION);
                man.engine_shas = rabbit_mesh3d_stage.engine_shas();
                man.loo_mode = rabbit_mesh3d_stage.LOO_MODE;
                man.labels = struct('set', rabbit_mesh3d_stage.LABEL_SET, 'header', rabbit_mesh3d_stage.LABEL_HEADER, ...
                    'cv', rabbit_mesh3d_stage.LABEL_CV, 'cv_apparent', rabbit_mesh3d_stage.LABEL_CV_APPARENT);
                man.projection_id = '';
                rm = fullfile(proj, 'reprojection_manifest.json');
                if isfile(rm), man.projection_id = rabbit_mesh3d_stage.file_sha(rm); end
                man.recipe_sha = '';
                man.keys = struct();
                if isstruct(snap) && ~isempty(snap)
                    try
                        man.recipe_sha = rabbit_om_recipe.write(tmp, snap);
                        files = [files, {'om_recipe.json', 'om_recipe_masks.mat'}];
                    catch err
                        warns{end + 1} = ['3D: the recipe was not written (' err.message ').'];
                    end
                    man.keys = rabbit_mesh3d_stage.recipe_keys(snap);
                    try
                        man.source_header = snap.source.header;
                    catch
                    end
                end
                r2 = rabbit_mesh3d_stage.field(ctx, 'results_2d', []);
                if isstruct(r2) && ~isempty(r2)
                    save(fullfile(tmp, 'om2d.mat'), '-struct', 'r2', '-v7.3');
                    files{end + 1} = 'om2d.mat';
                end
                if strcmp(man.status, 'made')
                    files = [files, rabbit_mesh3d_stage.write_data(tmp, data, ctx)];
                end
                man.timing = rec.timing;
                man.cache = rec.cache;
                man.cache_keys = rec.keys;
                man.warnings = warns;
                man.files = [files, {'mesh3d_manifest.json'}];
                rabbit_mesh3d_stage.write_json(fullfile(tmp, 'mesh3d_manifest.json'), man);
                % Swap: the old set aside, the new one in, the old one gone
                old = '';
                if isfolder(final)
                    old = [final '.old_' datestr(now, 'yyyymmddTHHMMSSFFF')];
                    [ok, msg] = movefile(final, old);
                    if ~ok, error('analyse_om:Mesh3d:Write', 'The old 3D set could not be moved aside (%s).', msg); end
                end
                [ok, msg] = movefile(tmp, final);
                if ~ok
                    if ~isempty(old), movefile(old, final); end
                    error('analyse_om:Mesh3d:Write', 'The 3D set could not be put in place (%s).', msg);
                end
                if ~isempty(old), rmdir(old, 's'); end
            catch err
                if isfolder(tmp), rmdir(tmp, 's'); end
                fail = ['3D files not written: ' err.message];
                return;
            end
            res.folder = final;
            res.files = cellfun(@(f) fullfile(final, f), man.files, 'UniformOutput', false);
            res.manifest_path = fullfile(final, 'mesh3d_manifest.json');
        end

        function files = write_data(folder, D, ctx)
            %% The data files of a made set
            r = D.r;
            mesh = r.mesh;
            n_faces = size(r.cells, 1);
            has = D.op.assigned(:) & isfinite(D.da.act(:));
            files = {};
            % Activation
            act = D.da.act(:);
            a0 = act;
            a0(~has) = 0;
            rabbit_rhythm_reproject.write_cdf(fullfile(folder, 'activation_3d.cdf'), a0, 'om-activation-3d');
            rabbit_rhythm_reproject.write_projected_ply(fullfile(folder, 'activation_3d.ply'), mesh, a0, has, 'activation');
            files = [files, {'activation_3d.cdf', 'activation_3d.ply'}];
            % APD
            if ~isempty(D.dd)
                v = D.dd.apd(:);
                m = D.op.assigned(:) & isfinite(v);
                v(~m) = 0;
                rabbit_rhythm_reproject.write_cdf(fullfile(folder, 'apd_3d.cdf'), v, 'om-apd-3d');
                rabbit_rhythm_reproject.write_projected_ply(fullfile(folder, 'apd_3d.ply'), mesh, v, m, 'apd');
                files = [files, {'apd_3d.cdf', 'apd_3d.ply'}];
            end
            % CV on the surface
            if ~isempty(D.dc)
                v = D.dc.speed(:);
                m = D.op.assigned(:) & isfinite(v) & v > 0;
                v(~m) = 0;
                rabbit_rhythm_reproject.write_cdf(fullfile(folder, 'cv_3d.cdf'), v, 'om-cv-speed-surface-3d');
                rabbit_rhythm_reproject.write_projected_ply(fullfile(folder, 'cv_3d.ply'), mesh, v, m, 'cv_speed_surface');
                direction = D.dc.direction;
                speed = D.dc.speed;
                near_simultaneous = D.dc.near_simultaneous;
                near_simultaneous_spread = logical(rabbit_mesh3d_stage.field(D.dc, 'near_simultaneous_spread', ...
                    false(n_faces, 1)));
                outlier_removed = logical(rabbit_mesh3d_stage.field(D.dc, 'outlier_removed', false(n_faces, 1)));
                note = sprintf('%s; %s', rabbit_mesh3d_stage.LABEL_CV, D.dc.line);
                save(fullfile(folder, 'cv_direction_3d.mat'), 'direction', 'speed', 'near_simultaneous', ...
                    'near_simultaneous_spread', 'outlier_removed', 'note');
                files = [files, {'cv_3d.cdf', 'cv_3d.ply', 'cv_direction_3d.mat'}];
            end
            % Confidence: View weights (ROI rows), drops as View numbers
            op = D.op;
            vrow = D.geo.view_of_row;
            % Class 4 (low confidence) also where the Views kept differ by
            % more than DisagreeMs in their own 3D activation, and on
            % every undecided face (both Views blended)
            sp = rabbit_mesh3d_stage.field(D, 'view_spread', []);
            lim = rabbit_mesh3d_stage.field(D.op0.params, 'DisagreeMs', rabbit_multiview_projection.DISAGREE_MS);
            if numel(sp) ~= n_faces, sp = []; end
            face_class = rabbit_multiview_projection.classes(op, sp, lim);
            face_class(op.assigned(:) & logical(D.undecided(:))) = 4;
            face_views = uint8(op.used & op.assigned);
            view_weights = single(op.weights);
            theta_deg = single(op.theta);
            drop = D.op0.used & ~op.used;
            dropped_view = zeros(n_faces, 1, 'uint8');
            [f, c] = find(drop);
            dropped_view(f) = uint8(vrow(c));
            n_dropped = uint8(sum(drop, 2));
            undecided = logical(D.undecided(:));
            loo_mode = D.loo_mode;
            row_views = arrayfun(@(k) sprintf('View%d', k), vrow, 'UniformOutput', false);
            save(fullfile(folder, 'confidence_3d.mat'), 'face_class', 'face_views', 'view_weights', 'theta_deg', ...
                'dropped_view', 'n_dropped', 'undecided', 'loo_mode', 'row_views');
            files{end + 1} = 'confidence_3d.mat';
            % Averaged face series (AP tab)
            V_act = single(rabbit_mesh3d.normalise(D.sa.Xs, 3));
            apd_uses_act_series = D.apd_same;
            V_apd = single([]);
            if ~apd_uses_act_series, V_apd = single(rabbit_mesh3d.normalise(D.sp.Xs, 3)); end
            time_s = D.sa.t;
            fps = D.sa.fps;
            zero_offset_ms = D.da.zero_offset_ms;
            zero_offset_apd_ms = NaN;
            if ~isempty(D.dd), zero_offset_apd_ms = D.dd.zero_offset_ms; end
            has_data = has;
            save(fullfile(folder, 'series_3d.mat'), 'V_act', 'V_apd', 'apd_uses_act_series', 'time_s', 'fps', ...
                'zero_offset_ms', 'zero_offset_apd_ms', 'has_data', '-v7.3');
            files{end + 1} = 'series_3d.mat';
            % The 3D video
            if ~isempty(D.vid)
                s = D.vid.V;
                rabbit_rhythm_reproject.write_video_mat(fullfile(folder, 'om_video_3d.mat'), mesh, s, has, D.vid.fps, ...
                    'weifr 3D processed');
                files{end + 1} = 'om_video_3d.mat';
            end
            % Signals: ROI footprints and signals, the seed, the map info
            roi = struct('face', {}, 'w', {}, 'averaged', {}, 'pre_average', {});
            for k = 1:numel(D.d.fp_roi)
                fp = D.d.fp_roi{k};
                roi(k).face = fp.face;
                roi(k).w = fp.w;
                roi(k).averaged = single(rabbit_mesh3d.footprint_signal(fp, D.sa.Xs));
                roi(k).pre_average = D.sa.roi_pre{k};
            end
            fps_pre = D.sa.fps_pre;
            time_pre_s = [];
            if ~isempty(roi), time_pre_s = (0:numel(roi(1).pre_average) - 1) / D.sa.fps_pre; end
            seed = struct('face', D.d.fp_seed_act.face, 'w', D.d.fp_seed_act.w, 'signal', D.da.seed_sig);
            seed_apd = struct('face', D.d.fp_seed_apd.face, 'w', D.d.fp_seed_apd.w, 'signal', []);
            if ~isempty(D.dd), seed_apd.signal = D.dd.seed_sig; end
            act_info = rabbit_mesh3d_stage.plain(D.da.info);
            act_zero = rabbit_mesh3d_stage.plain(D.da.zrec);
            apd_info = [];
            apd_percent = [];
            rmp_method = '';
            if ~isempty(D.dd)
                apd_info = rabbit_mesh3d_stage.plain(D.dd.info);
                apd_percent = D.dd.apd_percent;
                rmp_method = D.dd.rmp_method;
            end
            map_method = D.da.method;
            save(fullfile(folder, 'signals_3d.mat'), 'roi', 'fps_pre', 'time_pre_s', 'seed', 'seed_apd', ...
                'act_info', 'act_zero', 'apd_info', 'apd_percent', 'rmp_method', 'map_method', 'zero_offset_ms', ...
                'zero_offset_apd_ms', 'time_s', 'fps');
            files{end + 1} = 'signals_3d.mat';
            % Align
            al = D.al;
            save(fullfile(folder, 'align_3d.mat'), '-struct', 'al', '-v7.3');
            files{end + 1} = 'align_3d.mat';
            % The operator's cameras, exactly
            cams = op.cams;
            view_of_row = vrow;
            roi_rows = D.geo.roi_rows;
            view_scales = rabbit_mesh3d_stage.field(r, 'view_scales', []);
            unit_scale = rabbit_mesh3d_stage.field(r, 'unit_scale', []);
            mesh_file = rabbit_mesh3d_stage.field(ctx, 'mesh_file', '');
            save(fullfile(folder, 'cameras_3d.mat'), 'cams', 'view_of_row', 'roi_rows', 'view_scales', ...
                'unit_scale', 'mesh_file');
            files{end + 1} = 'cameras_3d.mat';
        end

        function write_json(path, s)
            fid = fopen(path, 'w', 'n', 'UTF-8');
            if fid < 0, error('analyse_om:Mesh3d:Write', 'Cannot write %s.', path); end
            c = onCleanup(@() fclose(fid));
            fprintf(fid, '%s', jsonencode(s, 'PrettyPrint', true));
        end

        %% Cache

        function d = cache_dir(run_dir)
            d = fullfile(run_dir, 'stages', 'reprojection3d', 'cache');
        end

        function [hit, data] = cache_get(folder, part, key)
            %% A part from the cache when its key matches; data [] otherwise
            hit = false;
            data = [];
            f = fullfile(folder, [part '.mat']);
            if ~isfile(f), return; end
            try
                k = load(f, 'key');
                if ~isfield(k, 'key') || ~strcmp(k.key, key), return; end
                s = load(f, 'data');
                data = s.data;
                hit = true;
            catch
                % An unreadable cache file is a miss
            end
        end

        function cache_put(folder, part, key, data)
            %% Save a part with its key (temporary file, then renamed: never half a part)
            if ~isfolder(folder), mkdir(folder); end
            f = fullfile(folder, [part '.mat']);
            t = fullfile(folder, [part '.tmp.mat']);
            made = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
            save(t, 'key', 'data', 'made', '-v7.3', '-nocompression');
            [ok, msg] = movefile(t, f, 'f');
            if ~ok, error('analyse_om:Mesh3d:Cache', '%s', msg); end
        end

        %% Recipe, frames and geometry

        function [ok, why] = recipe_check(snap)
            %% rabbit_om_recipe.check; a recipe that cannot be read is said plainly
            try
                [ok, why] = rabbit_om_recipe.check(snap);
            catch err
                ok = false;
                why = ['the recorded 2D steps could not be read (' err.message ').'];
            end
            if ok
                st = rabbit_mesh3d_stage.steps_of(snap);
                if nnz(strcmp({st.step}, 'average_beats')) ~= 1 || isempty(rabbit_mesh3d_stage.map_step(snap, 'activation'))
                    ok = false;
                    why = 'the recorded 2D steps have no single Average beats and activation map.';
                end
            end
        end

        function st = steps_of(snap, own)
            %% The recorded steps in the engine's form (on_average copied into params); own: a map's own steps
            st = struct('step', {}, 'params', {});
            if nargin < 2
                if ~isstruct(snap) || ~isfield(snap, 'steps') || isempty(snap.steps), return; end
                own = snap.steps;
            end
            if isempty(own) || ~isstruct(own), return; end
            st = own(:)';
            for k = 1:numel(st)
                if ~isstruct(st(k).params), st(k).params = struct(); end
                if isfield(st, 'on_average') && ~isempty(st(k).on_average)
                    st(k).params.on_average = logical(st(k).on_average);
                end
            end
        end

        function [s, why] = map_step(snap, which)
            %% A map as the chain needs it: params (its Generate map), steps, last on-average step, zero
            % [] when there is none. why: the APD map was made from other
            % steps before Average beats (3D APD not made)
            s = [];
            why = '';
            if ~isstruct(snap) || ~isfield(snap, 'maps') || ~isfield(snap.maps, which), return; end
            m = snap.maps.(which);
            if isempty(m) || ~isstruct(m) || ~isfield(m, 'step'), return; end
            if strcmp(which, 'apd') && ~logical(rabbit_mesh3d_stage.field(m, 'pre_average_same', true))
                why = char(rabbit_mesh3d_stage.field(m, 'why', 'the APD map was made from other steps.'));
                return;
            end
            p = m.step;
            st = rabbit_mesh3d_stage.steps_of(snap);
            if ~isempty(rabbit_mesh3d_stage.field(m, 'steps', [])), st = rabbit_mesh3d_stage.steps_of(snap, m.steps); end
            sd = rabbit_mesh3d_stage.seed_of(snap, which);
            a2 = rabbit_mesh3d_stage.field(sd, 'act2d_at_seed', rabbit_mesh3d_stage.field(p, 'act2d_at_seed', NaN));
            if isempty(a2), a2 = NaN; end
            z = struct('act2d_at_seed', double(a2), 'zero', rabbit_mesh3d_stage.field(m, 'zero', []), ...
                'new_zero_ms', double(rabbit_mesh3d_stage.field(m, 'new_zero_ms', 0)));
            s = struct('id', rabbit_mesh3d_stage.field(m, 'id', []), 'params', p, 'steps', st, ...
                'last', double(rabbit_mesh3d_stage.field(m, 'last_on_average', 0)), 'zero', z);
        end

        function s = seed_of(snap, which)
            %% The seed of a map (per-map seeds, or one seed for both)
            s = [];
            if ~isfield(snap, 'seed') || isempty(snap.seed), return; end
            if isfield(snap.seed, which)
                s = snap.seed.(which);
            elseif isfield(snap.seed, 'views')
                s = snap.seed;
            end
        end

        function n = mode_filter(snap, which)
            %% The map's mode filter size, [] when none was recorded
            n = [];
            try
                n = snap.maps.mode_filter.(which);
            catch
            end
        end

        function px = rows_px(snap, prefix, obj, nrow)
            %% Source pixels (linear indices into the source frame) of each ROI row
            % obj.views(j).row with the pixels in obj.views(j).src_idx (the
            % recipe's views_record) or in snap.masks.<prefix>_row_<row>
            px = repmat({zeros(0, 1)}, 1, nrow);
            if isempty(obj) || ~isstruct(obj) || ~isfield(obj, 'views'), return; end
            masks = struct();
            if isfield(snap, 'masks') && isstruct(snap.masks), masks = snap.masks; end
            for j = 1:numel(obj.views)
                w = obj.views(j);
                row = j;
                row = double(rabbit_mesh3d_stage.field(w, 'row', row));
                p = [];
                if isfield(w, 'src_idx'), p = w.src_idx; elseif isfield(w, 'src_px'), p = w.src_px; end
                name = sprintf('%s_row_%d', prefix, row);
                if isempty(p) && isfield(masks, name), p = masks.(name); end
                px{row} = [px{row}; double(p(:))];
            end
        end

        function [idx, steps, moved] = frames_plan(snap, steps)
            %% The frames to project (the recipe's start_idx: moved clips already applied) and the steps left
            idx = double(snap.frames.start_idx(:)');
            mv = false(1, numel(steps));
            for k = 1:numel(steps)
                mv(k) = strcmp(steps(k).step, 'clip') && ...
                    logical(rabbit_mesh3d_stage.field(steps(k).params, 'moved_to_source', false));
            end
            moved = nnz(mv);
            steps(mv) = [];
        end

        function b = beats_of(snap)
            %% The 2D beats in the engine's form: window L, starts of the kept beats, kept = 1..n
            % beat_averaging records starts_final = beat_locations(kept)
            % and window_length; the engine indexes starts_final by kept
            b = snap.beats;
            if ~isfield(b, 'L') || isempty(b.L), b.L = double(b.window_length); end
            st = double(b.starts_final(:)');
            kp = rabbit_mesh3d_stage.field(b, 'kept', []);
            if islogical(kp) && numel(kp) == numel(st)
                st = st(kp);
            elseif isnumeric(kp) && ~isempty(kp) && numel(kp) ~= numel(st) && all(kp <= numel(st))
                st = st(kp);                    % starts of every beat, kept as indices
            end
            b.starts_final = st;
            b.kept = 1:numel(st);
            if ~isfield(b, 'n_doublings') || isempty(b.n_doublings), b.n_doublings = 0; end
        end

        function [src, hw, note] = frame_source(ctx, snap, idx)
            %% The loaded frames (no copy), or a reader of the recording file; both checked against frame 1
            note = '';
            so = snap.source;
            sha = char(rabbit_mesh3d_stage.field(so, 'frame1_sha', ''));
            changed = 'The recording file has changed since the 2D steps were made.';
            src = rabbit_mesh3d_stage.field(ctx, 'raw', []);
            if ~isempty(src)
                if max(idx) > size(src, 3)
                    error('analyse_om:Mesh3d:Skip', ['the loaded frames (%d) do not reach the recorded steps'' ' ...
                        'frame %d.'], size(src, 3), max(idx));
                end
                if ~isempty(sha) && ~strcmpi(rabbit_cv_map.map_hash(src(:, :, 1)), sha)
                    error('analyse_om:Mesh3d:Skip', ['the loaded frames are not those the 2D steps were ' ...
                        'recorded on.']);
                end
                hw = [size(src, 1) size(src, 2)];
                return;
            end
            % rabbit_mesh3d.source_reader checks size and date. Frame 1 is
            % checked here with the recipe's own hash (rabbit_cv_map.map_hash)
            s2 = so;
            if isfield(s2, 'frame1_sha'), s2.frame1_sha = ''; end
            try
                src = rabbit_mesh3d.source_reader(s2);
            catch err
                switch err.identifier
                    case 'rabbit_mesh3d:SourceChanged'
                        error('analyse_om:Mesh3d:Skip', '%s', changed);
                    case {'rabbit_mesh3d:SourceMissing', 'rabbit_mesh3d:SourceType'}
                        error('analyse_om:Mesh3d:Skip', '%s (the frames are not loaded)', err.message);
                    otherwise
                        rethrow(err);
                end
            end
            f1 = src(1);
            if ~isempty(sha) && ~strcmpi(rabbit_cv_map.map_hash(f1), sha)
                error('analyse_om:Mesh3d:Skip', '%s', changed);
            end
            hw = [size(f1, 1) size(f1, 2)];
            note = 'frames read from the recording file (the workspace was loaded without them)';
        end

        function x = frame_at(src, i)
            if isa(src, 'function_handle')
                x = double(src(i));
            else
                x = double(src(:, :, i));
            end
        end

        function geo = geo_of(r, snap, src_hw)
            %% The frame layout the engine reads (see the header)
            g = snap.geometry;
            rows = cellstr(g.roi_rows);
            vrow = zeros(1, numel(rows));
            for k = 1:numel(rows)
                vrow(k) = rabbit_om_recipe.view_of_row(k, rows);
            end
            fl = rabbit_mesh3d_stage.field(r, 'flip_rows', false(1, numel(rows)));
            if isscalar(fl), fl = repmat(logical(fl), 1, numel(rows)); end
            vf = rabbit_mesh3d_stage.field(r, 'view_flips', repmat({'none'}, 1, numel(rows)));
            % The canvas order the recipe recorded, else the run's, else the legacy one
            co = rabbit_mesh3d_stage.field(g, 'canvas_order', rabbit_mesh3d_stage.field(r, 'canvas_order', []));
            geo = struct('bounds', double(r.bounds), 'rotation', double(r.rotation), 'canvas_order', double(co(:)'), ...
                'flip_rows', logical(fl(:)'), ...
                'view_flips', {cellstr(vf(:)')}, 'src_hw', src_hw, 'canvas_hw', double(g.canvas_hw_unbinned(:)'), ...
                'binning', double(rabbit_mesh3d_stage.field(snap, 'binning_final', 1)), 'roi_rows', {rows}, ...
                'view_of_row', vrow, 'loo_dilate_mm', 0);
        end

        function Ci = canvas_index_views(geo, canvas_hw)
            %% The unbinned canvas index of each operator-frame pixel per ROI row (split + row flip + View flips)
            C = reshape(1:prod(canvas_hw), canvas_hw);
            Ci = rabbit_rhythm_reproject.cv_split_flip(C, geo.bounds, geo.rotation, geo.flip_rows, geo.view_flips, geo.canvas_order);
            for v = 1:numel(Ci)
                x = Ci{v};
                x(~isfinite(x) | x ~= round(x)) = 0;
                Ci{v} = x;
            end
        end

        function id = source_id(snap)
            so = snap.source;
            keep = {'file', 'bytes', 'mtime', 'frame1_sha', 'rows_flipped', 'polarity_flipped', 'first_loaded'};
            id = struct();
            for k = 1:numel(keep)
                id.(keep{k}) = rabbit_mesh3d_stage.field(so, keep{k}, []);
            end
        end

        %% Pixel size, leave-one-out record, checks, limits

        function [pc, warns, skip] = pixel_check(op0, px, snap, geo)
            %% Per View: the median mesh pixel size over its faces vs the 2D calibration's
            warns = {};
            skip = '';
            nrow = size(op0.weights, 2);
            um = double(rabbit_mesh3d_stage.field(snap, 'pixel_um_views', []));   % um per unbinned pixel
            pc = struct('view', {}, 'mesh_mm', {}, 'calibration_mm', {}, 'ratio', {});
            worst = 0;
            for v = 1:nrow
                k = geo.view_of_row(v);
                f = op0.weights(:, v) > 0;
                pm = median(px.p_fv(f, v), 'omitnan');
                pcal = NaN;
                if numel(um) >= k && isfinite(um(k)) && um(k) > 0, pcal = um(k) / 1000; end
                ratio = pm / pcal;
                pc(end + 1) = struct('view', sprintf('View%d', k), 'mesh_mm', pm, 'calibration_mm', pcal, ...
                    'ratio', ratio); %#ok<AGROW>
                if isfinite(ratio)
                    dev = abs(ratio - 1);
                    if dev > 0.05                     % mesh vs 2D pixel size: warn above 5 %
                        warns{end + 1} = sprintf(['View%d: the mesh says %.3f mm per pixel, the 2D calibration ' ...
                            '%.3f mm (%+.0f %%).'], k, pm, pcal, 100 * (ratio - 1)); %#ok<AGROW>
                    end
                    worst = max(worst, dev);
                end
            end
            [~, o] = sort({pc.view});
            pc = pc(o);
            if worst > rabbit_mesh3d_stage.PIXEL_SKIP
                skip = sprintf(['the mesh scale and the 2D calibration disagree by %.0f %%; check the calibration ' ...
                    'cube edge.'], 100 * worst);
            end
        end

        function rec = px_record(px, op0)
            %% Percentiles of the two pixel-size classes over faces with data (mm)
            f = op0.assigned;
            q = @(x) struct('p5', prctile(x(f), 5), 'p50', prctile(x(f), 50), 'p95', prctile(x(f), 95));
            rec = struct('smoothing', q(px.pp(:)), 'physical', q(px.pm(:)), 'unit', 'mm per unbinned pixel');
        end

        function r = dilate_mm(steps, px)
            %% How far a change in one View reaches through the recipe's spatial kernels, plus the late filter's disc
            p95 = prctile(px.pp(isfinite(px.pp)), 95);
            r = rabbit_mesh3d_loo.LATE_WINDOW_PX * p95 / sqrt(pi);
            for k = 1:numel(steps)
                pr = steps(k).params;
                b = 1;
                if isfield(steps(k), 'binning_before') && ~isempty(steps(k).binning_before)
                    b = double(steps(k).binning_before);
                end
                switch steps(k).step
                    case 'spatial_filter'
                        r = r + double(rabbit_mesh3d_stage.field(pr, 'n', 3)) * b * p95 / sqrt(pi);
                    case 'bin'
                        r = r + 3 * sqrt(rabbit_mesh3d.binning_variance(double(pr.b))) * b * p95;
                    case 'remove_bias_window'
                        r = r + double(rabbit_mesh3d_stage.field(pr, 'box_px', 0)) * b * p95 / sqrt(pi);
                end
            end
        end

        function [w3, rule] = loo_window(win, nz)
            %% The 2D beat window on the 3D times: its lower bound only where 2D can have times below it
            % The 2D map is min-subtracted (>= 0) unless a New zero > 0, so
            % a lower bound <= 0 never drops a 2D pixel. The seed-anchored
            % 3D times can come out a little below 0 at the breakthrough
            % and are kept, as rabbit_mesh3d_cv.prepare keeps them
            % nz: New zero (ms)
            w3 = win;
            rule = '';
            if isempty(win), return; end
            if ~(nz > 0) && win(1) <= 0
                w3(1) = -Inf;
                rule = sprintf(['upper bound %s ms only: no New zero, so the 2D map has no time below 0 and ' ...
                    'the 3D times just below 0 are kept'], num2str(win(2), 5));
            else
                rule = 'as in 2D';
            end
        end

        function zrec = zero_from_2d(zrec, info, step)
            %% Cross-correlation: the time origin (zero_offset_ms) is the 2D map's, as the values are
            % The 3D seed's own start index and min can round one sample
            % away from 2D's, which moves every APD by 1/fps. With the
            % values seed-anchored to 2D, the offset is the 2D Generate
            % map's 1000*time(index_shift) plus New zero (om2d.mat's)
            zrec.zero_offset_own_ms = zrec.zero_offset_ms;
            zrec.from_2d = false;
            zrec.zero_offset_source = '3D seed (own index shift)';
            if ~strcmp(info.method, 'cross-correlation') || ...
                    ~startsWith(rabbit_mesh3d_stage.field(zrec, 'zero', ''), 'seed-anchored')
                return;
            end
            pa = rabbit_mesh3d_stage.field(step, 'params', struct());
            z2 = rabbit_mesh3d_stage.field(pa, 'zero_offset_ms', []);
            if isempty(rabbit_mesh3d_stage.field(pa, 'index_shift_s', [])) || isempty(z2) || ~isfinite(double(z2(1)))
                return;
            end
            nz = double(rabbit_mesh3d_stage.field(zrec, 'new_zero_ms', 0));
            if isempty(nz) || ~isfinite(nz(1)), nz = 0; end
            zrec.zero_offset_ms = double(z2(1)) + nz(1);
            zrec.from_2d = true;
            zrec.zero_offset_source = sprintf('2D map (its index shift; the 3D one differed by %+.2f ms)', ...
                zrec.zero_offset_own_ms - zrec.zero_offset_ms);
        end

        function nz = new_zero_of(z)
            %% New zero (ms) of a map's zero record, read as rabbit_mesh3d.zero reads it
            nz = 0;
            if isfield(z, 'zero') && isstruct(z.zero) && isfield(z.zero, 'new_zero_ms'), nz = double(z.zero.new_zero_ms); end
            nz = double(rabbit_mesh3d_stage.field(z, 'new_zero_ms', nz));
            if isempty(nz) || ~isfinite(nz), nz = 0; end
            nz = nz(1);
        end

        function loo = loo_record(loo, op0, op_old, use, undecided, vrow)
            %% Both decisions per View (rabbit_mesh3d_loo.compare_modes), undecided faces, what it can see
            names = arrayfun(@(k) sprintf('View%d', k), vrow, 'UniformOutput', false);
            multi = sum(op0.used & op0.assigned, 2) >= 2;
            [cmp, w] = rabbit_mesh3d_loo.compare_modes(op_old, use, op0, names);
            for v = 1:numel(cmp)
                cmp(v).n_dropped_3d = nnz(op0.used(:, v) & ~use(:, v));
                cmp(v).n_undecided = nnz(undecided & op0.used(:, v) & multi);
            end
            [~, o] = sort({cmp.view});
            loo.per_view = cmp(o);
            loo.n_undecided = nnz(undecided & multi);
            loo.n_multi_view_faces = nnz(multi);
            loo.warning = '';
            if strcmp(loo.mode_used, '3d'), loo.warning = w; end
            if strcmp(loo.mode_used, '3d') && isstruct(loo.rec) && isfield(loo.rec, 'warning') && ...
                    ~isempty(loo.rec.warning)
                loo.warning = strtrim([loo.warning ' ' loo.rec.warning]);
            end
            loo.can_see = ['A local fault in one View (glare, a bubble, a misregistered patch) is caught where ' ...
                'enough faces across the seam lie within 8 mm; deeper in a wide overlap, and for a delay of a ' ...
                'whole View, the lower-weight View is left out (the 2D rule) and counted.'];
            loo.two_d_rule = 'The 2D decision drops the lower-weight View when two Views disagree.';
        end

        function ch = cross_checks(r, proj_dir, G, da, dd, dc)
            %% 3D vs the cross-check on common faces, the rim left out
            ch = struct();
            far = true(size(da.act(:)));
            if isfield(G, 'dist_open_edge'), far = G.dist_open_edge(:) > rabbit_mesh3d_stage.RIM_MM; end
            m2 = logical(r.mask(:));
            ch.activation = rabbit_mesh3d_stage.compare(da.act(:), double(r.dataProj(:)), m2 & far);
            ch.activation.basis = 'faces with 2D data (cross-check mask), rim left out';
            % And on every common face away from the rim (filled faces too)
            ch.activation_all = rabbit_mesh3d_stage.compare(da.act(:), double(r.dataProj(:)), far);
            ch.activation_all.basis = 'all common faces, rim left out';
            if ~isempty(dd)
                f = fullfile(proj_dir, 'apd_projected.cdf');
                if isfile(f)
                    a2 = rabbit_mesh3d_stage.read_cdf(f);
                    if numel(a2) == numel(dd.apd), ch.apd = rabbit_mesh3d_stage.compare(dd.apd(:), a2, a2 ~= 0 & far); end
                end
            end
            if ~isempty(dc)
                f = fullfile(proj_dir, 'cv_direction.mat');
                if isfile(f)
                    s = load(f);
                    if isfield(s, 'speed_surface') && numel(s.speed_surface) == numel(dc.speed)
                        ch.cv = rabbit_mesh3d_stage.compare(dc.speed(:), double(s.speed_surface(:)), far);
                        ch.cv.note = 'vs the cross-check''s image-plane speed, tilt-corrected';
                    end
                end
            end
            ch.rim_mm = rabbit_mesh3d_stage.RIM_MM;
        end

        function c = compare(a, b, m)
            m = m & isfinite(a) & isfinite(b);
            c = struct('n_faces', nnz(m), 'corr', NaN, 'median_diff', NaN, 'median_abs_diff', NaN);
            if nnz(m) < 3, return; end
            cc = corrcoef(a(m), b(m));
            c.corr = cc(1, 2);
            c.median_diff = median(a(m) - b(m));
            c.median_abs_diff = median(abs(a(m) - b(m)));
        end

        function lim = display_limits(ctx, snap, G, da, dd, dc)
            %% User limits kept as the same numbers; auto limits from area-weighted percentiles of the 3D maps (CV: cv_auto_limits)
            % Per quantity: the recipe's limits (activation, apd, cv and
            % their *_auto flags), then the run's display_limits for the
            % fields it has (it carries no APD). A range is the user's only
            % when its *_auto flag is false (no flag means a typed range)
            rl = rabbit_mesh3d_stage.field(snap, 'limits', struct());
            cl = rabbit_mesh3d_stage.field(ctx, 'display_limits', struct());
            user = struct();
            for name = {'activation', 'apd', 'cv'}
                nm = name{1};
                u = rabbit_mesh3d_stage.field(rl, nm, []);
                au = rabbit_mesh3d_stage.field(rl, [nm '_auto'], isempty(u));
                if ~isempty(rabbit_mesh3d_stage.field(cl, nm, []))
                    % A run range without a flag takes the recipe's flag
                    % when the recipe records the same pair, else typed
                    au0 = false;
                    if isfield(rl, [nm '_auto']) && isequal(double(u(:)'), double(cl.(nm)(:)')), au0 = au; end
                    u = cl.(nm);
                    au = rabbit_mesh3d_stage.field(cl, [nm '_auto'], au0);
                elseif isstruct(cl) && isfield(cl, [nm '_auto']) && isscalar(cl.([nm '_auto'])) && ...
                        logical(cl.([nm '_auto']))
                    au = true;
                end
                if ~logical(au) && isnumeric(u) && numel(u) == 2 && all(isfinite(u)) && u(2) > u(1)
                    user.(nm) = u;
                end
            end
            area = G.area(:);
            q = {'activation', da.act, [1 99]; 'apd', [], [1 99]; 'cv', [], [0 99]};
            if ~isempty(dd), q{2, 2} = dd.apd; end
            if ~isempty(dc), q{3, 2} = dc.speed; end
            lim = struct();
            for k = 1:3
                name = q{k, 1};
                u = rabbit_mesh3d_stage.field(user, name, []);
                if isnumeric(u) && numel(u) == 2 && all(isfinite(u))
                    lim.(name) = struct('limits', double(u(:)'), 'source', 'user (the same numbers as 2D)');
                    if strcmp(name, 'cv'), lim.(name).caption = 'range typed for the 2D image-plane map'; end
                elseif strcmp(name, 'cv') && ~isempty(dc)
                    lim.cv = rabbit_mesh3d_stage.cv_auto_limits(dc, area);
                elseif ~isempty(q{k, 2})
                    v = double(q{k, 2}(:));
                    pr = q{k, 3};
                    lim.(name) = struct('limits', [rabbit_mesh3d_stage.wprctile(v, area, pr(1)), ...
                        rabbit_mesh3d_stage.wprctile(v, area, pr(2))], ...
                        'source', sprintf('auto: area-weighted %g-%g %%', pr(1), pr(2)));
                end
            end
            lim.labels = struct('activation', 'activation (ms)', 'apd', 'APD (ms)', 'cv', rabbit_mesh3d_stage.LABEL_CV);
        end

        function L = cv_auto_limits(dc, area)
            %% The 2D CV tab's auto range (rabbit_cv_map.display_range): [0, the 99th percentile], area-weighted
            % Over the faces with a speed above 0 left after the outlier
            % removal and not flagged nearly at once (the spread test; the
            % fitted-speed part would cap the range at 1.5 m/s). Without
            % the spread mask (older cache) or such a face: every face with
            % a speed. No speed: [0 1], as 2D
            v = double(dc.speed(:));
            area = double(area(:));
            ok = isfinite(v) & v > 0 & isfinite(area) & area > 0;
            use = ok;
            what = 'faces nearly at once and outliers left out';
            rm = logical(rabbit_mesh3d_stage.field(dc, 'outlier_removed', []));
            if numel(rm) == numel(v), use = use & ~rm(:); end
            fl = logical(rabbit_mesh3d_stage.field(dc, 'near_simultaneous_spread', []));
            if numel(fl) == numel(v)
                use = use & ~fl(:);
            else
                what = 'outliers left out';
            end
            if ~any(use)
                use = ok;
                what = 'every face with a speed';
            end
            hi = rabbit_mesh3d_stage.wprctile(v(use), area(use), 99);
            if ~(hi > 0), hi = 1; end
            L = struct('limits', [0 hi], 'source', sprintf('auto: as 2D, 0 to the area-weighted 99th percentile (%s)', ...
                what), 'n_faces', nnz(use), 'pct_faces_above', 100 * nnz(ok & v > hi) / max(1, nnz(ok)));
        end

        function y = wprctile(v, w, p)
            %% Weighted percentile (area weights), NaN ignored
            ok = isfinite(v) & isfinite(w) & w > 0;
            y = NaN;
            if ~any(ok), return; end
            [v, o] = sort(v(ok));
            w = w(ok);
            c = cumsum(w(o));
            c = c / c(end);
            y = v(find(c >= p / 100, 1, 'first'));
            if p <= 0, y = v(1); end
        end

        function [ok, why] = cv_wanted(snap, res2d)
            %% 3D CV only when the 2D CV map exists and is not stale
            ok = false;
            why = 'no 2D CV map';
            if ~isfield(snap, 'cv') || isempty(snap.cv) || ~isfield(snap.cv, 'CV_settings'), return; end
            if logical(rabbit_mesh3d_stage.field(snap.cv, 'stale', false))
                why = char(rabbit_mesh3d_stage.field(snap.cv, 'stale_why', ''));
                if isempty(why), why = 'the 2D CV map was made from another activation map'; end
                return;
            end
            if isstruct(res2d) && isfield(res2d, 'cv_speed') && isempty(res2d.cv_speed), return; end
            ok = true;
            why = '';
        end

        %% Readable records

        function lines = steps_table(steps, moved, px, b, sa, da)
            %% "2D: ... -> 3D: ..." per recorded step, converted sizes and substitutions marked
            % Steps the engine's chain logs (as done on the surface) are
            % listed from its log, the rest from the recipe here
            pp = median(px.pp(isfinite(px.pp)));
            logged = {'invert', 'keep_area', 'remove_area', 'load_area', 'segment', 'artefact_frames', 'bin', ...
                'spatial_filter', 'temporal_filter', 'remove_bias_poly', 'remove_bias_slow', 'remove_bias_window', ...
                'normalisation'};
            lg = {};
            if iscell(sa.log), lg = sa.log(:)'; end
            lines = {};
            for k = 1:numel(steps)
                s = steps(k);
                pr = s.params;
                if any(strcmp(s.step, logged)) && ~isempty(lg)
                    lines = [lines, lg]; %#ok<AGROW>
                    lg = {};                    % the whole log once, at the first step it covers
                    continue;
                elseif any(strcmp(s.step, logged)) && iscell(sa.log) && ~isempty(sa.log)
                    continue;
                end
                bb = 1;
                bb = double(rabbit_mesh3d_stage.field(s, 'binning_before', bb));
                switch s.step
                    case 'invert'
                        t = '2D: invert -> 3D: invert (max - x over all faces and frames)';
                    case {'keep_area', 'remove_area', 'load_area', 'segment'}
                        t = sprintf('2D: %s -> 3D: the same area on the surface (faces that no kept pixel sees have no data)', ...
                            strrep(s.step, '_', ' '));
                    case 'clip'
                        t = sprintf('2D: clip frames %d-%d -> 3D: the same frames', pr.first, pr.last);
                    case 'artefact_frames'
                        t = '2D: artefact frames replaced -> 3D: the same frames, spline per face';
                    case 'bin'
                        t = sprintf(['2D: bin %d x %d -> 3D: surface Gaussian matching the bin''s blur ' ...
                            '(minus the blur the projection already adds) (substituted)'], pr.b, pr.b);
                    case 'spatial_filter'
                        n = rabbit_mesh3d_stage.field(pr, 'n', 3);
                        r = n * bb * pp / sqrt(pi);
                        switch lower(char(pr.type))
                            case 'gaussian'
                                t = sprintf(['2D: Gaussian %d x %d, sigma %.4g px -> 3D: surface Gaussian, ' ...
                                    'variance-matched, disc r = %.3f mm'], n, n, rabbit_mesh3d_stage.field(pr, 'sigma', NaN), r);
                            case 'box'
                                t = sprintf('2D: box %d x %d -> 3D: disc mean, r = %.3f mm (substituted)', n, n, r);
                            otherwise
                                t = sprintf(['2D: median %d x %d -> 3D: area-weighted disc median, r = %.3f mm ' ...
                                    '(substituted)'], n, n, r);
                        end
                        if logical(rabbit_mesh3d_stage.field(pr, 'on_average', false)), t = [t ' (on the averaged beat)']; end %#ok<AGROW>
                    case 'temporal_filter'
                        t = sprintf('2D: %s %g Hz, order %g -> 3D: the same filter per face (filtfilt)', ...
                            rabbit_mesh3d_stage.field(pr, 'type', 'filter'), rabbit_mesh3d_stage.field(pr, 'cutoff_hz', NaN), ...
                            rabbit_mesh3d_stage.field(pr, 'order', NaN));
                    case {'remove_bias_poly', 'remove_bias_slow'}
                        t = sprintf('2D: %s -> 3D: the same per face', strrep(s.step, '_', ' '));
                    case 'remove_bias_window'
                        t = sprintf('2D: remove bias (window) -> 3D: disc of the window''s area, r = %.3f mm (substituted)', ...
                            rabbit_mesh3d_stage.field(pr, 'box_px', NaN) * bb * pp / sqrt(pi));
                    case 'normalisation'
                        t = sprintf(['2D: display normalisation: %s -> 3D: changes only the video and display; ' ...
                            'the maps use local normalisation, as in 2D'], ...
                            rabbit_mesh3d.normalisation_name(rabbit_mesh3d_stage.field(pr, 'code', NaN)));
                    case 'average_beats'
                        t = '2D: average beats -> 3D: the same beats, windows and frame-rate doubling (from 2D)';
                    case 'map_filter_mode'
                        t = '2D: mode map filter -> 3D: disc median of that map (substituted: mode -> median)';
                    case 'undo_filtering_map'
                        t = '2D: undo map filter -> 3D: the same filter left out';
                    case 'generate_map'
                        t = sprintf('2D: %s map (%s) -> 3D: per face, the same method', ...
                            rabbit_mesh3d_stage.field(pr, 'map_type', 'map'), rabbit_mesh3d_stage.field(pr, 'method', ''));
                    case 'new_zero'
                        t = sprintf('2D: new zero %g ms -> 3D: the same zero', rabbit_mesh3d_stage.field(pr, 'ms', NaN));
                    case 'cv_map'
                        t = '2D: CV map -> 3D: CV in each face''s tangent plane, speed on the surface';
                    case 'map_limits'
                        t = '2D: colour limits -> 3D: the same numbers (display only)';
                    otherwise
                        t = sprintf('2D: %s -> 3D: not redone', strrep(s.step, '_', ' '));
                end
                lines{end + 1} = t; %#ok<AGROW>
            end
            if moved > 0
                lines{end + 1} = sprintf('%d clip(s) applied to the projected frames (only pointwise steps before them).', moved);
            end
            if ~isempty(da.mode_note), lines{end + 1} = ['Activation: ' da.mode_note]; end
            lines = [lines, {sprintf('Pixel size (smoothing class) median %.3f mm per unbinned pixel; binning %d.', pp, b)}];
        end

        function list = not_in_3d(steps)
            known = {'invert', 'keep_area', 'remove_area', 'load_area', 'segment', 'clip', 'artefact_frames', 'bin', ...
                'spatial_filter', 'temporal_filter', 'remove_bias_poly', 'remove_bias_slow', 'remove_bias_window', ...
                'normalisation', 'average_beats', 'map_filter_mode', 'undo_filtering_map', 'generate_map', ...
                'new_zero', 'cv_map', 'map_limits'};
            list = rabbit_mesh3d_stage.NOT_IN_3D;
            for k = 1:numel(steps)
                if ~any(strcmp(steps(k).step, known)), list{end + 1} = steps(k).step; end %#ok<AGROW>
                if strcmp(steps(k).step, 'generate_map')
                    t = lower(char(rabbit_mesh3d_stage.field(steps(k).params, 'map_type', '')));
                    tc = rabbit_mesh3d_stage.field(steps(k).params, 'map_type_code', []);
                    if isempty(tc)
                        made = startsWith(t, 'activation') || strcmp(t, 'apd');
                    else
                        made = any(double(tc) == [1 2]);       % the app's maptype: 1 activation time, 2 APD
                    end
                    if ~made, list{end + 1} = sprintf('%s map', t); end %#ok<AGROW>
                end
            end
            list = unique(list, 'stable');
        end

        function s = seed_record(snap, d, da)
            sd = rabbit_mesh3d_stage.seed_of(snap, 'activation');
            fp = d.fp_seed_act;
            s = struct('n_faces', numel(fp.face), 'area_mm2', double(rabbit_mesh3d_stage.field(fp, 'area_mm2', NaN)), ...
                'n_px', double(rabbit_mesh3d_stage.field(fp, 'n_px', sum(fp.w))), ...
                'act2d_at_seed', rabbit_mesh3d_stage.field(sd, 'act2d_at_seed', []), ...
                'fallback', rabbit_mesh3d_stage.field(sd, 'fallback', []), ...
                'zero', rabbit_mesh3d_stage.plain(da.zrec));
        end

        function k = recipe_keys(snap)
            %% rabbit_om_recipe.key per part (the viewer compares them with the app's)
            k = struct();
            parts = rabbit_mesh3d_stage.RECIPE_KEY_PARTS;
            for i = 1:numel(parts)
                try
                    k.(parts{i}) = rabbit_om_recipe.key(snap, parts{i});
                catch
                    k.(parts{i}) = '';
                end
            end
        end

        %% Small functions

        function s = on_average_steps(steps, last)
            %% The steps on the averaged beat in force up to step last (the series key of one map)
            s = {};
            for k = 1:min(last, numel(steps))
                if logical(rabbit_mesh3d_stage.field(steps(k).params, 'on_average', false))
                    s{end + 1} = {steps(k).step, steps(k).params}; %#ok<AGROW>
                end
            end
        end

        function [a, info] = activation_of(V, seed_sig, m, fps)
            %% rabbit_mesh3d.activation with a map's Generate map settings (the method's code when recorded)
            pa = m.params;
            meth = rabbit_mesh3d_stage.field(pa, 'method_code', []);
            if isempty(meth), meth = pa.method; end
            [a, info] = rabbit_mesh3d.activation(V, seed_sig, meth, rabbit_mesh3d_stage.field(pa, 'percent', 50), ...
                fps, rabbit_mesh3d_stage.field(pa, 'interp_factor', 10), rabbit_mesh3d_stage.rmp_of(pa));
        end

        function r = rmp_of(pa)
            r = rabbit_mesh3d_stage.field(pa, 'rmp_code', []);
            if isempty(r), r = rabbit_mesh3d_stage.field(pa, 'rmp_method', 1); end
            if isempty(r), r = 1; end
        end

        function Y = embed(Yf, faces, n_faces)
            %% One View's series on some faces as a full faces x T array (NaN elsewhere)
            Y = nan(n_faces, size(Yf, 2), 'single');
            Y(faces, :) = single(Yf);
        end

        function a = pick_rows(out, faces)
            a = out.act(faces);
            a = a(:);
        end

        function t = log_lines(lg)
            %% The engine's log (step, two_d, three_d, substituted) as lines
            t = {};
            for k = 1:numel(lg)
                if isempty(lg(k).step), continue; end
                x = sprintf('2D: %s -> 3D: %s', lg(k).two_d, lg(k).three_d);
                if logical(lg(k).substituted), x = [x ' (substituted)']; end %#ok<AGROW>
                t{end + 1} = x; %#ok<AGROW>
            end
        end

        function r = cv_rec_lean(r)
            %% The CV record without per-face arrays (the outlier mask is in cv_direction_3d.mat)
            r = rabbit_mesh3d_stage.plain(r);
            if isfield(r, 'outliers') && isstruct(r.outliers) && isfield(r.outliers, 'removed')
                r.outliers = rmfield(r.outliers, 'removed');
            end
        end

        function M = rows_sub(Mb, rows)
            %% The blend matrix of some faces only (project_raw then gives those faces' rows)
            rows = logical(rows(:));
            M = struct('M', Mb.M(rows, :), 'sizes', {Mb.sizes}, 'assigned', Mb.assigned(rows));
        end

        function v = field(s, name, default)
            %% s.(name) when present and not empty, else default
            v = default;
            if isstruct(s) && isfield(s, name) && ~isempty(s.(name)), v = s.(name); end
        end

        function s = plain(s)
            %% Drop what cannot go into a key or a JSON record (handles, objects)
            if isstruct(s)
                if ~isscalar(s)
                    s = arrayfun(@rabbit_mesh3d_stage.plain, s);
                    return;
                end
                f = fieldnames(s);
                for k = 1:numel(f)
                    v = s.(f{k});
                    if isa(v, 'function_handle') || (isobject(v) && ~isstring(v)) || ...
                            any(strcmp(f{k}, {'Frames', 'MultiviewOperator', 'PixelWeights', 'TissueMasks'}))
                        s = rmfield(s, f{k});
                    elseif isstruct(v)
                        s.(f{k}) = rabbit_mesh3d_stage.plain(v);
                    end
                end
            elseif isa(s, 'function_handle') || (isobject(s) && ~isstring(s))
                s = [];
            end
        end

        function t = time_left(s)
            if s >= 90
                t = sprintf('about %d min left', round(s / 60));
            else
                t = sprintf('about %d s left', max(1, round(s)));
            end
        end

        function w = where_of(err)
            w = '';
            if ~isempty(err.stack), w = sprintf('%s:%d', err.stack(1).name, err.stack(1).line); end
        end

        function v = read_cdf(path)
            %% A texture .cdf of write_cdf: 8 header lines, then float32
            fid = fopen(path, 'r');
            c = onCleanup(@() fclose(fid));
            for k = 1:8, fgetl(fid); end
            v = double(fread(fid, Inf, 'float32'));
        end

        function s = empty_record()
            s = struct('status', '', 'why', '', 'timing', struct(), 'cache', struct(), 'keys', struct(), ...
                'loo', struct(), 'checks', struct(), 'pixel_check', struct('view', {}, 'mesh_mm', {}, ...
                'calibration_mm', {}, 'ratio', {}), 'steps_text', '');
        end

        %% Hashes

        function h = hash(x)
            %% sha256 (hex) of a MATLAB value (its serialised bytes)
            h = rabbit_mesh3d_stage.sha_bytes(getByteStreamFromArray(x));
        end

        function h = frame_sha(frame)
            %% sha256 of a frame as the app loaded it (double, column order) - the recipe's frame1_sha
            h = rabbit_mesh3d_stage.sha_bytes(typecast(double(frame(:)), 'uint8'));
        end

        function h = file_sha(path)
            h = '';
            if ~isfile(path), return; end
            fid = fopen(path, 'r');
            c = onCleanup(@() fclose(fid));
            md = java.security.MessageDigest.getInstance('SHA-256');
            while true
                b = fread(fid, 2^24, '*uint8');
                if isempty(b), break; end
                md.update(b);
            end
            h = rabbit_mesh3d_stage.hex(md.digest());
        end

        function h = sha_bytes(b)
            md = java.security.MessageDigest.getInstance('SHA-256');
            md.update(uint8(b(:)));
            h = rabbit_mesh3d_stage.hex(md.digest());
        end

        function h = hex(d)
            h = lower(reshape(dec2hex(typecast(int8(d), 'uint8'), 2)', 1, []));
        end

        function s = engine_shas()
            %% sha256 of each engine file (a changed file changes every key)
            s = struct();
            for k = 1:numel(rabbit_mesh3d_stage.ENGINE_FILES)
                n = rabbit_mesh3d_stage.ENGINE_FILES{k};
                p = which(n);
                s.(n) = 'missing';
                if ~isempty(p), s.(n) = rabbit_mesh3d_stage.file_sha(p); end
            end
        end
    end
end
