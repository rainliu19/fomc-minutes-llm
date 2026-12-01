# FOMC Minutes Analyst

Ask questions about FOMC minutes and the economy around them. The agent answers using only what was public on a date you choose, cites the exact paragraphs it used, and runs a small model on your own machine: free, and nothing leaves it. The agent is MATLAB; Python only serves the web page.

## Run it

**One-time setup**

1. MATLAB R2026b with the "Large Language Models (LLMs) with MATLAB" add-on and the Text Analytics Toolbox.
2. [Ollama](https://ollama.com/download) and [uv](https://docs.astral.sh/uv/): `brew install ollama uv`
3. The default model (about 1.5 GB): `ollama pull granite3.3:2b`. The other models on the page download the same way (see `models/`); the app builds each one the first time you pick it.

**Start the chat page**

```
uv run app.py
```

Open http://localhost:8787. It starts Ollama and MATLAB, checks memory first, and stops everything on Ctrl-C.

> On an 8 GB Mac, close MATLAB and other heavy apps first. The app will not start next to an open MATLAB unless you run `matlab.engine.shareEngine` in it, in which case it reuses that session.

**Without the browser:** in MATLAB, from the repo root, run `setup` then `fomc.chat()`.

**As a MATLAB desktop app:** run `FomcAnalyst` from the repo root, or install it: open `FomcAnalyst.prj` (double-click, or Apps → Package App → Open Project), click Package, then double-click the `FomcAnalyst.mlappinstall` it writes. The app shows up in the Apps gallery. It still needs Ollama running and the LLMs with MATLAB add-on, and offers to build the model if Ollama does not have it. Keep `FomcAnalyst.m` in the repo root: the code finds `data/`, `skills/` and `agents/` relative to `src/`.

**Refresh the data:** in MATLAB, from the repo root, `setup` then `fomc.refresh(CheckOnly=true)` to see what is out of date, or `fomc.refresh()` to pull it and score new minutes (needs `FRED_API_KEY`; close the web app first). See [docs/data.md](docs/data.md#refreshing-the-data).

**Test it:** `buildtool test` in MATLAB (about 2 minutes, no model needed) and `uv run python -m unittest tests/test_runtime.py tests/test_chats.py`. The scoring tests against the real model are opt-in and slow (about 35 minutes, Ollama running): `setenv("FOMC_LIVE", "1"); runtests("tests/testSkillScoreLive.m")`.

## What it does

- **Point in time.** Pick an anchor date. The agent sees only minutes released by then, and data as it was known then (revisions included). Guardrails refuse anything later.
- **Facts from code.** Decisions, votes and dissents are read from the minutes by pattern matching and checked against the real rate changes for all 151 meetings.
- **Where policy may go.** `assessEconomy` sets the economy against the Fed's goals, what markets expect and what the latest minutes point to; `getOutlook` gathers the evidence on what recent rate moves may mean for borrowing, spending, prices and the interest the Treasury pays on federal debt. Both read everything as known on the anchor date.
- **AI scores of the minutes.** The model scores each set of minutes once, ahead of time, on the rate path from -1 (dovish) to +1 (hawkish); the next-meeting reading takes the minutes' direction from those scores, with word rules as the baseline, and both are tested against what the Fed did next.
- **Checkable answers.** Answers cite paragraph ids. The page shows each exact paragraph and flags anything unverified.
- **Structured FOMC scoring.** Ask the agent to score a meeting's hawkish/dovish stance across seven dimensions. It uses a documented skill, returns schema-shaped JSON, and validates its scores and evidence.
- **Fast on a small model.** Typical answers take 10 to 25 seconds on an 8 GB M1; questions about where policy may go take about 25 to 35.

## Score FOMC minutes

Ask in chat, for example:

```
Score the FOMC minutes for 2020-01-29.
Compare the score for 2020-01-29 with the latest meeting.
```

The scoring skill is stored in `skills/fomc-score/`: `SKILL.md` defines the workflow,
`rubric/` contains the shared scale and one rubric per dimension, `schema.json`
defines the JSON result, and `examples/exampleOutput.json` illustrates its shape.
The seven dimensions are rate path, inflation, labor market, economic activity,
financial conditions, balance sheet, and risk balance. Scores range from -1
(dovish) to +1 (hawkish), in quarter-point increments. A dimension that is not
discussed is represented with `status: "not_discussed"` and null score and
confidence values.

The agent resolves a requested meeting against its data and session anchor, and
uses only minutes released by the meeting's release date. A meeting can be named
by its date (YYYY-MM-DD) or by month and year ("the December 2015 meeting"); a
month with no meeting, or with more than one, gets a question asking for the
date rather than a score of some other meeting. Chat scores each meeting with
`fomc.skills.scoreByDimension`, one dimension per model call: each call gets the
skill's scale and rules, that dimension's rubric, and the paragraphs of the
minutes about it, so every prompt fits the local models' 8,192-token window.
The model does not write the score: it names the stance (dovish, balanced or
hawkish) and the row of the rubric's Anchors table the minutes match, and code
takes the score from that row. The rate path call is told the decision code read
from the minutes, and these calls run at temperature 0, so the same minutes get
the same score. The model's quotes are matched to the closest sentence of those
paragraphs, so they are word for word. Each dimension is then validated for
schema shape, score range and confidence, exact minutes quotes of at most 40
words, rate-path consistency with the coded decision, a rationale whose
"dovish" or "hawkish" matches the score's sign, and dates after the release
(other than those the minutes give). Failed checks are sent back for correction
for up to three total attempts. If
validation still fails, the result is marked unvalidated with its issues and
failed dimensions; do not rely on it as verified.

`fomc.skills.scoreMeeting` scores the whole meeting in one call, with the complete
minutes, the skill instructions and all rubric files. That prompt comes to about
11,000 to 17,000 tokens, more than the local models' 8,192, so Ollama refuses it or
cuts it; it is kept for models with a larger window. Chat and the saved scores the
tools read both use `scoreByDimension`, so they agree; see `docs/agent_interface.md`.

`pipeline/score_minutes.m` scores the rate path of every released set of minutes
once and saves the scores in `data/scores/<model>/`. `assessEconomy` and the
next-meeting reading take the minutes' direction from those scores
(`fomc.data.minutesDirection`), falling back to the word rules of
`fomc.data.policyViews`, which are kept as the baseline. Tested on the 62
meetings from 2019 on with a cutoff chosen on 2008 to 2018, the AI's direction
was right about the next decision 79% of the time and the word rules 76%;
the 6-month bill was right 84%, so it still gives the timing.

For comparisons, each score object independently matches `schema.json`. The
response carries those objects in `scores`, with per-meeting validation details
in a separate `validation` field and aggregate validation status. `latest`
means the most recent meeting whose minutes release date is on or before the
session anchor. A comparison needs at least two distinct meetings.

In MATLAB, the scorer can also be called directly:

```matlab
s = fomc.newSession(fomc.latestAnchor(), fomc.config());
result = fomc.skills.scoreByDimension(s, "2020-01-29"); % omit the date for latest
result.score       % score object (encode with fomc.skills.forJson for schema-shaped JSON)
result.ok          % whether all checks passed
result.issues      % validation issues after the final attempt
result.attempts    % the most attempts any dimension needed, one to three
```

## What each folder is

| Folder / file | What it is |
|---|---|
| `app.py` | Starts the chat page. |
| `server/` | Python helpers behind `app.py`: start Ollama and MATLAB, check memory, save chats, shut everything down. |
| `static/` | The web pages: the chat (`index.html`: chat history on the left, model and effort pickers) and the Evaluation page (`evals.html`). |
| `src/` | The agent, written in MATLAB (`src/+fomc`, below). |
| `agents/` | The prompts of the multi-agent team: the organizer, the minutes, market, scorer and consumer specialists, and `shared/asof.md`, the point-in-time rules every agent gets. |
| `skills/` | Model-readable skill instructions, rubrics and output schemas. |
| `pipeline/` | MATLAB scripts that download and clean the data (FRED, Yahoo, Shiller, Treasury, the minutes). Run them only to refresh data; `fomc.refresh()` runs the ones whose sources have newer data (see `docs/data.md`). `score_minutes.m` has the model score the rate path of new minutes (Ollama must be running). |
| `data/` | The collected data: CSVs, one text file per set of minutes in `data/minutes/`, and the AI's saved scores of each set in `data/scores/<model>/`. The agent reads these. |
| `tests/` | Automated checks: MATLAB tests (`buildtool test`), Python tests, and the live model evaluation (`bench_live.py` for one agent or `--multi`, `bench_baseline.py` for the bare model, `make_key.py`, `measure_memory.py`, `export_evals.py`) and the lookahead-bias evaluation (`bench_lookahead.py`, `make_lookahead_*.py`, `lookahead_score.py`). |
| `evals/` | The answer key (57 questions: 50 drawn from the decision cards, 7 forward-looking written by hand), a held-out key of 36 more questions (`heldout/`), and the saved runs of every model as multi-agent, one agent and bare model. `lookahead/` holds the lookahead-bias key, runs and extra question sets; `archive-2026-10/`, `archive-2026-11-multi-v1/`, `-v2/` and `lookahead/archive/` hold retired runs. The Evaluation page (`/evaluation`) reads them. |
| `docs/` | Guides: agent interface, how the policy tools work, data, performance, MATLAB gaps. |
| `models/` | The local models you can pick on the page: one folder per model with its Ollama `Modelfile`, plus `models.json`, the list the page shows. |
| `logs/` | Created when you run the agent: one trace file per session, and your saved chats in `logs/chats/` (private to each browser). Not in git. |
| `setup.m`, `buildfile.m` | MATLAB helpers: add `src/` to the path; run the checks and tests (`buildtool`). |
| `pyproject.toml`, `uv.lock` | Python dependencies for the web page. |

**Inside `src/+fomc` (the agent)**

| Folder / file | What it is |
|---|---|
| `chat.m`, `runAgent.m`, `runTurn.m`, `effort.m` | Entry points, the main loop (ask the model, run its tools, repeat), and what Low, Medium and High effort change. |
| `+agents/` | The multi-agent team: the organizer's routing and stages, the specialists (minutes retriever, market data, rubric scorer, consumer view) and the critic. See `agents/organizer.md` and `docs/agents.md`. |
| `+tools/` | The tools the model can call: list meetings, decisions, the path of rates over several meetings, where policy may go next, what recent rate moves may mean ahead, search, read minutes, data series, the consumer-impact score (a stub), and `readSkill` for loading skill instructions or references. |
| `+data/` | Loads the data, works out what was known on a given date, and reads each meeting's decision, the staff's forecast revisions, participants' views on future meetings, and which way the minutes point (the AI's saved score, else word rules). |
| `+focus/` | Picks which minutes a question is about and looks up the first facts before the model starts, including the path of rates, how the economy compares with the Fed's goals and what the latest minutes say about future meetings, and the evidence on what the rate path may mean ahead. |
| `+retrieve/` | Finds the paragraphs that best match a question. |
| `+guard/` | The checks: no future dates, real citations, correct figures, plain wording, and the AI's scores (schema, score range, quotes word for word, the rate path against the decision, the rationale's sign). |
| `+analysis/` | The structured analysis (the High effort level). |
| `+skills/` | Discovers and loads skill instructions and runs the validated structured scoring workflow: one dimension per call for the local models (`scoreByDimension`, used by chat and the saved scores) or in one call (`scoreMeeting`), writes scores as schema-shaped JSON (`forJson`), and saves them (`scoreCache`). |
| `+llm/` | Talks to the local model (and a fake model for tests). |
| `+history/` | Keeps the conversation short enough for the model. |
| `+trace/` | Writes the log of everything the agent did. |
| `+web/` | The functions the chat page calls (one turn, session store, continuing a saved chat). |
| `+leak/` | Labels meetings by whether the model may have seen them in training. |
| `+rubric/` | Placeholder for the consumer-impact score (Aarya). |
| `+util/` | Small helpers for dates, JSON and rate ranges, and the memory check for long model runs. |

## Docs

- [docs/agents.md](docs/agents.md): the multi-agent team, the agent contract and the lookahead-bias evaluation
- [docs/agent_interface.md](docs/agent_interface.md): tools, trace format, plugging in the scorer and consumer agent
- [docs/how_the_tools_work.md](docs/how_the_tools_work.md): how `getPolicyPath`, `assessEconomy` and `getOutlook` reach their answers, in plain terms
- [docs/data.md](docs/data.md): series, caveats, rebuilding the data
- [docs/performance.md](docs/performance.md): measured speed, memory, and the model comparison (also at `/evaluation` and in `data/model_evaluation_*.csv`)
- [docs/MATLAB_GAPS.md](docs/MATLAB_GAPS.md): what MATLAB or its LLM add-on could not do
- [docs/fomc-minutes-llm_architecture.html](docs/fomc-minutes-llm_architecture.html): what is built: the agent team, how the evaluation works, and how lookahead bias is blocked at each stage (open in a browser)
- [docs/subagent_architecture_plan.html](docs/subagent_architecture_plan.html): the original proposal to split the agent into an organizer and subagents, with the planned lookback-bias tests (open in a browser)

## Limits

- The model is small: decisions and votes come from code, but check other claims against the cited paragraph.
- The model may have seen what happened after past meetings; its training cutoff is not yet verified. The same holds for its scores of older minutes, which may look better against what the Fed did next than they would on new minutes.
- Data belongs to its providers (FRED, Yahoo Finance, Shiller, US Treasury FiscalData, federalreserve.gov); see [docs/data.md](docs/data.md).
- License: not yet chosen.
