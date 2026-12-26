# Jobs Copilot production runbook

## Data sources

Jobs are read from PostgreSQL. A request of the app only reaches a provider in one case: a search for a known profession, at Adzuna, once in six hours per profession and place, inside the daily budget.

Everything that needs a decision of the owner is off by default:

| Switch | Default | Turn on only after |
|---|---|---|
| `JOB_BOARDS_ENABLED` | 0 | the owner's written yes to reading the public career feeds of single employers (see below) |
| `ADZUNA_ENABLED` | 0 | Adzuna's written answers: contact with employers, permanent free use in an app with paid features, saved vacancies behind a login |
| `JOB_IN_APP_APPLY_COUNTRIES` | empty | the changed privacy policy is live. CH also needs the answer of the cantonal labour office (AVG permit); the rules for DE and AT are not verified |

Owner's decision about the employer feeds: **open**. Write date and wording here before the switch is turned on.

Only enable feeds covered by provider terms or employer permission. Do not scrape Jobs.ch, Jobup, LinkedIn, Indeed, or Job-Room.

- **Jooble**: one key per country, 100 requests per UTC day and key: `JOOBLE_API_KEY_CH`, `_DE`, `_AT`. `JOOBLE_API_KEY` counts as the key for DE. Unless `JOOBLE_SHARED_KEY=0` the DE key also asks for countries without a key; its limit is then shared and only places that surely lie in that country are kept. Four syncs a day, page 1 only, the words come from `app/data/job_occupations.json`. `JOOBLE_DAILY_REQUESTS` (default 96) is the limit per key.
- **Adzuna**: `ADZUNA_APP_ID`, `ADZUNA_APP_KEY`, `ADZUNA_DAILY_REQUESTS` (default 100, one budget for the account). Shown only to an app that sends `client=2`, because its rules ask for a label and an open list.
- **Employer boards**: `app/data/job_boards.json` plus `JOB_BOARDS_EXTRA` (`provider:name:tld:country[:key]`). `JOB_BOARDS_OFF=recruitee:name` removes a board with the next sync, for example when an employer asks for it. The older lists `GREENHOUSE_BOARD_TOKENS`, `LEVER_SITES` and `PERSONIO_COMPANIES` still work, behind the same switch.
- **Recruitee** needs a token of each company from 10 February 2027 on (https://docs.recruitee.com/reference/authentication-1): `RECRUITEE_TOKENS=board:token,board:token`. A board without one is not asked from that day on; that is no error.
- **Sweezy employers**: business profile, moderated vacancy, direct candidate chat.

## Release

1. Add provider credentials in Render dashboard. Never commit keys.
2. Deploy backend. Start command runs `alembic upgrade head` before Uvicorn.
3. Open `/admin/jobs`, run manual sync (it ignores the pace, never the budget), and confirm at least one provider reports `healthy` with non-zero items.
4. Search public `/api/v1/jobs/search` with canton and pagination filters.
5. Verify favorite, alert, application tracker, employer moderation, direct chat, report, and push outbox flows with test accounts.
6. Enable APNs only after device-token registration and production certificate checks pass.

## Catalog behavior

- Sync runs every `JOBS_SYNC_INTERVAL_SEC` seconds; minimum 300.
- Every board, and every country of Jooble and Adzuna, is a part with a transaction and a state row of its own (`recruitee:kiddydome`, `jooble:CH`). One that fails harms no other. The row with the plain provider name is the summary.
- Requests are counted in `job_source_budgets`, one row per key, before they go out. HTTP 429 ends the day for that key only. "Used up" is not an error.
- Provider records are upserted by provider ID and deduplicated by canonical URL plus company/title/location fingerprint. The better copy wins: Sweezy, employer board, Adzuna, Jooble.
- `closed` means that somebody knows it: a complete answer of the employer's board no longer has it (an empty answer only counts the second time), or the employer closed it. `expired` means: no longer in our list.
- A vacancy of Jooble or Adzuna expires after `JOBS_STALE_AFTER_HOURS` (at least 72) and only when every word was asked again since it was last seen. If somebody saved it, it stays for 30 days after publishing. An outage expires nothing for 30 days.
- `hidden` and `rejected` are decisions of a moderator. No source brings such a vacancy back.
- Profession, German level, requirements and the way to apply are read from the text (`job_sources/text.py`). After a change of the rules raise `DERIVED_VERSION`; old rows follow, 1,000 per tick.
- The profession gives points in the CV check only when `OCCUPATION_SCORED` is set, and that needs 300 titles labelled by hand in `tests/data/job_titles.json` with 95% right and 80% found.
- Search runs against PostgreSQL and reports `ready`, `stale`, `empty`, or `source_unavailable`.
- Provider errors are visible only in admin source health.

## Applications inside Sweezy

- A CV is at most 3 MB, is stored in `job_application_files` and is only given to the employer of that vacancy, as a download that is not cached. The consent is stored with time and version.
- Deleted together (file, letter, name, phone, contact address): at once on withdrawal, 30 days after a rejection, 180 days after sending, and when the employer's account is gone. This runs even with `JOBS_SYNC_ENABLED=0`.
- The employer is told by e-mail at the confirmed address of the account, at most once per vacancy and hour. The mail holds no personal data. `employer_notified_at` is set only when the mail service has accepted it. Failed ones are repeated and listed under `GET /api/v1/admin/jobs/notices`.

## Monitoring

Alert when:

- enabled provider has two consecutive failures;
- `GET /api/v1/admin/jobs/notices` lists applications older than a day;
- last successful sync is older than twice configured interval;
- active catalog drops by more than 30% in one sync;
- pending employer vacancies or unresolved reports exceed moderation SLA;
- push outbox failures increase;
- search returns `source_unavailable`.

Metrics to track: active jobs by source/canton, sync duration, inserted/updated/expired counts, searches with zero results, alert delivery, match method, saves, applications, interviews, offers, employer response time.

## Recovery

- Provider outage: keep current catalog, mark provider degraded, investigate credentials/rate limits, retry manual sync.
- Bad import: switch the source or the board off; its vacancies expire with the next sync (Jooble after 30 days, or by SQL).
- Migration failure: Render start stops before app boot. Restore latest PostgreSQL backup, fix migration, redeploy. Never downgrade production schema before backup.
- Duplicate or suspicious vacancy: resolve report, close job, block employer if needed, preserve audit data.

## Launch gate

Do not advertise “thousands of jobs” or specific providers until live source-health evidence confirms them. Production launch requires provider permission, non-empty live catalog, Render migration proof, APNs delivery on a physical device, and end-to-end candidate/employer smoke test.
