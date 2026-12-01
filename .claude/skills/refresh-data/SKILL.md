---
name: refresh-data
description: Check whether the FOMC dataset in data/ is current (new FOMC minutes, FRED, Treasury and market data) using the project's own pipeline scripts, and if it is not, pull the new data, score new minutes, update tests and docs, and confirm the web app and its multi-agent team (organizer, minutes, market, scorer, consumer agents) serve it. Use when asked to refresh, update or check the data, look for new minutes, or "bring the app up to date".
---

# Refresh the FOMC dataset

Three phases: **check** what the sources have against what `data/` has, **stop** if nothing is
newer, otherwise **update** the data and everything that depends on it, then verify the web app.

The app's agent team (`fomc.agents.run`: organizer, then the `minutes` and `market` agents, the
`scorer`, the `consumer` agent, the writer and the critic; see `docs/agents.md`) needs no code
change for new data: every agent reads `data/` through `fomc.data.load` and the saved scores in
`data/scores/<model>/`, and sees only what was public on the session's anchor date. What it does
need is the new minutes, their saved score (the `scorer` agent and `fomc.data.minutesDirection`
read it), current series (the `market` agent) and a restarted app.
Work from the repository root. Report each phase's outcome to the user in a line as you go.

The machine has 8 GB of memory. Run **one MATLAB process at a time**, never MATLAB next to the
web app, and never a pull while scores are being computed. Subagents are used only for work that
needs no MATLAB (review, docs); the MATLAB steps stay with you, in order.

## 0. Preflight

1. `git fetch origin` and `git status -sb`. Work from an up-to-date `main`: if the current branch
   is behind `origin/main` or is an old feature branch, say so and, with the user's OK, switch to
   `main` and `git pull --ff-only`. If `data/`, `tests/`, `README.md` or `docs/` have uncommitted
   changes, stop and ask: the refresh rewrites them. Then create a branch, `data/refresh-<today>`.
2. MATLAB: `MATLAB=$(ls -d /Applications/MATLAB_R20*.app | tail -1)/bin/matlab`. Run scripts with
   `"$MATLAB" -batch "run('pipeline/<script>.m')"` from the repo root.
3. The web app must not be running (it holds a MATLAB engine): check `lsof -i :8787`; if the
   `fomc-chat` preview is running, stop it with `preview_stop`. Don't kill a server you didn't
   start without asking.
4. `FRED_API_KEY`: test with `[ -n "$FRED_API_KEY" ]` (never print it, never ask the user to paste
   it in chat). This session's shell is a snapshot from when the session started, so a key the
   user added to `~/.zshrc` since then is missing here. Check a fresh shell without printing it:
   `zsh -ic '[ -n "$FRED_API_KEY" ] && echo set'`. If only the fresh shell has it, run every
   MATLAB step that needs the key (check, steps a to d) through one, so the key never appears in
   your commands:
   `zsh -ic '"$MATLAB" -batch "run('"'"'pipeline/check_freshness.m'"'"')"'` (export `MATLAB`
   first, or write out its path). Without it, FRED is not checked and **only the minutes can be refreshed**:
   `macroeconomic_data.m` requires the key, and `export_csvs.m` run without it blanks the units and
   titles in `series_dictionary.csv`. Say so, and tell the user they can add
   `export FRED_API_KEY=...` to `~/.zshrc` (or `setenv` in a `startup.m` outside the repo).

## 1. Check

```bash
"$MATLAB" -batch "run('pipeline/check_freshness.m')"
```

About 30 seconds without FRED, about a minute with it. It reuses the minutes scraper's parser
(`pipeline/parseMinutesLinks.m`) and the same FRED, Treasury and Yahoo endpoints as the pull
scripts, changes nothing in `data/`, and writes `logs/freshness.json`:

- `minutes`: newest local meeting and count, newest meeting on federalreserve.gov, `stale`
- `newMeetings`: minutes released but not in the dataset (meeting and release date)
- `series`: per series, `local` and `remote` latest date and `stale`; `note` holds an error
- `fredChecked`, `failedChecks`, `stale` (anything newer anywhere)

Show the user a short before/after table from it. **If `stale` is false, stop here**: say the
dataset is current as of the check and what was not checked (Shiller always; FRED without a key;
any `failedChecks`). A failed check is not "up to date": name it.

## 2. Pull (you, sequentially)

Run each in the background (`run_in_background`) and wait for the notification, with its output
going to `logs/pull-<step>.log`; read the log for `FAIL`, `warning` or an error before moving on
(not `grep -c` as the last command: zero matches exits 1 and looks like a failure). Skip a step whose source is not stale.

| Step | When | Command (`-batch "..."`) | Time |
|---|---|---|---|
| a. Minutes | `minutes.stale` | `run('pipeline/fetch_fomc_minutes.m')` | 3 to 5 min |
| b. FRED + Treasury | key set and any FRED or Treasury series stale | `setenv('FOMC_SKIP_ALIGNED','1'); run('pipeline/macroeconomic_data.m')` | 3 to 8 min |
| c. Yahoo + Shiller | key set and anything in b or `GSPC` stale | `setenv('FOMC_REFRESH','1'); run('pipeline/market_data_extra.m')` | under 1 min |
| d. Export | b or c ran | `run('pipeline/export_csvs.m')` | under 1 min |
| e. Scores | step a added meetings | see below | ~30 s a meeting |

- `fetch_fomc_minutes.m` re-downloads every set of minutes, not only the new ones; review checks
  that old ones did not change.
- `FOMC_SKIP_ALIGNED` skips section 5 (the optional `fomc_aligned_macro.*`, not used by the agent).
  `FOMC_REFRESH` makes `market_data_extra.m` pull again instead of reusing its frozen CSVs.
- If Yahoo or Shiller fails, the script names the manual fallback file (`data/raw/...`); tell the
  user, don't work around it.
- `data/series_availability.csv` is hand-written publication-lag rules; the pull never changes it.
  If a new series ever appears, it needs a rule (testBackstop checks this).

**Before scoring, check the new minutes split into sections.** The Fed renames headings now and
then (October 2026: "Participants' Views on Current Conditions..." became "Policymakers'
Discussion of Current Conditions, the Economic Outlook, and Monetary Policy Considerations").
`sectionKey` in `fetch_fomc_minutes.m` sends a heading it does not know to `SpecialTopics`,
which silently empties the section the agents and the scorer read. For each new meeting, check
`ParticipantsViews`, `PolicyAction`, `StaffOutlook` and `FinancialMarkets` are non-empty in
`data/minutes/fomc_minutes.csv`, and list its headings
(`grep -nE "^[A-Z][A-Za-z' ,-]{10,120}$" data/minutes/txt/fomcminutes<date>.txt`). If one is
empty, add the new heading to `sectionKey`, rerun step a, and only then score.

**e. Score the new minutes.** The tools read the AI's rate-path score from
`data/scores/<scorer model>/<meeting>.json` (`cfg.scorerModel`, `fomc-qwen3`, not the chat model
`cfg.model`); without one they fall back to word rules. `score_minutes.m` scores with the scorer
model; check that before running (`grep -n scorerModel pipeline/score_minutes.m`): a version
that uses `cfg.model` finds no saved scores in the chat model's folder and rescores every
meeting into a folder nothing reads. Ollama must be
running (`pgrep -x ollama || (ollama serve >/dev/null 2>&1 &)`) with the scorer model
(`ollama list | grep fomc-qwen3`). Then:

```bash
"$MATLAB" -batch "maxMeetings = 8; run('pipeline/score_minutes.m')"
```

It scores only meetings with no saved score and stops early if memory is short; run it again until
every new meeting has a file. Check the files appeared in `data/scores/fomc-qwen3/` (`git status
--short data/scores/`) and nowhere else, and that each new JSON has `"ok": true`; if not,
report its issues rather than editing the file. If the minutes are re-fetched after scoring,
delete the new meeting's score file (only one this run created) and score it again. Then free
the model's memory: `ollama stop fomc-qwen3`.

## 3. Review (two subagents, in parallel)

These are Claude Code subagents (the Agent tool), not the app's agents. Start both in one
message (`general-purpose`), each with the new meetings, the before/after dates from
`logs/freshness.json`, and the steps that ran. Neither runs MATLAB.

**Data reviewer** (reads only; reports findings, changes nothing):
- `git status --short data/` and `git diff --stat data/`: only files the steps above write changed.
- Old minutes unchanged: `git diff --stat data/minutes/txt/` lists only new files. If an older
  file changed, show the diff: the Fed sometimes corrects minutes; a scraper change looks like
  many files changing the same way.
- `data/minutes/fomc_minutes.csv`: rows grew by exactly the number of new meetings; each new row
  has a release date, a non-empty `PolicyAction` and `ParticipantsViews`, and `Body` over 5,000
  characters. `data/fomc_meeting_dates.csv` has the new meetings.
- `macro_market_wide.csv` and `series_dictionary.csv`: the last date advanced, no date after
  today, the same series count as before the pull (`git show HEAD:data/series_dictionary.csv`),
  `units`/`fred_title` still filled in.
- Changes to old rows are expected for some series, not a scraper fault: `NFCI` is re-estimated
  over its whole history every week (about 1,800 cells of `macro_market_wide.csv`), FRED serves
  only a rolling window of `SP500` (10 years) and `BAMLH0A0HYM2` (3 years), so their oldest days
  drop off, and recent monthly and quarterly values are revised (new vintages in
  `fred_vintages_long.csv`). Anything else changing in old rows is a finding.
- One score file per new meeting, `ok: true`.

**Docs updater** (edits only `README.md` and `docs/*.md`):
- Update statements of the dataset's current extent to the new data: meeting counts ("<count>
  meetings" in `docs/data.md`, "all <count> meetings" in `README.md`), "January 2008 to <month
  year>", and the shape column of the Output files table in `docs/data.md` (rows from the new
  CSVs). Find them with `grep -rnE "\b<old count>\b|<old latest month year>" README.md docs/*.md`.
- Leave alone: results measured on a fixed period ("the 62 meetings from 2019 on", accuracy
  percentages, `docs/performance.md`, the evaluation pages), records of past runs that name a
  meeting ("Qwen3 4B reworded ... the September 2026 minutes" in `docs/agent_interface.md`,
  `docs/how_the_tools_work.md` examples), the agent prompts in `agents/`, and code comments that
  cite a specific meeting as an example. Those describe what happened then, not the current data.
- Report each edit as file:line, old → new, and list the figures it left because they were
  measured by code (score row counts, "19 of the <count> meetings give no lean", forecast gaps).

**Recount the measured figures (you, MATLAB, after the subagents).** Some docs give figures
measured on all meetings: the rate-path score rows (`docs/agent_interface.md`,
`docs/how_the_tools_work.md`), the meetings with no lean (`fomc.data.policyViews`, `lean == ""`)
and with no forecast comparison (`fomc.data.forecastRevisions`, `inflation`/`activity == ""`).
They depend only on the minutes and the saved scores: if step a and step e did not run,
skip the recount and say so. Otherwise recount them on the new data in one `-batch` script (read each `data/scores/fomc-qwen3/*.json`
`score.dimensions.rate_path.score`; call `fomc.data.load()` once) and update the numbers. Dated
records ("on 2026-11-05; all 150 passed") stay as written; add the new meetings after them.

## 4. Tests (you)

```bash
"$MATLAB" -batch "buildtool"
uv run python -m unittest discover -s tests -p "test_*.py"
```

`buildtool` runs the Code Analyzer on `src/`, then every test. It does not analyze `pipeline/`:
if a pipeline script changed, also run `checkcode` on it.

`buildtool test` includes the agent team's tests (`testAgents*.m`, with stand-in models) and
`testLookaheadGate.m`, which checks on the real data that no tool returns anything dated after its
anchor. The Python tests include the evaluation keys (`test_heldout_key.py`,
`test_lookahead_*.py`).

New data moves `fomc.latestAnchor()` and the meeting count, so expect some failures. Fix them so
each test keeps checking **the same fact** it checked before:
- A test about the dataset's size (e.g. `testBackstop` `everyMeetingHasMinutesText`, the meeting
  count): update the number to the new count.
- A test that checks a figure the docs report for a fixed period (e.g. `testMinutesDirection`
  `theBacktestMatchesWhatTheDocsReport`, which stops at the 2026-09-16 decision) keeps that period:
  don't let it grow with the data.
- A test that reads "latest" implicitly but asserts facts of a specific meeting: pin it to the
  previous anchor (the old `localLatestRelease`) instead of rewriting its expected values. A test
  whose point is "latest means the newest meeting" should keep using `fomc.latestAnchor` and
  expect the new meeting.
- Never loosen or delete an assertion to make it pass. A failure on the new meeting's content
  (decision not parsed, a section empty, a vote not found, a rate change not matching
  `DFEDTARU`/`DFEDTARL`) is a real finding: fix the parser in `src/` if the cause is clear,
  otherwise report it. Without the FRED key the target-range series stops before the new meeting,
  so a decision-versus-rate check on it can fail for that reason alone: say so.

Run the tests again until they pass, or until only failures you are reporting remain.

**Evaluation keys and runs: don't regenerate or re-run them.** `evals/key.json`, `evals/heldout/`
and `evals/lookahead/` are built by `tests/make_*.py` with every question pinned to an as-of date,
so new data does not change their answers (the point-in-time rules hide it), and the saved runs
and `data/model_evaluation_*.csv` stay valid. Re-running the benchmarks takes hours of local model
time; leave that to the user. A comment in `tests/make_*.py` that describes the data when a key
was made (e.g. a case "whose next meeting was not in the data") is a record of then: reword it
as past tense if it reads as current, but leave the key itself alone.

## 5. Web app (you)

The page reads the anchor date, meeting count and range from `fomc.web.info` when it loads, and
`fomc.data.load` caches the CSVs inside the MATLAB engine, so a restart is all the app needs.

1. Free memory first (no other MATLAB; `ollama stop` the scorer model), then `preview_start`
   with name `fomc-chat` (defined in `.claude/launch.json`: `uv run app.py`, port 8787; it starts Ollama and MATLAB, about a
   minute). **Expect its memory guard to refuse right after the MATLAB runs**: they leave
   several GB of swap in use, and `server/runtime.py` stops at over 3.6 GB of swap even when
   pressure is normal ("Not enough memory ... Set FOMC_FORCE=1 to start anyway"). Don't set
   `FOMC_FORCE` yourself: it overrides the user's guard against freezing the machine. Do the
   headless check instead, and ask the user whether to force the start or check the page
   themselves later. Headless check:
   `"$MATLAB" -batch "addpath('src'); disp(fomc.web.info())"` returns the JSON that the page's
   `/info` request does (next step): check its `meetings` and `latestAnchor` the same way.
2. `curl -s localhost:8787/info`: `latestAnchor` is the newest release date and `meetings` the
   new count.
3. In the page, ask "What did the Committee decide at its latest meeting, and was the vote
   unanimous?" (a suggested question). The answer should cite the new meeting's paragraphs
   (`[<new meeting>/policyAction/...]`) and the "As of" line the new release date. Take a
   screenshot as proof.
4. Check the team used the new data: open "See how the agents worked" (`/agents`) for that
   answer. The `minutes` agent's report should come from the new meeting's decision card, and
   the critic should not have flagged it.
5. Ask "Score the latest meeting." The `scorer` agent should name the new meeting; its rate-path
   score should match the saved file from step 2e.
6. Leave it running and tell the user, or stop it if memory is tight.

**The MATLAB desktop app (`FomcAnalyst`).** Run from the repo root, it reads `data/` through
`fomc.data.load` like the web app, so it sees the new data once restarted (`clear classes` or a
new MATLAB). An *installed* copy does not: `FomcAnalyst.prj` packages `data/` (with `src/`,
`agents/`, `skills/`, `models/`) into `FomcAnalyst.mlappinstall`, a snapshot. Tell the user that
anyone with it installed must repackage (open `FomcAnalyst.prj`, Package) and reinstall to get
the new data. Don't run the packaging yourself; the `.mlappinstall` is ignored by git.

## 6. Report

End with: a table per source (before → after), new meetings and their scores, files changed by
area (data, scores, tests, docs), test results, and anything not refreshed or not verified
(FRED without a key, failed checks, Shiller, manual fallbacks needed, evaluations not re-run). Don't commit or push unless
the user asks; the user opens PRs. Offer the commit as the next step.
