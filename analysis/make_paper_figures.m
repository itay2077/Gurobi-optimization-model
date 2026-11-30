function make_paper_figure()
% MAKE_PAPER_FIGURES  Figures for "Running out of Land: the Decarbonization Rebound in Israel".
%
% Interactive: works only on the model OUTPUTS in your run folders (CODE_VERSION 4).
%   1. A list opens: choose one or more figures (Ctrl/Shift for several).
%   2. Choose the output folder.
%   3. For each figure, the data it needs is requested one run folder at a time.
%      The dialog title says which run is needed and what the figure shows.
%      A run folder chosen once is reused for the rest of the session.
%   From each run folder the code reads:
%      KPI_summary.csv     (tables\ or anywhere inside the folder) - written by OPT_ONE_SENS.m
%      yearly_summary.csv  (anywhere inside the folder)            - written by yearly_export.m
%   The folder is checked (cost vs emission run, with vs without nuclear); if it
%   does not match, you can choose again.
%
% Every figure is a separate file (PNG 300 dpi + vector PDF + .fig): white
% background, black text, large fonts, legend outside the axes.
% Set SHOW_TITLES = false for the journal version (titles go into the captions).

%% ---------------- settings ----------------
P.SHOW_TITLES = false;
P.FS = 15;  P.FS_LAB = 17;  P.FS_LEG = 14;  P.FS_TXT = 14;     % font sizes
P.LW = 2.6; P.MS = 9;                                          % line width, marker size
P.FIG_W = 24;  P.FIG_H = 14;                                   % figure size [cm]
P.YEARS = [2023 2050];
P.LAND_INTENSITY = 7.5;               % km2 per GW of PV (0.75 ha/MW)
P.DUAL_BUDGET_FACTOR = 1;             % Dual_Budget -> tCO2e per million NIS (see SELF-CHECK)
P.B_MAIN = 400;                       % representative budget, main grid [bn NIS]
P.B_100  = 440;                       % 100 km2: only feasible budget
P.B105   = containers.Map({400, 500, 600, 1000}, {410, 400, 400, 400});   % main-grid cell nearest 1.05*C*
P.PCT_SENS = 5;                       % sensitivities: budget 5% above their least cost
P.RAMP_PV   = [2025 2.25; 2030 3.00; 2035 3.75; 2040 5.25; 2050 6.75];   % Table 2 [GW/yr]
P.RAMP_BATT = [2025 1.50; 2030 3.00; 2035 3.00; 2040 3.75; 2050 4.50];
% one colour per land cap, kept in every figure (low land = warm, high land = cool)
P.CAPS   = [100 400 500 600 700 800 900 1000 1500 2000];
P.CAPCOL = [0.45 0.45 0.45; 0.70 0.09 0.09; 0.88 0.38 0.05; 0.85 0.62 0.00; ...
            0.36 0.62 0.13; 0.05 0.58 0.55; 0.13 0.40 0.75; 0.25 0.13 0.52; ...
            0.55 0.33 0.18; 0.00 0.00 0.00];             % 1,500 / 2,000 km2: deployment x2 only
P.MAIN_CAPS = [100 400 500 600 700 800 900 1000];     % caps of the main grid

CAT  = datasetCatalog();
FIGS = figureCatalog();

%% ---------------- choose figures ----------------
items = arrayfun(@(f) sprintf('%-7s %s', f.id, f.desc), FIGS, 'UniformOutput', false);
[sel, ok] = listdlg('Name', 'Paper figures', 'ListString', items, 'SelectionMode', 'multiple', ...
    'ListSize', [720 420], 'PromptString', 'Choose the figures to produce (Ctrl/Shift for several):');
if ~ok || isempty(sel), disp('Nothing selected.'); return; end

P.outDir = uigetdir(pwd, 'Choose the OUTPUT folder for the figures');
if isequal(P.outDir, 0), disp('No output folder selected.'); return; end

getDataset('', CAT, '', P, true);              % clear the session cache

%% ---------------- produce ----------------
for i = sel
    f = FIGS(i);
    fprintf('\n=== %s - %s ===\n', f.id, f.desc);
    try
        [K, Y] = loadFor(f.data, CAT, f.id, P);
        f.fn(K, Y, P);
    catch ME
        fprintf(2, '%s not produced: %s\n', f.id, ME.message);
    end
end
fprintf('\nDone. Output folder:\n  %s\n', P.outDir);
end

%% =========================================================================
%  CATALOGUES
%% =========================================================================
function C = datasetCatalog()
% key -> group name used in the code, run type, nuclear, needs yearly data, description
    d = @(grp, phase, nuc, yearly, desc) struct('grp', string(grp), 'phase', string(phase), ...
        'nuclear', nuc, 'yearly', yearly, 'desc', desc);
    C.MAIN_noNuc = d('MAIN_noNuc', 'emis', false, true, ...
        'MAIN GRID WITHOUT nuclear - emission-minimizing run (land 100, 400-1,000 km2 x budgets 382.5-440 bn; e.g. V4-R03)');
    C.LEASTCOST  = d('LEASTCOST_noNuc', 'cost', false, false, ...
        'LEAST-COST runs WITHOUT nuclear, one per land cap (OBJECTIVE = cost; e.g. V4-R01)');
    C.MAIN_nuc   = d('MAIN_nuc', 'emis', true, true, ...
        'MAIN GRID WITH 3 GW nuclear - emission-minimizing run (e.g. V4-R04)');
    C.A15_cost   = d('SENS_A15', 'cost', false, false, 'Sensitivity DEPLOYMENT RATE x2 - least-cost run (e.g. V4-R07)');
    C.A15_emis   = d('SENS_A15', 'emis', false, true,  'Sensitivity DEPLOYMENT RATE x2 - emission run (e.g. V4-R08)');
    C.A15L_cost  = d('SENS_A15', 'cost', false, false, 'Sensitivity DEPLOYMENT RATE x2, LARGE CAPS 1,500/2,000 km2 - least-cost run (A15L)');
    C.A15L_emis  = d('SENS_A15', 'emis', false, false, 'Sensitivity DEPLOYMENT RATE x2, LARGE CAPS 1,500/2,000 km2 - emission run (A15L)');
    C.D1_emis    = d('SENS_D1',  'emis', false, true,  'Sensitivity HIGH DEMAND D1 (Noga 2026 high) - emission run (e.g. V4-R06)');
    C.D2_emis    = d('SENS_D2',  'emis', false, true,  'Sensitivity DATA CENTRES D2 - emission run (e.g. V4-R16)');
    C.B06_cost   = d('SENS_B06', 'cost', false, false, 'Sensitivity BETA = 0.6 - least-cost run (e.g. V4-R09)');
    C.B06_emis   = d('SENS_B06', 'emis', false, false, 'Sensitivity BETA = 0.6 - emission run (e.g. V4-R10)');
    C.B025_cost  = d('SENS_B025','cost', false, false, 'Sensitivity BETA = 0.25 - least-cost run (e.g. V4-R11)');
    C.B025_emis  = d('SENS_B025','emis', false, false, 'Sensitivity BETA = 0.25 - emission run (e.g. V4-R12)');
    C.B0_cost    = d('SENS_B0',  'cost', false, false, 'Sensitivity BETA = 0 - least-cost run (e.g. V4-R13)');
    C.B0_emis    = d('SENS_B0',  'emis', false, false, 'Sensitivity BETA = 0 - emission run (e.g. V4-R14)');
    C.S_cost     = d('SENS_S',   'cost', false, false, 'Sensitivity STORAGE COST x1.5 - least-cost run (e.g. V4-R17)');
    C.S_emis     = d('SENS_S',   'emis', false, false, 'Sensitivity STORAGE COST x1.5 - emission run (e.g. V4-R18)');
end

function F = figureCatalog()
    f = @(id, desc, data, fn) struct('id', id, 'desc', desc, 'data', {data}, 'fn', fn);
    F = [ ...
    f('Fig01',  'Concept: the land clock - RE share at 400 km2, base vs deployment x2', {'MAIN_noNuc','A15_emis'}, @fig01)
    f('Fig02a', '[PAPER Fig. 1] Rebound: renewable share over time, one line per land cap (NIS 400 bn)', {'MAIN_noNuc'}, @fig02a)
    f('Fig02b', '[PAPER Fig. 2] Rebound: annual emissions over time, one line per land cap, 2023 level', {'MAIN_noNuc'}, @fig02b)
    f('Fig02c', 'Mechanism: generation by source at 400 km2 (gas fills demand growth)', {'MAIN_noNuc'}, @fig02c)
    f('Fig03a', 'Land vs budget: cumulative emissions vs budget (% above least cost)', {'MAIN_noNuc','LEASTCOST'}, @fig03a)
    f('Fig03b', 'Land vs budget: 2050 renewable share vs budget (% above least cost)', {'MAIN_noNuc','LEASTCOST'}, @fig03b)
    f('Fig03c', 'Shadow price of the budget vs % above least cost (log scale)', {'MAIN_noNuc'}, @fig03c)
    f('Fig04a', 'Deployment x2: RE share over time, base vs x2 (400/600/1,000 km2)', {'MAIN_noNuc','A15_emis'}, @fig04a)
    f('Fig04b', '[PAPER Fig. 8] Deployment x2: cumulative emissions vs budget, base vs x2', {'MAIN_noNuc','LEASTCOST','A15_cost','A15_emis','A15L_cost','A15L_emis'}, @fig04b)
    f('Fig04c', 'PV additions per year vs the deployment limit, 1,000 km2', {'MAIN_noNuc'}, @fig04c)
    f('Fig04d', 'Storage additions per year vs the deployment limit, 1,000 km2', {'MAIN_noNuc'}, @fig04d)
    f('Fig05a', 'Demand: annual emissions at 400 km2 - base, high demand, data centres', {'MAIN_noNuc','D1_emis','D2_emis'}, @fig05a)
    f('Fig05b', 'Demand: annual emissions at 600 km2 - base, high demand, data centres', {'MAIN_noNuc','D1_emis','D2_emis'}, @fig05b)
    f('Fig06a', 'Nuclear: low-carbon share over time with vs without nuclear (400/600 km2)', {'MAIN_noNuc','MAIN_nuc'}, @fig06a)
    f('Fig06b', 'Nuclear: cumulative emissions vs land cap, with vs without (km2 equivalent)', {'MAIN_noNuc','MAIN_nuc'}, @fig06b)
    f('Fig07a', 'Land as a flow: land used vs land needed to hold the peak share (base)', {'MAIN_noNuc'}, @fig07a)
    f('Fig07b', 'Land as a flow: same, with data-centre demand (D2)', {'D2_emis'}, @fig07b)
    f('Table4', 'Table 4 (CSV): beta and storage-cost sensitivities', ...
        {'LEASTCOST','MAIN_noNuc','B06_cost','B06_emis','B025_cost','B025_emis','B0_cost','B0_emis','S_cost','S_emis'}, @table4)
    ];
end

%% =========================================================================
%  FIGURES
%% =========================================================================
function fig01(K, Y, P)
    T0 = getRun(Y, "MAIN_noNuc", 400, P.B_MAIN);
    k0 = kpiRow(K, "MAIN_noNuc", "emis", 400, P.B_MAIN);
    TA = getRun(Y, "SENS_A15", 400, sensBudget(K, "SENS_A15", 400, P.PCT_SENS));
    [fig, ax] = newFig(P);
    lfy = k0.land_full_year;  yl = [0 100];  Yr = P.YEARS;
    patch(ax, [Yr(1) lfy lfy Yr(1)], [0 0 100 100], [0.88 0.95 0.86], 'EdgeColor', 'none', 'HandleVisibility', 'off');
    patch(ax, [lfy Yr(2) Yr(2) lfy], [0 0 100 100], [0.99 0.90 0.88], 'EdgeColor', 'none', 'HandleVisibility', 'off');
    h1 = plot(ax, T0.year, T0.lowcarbon_share_pct, '-', 'Color', capCol(P, 400), 'LineWidth', P.LW + 0.6, ...
              'DisplayName', 'Base deployment rate');
    h2 = plot(ax, TA.year, TA.lowcarbon_share_pct, '--', 'Color', [0.15 0.15 0.15], 'LineWidth', P.LW, ...
              'DisplayName', 'Deployment rate \times2');
    xline(ax, lfy, ':', 'Color', 'k', 'LineWidth', 1.5, 'HandleVisibility', 'off');
    [pk, ip] = max(T0.lowcarbon_share_pct);
    plot(ax, T0.year(ip), pk, 'o', 'MarkerSize', P.MS + 2, 'MarkerFaceColor', capCol(P, 400), ...
         'MarkerEdgeColor', 'k', 'HandleVisibility', 'off');
    text(ax, Yr(1) + 0.6, 93, {'Deployment-limited rise', '(PV built at the maximum rate)'}, ...
         'FontSize', P.FS_TXT, 'Color', 'k', 'VerticalAlignment', 'top');
    text(ax, lfy + 0.6, 93, {sprintf('Land exhausted (%d):', lfy), 'demand growth met by gas'}, ...
         'FontSize', P.FS_TXT, 'Color', 'k', 'VerticalAlignment', 'top');
    text(ax, Yr(2) - 0.4, T0.lowcarbon_share_pct(end) - 4, sprintf('%+.0f pp', T0.lowcarbon_share_pct(end) - pk), ...
         'FontSize', P.FS_TXT, 'FontWeight', 'bold', 'Color', capCol(P, 400), ...
         'HorizontalAlignment', 'right', 'VerticalAlignment', 'top');
    finishAx(ax, P, 'Year', 'Renewable share of generation (%)', 'The land clock: 400 km^2 land cap', Yr, yl);
    legend(ax, [h1 h2], 'Location', 'southoutside', 'Orientation', 'horizontal', 'Box', 'off', ...
           'FontSize', P.FS_LEG, 'TextColor', 'k');
    saveFig(fig, P, 'Fig01_concept_land_clock_400km2');
end

function fig02a(K, Y, P),  reboundByCap(K, Y, P, 'share');  end
function fig02b(K, Y, P),  reboundByCap(K, Y, P, 'emis');   end

function reboundByCap(K, Y, P, what)
    [fig, ax] = newFig(P);  h = gobjects(0);
    for L = P.MAIN_CAPS
        b = P.B_MAIN;  if L == 100, b = P.B_100; end
        T = getRun(Y, "MAIN_noNuc", L, b);
        k = kpiRow(K, "MAIN_noNuc", "emis", L, b);
        if strcmp(what, 'share'), v = T.lowcarbon_share_pct; else, v = T.emis_Mt; end
        ls = '-';  if L == 1000, ls = '--'; end           % 900 and 1,000 km2 overlap: dash 1,000 so both show
        h(end+1) = plot(ax, T.year, v, ls, 'Color', capCol(P, L), 'LineWidth', P.LW, ...
                        'DisplayName', sprintf('%d km^2', L)); %#ok<AGROW>
        if ~isnan(k.land_full_year)
            j = find(T.year == k.land_full_year, 1);
            plot(ax, T.year(j), v(j), 'o', 'MarkerSize', P.MS, 'MarkerFaceColor', capCol(P, L), ...
                 'MarkerEdgeColor', 'k', 'HandleVisibility', 'off');
        end
    end
    h(end+1) = plot(ax, nan, nan, 'o', 'MarkerSize', P.MS, 'MarkerFaceColor', [0.7 0.7 0.7], ...
                    'MarkerEdgeColor', 'k', 'LineStyle', 'none', 'DisplayName', 'Land-exhaustion year');
    if strcmp(what, 'share')
        finishAx(ax, P, 'Year', 'Renewable share of generation (%)', ...
                 'Renewable share by land cap (budget NIS 400 bn)', P.YEARS, [0 100]);
        name = 'Fig02a_rebound_RE_share_by_land_cap';
    else
        h(end+1) = yline(ax, T.emis_Mt(1), '--', 'Color', 'k', 'LineWidth', 1.6, 'DisplayName', '2023 level');
        finishAx(ax, P, 'Year', 'Annual emissions (MtCO_2e)', ...
                 'Annual emissions by land cap (budget NIS 400 bn)', P.YEARS, [0 80]);
        name = 'Fig02b_rebound_annual_emissions_by_land_cap';
    end
    legOut(ax, h, P);
    saveFig(fig, P, name);
end

function fig02c(K, Y, P)
    T = getRun(Y, "MAIN_noNuc", 400, P.B_MAIN);
    k = kpiRow(K, "MAIN_noNuc", "emis", 400, P.B_MAIN);
    other = max(0, T.Total_TWh - T.Solar_TWh - T.Gas_TWh - T.Batt_TWh);    % coal before 2030
    [fig, ax] = newFig(P);
    ha = area(ax, T.year, [T.Solar_TWh T.Batt_TWh T.Gas_TWh other], 'LineStyle', 'none');
    ha(1).FaceColor = [0.98 0.76 0.16];  ha(1).DisplayName = 'PV (direct)';
    ha(2).FaceColor = [0.40 0.68 0.88];  ha(2).DisplayName = 'Storage discharge';
    ha(3).FaceColor = [0.55 0.55 0.55];  ha(3).DisplayName = 'Gas';
    ha(4).FaceColor = [0.20 0.20 0.20];  ha(4).DisplayName = 'Coal';
    xline(ax, k.land_full_year, ':', sprintf('Land exhausted (%d)', k.land_full_year), 'Color', 'k', ...
          'LineWidth', 1.8, 'FontSize', P.FS_TXT, 'LabelVerticalAlignment', 'top', ...
          'LabelHorizontalAlignment', 'left', 'HandleVisibility', 'off');
    finishAx(ax, P, 'Year', 'Generation (TWh)', 'Generation by source, 400 km^2 (budget NIS 400 bn)', P.YEARS, [0 200]);
    legOut(ax, flip(ha), P);
    saveFig(fig, P, 'Fig02c_generation_mix_400km2');
end

function fig03a(K, ~, P),  budgetCurves(K, P, 'emis');   end
function fig03b(K, ~, P),  budgetCurves(K, P, 'share');  end

function budgetCurves(K, P, what)
    [fig, ax] = newFig(P);  h = gobjects(0);
    for L = P.MAIN_CAPS(P.MAIN_CAPS >= 400)
        G  = sortrows(K(K.grp == "MAIN_noNuc" & K.land_km2 == L, :), 'budget_bn');
        lc = K(K.grp == "LEASTCOST_noNuc" & K.land_km2 == L, :);
        if height(lc) ~= 1, error('Least-cost run for %d km2 not found.', L); end
        if strcmp(what, 'emis'), v = [lc.emis_cum_Mt; G.emis_cum_Mt];
        else,                    v = [lc.lowcarbon_share_2050_pct; G.lowcarbon_share_2050_pct]; end
        h(end+1) = plot(ax, [0; G.budget_vs_leastcost_pct], v, '-o', 'Color', capCol(P, L), 'LineWidth', P.LW, ...
            'MarkerSize', P.MS - 2, 'MarkerFaceColor', capCol(P, L), 'DisplayName', sprintf('%d km^2', L)); %#ok<AGROW>
    end
    if strcmp(what, 'emis')
        finishAx(ax, P, 'Budget above least cost (%)', 'Cumulative emissions 2023-2050 (MtCO_2e)', ...
                 'Cumulative emissions vs budget', [0 16], []);
        name = 'Fig03a_cumulative_emissions_vs_budget';
    else
        finishAx(ax, P, 'Budget above least cost (%)', 'Renewable share in 2050 (%)', ...
                 'End state vs budget', [0 16], [40 100]);
        name = 'Fig03b_RE_share_2050_vs_budget';
    end
    legOut(ax, h, P);
    saveFig(fig, P, name);
end

function fig03c(K, ~, P)
    [fig, ax] = newFig(P);  h = gobjects(0);
    for L = P.MAIN_CAPS(P.MAIN_CAPS >= 400)
        G = sortrows(K(K.grp == "MAIN_noNuc" & K.land_km2 == L, :), 'budget_bn');
        d = G.dual_budget_t_per_mNIS;  d(d < 0.1) = NaN;               % ~0 = budget not binding
        h(end+1) = plot(ax, G.budget_vs_leastcost_pct, d, '-o', 'Color', capCol(P, L), 'LineWidth', P.LW, ...
            'MarkerSize', P.MS - 2, 'MarkerFaceColor', capCol(P, L), 'DisplayName', sprintf('%d km^2', L)); %#ok<AGROW>
    end
    set(ax, 'YScale', 'log');
    finishAx(ax, P, 'Budget above least cost (%)', 'Marginal value of budget (tCO_2e per million NIS)', ...
             'Shadow price of the budget', [0 16], []);
    legOut(ax, h, P);
    saveFig(fig, P, 'Fig03c_budget_shadow_price');
end

function fig04a(K, Y, P)
    [fig, ax] = newFig(P);  h = gobjects(0);
    for L = [400 600 1000]
        Tb = getRun(Y, "MAIN_noNuc", L, P.B105(L));
        Tx = getRun(Y, "SENS_A15",   L, sensBudget(K, "SENS_A15", L, P.PCT_SENS));
        h(end+1) = plot(ax, Tb.year, Tb.lowcarbon_share_pct, '-', 'Color', capCol(P, L), 'LineWidth', P.LW, ...
            'DisplayName', sprintf('%d km^2, base', L)); %#ok<AGROW>
        h(end+1) = plot(ax, Tx.year, Tx.lowcarbon_share_pct, '--', 'Color', capCol(P, L), 'LineWidth', P.LW, ...
            'DisplayName', sprintf('%d km^2, deployment \\times2', L)); %#ok<AGROW>
    end
    finishAx(ax, P, 'Year', 'Renewable share of generation (%)', ...
             'Faster deployment: earlier, deeper rebound, same 2050', P.YEARS, [0 100]);
    legOut(ax, h, P);
    saveFig(fig, P, 'Fig04a_RE_share_base_vs_deployment_x2');
end

function fig04b(K, ~, P)
% Base (solid) at 400/600/1,000 km2; deployment x2 (dashed) at 400/600/1,000 and,
% where land does not bind, at 1,500 and 2,000 km2 (A15L run; drawn if loaded).
    [fig, ax] = newFig(P);  h = gobjects(0);
    for L = [400 600 1000 1500 2000]
        GA = sortrows(K(K.grp == "SENS_A15" & K.phase == "emis" & K.land_km2 == L, :), 'budget_bn');
        lA = K(K.grp == "SENS_A15" & K.phase == "cost" & K.land_km2 == L, :);
        if L <= 1000
            G  = sortrows(K(K.grp == "MAIN_noNuc" & K.land_km2 == L, :), 'budget_bn');
            lc = K(K.grp == "LEASTCOST_noNuc" & K.land_km2 == L, :);
            h(end+1) = plot(ax, [0; G.budget_vs_leastcost_pct], [lc.emis_cum_Mt; G.emis_cum_Mt], '-o', ...
                'Color', capCol(P, L), 'LineWidth', P.LW, 'MarkerSize', P.MS - 2, 'MarkerFaceColor', capCol(P, L), ...
                'DisplayName', sprintf('%d km^2, base', L)); %#ok<AGROW>
        end
        if isempty(GA) || height(lA) ~= 1
            fprintf('  Fig04b: no deployment x2 results at %d km2 - line skipped\n', L);
            continue
        end
        x = [0; GA.budget_vs_leastcost_pct];  y = [lA.emis_cum_Mt; GA.emis_cum_Mt];
        if L <= 1000
            h(end+1) = plot(ax, x, y, '--s', 'Color', capCol(P, L), 'LineWidth', P.LW, 'MarkerSize', P.MS - 1, ...
                'MarkerFaceColor', 'w', 'DisplayName', sprintf('%d km^2, deployment \\times2', L)); %#ok<AGROW>
        else
            % 1,500 and 2,000 km2 almost coincide with 1,000 km2: markers only, drawn on top
            mk = 'd';  if L == 2000, mk = 'x'; end
            h(end+1) = plot(ax, x, y, mk, 'Color', capCol(P, L), 'LineStyle', 'none', 'LineWidth', 2, ...
                'MarkerSize', P.MS + 3, 'DisplayName', sprintf('%d km^2, deployment \\times2', L)); %#ok<AGROW>
        end
        fprintf('  Fig04b %4d km2 x2: %s Mt at %s %% above least cost\n', L, mat2str(round(y', 1)), mat2str(round(x', 1)));
    end
    finishAx(ax, P, 'Budget above least cost (%)', 'Cumulative emissions 2023-2050 (MtCO_2e)', ...
             'Money matters only when deployment is faster', [0 21], []);
    legOut(ax, h, P);
    saveFig(fig, P, 'Fig04b_cumulative_emissions_vs_budget_base_vs_deployment_x2');
end

function fig04c(K, Y, P),  additions(K, Y, P, 'PV');       end
function fig04d(K, Y, P),  additions(K, Y, P, 'Storage');  end

function additions(K, Y, P, tech)
% Annual additions [GW/yr] vs the deployment limit at 1,000 km2: lowest feasible
% budget (= least-cost pathway) vs the highest budget.
    G   = K(K.grp == "MAIN_noNuc" & K.land_km2 == 1000, :);
    Tlo = getRun(Y, "MAIN_noNuc", 1000, min(G.budget_bn));
    Thi = getRun(Y, "MAIN_noNuc", 1000, max(G.budget_bn));
    yrA = Tlo.year(1:end-1);                         % addition in year y is in service from y+1
    if strcmp(tech, 'PV')
        R = P.RAMP_PV;   lo = diff(Tlo.K_solar_GW);  hi = diff(Thi.K_solar_GW);
        name = 'Fig04c_PV_additions_vs_limit_1000km2';
    else
        R = P.RAMP_BATT; lo = diff(Tlo.K_batt_GW);   hi = diff(Thi.K_batt_GW);
        name = 'Fig04d_storage_additions_vs_limit_1000km2';
    end
    lim = interp1(R(:,1), R(:,2), min(max(yrA, R(1,1)), R(end,1)));
    [fig, ax] = newFig(P);  h = gobjects(0);
    h(end+1) = stairs(ax, [yrA; yrA(end) + 1] - 0.5, [lim; lim(end)], '-', 'Color', 'k', 'LineWidth', 2.2, ...
        'DisplayName', 'Deployment limit (Table 2)');
    h(end+1) = plot(ax, yrA, max(lo, 0), 'o', 'MarkerSize', P.MS, 'MarkerFaceColor', [0.13 0.40 0.75], ...
        'MarkerEdgeColor', 'k', 'LineStyle', 'none', ...
        'DisplayName', sprintf('Least-cost pathway (NIS %.1f bn)', min(G.budget_bn)));
    h(end+1) = plot(ax, yrA, max(hi, 0), 's', 'MarkerSize', P.MS, 'MarkerFaceColor', 'w', ...
        'MarkerEdgeColor', [0.80 0.33 0.05], 'LineWidth', 1.8, 'LineStyle', 'none', ...
        'DisplayName', sprintf('Budget NIS %.0f bn', max(G.budget_bn)));
    finishAx(ax, P, 'Year of construction', sprintf('%s additions (GW/yr)', tech), ...
             sprintf('%s additions vs the deployment limit, 1,000 km^2', tech), P.YEARS, [0 7.5]);
    legOut(ax, h, P);
    saveFig(fig, P, name);
end

function fig05a(K, Y, P),  demandFig(K, Y, P, 400, 'Fig05a_annual_emissions_demand_400km2');  end
function fig05b(K, Y, P),  demandFig(K, Y, P, 600, 'Fig05b_annual_emissions_demand_600km2');  end

function demandFig(K, Y, P, L, name)
    T1 = getRun(Y, "MAIN_noNuc", L, P.B105(L));
    T2 = getRun(Y, "SENS_D1",    L, sensBudget(K, "SENS_D1", L, P.PCT_SENS));
    T3 = getRun(Y, "SENS_D2",    L, sensBudget(K, "SENS_D2", L, P.PCT_SENS));
    [fig, ax] = newFig(P);  h = gobjects(0);
    h(end+1) = plot(ax, T1.year, T1.emis_Mt, '-',  'Color', [0 0 0],          'LineWidth', P.LW, ...
        'DisplayName', sprintf('Base demand (%.0f TWh in 2050)', T1.Total_TWh(end)));
    h(end+1) = plot(ax, T2.year, T2.emis_Mt, '--', 'Color', [0.85 0.37 0.01], 'LineWidth', P.LW, ...
        'DisplayName', sprintf('High demand D1 (%.0f TWh)', T2.Total_TWh(end)));
    h(end+1) = plot(ax, T3.year, T3.emis_Mt, '-.', 'Color', [0.46 0.11 0.60], 'LineWidth', P.LW, ...
        'DisplayName', sprintf('Data centres D2 (%.0f TWh)', T3.Total_TWh(end)));
    h(end+1) = yline(ax, T1.emis_Mt(1), ':', 'Color', [0.3 0.3 0.3], 'LineWidth', 1.8, 'DisplayName', '2023 level');
    finishAx(ax, P, 'Year', 'Annual emissions (MtCO_2e)', sprintf('Demand growth moves the clock: %d km^2', L), ...
             P.YEARS, [0 70]);
    legOut(ax, h, P);
    saveFig(fig, P, name);
end

function fig06a(~, Y, P)
    [fig, ax] = newFig(P);  h = gobjects(0);
    for L = [400 600]
        T0 = getRun(Y, "MAIN_noNuc", L, P.B_MAIN);
        T1 = getRun(Y, "MAIN_nuc",   L, P.B_MAIN);
        h(end+1) = plot(ax, T0.year, T0.lowcarbon_share_pct, '-',  'Color', capCol(P, L), 'LineWidth', P.LW, ...
            'DisplayName', sprintf('%d km^2, without nuclear', L)); %#ok<AGROW>
        h(end+1) = plot(ax, T1.year, T1.lowcarbon_share_pct, '--', 'Color', capCol(P, L), 'LineWidth', P.LW, ...
            'DisplayName', sprintf('%d km^2, with 3 GW nuclear', L)); %#ok<AGROW>
    end
    xline(ax, 2043, ':', 'Nuclear online (2043)', 'Color', 'k', 'LineWidth', 1.6, 'FontSize', P.FS_TXT, ...
          'LabelVerticalAlignment', 'bottom', 'LabelHorizontalAlignment', 'left', 'HandleVisibility', 'off');
    finishAx(ax, P, 'Year', 'Low-carbon share of generation (%)', ...
             'Nuclear delays the rebound but does not remove it', P.YEARS, [0 100]);
    legOut(ax, h, P);
    saveFig(fig, P, 'Fig06a_low_carbon_share_with_without_nuclear');
end

function fig06b(K, ~, P)
    caps = P.MAIN_CAPS(P.MAIN_CAPS >= 400);
    E0 = nan(size(caps));  E1 = E0;
    for i = 1:numel(caps)
        E0(i) = kpiRow(K, "MAIN_noNuc", "emis", caps(i), P.B_MAIN).emis_cum_Mt;
        E1(i) = kpiRow(K, "MAIN_nuc",   "emis", caps(i), P.B_MAIN).emis_cum_Mt;
    end
    e400 = E1(caps == 400);
    Leq  = interp1(E0, caps, e400);                  % land without nuclear with the same emissions
    [fig, ax] = newFig(P);  h = gobjects(0);
    h(end+1) = plot(ax, caps, E0, '-o', 'Color', [0.10 0.10 0.10], 'LineWidth', P.LW, 'MarkerSize', P.MS, ...
        'MarkerFaceColor', [0.10 0.10 0.10], 'DisplayName', 'Without nuclear');
    h(end+1) = plot(ax, caps, E1, '--s', 'Color', [0.80 0.33 0.05], 'LineWidth', P.LW, 'MarkerSize', P.MS, ...
        'MarkerFaceColor', 'w', 'DisplayName', 'With 3 GW nuclear');
    if ~isnan(Leq)
        plot(ax, [400 Leq], [e400 e400], '-', 'Color', [0.5 0.5 0.5], 'LineWidth', 1.4, 'HandleVisibility', 'off');
        plot(ax, Leq, e400, 'v', 'MarkerSize', P.MS, 'MarkerFaceColor', [0.5 0.5 0.5], 'MarkerEdgeColor', 'k', ...
             'HandleVisibility', 'off');
        text(ax, (400 + Leq) / 2, e400 + 15, sprintf('3 GW nuclear \\approx +%.0f km^2', Leq - 400), ...
             'FontSize', P.FS_TXT, 'Color', 'k', 'HorizontalAlignment', 'center', 'VerticalAlignment', 'bottom');
    end
    finishAx(ax, P, 'Solar land cap (km^2)', 'Cumulative emissions 2023-2050 (MtCO_2e)', ...
             'Nuclear as a substitute for land (budget NIS 400 bn)', [380 1020], []);
    legOut(ax, h, P);
    saveFig(fig, P, 'Fig06b_cumulative_emissions_vs_land_nuclear');
    fprintf('Fig06b: at 400 km2 with nuclear %.0f Mt = without nuclear at %.0f km2\n', e400, Leq);
end

function fig07a(~, Y, P),  landFlow(Y, P, "MAIN_noNuc", @(L) P.B_MAIN, 'Base demand', 'Fig07a_land_as_a_flow_base_demand');  end
function fig07b(K, Y, P),  landFlow(Y, P, "SENS_D2", @(L) sensBudget(K, "SENS_D2", L, P.PCT_SENS), ...
                                    'Data centres (D2)', 'Fig07b_land_as_a_flow_data_centres');  end

function landFlow(Y, P, grp, budgetOf, label, name)
% Lower-bound estimate: after the peak year, the PV capacity needed to keep the peak
% share is share_peak * demand / yield_peak (RE energy per GW of PV in the peak year).
    [fig, ax] = newFig(P);  h = gobjects(0);  rows = {};
    for L = [400 600]
        T  = getRun(Y, grp, L, budgetOf(L));
        re = T.Solar_TWh + T.Batt_TWh;
        [sPk, ip] = max(re ./ T.Total_TWh);
        yld  = re(ip) / T.K_solar_GW(ip);                         % TWh per GW
        Lreq = max(T.K_solar_GW, sPk * T.Total_TWh / yld) * P.LAND_INTENSITY;
        post = T.year >= T.year(ip);
        p = polyfit(T.year(post), Lreq(post), 1);
        h(end+1) = plot(ax, T.year, T.K_solar_GW * P.LAND_INTENSITY, '-', 'Color', capCol(P, L), 'LineWidth', P.LW, ...
            'DisplayName', sprintf('%d km^2: land used', L)); %#ok<AGROW>
        h(end+1) = plot(ax, T.year(post), Lreq(post), '--', 'Color', capCol(P, L), 'LineWidth', P.LW, ...
            'DisplayName', sprintf('%d km^2: needed to hold %.0f%% (+%.0f km^2/yr)', L, 100 * sPk, p(1))); %#ok<AGROW>
        rows(end+1, :) = {label, L, T.year(ip), 100 * sPk, yld, Lreq(end), p(1)}; %#ok<AGROW>
    end
    finishAx(ax, P, 'Year', 'PV land (km^2)', sprintf('Land as a flow: %s', label), P.YEARS, [0 800]);
    legOut(ax, h, P);
    saveFig(fig, P, name);
    FT = cell2table(rows, 'VariableNames', {'demand', 'land_cap_km2', 'peak_year', 'peak_share_pct', ...
        'yield_TWh_per_GW', 'land_needed_2050_km2', 'land_needed_slope_km2_per_yr'});
    writetable(FT, fullfile(P.outDir, [name '_summary.csv']));
    disp(FT);
end

function table4(K, ~, P)
    sets = {"base (beta 1)",     "LEASTCOST_noNuc", "MAIN_noNuc";
            "beta 0.6",          "SENS_B06",        "SENS_B06";
            "beta 0.25",         "SENS_B025",       "SENS_B025";
            "beta 0",            "SENS_B0",         "SENS_B0";
            "storage cost x1.5", "SENS_S",          "SENS_S"};
    rows = {};
    for i = 1:size(sets, 1)
        for L = [400 1000]
            kc = K(K.grp == sets{i, 2} & K.phase == "cost" & K.land_km2 == L, :);
            if height(kc) ~= 1, error('Least-cost run %s, %d km2 not found.', sets{i, 2}, L); end
            if sets{i, 3} == "MAIN_noNuc"
                ke = kpiRow(K, "MAIN_noNuc", "emis", L, P.B105(L));
            else
                ke = kpiRow(K, sets{i, 3}, "emis", L, sensBudget(K, sets{i, 3}, L, P.PCT_SENS));
            end
            rows(end+1, :) = {sets{i, 1}, L, kc.cost_bn, kc.cap2050_gas_GW, kc.emis_cum_Mt, ...
                              ke.budget_vs_leastcost_pct, ke.cap2050_gas_GW, ke.emis_cum_Mt}; %#ok<AGROW>
        end
    end
    T4 = cell2table(rows, 'VariableNames', {'setting', 'land_km2', 'leastcost_bn', 'gas2050_GW_at_leastcost', ...
        'emis_cum_Mt_at_leastcost', 'budget_above_leastcost_pct', 'gas2050_GW_at_1p05', 'emis_cum_Mt_at_1p05'});
    writetable(T4, fullfile(P.outDir, 'Table4_beta_storage_cost.csv'));
    disp(T4);
end

%% =========================================================================
%  DATA: choose run folders, read, check
%% =========================================================================
function [K, Y] = loadFor(keys, CAT, figId, P)
    K = table();  Y = table();
    for i = 1:numel(keys)
        D = getDataset(keys{i}, CAT, figId, P, false);
        K = [K; D.K]; %#ok<AGROW>
        Y = [Y; D.Y]; %#ok<AGROW>
    end
    % Budget above least cost (%): KPI_summary of TEST_CELLS runs may leave it empty.
    % Fill it from the least-cost row of the same setting and land cap, when loaded.
    if ~isempty(K)
        miss = find(K.phase == "emis" & isnan(K.budget_vs_leastcost_pct));
        for r = miss'
            lc = K(K.grp == K.grp(r) & K.phase == "cost" & K.land_km2 == K.land_km2(r), :);
            if K.grp(r) == "MAIN_noNuc" || K.grp(r) == "MAIN_nuc"
                lc = K(K.grp == "LEASTCOST_noNuc" & K.land_km2 == K.land_km2(r), :);
            end
            if height(lc) == 1
                K.budget_vs_leastcost_pct(r) = 100 * (K.budget_bn(r) / lc.cost_bn - 1);
            end
        end
    end
end

function D = getDataset(key, CAT, figId, P, reset)
% Asks for the run folder of a dataset once per session and caches it.
    persistent cache lastDir
    if reset || isempty(cache)
        cache = containers.Map();  lastDir = pwd;
        if reset, D = []; return; end
    end
    if isKey(cache, key), D = cache(key); return; end
    c = CAT.(key);
    while true
        prompt = sprintf('%s needs: %s - choose the RUN FOLDER', figId, c.desc);
        fprintf('\n%s\n', prompt);
        runDir = uigetdir(lastDir, prompt);
        if isequal(runDir, 0), error('No folder chosen for %s.', c.desc); end
        lastDir = fileparts(runDir);
        [D, problems] = readRun(runDir, c, P);
        if isempty(problems), break; end
        msg = sprintf('The folder\n%s\ndoes not look like:\n%s\n\n%s', runDir, c.desc, strjoin(problems, newline));
        if strcmp(questdlg(msg, 'Check the run folder', 'Choose again', 'Use anyway', 'Choose again'), 'Use anyway')
            break
        end
    end
    cache(key) = D;
end

function [D, problems] = readRun(runDir, c, P)
    problems = {};
    kf = findFile(runDir, 'KPI_summary.csv');
    if isempty(kf)
        [f, p] = uigetfile('*.csv', sprintf('KPI_summary.csv not found - choose it for: %s', c.desc), runDir);
        if isequal(f, 0), error('KPI_summary.csv not found in %s.', runDir); end
        kf = fullfile(p, f);
    end
    T = readtable(kf, 'TextType', 'string');
    T = T(string(T.ResultStatus) == "OPTIMAL", :);
    if isempty(T), problems{end+1} = '- no OPTIMAL scenarios in KPI_summary.csv'; end
    % checks: cost vs emission run, with vs without nuclear
    % keep only the rows of the requested type (a folder may hold both least-cost and emission rows)
    isCostRow = T.MaxCost >= 1e12;
    if c.phase == "cost", T = T(isCostRow, :); else, T = T(~isCostRow, :); end
    if c.phase == "cost" && isempty(T),  problems{end+1} = '- no LEAST-COST rows (MaxCost = 1e13) in this folder'; end
    if c.phase == "emis" && isempty(T),  problems{end+1} = '- no EMISSION rows (finite budgets) in this folder'; end
    if ismember('Cap2050_Nuclear', T.Properties.VariableNames) && ~isempty(T)
        hasNuc = any(T.Cap2050_Nuclear > 0);
        if c.nuclear && ~hasNuc,  problems{end+1} = '- expected a run WITH nuclear'; end
        if ~c.nuclear && hasNuc,  problems{end+1} = '- expected a run WITHOUT nuclear'; end
    end
    D.K = kpiTable(T, c, P);
    D.Y = table();
    if c.yearly
        yf = findFile(runDir, 'yearly_summary.csv');
        if isempty(yf)
            [f, p] = uigetfile('*.csv', sprintf('yearly_summary.csv not found - choose it for: %s', c.desc), runDir);
            if isequal(f, 0), error('yearly_summary.csv not found in %s (run yearly_export.m on it first).', runDir); end
            yf = fullfile(p, f);
        end
        D.Y = yearlyTable(readtable(yf, 'TextType', 'string'), c);
    end
    fprintf('  %s\n  %d scenarios, land caps %s km2', runDir, height(D.K), mat2str(unique(D.K.land_km2)'));
    if c.phase == "emis"
        fprintf(', budgets %.1f-%.1f bn', min(D.K.budget_bn), max(D.K.budget_bn));
    end
    if c.yearly, fprintf(', %d yearly rows', height(D.Y)); end
    fprintf('\n');
end

function f = findFile(runDir, name)
% tables\<name> first, otherwise anywhere inside the run folder (newest); '' if none.
    f = fullfile(runDir, 'tables', name);
    if isfile(f), return; end
    d = dir(fullfile(runDir, '**', name));
    if isempty(d), f = ''; return; end
    [~, i] = max([d.datenum]);
    f = fullfile(d(i).folder, d(i).name);
end

function Kr = kpiTable(T, c, P)
    n = height(T);
    Kr = table();
    Kr.grp = repmat(c.grp, n, 1);  Kr.phase = repmat(c.phase, n, 1);
    Kr.land_km2 = T.MaxAreaSolar;
    if c.phase == "cost"
        Kr.budget_bn = nan(n, 1);  Kr.budget_vs_leastcost_pct = zeros(n, 1);
    else
        Kr.budget_bn = round(T.MaxCost / 1e9, 2);
        Kr.budget_vs_leastcost_pct = colOr(T, 'BudgetVsMin_pct', nan(n, 1));
    end
    Kr.cost_bn     = T.TotalCost_AllYears / 1e9;
    Kr.emis_cum_Mt = T.TotalEmissions_AllYears / 1e6;
    re = T.RenewablesPct2050;
    if max(re, [], 'omitnan') <= 1.0001, re = 100 * re; end           % fraction -> %
    Kr.lowcarbon_share_2050_pct = re;
    gas = T.Cap2050_Gas;
    if max(gas, [], 'omitnan') > 500, gas = gas / 1000; end           % MW -> GW
    Kr.cap2050_gas_GW = gas;
    Kr.land_full_year = colOr(T, 'LandFullYear', nan(n, 1));
    Kr.dual_budget_t_per_mNIS = abs(colOr(T, 'Dual_Budget', nan(n, 1))) * P.DUAL_BUDGET_FACTOR;
end

function Yr = yearlyTable(T, c)
    n = height(T);
    Yr = table();
    Yr.grp = repmat(c.grp, n, 1);  Yr.phase = repmat(c.phase, n, 1);
    Yr.land_km2 = T.Area_km2;
    if c.phase == "cost", Yr.budget_bn = nan(n, 1); else, Yr.budget_bn = round(T.Budget_bn, 2); end
    Yr.year = T.Year;
    Yr.lowcarbon_share_pct = T.RE_pct;            % includes nuclear in the nuclear run
    Yr.emis_Mt   = T.Emis_Mt;
    Yr.Solar_TWh = T.Solar_TWh;  Yr.Gas_TWh = T.Gas_TWh;  Yr.Batt_TWh = T.Batt_TWh;  Yr.Total_TWh = T.Total_TWh;
    Yr.K_solar_GW = T.K_solar_GW;  Yr.K_gas_GW = T.K_gas_GW;  Yr.K_batt_GW = T.K_batt_GW;
end

function v = colOr(T, name, default)
    if ismember(name, T.Properties.VariableNames), v = T.(name); else, v = default; end
end

%% =========================================================================
%  SELECTION HELPERS
%% =========================================================================
function T = getRun(Y, grp, land, budget)
% Yearly rows (2023-2050) of one scenario of an emission run.
    m = Y.grp == grp & Y.phase == "emis" & Y.land_km2 == land & abs(Y.budget_bn - budget) < 0.005;
    T = sortrows(Y(m, :), 'year');
    if height(T) ~= 28
        error('%s, %d km2, budget %.2f bn: %d yearly rows found (expected 28).', grp, land, budget, height(T));
    end
end

function k = kpiRow(K, grp, phase, land, budget)
    m = K.grp == grp & K.phase == phase & K.land_km2 == land & abs(K.budget_bn - budget) < 0.005;
    k = K(m, :);
    if height(k) ~= 1
        error('%s (%s), %d km2, budget %.2f bn: %d KPI rows found (expected 1).', grp, phase, land, budget, height(k));
    end
end

function b = sensBudget(K, grp, land, pct)
% Budget [bn NIS] of the emission scenario at pct % above the least cost of its setting.
    m = K.grp == grp & K.phase == "emis" & K.land_km2 == land & abs(K.budget_vs_leastcost_pct - pct) < 0.3;
    b = K.budget_bn(m);
    if numel(b) ~= 1
        error('%s, %d km2: %d scenarios at %g%% above least cost (expected 1).', grp, land, numel(b), pct);
    end
end

%% =========================================================================
%  STYLE
%% =========================================================================
function c = capCol(P, L)
    c = P.CAPCOL(P.CAPS == L, :);
end

function [fig, ax] = newFig(P)
    fig = figure('Color', 'w', 'Units', 'centimeters', 'Position', [2 2 P.FIG_W P.FIG_H], ...
                 'InvertHardcopy', 'off', 'PaperPositionMode', 'auto');
    ax = axes(fig, 'Color', 'w');
    try, ax.Toolbar.Visible = 'off'; catch, end           % no axes toolbar in the exported image
    hold(ax, 'on');
end

function finishAx(ax, P, xl, yl, ttl, xlimV, ylimV)
    set(ax, 'FontSize', P.FS, 'FontName', 'Arial', 'LineWidth', 1.1, 'Box', 'on', 'TickDir', 'out', ...
            'XColor', 'k', 'YColor', 'k', 'Color', 'w', 'Layer', 'top');
    grid(ax, 'on');  ax.GridColor = [0.6 0.6 0.6];  ax.GridAlpha = 0.25;
    xlabel(ax, xl, 'FontSize', P.FS_LAB, 'Color', 'k');
    ylabel(ax, yl, 'FontSize', P.FS_LAB, 'Color', 'k');
    if P.SHOW_TITLES, title(ax, ttl, 'FontSize', P.FS_LAB, 'FontWeight', 'bold', 'Color', 'k'); end
    if ~isempty(xlimV), xlim(ax, xlimV); end
    if ~isempty(ylimV), ylim(ax, ylimV); end
end

function legOut(ax, h, P)
% Legend outside the axes (right), so it never covers the data.
    legend(ax, h, 'Location', 'eastoutside', 'Box', 'off', 'FontSize', P.FS_LEG, 'TextColor', 'k', ...
           'Interpreter', 'tex');
end

function saveFig(fig, P, name)
    drawnow;
    base = fullfile(P.outDir, name);
    if exist('exportgraphics', 'file')
        exportgraphics(fig, [base '.png'], 'Resolution', 300, 'BackgroundColor', 'white');
        exportgraphics(fig, [base '.pdf'], 'ContentType', 'vector', 'BackgroundColor', 'white');
    else
        print(fig, [base '.png'], '-dpng', '-r300');
        print(fig, [base '.pdf'], '-dpdf', '-painters', '-bestfit');
    end
    savefig(fig, [base '.fig']);
    fprintf('  saved %s (.png .pdf .fig)\n', name);
end
