classdef failing_stack_double < handle
    %% Stand-in for a recording whose first full-stack step fails, as MATLAB does when it runs out of memory
    % Collin Snitchler
    % 01.12.2026
    % Test helper only. Put in processed_data.image_stack{1}: it has the
    % size of a recording, and min over it (the first thing the assisted
    % segmentation window computes) throws the error given, 'MATLAB:nomem'
    % "Out of memory." by default, so a window that cannot start can be
    % checked without filling the memory.
    properties
        hw = [40 60 5]                 % the size it reports
        id = 'MATLAB:nomem'            % the error min throws
        message = 'Out of memory.'
    end
    methods
        function obj = failing_stack_double(hw, id, message)
            if nargin > 0, obj.hw = hw; end
            if nargin > 1, obj.id = id; obj.message = message; end
        end
        function varargout = size(obj, varargin)
            s = obj.hw;
            if ~isempty(varargin)
                s = s([varargin{:}]);
            end
            if nargout <= 1
                varargout{1} = s;
            else
                varargout = num2cell(s(1:nargout));
            end
        end
        function varargout = min(obj, varargin) %#ok<STOUT>
            error(obj.id, '%s', obj.message);
        end
        function varargout = max(obj, varargin) %#ok<STOUT>
            error(obj.id, '%s', obj.message);
        end
    end
end
