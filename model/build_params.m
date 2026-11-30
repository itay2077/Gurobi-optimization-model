function P = build_params(cfg, D)
% BUILD_PARAMS  Model parameters common to all scenarios of a run (P_common).
%   P = build_params(cfg, D)
%     cfg : settings (default_config.m + the run's changes)
%     D   : input data from load_inputs.m
%   Applies the demand path, the legacy retirement schedule, the solar land
%   intensity by vintage and the build-rate schedule, and adds the fixed
%   technology constants. P is passed to solve_opt_one_once.m.

    startYr = D.startYr;
    yearLen = D.yearLen;
    T       = D.T;
    nYears  = D.nYears;
    yrs     = startYr:(startYr + nYears - 1);

    %% ---------- demand: rescale annual totals to the selected path (hourly shape unchanged) ----------
    Demand   = apply_demand_path(D.Demand, cfg, yrs, yearLen);

    %% ---------- hourly series ----------
    cf = repmat(D.cf_single, ceil(T / 8760), 1);
    cf = cf(1:T);
    cSolar_t = repelem(D.cSolar_year, yearLen);
    cSolar_t = cSolar_t(1:T);
    cBatt_t  = repelem(D.cBatt_year, yearLen);
    cBatt_t  = cBatt_t(1:T);

    %% ---------- objective and settings ----------
    P = struct();
    P.OBJECTIVE       = cfg.OBJECTIVE;
    P.EPS_COST        = cfg.EPS_COST_TIEBREAK;   % tCO2e per million NIS (emissions objective only)
    P.EmissionsFactor = cfg.CARBON_PRICE;        % carbon price inside the cost [NIS/tCO2e]
    P.RE_TARGET_2050  = cfg.RE_TARGET_2050;

    %% ---------- technologies. Order: [1 Nuclear; 2 Solar; 3 Gas; 4 Coal; 5 Battery] ----------
    P.n_sources  = 5;
    P.init_cap   = [0;5900;11700;5600;369];        % MW (must match LEGACY_RETIRE)
    P.c          = [0.012;0.03695;0.486;0.9;0.04]; % t CO2 / MWh
    P.p          = [1000;100;100;100;100];         % MW per build step
    P.lifeTime   = [60,30,30,30,20];               % years

    % ---- economic discounting ----
    P.r   = 0.06;                                  % discount rate (6%)
    % Capital Recovery Factor (CRF) - PMT factor for CAPEX, = PMT(6%, lifeTime, -1, 0, 0)
    P.CRF = (P.r .* (1 + P.r).^P.lifeTime) ./ ((1 + P.r).^P.lifeTime - 1);
    P.capex_per_MW = [235; 31; 37; 150; 13] .* (P.CRF') * 1e5;   % not used by the solver

    %% ---------- legacy (existing) capacity available in each model year [MW] ----------
    P.ENABLE_RETIREMENT = cfg.ENABLE_RETIREMENT;
    P.legacyYear = legacy_capacity(cfg.LEGACY_RETIRE, P.init_cap, cfg.ENABLE_RETIREMENT, yrs);
    disp('Legacy capacity [GW] in 2023, 2029, 2030, 2039, 2040, 2043, 2050 (rows: Nuc, Solar, Gas, Coal, Batt):');
    disp(round(P.legacyYear(:, [2023 2029 2030 2039 2040 2043 2050] - startYr + 1) / 1e3, 2));

    %% ---------- solar land intensity [km2/MW] (CODE_VERSION 5) ----------
    % landAlphaYear(y): PV entering service in model year y (1 dunam = 0.001 km2).
    % landAlphaLegacy : existing PV, assumed installed around LAND_LEGACY_YEAR.
    LAND_LEGACY_YEAR = 2020;
    [okLand, iLand] = ismember(yrs, D.landYears);
    assert(all(okLand), 'Sheet ''area'' must cover %d-%d', yrs(1), yrs(end));
    iLeg = find(D.landYears == LAND_LEGACY_YEAR, 1);
    assert(~isempty(iLeg), 'Sheet ''area'' has no row for %d', LAND_LEGACY_YEAR);
    P.landAlphaYear   = D.landDunamPerMW(iLand)' / 1000;
    P.landAlphaLegacy = D.landDunamPerMW(iLeg) / 1000;
    fprintf('Solar land intensity [dunam/MW]: legacy (%d) %.3f | 2024 %.3f | 2030 %.3f | 2031 %.3f | 2050 %.3f\n', ...
        LAND_LEGACY_YEAR, 1000*P.landAlphaLegacy, 1000*P.landAlphaYear([2 8 9 end]));

    %% ---------- costs ----------
    P.Capex = D.capMatrix;
    P.Opex  = D.opMatrix;
    P.Var   = D.varMatrix;

    %% ---------- battery ----------
    P.E0      = 0;     % initial energy
    P.eta_ch  = 0.95;
    P.eta_dis = 0.90;
    P.H_batt  = 4;     % hours of storage at rated power

    %% ---------- time series and horizon ----------
    P.Demand   = Demand;
    P.cf       = cf;
    P.cSolar_t = cSolar_t;
    P.cBatt_t  = cBatt_t;
    P.startYr  = startYr;
    P.yearLen  = yearLen;
    P.T        = T;
    P.nYears   = nYears;

    % yearly discount factors (PV factor = 1 / (1+r)^y); year 1 (2023) is not discounted
    P.df_yearly = (1 + P.r) .^ -(0:(P.nYears-1))';

    %% ---------- year-dependent build-rate limits [MW per year] ----------
    P.rampYear = ramp_schedule(cfg.RAMP_SCHEDULE, yrs, nYears);
    if ~isempty(P.rampYear)
        disp('Build-rate schedule [GW/yr] for 2023, 2025, 2030, 2035, 2040, 2050:');
        disp(round(P.rampYear([2 5], [1 3 8 13 18 28]) / 1e3, 1));
    end
end

%% ===================== local functions =====================
function Demand = apply_demand_path(Demand, cfg, yrs, yearLen)
% Rescale each year of the hourly demand to the annual totals of cfg.DEMAND_PATH,
% then add the optional flat data-centre load.
    nYears = numel(yrs);
    annExcel = zeros(1, nYears);
    for y = 1:nYears
        annExcel(y) = sum(Demand((y-1)*yearLen + (1:yearLen)));
    end
    switch cfg.DEMAND_PATH
        case 'excel'
            gD = [];
        case 'noga2022'
            gD = 0.031 * (yrs <= 2030) + 0.037 * (yrs > 2030 & yrs <= 2040) + 0.028 * (yrs > 2040);
        case 'noga2026_low'
            gD = 0.0271 * ones(1, nYears);
        case 'noga2026_high'
            gD = 0.0384 * ones(1, nYears);
        otherwise
            error('Unknown DEMAND_PATH: %s', cfg.DEMAND_PATH);
    end
    annTarget = annExcel;
    if ~isempty(gD)
        for y = 2:nYears
            annTarget(y) = annTarget(y-1) * (1 + gD(y));   % growth of year y applied to year y-1
        end
    end
    for y = 1:nYears
        rngD = (y-1)*yearLen + (1:yearLen);
        Demand(rngD) = Demand(rngD) * (annTarget(y) / annExcel(y));
        if cfg.DC_FLAT_MW > 0 && yrs(y) >= cfg.DC_START_YEAR
            Demand(rngD) = Demand(rngD) + cfg.DC_FLAT_MW;
        end
    end
    fprintf('Demand path ''%s'' (+%g MW flat from %d): TWh in 2023/2030/2040/2050 = ', ...
        cfg.DEMAND_PATH, cfg.DC_FLAT_MW, cfg.DC_START_YEAR);
    for yy = [2023 2030 2040 2050]
        fprintf('%.1f ', sum(Demand((yy-yrs(1))*yearLen + (1:yearLen))) / 1e6);
    end
    fprintf('\n');
end

function legacyYear = legacy_capacity(LEGACY_RETIRE, init_cap, retireOn, yrs)
% Existing capacity per source and year from the LEGACY_RETIRE table
% (rows [MW lastYearInService]); constant when retirement is off.
    n = numel(init_cap);
    legacyYear = zeros(n, numel(yrs));
    for i = 1:n
        tr = LEGACY_RETIRE{i};
        assert(abs(sum(tr(:,1)) - init_cap(i)) < 1e-6, ...
            'LEGACY_RETIRE for source %d does not sum to init_cap', i);
        for r = 1:size(tr,1)
            if retireOn
                legacyYear(i,:) = legacyYear(i,:) + tr(r,1) * (yrs <= tr(r,2));
            else
                legacyYear(i,:) = legacyYear(i,:) + tr(r,1);
            end
        end
    end
end

function rampYear = ramp_schedule(RAMP_SCHEDULE, yrs, nYears)
% Build-rate limit per source and year [MW/yr], interpolated between the anchor
% years of RAMP_SCHEDULE (GW/yr); NaN = no schedule for that source. [] = none.
    rampYear = [];
    if isempty(RAMP_SCHEDULE), return; end
    rampYear = nan(5, nYears);
    S = RAMP_SCHEDULE.solar;  B = RAMP_SCHEDULE.batt;
    rampYear(2,:) = 1e3 * interp1(S(:,1), S(:,2), min(max(yrs, S(1,1)), S(end,1)));
    rampYear(5,:) = 1e3 * interp1(B(:,1), B(:,2), min(max(yrs, B(1,1)), B(end,1)));
end
