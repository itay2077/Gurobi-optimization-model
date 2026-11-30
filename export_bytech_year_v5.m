function export_bytech_year_v5(baseDir)
% EXPORT_BYTECH_YEAR_V5  Cost and emissions by technology for EVERY year (2023-2050),
% for the six V5 scenarios. Used for the "2050 by technology" charts.
%
%   export_bytech_year_v5('C:\...\OPT_ONE_SENS\V5')   -> V5\bytech_year_v5.xlsx
%
% Sheets:
%   ByTechYear  scenario x year x technology: investment, operations, carbon (undiscounted NIS bn),
%               generation (TWh) and lifecycle emissions (Mt)
%   Year2050    the same, 2050 only

    SCEN = {                       % label | run | land km2 | budget NIS bn ([] = any)
        'Gas 10%',      2, 100,  445
        'Min cost 82%', 2, 900,  382.5
        'RE 90%',       2, 1000, 385
        'RE 95%',       5, 3000, []
        'RE 98%',       7, 3000, []
        'RE 100%',      9, 3000, []
    };
    SRC = {'Nuclear','Solar','Gas','Coal','Battery'};
    if nargin < 1 || isempty(baseDir)
        baseDir = uigetdir('', 'Choose the V5 folder (contains V5_index.mat)');
        if isequal(baseDir, 0), return; end
    end
    I = load(fullfile(baseDir, 'V5_index.mat'), 'Scen');  Scen = I.Scen;
    nY = 28;  yrs = (2023:2050).';  rows = {};
    for k = 1:size(SCEN,1)
        m = Scen.Run == SCEN{k,2} & Scen.Area == SCEN{k,3} & string(Scen.Status) == "OPTIMAL";
        if ~isempty(SCEN{k,4}), m = m & abs(Scen.Budget/1e9 - SCEN{k,4}) < 0.01; end
        idx = find(m);  assert(numel(idx) == 1, 'Scenario %s not found uniquely.', SCEN{k,1});
        S = load(fullfile(baseDir, char(string(Scen.RelPath(idx))), 'results_heavy.mat'), 'RES');  R = S.RES;  P = R.P;  clear S
        df  = P.df_yearly(:);  df = df(1:nY);
        bc  = ys(R.buildCostYearBySource, nY) ./ df;     % undiscounted
        oc  = ys(R.opCostYearBySource,    nY) ./ df;
        ec  = ys(R.extCostYearBySource,   nY) ./ df;
        gen = ys(R.genYear, nY);                          % MWh
        ef  = P.c(:).';                                   % t CO2e per MWh (lifecycle)
        for y = 1:nY
            for s = 1:5
                rows(end+1,:) = {string(SCEN{k,1}), yrs(y), string(SRC{s}), bc(y,s)/1e9, oc(y,s)/1e9, ec(y,s)/1e9, ...
                    (bc(y,s)+oc(y,s)+ec(y,s))/1e9, gen(y,s)/1e6, gen(y,s)*ef(s)/1e6}; %#ok<AGROW>
            end
        end
        fprintf('%d/%d %s\n', k, size(SCEN,1), SCEN{k,1});
    end
    T = cell2table(rows, 'VariableNames', {'Scenario','Year','Technology','Invest_bn','Operations_bn','Carbon_bn','Total_bn','Gen_TWh','Emis_Mt'});
    out = fullfile(baseDir, 'bytech_year_v5.xlsx');  if isfile(out), delete(out); end
    writetable(T, out, 'Sheet', 'ByTechYear');
    writetable(T(T.Year == 2050, :), out, 'Sheet', 'Year2050');
    fprintf('Done: %s\n', out);
end
function A = ys(A, nY)
    if size(A,1) == 5 && size(A,2) ~= 5, A = A.'; end
    A = A(1:nY, :);
end
