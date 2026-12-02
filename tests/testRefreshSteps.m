classdef testRefreshSteps < matlab.unittest.TestCase
    % Which pipeline steps fomc.refresh runs for a freshness report (fomc.refreshSteps). No
    % network: the reports are built here in the shape logs/freshness.json decodes to.

    % Runs once before the tests: make src/ visible
    methods (TestClassSetup)
        function setup(tc)
            here = fileparts(mfilename("fullpath"));
            tc.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(here), "src")));
        end
    end

    % Each test below is named for what it checks
    methods (Test)
        function nothingNewerMeansNothingToRun(tc)
            [steps, why] = fomc.refreshSteps(report(false), true);
            tc.verifyEmpty(steps);
            tc.verifyEqual(why, "");
        end

        function newMinutesAreFetchedThenScored(tc)
            steps = fomc.refreshSteps(report(true), true);
            tc.verifyEqual(steps, ["minutes", "score"]);
        end

        function aNewerFredSeriesPullsEverySeriesSourceAndExports(tc)
            % The market pull follows the FRED pull so the export combines one moment
            steps = fomc.refreshSteps(report(false, "DGS10", "FRED"), true);
            tc.verifyEqual(steps, ["fred", "market", "export"]);
            steps = fomc.refreshSteps(report(false, "TREASURY_DEBT_TOTAL", "Treasury"), true);
            tc.verifyEqual(steps, ["fred", "market", "export"]);
        end

        function aNewerSp500AloneSkipsFred(tc)
            steps = fomc.refreshSteps(report(false, "GSPC", "Yahoo Finance"), true);
            tc.verifyEqual(steps, ["market", "export"]);
        end

        function everythingNewerRunsAllStepsInOrder(tc)
            steps = fomc.refreshSteps(report(true, ["DGS10", "GSPC"], ["FRED", "Yahoo Finance"]), true);
            tc.verifyEqual(steps, ["minutes", "fred", "market", "export", "score"]);
        end

        function withoutTheKeyOnlyTheMinutesAreRefreshed(tc)
            [steps, why] = fomc.refreshSteps(report(true, "DGS10", "FRED"), false);
            tc.verifyEqual(steps, ["minutes", "score"]);
            tc.verifySubstring(why, "FRED_API_KEY");
            [steps, why] = fomc.refreshSteps(report(false, "GSPC", "Yahoo Finance"), false);
            tc.verifyEmpty(steps);
            tc.verifySubstring(why, "1 series");
        end

        function aFailedCheckIsNotTreatedAsNewer(tc)
            % check_freshness.m marks a series it could not check stale=false, with a note
            r = report(false, "DGS10", "FRED");
            r.series(1).stale = false;
            r.series(1).note = "timeout";
            tc.verifyEmpty(fomc.refreshSteps(r, true));
        end

        function readsTheReportAsJsondecodeGivesIt(tc)
            % From the JSON check_freshness.m writes, not a hand-built struct
            r = report(true, "GSPC", "Yahoo Finance");
            r = jsondecode(jsonencode(r));
            tc.verifyEqual(fomc.refreshSteps(r, true), ["minutes", "market", "export", "score"]);
        end
    end
end

function r = report(minutesStale, ids, sources)
    % A freshness report: one stale series per id, plus one current FRED series
    arguments
        minutesStale (1,1) logical
        ids (1,:) string = strings(1, 0)
        sources (1,:) string = strings(1, 0)
    end
    r.minutes = struct("stale", minutesStale);
    r.series = struct("series", "UNRATE", "source", "FRED", "local", "2026-10-01", ...
        "remote", "2026-10-01", "stale", false, "note", "");
    for k = 1:numel(ids)
        r.series(end+1) = struct("series", ids(k), "source", sources(k), "local", "2026-11-20", ...
            "remote", "2026-11-30", "stale", true, "note", "");
    end
    % The stale series first, as a pull would see them
    r.series = r.series([2:end, 1]);
end
