---
name: follow-ups
description: Keep the repo's list of follow-ups, problems found while working on something else that don't belong in that PR. Use to put a problem on the list, show the list, or do the topics the user chose, one PR at a time
argument-hint: "[add <problem> | do <topics, or all>]"
allowed-tools: Bash(${CLAUDE_SKILL_DIR}/follow-ups-list)
---

Manage the repo's follow-ups: $ARGUMENTS

- **Nothing given:** show the list, then ask which topics to do.
- **`add`:** put the given problems on the list. If none are given, use the one discussed most recently.
- **`do`:** work through the chosen topics.

## The list

There is one list per repo, shared by every session and worktree. Run `${CLAUDE_SKILL_DIR}/follow-ups-list` from the repo to get its path; it creates the file when it's missing. Always get the path that way, as the script also moves lists from where they used to be.

Each entry has:

- a title, the files involved, how it goes wrong, and where it was found, such as a PR
- a topic: a short name shared by the entries that fit together
- a status: `open`, `waiting for <what>` (such as `#<n>`, when it touches code that unmerged PR changes, or a date), `parked: <reason>` (the user doesn't want it done now), `in progress on <branch>`, `PR #<n>`, or `rejected: <reason>`

An entry is one problem, or several with the same cause, so that one status is true for all of it. Entries **fit together** when they have the same cause, or are about the same behaviour in the same code. The same area of the app isn't enough: "sync" is too broad, "the sync cache after switching workspaces" is a topic.

Other sessions write to it too, so read it again right before each change and edit only the entries you mean to. Join entries that turn out to be the same problem, and split one whose parts end up in different PRs. Give an older entry its topic when you come across it. Remove an entry once its PR is merged, but keep the rejected ones, so they aren't argued again.

## Show

List the open and waiting entries by topic, the most harmful topic first, one line per entry with how it goes wrong. Then one line each for the parked ones, those in progress and those with a PR, and only a count of the rejected ones.

## Add

Only add a real problem with a concrete way it goes wrong, or something the user asked for. A vague worry or a matter of taste doesn't go on the list.

A problem that's already on the list, in any status, isn't new: add what was learned to its entry. Put a new one under an existing topic when it fits there, otherwise under a new topic. Write down what's known, so a session that knows nothing about this one can start from it, and mark what's a hunch.

Adding by itself never starts the work: only a session that is doing a topic picks up what fits, by the rules below. Report which entries were added or changed, and how many other open and waiting ones there are, then carry on with what you were doing.

## Do

Only do topics the user chose, or single entries if they chose those. If it isn't clear which, show the list and ask. Choosing is the user's approval to commit, push and open PRs for them, and to run `pr-ready` on those PRs, which marks them ready for review. That includes entries that join along the way. Never pick up a parked entry, or one that needs a decision from the user, without asking.

### Start

1. Finish the PR this session is working on, including its CI.
2. Remove the entries whose PRs are merged. Run `git-cleanup -n`, and if it lists branches or worktrees whose work has landed, offer to run `git-cleanup`. Don't wait for the answer.
3. Pick the checkout for the whole run. That's the current one, unless it has uncommitted changes or another session is working in it. In that case make one worktree with `worktree new <branch> <name>`, which prints its path; `<name>` is one to three kebab-case words. Switch to it with `EnterWorktree` and that `path`. If that's refused, work with absolute paths and `git -C`.

### Each PR

Do one PR at a time, the most harmful topic first.

1. Read the topic's entries again. Skip those another session has taken, and those still waiting. A `waiting` entry whose PR is merged or whose date has passed is open again.
2. Choose what goes in this PR: the entries that make sense under one honest PR title and that a reviewer can take in at once, as a squash merge is reviewed and reverted as a whole. The rest of the topic goes in a next PR. An entry that needs its own deploy or has a risky migration always gets its own PR.
3. When they touch code that an unmerged PR changes, including the PR you just finished, set them to `waiting for #<n>` and take the next topic. Don't stack branches.
4. Start a new branch from the fetched default branch, in the same checkout: `git fetch origin`, then `git switch --no-track -c <branch> origin/<default>`. Skip this if the worktree was just made for it. Before switching, roll back the migrations the previous branch added to the development database, unless its PR is merged. After switching, update what the repo needs, such as dependencies, migrations and running servers.
5. Set the entries to `in progress on <branch>`.
6. Check that each problem still exists there. If one doesn't, remove its entry and say so.
7. Fix them test-first, with a commit per problem. If the PR outgrows its title, set the entries that aren't started back to `open`.
8. Push, open a draft PR the way the repo's instructions say, and set the entries to `PR #<n>`.
9. Invoke `pr-ready`. Don't switch branches until this PR's CI is done, or you stopped on it, as a failure needs this branch. While waiting, you can read the code for the next PR, without editing.
10. When the topic has nothing left to do now, say how it went in one line, such as "Sync cache: 4 done, 2 added, 11 left on the list". If the list keeps growing after several topics, say so: the area may need a redesign rather than more fixes.

### Problems found along the way

They go on the list, and then:

- **It fits this PR's topic, and `pr-ready` hasn't started:** do it in this PR, if there's room by the rule in step 2.
- **It fits, but `pr-ready` has started or there's no room:** it goes in the next PR on this topic. Otherwise the review never ends. Problems this PR causes or makes worse are still fixed in it.
- **It fits another chosen topic:** it's done with that topic.
- **It fits none of them:** if the user chose all, its topic joins the end of the queue. If they chose some, it stays on the list.

### Finish

When the chosen topics are done, show the topics that were added or changed since you last asked, count the other open and waiting entries, and ask what's next.

Before you stop, check whether PRs that entries wait for are merged by now, and do those entries if they were chosen. If all that's left is waiting, parked or needs a decision, list what each is waiting for, and say that `/follow-ups` picks the list up again later, in any session.

Use `spinoff` only when the user asks for it. Set the entries to `in progress on <branch>` first, name them in the brief, and tell that session to keep them up to date with the `follow-ups` skill.
