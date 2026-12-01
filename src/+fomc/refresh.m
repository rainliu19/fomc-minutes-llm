function out = refresh(nvp)
%refresh Bring data/ up to date: check each source, pull what is newer, score new minutes.
%   out = fomc.refresh()                 check, then pull and score whatever is newer
%   out = fomc.refresh(CheckOnly=true)   only say what is out of date; change nothing
%   out = fomc.refresh(Score=false)      pull, but leave scoring for later
%   Runs pipeline/check_freshness.m, then only the pipeline scripts whose sources have newer
%   data (fomc.refreshSteps), then scores every meeting without a saved score of the scorer
%   model (pipeline/score_minutes.m). Needs FRED_API_KEY for anything but the minutes, and
%   Ollama running with the scorer model to score. Takes 5 to 15 minutes when there is
%   something to pull.
%
%   Run it in a MATLAB with nothing else open: not next to the web app (uv run app.py), which
%   holds its own MATLAB, on an 8 GB Mac. Restart the web app afterwards to load the new data.
%   After it runs, check the tests (buildtool) and the docs' counts: see docs/data.md,
%   "Refreshing the data".
%     stale        whether any source had newer data than data/
%     steps        the steps that were due ("minutes", "fred", "market", "export", "score")
%     ran          the steps that ran
%     newMeetings  meetings whose minutes were released but missing, "YYYY-MM-DD"
%     scored       meetings scored by this run, "YYYY-MM-DD"
%     problems     what stopped a step or needs a person; empty when all went through
%
%   See also fomc.refreshSteps

    arguments (Input)
        nvp.CheckOnly (1,1) logical = false     % true: check and report only
        nvp.Score (1,1) logical = true          % false: do not score new minutes
        nvp.MaxMeetings (1,1) double = 8        % most meetings to score in one call
    end
    arguments (Output)
        out (1,1) struct                        % what was due, what ran, what needs a person
    end

    root = fileparts(fileparts(fileparts(mfilename("fullpath"))));
    here = pwd;
    goBack = onCleanup(@() cd(here));   % back to the caller's folder on return or error
    cd(root);
    out = struct("stale", false, "steps", strings(1, 0), "ran", strings(1, 0), ...
        "newMeetings", strings(1, 0), "scored", strings(1, 0), "problems", strings(1, 0));
    scorer = fomc.config(verbose=false).scorerModel;

    % 1. Check every source
    runScript(fullfile(root, "pipeline", "check_freshness.m"));
    report = jsondecode(fileread(fullfile(root, "logs", "freshness.json")));
    out.stale = report.stale;
    out.newMeetings = meetingsIn(report.newMeetings);
    for id = string(report.failedChecks(:))'
        out.problems(end+1) = id + ": its source could not be checked (logs/freshness.json)";
    end
    [steps, why] = fomc.refreshSteps(report, getenv("FRED_API_KEY") ~= "");
    if why ~= ""
        out.problems(end+1) = why;
    end
    % Meetings scored by no earlier run are scored too, not only the new ones
    if nvp.Score && ~ismember("score", steps) && ~isempty(unscored(root, scorer))
        steps(end+1) = "score";
    end
    if ~nvp.Score
        steps(steps == "score") = [];
    end
    out.steps = steps;
    if isempty(steps)
        if isempty(out.problems)
            fprintf("Nothing to do: the data is current\n");
        else
            fprintf("Nothing pulled, and not everything could be checked or pulled:\n");
            fprintf("  %s\n", out.problems);
        end
        return
    end
    fprintf("Due: %s\n", strjoin(steps, ", "));
    if nvp.CheckOnly
        return
    end

    % 2. Pull, one script at a time (each needs the one before it)
    [pressure, swapMB] = fomc.util.memoryNow();
    if fomc.util.memoryShort(pressure, swapMB)
        error("fomc:refresh:memory", "Memory is short (pressure %d, %.0f MB swap). Close other apps, " + ...
            "especially the web app and other MATLABs, and run fomc.refresh again.", pressure, swapMB);
    end
    % Unattended: skip the optional meeting-aligned file, and pull market data again
    before = [string(getenv("FOMC_SKIP_ALIGNED")), string(getenv("FOMC_REFRESH"))];
    restore = onCleanup(@() restoreEnv(before));   % puts them back on return or error
    setenv("FOMC_SKIP_ALIGNED", "1");
    setenv("FOMC_REFRESH", "1");
    scripts = dictionary(["minutes", "fred", "market", "export"], ...
        ["fetch_fomc_minutes.m", "macroeconomic_data.m", "market_data_extra.m", "export_csvs.m"]);
    for step = steps(steps ~= "score")
        fprintf("\n== %s: %s\n", step, scripts(step));
        try
            runScript(fullfile(root, "pipeline", scripts(step)));
        catch ME
            out.problems(end+1) = step + " failed: " + ME.message;
            fprintf(2, "%s failed: %s\nStopped; the steps after it did not run.\n", step, ME.message);
            return
        end
        out.ran(end+1) = step;
    end
    forgetData()                  % fomc.data.load's cache holds the data from before the pull

    % 3. Score, once each new meeting's minutes split into the sections the agents read
    if ismember("score", steps)
        empty = emptySections(root, out.newMeetings);
        if ~isempty(empty)
            out.problems = [out.problems, empty];
            out.problems(end+1) = "Not scored: add the new heading to sectionKey in " + ...
                "pipeline/fetch_fomc_minutes.m, then run fomc.refresh again";
        elseif ~ollamaRunning()
            out.problems(end+1) = "Not scored: start Ollama (ollama serve) and run fomc.refresh again";
        else
            todo = unscored(root, scorer);
            fprintf("\n== score: %d meetings with no saved %s score\n", numel(todo), scorer);
            runScript(fullfile(root, "pipeline", "score_minutes.m"), nvp.MaxMeetings);
            out.ran(end+1) = "score";
            for m = todo
                f = fullfile(root, "data", "scores", scorer, m + ".json");
                if ~isfile(f), continue, end
                out.scored(end+1) = m;
                s = jsondecode(fileread(f));
                if ~s.ok
                    out.problems(end+1) = m + ": its score failed the skill's checks (" + f + ")";
                end
            end
            left = unscored(root, scorer);
            if ~isempty(left)
                out.problems(end+1) = numel(left) + " meetings still have no score " + ...
                    "(memory or MaxMeetings stopped it): run fomc.refresh again";
            end
            system("ollama stop " + scorer + " >/dev/null 2>&1");   % free its memory
        end
    end
    forgetData()                  % so this MATLAB's next fomc.data.load reads the new files

    fprintf("\nRan: %s\n", strjoin(out.ran, ", "));
    for p = out.problems
        fprintf(2, "  %s\n", p);
    end
    fprintf("Next: run buildtool, update the docs' counts (docs/data.md, ""Refreshing the data""), restart the web app.\n");
end

%% ---- Local helpers ----
function runScript(file, maxMeetings) %#ok<INUSD> maxMeetings is read by score_minutes.m
    % Each script in a workspace of its own: some start with clear
    run(file);
end

function m = meetingsIn(list)
    % The report's newMeetings: a list of {meeting, released}, empty, a struct array or a cell
    m = strings(1, 0);
    if isempty(list), return, end
    if iscell(list), list = [list{:}]; end
    m = string({list.meeting});
end

function m = unscored(root, scorer)
    % Meetings in the minutes table with no saved score of the scorer model
    T = readtable(fullfile(root, "data", "minutes", "fomc_minutes.csv"), TextType="string");
    m = string(T.MeetingDate, "yyyy-MM-dd")';
    m = m(~isfile(fullfile(root, "data", "scores", scorer, m + ".json")));
end

function problems = emptySections(root, meetings)
    % A heading the scraper does not know leaves the section the agents read empty
    problems = strings(1, 0);
    if isempty(meetings), return, end
    T = readtable(fullfile(root, "data", "minutes", "fomc_minutes.csv"), TextType="string");
    T.MeetingDate = string(T.MeetingDate, "yyyy-MM-dd");
    for m = meetings
        row = T(T.MeetingDate == m, :);
        for col = ["ParticipantsViews", "PolicyAction", "StaffOutlook", "FinancialMarkets"]
            if isempty(row) || ismissing(row.(col)) || strlength(row.(col)) == 0
                problems(end+1) = m + ": " + col + " is empty"; %#ok<AGROW>
            end
        end
    end
end

function forgetData()
    % fomc.data.load keeps the data in a persistent variable. clear("fomc.data.load") leaves it;
    % clearing the file by its full path resets it.
    clear(which("fomc.data.load"));
end

function tf = ollamaRunning()
    tf = system("pgrep -x ollama >/dev/null 2>&1") == 0;
end

function restoreEnv(before)
    setenv("FOMC_SKIP_ALIGNED", before(1));
    setenv("FOMC_REFRESH", before(2));
end
