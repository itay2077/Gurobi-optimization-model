function root = setup_paths()
% SETUP_PATHS  Add the project folders to the MATLAB path (once per session).
%   OPT_ONE_SENS.m, run_sensitivities.m and run_model_tests.m call it themselves.
%   Before running an analysis script on its own, run it once from the project
%   folder:  setup_paths
%
%   Folders:
%     config\    machine_paths.m (per-computer paths)
%     model\     the LP: build, solve, KPIs
%     runner\    batch runs and sensitivity automation
%     registry\  run registry and result lookup
%     analysis\  plots and exports that read run results
%     tests\     model tests and refactor checks
    root = fileparts(mfilename('fullpath'));
    subs = {'config', 'model', 'runner', 'registry', 'analysis', 'tests'};
    addpath(root);
    for k = 1:numel(subs)
        addpath(fullfile(root, subs{k}));
    end
end
