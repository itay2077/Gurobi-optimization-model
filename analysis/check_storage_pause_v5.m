function check_storage_pause_v5(baseDir)
% CHECK_STORAGE_PAUSE  Tests the explanation for the 2031-2033 pause in battery building.
%
% Claim: until 2030 batteries are built for RELIABILITY (to replace coal at peak hours);
%        from ~2034 they are built to STORE SOLAR SURPLUS.
%
% For the least-cost and RE 95% scenarios, per year 2023-2050, it computes:
%   1. Reserve slack at the critical hours   -> ~0 means the reliability constraint binds
%      (uses a reserve dual from RES if one exists, otherwise a slack proxy, see below)
%   2. Solar curtailment (Dump), TWh and % of solar output
%   3. Battery use: equivalent full cycles per year and capacity factor
%   4. Hour of day of the 20 tightest reserve hours in 2030 and 2040
% and draws one figure (2 x 2) plus an Excel file next to the figure.
%
%   check_storage_pause                % folder dialog: choose the V4 folder
%   check_storage_pause('C:\...\V4')
%
% If the claim holds we expect:
%   1. slack ~0 in 2028-2030, clearly positive in 2031-2033
%   2. curtailment near 0 until ~2032, rising from ~2033
%   3. low cycles in 2030-2033, rising from 2034
%   4. 2030 tight hours in the evening / night

    %% ---------------- settings
    SCEN = {                       % label | run | land cap km2 | budget NIS bn ([] = any)
        'Least cost', 2,  900,  382.5
        'RE 95%',     5,  3000, []
    };
    RESERVE   = 0.20;              % reserve margin used by the model (C13)
    N_CRIT    = 20;                % number of critical hours per year
    H_BATT    = 4;                 % hours of storage per MW
    FIRM      = [1 3 4];           % sources counted at full capacity: nuclear, gas, coal (order: nuc, PV, gas, coal, batt)
    SOL = 2;  BAT = 5;

    if nargin < 1 || isempty(baseDir)
        baseDir = uigetdir('', 'Choose the V5 folder (contains V5_index.mat)');
        if isequal(baseDir, 0), disp('Cancelled.'); return; end
    end
    I = load(fullfile(baseDir, 'V5_index.mat'), 'Scen');  Scen = I.Scen;
    yrs = (2023:2050).';  nY = numel(yrs);
    out = table();  hrs = struct();

    figure('Color','w','Position',[100 100 1300 800]);
    cols = lines(size(SCEN,1));

    for k = 1:size(SCEN,1)
        m = Scen.Run == SCEN{k,2} & Scen.Area == SCEN{k,3} & string(Scen.Status) == "OPTIMAL";
        if ~isempty(SCEN{k,4}), m = m & abs(Scen.Budget/1e9 - SCEN{k,4}) < 0.01; end
        idx = find(m);  assert(numel(idx) == 1, 'Scenario %s not found uniquely.', SCEN{k,1});
        S = load(fullfile(baseDir, char(string(Scen.RelPath(idx))), 'results_heavy.mat'), 'RES');  R = S.RES;  P = R.P;  clear S
        fprintf('%s: %s\n', SCEN{k,1}, string(Scen.ScenarioName(idx)));

        K  = hs(R.K);  U = hs(R.U);  D = P.Demand(:);  dump = R.Dump(:);  chb = R.ChB(:);
        cf = P.cf(:);
        beta = 1;  if isfield(P,'beta'), beta = P.beta; elseif isfield(P,'Beta'), beta = P.Beta; end

        % ---- 1. reserve tightness
        dualName = '';
        fn = fieldnames(R);
        hit = fn(~cellfun(@isempty, regexpi(fn, '^Dual.*(Res|Rel|Peak|Adeq|C13)')));
        if ~isempty(hit), dualName = hit{1}; end
        slack = nan(nY,1);  dualY = nan(nY,1);  tightHrs = cell(nY,1);
        for y = 1:nY      % exact C13: 10 highest-demand hours + 10 highest-demand hours with no sun
            h = (y-1)*8760 + (1:8760);
            [~, o1] = sort(D(h), 'descend');  top = h(o1(1:10));
            ns = h(cf(h) == 0);  [~, o2] = sort(D(ns), 'descend');  night = ns(o2(1:min(10,numel(ns))));
            crit = unique([top(:); night(:)]);
            lhs = sum(K(crit,FIRM),2) + (1+RESERVE)*U(crit,SOL) + beta*K(crit,BAT);
            margin = lhs - (1+RESERVE)*D(crit);                          % MW above the requirement; 0 = binding
            [mn, i] = min(margin);
            slack(y) = mn / D(crit(i));
            tightHrs{y} = mod(crit(margin < max(1, 1e-6*max(D))) - 1, 24);
            if isempty(tightHrs{y}), tightHrs{y} = mod(crit(i)-1, 24); end
        end
        if ~isempty(dualName)
            v = R.(dualName);  dualY = v(:);  dualY = dualY(1:min(end,nY));
            fprintf('  using reserve dual field: %s\n', dualName);
        else
            fprintf('  no reserve dual found in RES -> using the slack proxy (firm = nuc+gas+coal + PV*cf + beta*battery)\n');
        end

        % ---- 2. curtailment
        solarOut = zeros(nY,1);  curt = zeros(nY,1);
        % ---- 3. battery use
        cyc = zeros(nY,1);  bcf = zeros(nY,1);
        for y = 1:nY
            h = (y-1)*8760 + (1:8760);
            curt(y) = sum(dump(h));
            solarOut(y) = sum(U(h,SOL)) + sum(chb(h)) + curt(y);
            kb = mean(K(h,BAT));
            dis = sum(U(h,BAT));
            if kb > 0, cyc(y) = dis / (H_BATT*kb); bcf(y) = dis / (8760*kb); end
        end

        T = table(repmat(string(SCEN{k,1}),nY,1), yrs, slack, dualY, curt/1e6, 100*curt./max(solarOut,eps), cyc, bcf, ...
            'VariableNames', {'Scenario','Year','ReserveSlack_share_min','ReserveDual','Curtail_TWh','Curtail_pct','BattCycles','BattCF'});
        out = [out; T]; %#ok<AGROW>
        hrs.(matlab.lang.makeValidName(SCEN{k,1})) = tightHrs;

        % ---- plots
        subplot(2,2,1); hold on;
        if ~isempty(dualName), plot(yrs, dualY, '-', 'LineWidth', 2, 'Color', cols(k,:)); ylabel('Reserve dual');
        else, plot(yrs, 100*slack, '-', 'LineWidth', 2, 'Color', cols(k,:)); ylabel('Min reserve slack, % of demand (0 = binding)'); yline(0,':'); end
        title('1. Is the reliability constraint binding?');
        subplot(2,2,2); hold on; plot(yrs, 100*curt./max(solarOut,eps), '-', 'LineWidth', 2, 'Color', cols(k,:));
        ylabel('% of solar output'); title('2. Solar curtailment');
        subplot(2,2,3); hold on; plot(yrs, cyc, '-', 'LineWidth', 2, 'Color', cols(k,:));
        ylabel('Full cycles per year'); title('3. How hard batteries work');
        subplot(2,2,4); hold on;
        [c30,~] = histcounts(tightHrs{yrs==2030}, -0.5:1:23.5);  [c40,~] = histcounts(tightHrs{yrs==2040}, -0.5:1:23.5);
        if k == 1
            bar(0:23, [c30; c40]', 'grouped'); legend('2030','2040','Location','northwest');
            xlabel('Hour of day'); ylabel('Count of tightest hours'); title(['4. Hours where the reserve rule binds (' SCEN{k,1} ')']);
        end
    end
    for p = 1:3, subplot(2,2,p); xline(2030,':'); xline(2034,':'); xlim([2023 2050]); grid on; legend(SCEN(:,1),'Location','best'); end

    outFile = fullfile(baseDir, 'storage_pause_check_v5.xlsx');
    if isfile(outFile), delete(outFile); end
    writetable(out, outFile, 'Sheet', 'Yearly');
    saveas(gcf, fullfile(baseDir, 'storage_pause_check_v5.png'));
    fprintf('\nDone:\n  %s\n  %s\n', outFile, fullfile(baseDir, 'storage_pause_check_v5.png'));
end

function A = hs(A)          % hourly -> hours x sources
    if size(A,1) == 5 && size(A,2) ~= 5, A = A.'; end
end
