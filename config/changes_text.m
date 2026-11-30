function txt = changes_text(changes)
% CHANGES_TEXT  Readable text of settings changes {name, value; ...}, one "name = value;" per line.
%   txt = changes_text(changes)
    lines = cell(size(changes, 1), 1);
    for k = 1:size(changes, 1)
        lines{k} = sprintf('%s = %s;', changes{k,1}, value_text(changes{k,2}));
    end
    txt = strjoin(lines, newline);
end

function t = value_text(v)
    if ischar(v) || isstring(v)
        t = ['''' char(v) ''''];
    elseif islogical(v) && isscalar(v)
        if v, t = 'true'; else, t = 'false'; end
    elseif isnumeric(v) || islogical(v)
        t = mat2str(v, 15);
    elseif isstruct(v)
        f = fieldnames(v);
        parts = cellfun(@(n) sprintf('%s: %s', n, value_text(v.(n))), f, 'UniformOutput', false);
        t = ['struct(' strjoin(parts, ', ') ')'];
    else
        t = sprintf('<%s>', class(v));
    end
end
