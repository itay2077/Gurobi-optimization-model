function W = load_run_config(root)
% LOAD_RUN_CONFIG  Settings and inputs exactly as the next OPT_ONE_SENS run will use them.
%   W = load_run_config(root)      % root = project folder
%   Executes the BASIC CONFIG section of OPT_ONE_SENS.m (defaults, THIS RUN block,
%   run_overrides.m if present, derived settings) and then builds the inputs and
%   the common parameters with the same functions as run_batch.m.
%
%   W: every field of cfg, plus
%     W.cfg       the cfg struct itself
%     W.xlsFile   input workbook (machine_paths.m)
%     W.D         load_inputs(xlsFile)
%     W.P_common  build_params(cfg, D)
    if nargin < 1 || isempty(root)
        root = fileparts(fileparts(mfilename('fullpath')));
    end
    cfg = config_section(root);
    MP  = machine_paths();

    W = cfg;
    W.cfg      = cfg;
    W.xlsFile  = MP.xlsFile;
    W.D        = load_inputs(MP.xlsFile);
    W.P_common = build_params(cfg, W.D);
end

function cfg = config_section(root)
% Run the BASIC CONFIG section of OPT_ONE_SENS.m from a temporary file placed in
% the project folder (so its run_overrides.m lookup sees the same folder) and
% return cfg.
    txt = strrep(fileread(fullfile(root, 'OPT_ONE_SENS.m')), char(13), '');
    a = strfind(txt, '%% ---------- BASIC CONFIG');
    b = strfind(txt, '%% ---------- RUN');
    if isempty(a) || isempty(b), error('Section markers BASIC CONFIG / RUN not found in OPT_ONE_SENS.m'); end
    tmp = fullfile(root, ['tmp_cfg_' char(randi([97 122], 1, 8)) '.m']);
    fid = fopen(tmp, 'w', 'n', 'UTF-8');
    fprintf(fid, '%s', txt(a(1):b(1)-1));
    fclose(fid);
    cleanup = onCleanup(@() delete(tmp));
    run(tmp);
end
