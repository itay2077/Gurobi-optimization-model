function D = load_inputs(xlsFile)
% LOAD_INPUTS  Read the model input data from the Excel workbook, as is.
%   D = load_inputs(xlsFile)
%   No scenario settings are applied here (demand path, retirement, ... are
%   applied in build_params.m). No Excel/COM needed (readmatrix/readtable).
%
%   D fields:
%     startYr, yearLen, T, nYears   time layout (hourly, 2023 on)
%     Demand        [T x 1]  hourly demand from sheet 'ROTH 1.0', column J [MW]
%     cf_single     [8760x1] solar capacity factor of one year (column L), NaN -> 0
%     years         year column of the cost sheets
%     capMatrix, opMatrix, varMatrix  [years x 5] capex / fixed opex / var opex
%     cSolar_year, cBatt_year  [nYears x 1] life-cycle EF of PV / storage [t/MWh]
%     landYears, landDunamPerMW  solar land intensity by year (sheet 'area', column G)

    % ---- workbook layout ----
    sheetName    = 'ROTH 1.0';
    rangeDem     = 'J6:J245285';     % demand, hourly 2023-2050
    rangeCF      = 'L6:L8765';       % solar CF, one year
    sheetCapex   = 'capex';
    sheetOpex    = 'opex';
    sheetVarOpex = 'var-opex';
    rangeSolarEF = 'C9:C36';         % sheet 'PVEmissions', 2023-2050 (row 3 = 2017)
    rangeBattEF  = 'C8:C35';         % sheet 'StoargeEmission', 2023-2050 (row 2 = 2017)
    rangeArea    = 'A2:G60';         % sheet 'area'; column G = 0.3 x ground PV + 0.7 x dual-use PV, dunam/MW

    D = struct();
    D.startYr = 2023;
    D.yearLen = 8760;

    % ---- demand ----
    Demand   = readmatrix(xlsFile, 'Sheet', sheetName, 'Range', rangeDem);
    D.Demand = Demand(:);
    D.T      = numel(D.Demand);
    D.nYears = floor(D.T / D.yearLen);

    % ---- costs (rows by position: row 1 = 2023 ... row 28 = 2050) ----
    cap = readtable(xlsFile, 'Sheet', sheetCapex);
    op  = readtable(xlsFile, 'Sheet', sheetOpex);
    vr  = readtable(xlsFile, 'Sheet', sheetVarOpex);
    D.years     = cap.year;
    D.capMatrix = table2array(cap(:, 2:end));
    D.opMatrix  = table2array(op(:, 2:end));
    D.varMatrix = table2array(vr(:, 2:end));

    % ---- solar land intensity by year ----
    arA = readmatrix(xlsFile, 'Sheet', 'area', 'Range', rangeArea);
    arA = arA(~isnan(arA(:,1)), :);
    D.landYears      = arA(:,1);
    D.landDunamPerMW = arA(:,7);

    % ---- solar capacity factor (one year) ----
    cf_single = readmatrix(xlsFile, 'Sheet', sheetName, 'Range', rangeCF);
    cf_single(isnan(cf_single)) = 0;
    D.cf_single = cf_single;

    % ---- life-cycle emission factors of PV and storage, per year ----
    cSolar_year   = readmatrix(xlsFile, 'Sheet', 'PVEmissions', 'Range', rangeSolarEF);
    cSolar_year   = cSolar_year(:);
    D.cSolar_year = cSolar_year(1:D.nYears);
    cBatt_year    = readmatrix(xlsFile, 'Sheet', 'StoargeEmission', 'Range', rangeBattEF);
    cBatt_year    = cBatt_year(:);
    D.cBatt_year  = cBatt_year(1:D.nYears);
end
