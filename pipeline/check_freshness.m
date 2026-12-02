%% check_freshness.m
% Asks each source the pipeline pulls from what its newest data is, compares that with the
% dataset in data/, and says what is out of date. Changes nothing in data/. fomc.refresh runs it
% first and pulls what it finds; on its own, run it from the repository root, in MATLAB or unattended:
%   matlab -batch "run('pipeline/check_freshness.m')"
% About a minute (FRED requests are paced as in macroeconomic_data.m). Writes the report to
% logs/freshness.json (logs/ is not in git) and prints a summary.
%
% Sources, read the way the pull scripts read them:
%   minutes   federalreserve.gov calendar and historical pages (parseMinutesLinks, as
%             fetch_fomc_minutes.m): released minutes not in data/minutes/fomc_minutes.csv
%   FRED      the latest observation of each series in the catalog saved in fred_current.mat,
%             up to today (CBO projections run years ahead). Skipped without FRED_API_KEY.
%   Treasury  latest Debt to the Penny day and Average Interest Rates month (FiscalData)
%   Yahoo     latest completed daily ^GSPC bar
%   Shiller   not checked here (no API; the file is only found by downloading it). It is
%             pulled again with the other market data.
% Local dates come from data/series_dictionary.csv (last_date of each series).
%
% report.stale is true when any source has newer data than the dataset; report.newMeetings
% lists the minutes to fetch (and later score).

if endsWith(pwd, "pipeline"), cd(".."); end
addpath("pipeline");                     % parseMinutesLinks.m

dataDir = "data";
today = dateshift(datetime("now"), "start", "day");
opts = weboptions("Timeout", 60, "UserAgent", "Mozilla/5.0", "ContentType", "text");
dict = readtable(fullfile(dataDir, "series_dictionary.csv"), TextType="string");
localLast = @(id) toDate(dict.last_date(dict.series_id == id));
fmt = @(d) string(d, "yyyy-MM-dd");

%% 1. Minutes
minutes = readtable(fullfile(dataDir, "minutes", "fomc_minutes.csv"), TextType="string");
have = toDate(minutes.MeetingDate);
baseURL = "https://www.federalreserve.gov";
links = parseMinutesLinks(webread(baseURL + "/monetarypolicy/fomccalendars.htm", opts));
% The calendar page covers the last five years; earlier years have their own pages. Only
% years at or after the newest local meeting matter for finding new minutes.
for y = year(max(have)):year(today) - 1
    try
        links = [links; parseMinutesLinks(webread(baseURL + "/monetarypolicy/fomchistorical" + y + ".htm", opts))]; %#ok<AGROW>
    catch
        % Recent years have no historical page yet
    end
    pause(1);
end
links = links(links.MeetingDate >= datetime(2008,1,1), :);
[~, keep] = unique(links.MeetingDate);
links = links(keep, :);
isNew = ~ismember(links.MeetingDate, have) & links.ReleaseDate <= today;
newMeetings = links(isNew, :);
report.minutes = struct( ...
    "localLatestMeeting", fmt(max(have)), ...
    "localLatestRelease", fmt(max(toDate(minutes.ReleaseDate))), ...
    "remoteLatestMeeting", fmt(max(links.MeetingDate)), ...
    "localCount", numel(have), ...
    "stale", any(isNew));
report.newMeetings = arrayfun(@(k) struct("meeting", fmt(newMeetings.MeetingDate(k)), ...
    "released", fmt(newMeetings.ReleaseDate(k))), 1:height(newMeetings), UniformOutput=false);
% (a cell, so the JSON is a list even with one meeting)
fprintf("Minutes: local %s (%d meetings), Fed site %s, new: %d\n", fmt(max(have)), ...
    numel(have), fmt(max(links.MeetingDate)), height(newMeetings));

%% 2. Series: FRED, Treasury, Yahoo
rows = struct("series", {}, "source", {}, "local", {}, "remote", {}, "stale", {}, "note", {});

% FRED: one request per series in the saved catalog, paced like macroeconomic_data.m
apiKey = getenv("FRED_API_KEY");
S = load(fullfile(dataDir, "fred_current.mat"), "catalog");
fredIds = string(S.catalog(:,1));
fredIds = fredIds(ismember(fredIds, dict.series_id));   % the series the dataset exports
if isempty(apiKey)
    fprintf("FRED: skipped, FRED_API_KEY is not set\n");
    report.fredChecked = false;
else
    report.fredChecked = true;
    url = "https://api.stlouisfed.org/fred/series/observations";
    fredOpts = weboptions("Timeout", 60);
    for id = fredIds'
        note = "";
        try
            r = webread(url, "series_id", id, "api_key", apiKey, "file_type", "json", ...
                "sort_order", "desc", "limit", 10, "observation_end", fmt(today), fredOpts);
            o = r.observations;
            ok = string({o.value}) ~= ".";            % "." is FRED's missing value
            remote = max(datetime(string({o(ok).date}), "InputFormat", "yyyy-MM-dd"));
            if isempty(remote), remote = NaT; end
        catch ME
            remote = NaT;
            note = strrep(ME.message, apiKey, "<key hidden>");
        end
        rows(end+1) = seriesRow(id, "FRED", localLast(id), remote, note); %#ok<SAGROW>
        pause(0.6);
    end
end

% Treasury FiscalData: newest record of each dataset
fiscal = "https://api.fiscaldata.treasury.gov/services/api/fiscal_service/v2/accounting/od/";
try
    r = webread(fiscal + "debt_to_penny", "fields", "record_date", "sort", "-record_date", ...
        "page[size]", "1", weboptions("Timeout", 60));
    remote = datetime(r.data(1).record_date, "InputFormat", "yyyy-MM-dd"); note = "";
catch ME
    remote = NaT; note = ME.message;
end
rows(end+1) = seriesRow("TREASURY_DEBT_TOTAL", "Treasury", localLast("TREASURY_DEBT_TOTAL"), remote, note);
try
    r = webread(fiscal + "avg_interest_rates", "fields", "record_date", ...
        "filter", "security_desc:eq:Total Marketable", "sort", "-record_date", ...
        "page[size]", "1", weboptions("Timeout", 60));
    % Dated the first of the month in the dataset, the last day by FiscalData
    remote = dateshift(datetime(r.data(1).record_date, "InputFormat", "yyyy-MM-dd"), "start", "month"); note = "";
catch ME
    remote = NaT; note = ME.message;
end
rows(end+1) = seriesRow("TREASURY_AVG_RATE", "Treasury", localLast("TREASURY_AVG_RATE"), remote, note);

% Yahoo ^GSPC: the newest completed daily bar (market_data_extra.m drops today's bar)
try
    r = webread("https://query1.finance.yahoo.com/v8/finance/chart/%5EGSPC", ...
        "range", "10d", "interval", "1d", weboptions("Timeout", 60, "UserAgent", "Mozilla/5.0"));
    res = r.chart.result;
    if iscell(res), res = res{1}; end
    d = datetime(res.timestamp(:), "ConvertFrom", "posixtime", "TimeZone", "UTC");
    d.TimeZone = "America/New_York";
    d.TimeZone = "";
    d = dateshift(d, "start", "day");
    remote = max(d(d < today)); note = "";
catch ME
    remote = NaT; note = ME.message;
end
rows(end+1) = seriesRow("GSPC", "Yahoo Finance", localLast("GSPC"), remote, note);

report.series = rows;
staleSeries = rows([rows.stale]);
failed = rows(arrayfun(@(x) x.note ~= "", rows));
report.staleSeriesCount = numel(staleSeries);
report.failedChecks = {failed.series};     % a cell, so the JSON is a list even with one
report.stale = report.minutes.stale || ~isempty(staleSeries);
report.checkedAt = string(datetime("now"), "yyyy-MM-dd HH:mm");

%% 3. Report
fprintf("Series: %d checked, %d with newer data, %d checks failed\n", numel(rows), numel(staleSeries), numel(failed));
for x = staleSeries
    fprintf("  STALE  %-20s %-14s local %s  remote %s\n", x.series, x.source, x.local, x.remote);
end
for x = failed
    fprintf("  FAILED %-20s %s\n", x.series, x.note);
end
if ~isfolder("logs"), mkdir("logs"); end
fid = fopen(fullfile("logs", "freshness.json"), "w");
fwrite(fid, jsonencode(report, PrettyPrint=true), "char");
fclose(fid);
fprintf("Dataset %s. Report: logs/freshness.json\n", ternary(report.stale, "OUT OF DATE", "up to date"));

%% ---- Local helpers ----
function row = seriesRow(id, source, localDate, remoteDate, note)
    % One line of the report; a failed check (no remote date) is not counted as stale
    if isempty(localDate), localDate = NaT; end
    row = struct("series", id, "source", source, ...
        "local", string(localDate, "yyyy-MM-dd"), "remote", string(remoteDate, "yyyy-MM-dd"), ...
        "stale", ~isnat(remoteDate) && (isnat(localDate) || remoteDate > localDate), "note", string(note));
end

function d = toDate(x)
    % readtable reads yyyy-MM-dd columns as datetime; accept text too, in case it does not
    if ~isdatetime(x)
        d = datetime(x, "InputFormat", "yyyy-MM-dd");
    else
        d = dateshift(x, "start", "day");
    end
end

function out = ternary(cond, a, b)
    if cond, out = a; else, out = b; end
end
