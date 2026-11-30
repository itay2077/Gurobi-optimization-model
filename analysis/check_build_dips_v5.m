function check_build_dips_v5(baseDir)
% CHECK_BUILD_DIPS_V5  Why does the build pace move in 2040-2050?
%
% For the least-cost and RE 95% scenarios, per BUILD year (a build in year y comes online in y+1):
%   1. new solar and storage vs the build limit of that year (at the limit = the limit binds)
%   2. the shadow price of the build limit (C8)          -> needs RES.Dual_Ramp_year (see patch)
%   3. the shadow price of the 2050 renewable target (C14) -> needs RES.Dual_RE2050    (see patch)
%   4. curtailment and emissions per year, to see how much an extra GW still buys
%
%   check_build_dips_v5('C:\...\OPT_ONE_SENS\V5')   -> V5\build_dips_check_v5.xlsx + .png
%
% Expected if the 2046-2047 dip in RE 95% is an end-target effect:
%   - build-limit shadow price > 0 up to ~2044, = 0 in 2045-2046, > 0 again in 2047-2049
%   - RE-target shadow price > 0 (the 2050 target binds)
%   - emissions in 2046-2047 almost flat (an extra GW buys little), curtailment rising

    SCEN = {'Least cost', 2, 900, 382.5;  'RE 95%', 5, 3000, []};
    SOL = 2;  BAT = 5;
    if nargin < 1 || isempty(baseDir)
        baseDir = uigetdir('', 'Choose the V5 folder (contains V5_index.mat)');
        if isequal(baseDir, 0), return; end
    end
    I = load(fullfile(baseDir, 'V5_index.mat'), 'Scen');  Scen = I.Scen;
    out = table();
    figure('Color','w','Position',[100 100 1300 750]);
    for k = 1:size(SCEN,1)
        m = Scen.Run == SCEN{k,2} & Scen.Area == SCEN{k,3} & string(Scen.Status) == "OPTIMAL";
        if ~isempty(SCEN{k,4}), m = m & abs(Scen.Budget/1e9 - SCEN{k,4}) < 0.01; end
        idx = find(m);  assert(numel(idx) == 1, 'Scenario %s not found uniquely.', SCEN{k,1});
        S = load(fullfile(baseDir, char(string(Scen.RelPath(idx))), 'results_heavy.mat'), 'RES');  R = S.RES;  P = R.P;  clear S
        nB = 27;  yB = (2023:2049).';                                  % build years
        Z  = R.Z;  if size(Z,1) == 5 && size(Z,2) ~= 5, Z = Z.'; end
        tB = (1:nB)' * 8760;                                           % build happens at the last hour of each year
        newS = P.p(SOL) * Z(tB, SOL) / 1e3;   newB = P.p(BAT) * Z(tB, BAT) / 1e3;   % GW
        rmp  = P.rampYear;  if size(rmp,1) == 5 && size(rmp,2) ~= 5, rmp = rmp.'; end
        limS = min(R.meta.maxRamp(SOL), rmp(1:nB, SOL)) / 1e3;   limB = min(R.meta.maxRamp(BAT), rmp(1:nB, BAT)) / 1e3;
        dS = nan(nB,1);  dB = nan(nB,1);  dRE = NaN;
        if isfield(R, 'Dual_Ramp_year')
            D = R.Dual_Ramp_year;  if size(D,1) ~= 5, D = D.'; end
            dS = D(SOL, 1:nB).';  dB = D(BAT, 1:nB).';
        else
            warning('%s: RES.Dual_Ramp_year not found - re-run this scenario with the patched model to get shadow prices.', SCEN{k,1});
        end
        if isfield(R, 'Dual_RE2050'), dRE = R.Dual_RE2050; end
        dump = R.Dump(:);  em = R.emitYear(:);
        curt = arrayfun(@(y) sum(dump((y-1)*8760+(1:8760))), (2:28)') / 1e6;   % TWh, in the year the build comes online
        T = table(repmat(string(SCEN{k,1}),nB,1), yB, newS, limS, abs(newS-limS) < 0.02, newB, limB, abs(newB-limB) < 0.02, dS, dB, ...
            repmat(dRE,nB,1), curt, em(2:28)/1e6, ...
            'VariableNames', {'Scenario','BuildYear','NewSolar_GW','LimitSolar_GW','SolarAtLimit','NewStorage_GW','LimitStorage_GW','StorageAtLimit', ...
                              'DualSolarLimit','DualStorageLimit','DualRE2050','Curtail_TWh_nextYear','Emis_Mt_nextYear'});
        out = [out; T]; %#ok<AGROW>
        sel = yB >= 2036;
        subplot(2,2,k);  plot(yB(sel), newS(sel), '-o', yB(sel), limS(sel), '--', yB(sel), newB(sel), '-s', yB(sel), limB(sel), ':', 'LineWidth', 1.8);
        legend('New solar','Solar limit','New storage','Storage limit','Location','best'); grid on; title(['Build vs limit: ' SCEN{k,1}]); ylabel('GW per year');
        subplot(2,2,2+k); yyaxis left; plot(yB(sel), dS(sel), '-o', yB(sel), dB(sel), '-s', 'LineWidth', 1.8); ylabel('Shadow price of build limit');
        yyaxis right; plot(yB(sel), curt(sel), '-', 'LineWidth', 1.5); ylabel('Curtailment next year, TWh');
        grid on; title(sprintf('%s   (RE-target dual = %g)', SCEN{k,1}, dRE)); legend('Solar limit dual','Storage limit dual','Curtailment','Location','best');
    end
    f = fullfile(baseDir, 'build_dips_check_v5.xlsx');  if isfile(f), delete(f); end
    writetable(out, f);  saveas(gcf, fullfile(baseDir, 'build_dips_check_v5.png'));
    fprintf('Done:\n  %s\n', f);
end
