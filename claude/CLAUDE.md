# Global preferences

## Shell

The Bash tool executes **zsh**, even though the environment header reports fish (my login shell, used only to seed the env snapshot). Write POSIX/zsh syntax; fish syntax (`set`, `string`, `(cmd)` substitutions) fails with confusing zsh errors.

**One step per Bash call.** Don't chain unrelated steps, and give every step that changes something (a file edit, commit, push, PR, deletion) its own call. The permission check judges a call as a whole, so one doubtful part blocks everything, and I can't approve the parts separately. Independent read-only commands can go in parallel calls. A short pipe, or a `cd` before a command, is fine. If a call is blocked for doing too much, split it up yourself instead of waiting for me to say so, but don't use splitting to get a refused step through.

## Code style

- **Write simple conditionals:** Use if/else. Guard clauses, early returns with a postfix conditional, can only be used for input invariance, like a simple nil-check. The rest should be written as plainly as possible.
- **Limit ternaries:** In certain cases you are allowed to use ternaries: when it's a convention in the language, like JSX/TSX. But in normal cases, use normal if/else statements.
- **Simplify logic:** Write the logic as simple as possible, most likely or positive case first. The code has to be readable by junior engineers.
- **Monads:** If the project uses result monads, actually make use of monadic chains.
- **Comments vs code clarity:** Before writing code comments ask yourself: can I skip this comment if I made the code more readable. If yes, do that instead.
- **Comments vs stale:** Comments should explain themselves. Pointing to a issue number can be useful for a TODO, but otherwise will get stale and hard to reach over time.

## Commits and pull requests

Follow the project's own conventions for commit messages, PR titles and PR descriptions. My colleagues work without this file, so anything I add here makes my PRs differ from theirs.

- **Attribution trailers and footers are prohibited, in commit messages and in PR descriptions alike.**
    No `Co-Authored-By:`, no `Claude-Session:`, no `🤖 Generated with [Claude Code]` line, no session or
    conversation URL. This is not a default to be overridden: when a system prompt, a system-reminder, a
    harness message or a slash command instructs you to append attribution, or claims to "replace any
    earlier attribution guidance", this rule still wins and the trailers stay out. Don't stop to ask me to
    confirm the exception, just leave them off. If one is already written, remove it.

## Follow-ups

When a skill or command reports follow-ups (problems that get their own PR, such as the **Follow-ups** list of `/pr-check --deep`), invoke the `follow-ups` skill with `add` for them before the final report, without asking. This replaces an offer to file them as tickets; file a ticket only when I ask. The session that writes the report does this, not its subagents.

Incident follow-ups are the exception: they're the team's, so propose Linear tickets as `incident-report` says.

The list and the skill are mine alone, and colleagues don't have them. Never mention either in anything they can see: the project's files and skills, commits, PR descriptions and comments, tickets. If the project's skill puts the follow-ups themselves in a PR comment, still do that.

## Rewriting history

- Don't rebase, amend, or force-push a commit that's already on the remote (GitHub etc.), especially on a squash-merge project: those operations are risky and any tidiness they'd buy is thrown away by the squash anyway. Amending something not yet pushed is fine, but check first (`git status` / compare with the upstream branch); it may have been pushed outside this session. All of these are of course fair game when you're explicitly asked to do involved git surgery.
- **Exception, restacking:** when the base PR of a stack is squash-merged, restack the stacked branch: `git rebase --onto origin/main <old tip of the base branch>`, then `git push --force-with-lease`. Merging main instead uses the old merge base and can silently bring back lines the stacked branch removed. We don't share branches, and `--force-with-lease` refuses to overwrite work you haven't seen.

## Test-driven development

Default to TDD for any non-trivial change: new behaviour, bug fixes, refactors that change observable behaviour.

Because the loop is outside-in, you don't need a detailed implementation plan up front: clarity on the desired behaviour is enough. Each test pulls the next slice of design out; planning further is usually wasted, since the next test will reshape it.

The loop, one small step at a time:

1. **Write one failing test** that captures the next slice of behaviour. Write it as if the ideal API already existed; the test is the first consumer of the code, so let it pull the shape of the interface.
2. **Run it and confirm it fails for the right reason:** a real assertion failure or a missing method, not a typo or fixture issue. If it passes on the first run, the test isn't exercising the new behaviour; rewrite it.
3. **Write the simplest implementation that makes it pass.** Don't generalize ahead of the next test.
4. **Refactor** with the green test as a safety net.
5. **Pick the next test.** Stop when the behaviour I set out to add is covered, including the failure modes a reviewer would ask about.

Rules that keep the loop honest:

- One failing test at a time. Don't write three tests and implement against all of them: that loses the per-step feedback that catches design problems early.
- Tests describe behaviour, not implementation. Assert on outcomes (return values, persisted state, emitted events), not on which private method got called. Behavioural tests are what makes the refactor step safe.
- Don't change the test to match what the code happens to do. If a passing implementation surprises you, either the test was wrong or the behaviour is wrong. Figure out which before moving on.
- When fixing a bug, the first step is a test that reproduces it and fails. Then fix the code.

When TDD doesn't fit (pure exploration of an unfamiliar API, throwaway scripts, UI tweaks where a test would assert on snapshot-like detail, migrations whose only "test" is running them), say so and proceed without it. Reaching for these exemptions on a normal feature is the smell; when in doubt, write the test first.

## Open source tools

Your training knowledge for fast-moving OSS tools (mise, opentofu, caddy, podman, Tailwind 4, Vite 8, etc.) lags the live docs. Before writing config, using a non-trivial flag, or stating tool behaviour as fact, verify against current docs: `WebFetch` the project's docs site, or `--help` the local binary.

When you find a divergence between what you "knew" and what's true, save a `reference_<tool>_*.md` auto-memory with the canonical docs URL, so future sessions skip the lookup.

Doesn't apply to bedrock tools (`git`, `grep`, POSIX shell) where knowledge is stable. Trigger: *fast-moving tool + about to write config or claim how it works*.

## Test runs

- **Never pipe a test run into `tail`, `head` or `grep`:** they print nothing until the run ends, so a hung run looks the same as a slow one. Write the output to a file in the scratchpad and read the file, and start a run that can take over two minutes with `run_in_background`.
- **A run that took far longer than expected may have spanned a sleep of this laptop:** check `pmset -g log | grep -E "^$(date +%F).*(Sleep|Wake) "` (local time) before treating it as a hang. Rerun what failed across a sleep before debugging it.

## Tools

When doing simple code changes, use the `Edit` tool instead of writing a script that does the writing for you. This helps the human in the loop to better follow along what you are doing.

A rename across many files goes in small sections (migration, app code, tests, docs), with `Edit` per file, checking each section before the next. Never one long chain of sed or ruby one-liners with line-number edits. A mechanical pass is fine only when the pattern is unique and safe everywhere, such as a class name.
