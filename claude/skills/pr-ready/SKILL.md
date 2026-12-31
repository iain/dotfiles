---
name: pr-ready
description: Take the current branch's PR from "works" to "ready for review" by simplifying, reviewing, triaging, fixing, re-checking, and updating the description, then push it and mark it ready. Use only when the user asks for it, or when the follow-ups skill is doing a follow-up the user chose
argument-hint: "[review level, default depends on the change]"
---

Make the current branch's pull request ready for review.

Arguments: $ARGUMENTS

The review level is the argument if one is given (`low`, `medium`, `high`, `xhigh`). Otherwise it's `high`, or `medium` when the change is small and low-risk. A change to authentication, permissions, syncing, stored data, migrations or concurrency is never low-risk, however small. When in doubt, use `high`. Say which level you chose and why.

The repo's own instructions (`CLAUDE.md`, docs) decide the check commands, commit style, test approach and PR description format. This skill only decides the order of work.

Keep everything local until step 8: no pushes, PR edits or comments before the work is reviewed and verified.

## 1. Preflight

- Stop and say so if the working tree is dirty, the branch is the default branch, or there is no PR for it.
- Fetch, and find the PR's base branch. If the branch is behind it, bring it up to date the way the repo's instructions say. Stop on conflicts that need a product decision.
- Read the PR description, the full diff against the base, and any plan or design doc it names. You need the intent to judge findings later.
- Note whether the diff changes what a user sees or how they interact with it (**UI change**): templates, styles, copy, layout, focus, navigation. Judge by effect, not by file extension.

## 2. Simplify

Invoke `simplify` with the range `origin/<base>...HEAD` as its args. Without a range it compares with the branch's upstream, which is empty once the PR is pushed. Read its edits, drop any that change behaviour or go against a deliberate choice in the PR, run the affected tests, and commit. This goes first because it edits code, and the review should see the final shape.

## 3. Review

Collect findings from all of these without editing any files until every one has finished:

- `code-review` with args `<level> --include-nits --include-pre-existing --max-findings=all`. Add the range `origin/<base>...HEAD` when the base isn't the default branch. Never pass `--fix`: fixes need triage and the context of this conversation.
- `security-review`, unless the PR only changes tests or docs. CI workflows, scripts, configuration and dependencies aren't docs.
- **For a UI change:** `impeccable:impeccable` with args `critique <changed surface>`, and again with `audit <changed surface>`. Look at the running app at phone and desktop width, and exercise the changed flow. Limit findings to what this PR changes.

A review may run in the background. Wait for its result. If one fails or can't run, say so in the summary rather than counting it as clean.

## 4. Triage

Merge everything into one list, joining findings that share a cause. Then read the repo's follow-up list with `snag list --all --json`: a finding that's already on it, in any status, isn't new. Leave it out of the triage, unless this PR makes it worse, and only pass on what this review learned about it. Check each remaining finding against the code before believing it, then decide:

| Decision | When |
| --- | --- |
| **Fix** | A real problem this PR adds or worsens, or a nit that is cheap and clearly right |
| **Reject** | Wrong, deliberate, or the fix costs more than the problem. Write down the reason |
| **Follow up** | A real problem that was there before this PR, with a concrete way it goes wrong |
| **Ask** | The answer is a product or design decision only the user can make |

Pre-existing problems should get solved, just not by growing this PR. Fix one here only when the PR makes it worse or easier to hit, or when it is small and in code the PR already changes. Otherwise it's a follow-up. So is an `impeccable` finding whose fix would change the design system: its tokens, shared components or `DESIGN.md`. A pre-existing nit, or one without a concrete failure, is a reject.

Invoke `follow-ups` with `add` for the follow-ups, the rejected pre-existing problems that aren't nits, with the reason, and what was learned about entries already on the list. Set a follow-up that touches code this PR changes to `waiting` for `#<n>`, with this PR's number. Don't start on any of them here.

Show the list with its decisions, then carry on. Hold the **Ask** items for the summary unless other fixes depend on the answer; in that case ask now.

## 5. Fix

Work by root cause, not by finding. For a behaviour bug, first write a test that fails because of it. Follow the repo's conventions and look for the same mistake elsewhere in the diff. Note the commit before the first fix as `<reviewed>`, and commit fixes in sensible groups.

## 6. Re-check the fixes

If step 5 changed code, invoke `code-review` with args `<level> <reviewed>..HEAD`: only the fixes, without nits. If the fixes touched something security-sensitive, look at that again too. For UI fixes, look at the result in the app.

Triage and fix once more if needed, then stop. At most one more round: anything still open goes in the summary.

## 7. Verify

Run only the tests and checks that cover what this PR changes: the specs for the changed code and for what depends on it, plus linters and type checks, limited to the changed files where the tool allows it. Run an e2e test only when it covers the changed flow and the repo can run it on its own. Leave the full suite to CI, even when the repo's instructions describe a command for it: it can be too heavy for a laptop.

Fix failures, rerun and commit. Don't call a failure flaky or unrelated without evidence, such as the same failure on the base branch.

Then draft the PR title and description from the final diff against the base, following the repo's and user's rules. Keep the parts of the current description that are still true, and claim only checks that ran.

- Describe the change as it is now, not how it got there: no review rounds, rejected findings or CI fixes. Do mention known gaps a reviewer should know about.
- Keep what people added by hand, such as issue links, screenshots and ticked checkboxes.
- Don't post comments, resolve review threads, or change reviewers and labels, unless the repo's instructions ask for it.

## 8. Publish

Running this skill is the user's approval to push the branch, update the PR's title and description, put the sign-offs on it, and mark it ready. Don't ask again.

`~/.claude/skills/pr-ready/sign-off` does the work on GitHub. Use it instead of `git push`, `gh pr ready`, `gh pr checks` or your own loop:

| Command | What it does |
| --- | --- |
| `sign-off push` | Pushes the branch and prints the `<sha>` that the others need. Refuses when the remote has commits you don't have |
| `sign-off <sha> wait` | Waits until CI is done and lists its checks. Fails when one failed or was cancelled |
| `sign-off <sha> <step> done\|failed\|skipped '<outcome>' … ready` | Signs off the steps, then marks the PR ready. Refuses `ready` when a step isn't done, or CI is running or failed |
| `sign-off <sha> draft '<reason>'` | Turns the PR back into a draft |

When it refuses, do what its message says. If that means someone else pushed, stop and report. Never force-push.

1. Run `sign-off push`, and update the title and description if they changed.
2. Run `sign-off <sha> wait` in the background, and show the summary (step 9) in the meantime.
3. When it succeeds, sign off every step and `ready` in one command (below). CI that skips drafts, or runs no checks at all, is no reason to wait.
4. Run `sign-off <sha> wait` in the background once more, as marking it ready can start more checks. The work isn't done until they pass.

**Signing off** shows on the PR what was done for its last commit, as one status per step, and `signoff/ready` when all of it is done. A repo can require that last one for merging.

```
~/.claude/skills/pr-ready/sign-off <sha> \
  simplify done '<outcome>' \
  code-review done '<outcome>' \
  security-review done '<outcome>' \
  ui-review done '<outcome>' \
  local-checks done '<outcome>' \
  ready
```

- **`done`:** it ran on this branch, passed, and its findings were handled. The outcome is short, such as "2 findings, both fixed". It's also done when there is nothing for it to look at: "No UI change", "No checks apply", "Only tests changed".
- **`failed` or `skipped`:** the outcome is the reason. Skipped includes a step that couldn't run.
- Leave out `ready` when an **Ask** item has to be settled before review.
- Everyone who can see the PR can read the outcomes, so don't mention private skills, lists or conversations.
- Never set a `signoff/*` status in another way, and never merge past a missing one with `gh pr merge --admin`, unless the user asks for that on this PR.
- In a repo where GitHub refuses the statuses because you lack write access, use `gh pr ready` when every step is done, and say so in the summary.

When CI fails because of this PR, fix it, rerun the affected tests, and commit. Before pushing, invoke `code-review` with args `<level> <last pushed commit>..HEAD`, and repeat the security review or the UI review when the fix touches what they look at. The new commit has no statuses, so start again at `sign-off push`, also when the PR was ready already; if `ready` is refused then, use `draft`. Update the title and description if the fix made them untrue. After two failed attempts, stop and report, and use `draft` if the PR was already marked ready.

Leave the PR a draft, and say why, when an **Ask** item has to be settled before review, or when `ready` is refused.

## 9. Summary

CI can take a while, so show this as soon as the branch is pushed and you're waiting, not when CI is done. If you stop before that, show it then. Keep it short:

- **Status:** waiting for CI, ready for review, or still a draft and why, with the PR link
- **Fixed:** one line per root cause
- **Rejected:** one line each, with the reason
- **Still open:** known gaps this PR leaves
- **Follow-ups:** only the entries this run added or changed, grouped by topic, one line each, most harmful first, with how it goes wrong, and for a changed one what changed. Then count the other open and waiting entries in one line, such as "+12 more already on the list"
- **Your call:** the **Ask** items
- **Checks:** what ran locally, what CI ran, the results, and anything neither of them covered

When CI is done, follow up:

- **It passed without changes:** one or two lines with the final status and the PR link. Don't repeat the summary.
- **It failed and you fixed something, or you stopped:** show the summary again, updated, starting with what failed in CI, the cause and what you changed. While CI runs again after a fix, one line on what failed and what you pushed is enough.

When the list has open entries, end the first summary by asking which topics to do: the ones shown, all of them, or a choice from the full list, which you show only when asked. Then invoke `follow-ups` with `do` and the chosen topics. When this PR is itself a follow-up that `follow-ups` is doing, don't ask: go back to its next step.
