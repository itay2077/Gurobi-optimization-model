function [cfg, changes] = sensitivity_cfg(s, phase, budgets, testCells)
% SENSITIVITY_CFG  Run settings of one phase of one sensitivity setting.
%   [cfg, changes] = sensitivity_cfg(s, 'cost')
%   [cfg, changes] = sensitivity_cfg(s, 'emis', budgets, testCells)
%     s          one element of sensitivity_settings()
%     budgets    emis phase: budget list [NIS]
%     testCells  emis phase: [budget(1e9) area(km2)] rows to run
%   cfg     = default_config() + common sensitivity settings + s.changes + phase
%             settings, then finalize_config
%   changes = {name, value; ...} everything that was changed (for the run record)

    % every run: no nuclear, no RE target, beta = 1 unless the setting changes it,
    % automated folder creation, data-variant flag for Excel-switch settings
    common = {'ENABLE_NUCLEAR',     false; ...
              'RE_TARGET_2050',     0; ...
              'ENABLE_BETA_SWEEP',  true; ...
              'betaList_onEnabled', 1; ...
              'AUTO_NEW_RUN',       true; ...
              'SENS_DATA_VARIANT',  ~strcmp(s.excel, 'base')};

    switch phase
        case 'cost'     % least-cost run per land cap -> C*
            ph = {'OBJECTIVE',       'cost'; ...
                  'areaList',        s.areas; ...
                  'TEST_CELLS',      []; ...
                  'RUN_TAG',         sprintf('sens_%s_cost', s.id); ...
                  'RUN_DESCRIPTION', sprintf('Sensitivity %s (%s): least cost per land cap', s.id, s.desc)};
        case 'emis'     % emission-min at factor x C*
            ph = {'OBJECTIVE',               'emissions'; ...
                  'areaList',                s.areas; ...
                  'budgetList',              unique(budgets); ...
                  'TEST_CELLS',              testCells; ...
                  'SKIP_INFEASIBLE_BUDGETS', false; ...      % budgets are >= C* by construction
                  'RUN_TAG',                 sprintf('sens_%s_emis', s.id); ...
                  'RUN_DESCRIPTION',         sprintf('Sensitivity %s (%s): emission-min at %s x least cost', s.id, s.desc, mat2str(s.factors))};
        otherwise
            error('Unknown phase "%s" (cost | emis).', phase);
    end

    changes = [common; s.changes; ph];
    cfg = default_config();
    for k = 1:size(changes, 1)
        assert(isfield(cfg, changes{k,1}), 'Unknown setting "%s".', changes{k,1});
        cfg.(changes{k,1}) = changes{k,2};
    end
    cfg = finalize_config(cfg);
end
