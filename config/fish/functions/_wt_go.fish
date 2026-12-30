function _wt_go --description 'Run a worktree subcommand and go to the worktree it prints'
  set -l printed (worktree $argv); or return 1
  builtin cd $printed[-1]
end
