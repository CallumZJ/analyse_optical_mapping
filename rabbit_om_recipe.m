classdef rabbit_om_recipe
    %% The 2D processing steps of a recording, recorded for the 3D processing
    % Collin Snitchler
    % 07.12.2026
    % Purpose: every 2D processing choice is recorded in order, at full
    %          precision, in processed_data.om_recipe. The 3D processing
    %          (rabbit_mesh3d_stage) redoes the same steps on the heart's
    %          surface, so there are no separate 3D settings.
    %
    % Undo works as in the app. Every processing function that sets
    % processed_data.previous_stack calls save_previous, then add; the
    % others (invert, artefact frames, normalisation) only call add. Undo
    % swaps the current steps with the stored ones (om_recipe_previous), as
    % it swaps the stacks, so a second Undo brings the step back. The maps
    % (Generate map, map filters, New zero, Undo filtering) are kept in a
    % register beside the steps. A stack Undo does not change the map shown,
    % so each map keeps a copy of the steps in force when it was made.
    %
    % Recipe (processed_data.om_recipe):
    %   schema, source (the file as loaded), geometry (Define regions),
    %   steps (struct array: step, params, binning_before, binning,
    %   canvas_hw, fps, n_frames, on_average), beats (Average beats),
    %   undo_crossed_average, lineage_broken, maps (the register), cv (the
    %   last CV map's record), capture_errors.
    % Snapshot (schema om_recipe.v2): pure data, written by write() as
    %   om_recipe.json and om_recipe_masks.mat (source pixel lists).
    %   Source pixels are linear indices into one frame of
    %   app.data.image_stack (the frame as loaded: FITS rows flipped), per
    %   ROI row (row j = region_bounds_src(j, :)).
    % Steps that change the data (PROCESSING_STEPS) are the 3D chain;
    %   the others (normalisation, map_limits, generate_map, new_zero,
    %   map_filter, map_filter_mode, undo_filtering_map, cv_map) are records.
    % Rows and Views: arrays indexed by ROI row go through row_of_view and
    %   view_of_row (View1 = the leftmost region of the recording frame).

    properties (Constant)
        SCHEMA = 'om_recipe.v2';
        JSON_FILE = 'om_recipe.json';
        MASKS_FILE = 'om_recipe_masks.mat';
        PROCESSING_STEPS = {'invert', 'keep_area', 'remove_area', 'load_area', 'segment', 'clip', ...
            'artefact_frames', 'bin', 'spatial_filter', 'temporal_filter', 'remove_bias_poly', ...
            'remove_bias_slow', 'remove_bias_window', 'rotate', 'mirror', 'crop', 'average_beats'};
        AREA_STEPS = {'keep_area', 'remove_area', 'load_area', 'segment'};
        % Steps a clip can be moved before (pointwise in time)
        POINTWISE_STEPS = {'invert', 'keep_area', 'remove_area', 'load_area', 'segment', 'bin', 'spatial_filter'};
        KEY_PARTS = {'source', 'operator', 'series_act', 'series_apd', 'activation', 'apd', 'cv', 'video', 'display'};
        % Fields never hashed: identities, times and the big arrays (their sha is hashed)
        KEY_SKIP = {'id', 'from_map_id', 'made', 'app_commit', 'keys', 'src_idx', 'mask', 'detect_signal', ...
            'detect_time', 'matches_app'};
        NO_RECIPE = ['The 2D steps of this recording were not recorded (workspace made before 3D processing). ' ...
            'Load the recording, redo the 2D steps through the activation map, then Redo projection.'];
    end

    methods (Static)

        %% Capture, called by the app

        function reset(app, info)
            %% At file load: a new recipe for the recording as loaded
            % info: range ([] = all frames, else [first last] file frames),
            % range_type, rows_flipped, polarity_flipped and polarity_max
            % (check_inversion: the data were loaded as polarity_max - x)
            try
                r = rabbit_om_recipe.empty_recipe();
                r.source = rabbit_om_recipe.source_of(app, info);
                app.processed_data.om_recipe = r;
                app.processed_data.om_recipe_previous = [];
            catch me
                try % never keep the previous file's recipe
                    app.processed_data.om_recipe = rabbit_om_recipe.empty_recipe();
                    app.processed_data.om_recipe_previous = [];
                catch
                end
                rabbit_om_recipe.capture_error(app, 'reset', me);
            end
        end

        function regions(app, geo)
            %% Define regions applied: the steps start again, the geometry is stored
            % geo: region_bounds_src (Nx4, ROI rows), region_bounds, rotation,
            % regions, canvas_hw_unbinned. canvas_order: the column rank of
            % the region in each canvas slot, from region_bounds (in slot
            % order; rabbit_rhythm_reproject.canvas_slots)
            try
                r = rabbit_om_recipe.current(app);
                g = struct('region_bounds_src', double(geo.region_bounds_src), 'region_bounds', double(geo.region_bounds), ...
                    'rotation', double(geo.rotation), 'regions', double(geo.regions), ...
                    'canvas_hw_unbinned', double(geo.canvas_hw_unbinned(:)'), 'roi_row_views', [], 'roi_rows', {{}});
                g.canvas_order = rabbit_rhythm_reproject.canvas_order_of(g.region_bounds);
                g.roi_row_views = rabbit_om_recipe.row_views_of_bounds(g.region_bounds_src);
                g.roi_rows = arrayfun(@(v) sprintf('View%d', v), g.roi_row_views, 'UniformOutput', false);
                r.geometry = g;
                r = rabbit_om_recipe.with_lineage(r, rabbit_om_recipe.empty_lineage());
                r.maps = rabbit_om_recipe.empty_register();
                r.cv = [];
                app.processed_data.om_recipe = r;
                % An Undo now would go back to a stack from before the regions
                app.processed_data.om_recipe_previous = [];
            catch me
                rabbit_om_recipe.capture_error(app, 'regions', me);
            end
        end

        function save_previous(app)
            %% Where the app sets previous_stack: the steps of that stack are kept for Undo
            try
                r = rabbit_om_recipe.current(app);
                app.processed_data.om_recipe_previous = rabbit_om_recipe.lineage_of(r);
            catch me
                rabbit_om_recipe.capture_error(app, 'save_previous', me);
            end
        end

        function undo(app)
            %% Undo: the current and the stored steps swap, as the stacks do
            try
                r = rabbit_om_recipe.current(app);
                now_l = rabbit_om_recipe.lineage_of(r);
                prev = [];
                if isfield(app.processed_data, 'om_recipe_previous'), prev = app.processed_data.om_recipe_previous; end
                if isempty(prev)
                    % The stack Undo restores is from before the recorded steps
                    prev = rabbit_om_recipe.empty_lineage();
                    prev.lineage_broken = true;
                end
                % Back across Average beats: the stack is raw again but the
                % frame rate and the beats stay as averaging left them
                prev.undo_crossed_average = logical(prev.undo_crossed_average) || ...
                    rabbit_om_recipe.n_steps(now_l.steps, 'average_beats') > rabbit_om_recipe.n_steps(prev.steps, 'average_beats');
                app.processed_data.om_recipe = rabbit_om_recipe.with_lineage(r, prev);
                app.processed_data.om_recipe_previous = now_l;
            catch me
                rabbit_om_recipe.capture_error(app, 'undo', me);
            end
        end

        function add(app, step, params)
            %% One step done (params: full precision; strings lower case)
            % generate_map and cv_map take the context the app has at that
            % moment (see map_params, cv_params); the maps' register follows
            % generate_map, new_zero, map_filter, map_filter_mode and
            % undo_filtering_map
            if nargin < 3 || isempty(params), params = struct(); end
            try
                r = rabbit_om_recipe.current(app);
                step = lower(char(step));
                switch step
                    case 'generate_map'
                        params = rabbit_om_recipe.map_params(app, params);
                    case 'cv_map'
                        params = rabbit_om_recipe.cv_params(app, r, params);
                    case rabbit_om_recipe.AREA_STEPS
                        params.mask = rabbit_om_recipe.finite_mask(app.processed_data.keep_area_poly);
                    case {'normalisation', 'map_limits'}
                        % A record only when it changed
                        last = rabbit_om_recipe.last_of(r.steps, step);
                        if ~isempty(last) && isequaln(last.params, params), return; end
                end
                s = struct('step', step, 'params', params, 'binning_before', [], 'binning', [], 'canvas_hw', [], ...
                    'fps', [], 'n_frames', [], 'on_average', false);
                s.binning = rabbit_om_recipe.binning_of(app);
                s.binning_before = s.binning;
                if strcmp(step, 'bin') && isfield(params, 'b') && params.b > 0
                    s.binning_before = s.binning / params.b;
                end
                try
                    s.canvas_hw = double([app.processed_data.height, app.processed_data.width]);
                    s.fps = double(app.data.fps);
                    s.n_frames = double(size(app.processed_data.image_stack{1}, 3));
                catch
                end
                s.on_average = ~strcmp(step, 'average_beats') && rabbit_om_recipe.n_steps(r.steps, 'average_beats') > 0;
                if isempty(r.steps)
                    r.steps = s;
                else
                    r.steps(end + 1) = s;
                end
                r = rabbit_om_recipe.register_step(app, r, s);
                if strcmp(step, 'cv_map'), r.cv = params; end
                app.processed_data.om_recipe = r;
            catch me
                rabbit_om_recipe.capture_error(app, ['add ' char(step)], me);
            end
        end

        function set_beats(app, b)
            %% From beat_averaging: the beats it averaged (the Average beats step)
            % b: first_beat, last_beat, ap_length, deleted_beats, n_doublings,
            % window_length, starts_final (doubled axis), kept,
            % beat_locations, fps_before, fps_after, detect_roi, align_roi,
            % detect_signal, detect_time, detect_normalisation
            try
                r = rabbit_om_recipe.current(app);
                r.beats = b;
                app.processed_data.om_recipe = r;
                p = b;
                for f = {'detect_signal', 'detect_time'}
                    if isfield(p, f{1}), p = rmfield(p, f{1}); end
                end
                rabbit_om_recipe.add(app, 'average_beats', p);
            catch me
                rabbit_om_recipe.capture_error(app, 'set_beats', me);
            end
        end

        %% Snapshot, check, files and keys

        function snap = snapshot(app)
            %% The recipe as pure data (schema om_recipe.v2), for one 3D run
            snap = rabbit_om_recipe.empty_snapshot();
            snap.app_commit = rabbit_om_recipe.commit_of();
            snap.made = datestr(now, 'yyyy-mm-ddTHH:MM:SS'); %#ok<TNOW1,DATST>
            r = [];
            if isfield(app.processed_data, 'om_recipe'), r = app.processed_data.om_recipe; end
            if isempty(r) || ~isstruct(r) || isempty(r.source)
                snap.status = 'no recipe';
                snap.keys = rabbit_om_recipe.all_keys(snap);
                return;
            end
            snap.status = 'ok';
            snap.source = r.source;
            snap.capture_errors = r.capture_errors;
            snap.binning_final = rabbit_om_recipe.binning_of(app);
            snap.video_normalisation = double(app.display.normalisation);
            [snap.pixel_um_views, snap.pixel_source] = rabbit_om_recipe.pixel_sizes(app);

            % The maps (the activation map a run takes: shown, else kept)
            [act_e, apd_e] = rabbit_om_recipe.run_maps(r.maps);
            act_now = [];
            zero_now = [];
            try
                [act_now, zero_now] = rabbit_apd_map.activation_of(app);
            catch
            end
            apd_now = [];
            if isfield(app.processed_data, 'apd_map'), apd_now = app.processed_data.apd_map; end

            % The steps the run replays: those of the activation map, else the current ones
            lin = rabbit_om_recipe.lineage_of(r);
            if ~isempty(act_e)
                lin = struct('steps', act_e.steps, 'beats', act_e.beats, 'undo_crossed_average', act_e.undo_crossed_average, ...
                    'lineage_broken', act_e.lineage_broken);
            end
            snap.lineage = struct('undo_crossed_average', logical(lin.undo_crossed_average), ...
                'lineage_broken', logical(lin.lineage_broken), ...
                'n_average_beats', rabbit_om_recipe.n_steps(lin.steps, 'average_beats'), ...
                'n_steps_now', numel(r.steps));
            [steps, start_idx] = rabbit_om_recipe.frames_and_steps(lin.steps, snap.source.n_loaded);
            snap.steps = steps;
            snap.frames = struct('start_idx', start_idx, 'n', numel(start_idx));
            snap.beats = rabbit_om_recipe.beats_record(lin.beats);

            % Geometry and the source pixels
            g = r.geometry;
            frame_hw = [];
            try
                frame_hw = double([app.data.height, app.data.width]);
            catch
            end
            split = {};
            if ~isempty(g)
                snap.geometry = rmfield(g, 'region_bounds');
                snap.geometry.geometry_changed = any(ismember({steps.step}, {'rotate', 'mirror', 'crop'}));
                try
                    split = rabbit_om_recipe.canvas_split(g);
                catch me
                    snap.notes{end + 1} = ['The regions could not be split into Views: ' me.message];
                end
            end
            have_px = ~isempty(split) && numel(frame_hw) == 2;

            % Keep area: the last area step of the steps replayed
            snap.keep = struct('from', 'none', 'views', []);
            k_area = find(ismember({steps.step}, rabbit_om_recipe.AREA_STEPS), 1, 'last');
            if have_px
                if isempty(k_area)
                    km = true(g.canvas_hw_unbinned);
                else
                    km = lin.steps(k_area).params.mask;
                    snap.keep.from = steps(k_area).step;
                end
                snap.keep.views = rabbit_om_recipe.views_record(rabbit_om_recipe.source_px(km, g, frame_hw, split), g);
            end

            % ROIs as they are now
            roi = {};
            try
                roi = app.display.ROI_mask;
            catch
            end
            if ~iscell(roi), roi = {}; end
            snap.roi = struct('k', {}, 'views', {});
            for k = 1:numel(roi)
                v = [];
                if have_px
                    try
                        v = rabbit_om_recipe.views_record(rabbit_om_recipe.source_px( ...
                            rabbit_om_recipe.finite_mask(roi{k}), g, frame_hw, split), g);
                    catch me
                        snap.notes{end + 1} = sprintf('ROI %d: no source pixels (%s)', k, me.message);
                    end
                end
                snap.roi(k) = struct('k', k, 'views', v);
            end

            % The two maps and their seeds
            snap.maps.activation = rabbit_om_recipe.map_record(act_e, steps, act_now);
            snap.maps.apd = rabbit_om_recipe.map_record(apd_e, [], apd_now);
            if ~isempty(snap.maps.activation)
                if ~isempty(zero_now), snap.maps.activation.zero = zero_now; end
                snap.maps.activation.zero_offset_ms = act_e.params.zero_offset_ms + act_e.new_zero_ms;
                snap.maps.mode_filter.activation = rabbit_om_recipe.last_value(act_e.mode_filters);
                snap.seed.activation = rabbit_om_recipe.seed_record(act_e, act_now, g, frame_hw, split, have_px);
            end
            if ~isempty(snap.maps.apd)
                snap.maps.apd.zero_offset_ms = apd_e.params.zero_offset_ms;
                snap.maps.mode_filter.apd = rabbit_om_recipe.last_value(apd_e.mode_filters);
                snap.seed.apd = rabbit_om_recipe.seed_record(apd_e, apd_now, g, frame_hw, split, have_px);
                % Its steps before Average beats must be the activation map's
                same = ~isempty(act_e) && isequaln(rabbit_om_recipe.pre_average(apd_e.steps), ...
                    rabbit_om_recipe.pre_average(act_e.steps)) && isequaln(apd_e.beats, act_e.beats);
                snap.maps.apd.pre_average_same = same;
                if ~same
                    snap.maps.apd.why = ['The APD map was made from other steps before Average beats than the ' ...
                        'activation map; 3D APD not made. Make the APD map again after the activation map.'];
                end
            end

            % CV: only one made from the activation map the run takes, and not stale since
            if ~isempty(r.cv)
                c = r.cv;
                why = '';
                try
                    why = rabbit_cv_map.stale(app);
                catch
                end
                if isempty(why) && (isempty(act_e) || ~isequal(c.from_map_id, act_e.id))
                    why = 'The CV map was made from another activation map; make the CV map again.';
                end
                c.stale = ~isempty(why);
                c.stale_why = why;
                snap.cv = c;
            end

            snap.limits = rabbit_om_recipe.limits_of(app);
            snap.keys = rabbit_om_recipe.all_keys(snap);
        end

        function res = results_2d(app)
            %% The 2D results a 3D run is compared with (om2d.mat)
            res = struct('schema', 'om2d.v1', 'canvas_hw', [], 'binning', 1, 'keep', [], 'activation', [], 'apd', [], ...
                'cv_speed', [], 'limits', [], 'roi_masks', {{}}, 'seed_rc', [], 'seed_block', [], 'time_s', [], ...
                'stack_idx', [], 'stack_raw', [], 'video_normalisation', [], 'detect_signal', [], 'detect_time', [], ...
                'beats', [], 'map_method', '', 'apd_percent', [], 'rmp_method', '', 'index_shift_s', [], ...
                'zero_offset_ms', [], 'activation_zero', [], 'apd_method', '', 'apd_index_shift_s', [], ...
                'apd_zero_offset_ms', []);
            pd = app.processed_data;
            res.canvas_hw = double([pd.height, pd.width]);
            res.binning = rabbit_om_recipe.binning_of(app);
            keep = true(res.canvas_hw);
            if isfield(pd, 'keep_area_poly') && isequal(size(pd.keep_area_poly), res.canvas_hw)
                keep = rabbit_om_recipe.finite_mask(pd.keep_area_poly);
            end
            res.keep = keep;
            [act, zero] = rabbit_apd_map.activation_of(app);
            res.activation = act;
            res.activation_zero = zero;
            [apd, ~] = rabbit_apd_map.apd_of(app, act);
            res.apd = apd;
            try
                if isempty(rabbit_cv_map.stale(app)) && isfield(pd, 'CV_map') && size(pd.CV_map, 3) >= 3
                    s = double(pd.CV_map(:, :, 3));
                    if isequal(size(s), res.canvas_hw)
                        s(~keep) = NaN;
                        res.cv_speed = s;
                    end
                end
            catch
            end
            res.limits = rabbit_om_recipe.limits_of(app);
            try
                res.roi_masks = cellfun(@rabbit_om_recipe.finite_mask, app.display.ROI_mask, 'UniformOutput', false);
            catch
            end
            res.video_normalisation = double(app.display.normalisation);
            % The averaged stack (image_stack{1}, not normalised) over the kept pixels
            try
                st = pd.image_stack{1};
                L = size(st, 3);
                res.time_s = (0:L - 1) / double(app.data.fps);
                X = reshape(st, [], L);
                res.stack_idx = find(keep(:) & any(isfinite(X), 2));
                res.stack_raw = single(X(res.stack_idx, :));
            catch
            end
            % The maps' records
            r = rabbit_om_recipe.current(app);
            [act_e, apd_e] = rabbit_om_recipe.run_maps(r.maps);
            if ~isempty(act_e)
                p = act_e.params;
                res.seed_rc = p.seed_rc_binned;
                res.seed_block = rabbit_om_recipe.seed_block(p);
                res.map_method = p.method;
                res.index_shift_s = p.index_shift_s;
                res.zero_offset_ms = p.zero_offset_ms + act_e.new_zero_ms;
                b = act_e.beats;
            else
                b = r.beats;
            end
            if ~isempty(apd_e)
                p = apd_e.params;
                res.apd_percent = p.apd_percent;
                res.rmp_method = p.rmp_method;
                res.apd_method = p.method;
                res.apd_index_shift_s = p.index_shift_s;
                res.apd_zero_offset_ms = p.zero_offset_ms;
            end
            if isstruct(b)
                if isfield(b, 'detect_signal'), res.detect_signal = b.detect_signal; end
                if isfield(b, 'detect_time'), res.detect_time = b.detect_time; end
            end
            res.beats = rabbit_om_recipe.beats_record(b);
        end

        function [ok, why, notes] = check(snap)
            %% Complete enough for the 3D chain? why: a full sentence when not; notes: not refusals
            ok = false;
            notes = {};
            if ~isstruct(snap) || ~isfield(snap, 'status') || ~strcmp(snap.status, 'ok')
                why = rabbit_om_recipe.NO_RECIPE;
                return;
            end
            act = snap.maps.activation;
            L = snap.lineage;
            if ~isempty(snap.capture_errors)
                why = sprintf(['Some 2D steps could not be recorded (%s). Load the recording, redo the 2D steps ' ...
                    'through the activation map, then Redo projection.'], snap.capture_errors{1});
            elseif L.lineage_broken
                why = ['An Undo went back to a step from before the recorded 2D steps. Define the regions again, ' ...
                    'redo the 2D steps through the activation map, then Redo projection.'];
            elseif isempty(snap.geometry) || size(snap.geometry.region_bounds_src, 1) ~= 4
                why = ['The four Views were not defined (Define regions) for this recording. Define the regions, ' ...
                    'redo the 2D steps through the activation map, then Redo projection.'];
            elseif snap.geometry.geometry_changed
                why = ['The image was rotated, mirrored or cropped after Define regions; the 3D processing needs ' ...
                    'the regions as defined. Redo the 2D steps without it, then Redo projection.'];
            elseif L.undo_crossed_average
                why = ['An Undo went back across Average beats (the frame rate stayed doubled). Load the recording, ' ...
                    'redo the 2D steps through the activation map, then Redo projection.'];
            elseif L.n_average_beats > 1
                why = ['Average beats was applied twice. Load the recording, redo the 2D steps with one Average ' ...
                    'beats, then Redo projection.'];
            elseif L.n_average_beats == 0
                why = 'Average beats was not applied. Average the beats, make the activation map, then Redo projection.';
            elseif isempty(act)
                why = 'No activation map was made with Generate map. Make it, then Redo projection.';
            elseif strcmp(act.source, 'traces')
                why = ['The activation map comes from the Traces tab; the 3D processing follows Generate map on the ' ...
                    'averaged beat. Make the activation map with Generate map, then Redo projection.'];
            elseif strcmp(act.source, 'beat_by_beat')
                why = ['The activation map shown is the beat-by-beat maps; the 3D processing follows Generate map on ' ...
                    'the averaged beat. Make the activation map with Generate map, then Redo projection.'];
            elseif ~act.matches_app
                why = ['The activation map in the app is not the one recorded with its steps. Make the activation ' ...
                    'map again with Generate map, then Redo projection.'];
            elseif isempty(snap.seed.activation) || isempty(snap.seed.activation.rc_binned)
                why = 'The activation map has no seed (no ROI 1 when it was made). Select an ROI, make the map again, then Redo projection.';
            else
                why = '';
                ok = true;
            end
            % Notes, not refusals
            if ~isempty(snap.video_normalisation) && ~any(snap.video_normalisation == [1 2 3 4 6])
                notes{end + 1} = sprintf(['The video''s normalisation (%d) has no 3D counterpart; the 3D video ' ...
                    'uses local normalisation.'], snap.video_normalisation);
            end
            if ~isempty(snap.maps.apd) && isfield(snap.maps.apd, 'why') && ~isempty(snap.maps.apd.why)
                notes{end + 1} = snap.maps.apd.why;
            end
            if ~isempty(snap.cv) && snap.cv.stale
                notes{end + 1} = ['3D CV not made: ' snap.cv.stale_why];
            end
            more = snap.notes;
            if ischar(more), more = {more}; end
            if iscell(more), notes = [notes(:); more(:)]'; end
        end

        function sha = write(dir, snap)
            %% om_recipe.json and om_recipe_masks.mat in dir; sha256 of the JSON
            if exist(dir, 'dir') ~= 7, mkdir(dir); end
            [snap, M] = rabbit_om_recipe.split_arrays(snap);
            txt = jsonencode(snap, 'PrettyPrint', true);
            bytes = unicode2native(txt, 'UTF-8');
            f = fullfile(dir, rabbit_om_recipe.JSON_FILE);
            tmp = [f '.tmp'];
            fid = fopen(tmp, 'w');
            if fid < 0, error('rabbit_om_recipe:write', 'Cannot write %s.', tmp); end
            fwrite(fid, bytes, 'uint8');
            fclose(fid);
            fm = fullfile(dir, rabbit_om_recipe.MASKS_FILE);
            save([fm '.tmp.mat'], '-struct', 'M', '-v7');
            movefile([fm '.tmp.mat'], fm, 'f');
            movefile(tmp, f, 'f');
            sha = rabbit_om_recipe.sha_bytes(bytes);
        end

        function snap = read(dir)
            %% The snapshot written by write()
            snap = jsondecode(fileread(fullfile(dir, rabbit_om_recipe.JSON_FILE)));
            fm = fullfile(dir, rabbit_om_recipe.MASKS_FILE);
            M = struct();
            if exist(fm, 'file') == 2, M = load(fm); end
            snap = rabbit_om_recipe.join_arrays(snap, M);
        end

        function key = key(snap, part)
            %% sha256 (hex) of what one part of the 3D results depends on in the recipe
            % parts: source, operator, series_act, series_apd, activation,
            % apd, cv, video; display (the colour limits) is in no other key
            key = rabbit_om_recipe.sha_text(rabbit_om_recipe.canon(rabbit_om_recipe.key_content(snap, part)));
        end

        %% Rows and Views

        function row = row_of_view(k, roi_rows)
            %% The ROI row of View k (roi_rows: View number per row, names, or a regions payload)
            rv = rabbit_om_recipe.row_views(roi_rows);
            row = arrayfun(@(v) rabbit_om_recipe.first_or_nan(find(rv == v, 1)), k);
        end

        function k = view_of_row(row, roi_rows)
            %% The View number of ROI row row
            rv = rabbit_om_recipe.row_views(roi_rows);
            k = rv(row);
        end

        function rv = row_views(roi_rows)
            %% View number per ROI row from numbers, names ('View2', 'view2') or a regions payload (view_order)
            if isstruct(roi_rows)
                rv = rabbit_rhythm_reproject.row_views_of(roi_rows);
            elseif isnumeric(roi_rows)
                rv = double(roi_rows(:)');
            else
                if ischar(roi_rows) || isstring(roi_rows), roi_rows = strtrim(strsplit(char(roi_rows), ';')); end
                rv = cellfun(@(v) str2double(regexprep(char(v), '^view', '', 'ignorecase')), cellstr(roi_rows(:)'));
            end
        end

        function rv = row_views_of_bounds(bounds)
            %% View number per ROI row: the rank of the region's first column (View1 = leftmost)
            n = size(bounds, 1);
            rv = [];
            if n == 0 || size(bounds, 2) < 2, return; end
            [~, order] = sort(bounds(:, 2));
            rv = zeros(1, n);
            rv(order) = 1:n;
        end

        %% Source pixels

        function px = source_px(mask, geo, frame_hw, split)
            %% A canvas mask (any binning) as source linear indices, one cell per ROI row
            % mask: logical on the regions' canvas or a binned copy of it;
            % frame_hw: one loaded frame's size; split: canvas_split(geo)
            if nargin < 4 || isempty(split), split = rabbit_om_recipe.canvas_split(geo); end
            H = geo.canvas_hw_unbinned(1);
            W = geo.canvas_hw_unbinned(2);
            full = rabbit_rhythm_reproject.unbin_canvas(logical(mask), H, W);
            if ~isequal(size(full), [H W])
                error('rabbit_om_recipe:MaskSize', 'A %dx%d mask is not the %dx%d canvas or a binned copy of it.', ...
                    size(mask, 1), size(mask, 2), H, W);
            end
            b = geo.region_bounds_src;
            px = cell(1, numel(split));
            for j = 1:numel(split)
                V = split{j};
                [rr, cc] = find(full(V));
                px{j} = uint32(sub2ind(frame_hw, b(j, 1) + rr - 1, b(j, 2) + cc - 1));
                px{j} = sort(px{j}(:));
            end
        end

        function split = canvas_split(geo)
            %% Each ROI row's View as canvas linear indices, in source orientation (split_canvas)
            H = geo.canvas_hw_unbinned(1);
            W = geo.canvas_hw_unbinned(2);
            idx = reshape(1:H * W, H, W);
            order = [];
            if isfield(geo, 'canvas_order'), order = geo.canvas_order; end
            views = rabbit_rhythm_reproject.split_canvas(idx, geo.region_bounds_src, geo.rotation, order);
            split = views(:)';
            b = geo.region_bounds_src;
            for j = 1:numel(split)
                want = [b(j, 3) - b(j, 1) + 1, b(j, 4) - b(j, 2) + 1];
                if ~isequal(size(split{j}), want)
                    error('rabbit_om_recipe:Split', 'ROI row %d: View size %s, region size %s.', j, mat2str(size(split{j})), mat2str(want));
                end
            end
        end
    end

    methods (Static, Access = private)

        %% The recipe

        function r = empty_recipe()
            r = struct('schema', rabbit_om_recipe.SCHEMA, 'source', [], 'geometry', [], 'steps', [], 'beats', [], ...
                'undo_crossed_average', false, 'lineage_broken', false, 'maps', rabbit_om_recipe.empty_register(), ...
                'cv', [], 'capture_errors', {{}});
            r.steps = rabbit_om_recipe.empty_steps();
        end

        function s = empty_steps()
            s = struct('step', {}, 'params', {}, 'binning_before', {}, 'binning', {}, 'canvas_hw', {}, 'fps', {}, ...
                'n_frames', {}, 'on_average', {});
        end

        function L = empty_lineage()
            L = struct('steps', rabbit_om_recipe.empty_steps(), 'beats', [], 'undo_crossed_average', false, ...
                'lineage_broken', false);
        end

        function L = lineage_of(r)
            L = struct('steps', r.steps, 'beats', r.beats, 'undo_crossed_average', r.undo_crossed_average, ...
                'lineage_broken', r.lineage_broken);
        end

        function r = with_lineage(r, L)
            r.steps = L.steps;
            if isempty(r.steps), r.steps = rabbit_om_recipe.empty_steps(); end
            r.beats = L.beats;
            r.undo_crossed_average = logical(L.undo_crossed_average);
            r.lineage_broken = logical(L.lineage_broken);
        end

        function r = current(app)
            %% The recipe; one with no source when the recording was loaded without it (an older workspace)
            r = [];
            if isfield(app.processed_data, 'om_recipe'), r = app.processed_data.om_recipe; end
            if isempty(r) || ~isstruct(r)
                r = rabbit_om_recipe.empty_recipe();
            end
        end

        function capture_error(app, where, me)
            %% A step that could not be recorded: kept (check refuses), never stops the app
            msg = sprintf('%s: %s', where, me.message);
            warning('rabbit_om_recipe:Capture', 'Recipe not recorded (%s).', msg);
            try
                r = rabbit_om_recipe.current(app);
                r.capture_errors{end + 1} = msg;
                app.processed_data.om_recipe = r;
            catch
            end
        end

        function n = n_steps(steps, name)
            n = 0;
            if ~isempty(steps), n = sum(strcmp({steps.step}, name)); end
        end

        function s = last_of(steps, name)
            s = [];
            if isempty(steps), return; end
            k = find(strcmp({steps.step}, name), 1, 'last');
            if ~isempty(k), s = steps(k); end
        end

        function b = binning_of(app)
            b = 1;
            if isfield(app.processed_data, 'binning') && isscalar(app.processed_data.binning) && app.processed_data.binning > 0
                b = double(app.processed_data.binning);
            end
        end

        function m = finite_mask(x)
            %% Inside = finite and not 0 (masks are NaN or 0 outside)
            m = isfinite(x) & x ~= 0;
        end

        function src = source_of(app, info)
            %% The file as loaded
            if nargin < 2 || isempty(info), info = struct(); end
            f = fullfile(char(app.file_info.path), char(app.file_info.file));
            src = struct('file', f, 'type', lower(char(app.file_info.type)), 'bytes', NaN, 'mtime', '', ...
                'frame1_sha', '', 'fps_file', double(app.data.fps), 'n_frames_file', NaN, 'first_loaded', 1, ...
                'n_loaded', double(size(app.data.image_stack, 3)), 'range_type', [], 'rows_flipped', false, ...
                'polarity_flipped', false, 'polarity_max', NaN, 'polarity_how', '', 'header', struct());
            d = dir(f);
            if ~isempty(d)
                src.bytes = double(d(1).bytes);
                src.mtime = datestr(d(1).datenum, 'yyyy-mm-ddTHH:MM:SS'); %#ok<DATST>
            end
            if ~isempty(app.data.image_stack)
                src.frame1_sha = rabbit_cv_map.map_hash(app.data.image_stack(:, :, 1));
            end
            if isfield(info, 'range') && ~isempty(info.range)
                src.first_loaded = double(info.range(1));
            end
            if isfield(info, 'range_type'), src.range_type = double(info.range_type); end
            if isfield(info, 'rows_flipped'), src.rows_flipped = logical(info.rows_flipped); end
            if isfield(info, 'polarity_flipped') && info.polarity_flipped
                src.polarity_flipped = true;
                src.polarity_how = 'corner pixel above 0.8 of the maximum: max - x (check_inversion)';
                % The maximum of the stack as loaded, before the flip (max - x needs it to read the file again)
                if isfield(info, 'polarity_max') && isscalar(info.polarity_max) && isfinite(info.polarity_max)
                    src.polarity_max = double(info.polarity_max);
                else
                    error('rabbit_om_recipe:Polarity', ['The data were inverted at load, but the maximum used ' ...
                        'was not passed, so the file cannot be read again the same way.']);
                end
            end
            src.n_frames_file = src.n_loaded;
            if isfield(app.data, 'n_frames_full') && ~isempty(app.data.n_frames_full)
                src.n_frames_file = double(app.data.n_frames_full);
            end
            if strcmp(src.type, '.fits')
                try
                    kw = fitsinfo(f).PrimaryData.Keywords;
                    for name = {'ESHTMODE', 'EXPOSURE', 'KCT', 'HBIN', 'VBIN', 'HEAD'}
                        i = find(strcmp(kw(:, 1), name{1}), 1);
                        if ~isempty(i), src.header.(name{1}) = kw{i, 2}; end
                    end
                    i = find(strcmp(kw(:, 1), 'NAXIS3'), 1);
                    if ~isempty(i) && ~isempty(info.range), src.n_frames_file = double(kw{i, 2}); end
                catch
                end
            end
        end

        %% The maps' register

        function g = empty_register()
            g = struct('entries', {{}}, 'current', 0, 'previous', 0, 'act_kept', 0, 'apd', 0, 'next_id', 1);
        end

        function e = entry_of(g, id)
            e = [];
            for i = 1:numel(g.entries)
                if g.entries{i}.id == id, e = g.entries{i}; return; end
            end
        end

        function tf = is_activation_entry(e)
            tf = ~isempty(e) && any(strcmp(e.type, {'activation time', ''}));
        end

        function [act, apd] = run_maps(g)
            %% The activation map a run takes (shown, else kept) and the APD map
            cur = rabbit_om_recipe.entry_of(g, g.current);
            if rabbit_om_recipe.is_activation_entry(cur)
                act = cur;
            else
                act = rabbit_om_recipe.entry_of(g, g.act_kept);
            end
            apd = rabbit_om_recipe.entry_of(g, g.apd);
        end

        function [g, e] = new_entry(g, e)
            e.id = g.next_id;
            g.next_id = g.next_id + 1;
            g.entries{end + 1} = e;
            g.current = e.id;
        end

        function r = register_step(app, r, s)
            %% The maps' register after one step
            g = r.maps;
            switch s.step
                case 'generate_map'
                    cur = rabbit_om_recipe.entry_of(g, g.current);
                    e = struct('id', 0, 'type', s.params.map_type, 'source', s.params.source, 'params', s.params, ...
                        'steps', r.steps, 'beats', r.beats, 'undo_crossed_average', r.undo_crossed_average, ...
                        'lineage_broken', r.lineage_broken, 'map_sha', rabbit_om_recipe.map_sha(app), ...
                        'mode_filters', [], 'new_zero_ms', 0);
                    % As rabbit_apd_map.keep: an activation map replaced by
                    % another kind is kept; a new activation map drops it
                    if rabbit_om_recipe.is_activation_entry(e)
                        g.act_kept = 0;
                    elseif rabbit_om_recipe.is_activation_entry(cur)
                        g.act_kept = cur.id;
                    end
                    [g, e] = rabbit_om_recipe.new_entry(g, e);
                    if strcmp(e.type, 'apd'), g.apd = e.id; end
                    % The map's id goes in the step too
                    r.steps(end).params.id = e.id;
                    g.entries{end}.steps(end).params.id = e.id;
                case 'new_zero'
                    cur = rabbit_om_recipe.entry_of(g, g.current);
                    if rabbit_om_recipe.is_activation_entry(cur)
                        cur.new_zero_ms = cur.new_zero_ms + s.params.ms;
                        cur.map_sha = rabbit_om_recipe.map_sha(app);
                        g = rabbit_om_recipe.new_entry(g, cur);
                    end
                case 'map_filter'
                    g.previous = g.current;
                case 'map_filter_mode'
                    cur = rabbit_om_recipe.entry_of(g, g.current);
                    if ~isempty(cur)
                        cur.mode_filters(end + 1) = s.params.n;
                        cur.map_sha = rabbit_om_recipe.map_sha(app);
                        [g, cur] = rabbit_om_recipe.new_entry(g, cur);
                        if strcmp(cur.type, 'apd'), g.apd = cur.id; end % as rabbit_apd_map.follow
                    end
                case 'undo_filtering_map'
                    [g.current, g.previous] = deal(g.previous, g.current);
                    cur = rabbit_om_recipe.entry_of(g, g.current);
                    if ~isempty(cur) && strcmp(cur.type, 'apd'), g.apd = cur.id; end
            end
            r.maps = g;
        end

        function h = map_sha(app)
            h = '';
            try
                h = rabbit_cv_map.map_hash(app.processed_data.activation_map);
            catch
            end
        end

        function p = map_params(app, ctx)
            %% Generate map's record, from the app's controls and the context of the map just made
            % ctx: source ('maps', 'traces', 'beat_by_beat'), and for
            % 'maps' activation_times, time, index_shift, act_min_ms
            src = 'maps';
            if isfield(ctx, 'source'), src = char(ctx.source); end
            p = struct('id', 0, 'source', src, 'map_type', 'activation time', 'map_type_code', 1, 'method', '', ...
                'method_code', [], 'percent', [], 'interp_factor', [], 'apd_percent', [], 'rmp_method', '', ...
                'rmp_code', [], 'seed_rc_binned', [], 'seed_canvas_idx', [], 'b', rabbit_om_recipe.binning_of(app), ...
                'act2d_at_seed', NaN, 'index_shift', [], 'index_shift_s', [], 'zero_offset_ms', 0, 'zero', [], ...
                'canvas_hw', []);
            try
                p.canvas_hw = double([app.processed_data.height, app.processed_data.width]);
            catch
            end
            switch src
                case 'maps'
                    tc = str2double(app.maptype.Value);
                    p.map_type = lower(app.maptype.Items{tc});
                    p.map_type_code = tc;
                    mc = str2double(app.mapmethod.Value);
                    p.method = lower(app.mapmethod.Items{mc});
                    p.method_code = mc;
                    p.percent = double(app.mappercentage.Value);
                    if any(mc == [3 4]), p.interp_factor = 10; end
                    p.apd_percent = double(app.apdpercentage.Value);
                    rc = str2double(app.rmpmethod.Value);
                    p.rmp_method = lower(char(app.rmpmethod.Items{rc}));
                    p.rmp_code = rc;
                case 'traces'
                    p.method = 'traces';
                case 'beat_by_beat'
                    p.method = 'cross-correlation, beat by beat';
            end
            % Seed: ROI 1's centre pixel, as Generate map takes it
            try
                m = double(rabbit_om_recipe.finite_mask(app.display.ROI_mask{1}));
                props = regionprops(m);
                c = props(1).Centroid;
                p.seed_rc_binned = [floor(c(2)), floor(c(1))];
                p.seed_canvas_idx = sub2ind(size(m), p.seed_rc_binned(1), p.seed_rc_binned(2));
            catch
            end
            if isfield(ctx, 'activation_times') && ~isempty(p.seed_rc_binned)
                a = ctx.activation_times;
                if all(p.seed_rc_binned <= [size(a, 1), size(a, 2)]), p.act2d_at_seed = double(a(p.seed_rc_binned(1), p.seed_rc_binned(2))); end
            end
            % Where 0 of the map is on the averaged beat's time axis (ms)
            if strcmp(src, 'maps')
                switch p.method_code
                    case 3
                        if isfield(ctx, 'index_shift') && ~isempty(ctx.index_shift)
                            p.index_shift = double(ctx.index_shift);
                            t = ctx.time;
                            if p.index_shift >= 1 && p.index_shift <= numel(t)
                                p.index_shift_s = double(t(p.index_shift));
                            else
                                p.index_shift_s = (p.index_shift - 1) / double(app.data.fps);
                            end
                            p.zero_offset_ms = 1000 * p.index_shift_s;
                        end
                    case 4
                        if isfield(ctx, 'act_min_ms') && ~isempty(ctx.act_min_ms), p.zero_offset_ms = double(ctx.act_min_ms); end
                end
            end
            if strcmp(p.map_type, 'activation time')
                p.zero = rabbit_activation_zero.of(app);
            end
        end

        function p = cv_params(app, r, ctx)
            %% The CV map's record: settings, outlier window, the 2D median pixel size, the map it was made from
            p = struct('CV_settings', [], 'outlier_on', false, 'outlier_test', '', 'outlier_window_px', [], ...
                's_med_mm', [], 'from_map_id', [], 'method', '');
            try
                p.CV_settings = app.processed_data.CV_settings;
            catch
            end
            try
                p.outlier_on = app.CVoutlierexclusion.Value == 1;
                p.method = char(app.CV_method.Value);
                p.outlier_test = rabbit_cv_map.outlier_test(app);
            catch
            end
            if isfield(ctx, 'dxy') && ~isempty(ctx.dxy), p.outlier_window_px = double(ctx.dxy); end
            if isfield(ctx, 'pixel_um') && ~isempty(ctx.pixel_um)
                S = ctx.pixel_um;
                s = median(S(ctx.pixel_view > 0), 'omitnan'); % as rabbit_cv_map.outlier_window
                if ~isfinite(s), s = median(S(:), 'omitnan'); end
                p.s_med_mm = double(s) / 1000;
            end
            act = rabbit_om_recipe.run_maps(r.maps);
            if ~isempty(act), p.from_map_id = act.id; end
        end

        %% Snapshot parts

        function snap = empty_snapshot()
            snap = struct('schema', rabbit_om_recipe.SCHEMA, 'status', '', 'app_commit', '', 'made', '', ...
                'source', [], 'frames', [], 'geometry', [], 'pixel_um_views', [], 'pixel_order', 'View1..View4', ...
                'pixel_source', {{}}, 'binning_final', 1, 'lineage', [], 'steps', [], 'beats', [], 'roi', [], ...
                'maps', struct('activation', [], 'apd', [], 'mode_filter', struct('activation', [], 'apd', [])), ...
                'seed', struct('activation', [], 'apd', []), 'keep', [], 'cv', [], 'video_normalisation', [], ...
                'limits', [], 'capture_errors', {{}}, 'notes', {{}}, 'keys', []);
        end

        function [v, src] = pixel_sizes(app)
            %% The 2D pixel size per View at binning 1 (um, View1..View4) and where it came from (cross-check only)
            v = [];
            src = {};
            try
                [v, src] = rabbit_calibration_scale.views(app);
                v = double(v) / rabbit_om_recipe.binning_of(app);
                src = cellstr(src);
            catch
            end
        end

        function [steps, idx] = frames_and_steps(steps, n_loaded)
            %% The frames the chain starts from; a clip moves to the source when only pointwise steps precede it
            idx = 1:n_loaded;
            pointwise = true; % every processing step so far is pointwise in time (or a moved clip)
            for k = 1:numel(steps)
                steps(k).params = rabbit_om_recipe.without_mask(steps(k).params);
                s = steps(k).step;
                if strcmp(s, 'clip')
                    steps(k).params.moved_to_source = pointwise;
                    if pointwise
                        idx = idx(steps(k).params.first:steps(k).params.last);
                    end
                elseif ismember(s, rabbit_om_recipe.PROCESSING_STEPS) && ~ismember(s, rabbit_om_recipe.POINTWISE_STEPS)
                    pointwise = false;
                end
            end
        end

        function p = without_mask(p)
            %% An area step's mask as its sha (the mask itself is the keep record's)
            if isstruct(p) && isfield(p, 'mask')
                p.mask_n = nnz(p.mask);
                p.mask_hw = size(p.mask);
                p.mask_sha = rabbit_cv_map.map_hash(double(p.mask));
                p = rmfield(p, 'mask');
            end
        end

        function s = pre_average(steps)
            %% The processing steps before Average beats (with their params), for comparing two maps
            s = {};
            for k = 1:numel(steps)
                if strcmp(steps(k).step, 'average_beats'), break; end
                if ismember(steps(k).step, rabbit_om_recipe.PROCESSING_STEPS)
                    s{end + 1} = {steps(k).step, rabbit_om_recipe.without_mask(steps(k).params)}; %#ok<AGROW>
                end
            end
        end

        function b = beats_record(b)
            %% The beats as the snapshot keeps them (no signals)
            if ~isstruct(b), b = []; return; end
            for f = {'detect_signal', 'detect_time'}
                if isfield(b, f{1}), b = rmfield(b, f{1}); end
            end
        end

        function m = map_record(e, steps_top, map_now)
            %% One map's record; steps_top: [] = its own steps go in the record
            m = [];
            if isempty(e), return; end
            own = e.steps;
            for k = 1:numel(own)
                own(k).params = rabbit_om_recipe.without_mask(own(k).params);
            end
            on_avg = find([own.on_average] & ismember({own.step}, rabbit_om_recipe.PROCESSING_STEPS));
            m = struct('id', e.id, 'type', e.type, 'source', e.source, 'step', e.params, 'n_steps', numel(own), ...
                'last_on_average', 0, 'on_average_steps', on_avg, 'mode_filters', e.mode_filters, ...
                'new_zero_ms', e.new_zero_ms, 'zero', e.params.zero, 'zero_offset_ms', e.params.zero_offset_ms, ...
                'map_sha', e.map_sha, 'matches_app', false);
            if ~isempty(on_avg), m.last_on_average = on_avg(end); end
            if isempty(steps_top), m.steps = own; end
            if ~isempty(map_now)
                m.matches_app = strcmp(rabbit_cv_map.map_hash(map_now), e.map_sha);
            end
        end

        function s = seed_record(e, map_now, g, frame_hw, split, have_px)
            %% The seed block of a map (the b x b unbinned block of the 2D seed pixel) and its source pixels
            p = e.params;
            s = struct('rc_binned', p.seed_rc_binned, 'b', p.b, 'block', [], 'views', [], ...
                'act2d_at_seed', p.act2d_at_seed, 'fallback', []);
            if isempty(p.seed_rc_binned), return; end
            rc = p.seed_rc_binned;
            % A seed pixel without a value takes the nearest pixel that has one
            if ~isempty(map_now) && ismatrix(map_now) && isequal(size(map_now), p.canvas_hw) && ~isfinite(map_now(rc(1), rc(2)))
                [rr, cc] = find(isfinite(map_now));
                if ~isempty(rr)
                    [d, i] = min(hypot(rr - rc(1), cc - rc(2)));
                    s.fallback = struct('from', rc, 'to', [rr(i), cc(i)], 'distance_px', d);
                    rc = [rr(i), cc(i)];
                    s.rc_binned = rc;
                    s.act2d_at_seed = NaN;
                    if rabbit_om_recipe.is_activation_entry(e)
                        s.act2d_at_seed = double(map_now(rc(1), rc(2))) + e.new_zero_ms; % at the zero the map was made with
                    end
                end
            end
            p.seed_rc_binned = rc;
            s.block = rabbit_om_recipe.seed_block(p);
            if have_px
                hw = p.canvas_hw;
                if isempty(hw), hw = ceil(g.canvas_hw_unbinned / p.b); end
                m = false(hw);
                m(rc(1), rc(2)) = true;
                s.views = rabbit_om_recipe.views_record(rabbit_om_recipe.source_px(m, g, frame_hw, split), g);
            end
        end

        function blk = seed_block(p)
            %% [first_row last_row first_col last_col] of the seed's block on the unbinned canvas
            blk = [];
            if isempty(p.seed_rc_binned), return; end
            b = p.b;
            rc = p.seed_rc_binned;
            blk = [(rc(1) - 1) * b + 1, rc(1) * b, (rc(2) - 1) * b + 1, rc(2) * b];
        end

        function v = views_record(px, g)
            %% Source pixels per ROI row: row, view, n_src_px, sha, src_idx
            v = struct('row', {}, 'view', {}, 'n_src_px', {}, 'sha', {}, 'src_idx', {});
            for j = 1:numel(px)
                v(j) = struct('row', j, 'view', g.roi_rows{j}, 'n_src_px', numel(px{j}), ...
                    'sha', rabbit_cv_map.map_hash(double(px{j}(:)')), 'src_idx', px{j});
            end
        end

        function x = last_value(v)
            x = [];
            if ~isempty(v), x = v(end); end
        end

        function lim = limits_of(app)
            %% Colour limits (display only): activation, apd, cv; [] = auto
            lim = struct('activation', [], 'apd', [], 'cv', [], 'activation_auto', true, 'apd_auto', true, 'cv_auto', true);
            try
                L = rabbit_rhythm_reproject.app_display_limits(app);
                lim.activation = L.activation;
                if isfield(L, 'activation_auto'), lim.activation_auto = logical(L.activation_auto); end
                if lim.activation_auto, lim.activation = []; end
                lim.cv = L.cv;
                if isfield(L, 'cv_auto'), lim.cv_auto = logical(L.cv_auto); end
            catch
            end
            try
                if strcmp(rabbit_activation_zero.type_of(app), 'apd')
                    lo_hi = [app.lowerylimit.Value, app.upperylimit.Value];
                    lim.apd_auto = rabbit_rhythm_reproject.app_limits_are_auto(app, lo_hi);
                    if ~lim.apd_auto, lim.apd = double(lo_hi); end
                end
            catch
            end
        end

        function h = commit_of()
            %% The repository's commit ('' when not known)
            h = '';
            try
                g = fullfile(fileparts(mfilename('fullpath')), '.git');
                head = strtrim(fileread(fullfile(g, 'HEAD')));
                if startsWith(head, 'ref: ')
                    ref = strtrim(head(6:end));
                    f = fullfile(g, ref);
                    if exist(f, 'file') == 2
                        h = strtrim(fileread(f));
                    else
                        t = regexp(fileread(fullfile(g, 'packed-refs')), ['(\w{40}) ' regexptranslate('escape', ref)], 'tokens', 'once');
                        if ~isempty(t), h = t{1}; end
                    end
                else
                    h = head;
                end
            catch
            end
        end

        %% Files

        function [snap, M] = split_arrays(snap)
            %% The source pixel lists out of the snapshot (into the masks file)
            M = struct();
            for k = 1:numel(snap.roi)
                [snap.roi(k).views, M] = rabbit_om_recipe.take(snap.roi(k).views, sprintf('roi_%d', k), M);
            end
            if isstruct(snap.keep) && isfield(snap.keep, 'views')
                [snap.keep.views, M] = rabbit_om_recipe.take(snap.keep.views, 'keep', M);
            end
            for f = {'activation', 'apd'}
                s = snap.seed.(f{1});
                if isstruct(s) && isfield(s, 'views')
                    [snap.seed.(f{1}).views, M] = rabbit_om_recipe.take(s.views, ['seed_' f{1}], M);
                end
            end
        end

        function [v, M] = take(v, name, M)
            if ~isstruct(v) || ~isfield(v, 'src_idx'), return; end
            for j = 1:numel(v)
                M.(sprintf('%s_row_%d', name, j)) = uint32(v(j).src_idx);
            end
            v = rmfield(v, 'src_idx');
        end

        function snap = join_arrays(snap, M)
            %% The source pixel lists back from the masks file
            if isfield(snap, 'roi') && isstruct(snap.roi)
                for k = 1:numel(snap.roi)
                    snap.roi(k).views = rabbit_om_recipe.put(snap.roi(k).views, sprintf('roi_%d', k), M);
                end
            end
            if isfield(snap, 'keep') && isstruct(snap.keep) && isfield(snap.keep, 'views')
                snap.keep.views = rabbit_om_recipe.put(snap.keep.views, 'keep', M);
            end
            for f = {'activation', 'apd'}
                if isfield(snap, 'seed') && isstruct(snap.seed.(f{1})) && isfield(snap.seed.(f{1}), 'views')
                    snap.seed.(f{1}).views = rabbit_om_recipe.put(snap.seed.(f{1}).views, ['seed_' f{1}], M);
                end
            end
        end

        function v = put(v, name, M)
            if ~isstruct(v), return; end
            for j = 1:numel(v)
                f = sprintf('%s_row_%d', name, j);
                if isfield(M, f), v(j).src_idx = M.(f); else, v(j).src_idx = uint32([]); end
            end
        end

        %% Keys

        function K = all_keys(snap)
            K = struct();
            for p = rabbit_om_recipe.KEY_PARTS
                try
                    K.(p{1}) = rabbit_om_recipe.key(snap, p{1});
                catch
                    K.(p{1}) = '';
                end
            end
        end

        function c = key_content(snap, part)
            %% What a part depends on (the recipe side of the chain a part is rebuilt from)
            g = @(s, f) rabbit_om_recipe.field_or(s, f);
            switch part
                case 'source'
                    src = g(snap, 'source');
                    if isstruct(src)
                        src = rmfield(src, intersect(fieldnames(src), {'header', 'fps_file', 'n_frames_file', 'range_type'}));
                    end
                    c = {'source', g(snap, 'status'), src, g(g(snap, 'frames'), 'start_idx')};
                case 'operator'
                    c = {'operator', rabbit_om_recipe.key_content(snap, 'source'), g(snap, 'geometry'), ...
                        rabbit_om_recipe.view_shas(g(g(snap, 'keep'), 'views'))};
                case 'projection'
                    act = g(g(snap, 'maps'), 'activation');
                    c = {'projection', rabbit_om_recipe.key_content(snap, 'operator'), ...
                        rabbit_om_recipe.processing(g(snap, 'steps'), 'pre'), g(snap, 'beats'), ...
                        rabbit_om_recipe.gen_params(act), rabbit_om_recipe.seed_key(g(g(snap, 'seed'), 'activation'))};
                case 'series_act'
                    act = g(g(snap, 'maps'), 'activation');
                    c = {'series_act', rabbit_om_recipe.key_content(snap, 'projection'), ...
                        rabbit_om_recipe.on_average(g(snap, 'steps'), g(act, 'last_on_average')), rabbit_om_recipe.roi_key(snap)};
                case 'series_apd'
                    apd = g(g(snap, 'maps'), 'apd');
                    st = g(apd, 'steps');
                    c = {'series_apd', rabbit_om_recipe.key_content(snap, 'projection'), ...
                        rabbit_om_recipe.processing(st, 'pre'), rabbit_om_recipe.on_average(st, g(apd, 'last_on_average')), ...
                        rabbit_om_recipe.roi_key(snap)};
                case 'activation'
                    act = g(g(snap, 'maps'), 'activation');
                    c = {'activation', rabbit_om_recipe.key_content(snap, 'series_act'), rabbit_om_recipe.gen_params(act), ...
                        g(act, 'zero'), g(act, 'new_zero_ms'), g(act, 'zero_offset_ms'), g(act, 'mode_filters'), ...
                        rabbit_om_recipe.seed_key(g(g(snap, 'seed'), 'activation'))};
                case 'apd'
                    apd = g(g(snap, 'maps'), 'apd');
                    c = {'apd', rabbit_om_recipe.key_content(snap, 'series_apd'), rabbit_om_recipe.gen_params(apd), ...
                        g(g(apd, 'step'), 'apd_percent'), g(g(apd, 'step'), 'rmp_method'), g(apd, 'mode_filters'), ...
                        rabbit_om_recipe.seed_key(g(g(snap, 'seed'), 'apd'))};
                case 'cv'
                    c = {'cv', rabbit_om_recipe.key_content(snap, 'activation'), g(snap, 'cv')};
                case 'video'
                    c = {'video', rabbit_om_recipe.key_content(snap, 'series_act'), g(snap, 'video_normalisation')};
                case 'display'
                    c = {'display', g(snap, 'limits')};
                otherwise
                    error('rabbit_om_recipe:Part', 'No key part ''%s''.', part);
            end
        end

        function c = processing(steps, which)
            %% The processing steps before Average beats ('pre'), with the beats step itself
            c = {};
            if ~isstruct(steps), return; end
            for k = 1:numel(steps)
                s = steps(k);
                if ~ismember(s.step, rabbit_om_recipe.PROCESSING_STEPS), continue; end
                if strcmp(which, 'pre') && rabbit_om_recipe.truthy(s.on_average), continue; end
                c{end + 1} = {s.step, rabbit_om_recipe.without_mask(s.params), s.binning_before}; %#ok<AGROW>
            end
        end

        function c = on_average(steps, last)
            %% The processing steps after Average beats in force for a map (up to its last one)
            c = {};
            if ~isstruct(steps) || isempty(last) || last < 1, return; end
            for k = 1:min(last, numel(steps))
                s = steps(k);
                if rabbit_om_recipe.truthy(s.on_average) && ismember(s.step, rabbit_om_recipe.PROCESSING_STEPS)
                    c{end + 1} = {s.step, s.params, s.binning_before}; %#ok<AGROW>
                end
            end
        end

        function c = gen_params(m)
            %% A map's own processing choices (what its Generate map was made with)
            c = [];
            s = rabbit_om_recipe.field_or(m, 'step');
            if ~isstruct(s), return; end
            c = {s.source, s.map_type, s.method, s.percent, s.interp_factor, s.rmp_method, s.b};
        end

        function c = seed_key(s)
            c = [];
            if ~isstruct(s), return; end
            c = {s.rc_binned, s.b, s.act2d_at_seed, rabbit_om_recipe.view_shas(s.views)};
        end

        function c = roi_key(snap)
            c = {};
            roi = rabbit_om_recipe.field_or(snap, 'roi');
            if ~isstruct(roi), return; end
            for k = 1:numel(roi)
                c{end + 1} = rabbit_om_recipe.view_shas(roi(k).views); %#ok<AGROW>
            end
        end

        function c = view_shas(v)
            c = {};
            if ~isstruct(v), return; end
            for j = 1:numel(v)
                c{end + 1} = {v(j).n_src_px, v(j).sha}; %#ok<AGROW>
            end
        end

        function tf = truthy(x)
            tf = ~isempty(x) && all(logical(x(:)));
        end

        function v = field_or(s, f)
            v = [];
            if isstruct(s) && isscalar(s) && isfield(s, f), v = s.(f); end
        end

        function t = canon(x)
            %% Canonical text of a value, the same before and after a JSON round trip
            % Numbers %.17g in row-major order (shape not kept), logical as
            % numbers, NaN and empty as null, cells and arrays flattened,
            % struct fields sorted (KEY_SKIP left out)
            if isempty(x)
                t = 'n';
            elseif isstruct(x)
                parts = cell(1, numel(x));
                f = sort(setdiff(fieldnames(x), rabbit_om_recipe.KEY_SKIP));
                for i = 1:numel(x)
                    q = cell(1, numel(f));
                    for j = 1:numel(f)
                        q{j} = [f{j} ':' rabbit_om_recipe.canon(x(i).(f{j}))];
                    end
                    parts{i} = ['{' strjoin(q, ';') '}'];
                end
                if isscalar(x), t = parts{1}; else, t = ['[' strjoin(parts, ',') ']']; end
            elseif iscell(x)
                % A JSON array of one value reads back as that value
                q = cellfun(@rabbit_om_recipe.canon, x(:)', 'UniformOutput', false);
                if isscalar(q), t = q{1}; else, t = ['[' strjoin(q, ',') ']']; end
            elseif ischar(x) || isstring(x)
                s = char(x);
                t = sprintf('s%d:%s', numel(s), s);
            elseif isnumeric(x) || islogical(x)
                if ismatrix(x), x = x.'; end
                v = double(x(:)');
                if isscalar(v) && isnan(v)
                    t = 'n';
                    return;
                end
                t = sprintf('%.17g,', v);
                t = regexprep(t(1:end - 1), 'NaN', 'n');
                if numel(v) > 1, t = ['[' t ']']; end
            else
                t = ['?' class(x)];
            end
        end

        function h = sha_text(t)
            h = rabbit_om_recipe.sha_bytes(unicode2native(t, 'UTF-8'));
        end

        function h = sha_bytes(u8)
            md = java.security.MessageDigest.getInstance('SHA-256');
            md.update(uint8(u8(:)));
            h = lower(reshape(dec2hex(typecast(md.digest(), 'uint8'))', 1, []));
        end

        function x = first_or_nan(x)
            if isempty(x), x = NaN; end
        end
    end
end
