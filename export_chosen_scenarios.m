function export_chosen_scenarios(baseDir, outFile, scenSet)
% EXPORT_CHOSEN_SCENARIOS  Collect everything the Treasury deck needs from the
% six chosen scenarios into one Excel file with five sheets:
%
%   Summary    one row per scenario   (cost split, emissions, RE, capacities, gas, build pace, land)
%   Yearly     one row per scenario x year 2023-2050
%   Hourly     one scenario, two 72-hour windows in 2050 (July and January)
%   InputDiff  every model input compared with scenario 1 (answers "are the inputs identical?")
%   README     definitions and constants
%
%   export_chosen_scenarios                          % folder dialog, the six main scenarios
%   export_chosen_scenarios(baseDir, '', 'main')     % six main scenarios -> chosen_scenarios_data.xlsx
%   export_chosen_scenarios(baseDir, '', 'sens')     % sensitivities      -> sensitivity_data.xlsx
%
% Extra sheet ByTech: NPV cost (investment, operations, carbon) and emissions by technology.
%
% The V4 folder must contain V4_index.mat (tables Scen and Runs).
% Scenarios are found by ScenarioName (unique), never by Scen number (duplicated in R03).

    %% ------------------------------------------------------------ settings
    % label | run | land cap km2 | budget NIS bn ([] = any)   (found by run + land + budget, never by Scen number)
    if nargin < 3 || isempty(scenSet), scenSet = 'main'; end
    switch lower(scenSet)
        case 'main'
            SCEN = {
                'Gas 12%',       3,  100,  440
                'Min cost 82%',  3,  800,  382.5
                'RE 90%',        3,  900,  385
                'RE 95%',        22, 3000, []
                'RE 98%',        24, 3000, []
                'RE 100%',       26, 3000, []
            };
            defName = 'chosen_scenarios_data.xlsx';
        case 'sens'
            SCEN = {
                'Base 400',          1,  400,  []
                'Base 600',          1,  600,  []
                'Base 1000',         1,  1000, []
                'High demand 400',   5,  400,  []
                'High demand 600',   5,  600,  []
                'High demand 1000',  5,  1000, []
                'Data centres 400',  15, 400,  []
                'Data centres 600',  15, 600,  []
                'Data centres 1000', 15, 1000, []
            };
            defName = 'sensitivity_data.xlsx';
        otherwise, error('scenSet must be ''main'' or ''sens''.');
    end
    HOURLY_SCEN    = 4;                     % row of SCEN used for the Hourly sheet
    HOURLY_WINDOWS = {'Jul', 2050, 7, 15;    % name, year, month, first day (72 h each)
                      'Jan', 2050, 1, 15};
    BCM_PER_TWH    = 0.2;                   % gas burned per TWh of gas-fired power (~50% efficiency)
    GAS_ALLOC_BCM  = 440;                   % domestic gas allocation used for the "crossing year"
    SRC = {'Nuclear','Solar','Gas','Coal','Battery'};

    %% ------------------------------------------------------------ paths and index
    if nargin < 1 || isempty(baseDir)
        baseDir = uigetdir('', 'Choose the V4 folder (contains V4_index.mat)');
        if isequal(baseDir, 0), disp('Cancelled.'); return; end
    end
    if nargin < 2 || isempty(outFile)
        outFile = fullfile(baseDir, defName);
    end
    I = load(fullfile(baseDir, 'V4_index.mat'), 'Scen', 'Runs');
    Scen = I.Scen;  Runs = I.Runs;
    sName = string(Scen.ScenarioName); %#ok<NASGU>

    nS = size(SCEN, 1);
    sumRows = {};  yrTabs = cell(nS,1);  P0 = [];  diffRows = {};  hourTab = table();  techRows = {};
    if ~strcmpi(scenSet,'main'), HOURLY_SCEN = 0; end

    for k = 1:nS
        label = SCEN{k,1};  runNo = SCEN{k,2};  area = SCEN{k,3};  bud = SCEN{k,4};

        % ---- find the scenario in the index (run + land cap + budget, OPTIMAL only)
        m = Scen.Run == runNo & Scen.Area == area & string(Scen.Status) == "OPTIMAL";
        if ~isempty(bud), m = m & abs(Scen.Budget/1e9 - bud) < 0.01; end
        idx = find(m);
        if numel(idx) ~= 1
            error('Scenario "%s" (run %d, %d km2): found %d matching rows in the index.', label, runNo, area, numel(idx));
        end
        row  = Scen(idx,:);
        rrow = Runs(Runs.Run == row.Run, :);
        file = fullfile(baseDir, char(string(row.RelPath)), 'results_heavy.mat');
        if ~isfile(file), error('Missing file:\n  %s', file); end
        fprintf('%d/%d  %-13s  %s\n', k, nS, label, string(row.ScenarioName));

        S = load(file, 'RES');  R = S.RES;  P = R.P;  clear S

        % ---- yearly arrays, all as years x sources (28 x 5) or years x 1
        nY  = 28;  yrs = (2023:2022+nY).';
        gen = ys(R.genYear, nY);                 % MWh
        cap = ys(R.capYear, nY);                 % MW
        leg = ys(getf(P,'legacyYear',zeros(nY,5)), nY);
        rmp = ys(getf(P,'rampYear',nan(nY,5)), nY);
        cpx = ys(P.Capex, nY);                   % NIS per MW, by year
        life = getf(P,'lifeTime',[60 30 30 30 20]);  life = life(:).';
        dem = col(getf(R,'demYear', sum(gen,2)), nY);
        emi = col(R.emitYear, nY);
        df  = col(P.df_yearly, nY);
        cY  = col(R.capexYear, nY);  oY = col(R.opexYear, nY);  eY = col(R.ExternalitiesYear, nY);
        lco = col(getf(R,'lcoeYear_kWh', nan(nY,1)), nY);
        are = col(getf(R,'areaYear', nan(nY,1)), nY);
        dLd = col(getf(R,'Dual_Land_year', nan(nY,1)), nY);

        % ---- new capacity coming online each year (vintage method, includes battery replacement)
        newc = cap - leg;  build = zeros(nY,5);
        for s = 1:5
            for y = 1:nY
                alive = sum(build(max(1,y-life(s)+1):y-1, s));
                build(y,s) = max(newc(y,s) - alive, 0);
            end
        end
        invest = build .* cpx / 1e9;             % NIS bn, undiscounted estimate

        gasBCM = gen(:,3)/1e6 * BCM_PER_TWH;  gasCum = cumsum(gasBCM);
        lcoD   = lco .* (cY + oY) ./ (cY + oY + eY);
        re     = 100 * sum(gen(:,[1 2 5]),2) ./ sum(gen,2);

        % ---- Yearly sheet
        T = table(repmat(string(label),nY,1), yrs, dem/1e6, re, emi/1e6, ...
            'VariableNames', {'Scenario','Year','Demand_TWh','RE_pct','Emis_Mt'});
        for s = 1:5, T.(['Gen_' SRC{s} '_TWh']) = gen(:,s)/1e6; end
        for s = 1:5, T.(['Cap_' SRC{s} '_GW'])  = cap(:,s)/1e3; end
        for s = 1:5, T.(['New_' SRC{s} '_GW'])  = build(:,s)/1e3; end
        T.RampLimit_Solar_GW = rmp(:,2)/1e3;   T.RampLimit_Batt_GW = rmp(:,5)/1e3;
        T.Invest_bn_undisc   = sum(invest,2);
        T.CAPEX_bn_disc = cY/1e9;  T.OPEX_bn_disc = oY/1e9;  T.Carbon_bn_disc = eY/1e9;
        T.DiscountFactor = df;
        T.CAPEX_bn = cY./df/1e9;   T.OPEX_bn = oY./df/1e9;   T.Carbon_bn = eY./df/1e9;
        T.LCOE_total_NIS_kWh = lco;  T.LCOE_direct_NIS_kWh = lcoD;
        T.Land_km2 = are;  T.LandShadow = dLd;
        T.Gas_BCM = gasBCM;  T.Gas_BCM_cum = gasCum;
        yrTabs{k} = T;

        % ---- Summary sheet
        tot = [R.TotalCAPEX_AllYears R.TotalOPEX_AllYears R.TotalExternalities_AllYears]/1e9;
        [mxS, iS] = max(build(:,2));  [mxB, iB] = max(build(:,5));
        crossYr = yrs(find(gasCum > GAS_ALLOC_BCM, 1));  if isempty(crossYr), crossYr = NaN; end
        sh50 = 100 * gen(end,:) / sum(gen(end,:));
        sumRows(end+1,:) = {string(label), string(row.ScenarioName), string(rrow.RunID), string(row.Objective), ...
            string(row.Ramp), double(row.RETarget2050), R.meta.maxCost/1e9, R.meta.maxAreaSolar, ...
            R.TotalCost_AllYears/1e9, tot(1), tot(2), tot(3), tot(1)+tot(2), R.TotalEmissions_AllYears/1e6, ...
            R.RenewablesPct2050, getf(R,'LCOE_AllYears_NIS_per_kWh',NaN), lco(end), lcoD(end), ...
            are(end), getf(R,'LandFullYear',NaN), ...
            cap(end,2)/1e3, cap(end,5)/1e3, cap(end,3)/1e3, cap(end,1)/1e3, ...
            sh50(2), sh50(5), sh50(3), sum(build(:,3))/1e3, ...
            sum(gen(:,3))/1e6, gasCum(end), gasBCM(end), crossYr, ...
            mxS/1e3, yrs(iS), mxB/1e3, yrs(iB), sum(invest(:)), ...
            string(rrow.CodeMD5), string(rrow.DataMD5)}; %#ok<AGROW>

        % ---- ByTech: NPV cost and lifecycle emissions by technology
        bc = ys(getf(R,'buildCostYearBySource',nan(nY,5)), nY);
        oc = ys(getf(R,'opCostYearBySource',nan(nY,5)), nY);
        ec = ys(getf(R,'extCostYearBySource',nan(nY,5)), nY);
        ef = getf(P,'c',nan(1,5));  ef = ef(:).';
        for s = 1:5
            techRows(end+1,:) = {string(label), string(SRC{s}), sum(bc(:,s))/1e9, sum(oc(:,s))/1e9, sum(ec(:,s))/1e9, ...
                (sum(bc(:,s))+sum(oc(:,s)))/1e9, sum(gen(:,s))*ef(s)/1e6, sum(gen(:,s))/1e6}; %#ok<AGROW>
        end

        % ---- InputDiff: compare every numeric input with scenario 1
        if k == 1, P0 = P; end
        fn = fieldnames(P0);
        for f = 1:numel(fn)
            a = P0.(fn{f});  if ~isfield(P, fn{f}), diffRows(end+1,:) = {string(label), string(fn{f}), "missing", NaN, NaN}; continue; end %#ok<AGROW>
            b = P.(fn{f});
            if ~isnumeric(a) || ~isnumeric(b) || isempty(a), continue; end
            if ~isequal(size(a), size(b))
                diffRows(end+1,:) = {string(label), string(fn{f}), "size differs", NaN, NaN}; %#ok<AGROW>
            elseif ~isequal(a, b)
                d = abs(double(a(:)) - double(b(:)));
                diffRows(end+1,:) = {string(label), string(fn{f}), "values differ", max(d), max(d ./ max(abs(double(a(:))), eps))}; %#ok<AGROW>
            end
        end

        % ---- Hourly sheet (one scenario)
        if k == HOURLY_SCEN
            U = hs(R.U);  ch = R.ChB(:);  dp = R.Dump(:);  D = P.Demand(:);
            dim = [31 28 31 30 31 30 31 31 30 31 30 31];
            for w = 1:size(HOURLY_WINDOWS,1)
                [wn, yy, mm, dd] = HOURLY_WINDOWS{w,:};
                h0 = (yy-2023)*8760 + (sum(dim(1:mm-1)) + dd - 1)*24;
                h  = (h0+1 : h0+72).';
                ts = datetime(yy,mm,dd) + hours(0:71).';
                H = table(repmat(string(label),72,1), repmat(string(wn),72,1), ts, D(h)/1e3, ...
                    U(h,2)/1e3, U(h,5)/1e3, U(h,3)/1e3, U(h,4)/1e3, U(h,1)/1e3, ch(h)/1e3, dp(h)/1e3, ...
                    'VariableNames', {'Scenario','Window','Time','Demand_GW','Solar_to_load_GW', ...
                    'Batt_discharge_GW','Gas_GW','Coal_GW','Nuclear_GW','Batt_charge_GW','Curtailed_GW'});
                hourTab = [hourTab; H]; %#ok<AGROW>
            end
        end
        clear R P
    end

    %% ------------------------------------------------------------ write
    Sum = cell2table(sumRows, 'VariableNames', {'Scenario','ScenarioName','Run','Objective', ...
        'BuildSchedule','RETarget2050','Budget_bn','LandCap_km2', ...
        'TotalCost_bn','CAPEX_bn','OPEX_bn','Carbon_bn','DirectCost_bn','Emis_Mt', ...
        'RE2050_pct','LCOE_all_NIS_kWh','LCOE2050_total','LCOE2050_direct', ...
        'Land2050_km2','LandFullYear','Solar2050_GW','Batt2050_GW','Gas2050_GW','Nuc2050_GW', ...
        'Share2050_SolarDirect','Share2050_Batt','Share2050_Gas','NewGasBuilt_GW', ...
        'GasPower_TWh_cum','Gas_BCM_cum','Gas_BCM_2050','Year_cum_gas_over_alloc', ...
        'MaxSolarBuild_GW','MaxSolarBuild_Year','MaxBattBuild_GW','MaxBattBuild_Year', ...
        'Invest_bn_undisc','CodeMD5','DataMD5'});
    Yr = vertcat(yrTabs{:});
    Tech = cell2table(techRows, 'VariableNames', {'Scenario','Technology','Invest_bn','Operations_bn','Carbon_bn', ...
        'DirectCost_bn','Emis_Mt','Gen_TWh'});
    if isempty(diffRows), diffRows = {"all", "all fields", "identical to scenario 1", 0, 0}; end
    Dif = cell2table(diffRows, 'VariableNames', {'Scenario','InputField','Status','MaxAbsDiff','MaxRelDiff'});
    Rd = table(string({ ...
        'Costs in NIS bn. *_disc = discounted (NPV terms); without suffix = undiscounted real NIS.'; ...
        'LCOE_total includes carbon; LCOE_direct = LCOE_total x (CAPEX+OPEX)/(CAPEX+OPEX+Carbon) for that year.'; ...
        'New_*_GW: capacity coming online that year (capYear minus legacyYear, vintages tracked by lifetime).'; ...
        'Invest_bn_undisc: New_* x capital cost per MW of that year (estimate).'; ...
        sprintf('Gas_BCM = gas-fired TWh x %.2f BCM/TWh. Year_cum_gas_over_alloc uses %d BCM.', BCM_PER_TWH, GAS_ALLOC_BCM); ...
        'InputDiff: every numeric field of RES.P compared with scenario 1. rampYear and area/budget differ by design.'; ...
        'ByTech: costs are NPV (discounted) sums 2023-2050 by technology; Emis_Mt = generation x lifecycle factor P.c.'; ...
        sprintf('Created %s from %s', char(datetime('now')), baseDir)}), 'VariableNames', {'Notes'});

    if isfile(outFile), delete(outFile); end
    writetable(Sum, outFile, 'Sheet', 'Summary');
    writetable(Yr,  outFile, 'Sheet', 'Yearly');
    writetable(Tech, outFile, 'Sheet', 'ByTech');
    if ~isempty(hourTab), writetable(hourTab, outFile, 'Sheet', 'Hourly'); end
    writetable(Dif, outFile, 'Sheet', 'InputDiff');
    writetable(Rd,  outFile, 'Sheet', 'README');
    fprintf('\nDone:\n  %s\n', outFile);
    if numel(unique(Sum.DataMD5)) > 1
        warning('Scenarios use different input files (DataMD5). See sheet InputDiff for what differs.');
    end
end

%% ------------------------------------------------------------ helpers
function A = ys(A, nY)      % -> years x sources (nY x 5)
    if size(A,1) == 5 && size(A,2) ~= 5, A = A.'; end
    A = A(1:nY, :);
end
function v = col(v, nY)     % -> nY x 1
    v = v(:);  v = v(1:nY);
end
function A = hs(A)          % hourly -> hours x sources
    if size(A,1) == 5 && size(A,2) ~= 5, A = A.'; end
end
function v = getf(S, f, def)
    if isfield(S, f), v = S.(f); else, v = def; end
end
