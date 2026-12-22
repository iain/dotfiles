---
name: follow-ups
description: Keep the repo's list of follow-ups, problems found while working on something else that get their own PR. Use to put a problem on the list, show the list, or do the follow-ups the user chose, one at a time
argument-hint: "[add <problem> | do <which, or all>]"
allowed-tools: Bash(${CLAUDE_SKILL_DIR}/follow-ups-list)
---

Manage the repo's follow-ups: $ARGUMENTS

- **Nothing given:** show the list, then ask which to do.
- **`add`:** put the given problems on the list. If none are given, use the one discussed most recently.
- **`do`:** work through the chosen follow-ups.

## The list

There is one list per repo, shared by every session and worktree. Run `${CLAUDE_SKILL_DIR}/follow-ups-list` from the repo to get its path; it creates the file when it's missing. Always get the path that way, as the script also moves lists from where they used to be.

Each entry has:

- a title, the files involved, how it goes wrong, and where it was found, such as a PR
- a status: `open`, `waiting for #<n>` (it touches code that unmerged PR changes), `in progress on <branch>`, `PR #<n>`, or `rejected: <reason>`

Other sessions write to it too, so read it again right before each change and edit only the entries you mean to. Join entries that turn out to be the same problem. Remove an entry once its PR is merged, but keep the rejected ones, so they aren't argued again.

## Show

List the open and waiting entries, one line each, most harmful first, with how it goes wrong. Then one line each for those in progress or with a PR, and only a count of the rejected ones.

## Add

A problem that's already on the list, in any status, isn't new: add what was learned to its entry. Make one entry for problems that share a cause or are easiest to fix together. Write down what's known, so a session that knows nothing about this one can start from it, and mark what's a hunch.

Adding never starts the work, here or in another session. Report which entries were added or changed, and how many other open and waiting ones there are, then carry on with what you were doing.

## Do

Only do follow-ups the user chose. If it isn't clear which those are, show the list and ask. Choosing one is the user's approval to commit, push and open a PR for it, and to run `pr-ready` on that PR, which marks it ready for review.

Do them in this session, one at a time, most harmful first. Before starting the first, finish the PR this session is working on, including its CI. For each one:

1. Read its entry again, and skip it if another session has taken it. For a `waiting` entry, check whether that PR is merged: if not, leave it and take the next. Otherwise set it to `in progress on <branch>`.
2. Run `worktree new <branch> <name>`, which branches from the fetched default branch and prints the path. `<name>` is one to three kebab-case words. Switch to it with `EnterWorktree` and that `path`, after leaving the previous one with `ExitWorktree` and `keep`. If that's refused, work with absolute paths and `git -C`.
3. Check that the problem still exists there. If it doesn't, remove the entry, say so and take the next.
4. Fix it test-first, commit, push, open a draft PR the way the repo's instructions say, and set the entry to `PR #<n>`.
5. Invoke `pr-ready`. What it turns up goes on the same list. Start the next follow-up only when this PR's CI is done, or you stopped on it.

If the user chose all of them, entries added along the way count as chosen too. If they chose some, finish those, then show the entries added or changed since you last asked, count the other open and waiting ones, and ask again.

Stop when nothing is left to do, or when every entry left waits for a PR to be merged: list which PRs those are, and say that `/follow-ups` picks the list up again later, in any session.

Use `spinoff` only when the user asks for it for a particular follow-up. Set its entry to `in progress on <branch>` first, and name the entry in the brief and tell that session to keep it up to date with the `follow-ups` skill.
