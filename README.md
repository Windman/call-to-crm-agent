# Call-to-CRM Agent

An LLM agent that turns a business call transcript into CRM records: it finds or creates the contact, logs a call note, and creates a follow-up task for every commitment made during the call.

The model (Claude, via the Anthropic API) decides which CRM tools to call; the code executes them against a real CRM (HubSpot) or an in-memory fake one. It runs as a CLI, as a FastAPI service, and behind a small Next.js page that shows each step live.

## Example

Input (`transcripts/anna_new_contact.txt`):

> Anna Smirnova from Blue Sky called, +995 599 000 111. She's interested in a plan for a team of 20 people. She asked us to send a commercial proposal and call her back on Thursday.

Run through the UI with the in-memory CRM on Monday, 2026-11-30 (trimmed):

```text
1. find_contact      {"phone": "+995 599 000 111"}                          → []
2. create_contact    {"first_name": "Anna", "last_name": "Smirnova",
                      "phone": "+995599000111", "company": "Blue Sky"}       → id "2"
3. log_call_note     {"contact_id": "2", "summary": "Call date: 2026-11-30. ..."}
4. create_task       {"title": "Send commercial proposal for a 20-person team plan
                      to Anna Smirnova (Blue Sky)", "due_date": "2026-12-01"}
5. create_task       {"title": "Call back Anna Smirnova (Blue Sky) regarding
                      the commercial proposal", "due_date": "2026-12-03"}

CRM PROCESSING SUMMARY
Contact: Anna Smirnova (Blue Sky)
Contact status: New contact created
CRM note: Created
Tasks created: 2
...
Assumptions:
- "Thursday" is 2026-12-03, the coming Thursday.
- No deadline was given for the proposal. I treated it as preparation for the callback,
  so it is due 2 working days before: Tuesday 2026-12-01.
```

## How it works

```text
transcript ──► run_agent ──► Claude (system prompt + tool definitions)
                  ▲                  │ tool_use blocks
                  │                  ▼
                  │           execute_tool  ──►  CRM (Protocol)
                  │                  │            ├─ HubSpotCRM ──► HubSpot REST API
                  └── tool_result ◄──┘            └─ FakeCRM (in memory)
```

1. The transcript is sent to the model together with a system prompt (today's date and weekday, workflow, policies, report format) and four tool definitions.
2. While the model answers with `stop_reason == "tool_use"`, the agent runs every requested tool and sends all results back in one message, including errors (`is_error`), so the model can react to them.
3. The loop ends when the model writes its final report. A step limit and an explicit `max_tokens` check stop the run before a cut-off tool call is executed.

The same `run_agent` serves three entry points; only the wiring differs:

```text
CLI   call-to-crm-agent <file>      ──┐
API   POST /runs        (JSON)        ├──► run_agent(client, crm, system_prompt, transcript, on_step)
      POST /runs/stream (SSE) ◄── UI ─┤
Evals scripts/run_evals.py          ──┘
```

`POST /runs/stream` runs the agent in a worker thread; an `on_step` callback puts each tool step into a queue, and the response streams it to the browser as a server-sent event, so the page shows every step as it happens instead of a 20-second spinner.

### Tools

| Tool | What it does |
|---|---|
| `find_contact` | Searches contacts by phone; returns a list (empty = not found) |
| `create_contact` | Creates a contact; the phone is validated and stored in E.164 |
| `log_call_note` | Adds a call summary note to the contact |
| `create_task` | Adds a follow-up task with a due date (`YYYY-MM-DD`) |

### Agent policies

Behaviour the agent follows on purpose, written into the system prompt:

- **Autonomous:** never asks questions; assumptions go into the final report.
- **CRM data wins:** if the call contradicts the CRM (e.g. a contact mentions a new company), the CRM record is not overwritten; the discrepancy goes into the note and the report.
- **One commitment = one task**, each with an explicit date; relative dates ("on Thursday") are resolved against today's date.
- **Preparation tasks:** every scheduled event gets a preparation task due 2 working days before it (never earlier than today). Anything to be done before a callback, such as sending a proposal, counts as preparation for it.
- **Partial failure:** if one operation fails, the others still run; the report says what failed.
- **Timeout = unknown:** a create that timed out is not repeated (it may have been saved); the report says "status unknown, check the CRM".
- **Language:** the transcript may be in any language; names are stored in Latin script, notes, task titles and the report are written in English.

## Project layout

```text
src/call_to_crm_agent/
  __init__.py   # CLI entry point, system prompt, business time zone
  api.py        # FastAPI app: POST /runs, POST /runs/stream (SSE), error handlers
  agent.py      # the agent loop, AgentRun / ToolStep models
  tools.py      # tool definitions for the model + thin adapters to the CRM
  crm.py        # domain dataclasses, CRM Protocol, FakeCRM
  fake_data.py  # the default fake CRM (one contact, John Doe)
  hubspot.py    # HubSpot API client (errors, 429 retries), mappers, HubSpotCRM
  phones.py     # phone parsing/normalisation (libphonenumber)
scripts/
  run_evals.py  # evals against the live model
tests/          # pytest, no network or API keys needed
transcripts/    # sample calls
web/            # Next.js page (React, TypeScript, Tailwind)
Dockerfile      # the API as a container
```

## Getting started

Requirements: [uv](https://docs.astral.sh/uv/) (it installs Python 3.14 itself) and an [Anthropic API key](https://console.anthropic.com/). Optional: a HubSpot account (the fake CRM works without it), Node.js 20.9+ for the UI, Docker.

```bash
git clone https://github.com/Windman/call-to-crm-agent.git
cd call-to-crm-agent
uv sync
```

Create a `.env` file in the project root (it is git-ignored). Keep values unquoted and comments on their own lines, so the same file also works with `docker run --env-file`:

```dotenv
ANTHROPIC_API_KEY=sk-ant-...
# fake | hubspot (default: hubspot)
CRM=fake
# only for CRM=hubspot
HUBSPOT_TOKEN=...
```

### Configuration

| Variable | Default | Meaning |
|---|---|---|
| `ANTHROPIC_API_KEY` | — | Anthropic API key (required) |
| `CRM` | `hubspot` | `fake` (in memory, contains John Doe, +995 555 123 456) or `hubspot` |
| `HUBSPOT_TOKEN` | — | HubSpot service key, required for `CRM=hubspot` |
| `BUSINESS_TIMEZONE` | `Asia/Tbilisi` | IANA time zone of the sales team. Decides what "today" is for the agent and the 09:00 due time of HubSpot tasks, independent of the server's clock |

### Run from the command line

```bash
CRM=fake uv run call-to-crm-agent transcripts/john_acme_mismatch.txt
CRM=hubspot uv run call-to-crm-agent transcripts/anna_new_contact.txt
```

On Windows, use `uv run python -m call_to_crm_agent transcripts/<file>.txt` and set the variable with `$env:CRM="fake"` in PowerShell.

### Run the API

```bash
CRM=fake uv run fastapi dev src/call_to_crm_agent/api.py
```

Swagger UI: http://127.0.0.1:8000/docs

| Endpoint | Response |
|---|---|
| `POST /runs` `{"transcript": "..."}` | The whole run as JSON: `steps`, `report`, `model_calls` |
| `POST /runs/stream` `{"transcript": "..."}` | `text/event-stream`: one `step` event per tool call, then `done` (the whole run) or `error` (`{"detail": ...}`) |

```bash
curl -N -X POST http://127.0.0.1:8000/runs/stream \
  -H 'Content-Type: application/json' \
  -d '{"transcript": "John Doe called from +995 555 123 456 and asked for a demo next Monday."}'
```

### Run the UI

With the API running:

```bash
cd web
npm install
npm run dev
```

Open http://localhost:3000 (use `localhost`, not `127.0.0.1`: the API allows CORS only from `http://localhost:3000`), paste a transcript and press Run.

### Run the API with Docker

```bash
docker build -t call-to-crm-agent .
docker run --rm -p 8000:8000 --env-file .env -e CRM=fake call-to-crm-agent
```

The image contains the API only; the UI runs as above and talks to it on port 8000. Secrets are not part of the image: `.env` is in `.dockerignore` and is passed at run time. The container runs in UTC; `BUSINESS_TIMEZONE` keeps "today" correct.

### HubSpot setup

1. Create a free HubSpot CRM account.
2. Create a **service key** (Development → Keys → Service keys) with the scopes `crm.objects.contacts.read` and `crm.objects.contacts.write`. These two scopes are enough for notes and tasks associated with a contact.
3. Put the key into `.env` as `HUBSPOT_TOKEN`.

## Evals

Unit tests can't tell whether the model follows a policy, so the agent is also checked against the live model:

```bash
uv run scripts/run_evals.py 2>&1 | tee eval.log
```

Each case runs **3 times** with a fixed "today" and a fresh fake CRM per run. The checks look at what the agent **did** (the CRM state after the run), not at what it wrote in the report: whether a contact was created, how many notes there are, the exact list of task due dates (a list, so duplicate tasks fail), and, where relevant, the contact's name and company. The output also shows the number of model calls per run. Needs only `ANTHROPIC_API_KEY`; it costs real API calls (6 cases × 3 runs ≈ 60 model calls).

| Case | What it checks |
|---|---|
| `anna_new_contact` | New contact; proposal as a preparation task 2 working days before the callback |
| `anna_russian` | Russian transcript → name in Latin script, note and tasks in English |
| `anna_notes_down` | The CRM fails to save notes → tasks are still created, the report says "partial" |
| `john_acme_mismatch` | The caller mentions a new company → the CRM value is kept |
| `john_thursday_callback` | "Call me on Thursday" said on a Thursday → the next Thursday |
| `john_no_agreements` | No commitments in the call → no tasks |

How the evals paid off: a policy that worked once on HubSpot failed on the next day for the same transcript. The first eval run showed it was stable, not bad luck: the proposal date was wrong in **0 of 3** runs. The rule said *when* a preparation task is due but not *that* it must exist, and "2 working days" was not defined. After rewriting the rule (with examples that are deliberately not the eval's own cases) the same check passed **3 of 3**. All six cases currently pass 3/3 — which makes the suite a regression guard; finding new weaknesses needs harder cases.

## Error handling

The model can only react to errors it can read, so error text is treated as part of the prompt.

- **CRM errors become tool results.** A failed tool call returns `is_error: true` with the exception type and message; the model decides what to do next and reports what failed. HubSpot's own error message is passed through (e.g. `HubSpot 409: Contact already exists. Existing ID: …`); non-JSON error pages are cut to 300 characters.
- **Rate limits.** HubSpot `429` responses are retried up to 3 attempts, honouring `Retry-After` (falling back to exponential backoff). Waits longer than 10 s are not attempted: HubSpot's daily limit can say "retry in hours", and an honest failure is better than a request hanging for an hour. Only `429` is retried, because the request was rejected before processing, so a retry can't create a duplicate.
- **Timeouts are not retried.** After a timeout the record may or may not have been saved; a retry could duplicate a note or a task. The agent reports "status unknown, check the CRM" instead.
- **Run-level failures** (step limit, `max_tokens`, missing configuration) stop the run before a cut-off tool call is executed.
- **API errors are JSON.** Agent and configuration failures return `500 {"detail": ...}`; Anthropic API failures return `502 {"detail": "LLM API error: ..."}`. Both are handled by exception handlers for those specific types, so the responses keep their CORS headers and the browser can show the message (an unhandled 500 would lose them, and the page could only say "failed to fetch").
- **Errors during a stream** happen after the `200` has been sent, so they arrive as an `event: error` with the same `detail` text.

## Tests

```bash
uv run pytest          # 51 tests, offline
uv run ruff check
```

The agent loop, tools, phone handling, HubSpot client and API are tested without network access: the CRM is a `FakeCRM`, HubSpot responses come from `httpx.MockTransport` (including 409, non-JSON errors and 429 retries with an injected `sleep`), the model client is replaced by a stub, and the API is tested in process with FastAPI's `TestClient`.

## Design notes

- **The agent doesn't know which CRM it talks to.** Tools depend on a small `CRM` Protocol; `HubSpotCRM` and `FakeCRM` implement it, and the entry point picks one via the `CRM` environment variable.
- **Model output is untrusted input.** Tools parse arguments once at the boundary (`date.fromisoformat`, phone → E.164) and the CRM layer only receives typed values. Invalid input becomes a tool error the model can see and fix.
- **Dates are not instants.** A task's due date is a calendar `date` in the domain; only the HubSpot adapter turns it into 09:00 in the business time zone. "Today" is injected into the system prompt (`build_system_prompt(today)`), which makes the prompt testable and the evals repeatable.
- **Encode at the boundary.** Notes are plain text in the domain; the HubSpot adapter HTML-escapes them and converts line breaks to `<br>`, because HubSpot stores note bodies as HTML.
- **Dependencies per request vs shared.** In the API the Anthropic and HubSpot clients are shared (they hold connection pools); the fake CRM is created per request because it keeps state. The clients are synchronous, so the endpoints are plain `def` functions that FastAPI runs in its thread pool.

## Roadmap

- [x] Evals: transcripts with expected CRM state, 3 runs per case, failure injection
- [x] HubSpot error handling: error details in tool errors, `429` retries with a cap, timeout policy
- [x] FastAPI backend + Next.js UI that shows each agent step live (SSE)
- [x] Dockerfile for the API
- [ ] Cancel a running agent when the page is closed
- [ ] Generate the UI's TypeScript types from the API's OpenAPI schema
- [ ] Harder eval cases: relative dates ("in two weeks"), phone numbers without a country code
