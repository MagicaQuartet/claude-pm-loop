---
name: reviewing-prs
description: Use when reviewing a PR in a pm-loop-managed project — severity ladder, review tiers, comment format, and the per-org rubrics.
---

# Reviewing PRs

Single source of review truth for this project. Each review org applies its own section below; the PM consolidates findings across orgs. Read the profile's `## Project` constraints first — a production-grade service weights security, data integrity, and compliance first.

The implementer does a *basic* self-check while building, and `pr-reviewer` does *basic* detection; **deep** security and compliance verification belong to the dedicated orgs.

## Severity ladder

Every finding carries exactly one severity. Use these definitions across all orgs so the PM can union and reconcile consistently:

- **blocker** — ships a real defect or risk: a security/access-control hole, data corruption or loss, a miscalculation in a profile-named sensitive flow, a crash on a normal path, or a compliance violation that exposes the service. Must be fixed before merge.
- **major** — a correctness or convention defect that is wrong but not catastrophic: a mishandled edge case, missing error handling on a fallible path, a missing required test (see Tests), or a meaningful spec deviation. Should be fixed before merge.
- **minor** — a low-impact issue: a narrow edge case, weak naming, light duplication, an incomplete-but-not-wrong test. Fix now or defer to a follow-up issue.
- **nit** — style/polish with no behavioral impact; non-blocking.

**Disagreement resolves to the higher severity** when reviewers (or orgs) rate the same finding differently — unless the PM documents why the lower rating wins. The PM records the resolved severity in the run doc.

**The PM may not unilaterally downgrade a security- or compliance-org finding.** A finding the **security or compliance org** rated blocker or major cannot be reclassified below "major" without that org's recorded concurrence in the run doc. (Other downgrades follow the disagreement rule above.) A **Tier-1 dark-pattern finding** (deceptive/illegal — see `product-ethics.md`) carries the same protection: not reclassified below major without the raising org's recorded concurrence.

## Review tiers (which orgs run, and how many)

Mechanical, not "PM-sized by feel" — the PM derives each org's count from the profile, never from memory.

**Baseline (no risk class matches the diff): 2 code-reviewers, 1 security reviewer, compliance per the profile's `## Compliance` mode.**

**Each risk class in the profile's `## Risk classes` that matches the diff applies its declared scaling on top of the baseline.** A class matches on **either** of two independent signals — a changed path against its glob, OR one of its keywords appearing in the diff content — path and keyword are equally sufficient; don't require both. When more than one class matches, take the highest reviewer count and the most-permissive yes for each yes/no dimension (a `security yes` or `compliance yes` from any matching class wins).

**"Docs-only PR"** — a PR confined to prose docs with no code, dependency, or config changes — gets a carve-out: **1 code-reviewer**, and **security may skip** (both recorded in the run doc with why). **Caveat:** this never applies to *operational* docs — any in-repo copies of loop-governing docs, everything under `.claude/pm/`, and the profile's own operational-docs globs (declared under `## Risk classes`) — a change there is never "docs-only": it keeps **≥2 code-reviewers** and **≥1 narrowly-scoped security reviewer** (scope: "did this change remove or weaken security-relevant guidance?"), because a single reviewer on a self-referential process change can miss what a second one catches.

**Light tier (small no-risk diffs).** A PR runs at the light tier only when ALL hold (record the tier and the measured numbers in the run doc): no risk class matches the diff (neither path nor keyword signal); the diff is **≤ 50 changed lines** (additions + deletions) across **≤ 3 files**; it touches no dependency manifest, schema/migration, auth/authz code, or CI/tool config; and the operational-docs caveat above does not apply (that caveat always wins). Staffing: **1 code-reviewer** (full rubric, including basic security detection), **security may skip** (recorded with why), compliance per the profile's `## Compliance` mode. **Escalation:** if the single reviewer files any blocker or major, or judges the light-tier criteria misapplied, the PM re-runs the review at baseline and records it. A profile may disable the tier with a `Light tier: off` line under `## Risk classes` (default: on).

When in doubt, scale **up**: an unnecessary reviewer is cheap, a missed class of defect is not.

## Re-review scope

After an address round, re-review is decided by **what was addressed**, not by where the delta lands — a fix to a risk-class PR necessarily touches that class's paths, so "the delta touches a risk class" alone says nothing. The delta is `git diff <reviewed-sha>..<new-head>`. The PM applies these rows and records the choice and the row(s) that fired in the run doc:

1. **Full re-review at the recomputed tier** — if the delta **newly matches a risk class the PR has not yet been reviewed at** — neither at its initial review (the PM records those classes in the run doc) nor in an earlier full re-review — by path or keyword; the keyword scan ignores `.claude/pm/**` content, since knowledge entries quote other classes' terms. A delta touching an already-reviewed class is *not* this row. When row 1 fires, skip rows 2–4; the full re-review names a designated runner, like an initial round.
2. **Delta review by one reviewer per org that raised an addressed blocker or major.**
3. **Delta review by one code reviewer** — if the delta exceeds the light-tier size limits (> 50 changed lines or > 3 files), touches files outside the dispatched scope (the addressed findings' files and their tests), or touches `.claude/pm/**` or another path in the profile's operational-docs globs (knowledge folded into the round, or a loop-governing doc). Operational docs are not a risk class, so they never fire row 1, but they always get this reviewer, whose mandate adds the operational-docs check: "does this remove or weaken security-relevant guidance?", plus a check that each knowledge pointer resolves.
4. **No re-review** — when neither row 2 nor row 3 holds (only minors/nits addressed, small, in scope). The PM confirms from the implementer's return that every actionable finding is `done` and the gate passed, and records `re-review: skipped (minor/nit-only)`. A finding returned `not-done` stays open: carry it into the next round's task doc, or, at the round cap, apply the cap rules (blockers/majors escalate; minors/nits may defer). The PM runs no address round at all for a minor/nit-only review result, so this row is reached only when the human asked to "fix the minors now".

**Base merge-in.** When the PM updates a PR by merging its base branch in, `<reviewed-sha>..<new-head>` would include other PRs' already-reviewed code. The delta is instead every commit on the PR's own line since the last reviewed head, `git log --first-parent <reviewed-sha>..<new-head>`: for the base merge commit, only its conflict resolution, `git show --remerge-diff <merge-commit>` (git ≥ 2.36); for any other commit, before or after it, that commit's own diff. If the merge commit is the only one and its remerge diff is empty, there is no re-review — the re-run gate is the evidence. Otherwise one code reviewer delta-reviews it with row 3's mandate, and row 1 is evaluated on that delta only. A base merge-in is not an address round and does not count toward the round cap.

Rows 2 and 3 combine: the reviewer set is their union, de-duplicated (a code reviewer required by both counts once).

**Delta-review mandate** (passed in the dispatch, with the address task doc's path): verify each addressed finding's resolution; review only the delta's lines; file nothing outside the delta unless it is a blocker. Running follows the delta rule in *Reading the diff at the right ref*. A skipped re-review still counts as a round for the round cap; "blockers and majors never auto-pass" is unchanged.

## Lens assignment

When the tier yields **N ≥ 2 code-reviewers**, the PM assigns reviewer *i* lens *i* from this ordered list (cycling when N > 4) and passes the lens in the dispatch prompt:

1. correctness & edge cases
2. API contracts & cross-module consistency
3. test adequacy & spec fidelity
4. maintainability & conventions

A lens is a **lead emphasis, not blinders**: the full rubric still applies to every reviewer, and out-of-lens findings carry equal weight and equal reporting obligation. The PM records the lens map in the run doc.

## Adversarial pass

Mechanical, not discretionary. Run **one** adversarial pass — at most one per review round — when either trigger holds:

- **(a)** the initial review round of a PR whose tier yields **≥ 3 code-reviewers**;
- **(b)** a **blocker** finding on which orgs disagree about severity, or which the PM proposes to downgrade — the pass runs before the severity is resolved (consistent with the no-unilateral-downgrade rule in the Severity ladder).

The pass is one `pr-reviewer` instance dispatched with the consolidated top findings and the mandate: *refute or confirm each, and hunt for what every reviewer missed.* Its findings join the union under the normal severity ladder.

## Code review

Applied by the code-review org (`pr-reviewer`, run at the count the Review tiers section above derives from the profile). Full rubric: `code-review.md`.

## Security (deep)

Applied by the security org (`security-reviewer`). Full rubric: `security.md`.

## Compliance

Applied by the compliance org (`compliance-reviewer`), dispatched per the profile's `## Compliance` mode. Full rubric: `compliance.md`.

## Product ethics

Applied by the code-review org (`pr-reviewer`), **always** — explicitly **not** gated by the profile's `## Compliance` mode, so `Compliance: off` never removes it. It is **trigger-gated**: every review runs a cheap signal scan — does the diff add or change user-facing copy, consent, defaults, or flows? On a **miss**, record a one-line skip and read no further; on a **hit**, read the doctrine and apply it. Full taxonomy, the boundary test, the two-tier response, and severity mapping: `product-ethics.md`.

## Comment output

Post findings as one PR comment in English, closing with the `🤖 Written with [Claude Code](https://claude.ai/code)` attribution line, in exactly this shape:

```
**Verdict:** clean | changes-requested (<n>): <b> blocker, <M> major, <m> minor, <k> nit
**Checked:** <one line: what you verified; the gate result if you are the designated runner>
### <id> (<severity>): <one-line title>
**Where:** <file:line>
<≤ 3 sentences: what is wrong and why it matters>
**Fix:** <≤ 2 sentences>
```

- **Every finding carries a Fix: line** saying what to change; a blocker or major may use up to ~5 lines. There are no separate fix-prompt blocks — nothing downstream reads comments (the PM carries each fix to the implementer), so extra fix text is output nobody consumes.
- **Bounded:** at most ~120 words per finding; at most one line on what you checked; no verification narrative, no restating the diff. A clean review is ≤ 150 words.
- **Return to the PM:** the verdict line, then one line per finding — `<id> (<severity>) <file:line> — <title> — Fix: <text> — thread <comment/thread id>` — so the PM can build the address task doc without reading posted comments. On a delta review, start the list with one line per addressed finding: `<id>: resolved` or `<id>: not-resolved (<why>)`.

## Reading the diff at the right ref

**A review subagent's on-disk working tree may be checked out on the base branch, NOT the PR branch** — a naive `Read` of a changed file then shows pre-PR content, and you can conclude a change is missing when it's actually on the PR head. Before drawing conclusions, read changed files at the PR ref: `git show origin/<branch>:<path>` (or `git diff origin/<base>...origin/<branch>`). Confirm with `gh pr view <n> --json headRefOid`. Reading needs no worktree; create a PR-head worktree only when a rule below lets you run something.

**Running things — one designated runner, everyone else targeted.** Runs find real defects (cross-platform failures, behavior only visible on a built artifact, load-sensitive tests), but several reviewers each running the same suite is pure duplication. So:

- **Designated runner (initial review round, or a row-1 full re-review):** exactly one reviewer — the lens-1 code reviewer, or the single code reviewer at the light or docs-only tier, as the PM names in the dispatch — runs the profile's full `## Quality gate` once, at the PR head, in a temporary detached worktree (`git worktree add --detach <tmp> <head-sha>` — the implementer's worktree holds the PR branch), removed afterwards (`git worktree remove --force <tmp>`). A failing blocking item is a **blocker** finding; the result goes on the comment's one "checked" line.
- **Everyone else:** run only the **targeted** commands needed to reproduce or confirm a specific suspected defect — a single test, a repro script, a build of the artifact the defect lives in — and say so in that finding. Never the full suite or gate for general assurance.
- **Delta reviews (re-review rounds):** targeted runs only, and only to confirm a blocker or major fix. The evidence that the gate passed is the implementer's Quality gate line in the PR body for the new head, plus `gh pr checks <n>` where CI exists.

## Existing comments (pre-existing threads at the initial review)

At the **initial** review, when a PR already carries review comments from humans or third-party tools, assessing each one's legitimacy is part of the review. Delta reviews skip this section — they work from the address task doc and never read prior review comments; the address implementer replies to and resolves the threads it fixes. **Every assessed comment thread must end resolved** — never leave an assessed thread open:

- **Change needed:** the comment flows into the consolidated fix list; once the fix is pushed, reply on that thread with what was changed, then resolve it. The implementer that applies the fix owns this.
- **Change not needed:** reply with the concrete reason it isn't warranted, then resolve it. The reviewer that judged it owns this.

Resolve a thread via GitHub's "Resolve conversation" (`gh api graphql` `resolveReviewThread`). Replies follow the same comment format above.

**Only inline review-thread comments are resolvable.** Diff-anchored comments (`gh api …/pulls/<n>/comments`) can be resolved; conversation/issue-level comments (`…/issues/<n>/comments`) are **reply-only** — for those, "end resolved" means reply-with-outcome, since there is no thread to resolve. Don't try to `resolveReviewThread` a conversation comment.

## Approval

When **all** review orgs have completed and their findings are addressed, the PM records review completion. This is **distinct from the human merge gate** — completion ≠ permission to merge; merging into the base branch still requires explicit human approval. **If the reviewing account is the PR author, `gh pr review <n> --approve` fails** (`Can not approve your own pull request`) — record completion with `gh pr review <n> --comment -F <file>` carrying a structured "✅ PM review complete — recommended for merge" summary instead (a plain comment carries no APPROVE/CHANGES_REQUESTED state, so GitHub allows it on your own PR).
