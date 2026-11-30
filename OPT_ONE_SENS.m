%% ============================================================
%  OPT_ONE_SENS.m  - entry point: settings of ONE run of the OPT ONE model
%
%  1. Edit the block "THIS RUN" below (any field of config\default_config.m can be set).
%  2. Run this script. The work is done by runner\run_batch.m:
%       * builds the scenario grid (ramp x budget x land x beta)
%       * per scenario: LP with Gurobi (min emissions with cost and land limits,
%         or min cost when OBJECTIVE = 'cost'), results_heavy.mat + kpi_row.csv
%       * at the end: tables\KPI_summary.csv/.mat and the version index
%       * resume via <runsRoot>\OPT_ONE_SENS\latest\pointer.txt
%  Paths (runs folder, Excel, Gurobi) come only from config\machine_paths.m.
%
%  Code layout: config\ (settings, paths), model\ (inputs, parameters, LP),
%  runner\ (batch, sensitivities), registry\ (run registry), analysis\, tests\.
%
%  CODE_VERSION 3 (paper model) - changes vs. version 2:
%   (1) Demand path: Noga 2022 long-term forecast, set in the Excel (DEMAND_PATH = 'excel');
%       code options for sensitivities and an optional flat data-centre load
%   (2) Retirement: legacy capacity follows LEGACY_RETIRE (coal out from
%       1.1.2030, 8.0 GW legacy gas out from 1.1.2040), new builds retire after
%       lifeTime, CAPEX annuity paid only over the asset lifetime
%   (3) Land constraint (C6) written once per year instead of once per hour
%   (4) Build-rate limit (C8) applied to new builds Z instead of the net change in K
%   (5) Shadow prices saved: land (per year) and budget
%   (6) Paths taken only from machine_paths.m; build-rate schedule +50%
%   (7) Solver moved to solve_opt_one_once.m (so run_model_tests.m can call it)
%  CODE_VERSION 4: (8) tie-breaking cost term EPS_COST_TIEBREAK in the emissions
%       objective (see default_config.m); budget shadow price corrected for it
%   (9) Budget feasibility pre-check (SKIP_INFEASIBLE_BUDGETS): before an emissions
%       scenario is solved, the cost-min of its land cap is solved once (cached in
%       the run folder). Budgets below it are recorded as INFEASIBLE_BUDGET without
%       solving. Does not change any feasible result.
%  CODE_VERSION 5: (10) solar land intensity varies by year (Excel sheet 'area', column G,
%       dunam/MW). Each PV vintage keeps the intensity of the year it enters service;
%       existing PV uses the 2020 value. Land constraint C6 is written on the builds Z.
%% ============================================================

clear; clc;
setup_paths();               % project folders (config, model, runner, registry, ...)

%% ---------- BASIC CONFIG ----------
MP = machine_paths();        % per-computer paths (lab PC / personal PC)
addpath(MP.gurobiPath);

% ---- settings: all defaults, documented, in config\default_config.m ----
cfg = default_config();

% ---- THIS RUN: edit here (any field of default_config.m can be set) ----
cfg.solarRampList   = [200];
cfg.battRampList    = [200];
cfg.areaList        = [3000];         % km2
cfg.budgetList      = [525] * 1e9;    % NIS
cfg.TEST_CELLS      = [];             % [budget(1e9) area(km2)] rows; [] = full grid
cfg.OBJECTIVE       = 'emissions';    % 'emissions' | 'cost'
cfg.ENABLE_NUCLEAR  = false;
cfg.RE_TARGET_2050  = 1;
cfg.RUN_TAG         = 'min_E_100%';
cfg.RUN_DESCRIPTION = '';

% ---- optional per-run overrides (written and deleted by run_sensitivities.m) ----
% If run_overrides.m exists next to this script, its assignments replace the
% settings above. Each line "NAME = value;" is applied as cfg.NAME = value.
% The file is printed in full and copied into the run's meta folder.
ovrFile = fullfile(fileparts(mfilename('fullpath')), 'run_overrides.m');
usedOverrides = isfile(ovrFile);
if usedOverrides
    fprintf('\n*** USING run_overrides.m ***\n');
    type(ovrFile);
    % executed line by line from the file text (not with run), so MATLAB never
    % uses a cached copy of an earlier run_overrides.m
    ovrLines = strtrim(splitlines(string(fileread(ovrFile))));
    for iL = 1:numel(ovrLines)
        if strlength(ovrLines(iL)) > 0 && ~startsWith(ovrLines(iL), '%')
            eval(['cfg.' char(ovrLines(iL))]);
        end
    end
end

% ---- settings derived from the ones above ----
if cfg.ENABLE_BETA_SWEEP
    cfg.betaList = cfg.betaList_onEnabled;
else
    cfg.betaList = 0;                    % baseline: battery gets no credit in C13 (today's behaviour)
end
if strcmp(cfg.OBJECTIVE, 'cost')
    cfg.budgetList = 1e13;               % effectively unconstrained (one run per land cap)
end

%% ---------- RUN ----------
entry = struct('scriptFile', [mfilename('fullpath') '.m'], 'ovrFile', '');
if usedOverrides, entry.ovrFile = ovrFile; end
run_batch(cfg, MP, entry);
