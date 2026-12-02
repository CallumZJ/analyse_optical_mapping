function roi = drawpolygon(varargin)
%% Headless stand-in for drawpolygon
% Collin Snitchler
% 02.12.2026
% Test helper only (see uigetfile.m in this folder). A call with a
% 'Position' goes straight to MATLAB's drawpolygon (the segmentation
% window draws its outlines that way). A call without one would wait for
% the mouse, so the polygon the user would draw is taken from
% headless_push('drawpolygon', [x1 y1; x2 y2; ...]) instead; with nothing
% queued it fails rather than wait.
real_draw = headless_real_function('drawpolygon');
if ~isempty(headless_option(varargin(2:end), 'Position', [])) || ...
        ~isempty(headless_option(varargin, 'Position', []))
    roi = real_draw(varargin{:});
    return;
end
[found, value] = headless_pop('drawpolygon');
if ~found
    error('OM:Headless:NoPolygon', 'drawpolygon needs a queued polygon when headless.');
end
headless_record('drawpolygon', 'Draw polygon', mat2str(value), 'drawn');
roi = real_draw(varargin{:}, 'Position', value);
end
