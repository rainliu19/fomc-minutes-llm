function [steps, why] = refreshSteps(report, hasKey)
%refreshSteps Which pipeline steps a data refresh needs, from a freshness report.
%   [steps, why] = fomc.refreshSteps(report, hasKey)
%   report is what pipeline/check_freshness.m writes to logs/freshness.json, decoded. Steps, in
%   the order they must run:
%     "minutes"  pipeline/fetch_fomc_minutes.m      when released minutes are missing
%     "fred"     pipeline/macroeconomic_data.m      when a FRED or Treasury series is newer
%     "market"   pipeline/market_data_extra.m       when GSPC is newer, or after "fred"
%     "export"   pipeline/export_csvs.m             after "fred" or "market"
%     "score"    pipeline/score_minutes.m           after "minutes"
%   Without the FRED key only the minutes can be refreshed: macroeconomic_data.m needs it, and
%   export_csvs.m run without it blanks the units and titles in series_dictionary.csv. why says
%   what was left out and why ("" when nothing was).
%
%   See also fomc.refresh

    arguments (Input)
        report (1,1) struct     % the freshness report (minutes.stale, series(:).source/.series/.stale)
        hasKey (1,1) logical    % whether FRED_API_KEY is set
    end
    arguments (Output)
        steps (1,:) string      % the steps to run, in order; empty when the data is current
        why (1,1) string        % what was left out and why
    end

    steps = strings(1, 0);
    why = "";
    series = report.series;
    if iscell(series), series = [series{:}]; end   % jsondecode gives a cell when fields differ
    if isempty(series)
        stale = struct("series", {}, "source", {});
    else
        stale = series([series.stale]);
    end
    sources = string({stale.source});
    ids = string({stale.series});

    if report.minutes.stale
        steps(end+1) = "minutes";
    end
    needFred = any(ismember(sources, ["FRED", "Treasury"]));
    needMarket = any(ids == "GSPC");
    if hasKey
        if needFred, steps(end+1) = "fred"; end
        if needFred || needMarket, steps(end+1) = "market"; end
        if needFred || needMarket, steps(end+1) = "export"; end
    elseif needFred || needMarket
        why = sprintf("%d series have newer data but FRED_API_KEY is not set, so only the minutes can be refreshed", numel(stale));
    end
    if report.minutes.stale
        steps(end+1) = "score";
    end
end
