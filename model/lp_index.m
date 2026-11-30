function ix = lp_index(n_sources, T)
% LP_INDEX  Column layout of the OPT ONE LP (used by build_lp and compute_kpis).
%   ix = lp_index(n_sources, T)
%   Variable blocks, in this order:
%     U(i,t)   generation to grid of source i at hour t (battery: discharge) [MW]
%     Z(i,t)   build steps of source i at hour t (non-zero only at year-end hours)
%     K(i,t)   installed capacity [MW]
%     ChB(t)   solar sent to the battery [MW]
%     Dump(t)  curtailed solar [MW]
%     E(t)     battery energy [MWh]
%     C(t)     cumulative discounted cost [million NIS]
    ix.U    = @(i,t)   (i-1)*T + t;
    ix.Z    = @(i,t)   n_sources*T   + (i-1)*T + t;
    ix.K    = @(i,t)   n_sources*T*2 + (i-1)*T + t;
    ix.ChB  = @(t)     n_sources*T*3 + t;
    ix.Dump = @(t)     n_sources*T*3 + T   + t;
    ix.E    = @(t)     n_sources*T*3 + 2*T + t;
    ix.C    = @(t)     n_sources*T*3 + 3*T + t;
    ix.numVars = n_sources*T*3 + 4*T;
end
