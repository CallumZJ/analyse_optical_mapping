classdef chunk_counting_stack < handle
    %% Stand-in for a recording that counts how much of it is read at once
    % Collin Snitchler
    % 02.12.2026
    % For tests, in processed_data.image_stack{1}: answers size, S(:, :, frames)
    % (counting frames per read) and min / max (counted as whole-stack
    % operations), so probe_segmentation_window can show the Z-stack reads in
    % chunks. With fail_id set every read fails (e.g. out of memory)
    properties
        data                    % height x width x frames
        largest_read = 0        % most frames in one read
        frames_read = 0         % frames read in all
        whole_stack_ops = 0     % min / max over the whole stack
        fail_id = ''            % error ID every read fails with (e.g. 'MATLAB:nomem')
        fail_message = ''
    end
    methods
        function obj = chunk_counting_stack(data)
            obj.data = data;
        end
        function reset_counts(obj)
            obj.largest_read = 0; obj.frames_read = 0; obj.whole_stack_ops = 0;
        end
        function varargout = size(obj, varargin)
            [varargout{1:max(nargout, 1)}] = size(obj.data, varargin{:});
        end
        function varargout = subsref(obj, s)
            if strcmp(s(1).type, '()')
                if ~isempty(obj.fail_id)
                    error(obj.fail_id, '%s', obj.fail_message);
                end
                frames = s(1).subs{3};   % S(:, :, frames), as the window reads it
                if ischar(frames) && strcmp(frames, ':')
                    n = size(obj.data, 3);
                else
                    n = numel(frames);
                end
                obj.largest_read = max(obj.largest_read, n);
                obj.frames_read = obj.frames_read + n;
                varargout{1} = builtin('subsref', obj.data, s);
            else
                [varargout{1:nargout}] = builtin('subsref', obj, s);
            end
        end
        function m = min(obj, varargin)
            obj.whole_stack_ops = obj.whole_stack_ops + 1;
            m = min(obj.data, varargin{:});
        end
        function m = max(obj, varargin)
            obj.whole_stack_ops = obj.whole_stack_ops + 1;
            m = max(obj.data, varargin{:});
        end
    end
end
