function ok = compare_to_baseline(baseFile)
% COMPARE_TO_BASELINE  Rebuild the LP of every baseline case with the CURRENT
% code and check that it is identical to the one saved by capture_baseline.m.
%
%   ok = compare_to_baseline                     % tests\baseline\baseline_v5.mat
%   ok = compare_to_baseline('D:\...\base.mat')
%
%   Compared: P_common (all fields), and per case the LP fields
%   A, obj, rhs, sense, lb, ub, vtype, plus landRows and tLand.
%   Numeric fields must match to a relative 1e-12 (exact in practice).
%
%   How the current P_common is built: same method as capture_baseline.m
%   (executes the sections of OPT_ONE_SENS.m). Update the "current inputs"
%   block below when the refactor moves this into functions.
    here = fileparts(mfilename('fullpath'));
    root = fileparts(here);
    addpath(root);
    setup_paths();
    if nargin < 1 || isempty(baseFile)
        baseFile = fullfile(here, 'baseline', 'baseline_v5.mat');
    end
    t0 = tic;
    fprintf('\n===== compare_to_baseline =====\nBaseline: %s\n', baseFile);
    B = load(baseFile);
    fprintf('Baseline commit %s, created %s\n', B.info.commit, B.info.created);

    % ---- current inputs (update this block as the refactor proceeds) ----
    P = current_params(root);

    ok = true;
    ok = report('P_common', compare_values(B.P, P, 'P')) && ok;

    for k = 1:numel(B.cases)
        c  = B.cases(k);
        PB = P;  PB.OBJECTIVE = c.objective;  PB.BUILD_ONLY = true;
        tb = tic;
        R  = solve_opt_one_once(c.maxCost, c.maxArea, c.maxRamp, c.beta, PB);
        fprintf('Case %d (%s) rebuilt in %.1f min\n', k, c.objective, toc(tb)/60);
        msgs = compare_values(c.model, R.model, 'model');
        msgs = [msgs, compare_values(c.landRows, R.landRows, 'landRows')]; %#ok<AGROW>
        msgs = [msgs, compare_values(c.tLand, R.tLand, 'tLand')]; %#ok<AGROW>
        ok = report(sprintf('LP case %d (%s)', k, c.objective), msgs) && ok;
    end

    if ok
        fprintf('\n===== IDENTICAL to the baseline (%.1f min) =====\n', toc(t0)/60);
    else
        fprintf(2, '\n===== DIFFERENCES found (%.1f min) =====\n', toc(t0)/60);
    end
end

%% ---------- current inputs ----------
function P = current_params(root)
% P_common as the current code builds it (step 1: sections of OPT_ONE_SENS.m).
    txt = strrep(fileread(fullfile(root, 'OPT_ONE_SENS.m')), char(13), '');
    b1  = cut(txt, '%% ---------- BASIC CONFIG', '%% ---------- OUTDIR SELECTION');
    b2  = cut(txt, '%% ---------- ONE TIME INPUTS', '%% ---------- BUILD SCENARIOS');
    tmp = fullfile(tempdir, ['oos_compare_tmp_' char(randi([97 122], 1, 8)) '.m']);
    fid = fopen(tmp, 'w', 'n', 'UTF-8');
    fprintf(fid, '%s\n%s\n', b1, b2);
    fclose(fid);
    cleanup = onCleanup(@() delete(tmp));
    run(tmp);
    P = P_common;
end

function s = cut(txt, a, b)
    ia = strfind(txt, a);  ib = strfind(txt, b);
    if isempty(ia) || isempty(ib), error('Section markers not found: "%s" / "%s"', a, b); end
    s = txt(ia(1):ib(1)-1);
end

%% ---------- comparison ----------
function msgs = compare_values(a, b, name)
% List of differences between a and b (empty = identical). Recurses into structs.
    msgs = {};
    if isstruct(a) || isstruct(b)
        if ~(isstruct(a) && isstruct(b))
            msgs{end+1} = sprintf('%s: struct vs %s', name, class(b));  return;
        end
        fa = fieldnames(a);  fb = fieldnames(b);
        for f = setdiff(fa, fb)', msgs{end+1} = sprintf('%s.%s: missing in current', name, f{1}); end %#ok<AGROW>
        for f = setdiff(fb, fa)', msgs{end+1} = sprintf('%s.%s: new in current', name, f{1}); end %#ok<AGROW>
        for f = intersect(fa, fb)'
            msgs = [msgs, compare_values(a.(f{1}), b.(f{1}), [name '.' f{1}])]; %#ok<AGROW>
        end
        return;
    end
    if ~isequal(size(a), size(b))
        msgs{end+1} = sprintf('%s: size %s vs %s', name, mat2str(size(a)), mat2str(size(b)));  return;
    end
    if isnumeric(a) || islogical(a)
        if issparse(a) || issparse(b)
            d = a - b;                                   % sparse difference
            [~, ~, dv] = find(d);
            if isempty(dv), return; end
            scale = max(abs(nonzeros(a)));
            dmax  = max(abs(dv));
            if dmax > 1e-12 * max(1, scale)
                msgs{end+1} = sprintf('%s: %d entries differ, max |diff| %.3g', name, numel(dv), dmax);
            end
            return;
        end
        a = double(a);  b = double(b);
        same = (a == b) | (isnan(a) & isnan(b));
        if all(same(:)), return; end
        dif  = abs(a(~same) - b(~same));
        tol  = 1e-12 * max(1, max(abs(a(isfinite(a)))));
        if any(~isfinite(dif)) || max(dif) > tol
            msgs{end+1} = sprintf('%s: %d values differ, max |diff| %.3g', name, nnz(~same), max(dif));
        end
        return;
    end
    if ~isequal(a, b)
        msgs{end+1} = sprintf('%s: values differ (%s)', name, class(a));
    end
end

function ok = report(label, msgs)
    ok = isempty(msgs);
    if ok
        fprintf('[SAME] %s\n', label);
    else
        fprintf(2, '[DIFF] %s\n', label);
        fprintf(2, '       %s\n', msgs{:});
    end
end
