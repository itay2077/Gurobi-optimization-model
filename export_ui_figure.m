function export_ui_figure(name, outDir)
% EXPORT_UI_FIGURE  Save the plot on the selected tab of a dashboard window
% (newModelPlots.m, COMPARE_NUCLEAR.m) as PNG (300 dpi) + vector PDF.
%
%   export_ui_figure('PaperFig03_generation_mix_400km2')
%   export_ui_figure('PaperFig03_generation_mix_400km2', 'D:\paper_figures')
%
% Open the dashboard, click the tab you want, then run this command.
% If several windows are open, a list asks which one to export.
% The output folder is asked once and remembered until MATLAB is closed.

    persistent lastOut
    if nargin < 2 || isempty(outDir)
        if isempty(lastOut) || ~isfolder(lastOut)
            lastOut = uigetdir(pwd, 'Choose the OUTPUT folder for the figures');
            if isequal(lastOut, 0), lastOut = []; disp('No folder selected.'); return; end
        end
        outDir = lastOut;
    else
        lastOut = outDir;
    end

    figs = findall(groot, 'Type', 'figure');            % includes uifigure windows
    if isempty(figs), error('No figure window is open.'); end
    if numel(figs) > 1
        names = arrayfun(@(f) sprintf('%s', f.Name), figs, 'UniformOutput', false);
        names(cellfun(@isempty, names)) = {'(no name)'};
        [k, ok] = listdlg('ListString', names, 'SelectionMode', 'single', 'ListSize', [500 200], ...
                          'PromptString', 'Which window to export?');
        if ~ok, return; end
        f = figs(k);
    else
        f = figs(1);
    end

    % the selected tab (if the window has tabs), and the axes on it
    parent = f;
    tg = findall(f, 'Type', 'uitabgroup');
    if ~isempty(tg) && ~isempty(tg(1).SelectedTab), parent = tg(1).SelectedTab; end
    ax = findall(parent, 'Type', 'axes');
    if isempty(ax)
        target = parent;                                 % e.g. a heatmap chart: export the whole tab
    else
        target = ax(1);                                  % exportgraphics keeps its legend and colorbar
    end

    base = fullfile(outDir, name);
    exportgraphics(target, [base '.png'], 'Resolution', 300, 'BackgroundColor', 'white');
    exportgraphics(target, [base '.pdf'], 'ContentType', 'vector', 'BackgroundColor', 'white');
    fprintf('Saved %s (.png .pdf)\n', base);
end
