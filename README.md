# Dotfiles

Config files for macOS. Provisioned declaratively with [`mise bootstrap`](https://mise.jdx.dev/bootstrap.html): the repo-root `mise.toml` describes the packages, dotfile symlinks, login shell and macOS defaults for the whole machine, and `config/mise/config.toml` has the global mise settings and tools.

## Using These Yourself

This is one person's setup, so fork it instead of running the install script as it is. It needs an Apple Silicon Mac, because `/opt/homebrew` is hardcoded.

**Change in your fork:**

- `install.sh` and this README: point the `iain/dotfiles` URLs at your fork.
- `config/git/allowed_signers`: delete my keys, or your machine keeps trusting them. Your own key is added during setup.
- `config/direnv/direnv.toml`: replace `~/iain` in the trusted prefixes.
- `claude/settings.json`: review it, as it uses Claude's auto permission mode and turns on my plugins and remote control.
- `config/iterm/` and `config/wezterm/`: delete them unless you use those terminals, and replace my hostnames and home path in the iTerm one.
- `bin/dotfiles-setup`, its Sol settings: Kagi as web search, and Apple Mail and Calendar hidden (`SOL_HIDDEN_ITEMS`). `config/sol/scripts/calendar.applescript` opens Proton Mail's calendar, so delete it if you don't use Proton.

**Expect these changes to your machine**, and preview them with `mise bootstrap -n`:

- ⌘Space no longer opens Spotlight, freeing it for the Sol launcher, and macOS's ⌘⇧3, ⌘⇧4 and ⌘⇧5 screenshot shortcuts are off in favour of macshot.
- Sol hides Apple Mail and Calendar, and the bootstrap restarts Sol when its settings change or a new Sol command is added.
- Desktop icons are hidden, Finder shows hidden files, and Finder and the Dock restart on every bootstrap.
- Root-owned files are installed: Touch ID for `sudo`, and a pf rule with a LaunchDaemon that forwards local port 443 to pitchfork.
- fish becomes your login shell.
- `DOCKER_HOST` points at Colima, so tools that honour it stop using Docker Desktop.
- Caches and tool data move to the XDG folders, so npm, Go, cargo and Maven download their files again.
- `--force-dotfiles` replaces any existing dotfiles that conflict, so back up yours first.
- `mise bootstrap packages prune` removes Homebrew packages not declared here.

Released under the [MIT License](LICENSE).

## New Laptop Setup

### 1. Run the Install Script

In Terminal.app:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/iain/dotfiles/main/install.sh)"
```

Have your GitHub password and 2FA at hand: no password manager is installed yet, and the GitHub login opens in Safari. [`install.sh`](install.sh) does what the bootstrap can't do for itself, then starts it:

1. **Names the machine.** The status line, Claude's machine context and the signing key's title use it, and a new Mac comes with a name like `Iains-MacBook-Pro`.
2. **Installs Homebrew**, interactively: it asks for your password, and brings the Command Line Tools and with them `git`, which mise needs to clone this repo.
3. **Creates an RSA key and logs `gh` in to GitHub over SSH.** Let it upload that key (not Ed25519, see [NSA advisory](https://words.filippo.io/nsa-advisory/)): the bootstrap clones `~/Code/spectral` over SSH, and mise gets its GitHub token from `gh` (without one, installing tools runs into the 60/hour anonymous API limit).
4. **Adds that key to GitHub again, as a signing key.** GitHub keeps authentication and signing keys apart.
5. **Creates a post-quantum `ssh-mldsa44-ed25519` key** for every SSH server but GitHub, which doesn't accept it yet. It comes after the login, as `gh` would offer to upload it. Give it a passphrase: the Keychain remembers it after first use.
6. **Moves an existing `~/.ssh/config` to `~/.ssh/config.local`**, unless that's already there. The bootstrap links the shared config, which includes `config.local`, and refuses to replace a file.
7. **Installs mise** from `mise.run` (a brewed mise can't `mise self-update`) and bootstraps from this repo, cloned to `~/Code/dotfiles`.

Every step is skipped when already done, so after a failure, run it again: it bootstraps from the existing checkout. Run it as above rather than through `curl | bash`, so its prompts can read the terminal.

In order, bootstrap:

1. Installs Homebrew if missing, then the **`[bootstrap.packages]`** (formulae + casks/fonts), and copies the root-owned **system files**: Touch ID for `sudo`, pitchfork's port forward, and the `sshd` setting that lets Remote Login accept post-quantum keys.
2. Symlinks **dotfiles** (`config/*` → `~/.config/*`, `rc/*` → `~/.<name>`, `claude/*` → `~/.claude/*`, `bin/*` → `~/.local/bin/*`). `symlink-each` links each file individually, so machine-local files like `~/.config/git/config.local` are left untouched. `config.local.example` is excluded, as it's documentation.
3. Writes **macOS defaults**.
4. Sets **fish** as the login shell.
5. Installs the pinned **tools** (`ruby`, `node`, `hk`, …). mise reloads config after step 2, so on a fresh machine this already sees the just-linked `~/.config/mise/config.toml`, and one run is enough.
6. Runs the **`bootstrap` task**: per-machine setup that isn't declarative, then a read-only commit-signing diagnostic. It asks for your git identity, suggesting the name and email of your GitHub account, and writes it to `~/.config/git/config.local`; if it couldn't prompt, run `mise run setup-identity`. It also adds this machine's signing key to `config/git/allowed_signers`, sets up the Claude plugins, and configures Sol.

Re-run the bootstrap from the checkout any time; anything already in its desired state is skipped:

```bash
cd ~/Code/dotfiles
mise bootstrap -n      # preview — changes nothing
mise bootstrap         # apply
mise bootstrap status  # drift from the declared state
```

> The machine bootstrap is in the repo-root `mise.toml`, a project config, on purpose. mise merges `[bootstrap]` across the config hierarchy like `[tools]`, so if it lived in the global config, running `mise bootstrap` in *any* project would also re-apply these packages, dotfiles, and macOS defaults.

### 2. Switch to Ghostty

From here on, work in Ghostty, where fish is now the login shell. Set Firefox as the default browser, and grant the permissions apps ask for on first launch, such as Screen Recording for macshot. Vim installs its plugins the first time it starts.

### 3. Commit Your Signing Key

The bootstrap added this machine's key to `config/git/allowed_signers`, so its commits verify locally. Commit that change, which also tests signing:

```bash
cd ~/Code/dotfiles
git commit -am "Allow Signing Key for $(scutil --get LocalHostName)" && git log --show-signature -1
```

`mise run check-signing` re-runs the diagnostic and prints the exact fix for anything still missing.

### 4. Set Up SSH

`~/.ssh/config` links to [`rc/ssh_config`](rc/ssh_config), which holds only what every machine shares: post-quantum key exchange only, connection reuse, and keys offered only where named. Since this repo is public, hosts, ports, users and which key each host gets go in the untracked `~/.ssh/config.local` (see [`rc/ssh_config.local.example`](rc/ssh_config.local.example)), which the shared config includes first, so its settings win.

Keys:

- **`~/.ssh/id_mldsa44_ed25519`**, the default for every host. It's a hybrid: a login needs both its ML-DSA and its Ed25519 signature, so it holds as long as either does. Not on GitHub, so servers can't match it to your account.
- **`~/.ssh/id_rsa`**, only for GitHub (named in the shared config, as a new Mac's bootstrap clones over SSH before there's a `config.local`) and servers that can't take the hybrid yet, named per host in `config.local`. GitHub publishes it.
- **No plain Ed25519 key**: the [December 2026 NSA advisory](https://words.filippo.io/nsa-advisory/) leaves 256-bit curves out.

OpenSSH 10.5 supports the hybrid key but leaves it out of its defaults. The shared config enables it for `ssh`; for `sshd`, the bootstrap installs `/etc/ssh/sshd_config.d/050-mldsa.conf` on every Mac. Keep the wildcard: OpenSSH 10.6 dropped the name's `@openssh.com` suffix, and its `sshd` refuses every connection if the config has the old name. Keys made with 10.5 must be regenerated for 10.6, and the two versions don't accept each other's.

A server that isn't bootstrapped from here needs that line itself:

```bash
echo 'PubkeyAcceptedAlgorithms +ssh-mldsa44-ed25519*' | sudo tee /etc/ssh/sshd_config.d/050-mldsa.conf
sudo sshd -t
```

Then, for each server:

```bash
# Add the key. Not ssh-copy-id without -f: it tests with a login that the RSA key can pass too.
ssh-copy-id -f -i ~/.ssh/id_mldsa44_ed25519.pub your-server
# Check the server takes it: this should show MLDSA44-ED25519.
ssh -o ControlPath=none -v your-server true 2>&1 | grep -E 'Server accepts key'
```

Once it does, drop that server from the RSA hosts in `config.local`, and remove this machine's RSA key from the server's `~/.ssh/authorized_keys`.

**On a Mac that's already set up**, pull this repo and run `~/Code/dotfiles/install.sh`. It skips what's done, creates the post-quantum key, moves the old `~/.ssh/config` to `config.local` and bootstraps. Then trim `config.local`: drop the `Host *` settings the shared config now has, and any `IdentityFile ~/.ssh/id_ed25519`, which would still offer that key.

## Structure

```
config/
  fish/config.fish    — shell: PATH, aliases, abbreviations
  git/                — git config, global ignore, diff attributes, allowed signers
  ghostty/config      — terminal appearance and keybinds
  rex/init.lua        — Rex key bindings and config
  worktrunk/config.toml — wt: worktree layout, hooks that give each worktree a Rex tab
  mise/config.toml    — global mise settings, XDG + tool storage env vars, pinned tools (languages, jdx's CLIs, kubectl, uv, yq)
  sol/scripts/        — Sol launcher commands (caffeinate, Docker, test data, …)
  colima/             — settings for new Colima VMs
  starship.toml       — prompt theme (single-line, Nerd Font icons)
  vim/                — modular vim config (auto-sourced via glob)
  bat/ fd/ ripgrep/ direnv/ tuicr/ — smaller tool configs
  iterm/ wezterm/     — configs for terminals the bootstrap doesn't install
rc/
  vimrc               — vim entry point (sources files from config/vim/)
  ssh_config          — → ~/.ssh/config: shared settings only, includes the untracked ~/.ssh/config.local
bin/
  dotfiles-setup      — per-machine setup driven by mise tasks (identity, Claude, Sol, signing)
  pitchfork-supervisor — starts the pitchfork supervisor as the user for its LaunchAgent
  worktree            — creates, opens and removes git worktrees as Rex tabs
  git-cleanup         — removes review worktrees once their PR is merged or closed
  rex-worktree        — gives a worktree its Rex tab or session (wt's hooks)
  caffeine, colima-notify — keep the Mac awake; start or stop Colima, for Sol
  bsn, iban           — Dutch test data
claude/
  CLAUDE.md           — global instructions for Claude in every project
  settings.json       — enabled plugins + marketplaces, hooks, permissions
  hooks/ skills/      — session hooks (machine context, worktrees), /spinoff, /pr-ready, /follow-ups
test/                 — bats tests for bin/ and install.sh: `mise run test`
system/               — root-owned files copied (not symlinked) by mise bootstrap
  etc/pam.d/sudo_local                                — Touch ID for sudo
  etc/pf.anchors/dotfiles-pitchfork                   — forwards loopback 443 to pitchfork's proxy on 8443
  etc/ssh/sshd_config.d/050-mldsa.conf                — lets Remote Login accept post-quantum keys
  Library/LaunchDaemons/dev.dotfiles.pitchfork-pf.plist — loads that rule at boot
mise-tasks/           — longer mise tasks as scripts
hk.pkl                — linters hk runs before each commit
install.sh            — first thing on a new Mac: machine name, Homebrew, SSH keys, gh, mise, bootstrap. Outside bin/, so it isn't linked onto PATH
mise.toml             — the mise bootstrap config (packages, system files, dotfiles, login shell, macOS defaults, LaunchAgents, setup tasks)
```

## Managing Dotfiles

Bootstrap is declarative and idempotent, so day-to-day changes are edits to `mise.toml` and the files under `config/`, `rc/`, etc. Run these from the repo:

```bash
mise bootstrap status          # what's drifted from the declared state
mise dotfiles apply -n         # preview dotfile symlink changes
mise run setup-identity        # (re)seed git identity / fish-local
mise run check-signing         # audit the commit-signing chain
mise doctor project            # check drift, GitHub login, signing, pitchfork, FileVault, Gatekeeper and SIP
mise run test                  # bats tests of the scripts in bin/ and install.sh
mise run lint                  # the pre-commit linters (hk.pkl) on every file
```

CI runs both on every push and pull request.

## Upgrading

`mise bootstrap` only installs what's missing; it never upgrades. One task does all the upkeep:

```bash
mise run upgrade -n            # preview — changes nothing
mise run upgrade
```

In order, it:

1. Upgrades **mise** itself, then the **bootstrap packages**, everything else **Homebrew** manages (Homebrew itself, formulae a project installed, casks from before the bootstrap), the **mise tools** and the **uv tools**.
2. Removes what's no longer used: tool versions no config asks for (`mise prune`), and old Homebrew versions and downloads (`brew cleanup`).
3. Re-runs the **Claude setup**, so the tracked settings arrive, then updates the **Claude plugins** (restart Claude to load them) and the **vim plugins**.
4. Relinks any Homebrew formula a failed upgrade left unlinked, which once took `gh` off `PATH`.
5. Lists pending **macOS updates**. It doesn't install them, as they can need a restart: use System Settings or `softwareupdate --install`.

`mise bootstrap packages upgrade` only upgrades what `mise.toml` declares, and leaves casks that Homebrew installed before the switch to bootstrap alone, so `brew upgrade` follows it for the rest and updates Homebrew itself. Casks that update themselves, like macshot, are left to their own updater.
