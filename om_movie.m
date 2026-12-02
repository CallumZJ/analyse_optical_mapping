classdef om_movie
    %% Save movie: the recording as the Viewing tab shows it, as an MP4 or AVI file
    % Collin Snitchler
    % 02.12.2026
    % Inputs: app (the Viewing tab's Save movie button), name_for (next free file name)
    % Outputs: <recording>_movie_<start>-<end>_<n>.mp4/.avi (start, end in ms)
    %          in the Save to folder, and its log file
    % Each frame is drawn as the main view draws it, with the time at the
    % bottom when insertText (Computer Vision Toolbox) is installed.

    properties (Constant)
        TITLE = 'Save movie'
    end

    methods (Static)

        function [ok, movie_file] = save(app, name_for)
            %% Ask for the format, write the movie and its log file
            % name_for(name, extension): the next free name in the Save to folder
            % ok false when nothing was saved; the reason is shown
            ok = false;
            movie_file = '';
            fig = app.opticalmappingUIFigure;
            stack = om_movie.shown_stack(app);
            if isempty(stack)
                uialert(fig, 'Load a recording first: there is no movie to save.', om_movie.TITLE);
                return;
            end
            formats = om_movie.formats();
            if isscalar(formats)
                note = ' (MP4 cannot be written by MATLAB on this computer.)';
            else
                note = '';
            end
            n = om_movie.n_frames(stack);
            choice = uiconfirm(fig, sprintf(['Save the %d frames as shown (colour map, saturation, time) as ' ...
                'a movie in the Save to folder?%s'], n, note), om_movie.TITLE, ...
                'Options', [formats, {'Cancel'}], 'DefaultOption', 1, 'CancelOption', numel(formats) + 1);
            if strcmp(choice, 'Cancel')
                return;
            end
            if strcmp(choice, 'MP4')
                ext = '.mp4'; profile = 'MPEG-4';
            else
                ext = '.avi'; profile = 'Motion JPEG AVI';
            end
            fps = app.data.fps;
            first = max(1, app.processed_data.frame_range(1));   % 0 when the whole recording was loaded
            stem = sprintf('movie_%d-%d', round(1000*(first - 1)/fps), round(1000*(first - 1 + n - 1)/fps));   % ms
            movie_file = name_for(stem, ext);
            [ok, why, stamped] = om_movie.write(app, stack, movie_file, profile);
            if ~ok
                if ~isempty(why)
                    uialert(fig, why, om_movie.TITLE);
                end
                movie_file = '';
                return;
            end
            log_file = name_for(['log_file_' stem], '.dat');
            app.save_log_file(log_file);
            words = sprintf('Movie saved: %s (%d frames, %s fps)', movie_file, n, num2str(app.display.fps));
            if ~stamped
                words = [words ', without the time (insertText, Computer Vision Toolbox, is not installed)'];
            end
            app.history_field.Value{end + 1, 1} = words;
        end

        function names = formats()
            %% 'MP4' where this MATLAB can write MPEG-4, and 'AVI'
            names = {'AVI'};
            try
                profiles = VideoWriter.getProfiles();
                if any(strcmp({profiles.Name}, 'MPEG-4'))
                    names = {'MP4', 'AVI'};
                end
            catch
                % no profile list: AVI only
            end
        end

        function [ok, why, stamped] = write(app, stack, movie_file, profile)
            %% Write every frame of stack, as shown, to movie_file
            % why: '' after Cancel (nothing is said), else the reason
            ok = false;
            why = '';
            stamped = om_movie.can_stamp();
            n = om_movie.n_frames(stack);
            [lo, hi] = om_movie.colour_limits(app, stack);
            cmap = app.display.colour_map;
            fps = app.data.fps;
            first = max(1, app.processed_data.frame_range(1));   % 0 when the whole recording was loaded
            dlg = uiprogressdlg(app.opticalmappingUIFigure, 'Title', om_movie.TITLE, ...
                'Message', sprintf('Writing frame 1 of %d', n), 'Value', 0, 'Cancelable', 'on');
            closer = onCleanup(@() close(dlg));
            writer = [];
            try
                writer = VideoWriter(movie_file, profile);
                writer.FrameRate = app.display.fps;
                writer.Quality = 95;
                open(writer);
                for k = 1:n
                    if dlg.CancelRequested
                        om_movie.discard(writer, movie_file);
                        return;                                     % cancelled: nothing saved, nothing said
                    end
                    rgb = om_movie.frame_rgb(stack, k, lo, hi, cmap);
                    if stamped
                        rgb = insertText(rgb, [ceil(size(rgb, 2)/2), ceil(0.98*size(rgb, 1))], ...
                            sprintf('t = %.2f s', (first - 1 + k - 1)/fps), 'AnchorPoint', 'Center', 'FontSize', 8);
                    end
                    if strcmp(profile, 'MPEG-4')
                        rgb = om_movie.even_size(rgb);              % H.264 frames have even sizes
                    end
                    writeVideo(writer, rgb);
                    dlg.Value = k/n;
                    dlg.Message = sprintf('Writing frame %d of %d', k, n);
                end
                close(writer);
                ok = true;
            catch ME
                om_movie.discard(writer, movie_file);
                why = sprintf('The movie could not be saved: %s No file was left.', ME.message);
            end
        end

        function stack = shown_stack(app)
            %% The stack the main view shows (the normalisation in use), [] when none
            stack = [];
            try
                stack = app.processed_data.image_stack{app.display.normalisation};
            catch
            end
        end

        function n = n_frames(stack)
            %% Frames in a height x width x frames stack, or a height x width x 3 x frames (RGB) one
            if ndims(stack) == 4
                n = size(stack, 4);
            else
                n = size(stack, 3);
            end
        end

        function [lo, hi] = colour_limits(app, stack)
            %% The main view's colour limits
            % hi: the maximum (1 with global mean normalisation) times Max colour map / 100
            lo = min(stack(:), [], 'omitnan');
            if app.display.normalisation == 4
                hi = 1;
            else
                hi = max(stack(:), [], 'omitnan');
            end
            hi = hi*app.MaxColourmap.Value/100;
        end

        function rgb = frame_rgb(stack, k, lo, hi, cmap)
            %% Frame k as uint8 RGB through the colour map, as the main view shows it
            % lo and NaN -> first colour, hi and above -> last; RGB stacks (0-1) as they are
            if ndims(stack) == 4
                rgb = im2uint8(min(max(double(stack(:, :, :, k)), 0), 1));
                return;
            end
            m = size(cmap, 1);
            v = double(stack(:, :, k));
            if hi > lo
                idx = round((v - lo)./(hi - lo).*(m - 1)) + 1;
            else
                idx = ones(size(v));
            end
            idx(~isfinite(idx)) = 1;
            idx = min(max(idx, 1), m);
            rgb = im2uint8(ind2rgb(idx, cmap));
        end

        function rgb = even_size(rgb)
            %% One more row / column (a copy of the last) when the size is odd
            if mod(size(rgb, 1), 2)
                rgb(end + 1, :, :) = rgb(end, :, :);
            end
            if mod(size(rgb, 2), 2)
                rgb(:, end + 1, :) = rgb(:, end, :);
            end
        end

        function tf = can_stamp()
            %% insertText (Computer Vision Toolbox) is there
            tf = exist('insertText', 'file') == 2 || exist('insertText', 'file') == 6;
        end

        function discard(writer, movie_file)
            %% Close an unfinished movie and remove its file (this call made it)
            try
                if ~isempty(writer), close(writer); end
            catch
            end
            if isfile(movie_file)
                delete(movie_file);
            end
        end
    end
end
