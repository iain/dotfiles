function review --description 'Review a GitHub PR with tuicr'
  set -l pr $argv[1]
  if test -z "$pr"
    set pr (gh pr list --json number,title,author \
      --template '{{range .}}{{.number}}{{"\t"}}{{.title}} ({{.author.login}}){{"\n"}}{{end}}' \
      | fzf --height 40% --reverse --delimiter \t --with-nth 1,2 \
      | cut -f1)
    test -n "$pr"; or return
  end

  tuicr pr $pr
end
