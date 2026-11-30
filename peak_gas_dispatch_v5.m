function T = peak_gas_dispatch_v5(baseDir)
% PEAK_GAS_DISPATCH_V5  The largest gas output actually needed in any single hour
% (= the size of gas fleet that is really used), for the six V5 scenarios.
%
%   T = peak_gas_dispatch_v5('C:\...\OPT_ONE_SENS\V5')
%
% Columns: peak hourly gas output over 2023-2050 (GW) and the year/hour it happens,
%          peak hourly gas output in 2050 (GW), installed gas capacity in 2050 (GW).

    SCEN = {'Gas 10%',2,100,445; 'Min cost 82%',2,900,382.5; 'RE 90%',2,1000,385; ...
            'RE 95%',5,3000,[]; 'RE 98%',7,3000,[]; 'RE 100%',9,3000,[]};
    if nargin < 1 || isempty(baseDir)
        baseDir = uigetdir('', 'Choose the V5 folder (contains V5_index.mat)');
        if isequal(baseDir, 0), return; end
    end
    I = load(fullfile(baseDir, 'V5_index.mat'), 'Scen');  Scen = I.Scen;
    rows = {};
    for k = 1:size(SCEN,1)
        m = Scen.Run == SCEN{k,2} & Scen.Area == SCEN{k,3} & string(Scen.Status) == "OPTIMAL";
        if ~isempty(SCEN{k,4}), m = m & abs(Scen.Budget/1e9 - SCEN{k,4}) < 0.01; end
        idx = find(m);  assert(numel(idx) == 1, 'Scenario %s not found uniquely.', SCEN{k,1});
        S = load(fullfile(baseDir, char(string(Scen.RelPath(idx))), 'results_heavy.mat'), 'RES');  R = S.RES;  clear S
        U = R.U;  if size(U,1) == 5 && size(U,2) ~= 5, U = U.'; end
        K = R.K;  if size(K,1) == 5 && size(K,2) ~= 5, K = K.'; end
        g = U(:,3) / 1e3;                                  % gas output, GW
        [gmax, i] = max(g);
        h50 = 27*8760 + (1:8760);
        rows(end+1,:) = {string(SCEN{k,1}), gmax, 2023 + floor((i-1)/8760), mod(i-1,24), max(g(h50)), K(end,3)/1e3}; %#ok<AGROW>
    end
    T = cell2table(rows, 'VariableNames', {'Scenario','PeakGasOutput_GW','PeakYear','PeakHour','PeakGasOutput2050_GW','GasCapacity2050_GW'});
    disp(T);
end
