function RES = solve_opt_one_once(maxCost, maxAreaSolar, maxRamp, betaBattReserve, P)
% SOLVE_OPT_ONE_ONCE  Build, solve and evaluate one scenario of the OPT ONE LP.
%   RES = solve_opt_one_once(maxCost, maxAreaSolar, maxRamp, betaBattReserve, P)
%     P is P_common (build_params.m).
%   Steps: build_lp.m -> solve_lp.m (Gurobi) -> compute_kpis.m.
%   With P.BUILD_ONLY = true the model is built and returned in RES.model
%   without calling Gurobi (used by run_model_tests.m and compare_to_baseline.m).
%   Called by run_batch.m and by the tests.

    t_start = tic;

    [model, L] = build_lp(maxCost, maxAreaSolar, maxRamp, betaBattReserve, P);

    % ---------- build-only mode ----------
    if isfield(P, 'BUILD_ONLY') && P.BUILD_ONLY
        RES = struct();
        RES.model    = model;
        RES.landRows = L.landRows;
        RES.tLand    = L.tLand;
        RES.numVars  = L.numVars;
        return;
    end

    result = solve_lp(model);
    RES    = compute_kpis(result, model, L, P, maxCost, maxAreaSolar, maxRamp, t_start);
end
