---
name: follow-ups
description: Keep the repo's list of follow-ups, problems found while working on something else that don't belong in that PR. Use to put a problem on the list, show the list, or do the topics the user chose, one PR at a time
argument-hint: "[add <problem> | do <topics, or all>]"
allowed-tools: Bash(snag *)
---

Manage the repo's follow-ups: $ARGUMENTS

- **Nothing given:** show the list, then ask which topics to do.
- **`add`:** put the given problems on the list. If none are given, use the one discussed most recently.
- **`do`:** work through the chosen topics.

## The list

`snag` keeps one list per repo, shared by every session and worktree. Run it from the repo or one of its worktrees. If it isn't installed, stop and say so: it comes from `mise run install` in a checkout of `github.com/iain/snag`.

| Command | What it does |
| --- | --- |
| `snag list` | The list by topic; `--all` includes the rejected ones, `--json` has every field and the text |
| `snag show <n>` | Everything about one entry, and the path of its file; `--field path` prints only the path |
| `snag add "<title>" --topic "<topic>" --file <path> --found "<where>" --body -` | Adds an entry, with the text from stdin (a quoted heredoc), and prints its number |
| `snag take <n>…` | Claims open entries for the current branch, all or none |
| `snag sync` | Catches up with GitHub: finds the PR of a taken entry, removes merged ones, and opens entries whose PR was closed or whose wait is over |
| `snag done <n>…` | Removes entries; with `--rejected "<reason>"` it keeps them as rejected |

Each entry has:

- a title, the files involved, where it was found, such as a PR, and a text that says how it goes wrong
- a topic: the part of the project it's about
- a status: `open`, `waiting` (for `#<n>`, when it touches code that unmerged PR changes, for a date, or for something else, such as "a decision from the user: …"), `parked` (the user doesn't want it done now), `in-progress`, `pr`, or `rejected`

`snag add` takes `--waiting-for`, `--parked` or `--rejected` for an entry that doesn't start out open. For any other change, such as another topic, more text, or a new status for an existing entry, edit its file: `waiting` needs a `waiting-for` field, `parked` and `rejected` a `reason`. When you set one back to `open`, remove the fields of its old status.

An entry is one problem, or several with the same cause, so that one status is true for all of it.

Topics keep the list easy to scan, so a topic that only ever has one entry isn't much use:

- Name the part of the project, not the problem or the task: "sync queue", not "the queue and a server error". What goes wrong belongs in the title.
- Use one to three words, without "the" or a verb.
- Pick a name the next entry could share too. If you can't imagine a second one, it's too narrow.
- Use an existing topic when one fits, and split it only when it gets too long to scan.

A topic is usually more than one PR. Entries **fit together** in a PR when they have the same cause, or are about the same behaviour in the same code.

Other sessions write to the list too, so read an entry again right before you edit its file. Join entries that turn out to be the same problem, and split one whose parts end up in different PRs. Keep the rejected ones, so they aren't argued again.

## Show

Run `snag sync`, then `snag list --all --json`. List the open and waiting entries by topic, the most harmful topic first, one line per entry with how it goes wrong. Then one line each for the parked ones, those in progress and those with a PR, and only a count of the rejected ones.

## Add

Only add a real problem with a concrete way it goes wrong, or something the user asked for. A vague worry or a matter of taste doesn't go on the list.

A problem that's already in `snag list --all`, in any status, isn't new: add what was learned to its text. Put a new one under an existing topic when it fits there, otherwise under a new topic. A problem in another project goes on that project's list: use `snag -C <path of its checkout>` for every command, `snag list --all` included, with file paths relative to that repo. If you don't know where its checkout is, ask.

Write down what's known, so a session that knows nothing about this one can start from it, and mark what's a hunch. If earlier problems had the same cause, name the cause and their PRs or entries, as done entries leave the list.

Adding by itself never starts the work: only a session that is doing a topic picks up what fits, by the rules below. Report which entries were added or changed, and how many other open and waiting ones there are, then carry on with what you were doing.

## Do

Only do topics the user chose, or single entries if they chose those. If it isn't clear which, show the list and ask. Choosing is the user's approval to commit, push and open PRs for them, and to run the ready skill on those PRs, which marks them ready for review. That includes entries that join along the way. Never pick up a parked entry, or one that needs a decision from the user, without asking.

The **ready skill** takes a PR to ready for review. It's the repo's own when it has one (`pr-ship` in the monorepo), otherwise `pr-ready`.

### Start

1. Finish the PR this session is working on, including its CI.
2. Run `snag sync`. Then run `git-cleanup -n`, and if it lists branches or worktrees whose work has landed, offer to run `git-cleanup`. Don't wait for the answer.
3. Pick the checkout for the whole run. That's the current one, unless it has uncommitted changes or another session is working in it. In that case make one worktree with `worktree new <branch> <name>`, which prints its path; `<name>` is one to three kebab-case words. Switch to it with `EnterWorktree` and that `path`. If that's refused, work with absolute paths and `git -C`.
4. When the ready skill needs a review mode, such as `pr-ship`'s Ship, Show or Ask, ask for it once and pass it for every PR of this run. The skill can still insist on a stricter one.

### Each PR

Do one PR at a time, the most harmful topic first.

1. Run `snag sync` and read the topic's entries again. Only the `open` ones can be done: the others are taken by another session, or still waiting. When they're the third with the same cause, step back first (below).
2. Choose what goes in this PR: entries of the topic that fit together, make sense under one honest PR title, and that a reviewer can take in at once, as a squash merge is reviewed and reverted as a whole. The rest of the topic goes in a next PR. An entry that needs its own deploy or has a risky migration always gets its own PR.
3. When they touch code that an unmerged PR changes, including the PR you just finished, set them to `waiting` for `#<n>` and go on with the other entries, or the next topic. Don't stack branches.
4. Start a new branch from the fetched default branch, in the same checkout: `git fetch origin`, then `git switch --no-track -c <branch> origin/<default>`. Skip this if the worktree was just made for it. Before switching, roll back the migrations the previous branch added to the development database, unless its PR is merged. After switching, update what the repo needs, such as dependencies, migrations and running servers.
5. Claim the entries with `snag take <n>…`. If it refuses, another session was faster or an entry isn't open any more: choose again.
6. Check that each problem still exists there. If one doesn't, remove its entry with `snag done <n>` and say so.
7. Fix them test-first, with a commit per problem. If the PR outgrows its title, set the entries that aren't started back to `open`.
8. Push, open a draft PR the way the repo's instructions say, and run `snag sync`, which finds the PR.
9. Invoke the ready skill with the `Skill` tool, for every PR, also when you ran it earlier in this session. Do the same for each skill it tells you to invoke. Never do their steps from memory, or replace them with review agents of your own: after a few PRs that quietly drops steps.
10. Don't switch branches, claim entries or start on the next PR, also not in another worktree, until this PR's CI is done, or you stopped on it, as a failure needs this branch. While waiting, you can read the code for the next PR, without editing.
11. When the topic has nothing left to do now, say how it went in one line, such as "Sync cache: 4 done, 2 added, 11 left on the list". If the list keeps growing after several topics, say so, and check whether it's time to step back.

### Step back at the third with the same cause

Three problems with the same cause mean the design invites them, and fixing them one by one only finds the next. Count the ones that are done too: they're gone from the list, so look at the merged PRs. Many entries in one area isn't enough, as they can be unrelated, or the reviews looked hard there.

1. Finish the PR you're on, but don't start another fix for this cause. Only a problem that can't wait, such as lost data, a security hole or a blocked CI, still gets its own fix.
2. Write the user a short proposal: the cause, the problems it led to, the change that makes them impossible, what code it removes, the steps as separate PRs, and what it costs and risks compared with going on one by one. If you can't name a change that rules out the whole group, say so instead of proposing one.
3. Set the open entries with this cause to `waiting` for "a decision from the user: …", put the proposal in the text of one of them, and refer to that one from the others. Go on with the other chosen entries meanwhile.
4. When the user agrees, do the redesign like any other topic, and check each of its entries against the result. When they don't, write that down in the entries, set them back to `open`, fix them one by one, and don't propose it again unless something new comes up.

### Problems found along the way

They go on the list, and then the rules below say when they're done. Claim one with `snag take` when you start on it.

- **It fits together with this PR's entries, and the ready skill hasn't started:** do it in this PR, if there's room by the rule in step 2.
- **It has the same topic, but doesn't fit in this PR, or the ready skill has started:** it goes in a next PR on this topic. Otherwise the review never ends. Problems this PR causes or makes worse are still fixed in it.
- **It belongs to another chosen topic:** it's done with that topic.
- **It belongs to none of them:** if the user chose all, its topic joins the end of the queue. If they chose some, it stays on the list.

### Finish

When the chosen topics are done, show the topics that were added or changed since you last asked, count the other open and waiting entries, and ask what's next.

Before you stop, run `snag sync` once more, and do the entries it opened if they were chosen. If all that's left is waiting, parked or needs a decision, list what each is waiting for, and say that `/follow-ups` picks the list up again later, in any session.

Use `spinoff` only when the user asks for it. Claim the entries with `snag take <n>… --branch <branch>` first, name them in the brief, and tell that session to keep them up to date with the `follow-ups` skill.
