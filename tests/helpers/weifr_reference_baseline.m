function [base, why] = weifr_reference_baseline(folder)
%% The WEIFR oracle of probe_reprojection_reference (E6R5-E6R8), or why there is none
% Collin Snitchler
% 02.12.2026
% folder: OM_REPROJECTION_ORACLE_WEIFR, the folder make_weifr_reprojection_oracle
% wrote. base: the baseline struct of its weifr_oracle.json; [] with why
% (one plain sentence) when the folder is not set, holds no oracle, the
% file is not this schema, or its provenance does not say WEIFR (an oracle
% recorded with RHYTHM or the former reimplementation is not compared).
base = [];
folder = char(folder);
if isempty(folder)
    why = 'OM_REPROJECTION_ORACLE_WEIFR is not set (the WEIFR oracle folder; make it with make_weifr_reprojection_oracle)';
    return;
end
file = fullfile(folder, 'weifr_oracle.json');
if ~isfile(file)
    why = sprintf('%s holds no weifr_oracle.json', folder);
    return;
end
try
    o = jsondecode(fileread(file));
catch e
    why = sprintf('weifr_oracle.json cannot be read: %s', e.message);
    return;
end
if ~isstruct(o) || ~isfield(o, 'schema') || ~strcmp(o.schema, 'reprojection-reference-weifr-oracle-v1') || ...
        ~isfield(o, 'baseline') || ~isfield(o, 'provenance') || ~isfield(o.provenance, 'projection')
    why = 'weifr_oracle.json is not a reprojection-reference-weifr-oracle-v1 file with provenance and baseline';
    return;
end
proj = lower(char(o.provenance.projection));
if ~strcmp(proj, 'weifr')
    why = sprintf('the oracle''s provenance says it was recorded with ''%s'', not WEIFR', proj);
    return;
end
base = o.baseline;
why = '';
end
