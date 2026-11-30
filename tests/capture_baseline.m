function capture_baseline(outFile)
% CAPTURE_BASELINE  Save a reference copy of the model inputs and of the LP
% (built, not solved) BEFORE the refactor, so every refactor step can be
% checked for an identical model.
%
%   capture_baseline                       % -> tests\baseline\baseline_v5.mat
%   capture_baseline('D:\...\base.mat')
%
%   Saved in the file:
%     P       P_common exactly as OPT_ONE_SENS.m builds it
%     cases   one entry per test scenario: its arguments and the LP
%             (A, obj, rhs, sense, lb, ub, vtype, landRows, tLand)
%     info    git commit, date, MATLAB version
%
%   Reads the settings and inputs by executing the script's own sections
%   (same method as run_model_tests.m), so it reflects OPT_ONE_SENS.m as is.
%   One-off tool for the refactor; can be removed once it is finished.
%   Works only on the pre-refactor layout (commit f75db20, used to create
%   tests\baseline\baseline_v5.mat). Later code: use compare_to_baseline.m.

    here = fileparts(mfilename('fullpath'));
    root = fileparts(here);                       % project folder
    addpath(root);
    setup_paths();
    if nargin < 1 || isempty(outFile)
        outFile = fullfile(here, 'baseline', 'baseline_v5.mat');
    end
    if ~isfolder(fileparts(outFile)), mkdir(fileparts(outFile)); end

    t0 = tic;
    fprintf('\n===== capture_baseline =====\n');

    % ---- settings + inputs from the script itself ----
    W = load_script_sections(fullfile(root, 'OPT_ONE_SENS.m'));
    P = W.P_common;

    % ---- test scenarios: the script's first grid cell, emissions and cost objective ----
    maxRamp = [3 * W.ENABLE_NUCLEAR * P.p(1); ...
               W.solarRampList(1) * P.p(2); ...
               50 * P.p(3); ...
               0 * P.p(4); ...
               W.battRampList(1) * P.p(5)];
    defs = { ...
        'emissions', W.budgetList(1), W.areaList(1), W.betaList(1); ...
        'cost',      1e13,            W.areaList(1), W.betaList(1)};

    cases = struct('objective', {}, 'maxCost', {}, 'maxArea', {}, 'maxRamp', {}, ...
                   'beta', {}, 'model', {}, 'landRows', {}, 'tLand', {}, 'buildMin', {});
    for k = 1:size(defs, 1)
        PB = P;
        PB.OBJECTIVE  = defs{k,1};
        PB.BUILD_ONLY = true;
        fprintf('Building LP %d/%d (objective %s, budget %.4g bn NIS, land %g km2) ...\n', ...
            k, size(defs,1), defs{k,1}, defs{k,2}/1e9, defs{k,3});
        tb = tic;
        B  = solve_opt_one_once(defs{k,2}, defs{k,3}, maxRamp, defs{k,4}, PB);
        cases(k).objective = defs{k,1};
        cases(k).maxCost   = defs{k,2};
        cases(k).maxArea   = defs{k,3};
        cases(k).maxRamp   = maxRamp;
        cases(k).beta      = defs{k,4};
        cases(k).model     = B.model;
        cases(k).landRows  = B.landRows;
        cases(k).tLand     = B.tLand;
        cases(k).buildMin  = toc(tb) / 60;
        fprintf('  %d rows x %d columns, %d nonzeros, %.1f min\n', ...
            size(B.model.A,1), size(B.model.A,2), nnz(B.model.A), cases(k).buildMin);
    end

    % ---- provenance ----
    info = struct();
    info.created = char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm'));
    info.matlab  = version;
    [~, sha]     = system(sprintf('git -C "%s" rev-parse HEAD', root));
    info.commit  = strtrim(sha);

    save(outFile, 'P', 'cases', 'info', '-v7.3');
    d = dir(outFile);
    fprintf('Saved %s (%.0f MB) in %.1f min\n', outFile, d.bytes/1e6, toc(t0)/60);
end

%% ---------- helpers ----------
function W = load_script_sections(scriptFile)
% Execute the BASIC CONFIG and ONE TIME INPUTS ... MODEL PARAMETERS sections of
% the script and return all their variables in a struct (as in run_model_tests.m).
    txt = fileread(scriptFile);
    txt = strrep(txt, char(13), '');
    b1  = cut(txt, '%% ---------- BASIC CONFIG', '%% ---------- OUTDIR SELECTION');
    b2  = cut(txt, '%% ---------- ONE TIME INPUTS', '%% ---------- BUILD SCENARIOS');
    tmp = fullfile(tempdir, ['oos_baseline_tmp_' char(randi([97 122], 1, 8)) '.m']);
    fid = fopen(tmp, 'w', 'n', 'UTF-8');
    fprintf(fid, '%s\n%s\n', b1, b2);
    fclose(fid);
    cleanup = onCleanup(@() delete(tmp));
    run(tmp);
    vars = who;
    W = struct();
    for k = 1:numel(vars)
        if ~ismember(vars{k}, {'txt','b1','b2','tmp','fid','cleanup','vars','k','W','scriptFile'})
            W.(vars{k}) = eval(vars{k});
        end
    end
end

function s = cut(txt, a, b)
    ia = strfind(txt, a);  ib = strfind(txt, b);
    if isempty(ia) || isempty(ib), error('Section markers not found: "%s" / "%s"', a, b); end
    s = txt(ia(1):ib(1)-1);
end
