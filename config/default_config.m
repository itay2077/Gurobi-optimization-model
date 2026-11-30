function cfg = default_config()
% DEFAULT_CONFIG  All run settings of OPT_ONE_SENS with their default values.
%   cfg = default_config();
%   Edit the settings of a specific run in OPT_ONE_SENS.m (block "THIS RUN"),
%   not here. Change a value here only when the default itself changes.
%   Paths (runs folder, Excel, Gurobi) are not here: see machine_paths.m.

    cfg = struct();

    %% ---------- scenario grid ----------
    cfg.solarRampList = [200];   % x100 MW/yr = 15 GW/yr; non-binding cap, RAMP_SCHEDULE is the real limit
    cfg.battRampList  = [200];
    cfg.areaList      = [3000];  % km2; ~905 km2 = max solar the build-rate schedule allows, 1000 = land not binding
    cfg.budgetList    = [525] * 1e9;   % NIS. Dense where emissions fall steeply.
    % Cost-min (run A, v3): 391.1 (400 km2), 387.0 (500), 384.1 (600), 382.7 (700), 382.5 (800-1000) bn NIS.
    % Reference scenario (separate run): areaList = [100], budgetList = 440e9 (cost-min at 100 km2 = 436.6 bn).
    % Budgets below a cap's cost-min are INFEASIBLE by design and are kept (they are results too).
    cfg.TEST_CELLS    = [];      % run only selected cells [budget(1e9) area(km2)]; [] = full grid

    %% ---------- technology options ----------
    cfg.ENABLE_NUCLEAR     = false;   % true = allow 3 GW nuclear (built end of 2042)
    cfg.ENABLE_BETA_SWEEP  = true;    % true = sweep battery-ELCC credit in the reserve margin (C13)
    cfg.betaList_onEnabled = [1];     % paper runs: beta = 1 (discussed in the paper, not swept in the main grid)
                                      % ENABLE_BETA_SWEEP = false -> beta = 0 (battery gets no credit in C13)
    cfg.RE_TARGET_2050     = 1;       % minimum renewable share in 2050 (0-1); fossil (gas + coal) <= 1 - target. 0 = no constraint

    %% ---------- time-varying build-rate limits [year GW/yr] ----------
    % Set RAMP_SCHEDULE = [] for constant limits.
    % Optimistic schedule = 1.5 x the reference schedule. Reference anchored on:
    % 2025 record additions (~1.3-1.4 GW), 2030 target 16 GW RE, 2035 plan 26 GW RE,
    % storage >9 GW by 2030 (Electricity Authority), 250-320 W/capita/yr (NL 2023, UAE 2023).
    % Values are linearly interpolated between the anchor years; 2023-2024 take the 2025 value.
    % Default = the schedule of the paper's main grid (V5-R02/R03, run tag "sched6.75");
    % sensitivity A15 doubles it. The RE95 / RE98 / RE100 runs (V5-R04..R09) used faster
    % schedules (solar 8.1 / 10.2 / 17 GW/yr in 2050); set them in the run's THIS RUN block.
    cfg.RAMP_SCHEDULE.solar = [2025 2.25; 2030 3.0; 2035 3.75; 2040 5.25; 2050 6.75];
    cfg.RAMP_SCHEDULE.batt  = [2025 1.5;  2030 3.0; 2035 3.0;  2040 3.75; 2050 4.5];

    %% ---------- demand path (applied to the hourly profile read from the Excel) ----------
    % 'excel'         : the Excel column J as is. BASE CASE - the Excel holds the Noga 2022 path
    %                   (sheet 'חישוב אחוזים', row 18: x1.031 to 2030, x1.037 2031-40, x1.028 2041-50).
    %                   run_model_tests.m checks that the Excel matches this path.
    % 'noga2022'      : rescale in code to the Noga 2022 path (same result as a correct Excel; cross-check)
    % 'noga2026_low'  : 2.71%/yr from the 2023 Excel value (Noga 2026 low, press-reported; sensitivity)
    % 'noga2026_high' : 3.84%/yr from the 2023 Excel value (Noga 2026 high, press-reported; sensitivity)
    cfg.DEMAND_PATH   = 'excel';
    cfg.DC_FLAT_MW    = 0;       % extra flat load (data centres) in MW; 0 = off
    cfg.DC_START_YEAR = 2030;    % first year of the extra flat load

    %% ---------- retirement ----------
    % ENABLE_RETIREMENT = false reproduces version 2 (no retirement, annuity to 2050).
    % LEGACY_RETIRE rows: [MW  lastYearInService]; Inf = stays to 2050.
    % Order: 1 Nuclear, 2 Solar, 3 Gas, 4 Coal, 5 Battery. Rows of each source must sum to init_cap.
    cfg.ENABLE_RETIREMENT = true;
    cfg.LEGACY_RETIRE = { ...
        zeros(0,2), ...                 % nuclear: none
        [5900 Inf], ...                 % solar: assumed installed ~2020 -> 30 yr -> beyond 2050
        [8000 2039; 3700 Inf], ...      % gas: legacy IEC units out from 1.1.2040; IPP units stay
        [5600 2029], ...                % coal: out from 1.1.2030
        [369 2042] };                   % battery: installed ~2022 -> 20 yr -> out from 1.1.2043

    %% ---------- objective ----------
    cfg.OBJECTIVE = 'emissions';    % 'emissions' (current model) | 'cost' (economic minimum)

    % Tie-breaking cost term (emissions objective only).
    % Objective = total emissions [tCO2e] + EPS_COST_TIEBREAK * C(T) [million NIS].
    % Why: once the budget no longer binds, many solutions have the same minimum
    % emissions and the LP picks an arbitrary one (e.g. 77 GW of idle gas that just
    % spends the budget). The small cost term makes the solver choose the cheapest
    % of the minimum-emission solutions, so reported capacities and costs are real.
    % Why 0.01 tCO2e per million NIS:
    %   * The model would give up 1 t of abatement only to save 100 million NIS
    %     (1/0.01), far above any real abatement cost -> emissions are unaffected.
    %   * Upper bound on the change in emissions: 0.01 x ~4e5 million NIS of total
    %     cost = 4,000 t, i.e. < 0.001% of ~670 Mt (~0.8 million NIS at 200 NIS/t).
    %   * Not smaller: barrier converges to ~1e-8 of the objective (~7 t). With
    %     0.01, wasting 50 bn NIS shows up as 500 t, well above that noise; with
    %     1e-4 it would be 5 t, inside the noise, and ties would stay arbitrary.
    % Set to 0 to recover the pure emissions objective (version 3 behaviour).
    cfg.EPS_COST_TIEBREAK = 0.01;   % tCO2e per million NIS

    % Budget feasibility pre-check (emissions objective only).
    % For every land cap the model first solves the cost-min problem once (same
    % constraints, no budget) and caches it in the run folder (costmin_cache.mat/.csv).
    % A scenario whose budget is below that minimum cannot be feasible, so it is
    % recorded as INFEASIBLE_BUDGET (with the shortfall) instead of being solved;
    % proving infeasibility directly can take hours (barrier numerical trouble).
    % If the cost-min itself is infeasible, the cap's scenarios are INFEASIBLE_COSTMIN.
    % Works for any inputs/version; nothing is hard-coded. false = solve everything.
    cfg.SKIP_INFEASIBLE_BUDGETS = true;
    cfg.CARBON_PRICE = 200;         % NIS/tCO2e inside the cost (0 = direct-cost minimum)

    %% ---------- run registry ----------
    cfg.CODE_VERSION    = 5;            % bump ONLY when a code/data change alters the results (5 = vintage-based solar land intensity)
    cfg.RUN_TAG         = 'min_E_100%'; % optional short tag added to the run folder name
    cfg.RUN_DESCRIPTION = '';           % one sentence: what this run is for

    %% ---------- automation (used only by run_sensitivities.m; leave false for manual runs) ----------
    % AUTO_NEW_RUN      : true = no questions, always create a new run folder
    % SENS_DATA_VARIANT : true = the Excel is a deliberate sensitivity variant (switch on);
    %                     registry.m then skips the "input data file changed" question and
    %                     does NOT update the version fingerprint
    cfg.AUTO_NEW_RUN      = false;
    cfg.SENS_DATA_VARIANT = false;
end
