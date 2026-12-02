classdef testParseMinutesLinks < matlab.unittest.TestCase
    % The minutes-link parser shared by pipeline/fetch_fomc_minutes.m and
    % pipeline/check_freshness.m, on snippets in the two layouts of the Fed's pages. No network.

    % Runs once before the tests: make pipeline/ visible
    methods (TestClassSetup)
        function setup(tc)
            here = fileparts(mfilename("fullpath"));
            tc.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(here), "pipeline")));
        end
    end

    % Each test below is named for what it checks
    methods (Test)
        function readsTheCalendarPageLayout(tc)
            html = ['<p><a href="/monetarypolicy/files/fomcminutes20250129.pdf">PDF</a> | ' ...
                '<a href="/monetarypolicy/fomcminutes20250129.htm">HTML</a><br/>' ...
                '(Released February 19, 2025)</p>'];
            L = parseMinutesLinks(html);
            tc.verifyEqual(height(L), 1);
            tc.verifyEqual(L.MeetingDate, datetime(2025,1,29));
            tc.verifyEqual(L.ReleaseDate, datetime(2025,2,19));
            tc.verifyEqual(L.HTMLPath, "/monetarypolicy/fomcminutes20250129.htm");
            tc.verifyEqual(L.PDFPath, "/monetarypolicy/files/fomcminutes20250129.pdf");
        end

        function readsTheHistoricalPageLayout(tc)
            % Abbreviated month, and an HTML link not named fomcminutes<date>.htm (as June 2008)
            html = ['Minutes (Released Feb. 20, 2008): <br>' ...
                '<a href="/monetarypolicy/minutes20080130.htm">HTML</a> | ' ...
                '<a href="/monetarypolicy/files/fomcminutes20080130.pdf">PDF</a>'];
            L = parseMinutesLinks(string(html));
            tc.verifyEqual(height(L), 1);
            tc.verifyEqual(L.MeetingDate, datetime(2008,1,30));
            tc.verifyEqual(L.ReleaseDate, datetime(2008,2,20));
            tc.verifyEqual(L.HTMLPath, "/monetarypolicy/minutes20080130.htm");
        end

        function aPageWithoutReleasedMinutesGivesAnEmptyTable(tc)
            % A meeting whose minutes are not out yet has no "Released" text
            html = '<a href="/monetarypolicy/fomcpresconf20261209.htm">Press Conference</a>';
            L = parseMinutesLinks(html);
            tc.verifyEqual(height(L), 0);
            tc.verifyEqual(string(L.Properties.VariableNames), ...
                ["MeetingDate", "ReleaseDate", "HTMLPath", "PDFPath"]);
        end
    end
end
