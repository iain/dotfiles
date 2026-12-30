# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

A public macOS dotfiles repo: configs in `config/`, rc files in `rc/`, Claude's config in `claude/`, scripts in `bin/`. The repo-root `mise.toml` declares the whole machine, applied with `mise bootstrap`. `README.md` covers setting up a new Mac, the phases of a bootstrap, the directory layout and upgrading. Scripts and configs explain themselves in their comments, so read those before changing one, and put new explanations there rather than here.

## Commands

```bash
mise bootstrap -n      # preview — changes nothing
mise bootstrap         # apply; only installs what's missing, never upgrades
mise bootstrap status  # show drift from the declared state
mise doctor project    # check drift, Claude setup, GitHub login, signing, pitchfork, Rex and macOS security
mise run test          # bats tests of the scripts
mise run lint          # the linters in hk.pkl, on every file
mise run upgrade [-n]  # upgrade everything and clean up
```

## Bootstrap Rules

- **Keep `[bootstrap]` and `[dotfiles]` out of `config/mise/config.toml`.** It's linked to the global mise config, which mise merges into every project, so `mise bootstrap` in any project would apply them. It holds only `[settings]`, `[env]` and `[tools]`.
- **mise tools or Homebrew packages:** a tool goes in mise `[tools]` when projects pin its version (`kubectl`), mise depends on it (`uv`), or a project pins it and you also want it globally in the terminal (`yq`). It's a `brew:` package when something runs it outside mise: vim from the Dock (`ripgrep`, `fzf`, `jq`), git in GUI apps (`git-delta`), `config.fish` before `mise activate` (`starship`, `zoxide`), and `gh`, which mise itself calls. Libraries and services are Homebrew's too.
- **mise comes from `https://mise.run`**, never Homebrew: a brewed mise can't `self-update`.
- **Don't run `mise bootstrap packages prune` from here** without checking: it also removes packages that only other projects declare.
- **Don't follow `brew doctor`'s advice to reinstall casks.** mise installs them without Homebrew's metadata, so invalid Caskroom directories are expected.
- **Tool upgrades are deliberate:** mise's `tool_update.global_auto` stays off, so a major version can't land mid-work.
- **Team settings** (privacy, firewall, screen lock) come from the private `zvasva/mac-setup`, through the `include` in `mise.toml`. Change them there. It can add hooks and root-owned files, so it's pinned to a commit: review the team's diff before bumping the SHA. An include may only hold `[bootstrap]`.
- **Uncommitted changes in `~/Code/spectral` fail the whole bootstrap.** Commit or stash them first.
- **Prefer declarative macOS defaults** (`defaults`, or `defaults_entries` for `-currentHost` and keys inside a dict) over the `post-defaults` hook: they get drift detection.
- What mise can't declare is in `bin/dotfiles-setup`, one idempotent subcommand per mise task.
- `install.sh` runs before anything is installed, so it must work with macOS's bash 3.2. It's at the root so it isn't linked onto PATH.

## Dotfile Links

- `config/`, `claude/` and `bin/` are linked file by file, so untracked machine-local files can sit beside the links. A new file there needs a `mise bootstrap` to be linked; a new `rc/` file also needs its own entry in `mise.toml`.
- **The repo is public.** Hosts, identities and secrets go in the untracked `~/.ssh/config.local`, `~/.config/git/config.local` and `~/.config/fish/config.local.fish`.
- **`claude/settings.json` isn't linked.** `~/.claude/settings.json` is the machine's own file, which Claude writes to. `mise run setup-claude` merges the tracked one in: objects key by key, anything else, lists included, replaced. So put shared settings in the tracked file and machine-only ones in the machine's. A key removed from the tracked file stays on each machine, which is why the empty `Stop` list is there.
- **Sol's `config.json` isn't linked either:** Sol rewrites it, so `dotfiles-setup sol` merges settings in. The same goes for the herdr app's `settings.json` (`dotfiles-setup herdr`).
- `system/` files are copied, never linked: root must not read files the user can edit.
- `claude/CLAUDE.md` is the global instructions for every project, not for this repo.

## Paths and XDG

`[env]` in `config/mise/config.toml` sets the XDG base dirs and points tools that ignore them the right way: settings and credentials in config, installs in data, anything re-downloadable in cache. It's in mise rather than fish so it reaches mise tasks and pitchfork daemons too.

- **Never hardcode `~/.local/share`, `~/.cache` or `~/Library/...`.** The work laptop has them elsewhere. The vars may be unset outside fish (git hooks, apps from the Dock), so fall back to the default: `${XDG_DATA_HOME:-$HOME/.local/share}` in shell, `g:xdg_data_home` and `g:xdg_state_home` in vim.
- Before redirecting a tool, check that it honours the variable. Setting an XDG var can also move a tool that otherwise uses `~/Library` (k9s does this), so move its existing data along.

## Worktrees

- Scripts make worktrees only through `bin/worktree`, which uses worktrunk (`wt`). The herdr app makes its own, in the same folder (`HERDR_SETTINGS` in `bin/dotfiles-setup`).
- Every `hc` command, even `hc server status`, starts herdr's core when it isn't running. A script that only wants to look checks for its socket first, as `bin/git-cleanup` does.
- `config/fish/functions/wt.fish` and `completions/wt.fish` are worktrunk's own. Don't run `wt config shell install fish`, which would write through the links.
- In tests, `hc` and `herdr-app` are stubs that report herdr isn't running (`test/test_helper.bash`). Never let a test reach the real ones, which would open and close real spaces.

## Pitchfork

The supervisor runs as the user from the `dev.mise.pitchfork` LaunchAgent (`bin/pitchfork-supervisor`). Its proxy listens on 8443, and a root-owned pf rule forwards loopback 443 to it.

- **Never run pitchfork as root:** no `sudo pitchfork …` (`boot enable` included), no `settings.supervisor.user`. It runs user-writable files, so any code running as the user could become root.
- **Restart it with `pfr`**, also after upgrading it. `pitchfork supervisor start --force` replaces it with a copy launchd doesn't manage.
- **Set the proxy port only in the wrapper.** Pitchfork puts the port in the URLs it prints, and 8443 can't be reached directly while the forward works, so don't test with `:8443` either.
- **If `https://*.localhost` stops answering**, run `mise doctor project`. If only the forward is down: `sudo launchctl kickstart system/dev.dotfiles.pitchfork-pf`.
- **After changing the pf rule or its plist**, launchd needs a reload: the commands are in `mise.toml`, above the pitchfork agent.

## Other Traps

- **Colima on m1 is a live home server**, owned by `infra/m1`: never interrupt it. Elsewhere, start and stop it by hand. Never use `brew services start colima`, which creates an empty VM in `~/.colima`. The template in `config/colima/` only applies to new VMs.
- **SSH:** only post-quantum key exchange, and never Ed25519 keys (see `rc/ssh_config`). m1's login shell is fish, so pipe remote scripts to `sh -s`.
- **Sol scripts** (`config/sol/scripts/`) get a PATH without `~/.local/bin` or mise, so call this repo's scripts by full path. Shell scripts pop up an output panel, so use AppleScript for commands without useful output.
- **Vim:** files in `config/vim/` are sourced by a glob, except those starting with `_`, which are sourced explicitly.
- **Fish:** `mise activate` exports the XDG vars, so anything in `config.fish` that reads them goes after it.

## Conventions

- Commit messages: **short, imperative, title case** (e.g. `Add Pagination to Query Endpoint`). No bullet-point bodies unless a single sentence of context is genuinely needed.
- Scripts in `bin/`, `claude/` and `install.sh` have bats tests in `test/`. Mise tasks longer than a line or two go in `mise-tasks/`, so shellcheck covers them.
- CI runs the tests (on macOS) and linters (on Linux) without mise, as `mise.toml` includes a private repo. A new check must work without mise, and what it needs is installed in `.github/workflows/ci.yml`.
- Git commits are signed with SSH.
