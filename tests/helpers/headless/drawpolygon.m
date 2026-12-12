function roi = drawpolygon(varargin)
%% Headless stand-in for drawpolygon
% Collin Snitchler
% 02.12.2026
% Tests only (see uigetfile.m). A call with 'Position' goes to MATLAB's
% drawpolygon; without one the polygon comes from
% headless_push('drawpolygon', [x1 y1; ...]), and fails if none is queued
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
