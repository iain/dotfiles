#!/usr/bin/env bash
# WorktreeCreate hook: create Claude's worktrees with bin/worktree, so they land
# where wt and the shell put theirs. Claude reads the last line of stdout as the
# path.
set -euo pipefail

input=$(cat)
name=$(jq -r .name <<<"$input")
cwd=$(jq -r .cwd <<<"$input")

# Claude writes the slash of a branch-style name as "+"; the branch keeps it.
cd "$cwd"
# Claude sets this for the commands it runs, but doesn't promise it for hooks.
# It keeps worktrunk's hooks from giving the worktree a tab in Rex.
export CLAUDECODE=1
exec worktree new "${name//+//}"
