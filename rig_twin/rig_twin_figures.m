function out = rig_twin_figures(experiment_folder, varargin)

%% Canon and idealised rig figures of an experiment, from the latest assembly
% Collin Snitchler
% 26.11.2026
% Runs "python -m rig_twin.figures" at below-normal priority. Inventor is
% started hidden in its own process and only reads the assembly
% Inputs:
%   experiment_folder   the experiment's data folder
%   varargin            passed to the Python command as they are, e.g.
%                       '--out', folder, '--reuse' (python -m rig_twin.figures -h)
% Returns the output folder ('' when it cannot be read from the output)

here = fileparts(mfilename('fullpath'));
repo = fileparts(here);
args = strjoin(cellfun(@(s) ['"' char(s) '"'],varargin,'UniformOutput',false),' ');
cmd = sprintf('cd /d "%s" && start "" /B /BELOWNORMAL /WAIT python -m rig_twin.figures --experiment "%s" %s',repo,experiment_folder,args);
[status, txt] = system(cmd);
fprintf('%s', txt);
if status ~= 0
    error('rig_twin:failed', 'rig_twin.figures failed (exit %d)', status);
end
tok = regexp(txt, 'canon -> (.*?)rig_figure_canon\.png', 'tokens', 'once');
if isempty(tok)
    out = '';
else
    out = strtrim(tok{1});
end
end
