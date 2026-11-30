function [model, L] = build_lp(maxCost, maxAreaSolar, maxRamp, betaBattReserve, P)
% BUILD_LP  Build the OPT ONE LP of one scenario (Gurobi model struct, not solved).
%   [model, L] = build_lp(maxCost, maxAreaSolar, maxRamp, betaBattReserve, P)
%     maxCost         budget [NIS] (upper bound on the cumulative cost C(T))
%     maxAreaSolar    solar land cap [km2]
%     maxRamp         build-rate cap per source [MW per year]
%     betaBattReserve battery capacity credit in the reserve margin (C13)
%     P               common parameters (build_params.m)
%   L: what compute_kpis needs about the LP layout
%     L.ix        column index functions (lp_index.m)
%     L.landRows  rows of the land constraint C6, L.tLand their hours
%     L.epsCost   tie-breaking coefficient on C(T) actually used in the objective
%     L.numVars
%
%   Constraints: C1 demand balance, C2 solar split, C2b U <= K, C3 capacity
%   dynamics with retirement, C4 build window, C5 nuclear build cycle, C6 land by
%   vintage, C7 discounted cost accumulation, C8 build-rate limit, C9-C11b battery,
%   C12b nuclear must-run, C13 reserve margin, C14 renewable share in 2050.

    % ---------- Unpack parameters ----------
    n_sources     = P.n_sources;
    c             = P.c;
    lifeTime      = P.lifeTime;
    p             = P.p;
    landAlpha     = P.landAlphaYear;     % km2/MW for PV entering service in each model year (CODE_VERSION 5)
    landAlphaLeg  = P.landAlphaLegacy;   % km2/MW for the existing (legacy) PV
    EmissionsFactor = P.EmissionsFactor;
    cap = P.Capex;
    op  = P.Opex;
    vr  = P.Var;
    % --- scaling for Gurobi numerical stability: monetary inputs in million NIS ---
    SCALE = 1e6;
    maxCost_opt = maxCost / SCALE;
    cap_opt     = cap / SCALE;
    op_opt      = op / SCALE;
    var_opt     = vr / SCALE;
    EF_opt      = EmissionsFactor / SCALE;

    E0            = P.E0;
    eta_ch        = P.eta_ch;
    eta_dis       = P.eta_dis;
    H_batt        = P.H_batt;

    Demand        = P.Demand;
    cf            = P.cf;
    cSolar_t      = P.cSolar_t;
    cBatt_t       = P.cBatt_t;

    startYr       = P.startYr;
    yearLen       = P.yearLen;
    T             = P.T;
    nYears        = P.nYears;
    CRF           = P.CRF;
    df_yearly     = P.df_yearly;
    legacyYear    = P.legacyYear;          % legacy capacity per year [MW]
    retireOn      = P.ENABLE_RETIREMENT;   % new builds retire after lifeTime, annuity truncated

    % ---------- Indexing ----------
    ix      = lp_index(n_sources, T);
    idxU    = ix.U;
    idxZ    = ix.Z;
    idxK    = ix.K;
    idxChB  = ix.ChB;
    idxDump = ix.Dump;
    idxE    = ix.E;
    idxC    = ix.C;
    numVars = ix.numVars;

    lb    = zeros(numVars, 1);
    ub    = inf(numVars, 1);
    vtype = repmat('C', 1, numVars);

    % Lower bounds for C(t)
    for t = 1:T
        lb(idxC(t)) = 0;
    end

    % Budget constraint: upper bound on the final hour only
    ub(idxC(T)) = maxCost_opt;

    % ---------- Objective: minimize total emissions ----------
    obj = zeros(numVars, 1);

    % Constant EF for thermal sources [1 3 4]
    for i = [1 3 4]
        obj(idxU(i,1:T)) = c(i);
    end

    % Time-varying EF for solar and battery
    obj(idxU(2,1:T))  = cSolar_t;     % solar to grid
    obj(idxU(5,1:T))  = cBatt_t;      % battery discharge to grid
    obj(idxDump(1:T)) = cSolar_t;     % curtailed solar charged to solar EF
    obj(idxChB(1:T))  = cSolar_t;     % solar sent to battery charged to solar EF

    % Tie-breaking cost term (emissions objective only); explained in default_config.m
    epsCost = 0;
    if isfield(P, 'EPS_COST') && strcmp(P.OBJECTIVE, 'emissions')
        epsCost = P.EPS_COST;               % tCO2e per million NIS
        obj(idxC(T)) = epsCost;
    end

    if strcmp(P.OBJECTIVE, 'cost')
        obj(:)         = 0;
        obj(idxC(T))   = 1;     % minimize total discounted cost (CAPEX + OPEX + carbon cost)
        ub(idxC(T))    = Inf;   % no budget constraint
    end

    % ---------- Constraints triplets ----------
    global I J V
    I = []; J = []; V = [];
    row   = 0;
    rhs   = [];
    sense = '';

    % (C1) Demand balance: sum_i U(i,t) = Demand(t)
    for t = 1:T
        row = row + 1;
        for i = 1:n_sources
            addCoef(row, idxU(i,t), 1);
        end
        rhs(row,1)   = Demand(t);
        sense(row,1) = '=';
    end

    % (C2) Solar split:
    % U_solar_grid(t) + ChB(t) + Dump(t) = cf(t) * K_solar(t)
    for t = 1:T
        row = row + 1;
        addCoef(row, idxU(2,t),   1);
        addCoef(row, idxChB(t),   1);
        addCoef(row, idxDump(t),  1);
        addCoef(row, idxK(2,t),  -cf(t));
        rhs(row,1)   = 0;
        sense(row,1) = '=';
    end

    % (C2b) U(i,t) <= K(i,t) for sources [1 3 4]
    for i = [1 3 4]
        for t = 1:T
            row = row + 1;
            addCoef(row, idxU(i,t), 1);
            addCoef(row, idxK(i,t), -1);
            rhs(row,1)   = 0;
            sense(row,1) = '<';
        end
    end

    % (C3) Capacity dynamics with retirement
    %   K(i,t) = K(i,t-1) + p*Z(i,t) - p*Z(i,t-L_i*8760) + [legacy(y+1) - legacy(y)]
    % Builds, new-build retirements and legacy retirements all happen at the
    % year-end hour t = 8760*y, so the new level holds for the following year.
    % With retireOn = false and a constant legacy schedule this equals version 2.
    for i = 1:n_sources
        Lh = lifeTime(i) * yearLen;            % lifetime in hours
        % t = 1
        row = row + 1;
        addCoef(row, idxK(i,1), 1);
        addCoef(row, idxZ(i,1), -p(i));
        rhs(row,1)   = legacyYear(i,1);
        sense(row,1) = '=';

        % t >= 2
        for t = 2:T
            row = row + 1;
            addCoef(row, idxK(i,t),   1);
            addCoef(row, idxK(i,t-1), -1);
            addCoef(row, idxZ(i,t),   -p(i));
            dLeg = 0;
            if mod(t, yearLen) == 0
                yE = t / yearLen;
                if yE < nYears
                    dLeg = legacyYear(i, yE+1) - legacyYear(i, yE);   % legacy retirement (<= 0)
                end
                if retireOn && t - Lh >= 1
                    addCoef(row, idxZ(i, t - Lh), p(i));             % vintage built L years ago retires
                end
            end
            rhs(row,1)   = dLeg;
            sense(row,1) = '=';
        end
    end

    % (C4) Build window for sources 2-5 (yearly, except last year for flexibility)
    for i = 1:n_sources
        for t = 1:T
            if (i ~= 1) && (mod(t,8760) ~= 0 || t > T-8760)
                row = row + 1;
                addCoef(row, idxZ(i,t), 1);
                rhs(row,1)   = 0;
                sense(row,1) = '=';
            end
        end
    end

    % (C5) Nuclear build only every 20 years
    for t = 1:T
        if mod(t, 8760*20) ~= 0
            row = row + 1;
            addCoef(row, idxZ(1,t), 1);
            rhs(row,1)   = 0;
            sense(row,1) = '=';
        end
    end

    % (C6) Solar land use by vintage (CODE_VERSION 5):
    %   alphaLegacy*legacyPV(year) + sum over vintages v alive at t of alpha(v+1)*p*Z(2,t_v) <= maxAreaSolar
    % A vintage built at the year-end hour t_v = 8760*v enters service in year v+1 and
    % keeps the land intensity of that year (sheet 'area') for its whole life.
    % Capacity changes only at year-end hours, so one row per capacity level is enough:
    % t = 1 (level of the first year) and t = 8760*y (level held during year y+1).
    tLand    = [1, yearLen:yearLen:T];
    landRows = zeros(numel(tLand), 1);
    for kL = 1:numel(tLand)
        tL = tLand(kL);
        if tL == 1, yLev = 1; else, yLev = min(tL / yearLen + 1, nYears); end   % year whose level holds at tL
        row = row + 1;
        for v = 1:nYears-1
            tv = v * yearLen;
            if tv <= tL && (~retireOn || tv + lifeTime(2) * yearLen > tL)       % vintage built and still in service
                addCoef(row, idxZ(2,tv), landAlpha(v+1) * p(2));
            end
        end
        rhs(row,1)   = maxAreaSolar - landAlphaLeg * legacyYear(2, yLev);
        sense(row,1) = '<';
        landRows(kL) = row;
    end

    % (C7) Sparse cost accumulation (discounted to present value)
    for t = 1:T
        idxy = ceil(t / 8760);
        df = df_yearly(idxy);

        row = row + 1;

        % C(t) - C(t-1)
        addCoef(row, idxC(t), 1);
        if t > 1
            addCoef(row, idxC(t-1), -1);
        end

        % 1. CAPEX on NEW builds Z: annuity paid from the build year for lifeTime
        %    years (retireOn) or to the end of the horizon (version 2)
        if mod(t, 8760) == 0
            for i = 1:n_sources
                if retireOn
                    yLast = min(nYears, idxy + lifeTime(i) - 1);
                else
                    yLast = nYears;
                end
                pv_multiplier = sum(df_yearly(idxy:yLast));
                annualized_capex = cap_opt(idxy,i) * p(i) * CRF(i);
                addCoef(row, idxZ(i,t), -annualized_capex * pv_multiplier);
            end
        end

        % 2. Fixed OPEX (discounted)
        if mod(t, 8760) == 0
            for i = 1:n_sources
                 addCoef(row, idxK(i,t-1), -op_opt(idxy,i) * df);
             end
        end

        % 3. Var-OPEX (discounted)
        addCoef(row, idxK(2,t), -var_opt(idxy,2) * cf(t) * df);
        for i = 1:n_sources
            if i ~= 2
                addCoef(row, idxU(i,t), -var_opt(idxy,i) * df);
            end
        end

        % 4. Externalities (carbon cost on ALL life-cycle emissions)
        for i = [1 3 4]
             addCoef(row, idxU(i,t), -c(i) * EF_opt * df);
        end
        addCoef(row, idxK(2,t), -cSolar_t(t) * cf(t) * EF_opt * df);   % solar: all generation (cf*K)
        addCoef(row, idxU(5,t), -cBatt_t(t)  * EF_opt * df);           % battery discharge

        rhs(row,1)   = 0;
        sense(row,1) = '=';
    end

    % (C8) Build-rate limit on NEW builds: p*Z(i,t) <= min(maxRamp(i), rampYear(i,y)), t = 8760*y
    % Applied to builds (not to the net change in K) so that replacing retired
    % capacity also counts against the limit. Without retirement this equals version 2.
    % rampYear holds the time-varying build-rate schedule (NaN = no schedule for that source)
    for i = 1:n_sources
        for y = 1:nYears-1
            t   = y * yearLen;
            lim = maxRamp(i);
            if ~isempty(P.rampYear)
                ry = P.rampYear(i, y);
                if ~isnan(ry), lim = min(lim, ry); end
            end
            row = row + 1;
            addCoef(row, idxZ(i,t), p(i));
            rhs(row,1)   = lim;
            sense(row,1) = '<';
        end
    end

    % (C9) Battery energy balance
    for t = 1:T
        row = row + 1;
        if t == 1
            addCoef(row, idxE(1),   1);
            addCoef(row, idxChB(1), -eta_ch);
            addCoef(row, idxU(5,1),  1/eta_dis);
            rhs(row,1)   = E0;
        else
            addCoef(row, idxE(t),     1);
            addCoef(row, idxE(t-1),  -1);
            addCoef(row, idxChB(t),  -eta_ch);
            addCoef(row, idxU(5,t),   1/eta_dis);
            rhs(row,1)   = 0;
        end
        sense(row,1) = '=';
    end

    % (C10) Battery energy capacity: E(t) <= H_batt * K_batt(t)
    for t = 1:T
        row = row + 1;
        addCoef(row, idxE(t),    1);
        addCoef(row, idxK(5,t), -H_batt);
        rhs(row,1)   = 0;
        sense(row,1) = '<';
    end

    % (C11) Battery power limits: charge/discharge <= K_batt(t)
    for t = 1:T
        % Charge limit
        row = row + 1;
        addCoef(row, idxChB(t), 1);
        addCoef(row, idxK(5,t), -1);
        rhs(row,1)   = 0;
        sense(row,1) = '<';

        % Discharge limit
        row = row + 1;
        addCoef(row, idxU(5,t), 1);
        addCoef(row, idxK(5,t), -1);
        rhs(row,1)   = 0;
        sense(row,1) = '<';
    end

    % (C11b) Energy-to-power coupling: U_batt(t) <= eta_dis * E(t-1)
    row = row + 1;
    addCoef(row, idxU(5,1), 1);
    rhs(row,1)   = eta_dis * E0;
    sense(row,1) = '<';

    for t = 2:T
        row = row + 1;
        addCoef(row, idxU(5,t), 1);
        addCoef(row, idxE(t-1), -eta_dis);
        rhs(row,1)   = 0;
        sense(row,1) = '<';
    end

    % Charge limited by headroom:
    % eta_ch * ChB(t) <= H_batt * K_batt(t) - E(t-1)
    row = row + 1;
    addCoef(row, idxChB(1),  eta_ch);
    addCoef(row, idxK(5,1), -H_batt);
    rhs(row,1)   = -E0;
    sense(row,1) = '<';

    for t = 2:T
        row = row + 1;
        addCoef(row, idxChB(t),  eta_ch);
        addCoef(row, idxK(5,t), -H_batt);
        addCoef(row, idxE(t-1),  1);
        rhs(row,1)   = 0;
        sense(row,1) = '<';
    end

    % (C12) Gas must-run U_gas(t) >= alpha * K_gas(t): not used (left out on purpose)

    % (C12b) Nuclear must-run: U_nuc(t) >= alpha_nuc * K_nuc(t)
    alpha_nuc = 1.0;
    for t = 1:T
        row = row + 1;
        addCoef(row, idxU(1,t), 1);
        addCoef(row, idxK(1,t), -alpha_nuc);
        rhs(row,1)   = 0;
        sense(row,1) = '>';
    end

    % (C13) Reserve margin at representative worst-case hours.
    % A 20% reserve margin on firm capacity in the most critical hours of each year:
    % the top 10 absolute peak demand hours and the top 10 peak demand hours with solar CF == 0.
    %   K_nuc(t) + K_gas(t) + K_coal(t) + beta*K_batt(t) >= 1.2 * (Demand(t) - U_solar(t))
    % Rearranged: K(1,t) + K(3,t) + K(4,t) + beta*K(5,t) + 1.2 * U(2,t) >= 1.2 * Demand(t)
    reserve_margin = 1.20;
    N_peaks = 10;   % number of critical hours sampled per category

    for y = 1:nYears
        rng = (y-1)*yearLen + (1:yearLen);
        year_demand = Demand(rng);
        year_cf = cf(rng);

        % top N absolute peak demand hours
        [~, sorted_all_idx] = sort(year_demand, 'descend');
        peak_hours_all = rng(sorted_all_idx(1:N_peaks));

        % top N peak demand hours with NO solar (CF == 0)
        zero_cf_local_idx = find(year_cf == 0);
        [~, sorted_night_idx] = sort(year_demand(zero_cf_local_idx), 'descend');
        num_night_peaks = min(N_peaks, length(sorted_night_idx));
        peak_hours_night = rng(zero_cf_local_idx(sorted_night_idx(1:num_night_peaks)));

        % combine and remove duplicates (a night hour can also be an absolute peak)
        critical_hours = unique([peak_hours_all, peak_hours_night]);

        for t_peak = critical_hours
            row = row + 1;
            addCoef(row, idxK(1, t_peak), 1);                  % firm capacity: nuclear, gas, coal
            addCoef(row, idxK(3, t_peak), 1);
            addCoef(row, idxK(4, t_peak), 1);
            addCoef(row, idxU(2, t_peak), reserve_margin);     % solar generation (moved to LHS)
            addCoef(row, idxK(5,t_peak), betaBattReserve);     % battery credit (ELCC approximation)
            rhs(row,1)   = reserve_margin * Demand(t_peak);
            sense(row,1) = '>';
        end
    end

    % (C14) Minimum renewable share in 2050 (hard constraint):
    % sum_t [U_gas(t) + U_coal(t)] <= (1 - RE_TARGET_2050) * sum_t Demand(t),  t in 2050
    if P.RE_TARGET_2050 > 0
        y2050  = 2050 - startYr + 1;
        rng50  = (y2050-1)*yearLen + (1:yearLen);
        row    = row + 1;
        for t = rng50
            addCoef(row, idxU(3,t), 1);
            addCoef(row, idxU(4,t), 1);
        end
        rhs(row,1)   = (1 - P.RE_TARGET_2050) * sum(Demand(rng50));
        sense(row,1) = '<';
    end

    % ---------- Build model ----------
    model.A          = sparse(I, J, V, row, numVars);
    model.obj        = obj;
    model.rhs        = rhs;
    model.sense      = sense;
    model.vtype      = vtype;
    model.lb         = lb;
    model.ub         = ub;
    model.modelsense = 'min';
    clear global I J V

    L = struct('ix', ix, 'landRows', landRows, 'tLand', tLand, 'epsCost', epsCost, 'numVars', numVars);
end

function addCoef(r, c, val)
% Append one coefficient (row r, column c) to the global triplet lists.
    global I J V
    I(end+1) = r;
    J(end+1) = c;
    V(end+1) = val;
end
