function review --description 'Review a GitHub PR with tuicr in its own worktree tab in Rex'
  set -l pr $argv[1]
  if test -z "$pr"
    set pr (gh pr list --json number,title,author \
      --template '{{range .}}{{.number}}{{"\t"}}{{.title}} ({{.author.login}}){{"\n"}}{{end}}' \
      | fzf --height 40% --reverse --delimiter \t --with-nth 1,2 \
      | cut -f1)
    test -n "$pr"; or return
  end

  # Outside Rex there is no tab to open, so review in place.
  if not set -q REX_BLOCK
    tuicr pr $pr
    return
  end

  # A second review of the same PR goes back to its tab as it was left.
  set -l reviewed_before 0
  if git rev-parse --verify --quiet refs/heads/pr-$pr >/dev/null
    set reviewed_before 1
  end

  set -l printed (worktree pr --focus $pr); or return 1
  set -l path $printed[-1]
  if test $reviewed_before -eq 0
    set -l terminal (rex-worktree open --no-focus $path)
    if test -z "$terminal"
      echo "review: $path has no tab in Rex to run tuicr in" >&2
      return 1
    end
    rex send -b $terminal "tuicr pr $pr"
    rex send-key -b $terminal enter
  end
end
