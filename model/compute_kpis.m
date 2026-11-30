function RES = compute_kpis(result, model, L, P, maxCost, maxAreaSolar, maxRamp, t_start)
% COMPUTE_KPIS  Results of one solved scenario: solution, shadow prices, costs, KPIs.
%   RES = compute_kpis(result, model, L, P, maxCost, maxAreaSolar, maxRamp, t_start)
%     result   Gurobi output (solve_lp.m)
%     model, L LP and its layout (build_lp.m)
%     P        common parameters (build_params.m)
%     t_start  tic of the scenario start (for RES.runtime_sec)
%   Without a solution vector (time limit, infeasible, ...) RES holds the status
%   and NaN KPIs. Field names are the ones saved in results_heavy.mat.

    % ---------- Unpack parameters ----------
    n_sources       = P.n_sources;
    c               = P.c;
    lifeTime        = P.lifeTime;
    p               = P.p;
    EmissionsFactor = P.EmissionsFactor;
    cap             = P.Capex;
    op              = P.Opex;
    vr              = P.Var;
    Demand          = P.Demand;
    cf              = P.cf;
    cSolar_t        = P.cSolar_t;
    cBatt_t         = P.cBatt_t;
    startYr         = P.startYr;
    yearLen         = P.yearLen;
    T               = P.T;
    nYears          = P.nYears;
    CRF             = P.CRF;
    df_yearly       = P.df_yearly;
    retireOn        = P.ENABLE_RETIREMENT;

    TargetYear = 2050;    % KPI target year

    idxU = L.ix.U;  idxK = L.ix.K;  idxZ = L.ix.Z;
    idxChB = L.ix.ChB;  idxDump = L.ix.Dump;  idxE = L.ix.E;  idxC = L.ix.C;
    landRows = L.landRows;
    epsCost  = L.epsCost;
    ub       = model.ub;

    % ---------- status, runtime, objective ----------
    RES = struct();
    RES.result = result;
    RES.ResultStatus      = field_or(result, 'status',  "UNKNOWN_STATUS", true);
    RES.GurobiRuntime_sec = field_or(result, 'runtime', NaN, false);
    RES.MIPGap            = field_or(result, 'mipgap',  NaN, false);
    RES.ObjVal            = field_or(result, 'objval',  NaN, false);   % objective value (emissions or cost)

    runtime_sec       = toc(t_start);
    runtime_hours     = runtime_sec / 3600;
    RES.runtime_sec   = runtime_sec;
    RES.runtime_hours = runtime_hours;

    meta = struct('n_sources', n_sources, 'T', T, 'yearLen', yearLen, 'startYr', startYr, ...
                  'maxCost', maxCost, 'maxAreaSolar', maxAreaSolar, 'maxRamp', maxRamp);

    % ---------- no solution vector -> NaN KPIs (keep status/runtime/gap) ----------
    if ~(isfield(result,'x') && ~isempty(result.x))
        RES = no_solution(RES, n_sources, numel(landRows));
        meta.note = "No incumbent solution vector result.x (TimeLimit/NoSolution/Infeasible).";
        RES.meta  = meta;
        return;
    end

    % ---------- Extract solution ---------
    U = zeros(n_sources, T);
    K = zeros(n_sources, T);
    Z = zeros(n_sources, T);
    for i = 1:n_sources
        U(i,:) = result.x(idxU(i,1:T));
        K(i,:) = result.x(idxK(i,1:T));
        Z(i,:) = result.x(idxZ(i,1:T));
    end
    ChB  = result.x(idxChB(1:T));
    Dump = result.x(idxDump(1:T));
    E    = result.x(idxE(1:T));
    C    = result.x(idxC(1:T));

    % ---------- Shadow prices ----------
    % Units: objective units per unit of constraint.
    %   OBJECTIVE = 'emissions': land -> tCO2e per km^2 ; budget -> tCO2e per million NIS
    %   OBJECTIVE = 'cost'     : land -> million NIS per km^2 (budget not active)
    % Gurobi sign (minimisation): a binding '<' constraint has pi <= 0
    % (relaxing it lowers the objective). Values are reported as positive magnitudes.
    Dual_Land_year = NaN(numel(landRows),1);
    Dual_Budget    = NaN;
    if isfield(result,'pi') && ~isempty(result.pi)
        Dual_Land_year = -result.pi(landRows);
    end
    if isfield(result,'rc') && ~isempty(result.rc) && isfinite(ub(idxC(T)))
        % rc of C(T) at its upper bound = d(objective)/d(budget) = d(emissions)/d(budget) + epsCost.
        % Reported: emissions avoided per extra million NIS (0 if the budget does not bind).
        if result.x(idxC(T)) >= ub(idxC(T)) - 1e-6 * max(1, ub(idxC(T)))
            Dual_Budget = -result.rc(idxC(T)) + epsCost;
        else
            Dual_Budget = 0;
        end
    end
    % first year in which the land cap is full (level held during that year)
    landLevel   = model.A(landRows, :) * result.x + (maxAreaSolar - model.rhs(landRows));   % km2 in use, per row in tLand
    fullIdx     = find(landLevel >= maxAreaSolar - 1e-3, 1, 'first');
    LandFullYear = NaN;
    if ~isempty(fullIdx)
        LandFullYear = min(startYr + fullIdx - 1, startYr + nYears - 1);   % row k = level held in year startYr+k-1
    end

    % ---------- Post-solve totals (same logic as the cost constraint C7) ----------
    idxy_vec = ceil((1:T) / 8760);      % year index of every hour
    totalOPEX_fixed = 0;
    totalOPEX_var   = 0;

    % vintage builds Z (year-end hours) for the CAPEX annuities
    Z_built = zeros(n_sources, nYears);
    for y = 1:nYears
        Z_built(:,y) = Z(:, y*8760);
    end

    totalCAPEX = 0;
    for Y = 1:nYears
        capex_payment = 0;
        for y_build = 1:Y
            mw_built = Z_built(:, y_build) .* p;                  % Z is in blocks, times p = MW
            if retireOn
                alive = (Y - y_build) <= (lifeTime(:) - 1);       % annuity paid only over the lifetime
            else
                alive = true(n_sources,1);
            end
            capex_payment = capex_payment + alive .* mw_built .* (cap(y_build, :)' .* CRF');
        end
        totalCAPEX = totalCAPEX + sum(capex_payment) * df_yearly(Y);
    end

    year_end_hours  = 8760:8760:T;
    operating_hours = year_end_hours - 1;
    num_years       = length(year_end_hours);

    % fixed and variable OPEX (discounted), non-solar sources
    for i = 1:n_sources
        if i ~= 2
            hourly_var_cost   = vr(idxy_vec, i)' .* df_yearly(idxy_vec)';
            yearly_fixed_cost = op(1:num_years, i)' .* df_yearly(1:num_years)';
            totalOPEX_fixed = totalOPEX_fixed + sum(K(i, operating_hours) .* yearly_fixed_cost);
            totalOPEX_var   = totalOPEX_var + sum(U(i,:) .* hourly_var_cost);
        end
    end

    % fixed OPEX for solar (discounted)
    yearly_fixed_cost_solar = op(1:num_years, 2)' .* df_yearly(1:num_years)';
    totalOPEX_fixed = totalOPEX_fixed + sum(K(2, operating_hours) .* yearly_fixed_cost_solar);

    % variable OPEX for solar (discounted), on all generation cf*K
    hourly_solar_var_cost = vr(idxy_vec, 2)' .* df_yearly(idxy_vec)';
    solarOPEX_var_t = hourly_solar_var_cost .* (cf(:)' .* K(2,:));
    totalOPEX_var = totalOPEX_var + sum(solarOPEX_var_t);

    % externalities (carbon cost, discounted)
    totalExt = 0;
    for i = [1 3 4]
        totalExt = totalExt + sum(U(i,:) .* (c(i) * EmissionsFactor * df_yearly(idxy_vec)'));
    end
    % solar (all generation, cf*K) and battery discharge - same as in the budget constraint
    totalExt = totalExt + sum(cSolar_t(:)' .* cf(:)' .* K(2,:) .* (EmissionsFactor * df_yearly(idxy_vec)')) ...
                        + sum(cBatt_t(:)'  .* U(5,:)        .* (EmissionsFactor * df_yearly(idxy_vec)'));

    % total cost (present value)
    totalOPEX = totalOPEX_fixed + totalOPEX_var;
    totalCost_usage_build = totalOPEX + totalCAPEX + totalExt;
    remainingCost = maxCost - totalCost_usage_build;

    % solar land use
    maxSolarUsed  = max(landLevel);              % km2, vintage-based (CODE_VERSION 5)
    remainingArea = maxAreaSolar - maxSolarUsed;

    % total emissions
    totalEmis_t  = result.objval - epsCost * result.x(idxC(T));   % remove the tie-breaking term
    totalEmis_Mt = totalEmis_t / 1e6;

    endYr = startYr + nYears - 1;
    fprintf('\n=== SUMMARY (scenario) ===\n');
    fprintf('Horizon years           : %d to %d (%d years)\n', startYr, endYr, nYears);
    if strcmp(P.OBJECTIVE, 'cost')
        fprintf('Objective (min cost)    : %.4g billion NIS (emissions reported in the KPI table)\n', result.objval / 1e3);
    else
        fprintf('Minimum total emissions : %.3f MtCO2e (%.0f tCO2e)\n', totalEmis_Mt, totalEmis_t);
    end
    fprintf('Total cost (all years)  : %.3e NIS   (remaining %.3e)\n', totalCost_usage_build, remainingCost);
    fprintf('Solar land max          : %.2f km^2 (remaining %.2f km^2)\n', maxSolarUsed, remainingArea);
    fprintf('Optimization runtime    : %.2f mins (%.2f hours)\n', runtime_sec/60, runtime_hours);

    % ---------- Annual KPIs ----------
    genYear  = zeros(n_sources, nYears);
    capYear  = zeros(n_sources, nYears);
    emitYear = zeros(1, nYears);
    demYear  = zeros(1, nYears);
    areaYear = zeros(1, nYears);
    opCostYearBySource      = zeros(n_sources, nYears);
    extCostYearBySource     = zeros(n_sources, nYears);
    buildCostYearBySource   = zeros(n_sources, nYears);
    totalBuildCostPerSource = zeros(n_sources, 1);
    elecYear_PV = zeros(1, nYears);   % discounted energy for the LCOE

    for y = 1:nYears
        rng = (y-1)*yearLen + (1:yearLen);
        demYear(y) = sum(Demand(rng));
        df = df_yearly(y);

        % emissions, generation and build cost
        for i = 1:n_sources
            U_y = U(i, rng);
            K_y = K(i, rng(1));
            genYear(i,y) = sum(U_y);
            capYear(i,y) = K_y;

            % build cost per source this year (vintage based, annualized and discounted)
            capex_payment = 0;
            for y_build = 1:y
                if retireOn && (y - y_build) > (lifeTime(i) - 1)
                    continue;   % annuity already fully paid
                end
                mw_built = Z_built(i, y_build) * p(i);
                capex_payment = capex_payment + mw_built * (cap(y_build, i) * CRF(i));
            end
            buildCostYearBySource(i,y) = capex_payment * df;
            totalBuildCostPerSource(i) = totalBuildCostPerSource(i) + buildCostYearBySource(i,y);

            % annual emissions (physical, NOT discounted)
            if i == 2
                emitYear(y) = emitYear(y) + sum(cSolar_t(rng) .* (U_y' + ChB(rng) + Dump(rng)));
            elseif i == 5
                emitYear(y) = emitYear(y) + sum(cBatt_t(rng)  .* U_y');
            else
                emitYear(y) = emitYear(y) + c(i) * sum(U_y);
            end
        end

        % OPEX and externalities by source (discounted)
        for i = 1:n_sources
            fixedOpCost = op(y, i) * capYear(i,y) * df;
            if i == 2
                varOpCost = vr(y, 2) * sum(cf(rng) .* K(2, rng).') * df;
            elseif i == 5
                varOpCost = vr(y, 5) * genYear(5,y) * df;
            else
                varOpCost = vr(y, i) * genYear(i,y) * df;
            end
            opCostYearBySource(i,y) = fixedOpCost + varOpCost;

            if ismember(i, [1, 3, 4])
                extCost = c(i) * genYear(i,y) * EmissionsFactor * df;
            elseif i == 2
                extCost = sum(cSolar_t(rng) .* cf(rng) .* K(2, rng).') * EmissionsFactor * df;
            else
                extCost = sum(cBatt_t(rng) .* U(5, rng).') * EmissionsFactor * df;
            end
            extCostYearBySource(i,y) = extCost;
        end

        areaYear(y) = max(landLevel(y), landLevel(min(y+1, numel(landLevel))));   % km2 (vintage-based)
        elecYear_PV(y) = sum(genYear(:,y)) * df;
    end
    elecYear = sum(genYear, 1);          % annual energy to grid (physical)

    % annual costs (present value)
    capexYear = sum(buildCostYearBySource, 1);
    opexYear  = sum(opCostYearBySource, 1);
    ExternalitiesYear = sum(extCostYearBySource, 1);
    totalAnnualCost_actual = opexYear + capexYear + ExternalitiesYear;

    % LCOE per year and overall (PV of costs / PV of energy)
    lcoeYear_MWh = totalAnnualCost_actual ./ max(1, elecYear_PV);
    lcoeYear_kWh = lcoeYear_MWh / 1000;
    LCOE_AllYears_kWh = (sum(totalAnnualCost_actual) / max(1, sum(elecYear_PV))) / 1000;

    % macro totals
    TotalCost_AllYears          = sum(totalAnnualCost_actual);
    TotalEmissions_AllYears     = sum(emitYear);
    TotalExternalities_AllYears = sum(ExternalitiesYear);
    TotalOPEX_AllYears          = sum(opexYear);
    TotalCAPEX_AllYears         = sum(capexYear);

    % base and target years
    BaseYear = startYr;
    yBase    = 1;
    yBaseP1  = 2;
    yTarget  = TargetYear - startYr + 1;
    if yTarget < 1 || yTarget > nYears
        yTarget = NaN;
    end

    Emissions_BaseYear     = emitYear(yBase);
    Externalities_BaseYear = ExternalitiesYear(yBase);
    OPEX_BaseYear          = opexYear(yBase);
    CAPEX_BaseYear         = capexYear(yBase);
    TotalCost_BaseYear     = totalAnnualCost_actual(yBase);

    if ~isnan(yTarget)
        Emissions_TargetYear     = emitYear(yTarget);
        Externalities_TargetYear = ExternalitiesYear(yTarget);
        OPEX_TargetYear          = opexYear(yTarget);
        CAPEX_TargetYear         = capexYear(yTarget);
        TotalCost_TargetYear     = totalAnnualCost_actual(yTarget);
        LCOE_TargetYear_kWh      = lcoeYear_kWh(yTarget);
    else
        Emissions_TargetYear     = NaN;
        Externalities_TargetYear = NaN;
        OPEX_TargetYear          = NaN;
        CAPEX_TargetYear         = NaN;
        TotalCost_TargetYear     = NaN;
        LCOE_TargetYear_kWh      = NaN;
    end

    if nYears >= 2
        LCOE_BaseYearPlus1_kWh = lcoeYear_kWh(yBaseP1);
    else
        LCOE_BaseYearPlus1_kWh = NaN;
    end

    % 2050 shares and capacities
    y2050 = TargetYear - startYr + 1;
    if y2050 >= 1 && y2050 <= nYears
        rng2050 = (y2050-1)*yearLen + (1:yearLen);
        G_nuc  = sum(U(1, rng2050));
        G_sol  = sum(U(2, rng2050));
        G_batt = sum(U(5, rng2050));
        G_total_2050 = sum(U(:, rng2050), 'all');
        % RenewablesPct2050 counts nuclear as low-carbon ("renewable" in the KPI)
        RenewablesPct2050 = 100 * (G_nuc + G_sol + G_batt) / max(1, G_total_2050);
        Cap2050 = K(:, rng2050(end));
    else
        RenewablesPct2050 = NaN;
        Cap2050           = NaN(n_sources, 1);
    end

    % curtailment KPIs
    TotalDump_AllYears_MWh = sum(Dump);
    Dump2050_MWh = NaN;
    if y2050 >= 1 && y2050 <= nYears
        rng2050 = (y2050-1)*yearLen + (1:yearLen);
        Dump2050_MWh = sum(Dump(rng2050));
    end

    % ---------- Pack RES ----------
    RES.U = U;
    RES.K = K;
    RES.Z = Z;
    RES.ChB = ChB;
    RES.Dump = Dump;
    RES.E = E;
    RES.C = C;
    RES.P = P;

    RES.totalCost_usage_build = totalCost_usage_build;
    RES.remainingCost         = remainingCost;
    RES.maxSolarUsed          = maxSolarUsed;
    RES.remainingArea         = remainingArea;
    RES.totalEmissions        = TotalEmissions_AllYears;   % tCO2e (from emitYear; valid for both objectives)

    RES.genYear  = genYear;
    RES.capYear  = capYear;
    RES.emitYear = emitYear;
    RES.demYear  = demYear;
    RES.areaYear = areaYear;

    RES.opCostYearBySource    = opCostYearBySource;
    RES.extCostYearBySource   = extCostYearBySource;
    RES.buildCostYearBySource = buildCostYearBySource;
    RES.ExternalitiesYear     = ExternalitiesYear;
    RES.capexYear             = capexYear;
    RES.opexYear              = opexYear;
    RES.totalAnnualCost_actual= totalAnnualCost_actual;
    RES.elecYear              = elecYear;

    RES.lcoeYear_kWh                   = lcoeYear_kWh;
    RES.LCOE_AllYears_NIS_per_kWh      = LCOE_AllYears_kWh;
    RES.LCOE_BaseYearPlus1_NIS_per_kWh = LCOE_BaseYearPlus1_kWh;
    RES.LCOE_TargetYear_NIS_per_kWh    = LCOE_TargetYear_kWh;

    RES.TotalCost_AllYears          = TotalCost_AllYears;
    RES.TotalEmissions_AllYears     = TotalEmissions_AllYears;
    RES.TotalExternalities_AllYears = TotalExternalities_AllYears;
    RES.TotalOPEX_AllYears          = TotalOPEX_AllYears;
    RES.TotalCAPEX_AllYears         = TotalCAPEX_AllYears;

    RES.BaseYear   = BaseYear;
    RES.TargetYear = TargetYear;

    RES.TotalCost_BaseYear       = TotalCost_BaseYear;
    RES.TotalCost_TargetYear     = TotalCost_TargetYear;
    RES.Externalities_BaseYear   = Externalities_BaseYear;
    RES.Externalities_TargetYear = Externalities_TargetYear;
    RES.OPEX_BaseYear            = OPEX_BaseYear;
    RES.OPEX_TargetYear          = OPEX_TargetYear;
    RES.CAPEX_BaseYear           = CAPEX_BaseYear;
    RES.CAPEX_TargetYear         = CAPEX_TargetYear;
    RES.Emissions_BaseYear       = Emissions_BaseYear;
    RES.Emissions_TargetYear     = Emissions_TargetYear;

    RES.RenewablesPct2050 = RenewablesPct2050;
    RES.Cap2050           = Cap2050;
    RES.SolarLand_km2     = maxSolarUsed;

    RES.TotalDump_AllYears_MWh = TotalDump_AllYears_MWh;
    RES.Dump2050_MWh           = Dump2050_MWh;

    RES.Dual_Land_year = Dual_Land_year;        % row k = capacity level held in year startYr+k-1 (last row = end of 2050)
    RES.Dual_Land_Sum  = sum(Dual_Land_year, 'omitnan');
    RES.Dual_Budget    = Dual_Budget;
    RES.LandFullYear   = LandFullYear;

    RES.meta = meta;
end

%% ===================== local functions =====================
function v = field_or(s, name, default, asString)
% s.(name) if present and non-empty, else default (as string when asString).
    if isfield(s, name) && ~isempty(s.(name))
        v = s.(name);
        if asString, v = string(v); end
    else
        v = default;
    end
end

function RES = no_solution(RES, n_sources, nLandRows)
% NaN results for a scenario without a solution vector.
    RES.U = [];
    RES.K = [];
    RES.Z = [];
    RES.ChB = [];
    RES.Dump = [];
    RES.E = [];
    RES.C = [];

    nanFields = {'TotalCost_AllYears','TotalOPEX_AllYears','TotalExternalities_AllYears', ...
        'TotalCAPEX_AllYears','TotalEmissions_AllYears', ...
        'TotalCost_BaseYear','TotalCost_TargetYear','OPEX_BaseYear','Externalities_TargetYear', ...
        'Externalities_BaseYear','OPEX_TargetYear','CAPEX_BaseYear','CAPEX_TargetYear', ...
        'Emissions_BaseYear','Emissions_TargetYear', ...
        'LCOE_AllYears_NIS_per_kWh','LCOE_BaseYearPlus1_NIS_per_kWh','LCOE_TargetYear_NIS_per_kWh', ...
        'RenewablesPct2050','SolarLand_km2','TotalDump_AllYears_MWh','Dump2050_MWh', ...
        'Dual_Land_Sum','Dual_Budget','LandFullYear'};
    for f = nanFields
        RES.(f{1}) = NaN;
    end
    RES.Cap2050        = NaN(n_sources,1);
    RES.Dual_Land_year = NaN(nLandRows,1);
end
