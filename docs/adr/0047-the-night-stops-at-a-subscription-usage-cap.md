# ADR 0047 — The night stops at a subscription usage cap

- Status: accepted
- Date: 2026-12-09
- Amends: [ADR 0013](0013-wall-clock-spend-budget.md) (wall clock was the only enforced budget) ·
  [ADR 0003](0003-subscription-safe-execution.md) (where the usage reading lives)
- Touches: [ADR 0044](0044-claude-only-opus-works-a-review-model-reviews.md) (the launcher's quota check)

## Context

ADR 0013 chose wall clock as the only enforced budget, because no usage signal worked the same for
every CLI. ADR 0044 added `NIGHTSHIFT_QUOTA_CMD`, which the launcher asks once before the night. A
night that starts at 60 % of the week can still spend the rest of it; the wall clock does not see
that.

`claude -p --output-format json` returns the result object only; the night's raw outputs of
2026-11-19 to 2026-11-21 hold no `rate_limit_event`. Its utilization field is optional where it
appears at all. The host, though, can read the subscription's utilization directly, as the operator's
quota check already does. ADR 0003 put a `budget_remaining()` into the adapter; ADR 0031 kept
account usage out of nightshift. Both point to the host as the reader.

## Decision

**A rulebook cap in percent, read through a host command, checked where the wall clock is.**

- `limits.max_usage_percent` (1–100, empty = no cap); `NIGHTSHIFT_MAX_USAGE_PERCENT`, when set,
  wins, and set empty switches the cap off.
- `NIGHTSHIFT_USAGE_CMD` prints the used percentage (0–100) of the window the host protects as its
  first stdout line, a number with an optional `%`. It gets the night's adapter in
  `NIGHTSHIFT_AGENT`, a closed stdin and `NIGHTSHIFT_USAGE_TIMEOUT` seconds (default 60). The host
  decides which window counts, for example the higher of the five-hour and the seven-day window.
- Both budgets are checked before each verify call, each pass, each repo, each fix and each further
  fix round. These checks are new for the wall clock too: before them, a spent budget still let every
  remaining repo of the pass run Recon and Explore, and a running item all its fix rounds. A fix
  stopped this way is recorded as `stage-failed`: unlatched, so a later night retries it. A night
  the usage cap stopped skips the branch advice and says so in the digest; a wall-clock stop keeps
  it.
- The command runs at most once per `NIGHTSHIFT_USAGE_INTERVAL` seconds (default 360), counted from
  its return. The usage endpoint behind the operator's reader is documented to refuse calls closer
  than five minutes; the retry delay waits past that window too.
- A reading at or above the cap, rounded up to a whole percent, stops the night with
  `stop_reason=budget`. A read that fails, hangs or prints no number is retried once after
  `NIGHTSHIFT_USAGE_RETRY_DELAY` seconds (default 330); a second failure stops the night too: under a
  cap, unknown usage is no licence to start the next stage. The command's first stderr line goes to
  the log.
- A cap without a command, or an interval that is not whole seconds, refuses the night with exit 2
  before any agent call.
- Log and digest name which budget stopped the night and the reading.

## Consequences

- The wall clock stays the second budget; either one stops the night.
- A stage in flight finishes, and a reading is up to one interval old. The reading can therefore pass
  the cap by what the stages of one interval spend; the cap needs that much headroom.
- A broken usage command stops nights with a visible digest line; the launcher's quota check, which
  goes on failure, stays as it is.
- nightshift holds no credentials and calls no usage endpoint itself.

Regression coverage: `tests/test-usage-budget.sh`, `tests/test-spend-budget.sh`.
