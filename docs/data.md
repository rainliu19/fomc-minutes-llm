# Data and pipeline

How the data is collected, what each file holds, and the caveats that matter for point-in-time use. The scripts are in `pipeline/`; run them from the repository root.

## Requirements and setup

- MATLAB R2019b or later, no extra toolboxes (`webread`, `readcell`). `pipeline/fetch_fomc_minutes.m` needs R2022a or later; it uses the Text Analytics Toolbox if installed, else plain MATLAB.
- A free [FRED API key](https://fred.stlouisfed.org/docs/api/api_key.html), set with `setenv("FRED_API_KEY", "your_key_here")`. That lasts for the MATLAB session; to set it at every launch, put the line in a `startup.m` outside the repo so the key stays out of version control.
- An internet connection.
- `data/fomc_meeting_dates.csv`, written by `pipeline/fetch_fomc_minutes.m`: `Date` (last day of each meeting, `yyyy-mm-dd`) and `ReleaseDate` (when the minutes were published), one row per scheduled meeting since 2008. Unscheduled meetings and conference calls are not included. Only step 5 of `pipeline/macroeconomic_data.m` needs it.

## Running the pipeline

Each script is split into sections: run one at a time (Ctrl+Enter), in this order. Keep MATLAB's current folder at the repository root; the scripts read and write `data/` relative to it.

| Step | Script / section | What it does | Writes (in `data/`) |
|------|------------------|--------------|---------------------|
| 1 | `pipeline/macroeconomic_data.m`, section 1 | Defines the series catalog (49 FRED series, flagged revised or not) | none |
| 2 | section 2 | Pulls current-vintage values for every FRED series | `fred_current.mat` |
| 3 | section 3 | Pulls the full vintage history (ALFRED) for the 17 revised series | `fred_vintages.mat` |
| 4 | section 4 | Pulls total public debt and the average interest rate on marketable Treasury debt from the Treasury FiscalData API (no key) | `debt_to_the_penny.csv`, `avg_interest_rates.csv` |
| 5 | `pipeline/market_data_extra.m` | Pulls S&P 500 daily closes and Shiller monthly data | `gspc_daily.csv`, `shiller_monthly.csv` |
| 6 | `pipeline/export_csvs.m` | Combines everything into the output CSVs | see Output files |
| 7 (optional) | `pipeline/macroeconomic_data.m`, section 5 | Builds the meeting-aligned dataset | `fomc_aligned_macro.csv`, `fomc_aligned_macro.mat` |

### Refreshing the data

In MATLAB, from the repository root, `setup` and then:

```matlab
fomc.refresh(CheckOnly=true)   % what is out of date; changes nothing
fomc.refresh()                 % pull what is newer and score new minutes
```

`fomc.refresh` runs `pipeline/check_freshness.m`, which asks each source for its newest data (the Fed's calendar pages for released minutes, FRED, Treasury FiscalData, Yahoo; not Shiller, which has no API) and writes `logs/freshness.json`. It then runs only the steps whose sources have newer data (`fomc.refreshSteps`): the minutes, the FRED and Treasury pull (sections 1 to 4), the market pull and the export, then `pipeline/score_minutes.m` for every meeting with no saved score of the scorer model. It needs `FRED_API_KEY` for anything but the minutes, and Ollama running with the scorer model (`fomc-qwen3`) to score; without them it does what it can and says what it left. It takes 5 to 15 minutes when there is something to pull. On an 8 GB Mac, run it with the web app and every other MATLAB closed, and restart the web app afterwards: it caches the data.

It returns what was due, what ran and anything that needs a person:

- **An empty section in new minutes.** It checks that each new meeting's Participants' Views, Policy Action, Staff Economic Outlook and Financial Markets sections are not empty before scoring. The Fed renames headings now and then (from October 2026, "Policymakers' Discussion of Current Conditions, the Economic Outlook, and Monetary Policy Considerations"), and `sectionKey` in `fetch_fomc_minutes.m` sends a heading it does not know to Special Topics. Add the new heading there and run `fomc.refresh()` again.
- **A failed check or pull.** A source that could not be checked is not "up to date"; a pull that fails stops the steps after it. The manual fallbacks are in the notes below.
- **Scores left.** Scoring stops when memory is short or after `MaxMeetings` meetings (8); run it again to continue.

Some changes to old rows are expected: FRED serves only a rolling window of `SP500` (10 years) and `BAMLH0A0HYM2` (3 years), so their oldest days drop off; `NFCI` is re-estimated over its whole history every week; recent monthly and quarterly values are revised (new vintages in `fred_vintages_long.csv`). An older minutes file that changes is worth a look: the Fed sometimes corrects minutes, but a scraper change shows as many files changing the same way.

After a refresh:

1. Run `buildtool`. New minutes move `fomc.latestAnchor()` and the meeting count. Fix a failing test so it checks the same fact as before: update a count of the dataset's size, keep a test of a figure the docs report for a fixed period on that period (e.g. `theBacktestMatchesWhatTheDocsReport`, through the 2026-09-16 decision), and never loosen an assertion. A failure on the new meeting's content (decision, vote, section) is a finding about the parser.
2. Update the docs' statements of the current data: the meeting count and "January 2008 to <month year>" (here, `README.md`, `docs/agent_interface.md`, `docs/how_the_tools_work.md`, `docs/performance.md`), and the Output files table below. With new minutes, recount the figures measured over all meetings (the rate-path score rows, the meetings with no lean, the meetings with no forecast comparison). Leave results measured on a fixed period and dated records as they are.
3. Restart the web app. An installed copy of the desktop app (`FomcAnalyst.mlappinstall`) holds the data it was packaged with: repackage it from `FomcAnalyst.prj` and reinstall.
4. The evaluations (`evals/`) need no re-run: every question is pinned to an as-of date, so new data does not change its answer.

For unattended runs of single scripts (`matlab -batch`), `setenv("FOMC_SKIP_ALIGNED","1")` skips step 7 and `setenv("FOMC_REFRESH","1")` makes step 5 pull again; `fomc.refresh` sets both.

`export_csvs.m` needs the outputs of steps 2 to 5 and stops with an error if any are missing. Step 7 is not needed for the export.

**Notes on the pulls**

- **FRED** requests are paced (0.6 s apart) to stay under the rate limit. Failures are reported as warnings with the API key masked.
- **S&P 500** comes from Yahoo's unofficial chart API. If it fails, save the `^GSPC` history from finance.yahoo.com as `data/raw/GSPC_yahoo_manual.csv` (columns `Date` and `Close`).
- **Shiller** has no API: the script finds the current `ie_data.xls` link on [shillerdata.com](https://shillerdata.com/) and downloads it to `data/raw/`. If that fails, save it by hand as `data/raw/ie_data.xls`; if MATLAB cannot read `.xls`, convert it to `data/raw/ie_data.xlsx`.
- **Frozen files.** `market_data_extra.m` reuses `gspc_daily.csv` and `shiller_monthly.csv` if they exist; set `refresh = true` at the top (or `FOMC_REFRESH`, above) to pull again.
- **Treasury.** If the API fails, check the field names against the [FiscalData docs](https://fiscaldata.treasury.gov/api-documentation/). The same API has auction and issuance data (`auctions_query`) that could be added with the same paging pattern.

## Output files

| File | Description | Shape |
|------|-------------|-------|
| `macro_market_wide.csv` | One row per date, one column per series; blank where a series has no value | 13,483 rows x 57 columns |
| `fred_vintages_long.csv` | Revision history of the revised FRED series: `date, series_id, value, rtStart, rtEnd` | 47,493 rows x 5 columns |
| `series_dictionary.csv` | One row per series: label, source, frequency, first and last date, observation count, units, notes | 56 rows x 13 columns |
| `raw_series_long.csv` | Every series stacked: `date, series_id, value, source, frequency`. Generated by `export_csvs.m` (7.5 MB) | 198,264 rows x 5 columns |
| `fomc_aligned_macro.csv` | One row per FOMC meeting with the latest known value of each series (optional) | |

`series_dictionary.csv` columns: `series_id`, `label`, `source`, `frequency`, `first_date`, `last_date`, `n_obs`, `revised`, `units`, `fred_title`, `seasonal_adjustment`, `pull_date`, `notes`. Units, FRED title and seasonal adjustment are filled in only when `FRED_API_KEY` is set.

**Meeting-aligned dataset.** For each meeting in `fomc_meeting_dates.csv`, the information set is everything known the day before:

- *Revised series* (17): the vintage current that day, from the real-time window (`rtStart`, `rtEnd`). A `<series>_lagDays` column gives the age of the latest reading in days.
- *Unrevised series*: the last observation on or before that day.

## Series

56 series: 49 from FRED and 7 from other sources (see `series_dictionary.csv` for labels, units and coverage).

| Category | Series IDs |
|----------|------------|
| Inflation | `PCEPILFE`, `PCEPI`, `CPILFESL`, `CPIAUCSL` |
| Inflation expectations | `MICH`, `T5YIE`, `T10YIE`, `T5YIFR` |
| Output and spending | `GDPC1`, `A191RL1Q225SBEA`, `PCEC96`, `RSAFS` |
| Labor market | `UNRATE`, `PAYEMS`, `JTSJOL`, `ICSA`, `CES0500000003`, `ECIWAG` |
| Sentiment and regional surveys | `UMCSENT`, `GACDFSA066MSFRBPHI`, `GACDISA066MSFRBNY` |
| Policy rate and balance sheet | `FEDFUNDS`, `DFF`, `DFEDTAR`, `DFEDTARU`, `DFEDTARL`, `WALCL` |
| Yields and curve | `DGS1MO`, `DGS3MO`, `DGS6MO`, `DGS2`, `DGS10`, `T10Y2Y`, `T10Y3M`, `DFII10`, `THREEFYTP10` |
| Credit and financial conditions | `BAMLH0A0HYM2`, `BAA10Y`, `NFCI`, `VIXCLS`, `MORTGAGE30US` |
| Taylor-rule inputs (CBO) | `GDPPOT`, `NROU` |
| Debt | `GFDEBTN`, `GFDEGDQ188S`, `TREASURY_DEBT_TOTAL`, `TREASURY_AVG_RATE` (the average rate the Treasury pays on its marketable debt, monthly from 2001, known 10 days after the month ends) |
| Markets and other | `SP500`, `GSPC`, `DTWEXBGS`, `DCOILWTICO`, `USREC` |
| Shiller | `SHILLER_PRICE`, `SHILLER_DIVIDEND`, `SHILLER_EARNINGS`, `SHILLER_CAPE` |

Sources: **FRED**, **Yahoo Finance** (`^GSPC`), **Shiller** (shillerdata.com) and **US Treasury FiscalData** (Debt to the Penny, Average Interest Rates on U.S. Treasury Securities). Shiller's CPI and GS10 are left out of the export: FRED has both, and Shiller carries them forward past the latest release.

## Design notes

- **No forward filling.** Missing values are dropped from the long file and blank in the wide file, so no value appears before it was dated.
- **Future-dated rows are removed**, such as CBO projections to 2036 for `GDPPOT` and `NROU`. The full projection history stays in the vintage file.
- **Revisions are kept.** `fred_vintages_long.csv` stores each value with the window in which it was current (vintages from 1990-01-01).
- **Frequency is inferred** from the median gap between observations.
- **Validation.** `export_csvs.m` checks for duplicate `(date, series_id)` rows and series with no data, then prints a summary of every series.

## Caveats

Also recorded in the `notes` column of `series_dictionary.csv`.

- **Publication lags.** `FEDFUNDS`, `UMCSENT`, `MICH`, `GACDFSA066MSFRBPHI`, `GACDISA066MSFRBNY` and `ICSA` are dated at the start of the period but published later: lag them before aligning to meetings (the agent uses `series_availability.csv`).
- **Shiller.** `SHILLER_PRICE` and `SHILLER_CAPE` use monthly average prices, so a month is not known until it ends and the latest row is partial. After the last month with earnings, Shiller estimates earnings and CPI. `SHILLER_DIVIDEND` and `SHILLER_EARNINGS` are published months late, so the latest rows are missing.
- **`GSPC`** is a price index without dividends; the last bar excludes the current day.
- **`SP500`** (FRED) covers only about 10 years: use `GSPC` for the long history.
- **`BAMLH0A0HYM2`** (FRED) is truncated to about 3 years: use `BAA10Y` as the credit spread.
- **`THREEFYTP10`** is a Kim-Wright model estimate that can be revised, and it runs about a week behind.
- **`GDPPOT`, `NROU`** are CBO estimates.
- **`DFEDTAR`** is the single fed funds target and ends in December 2008; `DFEDTARU` and `DFEDTARL` cover the range afterwards.
- **Unofficial sources.** Yahoo's API is unofficial and the Shiller download reads the shillerdata.com page, so either can break; the manual fallbacks above cover both.

## FOMC minutes

`pipeline/fetch_fomc_minutes.m` downloads the minutes of every scheduled meeting from 2008 on from [federalreserve.gov](https://www.federalreserve.gov/monetarypolicy/fomccalendars.htm): the calendar page for recent years, the yearly historical pages for earlier ones. It currently covers 151 meetings, January 2008 to October 2026. Run it from the repository root (3 to 5 minutes, one request per second); re-running picks up newly released minutes.

It reads each meeting's date, release date and HTML and PDF links from the calendar pages; extracts the text from the HTML (Text Analytics Toolbox `htmlTree`/`extractHTMLText`, or a plain-MATLAB fallback), removing navigation, footer and footnote numbers and decoding older Windows-1252 pages; splits each document into its standard sections by heading; and writes the files below. The PDFs are an archive only; the text comes from the HTML.

| File | Contents |
|------|----------|
| `data/minutes/fomc_minutes.mat` | Table `fomcMinutes`, one row per meeting, all columns below |
| `data/minutes/fomc_minutes.csv` | Same without `Text` (dates as `yyyy-mm-dd`, text fields quoted) |
| `data/minutes/txt/fomcminutes<MeetingDate>.txt` | Full cleaned minutes for one meeting (identical to `Text`) |
| `data/minutes/pdf/` | Official PDFs; ignored by git, re-downloaded if missing |
| `data/fomc_meeting_dates.csv` | `Date` and `ReleaseDate` for each meeting |

| Column | Contents |
|--------|----------|
| `MeetingDate` | Last day of the meeting; files are named by it |
| `ReleaseDate` | When the minutes were published, usually 3 weeks later |
| `URL` | Source page on federalreserve.gov |
| `Text` | Full minutes with headings, attendance and footnotes (`.mat` only) |
| `Body` | The seven substantive sections below, joined; use this for text analysis |
| `FinancialMarkets` | Developments in Financial Markets and Open Market Operations |
| `StaffEconomy` | Staff Review of the Economic Situation |
| `StaffFinancial` | Staff Review of the Financial Situation |
| `StaffOutlook` | Staff Economic Outlook |
| `ParticipantsViews` | Participants' Views on Current Conditions and the Economic Outlook |
| `PolicyAction` | Committee Policy Action(s): the decision, statement and vote |
| `SpecialTopics` | One-off discussions (balance sheet, framework review, repo facility, ...); empty at many meetings |
| `Administrative` | Organizational matters, officer elections, rule changes, notation votes |
| `Attendance` | Meeting header, attendance list and signature |
| `Footnotes` | Footnote text |

**Line up the minutes with market data on `ReleaseDate`, not `MeetingDate`.** The minutes are public only from 2:00 p.m. ET on the release date; using the meeting date gives the text a three-week head start it never had (look-ahead bias).

Older minutes:

- **2008** has no section headings, so sections are split on each one's standard opening sentence (e.g. "The information reviewed at the March meeting...").
- **2008 to mid-2009:** the staff's economic and financial reviews were one section. The combined text is in `StaffEconomy`; `StaffFinancial` is empty for 10 meetings.
- **2008:** text before the first section (attendance, and in January the organizational matters) is in `Attendance`, as are the footnotes of four meetings (January, April and June 2008, August 2010). None of it is in `Body`.

Loading:

```matlab
load("data/minutes/fomc_minutes.mat")            % table fomcMinutes
docs = tokenizedDocument(fomcMinutes.Body);       % Text Analytics Toolbox
```

```python
import pandas as pd

minutes = pd.read_csv("data/minutes/fomc_minutes.csv",
                      parse_dates=["MeetingDate", "ReleaseDate"], keep_default_na=False)
wide = pd.read_csv("data/macro_market_wide.csv", parse_dates=["date"])
dgs10 = wide[["date", "DGS10"]].dropna()          # 10-year yield, daily
```

## Licensing

Data belongs to its providers. Review the terms of use for [FRED](https://fred.stlouisfed.org/docs/api/terms_of_use.html), [Yahoo Finance](https://policies.yahoo.com/), [Shiller](https://shillerdata.com/) and [US Treasury FiscalData](https://fiscaldata.treasury.gov/) before redistributing.
