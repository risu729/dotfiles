# 🐿 Risu's Dotfiles

My development environment for Windows 11, WSL2 (Ubuntu), and macOS, managed
with [mise](https://mise.jdx.dev/). Windows hosts desktop apps; WSL2 and macOS
share shell configuration and command-line tools.

## Installation

Choose the platform to configure. The Windows installer also handles WSL2.

### Windows 11

Set up Windows without a Microsoft account to avoid automatically installing
OneDrive. During initial setup, stay disconnected from the internet, press
`Shift + F10`, and run:

```cmd
start ms-cxh:localonly
```

Continue with **I don't have internet**. Update Windows to the latest version
and uninstall OneDrive if present, then run in Windows Terminal:

```powershell
powershell -c "irm dot.risunosu.com/win | iex"
```

This also sets up WSL2 with the personal profile. After installation, restore
[PowerToys settings][powertoys-backup]
from the backup in [`win/`](win/).

[`mise.windows.toml`](mise.windows.toml) uses the existing mise dotfile merge
to apply [`win/codex.toml`](win/codex.toml) on native Windows. With mise
2026.11.3 or newer, run from this checkout in Windows PowerShell:

```powershell
mise bootstrap dotfiles apply "~/.codex/config.toml/windows" --dry-run
mise bootstrap dotfiles apply "~/.codex/config.toml/windows" --yes
```

The selected entry merges only its setting into
`%USERPROFILE%\.codex\config.toml`, preserving other client settings. Adjust
`C:\Users\risu\Codex` in the source for a different Windows user. Restart Codex
before a new projectless chat. Existing chats stay in place; Drive backup
exclusion is a separate setting.

Remove unnecessary pre-installed software and install these apps separately:

- [Lenovo Vantage](https://www.lenovo.com/us/en/software/vantage)
- [Minecraft Launcher](https://aka.ms/minecraftClientGameCoreWindows)
- [LINE](https://desktop.line-scdn.net/win/new/LineInst.exe)

[powertoys-backup]: https://learn.microsoft.com/windows/powertoys/general#backup--restore

### WSL2

For an existing or reset WSL2 environment, run in Bash:

```bash
bash -i <(curl -fsSL https://dot.risunosu.com/wsl)
```

The WSL2 and macOS commands use process substitution (`<()`) so the script
comes from a file descriptor while standard input stays available for
interactive prompts. Piping into Bash would use standard input for the script.

### macOS

Run in a terminal:

```bash
bash <(curl -fsSL https://dot.risunosu.com/mac)
```

When the Xcode Command Line Tools are missing, the installer installs them
with `softwareupdate` after asking for your password; this can take several
minutes. The installer sets up mise, desktop apps, system preferences, and
shared dotfiles.
Homebrew itself is not required. Log out and back in for keyboard, mouse, and
trackpad preferences to take effect.

The trackpad scrolls and taps like a Windows touchpad. macOS applies its scroll
direction to the mouse too, so reverse the mouse once: connect the Logitech
mouse, open **Point & Scroll** in Logi Options+, select the scroll wheel, and
set its direction to **Standard**. Mice from other vendors keep the trackpad's
direction.

[Kanata](https://github.com/jtroo/kanata) remaps the built-in keyboard once you
approve its driver and two privacy permissions. When run in a terminal, the
installer opens the matching System Settings panes at the end and waits for you.
To check or repeat this later:

```bash
~/.ghr/github.com/risu729/dotfiles/macos/check-kanata.sh --guide
```

macOS keeps zsh as the login shell. A managed block in `~/.zshrc` loads the
shared configuration while preserving machine-local lines.

### Profiles

The WSL2 and macOS commands above install the shared configuration. Add
`?profile=personal` to include my Git identity and commit signing, SSH hosts,
personal repositories, and extra tools:

```bash
bash -i <(curl -fsSL "https://dot.risunosu.com/wsl?profile=personal")
bash <(curl -fsSL "https://dot.risunosu.com/mac?profile=personal")
```

The profile is saved in `~/.config/mise/miserc.local.toml` for later runs. To
return to the shared profile, remove its `env` line and rerun the installer.
Existing personal-profile links may remain.

## Updating and Choosing a Revision

Rerun the installer to update and reapply the configuration. On WSL2 and macOS,
the checkout lives at `~/.ghr/github.com/risu729/dotfiles`.

On Windows, rerunning installs missing apps without upgrading installed ones.
CrystalDiskInfo, the one app whose updates this repository manages, is upgraded
with a named mise command. See
[Windows update ownership and commands](win/README.md).

Add `?ref=<branch-tag-or-commit>` to an installer URL to select a revision, or
combine it with a profile:

```bash
bash <(curl -fsSL "https://dot.risunosu.com/mac?profile=personal&ref=main")
```

An explicit ref leaves the Unix checkout detached at that revision. A later run
without `ref` returns to the default branch and updates it. Commit or stash
local changes before switching revisions.

When running the Unix installer directly from a clone, use `DOTFILES_PROFILE`
and `DOTFILES_REF` for the same options:

```bash
DOTFILES_PROFILE=personal DOTFILES_REF=main bash unix/install.sh
```

## On-Demand Tools and Offline Use

Optional global and personal CLI tools use mise's
[lazy installation](https://mise.jdx.dev/dev-tools/shims.html#lazy-tools): setup
creates command shims, and the first invocation downloads the locked tool.
Normal `mise install` skips these tools. Shell startup tools, runtimes, backend
prerequisites, bootstrap integrations and repository check tools remain eager.
Personal tools are still selected only by the personal profile.

Before going offline, provision all tools for the saved profile from your home
directory, outside any project that might override the global declarations:

```bash
mise --cd "$HOME" install --include-lazy --locked
```

To provision the personal profile explicitly, add `-E personal` before
`install`. This installs mise tools; it does not cache future dependency
downloads, apps or Git repositories. To install just one deferred tool, use
`mise install glab`, for example, with the personal profile active. After
manually changing a lazy configuration, run `mise reshim` to refresh its command
shims.

## Tool Installation Layout

Repository bootstrap and shared global tools use mise's experimental
[identity install layout](https://mise.jdx.dev/dev-tools/install-layout.html).
New installations distinguish backend, platform, install options, and locked
artifacts or dependency graphs, so variants of the same tool version can
coexist. Use `mise where`, `mise which`, or `mise exec` to find the selected
installation; a hardcoded version path follows only its most recently installed
variant. Rust, dotnet, and `http:` tools retain their backend's existing layout.

Existing installations stay in place. To inspect an optional migration, run
`mise installs migrate --dry-run` outside projects, then migrate selected tools
with `mise installs migrate node`, for example, while they are not in use.
Migration reinstalls tools when possible and can otherwise relocate their
existing files behind a version link. Bootstrap does not migrate them
automatically.

Keep `installs/.mise/` with the installs directory when backing it up. Windows
also needs the separate `i/` install store. The experimental catalog format may
change between mise releases. To return to legacy installs, set
`install_layout = "legacy"` in both [repository settings](mise.toml) and
[global settings](unix/home/.config/mise/config.toml) (or temporarily export
`MISE_INSTALL_LAYOUT=legacy`). Existing hashed directories remain; older mise
versions may need tools reinstalled to select the intended variant.

## Customization

Shared packages, macOS preferences and bootstrap hooks are in
[`bootstrap.toml`](.config/mise/conf.d/bootstrap.toml) and
[`bootstrap-hooks.toml`](.config/mise/conf.d/bootstrap-hooks.toml) under
`.config/mise/conf.d/`. Tools and dotfile mappings are in
[`mise.toml`](mise.toml), with platform overrides in
[`mise.linux.toml`](mise.linux.toml) and [`mise.macos.toml`](mise.macos.toml).
Personal additions are in [`mise.personal.toml`](mise.personal.toml). Edit these
when adapting the setup for your own machines.

Dotfile groups own their file overrides as well as their directory trees. The
`codex` group includes shared, MCP, and Windows config merges; `config` includes
the shared discovery template, machine-local profile merge, and personal/OS
variants. The `local` group includes Linux launchers and desktop integration.
All groups apply by default. To select complete groups, set this in
machine-local mise config:

```toml
[bootstrap]
dotfile_groups = ["codex", "config"]
```

Entries outside group targets, such as SSH and Claude
Code settings, still apply independently. Deselecting a group leaves its files
and merged keys in place; it stops applying that group on later runs.

On macOS, machine-local Claude Code credentials can go in
`/Library/Application Support/ClaudeCode/managed-settings.d/*.json`; the
installer manages `~/.claude/settings.json`.

For the personal WSL Cloudflare Tunnel, provision or rotate the remotely managed
tunnel token from the repository root:

```bash
mise -E personal,cloudflare-tunnel dot apply --prompt-secrets --yes --force \
  '~/.config/cloudflared/tunnel-token'
systemctl --user restart cloudflared.service
```

mise prompts for the token without echoing it, or reads
`CLOUDFLARE_TUNNEL_TOKEN` if supplied by a secret manager. Its secret template
writes a regular file at `~/.config/cloudflared/tunnel-token` with permissions
`0600`. `--force` allows replacing an existing manually provisioned token. A
missing or empty input fails without replacing the file. Restart the service
after a successful apply so it reads the new token.

The `cloudflare-tunnel` profile is only for this explicit token operation; do
not persist it in `miserc.local.toml` or use it for normal installation.
Ordinary bare and personal bootstraps neither require a token nor change an
existing one. The template is selected only on Linux with both profiles enabled.

The personal profile includes `glab`. To authenticate with UNSW CSE GitLab:

```bash
glab auth login --hostname gitlab.cse.unsw.edu.au --git-protocol https
```

## Contributing

See [AGENTS.md](AGENTS.md) for development and maintenance notes, including
[bootstrap inspection](AGENTS.md#bootstrap-inspection) before applying changes.

## License

[MIT](LICENSE)
