%% ============================================================
%  OPT_ONE_SENS.m  - Batch runner for OPT ONE model
%  - Builds a grid of scenarios (ramp, budget, area)
%  - For each scenario:
%       * Runs an LP optimization with Gurobi (min emissions with cost and land
%         limits, or min cost when OBJECTIVE = 'cost')
%       * Computes annual KPIs and LCOE
%       * Saves results_heavy.mat
%       * Writes per-scenario kpi_row.csv
%  - At the end:
%       * Builds KPI_summary.csv and KPI_summary.mat
%  - Supports resume via runs\OPT_ONE_SENS\latest\pointer.txt
%  - Skip logic per scenario:
%       * If scDir missing                       -> run
%       * If scDir has results_heavy.mat         -> skip (completed)
%       * If scDir has error.txt only            -> skip (failed, not rerun)
%       * If scDir exists but neither file exists -> run (incomplete)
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
%  CODE_VERSION 5: (10) solar land intensity varies by year (Excel sheet 'area', column F,
%       dunam/MW). Each PV vintage keeps the intensity of the year it enters service;
%       existing PV uses the 2020 value. Land constraint C6 is written on the builds Z.
%  CODE_VERSION 4: (8) tie-breaking cost term EPS_COST_TIEBREAK in the emissions
%       objective (see BASIC CONFIG); budget shadow price corrected for it
%   (9) Budget feasibility pre-check (SKIP_INFEASIBLE_BUDGETS): before an emissions
%       scenario is solved, the cost-min of its land cap is solved once (cached in
%       the run folder). Budgets below it are recorded as INFEASIBLE_BUDGET without
%       solving. Does not change any feasible result.
%% ============================================================

clear; clc;
setup_paths();               % project folders (config, model, runner, registry, ...)
t_batch = tic;

%% ---------- BASIC CONFIG ----------
MP = machine_paths();        % per-computer paths (lab PC / personal PC)
runsRoot = MP.runsRoot;
xlsFile  = MP.xlsFile;
addpath(MP.gurobiPath);
scriptName = 'OPT_ONE_SENS';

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

% ---- settings as plain variables (the code below still uses them; removed when the run loop moves to run_batch.m) ----
betaList                = cfg.betaList;
solarRampList          = cfg.solarRampList;
battRampList            = cfg.battRampList;
areaList                = cfg.areaList;
budgetList              = cfg.budgetList;
TEST_CELLS              = cfg.TEST_CELLS;
ENABLE_NUCLEAR          = cfg.ENABLE_NUCLEAR;
ENABLE_BETA_SWEEP       = cfg.ENABLE_BETA_SWEEP;
betaList_onEnabled      = cfg.betaList_onEnabled;
RE_TARGET_2050          = cfg.RE_TARGET_2050;
RAMP_SCHEDULE           = cfg.RAMP_SCHEDULE;
DEMAND_PATH             = cfg.DEMAND_PATH;
DC_FLAT_MW              = cfg.DC_FLAT_MW;
DC_START_YEAR           = cfg.DC_START_YEAR;
ENABLE_RETIREMENT       = cfg.ENABLE_RETIREMENT;
LEGACY_RETIRE           = cfg.LEGACY_RETIRE;
OBJECTIVE               = cfg.OBJECTIVE;
EPS_COST_TIEBREAK       = cfg.EPS_COST_TIEBREAK;
SKIP_INFEASIBLE_BUDGETS = cfg.SKIP_INFEASIBLE_BUDGETS;
CARBON_PRICE            = cfg.CARBON_PRICE;
CODE_VERSION            = cfg.CODE_VERSION;
RUN_TAG                 = cfg.RUN_TAG;
RUN_DESCRIPTION         = cfg.RUN_DESCRIPTION;
AUTO_NEW_RUN            = cfg.AUTO_NEW_RUN;
SENS_DATA_VARIANT       = cfg.SENS_DATA_VARIANT;
% Paths (runsRoot, xlsFile, Gurobi) come only from machine_paths.m - edit them there.



%% ---------- OUTDIR SELECTION (pointer, choose, or new) ----------
latestDir = fullfile(runsRoot, scriptName, 'latest');
if ~isfolder(latestDir)
    mkdir(latestDir);
end
ptrFile = fullfile(latestDir, 'pointer.txt');

outDir = '';
% 1) Try read pointer
if isfile(ptrFile) && ~AUTO_NEW_RUN
    try
        cand = strtrim(fileread(ptrFile));
        if isfolder(cand)
            fprintf('Found existing run folder via pointer:\n  %s\n', cand);
            resp = input('Use this folder (U), choose another (C), or create new (N)? [U/C/N]: ', 's');
            if isempty(resp)
                resp = 'U';
            end
            resp = upper(resp(1));
            switch resp
                case 'U'
                    outDir = cand;
                case 'C'
                    sel = uigetdir(runsRoot, 'Select existing run folder');
                    if sel == 0
                        error('No folder selected. Aborting.');
                    end
                    outDir = sel;
                case 'N'
                    % handled below if outDir still empty
                otherwise
                    warning('Unrecognized choice, creating new run folder.');
            end
        end
    catch
        warning('Could not read or use pointer.txt, will create or select folder anew.');
    end
end

% 2) If still empty, ask user: choose existing or create new
if isempty(outDir)
    if AUTO_NEW_RUN
        resp2 = 'N';                                  % automated run: always a new folder
    else
        resp2 = input('Create new run folder (N) or choose existing (C)? [N/C]: ', 's');
    end
    if isempty(resp2)
        resp2 = 'N';
    end
    resp2 = upper(resp2(1));
    switch resp2
        case 'C'
            sel = uigetdir(runsRoot, 'Select existing run folder');
            if sel == 0
                error('No folder selected. Aborting.');
            end
            outDir = sel;
        case 'N'
            regCfg = struct();
            regCfg.REG_ROOT          = fullfile(runsRoot, scriptName);
            regCfg.CODE_VERSION      = CODE_VERSION;
            regCfg.RUN_TAG           = RUN_TAG;
            regCfg.RUN_DESCRIPTION   = RUN_DESCRIPTION;
            regCfg.OBJECTIVE         = OBJECTIVE;
            regCfg.EPS_COST_TIEBREAK = EPS_COST_TIEBREAK;
            regCfg.SKIP_INFEASIBLE_BUDGETS = SKIP_INFEASIBLE_BUDGETS;
            regCfg.ENABLE_NUCLEAR    = ENABLE_NUCLEAR;
            regCfg.ENABLE_BETA_SWEEP = ENABLE_BETA_SWEEP;
            regCfg.betaList          = betaList;
            regCfg.budgetList        = budgetList;
            regCfg.areaList          = areaList;
            regCfg.solarRampList     = solarRampList;
            regCfg.battRampList      = battRampList;
            regCfg.RAMP_SCHEDULE     = RAMP_SCHEDULE;
            regCfg.CARBON_PRICE      = CARBON_PRICE;
            regCfg.TEST_CELLS        = TEST_CELLS;
            regCfg.codeFile          = [mfilename('fullpath') '.m'];
            regCfg.dataFile          = xlsFile;
            regCfg.RE_TARGET_2050    = RE_TARGET_2050;
            regCfg.DEMAND_PATH       = DEMAND_PATH;
            regCfg.DC_FLAT_MW        = DC_FLAT_MW;
            regCfg.DC_START_YEAR     = DC_START_YEAR;
            regCfg.ENABLE_RETIREMENT = ENABLE_RETIREMENT;
            regCfg.LEGACY_RETIRE     = LEGACY_RETIRE;
            regCfg.SENS_DATA_VARIANT = SENS_DATA_VARIANT;
            outDir = registry('new_run', regCfg);
        otherwise
            error('Unrecognized choice. Aborting.');
    end
end

% 3) Ensure per-run subfolders exist
d_scen = fullfile(outDir, 'scenarios');
d_tbls = fullfile(outDir, 'tables');
d_logs = fullfile(outDir, 'logs');
d_meta = fullfile(outDir, 'meta');
for dd = {outDir, d_scen, d_tbls, d_logs, d_meta}
    if ~isfolder(dd{1})
        mkdir(dd{1});
    end
end

if usedOverrides
    copyfile(ovrFile, fullfile(d_meta, 'run_overrides_used.m.txt'));   % record of the per-run settings
end

% 4) Update pointer.txt to the current outDir
fid = fopen(ptrFile, 'w');
if fid > 0
    fprintf(fid, '%s\n', outDir);
    fclose(fid);
end
runInfo = registry('load_run', outDir);   % [] for runs created before the registry

% 5) State file (meta, optional)
stateFile = fullfile(d_meta, 'batch_state.json');
if ~isfile(stateFile)
    S0 = struct();
    S0.created_at      = datestr(now, 31);
    S0.total           = 0;
    S0.completed_names = {};
    S0.script          = scriptName;
    S0.outDir          = outDir;
    S0.next_index      = 1;
    fid = fopen(stateFile, 'w', 'n', 'UTF-8');
    if fid > 0
        fwrite(fid, jsonencode(S0, 'PrettyPrint', true), 'char');
        fclose(fid);
    end
end

%% ---------- ONE TIME INPUTS: DEMAND, CF, EMISSION FACTORS ----------
D = load_inputs(xlsFile);              % Excel data as is (model\load_inputs.m)

%% ---------- MODEL PARAMETERS (COMMON ACROSS SCENARIOS) ----------
P_common = build_params(cfg, D);       % demand path, retirement, land, build limits (model\build_params.m)

%% ---------- BUILD SCENARIOS ----------
Sc  = struct('name', {}, 'meta', {}, 'maxCost', {}, 'maxAreaSolar', {}, 'maxRamp', {});
sid = 0;

for s = solarRampList
    for b = battRampList
        for B = budgetList
            for A = areaList
                for beta = betaList
                     sid = sid + 1;
                     if isempty(runInfo)   % old run folder (resume only): keep the old names
                         scName = sprintf('S%03d_Sol%03d_Bat%03d_B%.1f_A%d', sid, s, b, B/1e11, A);
                         if ENABLE_BETA_SWEEP
                             scName = sprintf('%s_Beta%.1f', scName, beta);
                         end
                     else
                         scName = registry('scenario_name', runInfo, sid, B, A, beta, ENABLE_BETA_SWEEP);
                     end

                     Sc(sid).name         = scName;
                     Sc(sid).maxCost      = B;
                     Sc(sid).maxAreaSolar = A;
                     Sc(sid).betaBattReserve = beta;
                     Sc(sid).meta         = struct('SolarRamp', s, 'BattRamp', b, 'NucRamp', 3*ENABLE_NUCLEAR);
                % Ramp vector based on p
                     Sc(sid).maxRamp      = [3 * ENABLE_NUCLEAR * P_common.p(1); ...
                                         s * P_common.p(2); ...
                                        50 * P_common.p(3); ...
                                        0 * P_common.p(4); ...
                                         b * P_common.p(5)];
                end
            end
        end
    end
end

% ---- optional: run only selected cells [budget(1e9) area(km2)]; [] = full grid ----
if ~isempty(TEST_CELLS)
    keep = false(1, numel(Sc));
    for k = 1:numel(Sc)
        keep(k) = any(abs(Sc(k).maxCost/1e9 - TEST_CELLS(:,1)) < 1e-6 & ...
                      Sc(k).maxAreaSolar == TEST_CELLS(:,2));
    end
    Sc = Sc(keep);
    fprintf('TEST MODE: %d scenarios selected\n', numel(Sc));
end



nAll = numel(Sc);

%% ---------- UPDATE STATE FILE WITH TOTAL SCENARIOS ----------
try
    S_state = jsondecode(fileread(stateFile));
catch
    S_state = struct();
end
S_state.created_at      = datestr(now, 31);
S_state.total           = nAll;
if ~isfield(S_state, 'completed_names') || isempty(S_state.completed_names)
    S_state.completed_names = {};
end
S_state.script          = scriptName;
S_state.outDir          = outDir;
if ~isfield(S_state, 'next_index')
    S_state.next_index = 1;
end
fid = fopen(stateFile, 'w', 'n', 'UTF-8');
if fid > 0
    fwrite(fid, jsonencode(S_state, 'PrettyPrint', true), 'char');
    fclose(fid);
end

%% ---------- KPI COLUMNS (one list used for every row) ----------
KPI_VARNAMES = { ...
    'Scenario', ...
    'NucRampX','SolarRampX','BattRampX', ...
    'MaxCost','MaxAreaSolar','BetaX', ...
    'TotalCost_AllYears','TotalEmissions_AllYears', ...
    'TotalExternalities_AllYears','TotalOPEX_AllYears','TotalCAPEX_AllYears', ...
    'Emissions_BaseYear','Emissions_TargetYear', ...
    'Externalities_BaseYear','Externalities_TargetYear','OPEX_BaseYear','OPEX_TargetYear', ...
    'CAPEX_BaseYear','CAPEX_TargetYear', ...
    'TotalCost_BaseYear','TotalCost_TargetYear', ...
    'LCOE_AllYears_NIS_per_kWh', ...
    'LCOE_BaseYearPlus1_NIS_per_kWh', ...
    'LCOE_TargetYear_NIS_per_kWh', ...
    'RenewablesPct2050', ...
    'Cap2050_Nuclear','Cap2050_Solar','Cap2050_Gas','Cap2050_Coal','Cap2050_Battery', ...
    'SolarLand_km2', ...
    'TotalDump_AllYears_MWh','Dump2050_MWh', ...
    'Dual_Land_Sum','Dual_Budget','LandFullYear', ...
    'CostMin_Area','BudgetVsMin_pct', ...
    'Runtime_hrs','ResultStatus','MIPGap' };

%% ---------- COST-MIN CACHE (budget feasibility pre-check) ----------
doPreCheck = strcmp(OBJECTIVE, 'emissions') && SKIP_INFEASIBLE_BUDGETS;
cmCacheFile = fullfile(outDir, 'costmin_cache.mat');
CM = table('Size', [0 8], ...
    'VariableTypes', {'double','double','double','double','double','double','double','string'}, ...
    'VariableNames', {'Area','Beta','SolarRampX','BattRampX','NucRampX','RE_TARGET_2050','CostMin_NIS','Status'});
if isfile(cmCacheFile)
    Lcm = load(cmCacheFile, 'CM');  CM = Lcm.CM;  clear Lcm
end

%% ---------- RUN LOOP: COMPLETED & SKIP LOGIC ----------
KPI_rows   = table();
runCounter = 0;
nToRun = 0;
for kk = 1:nAll
    scName2 = Sc(kk).name;
    scDir2  = fullfile(d_scen, scName2);

    if ~isfolder(scDir2)
        nToRun = nToRun + 1;
    else
        hasResults2 = isfile(fullfile(scDir2, 'results_heavy.mat'));
        hasError2   = isfile(fullfile(scDir2, 'error.txt'));
        hasInf2     = isfile(fullfile(scDir2, 'infeasible_budget.txt'));
        if ~(hasResults2 || hasError2 || hasInf2)
            nToRun = nToRun + 1;
        end
    end
end

fprintf('Total scenarios: %d | To run: %d | Skipped: %d\n', nAll, nToRun, nAll - nToRun);


for k = 1:nAll
    scName = Sc(k).name;
    scDir  = fullfile(d_scen, scName);

    % Decide whether to run this scenario
    needToRun  = true;
    reasonSkip = '';

    if ~isfolder(scDir)
        % no folder -> must run
        needToRun = true;
    else
        hasResults = isfile(fullfile(scDir, 'results_heavy.mat'));
        hasError   = isfile(fullfile(scDir, 'error.txt'));
        hasInf     = isfile(fullfile(scDir, 'infeasible_budget.txt'));
        if hasResults
            needToRun  = false;
            reasonSkip = 'completed (results_heavy.mat exists)';
        elseif hasInf
            needToRun  = false;
            reasonSkip = 'recorded as infeasible budget (infeasible_budget.txt exists)';
        elseif hasError
            needToRun  = false;
            reasonSkip = 'previous error (error.txt exists)';
        else
            % folder exists but no results and no error -> rerun
            needToRun = true;
        end
    end

    if ~needToRun
        fprintf('[SKIP] %s - %s\n', scName, reasonSkip);
        continue;
    end

    % ---- budget feasibility pre-check (cost-min of this land cap, cached) ----
    costMinK = NaN;  gapPctK = NaN;
    if doPreCheck
        [costMinK, cmStatK, CM] = get_costmin(CM, cmCacheFile, Sc(k), RE_TARGET_2050, P_common, outDir);
        [budgetStatus, gapPctK] = classify_budget(Sc(k).maxCost, costMinK, cmStatK);
        if budgetStatus ~= "RUN"
            if ~isfolder(scDir), mkdir(scDir); end
            write_infeasible_row(scDir, scName, Sc(k), budgetStatus, costMinK, gapPctK, KPI_VARNAMES);
            fprintf('[%s] %s - budget %.4g bn NIS vs cost-min %.4g bn NIS (%.2f%%), not solved\n', ...
                budgetStatus, scName, Sc(k).maxCost/1e9, costMinK/1e9, gapPctK);
            continue;
        end
    end

    % We will run this scenario
    runCounter = runCounter + 1;
    bannerTxt  = sprintf('=== [%2d/%2d] %s ===', runCounter, nToRun, scName);
    print_banner(bannerTxt);

    if ~isfolder(scDir)
        mkdir(scDir);
    end

    % Open diary log
    logFile = fullfile(scDir, 'run.log');
    diary(logFile);

    t0 = tic;
    try
        % Pack scenario specific parameters
        maxCost      = Sc(k).maxCost;
        maxAreaSolar = Sc(k).maxAreaSolar;
        maxRamp      = Sc(k).maxRamp;

        fprintf('Scenario: %s\n', scName);
        fprintf('  maxCost      : %.3e NIS\n', maxCost);
        fprintf('  maxAreaSolar : %.1f km^2\n', maxAreaSolar);
        fprintf('  maxRamp      : [%.1f %.1f %.1f %.1f %.1f] MW per period\n', ...
            maxRamp(1), maxRamp(2), maxRamp(3), maxRamp(4), maxRamp(5));

        %  single scenario
        RES = solve_opt_one_once(maxCost, maxAreaSolar, maxRamp, Sc(k).betaBattReserve, P_common);
        
        % If solver returned no solution vector - treat as failed run (no results saved)
        hasX = isfield(RES,'result') && isstruct(RES.result) && isfield(RES.result,'x') && ~isempty(RES.result.x);
        
        if ~hasX
            statusStr = "UNKNOWN_STATUS";
            if isfield(RES,'ResultStatus') && ~isempty(RES.ResultStatus)
                statusStr = string(RES.ResultStatus);
            elseif isfield(RES.result,'status') && ~isempty(RES.result.status)
                statusStr = string(RES.result.status);
            end
        
            fprintf(2,'[NO SOLUTION] %s - status=%s (no incumbent x). Marking error and skipping save.\n', scName, statusStr);
        
            errFile = fullfile(scDir, 'error.txt');
            fidErr  = fopen(errFile, 'w', 'n', 'UTF-8');
            if fidErr > 0
                fprintf(fidErr, 'No incumbent solution vector (result.x missing/empty).\n');
                fprintf(fidErr, 'Status: %s\n', statusStr);
                fclose(fidErr);
            end
        
            diary off;
            continue; % go to next scenario
        end
        
        % If we got here - safe to save outputs
        save(fullfile(scDir, 'results_heavy.mat'), 'RES', '-v7.3');


        % Extract KPI scalars from RES
        % Scenario descriptive part
        Scenario      = string(scName);
        NucRampX      = Sc(k).meta.NucRamp;
        SolarRampX    = Sc(k).meta.SolarRamp;
        BattRampX     = Sc(k).meta.BattRamp;
        MaxCost       = maxCost;
        MaxAreaSolar  = maxAreaSolar;
        BetaX = Sc(k).betaBattReserve;

        % Macro costs and emissions (all years)
        TotalCost_AllYears   = RES.TotalCost_AllYears;
        TotalEmissions_AllYears = RES.TotalEmissions_AllYears;
        TotalExternalities_AllYears=RES.TotalExternalities_AllYears;
        TotalOPEX_AllYears   = RES.TotalOPEX_AllYears;
        TotalCAPEX_AllYears  = RES.TotalCAPEX_AllYears;

        % Base and target years (cost and emissions)
        Emissions_BaseYear   = RES.Emissions_BaseYear;
        Emissions_TargetYear = RES.Emissions_TargetYear;
        Externalities_BaseYear= RES.Externalities_BaseYear;
        Externalities_TargetYear = RES.Externalities_TargetYear;
        OPEX_BaseYear        = RES.OPEX_BaseYear;
        OPEX_TargetYear      = RES.OPEX_TargetYear;
        CAPEX_BaseYear       = RES.CAPEX_BaseYear;
        CAPEX_TargetYear     = RES.CAPEX_TargetYear;
        TotalCost_BaseYear   = RES.TotalCost_BaseYear;
        TotalCost_TargetYear = RES.TotalCost_TargetYear;

        % LCOE metrics (NIS per kWh)
        LCOE_AllYears_NIS_per_kWh        = RES.LCOE_AllYears_NIS_per_kWh;
        LCOE_BaseYearPlus1_NIS_per_kWh   = RES.LCOE_BaseYearPlus1_NIS_per_kWh;
        LCOE_TargetYear_NIS_per_kWh      = RES.LCOE_TargetYear_NIS_per_kWh;

        % Renewables share 2050
        RenewablesPct2050    = RES.RenewablesPct2050;

        % Capacities 2050
        Cap2050_Nuclear      = RES.Cap2050(1);
        Cap2050_Solar        = RES.Cap2050(2);
        Cap2050_Gas          = RES.Cap2050(3);
        Cap2050_Coal         = RES.Cap2050(4);
        Cap2050_Battery      = RES.Cap2050(5);

        % Solar land usage
        SolarLand_km2        = RES.SolarLand_km2;

         % Dump KPIs
        TotalDump_AllYears_MWh    = RES.TotalDump_AllYears_MWh;
        Dump2050_MWh              = RES.Dump2050_MWh;

        % Shadow prices and land exhaustion
        Dual_Land_Sum             = RES.Dual_Land_Sum;
        Dual_Budget               = RES.Dual_Budget;
        LandFullYear              = RES.LandFullYear;

        % Budget relative to the cost-min of this land cap (NaN if no pre-check)
        CostMin_Area              = costMinK;
        BudgetVsMin_pct           = gapPctK;

        % Technical run info
        durSec       = toc(t0);
        Runtime_hrs  = durSec / 3600;
        ResultStatus = "";
        MIPGap       = NaN;
        if isfield(RES, 'result') && isstruct(RES.result)
            if isfield(RES.result, 'status')
                ResultStatus = string(RES.result.status);
            end
            if isfield(RES.result, 'mipgap')
                MIPGap = RES.result.mipgap;
            end
        end

        % Print duration
        dur    = seconds(durSec);
        dur.Format = 'hh:mm:ss';
        fprintf('...%s finished in %s (%.1f min, %.2f hr)\n', scName, char(dur), durSec/60, Runtime_hrs);

        % Build KPI row table
        kpiRow = table( ...
        Scenario, ...
        NucRampX, SolarRampX, BattRampX, ...
        MaxCost, MaxAreaSolar, BetaX, ...
        TotalCost_AllYears, TotalEmissions_AllYears, ...
        TotalExternalities_AllYears,TotalOPEX_AllYears, TotalCAPEX_AllYears, ...
        Emissions_BaseYear, Emissions_TargetYear, ...
        Externalities_BaseYear,Externalities_TargetYear,OPEX_BaseYear, OPEX_TargetYear, ...
        CAPEX_BaseYear, CAPEX_TargetYear, ...
        TotalCost_BaseYear, TotalCost_TargetYear, ...
        LCOE_AllYears_NIS_per_kWh, ...
        LCOE_BaseYearPlus1_NIS_per_kWh, ...
        LCOE_TargetYear_NIS_per_kWh, ...
        RenewablesPct2050, ...
        Cap2050_Nuclear, Cap2050_Solar, Cap2050_Gas, Cap2050_Coal, Cap2050_Battery, ...
        SolarLand_km2, ...
        TotalDump_AllYears_MWh, Dump2050_MWh, ...
        Dual_Land_Sum, Dual_Budget, LandFullYear, ...
        CostMin_Area, BudgetVsMin_pct, ...
        Runtime_hrs, ResultStatus, MIPGap, ...
        'VariableNames', KPI_VARNAMES);


        % Append to accumulator
        KPI_rows = [KPI_rows; kpiRow]; %#ok<AGROW>

        % Write per scenario KPI CSV
        writetable(kpiRow, fullfile(scDir, 'kpi_row.csv'));

        % Update state file: mark scenario as completed
        try
            S_state = jsondecode(fileread(stateFile));
        catch
            S_state = struct();
        end
        if ~isfield(S_state, 'completed_names') || isempty(S_state.completed_names)
            S_state.completed_names = {};
        end
        if ~ismember(scName, S_state.completed_names)
            S_state.completed_names{end+1} = scName; %#ok<AGROW>
        end
        S_state.next_index = k + 1;
        S_state.total      = nAll;
        S_state.script     = scriptName;
        S_state.outDir     = outDir;
        fid = fopen(stateFile, 'w', 'n', 'UTF-8');
        if fid > 0
            fwrite(fid, jsonencode(S_state, 'PrettyPrint', true), 'char');
            fclose(fid);
        end

    catch ME
        fprintf(2, 'ERROR in scenario %s: %s\n', scName, ME.message);
        errFile = fullfile(scDir, 'error.txt');
        fidErr  = fopen(errFile, 'w', 'n', 'UTF-8');
        if fidErr > 0
            fprintf(fidErr, '%s\n', getReport(ME, 'extended', 'hyperlinks', 'off'));
            fclose(fidErr);
        end
        % continue to next scenario
    end

    diary off;
end

%% ---------- SAVE KPI SUMMARY ----------
fKPI = dir(fullfile(d_scen, '*', 'kpi_row.csv'));
KPI_rows = table();
for kk = 1:numel(fKPI)
    Tk = readtable(fullfile(fKPI(kk).folder, fKPI(kk).name), 'TextType', 'string');
    for vn = KPI_VARNAMES                      % rows written before a column existed -> NaN
        if ~ismember(vn{1}, Tk.Properties.VariableNames)
            Tk.(vn{1}) = NaN(height(Tk), 1);
        end
    end
    Tk.ResultStatus = string(Tk.ResultStatus);
    Tk.Scenario     = string(Tk.Scenario);
    KPI_rows = [KPI_rows; Tk(:, KPI_VARNAMES)]; %#ok<AGROW>
end
% fill CostMin_Area / BudgetVsMin_pct from the cache where missing (e.g. rows from before the pre-check)
if ~isempty(KPI_rows) && height(CM) > 0
    for r = 1:height(KPI_rows)
        if isnan(KPI_rows.CostMin_Area(r))
            h = find(CM.Area == KPI_rows.MaxAreaSolar(r) & CM.Beta == KPI_rows.BetaX(r) & ...
                     CM.SolarRampX == KPI_rows.SolarRampX(r) & CM.BattRampX == KPI_rows.BattRampX(r) & ...
                     CM.NucRampX == KPI_rows.NucRampX(r) & CM.RE_TARGET_2050 == RE_TARGET_2050 & ...
                     CM.Status == "OPTIMAL", 1);
            if ~isempty(h)
                KPI_rows.CostMin_Area(r)    = CM.CostMin_NIS(h);
                KPI_rows.BudgetVsMin_pct(r) = 100 * (KPI_rows.MaxCost(r) / CM.CostMin_NIS(h) - 1);
            end
        end
    end
end
if ~isempty(KPI_rows)
    KPI = KPI_rows;
    writetable(KPI, fullfile(d_tbls, 'KPI_summary.csv'));
    save(fullfile(d_tbls, 'KPI_summary.mat'), 'KPI', 'Sc', '-v7.3');
    fprintf('\nKPI summary saved to:\n  %s\n  %s\n', ...
        fullfile(d_tbls, 'KPI_summary.csv'), ...
        fullfile(d_tbls, 'KPI_summary.mat'));
else
    fprintf('\nNo KPI rows generated. Nothing to save.\n');
end
%% ---------- UPDATE THE VERSION INDEX ----------
if ~isempty(runInfo)
    try
        registry('rebuild', runInfo.version, fullfile(runsRoot, scriptName));
    catch ME
        warning('Index not updated: %s', ME.message);
    end
end

%% ---------- TOTAL BATCH DURATION ----------
totalSec = toc(t_batch);
totalDur = seconds(totalSec);
totalDur.Format = 'hh:mm:ss';
fprintf('\nTOTAL batch time: %s (%.1f min, %.2f hr)\n', char(totalDur), totalSec/60, totalSec/3600);
fprintf('OutDir: %s\n', outDir);

%% ============================================================
%  LOCAL FUNCTIONS
% ============================================================

function print_banner(txt)
    fprintf('\n%s\n%s\n%s\n\n', ...
        repmat('=', 1, numel(txt)), ...
        txt, ...
        repmat('=', 1, numel(txt)));
end

% The solver (solve_opt_one_once) and addCoef live in solve_opt_one_once.m

function [costMin, cmStatus, CM] = get_costmin(CM, cacheFile, ScK, reTarget, P_common, outDir)
% Cost-min of this scenario's land cap (same ramps, beta and RE target), from the
% run-folder cache or solved once and added to it.
    key = [ScK.maxAreaSolar, ScK.betaBattReserve, ScK.meta.SolarRamp, ScK.meta.BattRamp, ScK.meta.NucRamp, reTarget];
    h = find(CM.Area == key(1) & CM.Beta == key(2) & CM.SolarRampX == key(3) & ...
             CM.BattRampX == key(4) & CM.NucRampX == key(5) & CM.RE_TARGET_2050 == key(6), 1);
    if isempty(h)
        fprintf('\n[PRE-CHECK] solving cost-min for land %g km2 (beta %g) ...\n', key(1), key(2));
        PC = P_common;  PC.OBJECTIVE = 'cost';
        try
            Rcm = solve_opt_one_once(1e13, ScK.maxAreaSolar, ScK.maxRamp, ScK.betaBattReserve, PC);
            st  = string(Rcm.ResultStatus);
            if st == "OPTIMAL", cmv = Rcm.TotalCost_AllYears; else, cmv = NaN; end
        catch ME
            st  = "ERROR"; cmv = NaN;
            warning('Cost-min pre-check failed: %s', ME.message);
        end
        CM = [CM; {key(1), key(2), key(3), key(4), key(5), key(6), cmv, st}];
        save(cacheFile, 'CM');
        writetable(CM, fullfile(outDir, 'costmin_cache.csv'));
        fprintf('[PRE-CHECK] land %g km2: cost-min = %.4g bn NIS (%s)\n', key(1), cmv/1e9, st);
        h = height(CM);
    end
    costMin  = CM.CostMin_NIS(h);
    cmStatus = CM.Status(h);
end

function write_infeasible_row(scDir, scName, ScK, budgetStatus, costMin, gapPct, KPI_VARNAMES)
% KPI row for a scenario that is not solved because its budget is infeasible.
    s = cell2struct(num2cell(nan(1, numel(KPI_VARNAMES))), KPI_VARNAMES, 2);
    s.Scenario        = string(scName);
    s.NucRampX        = ScK.meta.NucRamp;
    s.SolarRampX      = ScK.meta.SolarRamp;
    s.BattRampX       = ScK.meta.BattRamp;
    s.MaxCost         = ScK.maxCost;
    s.MaxAreaSolar    = ScK.maxAreaSolar;
    s.BetaX           = ScK.betaBattReserve;
    s.CostMin_Area    = costMin;
    s.BudgetVsMin_pct = gapPct;
    s.Runtime_hrs     = 0;
    s.ResultStatus    = string(budgetStatus);
    writetable(struct2table(s), fullfile(scDir, 'kpi_row.csv'));
    fid = fopen(fullfile(scDir, 'infeasible_budget.txt'), 'w', 'n', 'UTF-8');
    if fid > 0
        fprintf(fid, '%s\nBudget %.6g NIS, cost-min of this land cap %.6g NIS (%.3f%%).\n', ...
            budgetStatus, ScK.maxCost, costMin, gapPct);
        fprintf(fid, 'Not solved: a budget below the cost-min cannot be feasible.\n');
        fclose(fid);
    end
end
