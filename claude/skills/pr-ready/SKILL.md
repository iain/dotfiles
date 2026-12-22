---
name: pr-ready
description: Take the current branch's PR from "works" to "ready for review" by simplifying, reviewing, triaging, fixing, re-checking, and updating the description
disable-model-invocation: true
argument-hint: "[review level, default high] | next"
---

Make the current branch's pull request ready for review.

Arguments: $ARGUMENTS

The review level is the argument if one is given (`low`, `medium`, `high`, `xhigh`), otherwise `high`. With `next`, skip the current branch's PR: read the follow-up list, show it, ask which to do, and go to step 10.

The repo's own instructions (`CLAUDE.md`, docs) decide the check commands, commit style, test approach and PR description format. This skill only decides the order of work.

**The follow-up list** holds the problems found along the way that get their own PR. There is one per repo, shared by every session and worktree, at `${XDG_STATE_HOME:-$HOME/.local/state}/pr-ready/<repo>.md`, where `<repo>` is the name of the directory that holds `git rev-parse --path-format=absolute --git-common-dir`. Create it when it's missing. Each entry has:

- a title, the files involved, how it goes wrong, and the PR that turned it up
- a status: `open`, `waiting for #<n>` (it touches code that PR changes), `in progress on <branch>`, `PR #<n>`, or `rejected: <reason>`

Other sessions write to it too, so read it again right before each change and edit only the entries you mean to. Remove an entry once its PR is merged; keep the rejected ones, so they aren't argued again.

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
- `security-review`.
- **For a UI change:** `impeccable:impeccable` with args `critique <changed surface>`, and again with `audit <changed surface>`. Look at the running app at phone and desktop width, and exercise the changed flow. Limit findings to what this PR changes.

A review may run in the background. Wait for its result. If one fails or can't run, say so in the summary rather than counting it as clean.

## 4. Triage

Merge everything into one list, joining findings that share a cause. Then read the follow-up list: a finding that's already on it, in any status, isn't new. Add what this review learned to its entry and leave it out of the triage, unless this PR makes it worse. Check each remaining finding against the code before believing it, then decide:

| Decision | When |
| --- | --- |
| **Fix** | A real problem this PR adds or worsens, or a nit that is cheap and clearly right |
| **Reject** | Wrong, deliberate, or the fix costs more than the problem. Write down the reason |
| **Follow up** | A real problem that was there before this PR, with a concrete way it goes wrong |
| **Ask** | The answer is a product or design decision only the user can make |

Pre-existing problems should get solved, just not by growing this PR. Fix one here only when the PR makes it worse or easier to hit, or when it is small and in code the PR already changes. Otherwise put it on the follow-up list, as one entry for those that share a cause or are easiest to fix together. A pre-existing nit, or one without a concrete failure, is a reject. Put rejected pre-existing problems on the list too, except nits.

Never start on a follow-up here, or hand it to another session: it only goes on the list.

Show the list with its decisions, then carry on. Hold the **Ask** items for the summary unless other fixes depend on the answer; in that case ask now.

## 5. Fix

Work by root cause, not by finding. For a behaviour bug, first write a test that fails because of it. Follow the repo's conventions and look for the same mistake elsewhere in the diff. Note the commit before the first fix as `<reviewed>`, and commit fixes in sensible groups.

## 6. Re-check the fixes

If step 5 changed code, invoke `code-review` with args `<level> <reviewed>..HEAD`: only the fixes, without nits. If the fixes touched something security-sensitive, look at that again too. For UI fixes, look at the result in the app.

Triage and fix once more if needed, then stop. At most one more round: anything still open goes in the summary.

## 7. Verify

Run only the tests and checks that cover what this PR changes: the specs for the changed code and for what depends on it, plus linters and type checks, limited to the changed files where the tool allows it. Run an e2e test only when it covers the changed flow and the repo can run it on its own. Leave the full suite to CI, even when the repo's instructions describe a command for it: it can be too heavy for a laptop.

Fix failures and rerun. Don't call a failure flaky or unrelated without evidence, such as the same failure on the base branch.

Then draft the PR title and description from the final diff against the base, following the repo's and user's rules. Keep the parts of the current description that are still true, and claim only checks that ran.

- Describe the change as it is now, not how it got there: no review rounds, rejected findings or CI fixes. Do mention known gaps a reviewer should know about.
- Keep what people added by hand, such as issue links, screenshots and ticked checkboxes.
- Don't post comments, resolve review threads, or change reviewers and labels, unless the repo's instructions ask for it.

## 8. Publish

Running this skill is the user's approval to push the branch, update the PR's title and description, and mark it ready. Don't ask again.

1. Fetch first. If the remote branch has commits you don't have, someone else is working on it: stop and report instead of pushing. Never force-push.
2. Push, and update the title and description if they changed.
3. Find out what CI does on a draft, from the workflow files (conditions on `draft`, the `ready_for_review` trigger) and the checks that started or were skipped on the pushed commit.
4. Start waiting in the background for the checks that run on a draft, and show the summary (step 9) in the meantime. When they pass, or when none run, mark the PR ready.
5. If marking it ready starts more checks, wait for those too, again in the background. Show the summary now if you haven't yet. The work isn't done until they pass.

When CI fails because of this PR, fix it, rerun the affected tests and push. Update the title and description if the fix made them untrue. After two failed attempts, stop and report, and turn the PR back into a draft if it was already marked ready.

Leave the PR a draft, and say why, when an **Ask** item has to be settled before review, or when a local check or a CI check that runs on drafts failed or couldn't run. CI that skips drafts is no reason to leave it a draft.

## 9. Summary

CI can take a while, so show this as soon as the branch is pushed and you're waiting, not when CI is done. If you stop before that, show it then. Keep it short:

- **Status:** waiting for CI, ready for review, or still a draft and why, with the PR link
- **Fixed:** one line per root cause
- **Rejected:** one line each, with the reason
- **Still open:** known gaps this PR leaves
- **Follow-ups:** only the entries this run added or changed, one line each, most harmful first, with how it goes wrong, and for a changed one what changed. Then count the other open and waiting entries in one line, such as "+12 more already on the list"
- **Your call:** the **Ask** items
- **Checks:** what ran locally, what CI ran, the results, and anything neither of them covered

When CI is done, follow up:

- **It passed without changes:** one or two lines with the final status and the PR link. Don't repeat the summary.
- **It failed and you fixed something, or you stopped:** show the summary again, updated, starting with what failed in CI, the cause and what you changed. While CI runs again after a fix, one line on what failed and what you pushed is enough.

When the list has open entries, end the first summary by asking which to do: the ones shown, all of them, or a choice from the full list, which you show only when asked. When this PR is itself a follow-up from step 10, don't ask: step 10 decides what comes next.

## 10. Follow-ups

Do the chosen follow-ups in this session, one at a time, most harmful first. Start the next only when the current PR's CI is done, or you stopped on it. Choosing a follow-up is the user's approval to commit, push and open a PR for it.

For each one:

1. Read its entry again, and skip it if another session has taken it. For a `waiting` entry, check whether that PR is merged: if not, leave it and take the next. Otherwise set it to `in progress on <branch>`.
2. Run `worktree new <branch> <name>`, which branches from the fetched default branch and prints the path. `<name>` is one to three kebab-case words. Switch to it with `EnterWorktree` and that `path`, after leaving the previous one with `ExitWorktree` and `keep`. If that's refused, work with absolute paths and `git -C`.
3. Check that the problem still exists there. If it doesn't, remove the entry, say so and take the next.
4. Fix it test-first, commit, push, open a draft PR the way the repo's instructions say, and set the entry to `PR #<n>`.
5. Do steps 1 to 9 for that PR, from the instructions you already have. What they turn up goes on the same list.

If the user chose all of them, entries added along the way count as chosen too. If they chose some, finish those, then show the entries added or changed since you last asked, count the rest, and ask again. Stop when nothing is left to do, or when every entry left waits for a PR to be merged: list which PRs those are, and say that `/pr-ready next` picks the list up again later, in any session.

Use `spinoff` only when the user asks for it for a particular follow-up. Set its entry to `in progress on <branch>` first, and name the entry and the list's path in the brief, so that session updates it.
