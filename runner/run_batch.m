function outDir = run_batch(cfg, MP, entry)
% RUN_BATCH  Run every scenario of one OPT_ONE_SENS run.
%   outDir = run_batch(cfg, MP, entry)
%     cfg   : run settings (default_config.m + the run's changes, then finalize_config.m)
%     MP    : paths from machine_paths.m (runsRoot, xlsFile, gurobiPath)
%     entry : struct with
%               scriptFile  full path of the calling script (OPT_ONE_SENS.m or
%                           run_sensitivities.m), copied to the run's meta
%               changes     {name, value; ...} settings changed for this run
%                           (written to meta\run_changes.txt); {} = none recorded
%   Every run folder also gets meta\run_cfg.mat with the full cfg.
%
%   Steps:
%     1. run folder: pointer to the last run / choose / new (registry)
%     2. inputs (load_inputs) and common parameters (build_params)
%     3. scenario grid (budget x land x beta x ramps), optional TEST_CELLS filter
%     4. per scenario: skip if done, budget pre-check against the cost-min of its
%        land cap, solve, save results_heavy.mat and kpi_row.csv
%     5. KPI_summary.csv/.mat and the version index
%
%   Skip logic per scenario folder:
%     missing                         -> run
%     has results_heavy.mat           -> skip (completed)
%     has infeasible_budget.txt       -> skip (budget below cost-min)
%     has error.txt only              -> skip (failed, not rerun)
%     exists but none of the above    -> run (incomplete)

    t_batch    = tic;
    scriptName = 'OPT_ONE_SENS';                % name of the run tree under runsRoot
    regRoot    = fullfile(MP.runsRoot, scriptName);

    %% ---------- 1. run folder ----------
    outDir  = select_out_dir(cfg, MP, entry, regRoot);
    dirs    = make_run_dirs(outDir);
    save(fullfile(dirs.meta, 'run_cfg.mat'), 'cfg');               % record: all settings of this run
    if ~isempty(entry.changes)                                       % record: what differs from the defaults
        write_text(fullfile(dirs.meta, 'run_changes.txt'), [changes_text(entry.changes) newline]);
    end
    write_text(fullfile(regRoot, 'latest', 'pointer.txt'), sprintf('%s\n', outDir));
    runInfo   = registry('load_run', outDir);   % [] for runs created before the registry
    stateFile = fullfile(dirs.meta, 'batch_state.json');
    init_state(stateFile, scriptName, outDir);

    %% ---------- 2. inputs and common parameters ----------
    D        = load_inputs(MP.xlsFile);         % Excel data as is
    P_common = build_params(cfg, D);            % demand path, retirement, land, build limits

    %% ---------- 3. scenarios ----------
    Sc   = build_scenarios(cfg, P_common, runInfo);
    nAll = numel(Sc);
    update_state(stateFile, struct('created_at', datestr(now, 31), 'total', nAll, ...
        'script', scriptName, 'outDir', outDir));

    KPI_VARNAMES = kpi_columns();

    %% ---------- cost-min cache (budget feasibility pre-check) ----------
    doPreCheck  = strcmp(cfg.OBJECTIVE, 'emissions') && cfg.SKIP_INFEASIBLE_BUDGETS;
    cmCacheFile = fullfile(outDir, 'costmin_cache.mat');
    CM = table('Size', [0 8], ...
        'VariableTypes', {'double','double','double','double','double','double','double','string'}, ...
        'VariableNames', {'Area','Beta','SolarRampX','BattRampX','NucRampX','RE_TARGET_2050','CostMin_NIS','Status'});
    if isfile(cmCacheFile)
        Lcm = load(cmCacheFile, 'CM');  CM = Lcm.CM;  clear Lcm
    end

    %% ---------- 4. run loop ----------
    nToRun = sum(arrayfun(@(k) scenario_status(fullfile(dirs.scen, Sc(k).name)) == "", 1:nAll));
    fprintf('Total scenarios: %d | To run: %d | Skipped: %d\n', nAll, nToRun, nAll - nToRun);

    runCounter = 0;
    for k = 1:nAll
        scName = Sc(k).name;
        scDir  = fullfile(dirs.scen, scName);

        reasonSkip = scenario_status(scDir);
        if reasonSkip ~= ""
            fprintf('[SKIP] %s - %s\n', scName, reasonSkip);
            continue;
        end

        % ---- budget feasibility pre-check (cost-min of this land cap, cached) ----
        costMinK = NaN;  gapPctK = NaN;
        if doPreCheck
            [costMinK, cmStatK, CM] = get_costmin(CM, cmCacheFile, Sc(k), cfg.RE_TARGET_2050, P_common, outDir);
            [budgetStatus, gapPctK] = classify_budget(Sc(k).maxCost, costMinK, cmStatK);
            if budgetStatus ~= "RUN"
                if ~isfolder(scDir), mkdir(scDir); end
                write_infeasible_row(scDir, scName, Sc(k), budgetStatus, costMinK, gapPctK, KPI_VARNAMES);
                fprintf('[%s] %s - budget %.4g bn NIS vs cost-min %.4g bn NIS (%.2f%%), not solved\n', ...
                    budgetStatus, scName, Sc(k).maxCost/1e9, costMinK/1e9, gapPctK);
                continue;
            end
        end

        runCounter = runCounter + 1;
        print_banner(sprintf('=== [%2d/%2d] %s ===', runCounter, nToRun, scName));
        if ~isfolder(scDir), mkdir(scDir); end
        diary(fullfile(scDir, 'run.log'));
        try
            run_one_scenario(Sc(k), scDir, P_common, costMinK, gapPctK, KPI_VARNAMES);
            mark_completed(stateFile, scName, k, nAll, scriptName, outDir);
        catch ME
            fprintf(2, 'ERROR in scenario %s: %s\n', scName, ME.message);
            write_text(fullfile(scDir, 'error.txt'), sprintf('%s\n', getReport(ME, 'extended', 'hyperlinks', 'off')));
            % continue to next scenario
        end
        diary off;
    end

    %% ---------- 5. KPI summary and version index ----------
    write_kpi_summary(dirs, KPI_VARNAMES, CM, cfg.RE_TARGET_2050, Sc);
    if ~isempty(runInfo)
        try
            registry('rebuild', runInfo.version, regRoot);
        catch ME
            warning('Index not updated: %s', ME.message);
        end
    end

    totalSec = toc(t_batch);
    totalDur = seconds(totalSec);
    totalDur.Format = 'hh:mm:ss';
    fprintf('\nTOTAL batch time: %s (%.1f min, %.2f hr)\n', char(totalDur), totalSec/60, totalSec/3600);
    fprintf('OutDir: %s\n', outDir);
end

%% ============================================================
%  RUN FOLDER
% ============================================================
function outDir = select_out_dir(cfg, MP, entry, regRoot)
% Existing run folder (pointer.txt / chosen) or a new registered one.
    latestDir = fullfile(regRoot, 'latest');
    if ~isfolder(latestDir), mkdir(latestDir); end
    ptrFile = fullfile(latestDir, 'pointer.txt');

    outDir = '';
    % 1) last run folder from the pointer
    if isfile(ptrFile) && ~cfg.AUTO_NEW_RUN
        try
            cand = strtrim(fileread(ptrFile));
            if isfolder(cand)
                fprintf('Found existing run folder via pointer:\n  %s\n', cand);
                resp = input('Use this folder (U), choose another (C), or create new (N)? [U/C/N]: ', 's');
                if isempty(resp), resp = 'U'; end
                switch upper(resp(1))
                    case 'U'
                        outDir = cand;
                    case 'C'
                        outDir = choose_dir(MP.runsRoot);
                    case 'N'
                        % handled below
                    otherwise
                        warning('Unrecognized choice, creating new run folder.');
                end
            end
        catch
            warning('Could not read or use pointer.txt, will create or select folder anew.');
        end
    end

    % 2) still empty: choose an existing folder or create a new one
    if isempty(outDir)
        if cfg.AUTO_NEW_RUN
            resp2 = 'N';                                  % automated run: always a new folder
        else
            resp2 = input('Create new run folder (N) or choose existing (C)? [N/C]: ', 's');
        end
        if isempty(resp2), resp2 = 'N'; end
        switch upper(resp2(1))
            case 'C'
                outDir = choose_dir(MP.runsRoot);
            case 'N'
                regCfg            = cfg;                  % registry reads the settings it records
                regCfg.REG_ROOT   = regRoot;
                regCfg.codeFile   = entry.scriptFile;     % entry script: snapshot only (run settings)
                regCfg.codeFiles  = model_code_files();   % fingerprinted model code
                regCfg.dataFile   = MP.xlsFile;
                outDir = registry('new_run', regCfg);
            otherwise
                error('Unrecognized choice. Aborting.');
        end
    end
end

function d = choose_dir(startDir)
    d = uigetdir(startDir, 'Select existing run folder');
    if isequal(d, 0), error('No folder selected. Aborting.'); end
end

function files = model_code_files()
% Code whose change can change the results: everything in model\ and runner\.
    root  = fileparts(fileparts(mfilename('fullpath')));
    files = {};
    for sub = {'model', 'runner'}
        f = dir(fullfile(root, sub{1}, '*.m'));
        files = [files, fullfile({f.folder}, {f.name})]; %#ok<AGROW>
    end
    files = sort(files);
end

function dirs = make_run_dirs(outDir)
    dirs.out  = outDir;
    dirs.scen = fullfile(outDir, 'scenarios');
    dirs.tbls = fullfile(outDir, 'tables');
    dirs.logs = fullfile(outDir, 'logs');
    dirs.meta = fullfile(outDir, 'meta');
    for dd = {dirs.out, dirs.scen, dirs.tbls, dirs.logs, dirs.meta}
        if ~isfolder(dd{1}), mkdir(dd{1}); end
    end
end

%% ============================================================
%  STATE FILE (meta\batch_state.json)
% ============================================================
function init_state(stateFile, scriptName, outDir)
    if isfile(stateFile), return; end
    S0 = struct();
    S0.created_at      = datestr(now, 31);
    S0.total           = 0;
    S0.completed_names = {};
    S0.script          = scriptName;
    S0.outDir          = outDir;
    S0.next_index      = 1;
    write_text(stateFile, jsonencode(S0, 'PrettyPrint', true));
end

function update_state(stateFile, fields)
% Merge the given fields into the state file (keeps completed_names / next_index).
    try
        S = jsondecode(fileread(stateFile));
    catch
        S = struct();
    end
    for f = fieldnames(fields)'
        S.(f{1}) = fields.(f{1});
    end
    if ~isfield(S, 'completed_names') || isempty(S.completed_names)
        S.completed_names = {};
    end
    if ~isfield(S, 'next_index')
        S.next_index = 1;
    end
    write_text(stateFile, jsonencode(S, 'PrettyPrint', true));
end

function mark_completed(stateFile, scName, k, nAll, scriptName, outDir)
    try
        S = jsondecode(fileread(stateFile));
    catch
        S = struct();
    end
    if ~isfield(S, 'completed_names') || isempty(S.completed_names)
        S.completed_names = {};
    end
    if ~ismember(scName, S.completed_names)
        S.completed_names{end+1} = scName;
    end
    S.next_index = k + 1;
    S.total      = nAll;
    S.script     = scriptName;
    S.outDir     = outDir;
    write_text(stateFile, jsonencode(S, 'PrettyPrint', true));
end

%% ============================================================
%  SCENARIOS
% ============================================================
function Sc = build_scenarios(cfg, P_common, runInfo)
% Grid: solar ramp x battery ramp x budget x land x beta; then the TEST_CELLS filter.
    Sc  = struct('name', {}, 'meta', {}, 'maxCost', {}, 'maxAreaSolar', {}, 'maxRamp', {});
    sid = 0;
    nuc = cfg.ENABLE_NUCLEAR;
    for s = cfg.solarRampList
        for b = cfg.battRampList
            for B = cfg.budgetList
                for A = cfg.areaList
                    for beta = cfg.betaList
                        sid = sid + 1;
                        if isempty(runInfo)   % old run folder (resume only): keep the old names
                            scName = sprintf('S%03d_Sol%03d_Bat%03d_B%.1f_A%d', sid, s, b, B/1e11, A);
                            if cfg.ENABLE_BETA_SWEEP
                                scName = sprintf('%s_Beta%.1f', scName, beta);
                            end
                        else
                            scName = registry('scenario_name', runInfo, sid, B, A, beta, cfg.ENABLE_BETA_SWEEP);
                        end
                        Sc(sid).name            = scName;
                        Sc(sid).maxCost         = B;
                        Sc(sid).maxAreaSolar    = A;
                        Sc(sid).betaBattReserve = beta;
                        Sc(sid).meta            = struct('SolarRamp', s, 'BattRamp', b, 'NucRamp', 3*nuc);
                        % build-rate limit per build step [MW]: nuclear, solar, gas, coal, battery
                        Sc(sid).maxRamp         = [3 * nuc * P_common.p(1); ...
                                                   s * P_common.p(2); ...
                                                   50 * P_common.p(3); ...
                                                   0 * P_common.p(4); ...
                                                   b * P_common.p(5)];
                    end
                end
            end
        end
    end

    % optional: run only selected cells [budget(1e9) area(km2)]; [] = full grid
    TC = cfg.TEST_CELLS;
    if ~isempty(TC)
        keep = false(1, numel(Sc));
        for k = 1:numel(Sc)
            keep(k) = any(abs(Sc(k).maxCost/1e9 - TC(:,1)) < 1e-6 & Sc(k).maxAreaSolar == TC(:,2));
        end
        Sc = Sc(keep);
        fprintf('TEST MODE: %d scenarios selected\n', numel(Sc));
    end
end

function reason = scenario_status(scDir)
% "" = must run; otherwise the reason it is skipped.
    reason = "";
    if ~isfolder(scDir), return; end
    if isfile(fullfile(scDir, 'results_heavy.mat'))
        reason = "completed (results_heavy.mat exists)";
    elseif isfile(fullfile(scDir, 'infeasible_budget.txt'))
        reason = "recorded as infeasible budget (infeasible_budget.txt exists)";
    elseif isfile(fullfile(scDir, 'error.txt'))
        reason = "previous error (error.txt exists)";
    end
end

%% ============================================================
%  ONE SCENARIO
% ============================================================
function run_one_scenario(ScK, scDir, P_common, costMinK, gapPctK, KPI_VARNAMES)
% Solve one scenario and write results_heavy.mat + kpi_row.csv (or error.txt if no solution).
    t0 = tic;
    fprintf('Scenario: %s\n', ScK.name);
    fprintf('  maxCost      : %.3e NIS\n', ScK.maxCost);
    fprintf('  maxAreaSolar : %.1f km^2\n', ScK.maxAreaSolar);
    fprintf('  maxRamp      : [%.1f %.1f %.1f %.1f %.1f] MW per period\n', ScK.maxRamp);

    RES = solve_opt_one_once(ScK.maxCost, ScK.maxAreaSolar, ScK.maxRamp, ScK.betaBattReserve, P_common);

    % no solution vector -> failed run, nothing saved
    hasX = isfield(RES,'result') && isstruct(RES.result) && isfield(RES.result,'x') && ~isempty(RES.result.x);
    if ~hasX
        statusStr = "UNKNOWN_STATUS";
        if isfield(RES,'ResultStatus') && ~isempty(RES.ResultStatus)
            statusStr = string(RES.ResultStatus);
        elseif isfield(RES.result,'status') && ~isempty(RES.result.status)
            statusStr = string(RES.result.status);
        end
        fprintf(2,'[NO SOLUTION] %s - status=%s (no incumbent x). Marking error and skipping save.\n', ScK.name, statusStr);
        write_text(fullfile(scDir, 'error.txt'), sprintf('No incumbent solution vector (result.x missing/empty).\nStatus: %s\n', statusStr));
        return;
    end

    save(fullfile(scDir, 'results_heavy.mat'), 'RES', '-v7.3');

    durSec = toc(t0);
    dur = seconds(durSec);  dur.Format = 'hh:mm:ss';
    fprintf('...%s finished in %s (%.1f min, %.2f hr)\n', ScK.name, char(dur), durSec/60, durSec/3600);

    kpiRow = kpi_row(RES, ScK, costMinK, gapPctK, durSec / 3600, KPI_VARNAMES);
    writetable(kpiRow, fullfile(scDir, 'kpi_row.csv'));
end

%% ============================================================
%  KPI TABLE
% ============================================================
function names = kpi_columns()
% Column list used for every KPI row (order = column order in the CSV files).
    names = { ...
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
end

function T = kpi_row(RES, ScK, costMin, gapPct, runtimeHrs, KPI_VARNAMES)
% One KPI row of a solved scenario, columns in KPI_VARNAMES order.
    s = struct();
    s.Scenario     = string(ScK.name);
    s.NucRampX     = ScK.meta.NucRamp;
    s.SolarRampX   = ScK.meta.SolarRamp;
    s.BattRampX    = ScK.meta.BattRamp;
    s.MaxCost      = ScK.maxCost;
    s.MaxAreaSolar = ScK.maxAreaSolar;
    s.BetaX        = ScK.betaBattReserve;

    % scalar KPIs taken from RES under the same name
    fromRES = {'TotalCost_AllYears','TotalEmissions_AllYears','TotalExternalities_AllYears', ...
               'TotalOPEX_AllYears','TotalCAPEX_AllYears', ...
               'Emissions_BaseYear','Emissions_TargetYear','Externalities_BaseYear','Externalities_TargetYear', ...
               'OPEX_BaseYear','OPEX_TargetYear','CAPEX_BaseYear','CAPEX_TargetYear', ...
               'TotalCost_BaseYear','TotalCost_TargetYear', ...
               'LCOE_AllYears_NIS_per_kWh','LCOE_BaseYearPlus1_NIS_per_kWh','LCOE_TargetYear_NIS_per_kWh', ...
               'RenewablesPct2050','SolarLand_km2','TotalDump_AllYears_MWh','Dump2050_MWh', ...
               'Dual_Land_Sum','Dual_Budget','LandFullYear'};
    for f = fromRES
        s.(f{1}) = RES.(f{1});
    end
    capNames = {'Cap2050_Nuclear','Cap2050_Solar','Cap2050_Gas','Cap2050_Coal','Cap2050_Battery'};
    for i = 1:5
        s.(capNames{i}) = RES.Cap2050(i);
    end

    s.CostMin_Area    = costMin;        % budget relative to the cost-min of this land cap (NaN if no pre-check)
    s.BudgetVsMin_pct = gapPct;
    s.Runtime_hrs     = runtimeHrs;
    s.ResultStatus    = "";
    s.MIPGap          = NaN;
    if isfield(RES, 'result') && isstruct(RES.result)
        if isfield(RES.result, 'status'), s.ResultStatus = string(RES.result.status); end
        if isfield(RES.result, 'mipgap'), s.MIPGap = RES.result.mipgap; end
    end

    T = struct2table(orderfields(s, KPI_VARNAMES));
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
    write_text(fullfile(scDir, 'infeasible_budget.txt'), sprintf( ...
        '%s\nBudget %.6g NIS, cost-min of this land cap %.6g NIS (%.3f%%).\nNot solved: a budget below the cost-min cannot be feasible.\n', ...
        budgetStatus, ScK.maxCost, costMin, gapPct));
end

function write_kpi_summary(dirs, KPI_VARNAMES, CM, reTarget, Sc)
% Collect every scenarios\*\kpi_row.csv into tables\KPI_summary.csv/.mat.
    fKPI = dir(fullfile(dirs.scen, '*', 'kpi_row.csv'));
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
                         CM.NucRampX == KPI_rows.NucRampX(r) & CM.RE_TARGET_2050 == reTarget & ...
                         CM.Status == "OPTIMAL", 1);
                if ~isempty(h)
                    KPI_rows.CostMin_Area(r)    = CM.CostMin_NIS(h);
                    KPI_rows.BudgetVsMin_pct(r) = 100 * (KPI_rows.MaxCost(r) / CM.CostMin_NIS(h) - 1);
                end
            end
        end
    end
    if isempty(KPI_rows)
        fprintf('\nNo KPI rows generated. Nothing to save.\n');
        return;
    end
    KPI = KPI_rows; %#ok<NASGU>
    writetable(KPI_rows, fullfile(dirs.tbls, 'KPI_summary.csv'));
    save(fullfile(dirs.tbls, 'KPI_summary.mat'), 'KPI', 'Sc', '-v7.3');
    fprintf('\nKPI summary saved to:\n  %s\n  %s\n', ...
        fullfile(dirs.tbls, 'KPI_summary.csv'), fullfile(dirs.tbls, 'KPI_summary.mat'));
end

%% ============================================================
%  COST-MIN PRE-CHECK
% ============================================================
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

%% ============================================================
%  SMALL HELPERS
% ============================================================
function print_banner(txt)
    line = repmat('=', 1, numel(txt));
    fprintf('\n%s\n%s\n%s\n\n', line, txt, line);
end

function write_text(file, txt)
% Write a text file in UTF-8 (silently skipped if the file cannot be opened, as before).
    fid = fopen(file, 'w', 'n', 'UTF-8');
    if fid > 0
        fwrite(fid, txt, 'char');
        fclose(fid);
    end
end
