function S = sensitivity_settings()
% SENSITIVITY_SETTINGS  The sensitivity settings of the paper (Methods 2.4, spec v2).
%   S = sensitivity_settings()
%   One element per setting:
%     id, desc  short id and description
%     excel     required state of the Excel switches: 'base' | 'DC' | 'S'
%     areas     land caps [km2]
%     factors   emission-min budgets as factors of the least-cost C* of each cap
%     changes   {name, value; ...} settings that differ from the common sensitivity
%               settings (see sensitivity_cfg.m)
    S = struct('id', {}, 'desc', {}, 'excel', {}, 'areas', {}, 'factors', {}, 'changes', {});

    deploy2x = struct('solar', [2025 4.5; 2030 6.0; 2035 7.5; 2040 10.5; 2050 13.5], ...
                      'batt',  [2025 3.0; 2030 6.0; 2035 6.0; 2040 7.5;  2050 9.0]);

    S(end+1) = mk('D1',   'high demand (Noga 2026 high, 3.84%/yr)', 'base', [400 600 1000], 1.05, ...
                  {'DEMAND_PATH', 'noga2026_high'});
    S(end+1) = mk('D2',   'data centres 2 GW 2027 -> 3 GW 2030 -> 4.2 GW 2050 (Excel)', 'DC', [400 600 1000], 1.05, ...
                  cell(0, 2));
    S(end+1) = mk('A15',  'deployment rate 2x Table 2', 'base', [400 600 1000], [1.025 1.05 1.10 1.20], ...
                  {'RAMP_SCHEDULE', deploy2x});
    S(end+1) = mk('A15L', 'deployment rate 2x Table 2, land 1,500 (solar-led) and 2,000 km2 (land not binding)', 'base', [1500 2000], [1.025 1.05 1.10 1.20], ...
                  {'RAMP_SCHEDULE', deploy2x});
    S(end+1) = mk('B06',  'storage capacity credit beta = 0.6',  'base', [400 1000], 1.05, ...
                  {'ENABLE_BETA_SWEEP', true; 'betaList_onEnabled', 0.6});
    S(end+1) = mk('B025', 'storage capacity credit beta = 0.25', 'base', [400 1000], 1.05, ...
                  {'ENABLE_BETA_SWEEP', true; 'betaList_onEnabled', 0.25});
    S(end+1) = mk('B0',   'storage capacity credit beta = 0',    'base', [400 1000], 1.05, ...
                  {'ENABLE_BETA_SWEEP', true; 'betaList_onEnabled', 0});
    S(end+1) = mk('S',    'storage capital cost x1.5 (Excel)', 'S', [400 1000], 1.05, ...
                  cell(0, 2));
end

function s = mk(id, desc, excel, areas, factors, changes)
    s = struct('id', id, 'desc', desc, 'excel', excel, 'areas', areas, 'factors', factors, 'changes', {changes});
end
