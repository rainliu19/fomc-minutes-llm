function links = parseMinutesLinks(html)
%parseMinutesLinks Minutes links and release dates from a federalreserve.gov FOMC calendar page.
%   links = parseMinutesLinks(webread(url))
%   One row per set of minutes the page lists as released. Reads both page layouts: the current
%   calendar page (fomccalendars.htm) and the yearly historical pages (fomchistorical<year>.htm).
%     MeetingDate   last day of the meeting (from the PDF's file name)
%     ReleaseDate   day the minutes were published
%     HTMLPath      site path of the HTML minutes
%     PDFPath       site path of the PDF minutes
%
%   See also fetch_fomc_minutes, check_freshness

    arguments (Input)
        html                % the page's HTML (char or string)
    end
    arguments (Output)
        links table         % MeetingDate, ReleaseDate, HTMLPath, PDFPath
    end
    % Two page layouts, so two patterns: the calendar page and the historical pages
    html = char(html);
    month = '([A-Za-z]+\.? \d{1,2}, \d{4})';
    % Calendar page:   PDF | HTML <br> (Released February 19, 2025)
    t1 = regexp(html, ['<a href="(/monetarypolicy/files/fomcminutes\d{8}\.pdf)">PDF</a>\s*\|\s*' ...
        '<a href="(/monetarypolicy/[^"]+\.htm)">HTML</a>\s*(?:<br\s*/?>)?\s*\(Released ' month '\)'], 'tokens');
    t1 = cellfun(@(t) t([1 2 3]), t1, 'UniformOutput', false);
    % Historical pages: Minutes (Released Feb 20, 2008): <br> HTML | PDF
    % (the HTML link is not always named fomcminutes<date>.htm, e.g. June 2008)
    t2 = regexp(html, ['Released ' month '\)\s*:?\s*(?:<br\s*/?>)?\s*' ...
        '<a href="(/monetarypolicy/[^"]+\.htm)">HTML</a>\s*\|\s*' ...
        '<a href="(/monetarypolicy/files/fomcminutes\d{8}\.pdf)"'], 'tokens');
    t2 = cellfun(@(t) t([3 2 1]), t2, 'UniformOutput', false);
    % Combine both, then read the meeting date from the PDF file name and the release date from the text
    t = string(vertcat(t1{:}, t2{:}));     % [pdfPath, htmlPath, releaseText]
    if isempty(t), t = strings(0,3); end

    PDFPath  = t(:,1);
    HTMLPath = t(:,2);
    MeetingDate = datetime(regexp(PDFPath, '\d{8}', 'match', 'once'), "InputFormat", "yyyyMMdd");
    ReleaseDate = NaT(size(PDFPath));
    for k = 1:numel(PDFPath)
        ReleaseDate(k) = parseReleaseDate(t(k,3));
    end
    links = table(MeetingDate, ReleaseDate, HTMLPath, PDFPath);
end

function d = parseReleaseDate(txt)
    % Dates come as "February 19, 2025" or "Feb 20, 2008"
    txt = erase(txt, ".");
    try
        d = datetime(txt, "InputFormat", "MMMM d, yyyy", "Locale", "en_US");   % February 19, 2025
    catch
        d = datetime(txt, "InputFormat", "MMM d, yyyy", "Locale", "en_US");    % Feb 20, 2008
    end
end
