# claude-pm-loop

A Claude Code plugin that runs a supervised, multi-agent PM loop against your
project: **scope → design (gated) → implement → review → address →
human-approved merge.** One command drives the whole thing; five config-driven
subagent roles do the work.

The loop reads everything it needs to know about *your* project from a single
committed profile (`.claude/pm/profile.md`) — VCS conventions, quality-gate
commands, risk classes, compliance mode — so the plugin itself stays
project-agnostic. An `implementer` turns one issue into a PR; a `pr-reviewer`,
`security-reviewer`, and `compliance-reviewer` review it in parallel, sized by
your profile's risk classes; a `product-planner` can propose work when you
don't already have a task in mind. A continuous **knowledge loop** lets every
subagent surface durable findings (invariants, gotchas, decisions, domain
facts) that the PM triages into your repo's own knowledge base, so the team's
know-how compounds run over run instead of evaporating. The only fixed human
checkpoint is the **merge gate** (the PM also always asks before
destructive/irreversible operations and production/infra changes): the PM
asks before every squash-merge into your base branch and never merges
without an explicit go. (This plugin was extracted from a production
project's in-repo multi-agent setup.)

## Prerequisites

- [Claude Code](https://claude.com/claude-code)
- A GitHub repository, with `gh` installed and authenticated (`gh auth login`)
  — v1 supports GitHub only.

## Install

Add the marketplace, then install the plugin from it:

```
/plugin marketplace add MagicaQuartet/claude-pm-loop   # private repo (needs gh/SSH auth)
/plugin marketplace add /path/to/claude-pm-loop        # or a local clone
/plugin install pm-loop@claude-pm-loop
```

Depending on context the commands may surface under their fully-qualified
names — `/pm-loop:pm-loop` and `/pm-loop:pm-loop-init` (plugin:command); in
headless (`claude -p`) use the fully-qualified form.

### Using on another device

Plugin installs are per-user and machine-global, not per-project: once
installed, every project you open on that machine gets `/pm-loop` and
`/pm-loop-init`. Installed plugins are cached under `~/.claude/plugins/`, so
there's no network fetch on every session — only on install/update.

On a new machine, there's nothing project-specific to carry over: authenticate
(`gh auth login`, or set up an SSH key if you're using the private-repo form)
and run the same two commands above.

## Quick start

1. In a repo you want the loop to manage, run `/pm-loop-init`. It reads
   whatever signal it can find (`CLAUDE.md`/`README`, `git remote -v`, the
   default branch, build/test manifests) to pre-fill defaults, interviews you
   for what it can't infer (quality-gate commands, risk classes, compliance
   mode and domains, base branch if ambiguous), and scaffolds
   `.claude/pm/`: the filled `profile.md`, the knowledge-base skeleton
   (`knowledge/invariants/`, `knowledge/gotchas/`, `knowledge/decisions.md`,
   `knowledge/domain/`, `knowledge/team-learnings.md`), `findings/index.md`,
   and `rubric/` stubs — `code-review`, `security`, `compliance`, and the
   `product-ethics` doctrine extension. It never overwrites an existing file
   — re-running is a safe no-op that just reports state.
2. Commit the scaffold (everything under `.claude/pm/` except `plans/`, which
   is git-ignored — that directory holds ephemeral, resumable run state).
3. Run `/pm-loop "<your task, in natural language>"`.

## The profile

`.claude/pm/profile.md` is the single source of project truth every pm-loop
agent reads first. Ten sections, each required or optional:

| Section | Required? | Purpose |
|---|---|---|
| Project | Required | What the project is, plus hard constraints agents must honor. |
| VCS | Required | Base branch, merge style, branch naming, commit/PR title format. |
| Quality gate | Required | The literal commands an implementer runs before opening a PR. |
| Architecture map | Optional | Structural landmarks (routes, schema, entry points) — empty is valid. |
| Security model | Optional | Where authorization is enforced, or any privileged-connection bypass. |
| Risk classes | Required (list may be empty, but say so) | Named classes of risky change that scale how heavily a PR is reviewed. |
| Compliance | Required | Compliance mode (`full`/`minimal`/`off`) and the domains it covers. |
| Tooling | Required | Issue tracker, issue templates, labels/conventions. |
| Planner research axes | Optional | What the `product-planner` grounds its proposals in. |
| Review diversity | Optional | Per-org reviewer model overrides; absent = every review agent inherits the session model. |

## Deterministic guardrails

The plugin ships a `PreToolUse` hook that watches Bash commands in
pm-loop-managed repos (those with `.claude/pm/profile.md`) and forces a
harness permission prompt — even in accept-edits mode — at the moment a merge
or history-rewriting push actually runs: `gh pr merge`,
`gh api …/pulls/<n>/merge`, or `git push` with
`--force`/`--force-with-lease`/`-f`.

Expect one prompt per merge, *after* your chat-level "go": chat approval is
not machine-verifiable, so the execution-time prompt is the hard gate — the
double confirm is intentional. Caveats: this is defense-in-depth, not a
security boundary — it matches command patterns, and `bypassPermissions`
weakens it. Repos without a pm-loop profile are unaffected; the hook stays
silent there.

## Product-ethics guardrail

The loop never *originates* a dark pattern — the `product-planner` won't propose
one, the `implementer` won't introduce one, and the code-review org detects any
that slip through — and when *you* ask for one, it pushes back and asks you to
reconsider instead of silently complying. The response is two-tier: **deceptive
or illegal** patterns (hidden charges, fake scarcity, forged consent, disguised
ads, obstruction of a legally-required easy exit) are **declined**; **manipulative
but legal** patterns (confirmshaming, nagging, misdirection, mild urgency) are
**sent back** — the pattern named, the user harm and business risk explained, an
honest alternative proposed — and built only on your explicit reconfirmation,
which the loop records as a dated decision.

This guardrail is **always on**: unlike compliance mode, there is no profile
switch to disable it. Legitimate persuasion (a real deadline's countdown, honest
defaults, clear opt-ins, genuine social proof) is not a dark pattern and is not
blocked. Projects **extend, never override** the doctrine with domain-specific
examples and bright lines in `.claude/pm/rubric/product-ethics.md`.

## Measuring a run

`scripts/cost-report.py` shows where a `/pm-loop` run spent its tokens: the
PM's share, each stage × org (implement, review, rereview, address, …) with
its dispatch count, cost share, and average context per call, and how many
review dispatches each PR took per round. Run it from the consumer repo with
the plugin's copy of the script:

```
python3 <plugin-dir>/scripts/cost-report.py              # this repo's latest /pm-loop run
python3 <plugin-dir>/scripts/cost-report.py <session-id> # a specific session
```

It also shows where the time went:

- **`time:`** — active versus idle wall time, counted from the `/pm-loop`
  command; a silence longer than 10 minutes counts as idle. "PM alone" is
  time the PM worked with no subagent running.
  "mid-task" is idle time while a dispatched agent hadn't finished, which
  usually means the computer slept. On a laptop, keep it plugged in with the
  lid open for long runs (on macOS, also run `caffeinate -is`).
- **`compactions:`** — how often each agent type ran out of context and was
  auto-compacted.
- **`wall`** — per stage × org, the wall time during which at least one of the
  row's agents was working.
- **`per PR:`** — each reviewed PR's own busy time (its agents only; the PM is
  excluded and other PRs' agents don't count, so running issues in parallel
  can't flatter it), its review rounds, and its address rounds.
- **`r1`** — round-1 findings as blocker/major/minor/nit, summed across
  reviewers without de-duplication. Informational only; it needs the verdict
  line reviewers write since v0.4.

Units are input-token equivalents under relative price weights (cache read
0.1×, cache write 1.25×, output 5×), not dollars. The script reads only the
local transcripts under `~/.claude/projects/`; their format is Claude
Code-internal, so the report is best-effort and skips records it doesn't
recognize. Attribution relies on the PM's dispatch-description convention
(`commands/pm-loop.md`, Plan docs).

## How updates work

The plugin's version is pinned in `.claude-plugin/plugin.json`; nothing
updates automatically. Pull a new release yourself with:

```
/plugin marketplace update claude-pm-loop
```

`.claude/pm/` belongs to your repo, not the plugin — updates never touch your
profile, knowledge base, or findings. You control if and when to adopt any
schema changes a new plugin version introduces.

For one-step onboarding across a team or across your own devices, commit an
`extraKnownMarketplaces` entry to `.claude/settings.json`:

```json
{
  "extraKnownMarketplaces": {
    "claude-pm-loop": {
      "source": { "source": "github", "repo": "MagicaQuartet/claude-pm-loop" }
    }
  }
}
```

Anyone opening the repo then only needs `/plugin install pm-loop@claude-pm-loop`
— no separate `marketplace add` step.

### Upgrading to v0.4

v0.4 cuts the loop's token and time cost; no profile change is required. What
an existing consumer will notice:

- **One curation PR on the first run** if any knowledge store exceeds the new
  word budgets (`commands/pm-loop.md`, Knowledge §5 — e.g. `profile.md` 1,500,
  `findings/index.md` 800, other store files 2,500). It covers every
  over-budget store at once and goes through normal review and your merge gate.
  It condenses entries, moves superseded decisions to `decisions-archive.md`,
  and never drops a live invariant. Where a store can't fit without losing live
  content, it records an override in the profile's new optional
  `## Knowledge budgets` section.
- **Fewer, smaller reviews:** re-review after a fix round is decided by what
  was fixed (often one delta reviewer, or none for minor/nit-only rounds), one
  designated reviewer runs the test gate, and review comments are shorter.
- **Fresh agents per fix round** in the PR's existing worktree, and gate
  results in each PR body.

### Upgrading to v0.5

v0.5 cuts re-work and waiting; first-round review is unchanged and no profile
change is required. What an existing consumer will notice:

- **A risk memo before non-trivial builds:** a reviewer lists what a review
  would likely catch, and the implementer builds against it. First-round
  reviewers never see it.
- **No fix round for minor findings:** when a review finds only minors and
  nits, they go to one follow-up issue for that PR. Say "fix the minors now" to
  have them fixed before merge.
- **Knowledge PRs:** knowledge from PRs that had no fix round lands in one
  knowledge PR at the end of the run.
- **Issues in parallel:** up to three independent issues are built at once (set
  `Parallel implementers` under the profile's `## Tooling` to change it), and
  PRs that are ready together arrive as one batched merge request.
- **PRs are brought up to date before merge:** if the base branch moved, the
  loop merges it in and re-runs the quality gate. Your go still holds if that
  was conflict-free; otherwise the loop asks again.
- **Sharper memos (v0.5.1):** every check in a risk memo names a test that goes
  through the real call site, and the memo accounts for the findings your
  project keeps repeating.
- **New `cost-report.py` lines:** see [Measuring a run](#measuring-a-run).

## Design docs

The full design rationale, decisions, and milestone history live under
[`docs/specs/`](docs/specs/).
