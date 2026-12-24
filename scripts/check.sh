#!/usr/bin/env bash
# Repo gate: structural checks + zero-coupling audit (spec §12.2).
# Grows with each milestone: append to required=() and add require_heading calls.
set -uo pipefail
cd "$(dirname "$0")/.."
fail=0

# 1. Manifests exist and parse as JSON
for f in .claude-plugin/marketplace.json .claude-plugin/plugin.json hooks/hooks.json; do
  if ! python3 -m json.tool "$f" >/dev/null 2>&1; then
    echo "FAIL: $f missing or invalid JSON"; fail=1
  fi
done

# 2. Required files (append as milestones land)
required=(
  README.md
  hooks/hooks.json
  scripts/merge-gate-hook.sh
  commands/pm-loop.md
  commands/pm-loop-init.md
  templates/profile.md
  templates/knowledge/invariants/README.md
  templates/knowledge/gotchas/README.md
  templates/knowledge/domain/README.md
  templates/knowledge/decisions.md
  templates/knowledge/team-learnings.md
  templates/findings/index.md
  templates/rubric/code-review.md
  templates/rubric/security.md
  templates/rubric/compliance.md
  agents/implementer.md
  agents/pr-reviewer.md
  agents/security-reviewer.md
  agents/compliance-reviewer.md
  agents/product-planner.md
  skills/reviewing-prs/SKILL.md
  skills/reviewing-prs/code-review.md
  skills/reviewing-prs/security.md
  skills/reviewing-prs/compliance.md
  skills/reviewing-prs/product-ethics.md
  templates/rubric/product-ethics.md
  scripts/cost-report.py
)
for f in "${required[@]}"; do
  [ -f "$f" ] || { echo "FAIL: missing required file $f"; fail=1; }
done

# 3. Zero-coupling audit — shipped plugin content must be project-agnostic.
#    docs/ and README.md are exempt (may describe the extraction origin as labeled examples).
pattern='supabase|drizzle|\brls\b|\bbun\b|\bbunx\b|src/app/api|src/db/schema'
if grep -rinE "$pattern" commands agents skills templates 2>/dev/null; then
  echo "FAIL: project-specific token found in plugin content (see above)"; fail=1
fi

# 4. Required headings per doc (append as docs land)
require_heading() { # file, extended-regex
  grep -qE "$2" "$1" 2>/dev/null || { echo "FAIL: $1 missing /$2/"; fail=1; }
}

for h in '^## Project' '^## VCS' '^## Quality gate' '^## Architecture map' '^## Security model' '^## Risk classes' '^## Compliance' '^## Tooling' '^## Planner research axes' '^## Review diversity' '^## Knowledge budgets'; do
  require_heading templates/profile.md "$h"
done

for h in '^## Resume first' '^## Autonomy' '^## Plan docs' '^## Knowledge' '^## Loop' '^## Profile first'; do
  require_heading commands/pm-loop.md "$h"
done

for h in '^## Procedure' '^## Quick setup' '^## Idempotency'; do
  require_heading commands/pm-loop-init.md "$h"
done

for f in agents/implementer.md agents/pr-reviewer.md agents/security-reviewer.md; do
  require_heading "$f" '^\*\*Untrusted content:\*\*'
  require_heading "$f" '^## `## KNOWLEDGE` return block'
done
require_heading agents/implementer.md '^## Address-review mode'
for f in agents/pr-reviewer.md agents/security-reviewer.md; do
  require_heading "$f" '^## Feasibility-triage mode'
done
require_heading agents/pr-reviewer.md '^## Lens assignment'
require_heading agents/compliance-reviewer.md '^## Mode'
require_heading agents/compliance-reviewer.md '^## Feasibility-triage mode'
require_heading agents/product-planner.md '^## Restraint'
require_heading agents/product-planner.md '^## Return-value contract'

for h in '^## Severity ladder' '^## Review tiers' '^## Re-review scope' '^## Lens assignment' '^## Adversarial pass' '^## Product ethics' '^## Comment output' '^## Reading the diff at the right ref' '^## Existing comments' '^## Approval'; do
  require_heading skills/reviewing-prs/SKILL.md "$h"
done

for h in '^## What counts' '^## Two-tier response' '^## For reviewers'; do
  require_heading skills/reviewing-prs/product-ethics.md "$h"
done

# product-ethics doctrine stays lean — every role that reads it pays for its length (spec D29)
if [ -f skills/reviewing-prs/product-ethics.md ]; then
  pe_words=$(wc -w < skills/reviewing-prs/product-ethics.md | tr -d ' ')
  [ "$pe_words" -le 550 ] || { echo "FAIL: product-ethics.md is $pe_words words (budget <=550)"; fail=1; }
else
  echo "FAIL: skills/reviewing-prs/product-ethics.md missing (word-count check)"; fail=1
fi

# 5. Cross-file consistency
# 5a. Loop routes knowledge to every canonical consumer store
for p in '.claude/pm/knowledge/invariants/' '.claude/pm/findings/' '.claude/pm/knowledge/gotchas/' '.claude/pm/knowledge/decisions.md' '.claude/pm/knowledge/domain/' '.claude/pm/plans/' '.claude/pm/profile.md'; do
  grep -qF "$p" commands/pm-loop.md || { echo "FAIL: pm-loop.md does not reference $p"; fail=1; }
done
# 5b. Every agent carries the inlined safety paragraph and KNOWLEDGE contract
for f in agents/*.md; do
  grep -qF '**Untrusted content:**' "$f" || { echo "FAIL: $f missing safety paragraph"; fail=1; }
  grep -qF '## KNOWLEDGE' "$f" || { echo "FAIL: $f missing KNOWLEDGE contract"; fail=1; }
done
# 5c. Profile headings referenced by docs actually exist in the template
for h in '## Quality gate' '## Risk classes' '## Compliance' '## Security model' '## VCS'; do
  grep -qF "$h" templates/profile.md || { echo "FAIL: profile template lost '$h'"; fail=1; }
done
# 5d. Command names never drift back to bare /pm
#     (must not match /pm-loop, nor the .claude/pm/ path convention — hence:
#      no letter or / before the slash; no -, /, or letter after "pm")
if grep -rnE '(^|[^a-zA-Z/])/pm([^-/a-zA-Z]|$)' commands agents skills templates 2>/dev/null; then
  echo "FAIL: bare /pm reference found (must be /pm-loop)"; fail=1
fi
# 5e. W2: light tier + delta-scoped re-review are wired across files
grep -qF 'Light tier' skills/reviewing-prs/SKILL.md || { echo "FAIL: SKILL.md missing Light tier"; fail=1; }
grep -qF 'Light tier' templates/profile.md || { echo "FAIL: profile template missing Light tier line"; fail=1; }
grep -qF 'Re-review scope' commands/pm-loop.md || { echo "FAIL: pm-loop.md does not reference Re-review scope"; fail=1; }
# 5f. W3a: lens + adversarial pass are wired across files
grep -qF 'Lens assignment' commands/pm-loop.md || { echo "FAIL: pm-loop.md does not reference Lens assignment"; fail=1; }
grep -qF 'Adversarial pass' commands/pm-loop.md || { echo "FAIL: pm-loop.md does not reference Adversarial pass"; fail=1; }
# 5g. W3b: model-mix knob wired
grep -qF 'Review diversity' commands/pm-loop.md || { echo "FAIL: pm-loop.md does not reference Review diversity"; fail=1; }
# 5h. W4a: knowledge triage is mechanical
grep -qF 'Category test' commands/pm-loop.md || { echo "FAIL: pm-loop.md missing Category test"; fail=1; }
grep -qF 'Verified pointer' commands/pm-loop.md || { echo "FAIL: pm-loop.md missing Verified pointer"; fail=1; }
# 5i. plugin.json and marketplace.json advertise the same version
pv=$(python3 -c 'import json;print(json.load(open(".claude-plugin/plugin.json"))["version"])' 2>/dev/null)
mv=$(python3 -c 'import json,sys;d=json.load(open(".claude-plugin/marketplace.json"));print(d["plugins"][0]["version"])' 2>/dev/null)
[ -n "$pv" ] && [ "$pv" = "$mv" ] || { echo "FAIL: plugin.json version ($pv) != marketplace.json version ($mv)"; fail=1; }
# 5j. Product-ethics guardrail: reviewer detection wired
grep -qF 'product-ethics' agents/pr-reviewer.md || { echo "FAIL: pr-reviewer.md does not reference product-ethics"; fail=1; }
grep -qF 'product-ethics' commands/pm-loop.md || { echo "FAIL: pm-loop.md does not reference product-ethics"; fail=1; }
grep -qF 'product-ethics' agents/product-planner.md || { echo "FAIL: product-planner.md does not reference product-ethics"; fail=1; }
grep -qF 'product-ethics' agents/implementer.md || { echo "FAIL: implementer.md does not reference product-ethics"; fail=1; }

# 5k. D31/D34: fresh address rounds + quiet gate
for f in commands/pm-loop.md agents/implementer.md; do
  grep -qF 'task-<pr>-address-r<k>.md' "$f" || { echo "FAIL: $f missing the address task doc"; fail=1; }
done
grep -qF 'A finished implementer is never resumed' commands/pm-loop.md || { echo "FAIL: pm-loop.md still allows resuming finished implementers"; fail=1; }
grep -qF '**Quiet gate:**' agents/implementer.md || { echo "FAIL: implementer.md missing Quiet gate"; fail=1; }

# 5l. D33: bounded comments, no fix-prompt blocks
if grep -rnF 'Suggested fix prompt' commands agents skills; then echo "FAIL: fix-prompt blocks still prescribed"; fail=1; fi
grep -qF '**Verdict:** clean | changes-requested' skills/reviewing-prs/SKILL.md || { echo "FAIL: SKILL.md missing the comment shape"; fail=1; }
grep -qF '120 words' skills/reviewing-prs/SKILL.md || { echo "FAIL: SKILL.md missing the per-finding bound"; fail=1; }

# 5m. D32: one designated runner per round 1
for f in skills/reviewing-prs/SKILL.md agents/pr-reviewer.md agents/security-reviewer.md agents/compliance-reviewer.md commands/pm-loop.md; do
  grep -qi 'designated runner' "$f" || { echo "FAIL: $f missing the designated-runner rule"; fail=1; }
done
if grep -qi 'throwaway worktree' skills/reviewing-prs/SKILL.md; then echo "FAIL: SKILL.md still invites throwaway worktrees"; fail=1; fi

# 5n. D30: re-review by what was addressed
grep -qF 'newly matches a risk class' skills/reviewing-prs/SKILL.md || { echo "FAIL: SKILL.md missing D30 row 1"; fail=1; }
grep -qF 're-review: skipped (minor/nit-only)' skills/reviewing-prs/SKILL.md || { echo "FAIL: SKILL.md missing D30 row 4"; fail=1; }
if grep -qF 'the address-round delta matches a risk class' skills/reviewing-prs/SKILL.md; then echo "FAIL: old full-re-review trigger still present"; fail=1; fi
for f in agents/pr-reviewer.md agents/security-reviewer.md agents/compliance-reviewer.md; do
  require_heading "$f" '^## Delta-review mode'
done

# 5o. D35: knowledge budgets
for f in commands/pm-loop.md templates/knowledge/decisions.md; do
  grep -qF 'decisions-archive.md' "$f" || { echo "FAIL: $f missing decisions-archive.md"; fail=1; }
done
for f in commands/pm-loop.md templates/profile.md; do
  grep -qF 'Knowledge budgets' "$f" || { echo "FAIL: $f missing Knowledge budgets"; fail=1; }
done
if grep -qF '5,000' commands/pm-loop.md; then echo "FAIL: old ~5,000-word rule still present"; fail=1; fi
if grep -rqiF "supersede, don't delete" commands agents skills templates; then echo "FAIL: in-place supersede rule still present"; fail=1; fi
pw=$(wc -w < templates/profile.md | tr -d ' '); [ "$pw" -le 1500 ] || { echo "FAIL: profile template is $pw words (budget <=1500)"; fail=1; }

# 5p. v0.4 final-review fixes
grep -qF 'branch --show-current' agents/implementer.md || { echo "FAIL: implementer address mode does not pin commands to the PR worktree"; fail=1; }
grep -qF 'git worktree prune' agents/implementer.md || { echo "FAIL: implementer cannot recreate a registered-but-missing worktree"; fail=1; }
grep -qF 'json body' agents/implementer.md || { echo "FAIL: implementer PR-body refresh may drop the rest of the body"; fail=1; }
for f in agents/implementer.md agents/pr-reviewer.md agents/security-reviewer.md agents/compliance-reviewer.md; do
  grep -qiF 'do not read prior review comments' "$f" || { echo "FAIL: $f does not forbid reading prior review comments"; fail=1; }
done
grep -qF 'Delta reviews skip this section' skills/reviewing-prs/SKILL.md || { echo "FAIL: SKILL Existing comments still applies to delta reviews"; fail=1; }
grep -qF 'has not yet been reviewed at' skills/reviewing-prs/SKILL.md || { echo "FAIL: D30 row 1 re-fires for already-reviewed classes"; fail=1; }
grep -qF 'keyword scan ignores' skills/reviewing-prs/SKILL.md || { echo "FAIL: D30 row 1 keyword scan includes knowledge content"; fail=1; }
grep -qF 'touches `.claude/pm/**`' skills/reviewing-prs/SKILL.md || { echo "FAIL: D30 row 3 lost the knowledge clause"; fail=1; }
grep -qF 'another path in the profile' skills/reviewing-prs/SKILL.md || { echo "FAIL: D30 row 3 misses operational-docs globs"; fail=1; }
grep -qF 'not-done' skills/reviewing-prs/SKILL.md || { echo "FAIL: SKILL does not say what happens to not-done findings"; fail=1; }
grep -qF 'not-resolved' skills/reviewing-prs/SKILL.md || { echo "FAIL: delta-review return has no resolution slot"; fail=1; }
grep -qF '**Checked:**' skills/reviewing-prs/SKILL.md || { echo "FAIL: comment shape has no Checked line"; fail=1; }
grep -qF 'worktree add --detach' skills/reviewing-prs/SKILL.md || { echo "FAIL: designated runner has no way to check out the PR head"; fail=1; }
if grep -qF 'standard one-line verdict' agents/compliance-reviewer.md; then echo "FAIL: compliance minimal mode uses the old return"; fail=1; fi
grep -qF 'risk classes the PR matched' commands/pm-loop.md || { echo "FAIL: PM does not record initial risk classes"; fail=1; }
grep -qF '1.2×' commands/pm-loop.md || { echo "FAIL: over-budget check ignores overrides"; fail=1; }
grep -qF 'one curation issue' commands/pm-loop.md || { echo "FAIL: curation is not batched per run"; fail=1; }
grep -qE '\[ #<n>\]' commands/pm-loop.md || { echo "FAIL: dispatch grammar still requires #<n> for triage/plan"; fail=1; }
grep -qF 'Upgrading to v0.4' README.md || { echo "FAIL: README missing the v0.4 upgrade note"; fail=1; }
grep -qF 'Upgrading to v0.5' README.md || { echo "FAIL: README missing the v0.5 upgrade note"; fail=1; }

# 5q. Risk memo before build, isolated from round 1
require_heading agents/pr-reviewer.md '^## Risk-memo mode'
grep -qF 'Likely files:' agents/pr-reviewer.md || { echo "FAIL: pr-reviewer risk memo has no Likely files line"; fail=1; }
grep -qF '**Risk memo:**' commands/pm-loop.md || { echo "FAIL: pm-loop.md missing the Risk memo step"; fail=1; }
grep -qF 'memo: skipped' commands/pm-loop.md || { echo "FAIL: pm-loop.md does not record memo skips"; fail=1; }
grep -qF 'memo-missed' commands/pm-loop.md || { echo "FAIL: pm-loop.md does not tag round-1 findings against the memo"; fail=1; }
grep -qF 'never passes the memo' commands/pm-loop.md || { echo "FAIL: pm-loop.md does not isolate the memo from review dispatches"; fail=1; }
grep -qF 'never in the PR body' agents/implementer.md || { echo "FAIL: implementer may leak the memo checklist into the PR"; fail=1; }
grep -qE 'stage ∈ \{[^}]*`memo`' commands/pm-loop.md || { echo "FAIL: dispatch grammar lacks the memo stage"; fail=1; }
grep -qF -- '— test: ' agents/pr-reviewer.md || { echo "FAIL: memo checks do not each name a test"; fail=1; }
grep -qF 'Repeat findings:' agents/pr-reviewer.md || { echo "FAIL: memo does not account for the project's repeat findings"; fail=1; }
grep -qF 'through the real call site' agents/pr-reviewer.md || { echo "FAIL: memo tests may stop at a helper"; fail=1; }
if grep -qF 'Tests to include' agents/pr-reviewer.md; then echo "FAIL: memo still lists tests apart from its checks"; fail=1; fi
grep -qF 'R1: handled (<file:line>; test: <name>)' agents/implementer.md || { echo "FAIL: implementer does not name the test per memo check"; fail=1; }
grep -qF 'rereview #<pr> update' commands/pm-loop.md || { echo "FAIL: grammar has no label for a base update's re-review"; fail=1; }

# 5r. Minor/nit-only results run no address round; run knowledge
grep -qF '**No round for minor/nit-only results:**' commands/pm-loop.md || { echo "FAIL: pm-loop.md missing the minor/nit-only rule"; fail=1; }
grep -qF 'deferred to #<n>' commands/pm-loop.md || { echo "FAIL: pm-loop.md does not resolve deferred threads"; fail=1; }
grep -qF 'fix the minors now' commands/pm-loop.md || { echo "FAIL: pm-loop.md has no human override for minors"; fail=1; }
grep -qF 'fix the minors now' skills/reviewing-prs/SKILL.md || { echo "FAIL: SKILL row 4 not reconciled with the minor/nit-only rule"; fail=1; }
grep -qF 'Run knowledge' commands/pm-loop.md || { echo "FAIL: pm-loop.md missing run knowledge"; fail=1; }
if grep -qF 'open **one more address round** to fold it in' commands/pm-loop.md; then echo "FAIL: knowledge still forces an extra address round"; fail=1; fi
if grep -qF 'may defer** after 2 rounds' commands/pm-loop.md; then echo "FAIL: minors still drive address rounds"; fail=1; fi

# 5s. Pipelining, batched merge gate, base merge-in, go after a head change
for f in templates/profile.md commands/pm-loop.md; do
  grep -qF 'Parallel implementers' "$f" || { echo "FAIL: $f missing Parallel implementers"; fail=1; }
done
grep -qF '**Pipeline independent issues:**' commands/pm-loop.md || { echo "FAIL: pm-loop.md missing pipelining"; fail=1; }
grep -qF 'batched merge-gate report' commands/pm-loop.md || { echo "FAIL: pm-loop.md missing batched merge-gate reports"; fail=1; }
grep -qF 'never rebase' commands/pm-loop.md || { echo "FAIL: pm-loop.md does not forbid rebasing a reviewed PR"; fail=1; }
grep -qF 'merge-base --is-ancestor' commands/pm-loop.md || { echo "FAIL: pm-loop.md has no behind-base check"; fail=1; }
grep -qF '**Go after a head change:**' commands/pm-loop.md || { echo "FAIL: pm-loop.md missing the go-after-head-change rule"; fail=1; }
grep -qF 'remerge-diff' skills/reviewing-prs/SKILL.md || { echo "FAIL: SKILL Re-review scope missing the base merge-in delta"; fail=1; }
grep -qF 'update: merge origin/<base>' agents/implementer.md || { echo "FAIL: implementer has no base-update mode"; fail=1; }

# 5t. Implementer reading discipline
grep -qF '**Reading discipline:**' agents/implementer.md || { echo "FAIL: implementer.md missing Reading discipline"; fail=1; }
grep -qF 'head -n 100' agents/implementer.md || { echo "FAIL: implementer.md does not cap exploratory output"; fail=1; }
grep -qF 'any long-output command' agents/implementer.md || { echo "FAIL: quiet output not extended beyond the gate"; fail=1; }

# 5u. v0.5 final-review fixes: merge path, run end, base-update review
grep -qF 'headRefOid` must equal' commands/pm-loop.md || { echo "FAIL: a go is not checked against the head it was given for"; fail=1; }
grep -qF '<merge-commit>^1' commands/pm-loop.md || { echo "FAIL: base update may sit on top of an unreviewed commit"; fail=1; }
grep -qF -- '--first-parent <reviewed-sha>..<new-head>' skills/reviewing-prs/SKILL.md || { echo "FAIL: base merge-in delta misses commits before the merge"; fail=1; }
hl=$(grep -nF 'headRefOid` must equal' commands/pm-loop.md | head -1 | cut -d: -f1); bl=$(grep -nF 'merge-base --is-ancestor' commands/pm-loop.md | head -1 | cut -d: -f1)
cl=$(grep -nF '**Verify any attached condition at the final head.**' commands/pm-loop.md | head -1 | cut -d: -f1); ml=$(grep -nF -- '--match-head-commit' commands/pm-loop.md | head -1 | cut -d: -f1)
{ [ "${hl:-0}" -gt 0 ] && [ "${bl:-0}" -gt "$hl" ] && [ "${cl:-0}" -gt "$bl" ] && [ "${ml:-0}" -gt "$cl" ]; } || { echo "FAIL: merge steps are not ordered head check, base update, condition, merge"; fail=1; }
grep -qF 'Never ask for a go with an open blocker or major' commands/pm-loop.md || { echo "FAIL: a failed base update can still be put up for merge"; fail=1; }
grep -qF 'stopped on an unclear conflict' commands/pm-loop.md || { echo "FAIL: no rule for an implementer that stops on a conflict"; fail=1; }
grep -qF '**After each merge:**' commands/pm-loop.md || { echo "FAIL: waiting issues and other PRs are not revisited after a merge"; fail=1; }
if grep -qF "this was the run's final open PR" commands/pm-loop.md; then echo "FAIL: run end still ignores issues without a PR"; fail=1; fi
grep -qF 'nothing of this run remains' commands/pm-loop.md || { echo "FAIL: run end condition missing"; fail=1; }
grep -qF 'merges or is closed' commands/pm-loop.md || { echo "FAIL: an issue can wait forever on a closed PR"; fail=1; }
grep -qF 'Follow-up issues are backlog' commands/pm-loop.md || { echo "FAIL: follow-up issues can keep a run from ending"; fail=1; }
grep -qF 'never staged as Run knowledge' commands/pm-loop.md || { echo "FAIL: the knowledge PR can spawn another one"; fail=1; }
grep -qF 'task-<pr>-update.md' agents/pr-reviewer.md || { echo "FAIL: delta reviewer has no base-update rule"; fail=1; }

# 6. Merge-gate hook: syntax, executability, manifest wiring, smoke tests (spec §4, §11.2)
if [ -f scripts/merge-gate-hook.sh ]; then
  bash -n scripts/merge-gate-hook.sh || { echo "FAIL: merge-gate-hook.sh does not parse"; fail=1; }
  [ -x scripts/merge-gate-hook.sh ] || { echo "FAIL: merge-gate-hook.sh not executable"; fail=1; }
  grep -qF 'merge-gate-hook.sh' hooks/hooks.json 2>/dev/null || { echo "FAIL: hooks.json does not reference merge-gate-hook.sh"; fail=1; }
  hook="$PWD/scripts/merge-gate-hook.sh"
  smoke=$(mktemp -d); mkdir -p "$smoke/.claude/pm" "$smoke/sub"; : > "$smoke/.claude/pm/profile.md"
  git -C "$smoke" init -q
  out=$(cd "$smoke/sub" && echo '{"tool_input":{"command":"gh pr merge 12 --squash --delete-branch"}}' | "$hook"); rc=$?
  [ "$rc" -eq 0 ] || { echo "FAIL: hook exited non-zero on gh pr merge"; fail=1; }
  echo "$out" | grep -qF '"permissionDecision": "ask"' || { echo "FAIL: hook did not ask on gh pr merge"; fail=1; }
  out=$(cd "$smoke" && echo '{"tool_input":{"command":"gh api repos/o/r/pulls/12/merge -X PUT"}}' | "$hook"); rc=$?
  [ "$rc" -eq 0 ] || { echo "FAIL: hook exited non-zero on gh api pulls merge"; fail=1; }
  echo "$out" | grep -qF '"permissionDecision": "ask"' || { echo "FAIL: hook did not ask on gh api pulls merge"; fail=1; }
  out=$(cd "$smoke" && echo '{"tool_input":{"command":"git push --force origin feature"}}' | "$hook"); rc=$?
  [ "$rc" -eq 0 ] || { echo "FAIL: hook exited non-zero on force push"; fail=1; }
  echo "$out" | grep -qF '"permissionDecision": "ask"' || { echo "FAIL: hook did not ask on force push"; fail=1; }
  out=$(cd "$smoke" && echo '{"tool_input":{"command":"git push --force-with-lease origin feature"}}' | "$hook"); rc=$?
  [ "$rc" -eq 0 ] || { echo "FAIL: hook exited non-zero on force-with-lease push"; fail=1; }
  echo "$out" | grep -qF '"permissionDecision": "ask"' || { echo "FAIL: hook did not ask on force-with-lease push"; fail=1; }
  out=$(cd "$smoke" && echo '{"tool_input":{"command":"git push -f origin feature"}}' | "$hook"); rc=$?
  [ "$rc" -eq 0 ] || { echo "FAIL: hook exited non-zero on -f push"; fail=1; }
  echo "$out" | grep -qF '"permissionDecision": "ask"' || { echo "FAIL: hook did not ask on -f push"; fail=1; }
  out=$(cd "$smoke" && echo '{"tool_input":{"command":"git push origin feature"}}' | "$hook"); rc=$?
  [ "$rc" -eq 0 ] || { echo "FAIL: hook exited non-zero on plain push"; fail=1; }
  [ -z "$out" ] || { echo "FAIL: hook opined on a plain push"; fail=1; }
  out=$(cd "$smoke" && echo '{"tool_input":{"command":"ls -la"}}' | "$hook"); rc=$?
  [ "$rc" -eq 0 ] || { echo "FAIL: hook exited non-zero on benign command"; fail=1; }
  [ -z "$out" ] || { echo "FAIL: hook opined on a benign command"; fail=1; }
  out=$(cd "$smoke" && echo 'not json' | "$hook" 2>"$smoke/stderr.txt"); rc=$?
  [ "$rc" -eq 0 ] || { echo "FAIL: hook exited non-zero on bad JSON"; fail=1; }
  [ -z "$out" ] || { echo "FAIL: hook did not fail open on bad JSON"; fail=1; }
  [ -s "$smoke/stderr.txt" ] || { echo "FAIL: hook printed no stderr warning on bad JSON"; fail=1; }
  noprofile=$(mktemp -d)
  out=$(cd "$noprofile" && echo '{"tool_input":{"command":"gh pr merge 12"}}' | "$hook"); rc=$?
  [ "$rc" -eq 0 ] || { echo "FAIL: hook exited non-zero outside a pm-loop repo"; fail=1; }
  [ -z "$out" ] || { echo "FAIL: hook opined outside a pm-loop repo"; fail=1; }
  nongit=$(mktemp -d); mkdir -p "$nongit/.claude/pm"; : > "$nongit/.claude/pm/profile.md"
  out=$(cd "$nongit" && echo '{"tool_input":{"command":"gh pr merge 12"}}' | "$hook"); rc=$?
  [ "$rc" -eq 0 ] || { echo "FAIL: hook exited non-zero via non-git fallback"; fail=1; }
  echo "$out" | grep -qF '"permissionDecision": "ask"' || { echo "FAIL: hook did not ask via non-git fallback"; fail=1; }
  rm -rf "$smoke" "$noprofile" "$nongit"
else
  echo "FAIL: scripts/merge-gate-hook.sh missing (section 6)"; fail=1
fi

# 7. cost-report.py: compiles + smoke on a synthetic transcript (spec D36)
cr=scripts/cost-report.py
if [ -f "$cr" ]; then
  python3 -c 'import sys; compile(open(sys.argv[1]).read(), sys.argv[1], "exec")' "$cr" || { echo "FAIL: cost-report.py does not compile"; fail=1; }
  [ -z "$(git ls-files '*.pyc' '*__pycache__*')" ] || { echo "FAIL: compiled python files are tracked"; fail=1; }
  fx=$(mktemp -d); proj="$fx/projects/-fake-repo"; mkdir -p "$proj/s1/subagents"
  u='{"input_tokens":1000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0}'
  asst() { printf '{"type":"assistant","timestamp":"%s","message":{"id":"%s","usage":%s,"content":[]}}\n' "$1" "$2" "$u"; }
  # work before the /pm-loop command is not part of the run's time
  { printf '%s\n' '{"type":"user","timestamp":"2025-12-31T20:00:00Z","message":{"role":"user","content":"<command-name>/plugin</command-name>"}}'
    printf '%s\n' '{"type":"user","timestamp":"2026-01-01T00:00:00Z","message":{"role":"user","content":"<command-name>/pm-loop</command-name>"}}'
    asst 2026-01-01T01:00:00Z m1; asst 2026-01-01T01:00:01Z m1; } > "$proj/s1.jsonl"   # same id twice → 1 call
  mkagent() { printf '{"agentType":"%s","description":"%s"}\n' "$2" "$3" > "$proj/s1/subagents/agent-$1.meta.json"
              asst 2026-01-01T00:30:00Z "x$1" > "$proj/s1/subagents/agent-$1.jsonl"; }
  mkagent a pm-loop:pr-reviewer 'rereview #64 r2 security'
  mkagent b pm-loop:implementer 'implement #59'
  mkagent c pm-loop:pr-reviewer 'Code review PR 9'
  mkagent d pm-loop:pr-reviewer 'triage proposals'
  # v0.5 metrics fixture: an implementer opens PR #70 and compacts once; a round-1 reviewer with a verdict; an address round; a memo
  U='"usage":{"input_tokens":1000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0}'
  cat > "$proj/s1/subagents/agent-b.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-01-01T00:30:00Z","message":{"id":"xb1",$U,"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"gh pr create --fill"}}]}}
{"type":"user","timestamp":"2026-01-01T00:31:00Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"https://github.com/o/r/pull/70"}]}}
{"type":"user","timestamp":"2026-01-01T00:32:00Z","message":{"role":"user","content":"This session is being continued from a previous conversation that ran out of context. Summary follows."}}
{"type":"assistant","timestamp":"2026-01-01T00:40:00Z","message":{"id":"xb2",$U,"content":[]}}
EOF
  mkagent e pm-loop:pr-reviewer 'review #70 r1 code lens 1'
  cat > "$proj/s1/subagents/agent-e.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-01-01T00:45:00Z","message":{"id":"xe",$U,"content":[{"type":"text","text":"**Verdict:** changes-requested (2): 0 blocker, 2 major, 0 minor, 0 nit"}]}}
EOF
  # reviewers usually return through the SubagentHandback tool, not a text block
  mkagent h pm-loop:security-reviewer 'review #70 r1 security'
  cat > "$proj/s1/subagents/agent-h.jsonl" <<EOF
{"type":"assistant","timestamp":"2026-01-01T00:46:00Z","message":{"id":"xh",$U,"content":[{"type":"tool_use","id":"t2","name":"SubagentHandback","input":{"message":"**Verdict:** changes-requested (2): 1 blocker, 0 major, 1 minor, 0 nit"}}]}}
EOF
  mkagent f pm-loop:implementer 'address #70 r1'
  mkagent g pm-loop:pr-reviewer 'memo #59'
  mkagent i pm-loop:pr-reviewer 'rereview #70 r1 code'   # mislabeled with the address round's number: still round 2
  mkagent j pm-loop:pr-reviewer 'rereview #70 update code'   # a base update's re-review is not a round
  mkagent k pm-loop:implementer 'implement #61'   # silent for 20 minutes mid-task (e.g. the computer slept)
  { asst 2026-01-01T00:05:00Z k1; asst 2026-01-01T00:25:00Z k2; } > "$proj/s1/subagents/agent-k.jsonl"
  touch -t 202001010000 "$proj/s1.jsonl"
  { printf '%s\n' '{"type":"user","timestamp":"2026-01-02T00:00:00Z","message":{"role":"user","content":"<command-name>/pm-loop:pm-loop-init</command-name>"}}'
    asst 2026-01-02T00:01:00Z i1; } > "$proj/s0.jsonl"   # newer, init-only: must not be picked
  out=$(python3 "$cr" --projects-dir "$fx/projects" --project /fake/repo 2>&1); rc=$?
  [ "$rc" -eq 0 ] || { echo "FAIL: cost-report exited $rc on the fixture"; fail=1; }
  echo "$out" | grep -qF 's1.jsonl' || { echo "FAIL: cost-report did not auto-discover the session"; fail=1; }
  echo "$out" | grep -qE 'PM calls 1 ' || { echo "FAIL: cost-report did not de-duplicate message ids"; fail=1; }
  echo "$out" | grep -qE '^rereview +security +1 ' || { echo "FAIL: cost-report missed the rereview row"; fail=1; }
  echo "$out" | grep -qE '^#64 +r2:1' || { echo "FAIL: cost-report missed the per-item round count"; fail=1; }
  echo "$out" | grep -qE '^other ' || { echo "FAIL: cost-report did not bucket a free-form description as other"; fail=1; }
  echo "$out" | grep -qE '^triage +proposals +1 ' || { echo "FAIL: cost-report did not parse a triage dispatch without #<n>"; fail=1; }
  echo "$out" | grep -qE '^wall 1\.0h ' || { echo "FAIL: cost-report wall time does not start at the /pm-loop command"; fail=1; }
  echo "$out" | grep -qE '^#70 +r1:2 r2:1 update:1$' || { echo "FAIL: cost-report counts a re-review as round 1"; fail=1; }
  echo "$out" | grep -qE '^time: active 0\.2h [|] idle 0\.8h \(mid-task 0\.3h\) [|] PM alone 0\.0h$' || { echo "FAIL: cost-report time split wrong"; fail=1; }
  echo "$out" | grep -qE '^compactions: implementer 1$' || { echo "FAIL: cost-report did not count the compaction"; fail=1; }
  echo "$out" | grep -qE '^memo +- +1 ' || { echo "FAIL: cost-report did not parse a memo dispatch"; fail=1; }
  echo "$out" | grep -qE '^#70 +0\.2h +rounds 2 +address 1 +r1 1/2/1/0$' || { echo "FAIL: cost-report per-PR line for #70 wrong"; fail=1; }
  echo "$out" | grep -qE '^#64 +0\.0h +rounds 2 +address 0 +r1 -$' || { echo "FAIL: cost-report per-PR line for #64 wrong"; fail=1; }
  echo "$out" | grep -qE '^per-PR own busy: median 0\.1h mean 0\.1h over 2 PRs$' || { echo "FAIL: cost-report per-PR summary wrong"; fail=1; }
  mkdir -p "$fx/projects/-pm-only"; cp "$proj/s1.jsonl" "$fx/projects/-pm-only/s2.jsonl"
  out=$(python3 "$cr" "$fx/projects/-pm-only/s2.jsonl" 2>&1); rc=$?
  { [ "$rc" -eq 0 ] && echo "$out" | grep -qF 'subagents 0' && echo "$out" | grep -qF 'per-PR own busy: none'; } || { echo "FAIL: cost-report broke on a PM-only session"; fail=1; }
  python3 "$cr" "$fx/nope.jsonl" >/dev/null 2>&1; [ $? -eq 2 ] || { echo "FAIL: cost-report did not exit 2 on a missing session"; fail=1; }
  rm -rf "$fx"
else
  echo "FAIL: scripts/cost-report.py missing (section 7)"; fail=1
fi
grep -qF 'Dispatch descriptions' commands/pm-loop.md || { echo "FAIL: pm-loop.md missing Dispatch descriptions rule"; fail=1; }
grep -qF 'after `address #64 r1` comes `rereview #64 r2`' commands/pm-loop.md || { echo "FAIL: pm-loop.md does not say which round a rereview takes"; fail=1; }
grep -qF '## Measuring a run' README.md || { echo "FAIL: README missing Measuring a run"; fail=1; }

[ "$fail" -eq 0 ] && echo "OK: all checks passed"
exit "$fail"
