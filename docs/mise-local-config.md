# Machine-Local Mise Configuration

Shared discovery defaults remain in `~/.config/mise/miserc.toml`. Bootstrap
merges only the selected profile into `miserc.local.toml`, preserving other
machine-local keys and comments. A checkout's `.miserc.local.toml` can override
the machine choice. This repository's `.gitignore` excludes it; the global Git
ignore file holds only operating system and editor files, so another repository
must exclude it itself.

New global tools, packages, and dotfiles go to the local fragments under
`~/.config/mise/conf.d/90-tools.local.toml`, `91-packages.local.toml`, and
`92-dotfiles.local.toml`. These are regular machine-owned files, not repository
symlinks. Their `.local.toml` names keep their locks in `mise.local.lock`,
separate from the shared `mise.lock` and its dependency sidecars.

Existing declarations stay in their owning file. To promote a machine-local
addition into shared dotfiles, edit the repository declaration, remove the local
entry, and regenerate the shared lockfile. To override an existing shared tool
locally, use an explicit path, for example:

```sh
mise use --path ~/.config/mise/config.local.toml node@26
```

A command updating entries owned by different files may require `--path`.
Write targets route only new entries; they do not move existing tools. Explicit
project paths continue to work normally.

## Platform Configs

The shared `miserc.toml` sets `auto_env = true`, so mise loads
`config.linux.toml` or `config.macos.toml` next to the global config, and
`mise.linux.toml`, `mise.macos.toml` or `mise.windows.toml` in this repository,
whose `.miserc.toml` sets it too. The installer exports `MISE_AUTO_ENV=true`
before `miserc.toml` exists. This adopts the default that mise 2027.6.0
introduces for an unset `auto_env`, so the flip changes nothing here.

From mise 2026.12.0, a run that leaves `auto_env` unset warns that it found a
platform config, such as `config.linux.toml`, which 2027.6.0 will load. An
installed machine never leaves it unset. Pointing `MISE_CONFIG_DIR` at
`unix/home/.config/mise` in a checkout does, outside the repository: the
directory holds the `miserc.toml.tera` source, not a rendered `miserc.toml`. Set
`MISE_AUTO_ENV=true` there to match an installed machine, as
`mise-tasks/verify/mise-backends` does. Do not set `auto_env = false` to silence
the warning: the platform configs would stop loading.

## Automatic Agent Updates

Bootstrap merges Codex and Claude overrides into the regular machine-owned
`config.local.toml`. Their `auto_update = true` setting checks at most once per
`tool_update.check_duration` (24h by default) and preserves their existing zero
release-age overrides. Other global tools and project pins do not opt in. No
separate update daemon or package-manager self-update is enabled.

Mise updates an installed agent before shim/exec launches, or in the background
at an activated shell prompt. Offline, CI, locked execution, and project tool
overrides suppress the relevant updates. A failed update keeps the installed
version; inspect `mise doctor` for the error.

The local declarations use `mise.local.lock`, leaving the shared global lock
under Renovate's control. Commit shared-tool changes through the normal PR
workflow. Local agent updates are per-machine state and need not match another
machine's latest agent version.

Before a locked bootstrap installs tools, a Bash seed step copies Codex and
Claude native records verbatim from the generated shared lock into a new
`mise.local.lock`. It validates the generated source's version 5 TOML, refuses
symlinked local locks and non-native agent backends, and atomically creates the
file without replacing any existing machine-owned state. It requires no Bun or
Python before tools. An existing valid lock containing both agents is left
byte-for-byte unchanged, including older formats supported by mise.

If write targets or another process already created a local lock without both
agents, bootstrap stops without changing it. Initialize missing agent records
through mise's native writer, then rerun bootstrap:

```sh
mise --cd "$HOME" lock --global --local codex claude
```

This one-time migration may resolve currently available agent versions; native
mise locking preserves other local records. The seed hook does not attempt to
merge an existing lock because it cannot share mise's private writer mutex.

If an agent later moves to an npm or PyPI backend, update this migration to
handle its generated dependency sidecars before enabling that backend. Shared
lock records are never edited or advanced by the seed step.
