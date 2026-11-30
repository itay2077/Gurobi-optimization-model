function run_sensitivities(which, mode)
% RUN_SENSITIVITIES  Run the sensitivity analyses of the paper (Methods 2.4, spec v2).
%
%   run_sensitivities('base', 'dry')  % print what would run (no solving, no files written)
%   run_sensitivities('base')         % D1, A15, A15L, B06, B025, B0 - Excel switches OFF
%   run_sensitivities('D2')           % data centres - Excel 'Read Me'!B2 = 1           (6 runs)
%   run_sensitivities('S')            % storage cost x1.5 - Excel 'Read Me'!B3 = 1.5 (4 runs)
%   run_sensitivities({'D1','B0'})    % any subset of setting ids
%   run_sensitivities('A15L')         % deployment x2 at 1,500 and 2,000 km2 (added 2.11)   (10 runs)
%
% Settings: runner\sensitivity_settings.m (the list) and runner\sensitivity_cfg.m
% (default_config + common sensitivity settings + the setting's changes).
% OPT_ONE_SENS.m and its THIS RUN block are NOT used here.
%
% Every setting is run in two phases, each as its own run (run_batch.m):
%   1) cost   : least-cost run per land cap  -> C* (TotalCost_AllYears)
%   2) emis   : emission-min with budgets = factor x C* (rounded UP to 0.01 bn NIS),
%               selected per land cap with TEST_CELLS
% After each phase yearly_export is run on the new run folder.
%
% Progress is logged in <runsRoot>\OPT_ONE_SENS\sens_log.csv; phases already
% logged as 'done' are skipped, so the function can simply be called again after
% an interruption. A combined table is written to sens_summary.csv.
%
% Before the first automated run after a code change: answer the registry
% question once by hand ("model code changed since V<n> was fingerprinted"),
% e.g. with one short OPT_ONE_SENS run, so the automated runs are not stopped by it.

    if nargin < 1 || isempty(which), which = 'base'; end
    if nargin < 2 || isempty(mode),  mode  = 'run';  end
    dry = strcmpi(mode, 'dry');

    root = fileparts(fileparts(mfilename('fullpath')));   % project root (this file is in runner\)
    addpath(root);
    setup_paths();
    MP      = machine_paths();
    addpath(MP.gurobiPath);
    regRoot = fullfile(MP.runsRoot, 'OPT_ONE_SENS');
    logFile = fullfile(regRoot, 'sens_log.csv');
    sumFile = fullfile(regRoot, 'sens_summary.csv');
    entry0  = struct('scriptFile', [mfilename('fullpath') '.m'], 'changes', {{}});

    S = select_settings(sensitivity_settings(), which);
    fprintf('\n===== run_sensitivities (%s, %s) : %d settings =====\n', ...
        strjoin(cellstr(string(which)), ','), mode, numel(S));

    % ---- Excel switch state must match every selected setting ----
    [dcSwitch, battMult] = read_excel_switches(MP.xlsFile);
    fprintf('Excel switches: DC (''Read Me''!B2) = %g, battery capex multiplier (''Read Me''!B3) = %g\n', dcSwitch, battMult);
    for k = 1:numel(S)
        [okX, need] = excel_ok(S(k).excel, dcSwitch, battMult);
        if ~okX && dry
            fprintf('  %s: needs Excel state "%s" (%s) - NOT the current state\n', S(k).id, S(k).excel, need);
        elseif ~okX
            error('Setting %s needs the Excel in state "%s" (%s). Set it, save the Excel, and call again.', ...
                S(k).id, S(k).excel, need);
        end
    end

    L = read_log(logFile);

    for k = 1:numel(S)
        s = S(k);
        fprintf('\n----- %s : %s -----\n', s.id, s.desc);

        % ===== phase 1: least cost =====
        [cfgC, chgC] = sensitivity_cfg(s, 'cost');
        costDir = logged_dir(L, s.id, 'cost');
        if dry
            fprintf('cost phase settings:\n%s\n', indent(changes_text(chgC)));
        elseif isempty(costDir)
            costDir = run_phase(cfgC, chgC, MP, entry0, logFile, s.id, 'cost');
            L = read_log(logFile);
        else
            fprintf('cost phase already done: %s\n', costDir);
        end

        % ===== phase 2: emission-min at factor x C* =====
        if dry
            fprintf('emis phase: budgets = ceil(f x C*(A) / 0.01 bn) for f = %s and A = %s (%d scenarios)\n', ...
                mat2str(s.factors), mat2str(s.areas), numel(s.factors) * numel(s.areas));
            continue
        end
        if ~isempty(logged_dir(L, s.id, 'emis'))
            fprintf('emis phase already done: %s\n', logged_dir(L, s.id, 'emis'));
            continue
        end
        Kc = read_kpi(costDir);
        TC = zeros(0, 2);  B = [];
        for A = s.areas
            r = find(Kc.MaxAreaSolar == A, 1);
            if isempty(r) || ~strcmpi(string(Kc.ResultStatus(r)), "OPTIMAL")
                warning('No OPTIMAL least-cost result for %s at %g km2 - skipped in the emis phase.', s.id, A);
                continue
            end
            Cstar = Kc.TotalCost_AllYears(r);
            for f = s.factors
                b = ceil(f * Cstar / 1e7) * 1e7;          % NIS, rounded up to 0.01 bn
                B(end+1) = b;  TC(end+1, :) = [b / 1e9, A]; %#ok<AGROW>
            end
        end
        if isempty(TC)
            warning('Nothing to run in the emis phase of %s.', s.id);
            continue
        end
        [cfgE, chgE] = sensitivity_cfg(s, 'emis', B, TC);
        emisDir = run_phase(cfgE, chgE, MP, entry0, logFile, s.id, 'emis');
        L = read_log(logFile);

        append_summary(sumFile, s, costDir, emisDir, s.factors);
    end
    fprintf('\n===== run_sensitivities finished =====\nLog: %s\nSummary: %s\n', logFile, sumFile);
end

%% ===================== settings selection =====================
function S = select_settings(S, which)
    ids = {S.id};
    if ischar(which) || isstring(which)
        w = char(which);
        switch upper(w)
            case 'BASE', pick = strcmp({S.excel}, 'base');
            case 'ALL',  pick = true(size(S));            % dry runs only make sense here
            otherwise,   pick = strcmpi(ids, w);
        end
    else
        pick = ismember(lower(ids), lower(cellstr(which)));
    end
    if ~any(pick), error('No setting matches "%s". Ids: %s', strjoin(cellstr(string(which)), ','), strjoin(ids, ', ')); end
    S = S(pick);
end

%% ===================== running one phase =====================
function outDir = run_phase(cfg, changes, MP, entry, logFile, id, phase)
% One run (run_batch) for one phase, then yearly_export; logged in sens_log.csv.
    entry.changes = changes;
    fprintf('%s phase settings:\n%s\n', phase, indent(changes_text(changes)));
    t0 = tic;  status = 'done';  note = '';  outDir = '';
    try
        outDir = run_batch(cfg, MP, entry);
        yearly_export(outDir);
    catch ME
        status = 'error';  note = ME.message;
        fprintf(2, '\n[run_sensitivities] %s %s failed: %s\n', id, phase, ME.message);
    end
    write_log(logFile, id, phase, status, outDir, toc(t0) / 60, note);
    if strcmp(status, 'error')
        error('Stopped at %s %s (see the log). Fix the cause and call run_sensitivities again; finished phases are skipped.', id, phase);
    end
end

%% ===================== Excel switches =====================
function [dc, mult] = read_excel_switches(xls)
    dc   = readmatrix(xls, 'Sheet', 'Read Me', 'Range', 'B2:B2');
    mult = readmatrix(xls, 'Sheet', 'Read Me', 'Range', 'B3:B3');
    if isempty(dc) || isnan(dc),     error('Could not read the DC switch (''Read Me''!B2) from %s', xls); end
    if isempty(mult) || isnan(mult), error('Could not read the battery capex multiplier (''Read Me''!B3) from %s', xls); end
end

function [ok, need] = excel_ok(state, dc, mult)
    switch state
        case 'base', ok = dc == 0 && mult == 1;   need = 'Read Me B2 = 0 and B3 = 1';
        case 'DC',   ok = dc == 1 && mult == 1;   need = 'Read Me B2 = 1 and B3 = 1';
        case 'S',    ok = dc == 0 && mult == 1.5; need = 'Read Me B2 = 0 and B3 = 1.5';
        otherwise,   ok = false;                  need = 'unknown state';
    end
end

%% ===================== log and summary =====================
function L = read_log(f)
    if isfile(f)
        L = readtable(f, 'TextType', 'string', 'Delimiter', ',');
    else
        L = table(string.empty(0,1), string.empty(0,1), string.empty(0,1), string.empty(0,1), zeros(0,1), string.empty(0,1), string.empty(0,1), ...
            'VariableNames', {'setting','phase','status','outDir','minutes','time','note'});
    end
end

function d = logged_dir(L, id, phase)
    d = '';
    if isempty(L), return; end
    r = find(L.setting == id & L.phase == phase & L.status == "done", 1, 'last');
    if ~isempty(r), d = char(L.outDir(r)); end
end

function write_log(f, id, phase, status, outDir, minutes, note)
    newFile = ~isfile(f);
    fid = fopen(f, 'a', 'n', 'UTF-8');
    if newFile, fprintf(fid, 'setting,phase,status,outDir,minutes,time,note\n'); end
    fprintf(fid, '%s,%s,%s,"%s",%.1f,%s,"%s"\n', id, phase, status, outDir, minutes, ...
        char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm')), strrep(note, '"', ''''));
    fclose(fid);
end

function K = read_kpi(runDir)
    f = fullfile(runDir, 'tables', 'KPI_summary.csv');
    if ~isfile(f), error('KPI_summary.csv not found in %s', runDir); end
    K = readtable(f, 'TextType', 'string');
end

function append_summary(sumFile, s, costDir, emisDir, factors)
    Kc = read_kpi(costDir);  Ke = read_kpi(emisDir);
    keep = {'MaxAreaSolar','MaxCost','ResultStatus','TotalCost_AllYears','TotalEmissions_AllYears', ...
            'RenewablesPct2050','Cap2050_Solar','Cap2050_Gas','Cap2050_Battery','SolarLand_km2', ...
            'Dual_Land_Sum','Dual_Budget','LandFullYear','BetaX','Runtime_hrs'};
    rows = table();
    for A = s.areas
        rc = find(Kc.MaxAreaSolar == A, 1);
        if isempty(rc), continue; end
        Cstar = Kc.TotalCost_AllYears(rc);
        t = Kc(rc, intersect(keep, Kc.Properties.VariableNames, 'stable'));
        t.setting = string(s.id); t.phase = "cost"; t.factor = 1; t.Cstar = Cstar;
        rows = [rows; t]; %#ok<AGROW>
        for f = factors
            b  = ceil(f * Cstar / 1e7) * 1e7;
            re = find(Ke.MaxAreaSolar == A & abs(Ke.MaxCost - b) < 1, 1);
            if isempty(re), continue; end
            t = Ke(re, intersect(keep, Ke.Properties.VariableNames, 'stable'));
            t.setting = string(s.id); t.phase = "emis"; t.factor = f; t.Cstar = Cstar;
            rows = [rows; t]; %#ok<AGROW>
        end
    end
    if isempty(rows), return; end
    rows = movevars(rows, {'setting','phase','factor','Cstar'}, 'Before', 1);
    if isfile(sumFile)
        old = readtable(sumFile, 'TextType', 'string');
        try
            rows = [old; rows];
        catch
            warning('sens_summary.csv has different columns - writing a new file next to it.');
            sumFile = strrep(sumFile, '.csv', sprintf('_%s.csv', char(datetime('now','Format','yyyyMMdd_HHmm'))));
        end
    end
    writetable(rows, sumFile);
end

%% ===================== small helpers =====================
function t = indent(txt)
    t = ['    ' strrep(txt, newline, [newline '    '])];
end
