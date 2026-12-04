classdef rabbit_apd_map
    %% The APD map beside the activation map, for a reconstruction run
    % Collin Snitchler
    % 03.12.2026
    % Purpose: Generate map shows every map type in activation_map. An APD
    %          map (Type APD) is also kept as processed_data.apd_map with its
    %          record (processed_data.apd_record: APD %, map and RMP
    %          methods, size, recording), and the activation map it
    %          replaced as processed_data.activation_kept (map, zero record,
    %          maximum, Y limits), so a run projects both. A run takes the
    %          activation map shown when it is one, else the one kept.
    % Record:  apd_record = struct('apd_percent', 'map_method', 'rmp_method',
    %          'units' ('ms'), 'size' [rows cols], 'recording' (file name))

    methods (Static)

        function keep(app, new_type)
            %% Before Generate map replaces the map with one of Type new_type (1 = activation time)
            % An activation map about to be replaced by another kind is
            % kept with its zero record, maximum and Y limits; a new
            % activation map makes the kept one obsolete.
            if new_type == 1
                rabbit_apd_map.drop_kept(app);
                return;
            end
            map = [];
            if isfield(app.processed_data, 'activation_map'), map = app.processed_data.activation_map; end
            if isempty(map) || ~ismatrix(map) || ~rabbit_activation_zero.is_activation(app)
                return;   % no activation map shown: an earlier kept one stays
            end
            lim = [];
            auto = false;
            try
                lim = [app.lowerylimit.Value, app.upperylimit.Value];
                auto = rabbit_rhythm_reproject.app_limits_are_auto(app, lim);
            catch
            end
            mx = NaN;
            if isfield(app.processed_data, 'activation_max'), mx = app.processed_data.activation_max; end
            app.processed_data.activation_kept = struct('map', map, 'zero', rabbit_activation_zero.of(app), ...
                'max', mx, 'limits', lim, 'limits_auto', auto);
        end

        function drop_kept(app)
            %% No kept activation map
            if isfield(app.processed_data, 'activation_kept')
                app.processed_data = rmfield(app.processed_data, 'activation_kept');
            end
        end

        function store(app, apd, pct, map_method, rmp_method)
            %% An APD map just made (pct %), with the methods it was made with
            rec = struct('apd_percent', double(pct), 'map_method', char(map_method), ...
                'rmp_method', char(rmp_method), 'units', 'ms', 'size', size(apd), ...
                'recording', rabbit_apd_map.recording(app));
            app.processed_data.apd_map = apd;
            app.processed_data.apd_record = rec;
        end

        function follow(app)
            %% After a map filter or Undo filtering: an APD map shown is the APD map kept
            if strcmp(rabbit_activation_zero.type_of(app), 'apd') && isfield(app.processed_data, 'apd_record') && ...
                    isstruct(app.processed_data.apd_record)
                app.processed_data.apd_map = app.processed_data.activation_map;
                app.processed_data.apd_record.size = size(app.processed_data.activation_map);
            end
        end

        function [map, zero, lim] = activation_of(app)
            %% The activation map for a run: the one shown when it is one, else the one kept ([] when none)
            % zero: its rabbit_activation_zero record; lim: its colour
            % range as app_display_limits gives it (activation, activation_auto)
            map = [];
            zero = [];
            lim = struct('activation', [], 'activation_auto', false);
            if rabbit_activation_zero.is_activation(app)
                map = app.processed_data.activation_map;
                zero = rabbit_activation_zero.of(app);
                try
                    lim.activation = [app.lowerylimit.Value, app.upperylimit.Value];
                    lim.activation_auto = rabbit_rhythm_reproject.app_limits_are_auto(app, lim.activation);
                catch
                end
            elseif isfield(app.processed_data, 'activation_kept') && isstruct(app.processed_data.activation_kept)
                k = app.processed_data.activation_kept;
                map = k.map;
                zero = rabbit_activation_zero.check(k.zero);
                lim.activation = k.limits;
                lim.activation_auto = logical(k.limits_auto);
            end
        end

        function [apd, rec, why] = apd_of(app, act_map)
            %% The APD map for a run beside the activation map act_map; [] when none
            % why: '' with no APD map; a reason when there is one but it
            % does not belong to act_map's canvas or to the recording loaded
            apd = [];
            rec = [];
            why = '';
            if ~isfield(app.processed_data, 'apd_map') || isempty(app.processed_data.apd_map) || ...
                    ~isfield(app.processed_data, 'apd_record') || ~isstruct(app.processed_data.apd_record)
                return;
            end
            a = app.processed_data.apd_map;
            r = app.processed_data.apd_record;
            if ~isequal(size(a), size(act_map)) || ~strcmp(char(r.recording), rabbit_apd_map.recording(app))
                why = 'APD not projected: made on another canvas or recording; make it again.';
                return;
            end
            if ~any(isfinite(a(:)))
                why = 'APD not projected: the APD map has no values.';
                return;
            end
            apd = a;
            rec = r;
        end

        function n = recording(app)
            %% The recording loaded (its file name), '' when none
            n = '';
            try
                n = char(app.file_info.name);
            catch
            end
        end
    end
end
