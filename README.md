<p align="center">
  <img src="logo.png" alt="dotfiles logo" width="300">
</p>

# dotfiles

Personal dotfiles and macOS workstation provisioning.

## Quick start

```bash
# Lightweight bootstrap: symlinks, shell config, utilities
./bootstrap.sh

# Full macOS provisioning (Homebrew, defaults, apps, shortcuts)
./macos_setup.sh [work|personal|server] [--orbstack] [--qmk-toolbox] [--mactex]
```

The default `work` profile includes Slack. `personal` adds personal casks and Mac App Store apps to the shared setup and skips Slack. `server` runs the personal setup and then reduces animations.

All profiles install MacVim, including the `vim` and `mvim` commands. They also install Disbar on Apple Silicon Macs running macOS 27 or later.

OrbStack, QMK Toolbox, and MacTeX are opt-in on every profile. For example, `./macos_setup.sh personal --orbstack --qmk-toolbox` includes both tools. Omitting a flag leaves an existing installation in place.

All profiles remove Homebrew installations of Tor Browser and GitHub Desktop during cask cleanup.

## Repo-local GitHub SSH override

This repo's remote is `git@github.com:soldni/dotfiles.git`, but on this machine the global `~/.ssh/config` can inject the wrong identity via a broad `Host *` stanza. Setting only `-i ~/.ssh/personal` is not enough, because SSH still reads the global config and may offer another key first.

If `git push` starts authenticating as the wrong GitHub account, set a repo-local SSH command that ignores global SSH config entirely:

```bash
git config core.sshCommand 'ssh -F /dev/null -i ~/.ssh/personal -o IdentitiesOnly=yes'
```

Why this works:

- `-F /dev/null` tells `ssh` not to read `~/.ssh/config`.
- `-i ~/.ssh/personal` pins the key for this repo.
- `-o IdentitiesOnly=yes` prevents `ssh` from offering extra identities from the agent or config.

Verify it with:

```bash
GIT_TRACE=1 git push --dry-run origin HEAD
```

You should see Git invoke `ssh -F /dev/null -i ~/.ssh/personal -o IdentitiesOnly=yes ...` and the dry run should succeed.

## What's here

- **Shell config** -- `.bashrc` (shared by bash/zsh), `.tmux.conf`, `.vimrc`
- **Editor/terminal settings** -- Ghostty, Zed, VS Code, Cursor, Fresh, Sublime Text, iTerm2
- **macOS app preferences** -- backed up and restored via `plist_manager.sh` using `defaults export`/`import` (quits and relaunches apps automatically)
- **macOS defaults and shortcuts** -- `macos_setup.sh`, `macos_shortcuts.sh`
- **Utility scripts** -- `home-symlink/.local/scripts/`

## App preference sync

```bash
# Back up all tracked app preferences
./plist_manager.sh backup

# Restore all tracked app preferences
./plist_manager.sh restore
```

The script derives the app name from the preference domain, quits it before export/import, and relaunches afterward. Sensitive keys (license, email, etc.) are stripped automatically during backup.

## IDE backup and restore

```bash
# Back up VS Code, Cursor, Fresh, Zed, and portable Codex settings
./ide_extensions.sh backup

# Limit backup or restore to one target (code, cursor, fresh, zed, or codex)
./ide_extensions.sh backup code
./ide_extensions.sh restore code

# Export or import Fresh configuration
./ide_extensions.sh backup fresh
./ide_extensions.sh restore fresh

# Export or import Zed configuration
./ide_extensions.sh backup zed
./ide_extensions.sh restore zed

# Merge Codex preferences between this checkout and the current machine
./ide_extensions.sh backup codex
./ide_extensions.sh restore codex
```

VS Code and Cursor backups use `extensions.txt`, `settings.json`, and `keybindings.json` under `home-symlink/Library/Application Support/{Code,Cursor}/User/`. The script copies settings and shortcuts from the default user directories on macOS or Linux (respecting `XDG_CONFIG_HOME` on Linux), even if the editor CLI is missing. Missing files are skipped, preserving existing backups.

`home-symlink.sh` already links these config files into the repo, so linked files need no copying. Explicit backup also captures files that have become regular files. Restore copies settings and shortcuts back and replaces installed extensions with the saved list.

Fresh backups live in `fresh/`, outside the symlink tree. Backup and restore copy `config.json`, `tsconfig.json`, and `init.ts` (when present) to or from `${XDG_CONFIG_HOME:-$HOME/.config}/fresh/` on macOS and Linux. Restore replaces old Fresh symlinks with regular files and preserves unrelated local files. Generated `types/` files are not backed up. `bootstrap.sh` restores Fresh configuration after installing the editor.

Zed backups use `extensions.txt`, `settings.json`, `keymap.json`, and `tasks.json` (when present) under `home-symlink/.config/zed/`. The script syncs config to or from `${XDG_CONFIG_HOME:-$HOME/.config}/zed/` on macOS and Linux. `settings.json` is merged (not symlinked/copied wholesale) so per-machine keys are preserved on the destination: `ssh_connections`, `agent_servers`, `edit_predictions.provider`, `agent.inline_assistant_model`, and `agent.default_model`. Zed has no extension-management CLI, so backup builds `extensions.txt` from Zed's installed-extensions index (when available) and from `auto_install_extensions` in `settings.json`, and merges any installed-but-not-declared extensions back into `auto_install_extensions`. Restore updates `auto_install_extensions` in `settings.json` from `extensions.txt`; Zed installs missing extensions automatically on next launch.

### Codex

Backup reads `${CODEX_HOME:-$HOME/.codex}/config.toml` and merges portable settings into [`codex/config.toml`](codex/config.toml). Restore merges in the other direction. Both commands update only selected keys present in the source. They preserve destination-only settings, comments, and nested siblings. A missing source is skipped. Invalid TOML stops the merge before any write.

The snapshot includes model and reasoning preferences, agent limits, memory preferences, selected interface settings, approval preferences, and the built-in permission profile. Project trust, custom permission definitions, MCP servers, plugin installations, paths, credentials, and memory contents stay local.

**The current snapshot selects Full Access.** Both `restore codex` and the unfiltered `restore` apply it. Commands can run outside the workspace without triggering automatic review.

The merge uses Python with `tomlkit`. If the module is missing, `uv` fetches it into an isolated environment on first use. The macOS setup installs `uv`.

See `AGENTS.md` for full details.
