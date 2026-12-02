classdef chunk_counting_stack < handle
    %% Stand-in for a recording that counts how much of it is read at once
    % Collin Snitchler
    % 02.12.2026
    % Test helper only. Put in processed_data.image_stack{1}: it holds a
    % real stack and answers size, S(:, :, frames) (counting the frames
    % each read takes) and min / max over time (counted as whole-stack
    % operations). probe_segmentation_window uses it to show that the
    % assisted segmentation window's Z-stack reads the recording a chunk at
    % a time and never works on the whole of it. With fail_id set, a read
    % fails (out of memory, for example) without filling the memory.
    properties
        data                    % the real stack, height x width x frames
        largest_read = 0        % the most frames one read took
        frames_read = 0         % frames read in all
        whole_stack_ops = 0     % min / max over the whole stack
        fail_id = ''            % when set, every read fails with this error (e.g. 'MATLAB:nomem')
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
