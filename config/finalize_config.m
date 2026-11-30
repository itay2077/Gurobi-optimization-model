function cfg = finalize_config(cfg)
% FINALIZE_CONFIG  Settings derived from the others; call once all changes are made.
%   cfg = finalize_config(cfg)
%     cfg.betaList   = betaList_onEnabled if ENABLE_BETA_SWEEP, else 0
%                      (0 = battery gets no credit in the reserve margin C13)
%     cfg.budgetList = 1e13 for OBJECTIVE = 'cost' (budget effectively unconstrained,
%                      one run per land cap)
    if cfg.ENABLE_BETA_SWEEP
        cfg.betaList = cfg.betaList_onEnabled;
    else
        cfg.betaList = 0;
    end
    if strcmp(cfg.OBJECTIVE, 'cost')
        cfg.budgetList = 1e13;
    end
end
