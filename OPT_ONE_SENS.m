%% ============================================================
%  OPT_ONE_SENS.m  - entry point: settings of ONE run of the OPT ONE model
%
%  1. Edit the block "THIS RUN" below (any field of config\default_config.m can be set).
%     Sensitivity runs do not use this file: see runner\run_sensitivities.m.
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
cfg.areaList        = [600];          % km2
cfg.budgetList      = [390] * 1e9;    % NIS
cfg.TEST_CELLS      = [];
cfg.OBJECTIVE       = 'emissions';
cfg.ENABLE_NUCLEAR  = false;
cfg.RE_TARGET_2050  = 0;
cfg.RAMP_SCHEDULE.solar = [2025 2.25; 2030 3.0; 2035 3.75; 2040 5.25; 2050 6.75];
cfg.RAMP_SCHEDULE.batt  = [2025 1.5;  2030 3.0; 2035 3.0;  2040 3.75; 2050 4.5];
cfg.RUN_TAG         = 'repro_R02_A600_B390';
cfg.RUN_DESCRIPTION = 'Reproduce V5-R02 cell 600 km2 / 390 bn with the refactored code';
% ---- settings derived from the ones above (betaList, budgetList for 'cost') ----
cfg = finalize_config(cfg);

%% ---------- RUN ----------
entry = struct('scriptFile', [mfilename('fullpath') '.m'], 'changes', {{}});
run_batch(cfg, MP, entry);
