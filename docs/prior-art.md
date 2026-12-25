# Prior art — adopt vs. build

Survey done 2026-07-08 (LLM web research). Scored against the 7 requirements below. Updated
2026-12-09 from a market review of 2026-11-25 and a web check on 2026-12-09; see
[Update 2026-12](#update-2026-12). The July sections are kept as written and marked where
superseded; only the Routines table row was rescored in place.

What nightshift took from these tools, and what else shaped it: [influences.md](influences.md).

## The 7 requirements

1. Runs unattended on a schedule (nightly), no human watching.
2. Works across **multiple** repos and **self-selects** what to work on.
3. Persistent **memory/ledger** to avoid repeating work.
4. **Configurable rules/policy** (allowed repos, tools, limits, prohibitions).
5. Both **reviews and fixes** — fixes as test-gated draft PRs, no auto-merge.
6. **Budget-aware** — uses a subscription/quota window and stops.
7. **Self-hostable**, uses your own subscription/key (not per-seat SaaS).

## Update 2026-12

Sources for this section are web search summaries read on 2026-12-09, not full pages, plus a market
review by another agent on 2026-11-25; claims carry their source. Multi-repo self-selection and a
findings ledger were not checked for any of the tools below.

- **Claude Code Routines** (formerly scheduled tasks): runs draw on the Claude subscription's usage
  limits, not separate billing; they run on Anthropic's cloud, or on an organization's self-hosted
  environment when routed there. Plans: Pro, Max, Team and Enterprise with Claude Code on the web
  enabled (one docs version also lists Ultra); Team and Enterprise owners can turn them off. So
  requirement #6 no longer fails; #7 is met only partly: whether an individual plan can run them on
  its own machine was not confirmed. Docs: <https://code.claude.com/docs/en/routines>,
  <https://code.claude.com/docs/en/web-scheduled-tasks>. In July this row scored ✗ on #6 (API
  tokens) and ✗ on #7 (Anthropic cloud only).
- **Codex Automations** run Codex tasks on a schedule, in the local project or a new worktree;
  project-scoped automations need the app running and the project on disk. Billing, review and pull
  requests were not checked. Docs: <https://developers.openai.com/codex/app/automations>.
- **marcus/nightshift** (<https://github.com/marcus/nightshift>, Go CLI) has the same name. Its page
  describes maintenance checks run while you are away (dead code, documentation drift, test gaps,
  security) and optionally reading GitHub issues labeled `nightshift`. A third-party listing says it
  spends leftover Claude or Codex budget, opens pull requests and is MIT-licensed. The market review
  counted 1,082 stars on 2026-11-25 (not rechecked). Other projects use the name too
  (klefix/nightshift, Shaurya-Sethi/nightshift, orwa-mahmoud/nightshift).
- **Kōan** has two repositories, <https://github.com/Anantys/koan> and toddr-bot/koan; which one is
  canonical is not confirmed. The toddr-bot page says it turns idle Claude Max quota into code
  reviews, bug fixes and strategic insights; the Anantys page says it uses paid coding quota
  off-hours. An Anantys case study describes pull request reviews with a verdict and ranked
  problems, and a daily production bug sweep that opens issues.

The market review concluded that Routines and Codex Automations offer the scheduled core as a
product. The sources above confirm scheduled, subscription-paid runs for Routines and scheduled runs
for Codex Automations; parity with nightshift's multi-repo selection, ledger and test-gated fixes
was not checked. The review named as rare in nightshift: "the test gate in bwrap with egress proxy,
the findings ledger and harvest/survival" (see [ADR 0026](adr/0026-the-ship-gate-runs-in-a-sandbox.md),
[ADR 0028](adr/0028-gate-egress-goes-through-a-vetting-proxy.md),
[ADR 0014](adr/0014-finding-identity-and-lifecycle.md),
[ADR 0043](adr/0043-merged-fixes-are-measured-after-thirty-days.md)). Whether marcus/nightshift and
Kōan keep a comparable ledger was not checked.

Open, and the curator's decision: positioning and, if published, the name.

## Bottom line (2026-07)

> Superseded in part by [Update 2026-12](#update-2026-12): Routines no longer fail #6 and only
> partly fail #7 (subscription limits; an organization's own environment). The market review
> concluded that scheduled agents exist as products (Routines, Codex Automations); open-source
> projects with a similar aim exist (marcus/nightshift, Kōan); parity was not checked. The
> paragraph below, including "exists nowhere as one product", is the July view.

**No off-the-shelf, self-hostable product covers all 7.** The architecturally closest *complete*
thing is Anthropic's **Claude Code Routines** — but it runs in Anthropic's cloud, is Research
Preview, and bills via API tokens, failing #6 and #7. In the self-hosted camp, two patterns hit
~5/7: **Aeon** (a GitHub-Actions "agent OS") and the **Ralph-loop** DIY family. The specific
combination — autonomous multi-repo **self-prioritization** + a ledger against duplicate work +
policy + review *and* fix + quota-window budget — exists nowhere as one product. **That is our gap.**

## Tools by group

### 1. Self-hostable autonomous agent "operating systems" (closest to the concept)
- **Aeon** — <https://github.com/aaronjmars/aeon> — MIT. Fork + YAML + GitHub Actions cron; state in
  `memory/MEMORY.md` (skills `memory-flush`/`reflect`/`goal-tracker`); policy via `STRATEGY.md` +
  self-hosted "Fleet Watcher" ALLOW/BLOCK with per-skill caps; dev skills (pr-review, issue-triage,
  code-health, repo-scanner, cost/spend-monitor); fix via labeling an issue `ai-build`. Auth via
  Pro/Max sub or key. **Gaps:** fixing is issue-*triggered*, not self-prioritizing across repos;
  generic background-agent bloat + a crypto-token (AEON) affiliation to strip out.
- **oss-autopilot** — <https://github.com/costajohnt/oss-autopilot> — hits the rarest requirement:
  cross-repo **self-prioritization**. Repo score 1–10 (merge/close history, recency, maintainer
  responsiveness), `minRepoScoreThreshold` cutoff, anti-LLM-policy skip (scans CONTRIBUTING/README).
  Headless cron; CLI + MCP + Claude Code plugin; private repos ok. **Gaps:** aimed at OSS
  *contribution*, not tending your own repos; drafts only (human-approval gate); GitHub-only. Great
  template for "ledger + multi-repo discovery + scoring".
- **nodeglobal/agents** — <https://github.com/nodeglobal/agents> — self-hosted, Claude-Code-based,
  multi-project `config.yaml`, **SQLite** memory, weekly self-improvement, isolated worktrees,
  validator agent (0–100 + retry). **Gap:** task-submission + approval gate; no nightly self-select.

### 2. Budget/safety wrappers (requirement #6 as a ready module)
- **MartinLoop** — <https://martinloop.com> · <https://github.com/Keesan12/martin-loop> — Apache-2.0.
  Wraps any agent run with a hard $ budget cap (real-time spend, stop before cap), smart-exit on
  diminishing returns, verifier gate (`--verify "pnpm test"`), rollback, receipts. Wraps
  Claude/Codex/Cursor. **Gap:** single-run; no scheduler/multi-repo/ledger. Ideal as a budget+test
  gate module.

### 3. DIY overnight loops (the pattern we'll likely reuse)
- **Ralph-loop** (Geoffrey Huntley) + impls: <https://github.com/frankbria/ralph-claude-code>, `dex`,
  `ralph-orchestrator`. A recursive loop where the agent re-reads a prompt file each iteration and
  uses the **filesystem/git/TODO file as memory** (fresh context per iteration). Anthropic documents
  this for long-running work (progress file, test oracle, CLAUDE.md rules the agent updates). One
  tool in the `ralph-loop` topic is nearly single-repo nightshift: works a GitHub issue backlog
  overnight with Claude Code, hands you a branch in the morning, never pushes/PRs — on your sub quota.

### 4. AI review/auto-fix bots (strong at review+fix, weak elsewhere — all PR/issue-*triggered*)
- **Qodo Merge / PR-Agent** — <https://github.com/qodo-ai/pr-agent> — most interesting: open source,
  self-hostable with your own keys (even local via Ollama), per-repo `.pr_agent.toml`, multi-agent
  (bug/security/quality/coverage). **Gap:** PR-triggered; no scheduler/ledger/multi-repo self-select.
- **CodeRabbit** — SaaS; self-host only Enterprise (~$15k/mo). Effectively out for self-host.
- **Greptile** — $30/seat; self-host only Enterprise; PR-triggered.
- **Cursor BugBot** — GitHub-only SaaS; Autofix spawns a cloud agent that patches in-PR. PR-triggered.
- **Ellipsis** — SaaS, reviews every commit, can open a side-PR with fixes. PR-triggered.
- **Sweep** — <https://github.com/sweepai/sweep> — Apache-2.0, self-hostable; issue → PR. Single-repo.
- **Sourcery / Bito / Codacy / SonarQube** — similar (seat SaaS or narrow).

### 5. Autonomous coding agents (task-driven, not scheduled self-selecting)
- **OpenHands** — <https://github.com/All-Hands-AI/OpenHands> — OSS, headless-capable, self-host.
  Per-task; no nightshift scheduler/ledger.
- **Aider** (OSS CLI, scriptable, single-task); **Devin** (SaaS, per-ACU); **SWE-agent** (research,
  one issue/run).
- **Copilot Coding Agent / Codex Cloud / Google Jules / Kiro** — mostly cloud/managed, sub-per-plan,
  not self-host/own-key. Notable: **Codex** CLI `/goal` loops until self-evaluated done or the token
  **budget** is spent (Apache-2.0); **Kiro** can coordinate multiple repos on a schedule (managed).

### 6. Scheduled PR bots as a pattern (req 1+2+4, but no LLM fixing)
- **Renovate** — <https://docs.renovatebot.com/self-hosted-configuration/> — the archetype:
  self-host, cron, multi-repo autodiscover, very rule-heavy (`minimumReleaseAge`, …), opens PRs.
  **Gap:** dependency updates only. Perfect *model* for "scheduled + multi-repo + policy + PR".

## Comparison table

> Rows marked (2026-12) come from the update; the Routines row was rescored then in columns 6 and 7 only. Other rows are as
> of 2026-07.

Legend: ✓ yes · ◐ partial · ✗ no · ? not checked

| Tool | 1 Scheduled | 2 Multi-repo + self-select | 3 Ledger | 4 Policy | 5 Review **&** fix (draft-PR) | 6 Budget | 7 Self-host + own sub/key |
|---|---|---|---|---|---|---|---|
| **Claude Code Routines** (2026-12) | ✓ cron | ◐ multi, no self-select | ◐ per routine | ◐ prompt scope | ✓ review + PR | ✓ subscription limits | ◐ Anthropic cloud or own environment |
| **Codex Automations** (2026-12) | ✓ schedule | ? | ? | ? | ? runs in a worktree | ? | ◐ app must run locally |
| **marcus/nightshift** (2026-12) | ◐ while you're away | ? | ? | ? | ◐ checks; PRs per third party | ◐ leftover budget per third party | ✓ CLI (MIT per third party) |
| **Kōan** (2026-12) | ◐ off-hours; daily sweep per case study | ? | ? | ? | ◐ PR reviews, issues (case study) | ◐ idle Max quota | ✓ native or Docker |
| **Aeon** | ✓ GH-Actions cron | ◐ cross-repo, issue-triggered | ✓ MEMORY.md | ✓ STRATEGY.md + ALLOW/BLOCK | ◐ review ✓, fix via `ai-build` label | ◐ cost/spend-monitor | ✓ MIT, Pro/Max or key |
| **oss-autopilot** | ✓ headless cron | ✓ discovery + repo scoring | ✓ state + history | ✓ score threshold + anti-LLM skip | ◐ drafts, posts after approval | ◐ rate-limit aware | ✓ plugin/CLI, gh auth |
| **nodeglobal/agents** | ◐ task-submit | ◐ multi-project, no self-select | ✓ SQLite | ◐ config + validator | ◐ builds, approval gate | ✗ | ✓ self-host, key |
| **MartinLoop** | ✗ (wrapper) | ✗ | ◐ receipts | ◐ stop/verify | ◐ verifier + rollback | ✓ hard $ cap + smart-exit | ✓ Apache-2.0, BYO-agent |
| **Ralph-loop (DIY)** | ◐ you build cron | ◐ you build self-select | ✓ fs/git/TODO | ◐ CLAUDE.md rules | ◐ you build PR gate | ◐ via `claude -p` window | ✓ full, `claude -p` |
| **Qodo Merge / PR-Agent** | ✗ PR-triggered | ✗ single-PR | ✗ | ✓ .pr_agent.toml | ✓ review + /improve | ✗ | ✓ self-host, own keys |
| **CodeRabbit** | ✗ PR-triggered | ✗ | ◐ learns | ✓ rules | ◐ review + suggest | ✗ seat | ✗ (self-host $15k/mo) |
| **Greptile** | ✗ PR-triggered | ✗ | ◐ learns | ✓ custom rules + API | ◐ review + fix-suggest | ✗ seat | ◐ Enterprise self-host |
| **Cursor BugBot** | ✗ PR-triggered | ✗ | ◐ learned rules | ✓ BUGBOT.md | ✓ review + autofix-PR | ✗ usage | ✗ SaaS, GitHub-only |
| **Sweep** | ✗ issue-triggered | ✗ single-repo | ◐ vector index | ◐ | ✓ issue→fix-PR | ✗ | ✓ Apache-2.0, self-host |
| **OpenHands** | ✗ task | ✗ | ◐ | ◐ | ✓ generates fixes | ✗ | ✓ self-host, own keys |
| **Renovate** | ✓ cron | ✓ autodiscover (deps only) | ◐ dep dashboard | ✓ very granular | ✗ dep bumps only | n/a | ✓ self-host |
| **Copilot Agent / Kiro / Codex Cloud** | ◐/✓ | ◐ Kiro multi-repo | ◐ | ◐ | ✓ issue→draft-PR | ◐ Codex `/goal` budget | ✗ managed/sub-per-plan |

## Verdict

> 2026-07. Superseded in part by [Update 2026-12](#update-2026-12): Routines no longer fail #6
> and only partly fail #7; the newer scheduled tools in the update were not scored against this
> verdict.

**Nothing off-the-shelf fits** (self-hosted, own sub, autonomous nightly, across your own repos,
with ledger + policy). Each tool fails at least one hard requirement:

- Review/fix *quality* is solved (Qodo/PR-Agent self-hosted, Sweep, OpenHands) — but all are
  **event-triggered**; none self-selects work across repos overnight.
- The *scheduler + cross-repo + memory + policy* frame is solved (Aeon, oss-autopilot, Renovate
  pattern) — but none autonomously *fixes your own repos with test-gated draft PRs*.
- The *budget gate* is solved (MartinLoop, Codex `/goal`) — but isolated.

### Decision: build the brain, borrow the body
Do **not** build from scratch. Combine three existing pieces and write only the orchestration brain:

1. **Runtime + subscription use:** `claude -p` headless (first-party, ToS-safe) in the **Ralph-loop
   pattern** — filesystem/git as ledger substrate, `CLAUDE.md`/`AGENTS.md` as rulebook. Reference
   architecture: Aeon's GH-Actions cron.
2. **Budget/test gate:** **MartinLoop** as the wrapper (`--budget`, `--verify`) for #5 + #6.
3. **Multi-repo discovery + scoring + ledger:** adapt **oss-autopilot**'s heuristics (repo score,
   threshold, "what's due") to *your own* repos.

**The unfilled core — what nightshift builds — is the middle layer: cross-repo self-prioritization
with a dedicated ledger** (a + b). Requirements c/d/e are largely off-the-shelf (MartinLoop +
CLAUDE.md + branch protection). Every review bot (PR-triggered) and every coding agent (task-driven)
skips exactly the self-prioritization + ledger. **If we build, build that; borrow the rest.**

### ToS constraint (affects design)
Anthropic actively shut down third-party tools that tapped the subscription quota outside Claude
Code in 2026. Keep `claude -p` as the execution layer and respect the 5h/weekly windows (usage
trackers: `ccusage`, `claude-token-lens`). Do **not** put the subscription token into a custom API
wrapper — that is the move that gets broken. See [ADR 0003](adr/0003-subscription-safe-execution.md).
