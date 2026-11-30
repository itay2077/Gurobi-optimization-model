function result = solve_lp(model)
% SOLVE_LP  Solve the OPT ONE LP with Gurobi (barrier + crossover).
%   result = solve_lp(model)     % model from build_lp.m; result = gurobi() output

    params = struct();
    params.Method         = 2;    % barrier
    params.Crossover      = -1;   % auto: convert barrier result to a clean vertex solution
    params.NumericFocus   = 1;    % more careful numerics
    params.BarHomogeneous = 1;    % robust near infeasibility (low budgets)
    params.Presolve       = 2;
    params.ScaleFlag      = 1;
    params.TimeLimit      = 14400; % 4 hours (edit as needed)

    fprintf('Number of variables:   %d\n', length(model.obj));
    fprintf('Number of constraints: %d\n', size(model.A, 1));

    result = gurobi(model, params);
end
