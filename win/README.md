# Windows Applications

Run these commands in **native Windows PowerShell 5.1 or PowerShell 7**, from a
checkout of this repository (a WSL UNC checkout also works). The full installer
requires Windows 11 24H2 / build 26100 or newer and elevation. Package
operations may prompt for elevation; use the same Windows account that owns the
apps. WSL's Linux mise cannot run the WinGet bootstrap manager.

```powershell
# Install native mise if missing, remove a WinGet mise, then install missing
# applications.
.\win\packages.ps1 -Action Apply -BootstrapMise

# Read-only status and preview (require winget.exe and native mise.exe on PATH).
.\win\packages.ps1 -Action Status
.\win\packages.ps1 -Action Apply -DryRun
```

`packages.ps1` loads only [`mise.toml`](mise.toml). It suppresses hooks and
config environment directives, and restores its process configuration after
success or failure. It does not execute the Unix root bootstrap, install
development tools, or modify the user's mise configuration. The config's
`min_version` guards the WinGet manager; Windows CI tests the mise
version pinned in the workflow.

The full Windows installer invokes `Apply -BootstrapMise` after WSL setup and
applies the [PowerToys settings](#powertoys-settings), persists WSLENV, and
removes desktop shortcuts. Standalone package commands do not remove shortcuts.

## After Installing

The installer cannot sign in to apps. Do these once on a new machine, in this
order. Apps from `mise.toml` that are not listed need no setup.

1. **Bitwarden**: sign in, unlock the vault and enable the SSH agent in the
   settings. Git in WSL signs commits and reaches SSH hosts with its keys
   through `wsl2-ssh-agent`.
2. **Google Chrome Beta**: sign in, turn on sync and make it the default
   browser.
3. **Git in WSL**: the installer opens the GitHub sign-in at its end. If it
   failed or was closed, run
   `~/.ghr/github.com/risu729/dotfiles/unix/setup-git.ts` in WSL. Check signing
   with a test commit, then [clone the private repositories](../README.md#wsl2)
   that the installer skipped.
4. **Cloudflare WARP**: finish the first run and sign in to the Zero Trust
   organization.
5. **Google Drive**: sign in and choose what to sync.
6. **Visual Studio Code Insiders**: sign in and turn on Settings Sync.
7. **Claude** and **ChatGPT**: sign in. For ChatGPT, also apply the
   [Codex setting](../README.md#windows-11).
8. **Discord Canary**, **Zoom** and **Termius**: sign in.
9. **Logi Options+**: connect the devices and check their settings.

Install the apps that WinGet does not cover from the
[main README](../README.md#windows-11).

## Installation and Updating Are Separate

Every declaration is unpinned (`latest`). During **Apply**, any version that
WinGet recognizes as installed satisfies it, including a newer version installed
by the app itself. It installs missing apps only. This is installed-state
recognition, not brew-cask's bundle adoption; WinGet has no `adopt` option in
mise. An unregistered/portable app that WinGet cannot identify is not adopted:
inspect status before applying to avoid a second installation.

CrystalDiskInfo Aoi is the one app whose updates this repository manages (see
[Update Ownership by Application](#update-ownership-by-application)). Upgrade it
by name with native mise, from outside the checkout so that the Unix root config
is not loaded. Preview first:

```powershell
Set-Location ~
$app = 'winget:CrystalDewWorld.CrystalDiskInfo.AoiEdition'
mise.exe bootstrap packages upgrade $app --dry-run
mise.exe bootstrap packages upgrade $app
```

A named package is upgraded only if it is installed, and no other package is
touched. WinGet/installer failures stop the command and are not suppressed.

Do not run `mise bootstrap packages upgrade` without a package name against
`win/mise.toml`, or `winget upgrade --all`: these also upgrade the excluded
apps. No WinGet pins are created, so other package managers remain outside this
policy. `mise upgrade` updates development tools, not these apps. mise's
packages `apply --update` refreshes source metadata when installing missing
packages; it is **not** an app-upgrade command. Upgrade refreshes metadata
itself.

mise itself comes from its [official PowerShell script][s25], not from WinGet
(risu, 2026-11-17): the WinGet package can lag releases by days and disables
`mise self-update`. `-BootstrapMise` installs the `min_version` of `mise.toml`
to `~\.local\bin`, which the script adds to the user `Path`, then uninstalls the
`jdx.mise` WinGet package that this repository used before. mise's tools and
cache are stored elsewhere and stay. An existing `~\.local\bin\mise.exe` keeps
its version; update it with:

```powershell
mise self-update
```

## Update Ownership by Application

Checked against vendor documentation and the WinGet manifests on 2026-09-26
(Claude and ChatGPT on 2026-12-11).
"Excluded" means no command here upgrades that app, **even if its automatic
updater is disabled**. Review its settings after install; exclusion alone does
not enable an updater. Optional or externally controlled updaters are
conservatively excluded too.

- **Google.Chrome.Beta** (Excluded):
  [Google updater][s1]; relaunch to
  finish.

- **Discord.Discord.Canary** (Excluded): App updater;
  [Discord's updater documentation][s2].

- **Anthropic.Claude** (Excluded): The desktop app
  [updates itself][s23]; restart may be needed.

- **OpenAI.ChatGPT** (Excluded conservatively): The vendor ships the app's
  [updates][s24]; verify after install.

- **Bitwarden.Bitwarden** (Excluded):
  [Installed desktop distributions auto-update][s5];
  portable is different.

- **Zoom.Zoom** (Excluded):
  [EXE auto-updates by default; MSI does not][s6].
  WinGet currently supplies MSI. Enable/review
  [Enterprise Auto Update][s7], or update manually. Existing
  EXE installs must also remain untouched.

- **Microsoft.PowerToys** (Excluded):
  [Built-in update controls][s8];
  verify automatic download/install settings.

- **Microsoft.PowerShell.Preview** (Excluded):
  [Windows/MSIX or Microsoft Update][s9],
  depending on installation; current WinGet preview is MSIX. Verify updates for
  the installed channel.

- **Termius.Termius** (Excluded conservatively):
  [Manifest][s10]
  uses the vendor's `autoupdate.termius.com` feed and `--updated` switch.
  Updater integration inferred from those artifacts; confirm settings on
  Windows.

- **Microsoft.VisualStudioCode.Insiders** (Excluded):
  [Windows integrated updater][s11];
  user setup updates are disabled when running elevated.

- **Google.GoogleDrive** (Excluded):
  [Google Update][s14]; policy can
  disable it.

- **Cloudflare.Warp** (Excluded conservatively): Consumer/Zero Trust settings
  differ.
  [Cloudflare-managed client updates][s18]
  are available for recent Windows clients. Verify assigned version/updater;
  otherwise update manually.

- **CrystalDewWorld.CrystalDiskInfo.AoiEdition** (Included, named upgrade):
  [Manual replacement/installer][s20],
  not a self-updater.

- **Logitech.OptionsPlus** (Excluded):
  [Automatic update setting][s22];
  verify enabled.

- **mise** (Separate): Not a WinGet package here. Use `mise self-update`.

When adding an app to `mise.toml`, establish who owns its updates first and
record it here. Document a named upgrade command only after verifying that
managed upgrades are appropriate. If the app needs a sign-in or first-run setup,
add it to [After Installing](#after-installing); remove its entry with the app.

## PowerToys Settings

[`powertoys.json`](powertoys.json) holds the PowerToys settings, and
[`powertoys.ps1`](powertoys.ps1) applies them: it closes PowerToys, writes the
settings and starts PowerToys again. The installer runs it. To apply a change,
run it in PowerShell **without administrator rights**:

```powershell
powershell -ExecutionPolicy Bypass -File .\win\powertoys.ps1
```

Change a setting in `powertoys.json`, not only in the PowerToys window: the next
run replaces it. Each part of the file is applied in its own way:

- `settings`: `PowerToys.DSC.exe set --resource settings`, by module. It
  replaces the whole module, so a value that is not listed returns to the
  default of PowerToys. `{}` therefore resets a module.
- `profile`: `PowerToys.DSC.exe set --resource profile`, the remappings of
  Keyboard Manager. [Its documentation][s26] lists the key names.
- `files`: written as they are to `%LOCALAPPDATA%\Microsoft\PowerToys`.
  `PowerToys.DSC.exe` does not support the File Explorer add-ons and the preview
  settings of Peek. For PowerRename it writes a [file][s27] that PowerRename
  does [not read][s28]. Move a part to `settings` once PowerToys supports it.

The file lists only values that differ from the defaults, with three exceptions.
`enabled` lists every module, because PowerToys has changed those defaults
between versions and updates itself. `power-rename-settings.json` lists every
value, because the PowerToys window reads a missing one as off. The File
Explorer add-ons list every previewer and thumbnail, because PowerToys
leaves a missing one as it was.

Choices that the file cannot explain (risu, 2026-11-21 to 2026-11-29):

- `enable_warnings_elevated_apps` is off because Always On Top otherwise shows a
  notification whenever Task Manager or another elevated window opens.
- An empty shortcut (`{ "value": {} }`) is disabled.
- `CapsLock` sends Alt+Kanji (`VK25`), which toggles the IME. `Win+Shift+F23` is
  the Copilot key.
- Image Resizer has no Phone size. The names of the sizes are Japanese because
  they become part of the names of resized files.
- `svg-previewer-background-color-mode` 2 is the checkered background.
- PowerDisplay stays on until [#4810][s29] decides on it.

Not managed: the state of Awake, which PowerToys stores with its settings, and
File Locksmith, which uses only defaults. Image Resizer stores its last choices
and the custom size with its settings, so each run resets them.

CI applies the file to the PowerToys version that WinGet installs. PowerToys
ignores unknown settings without an error, so CI reads the `settings` and the
`profile` back and looks for the names in `files` in PowerToys' library. It
warns about modules that `enabled` does not list yet.

## WinGet Source Selection and Troubleshooting

Unlike the old JSON import, mise 2026.12.6 does **not** pass `--source winget`.
It searches configured sources with `--id --exact`, accepts source agreements
before mutations, and may refresh all sources on Upgrade. These declarations are
catalog IDs for Microsoft's community `winget` source, not Store product IDs.
The supported setup is the default Microsoft sources, without another
non-explicit source publishing the same IDs. This is a deliberate compatibility
limitation, not source pinning. We do not remove, reset, or change source
policy.

Inspect `winget source list` before use. If an enterprise/custom source
duplicates an ID, or you require strict source provenance, do not apply through
mise yet. Use a narrow command for a missing app, retaining the no-upgrade rule:

```powershell
winget install --id Bitwarden.Bitwarden --exact --source winget --no-upgrade
```

For a managed update under that constraint, use an explicit ID and source only
for the eligible app, for example:

```powershell
winget upgrade --id CrystalDewWorld.CrystalDiskInfo.AoiEdition `
  --exact --source winget
```

Do not use `--all`. Full source selection needs upstream mise support.

Status/dry-run do not accept source agreements, install apps, or refresh
sources. On a fresh account, inspect and accept the configured source agreements
once:

```powershell
winget source list
winget list --id Bitwarden.Bitwarden --exact `
  --accept-source-agreements --disable-interactivity
```

"No installed package found" is normal here on a fresh machine. If WinGet itself
cannot access a source, fix that source/network problem before rerunning. If
mise reports "no parseable row", compare the exact ID/casing with `winget list`;
report the output and mise/WinGet versions. Do not force a reinstall to fix a
status-parser error.

If App Installer or mise was just installed, open a new PowerShell session and
check `Get-Command winget.exe,mise.exe` and `mise.exe --version`. The wrapper
also refreshes process PATH when mise is missing. An existing mise older than
`min_version` fails with mise's own error and is not replaced; run
`mise self-update`. Dry-run requires both executables already installed.

Operations are incremental, not transactional. On partial failure, repair the
reported problem and rerun Apply; already recognized apps remain untouched.
There is no pruning, uninstall, automatic rollback, or global pin cleanup. A
failed run restores its temporary mise environment settings. Keep verification
logs outside the checkout and delete them when no longer needed.

[s1]: https://support.google.com/chrome/answer/95414
[s2]: https://support.discord.com/hc/en-us/articles/115001670071-How-do-I-fix-a-failed-update-loop
[s5]: https://bitwarden.com/help/desktop-app-feature-support/
[s6]: https://support.zoom.com/hc/en/article?id=zm_kb&sysparm_article=KB0063814
[s7]: https://support.zoom.com/hc/en/article?id=zm_kb&sysparm_article=KB0058493
[s8]: https://learn.microsoft.com/windows/powertoys/general
[s9]: https://learn.microsoft.com/powershell/scripting/install/install-powershell-on-windows
[s10]: https://github.com/microsoft/winget-pkgs/tree/master/manifests/t/Termius/Termius
[s11]: https://code.visualstudio.com/docs/setup/windows
[s14]: https://support.google.com/a/answer/7491144
[s18]: https://developers.cloudflare.com/cloudflare-one/team-and-resources/devices/cloudflare-one-client/download/update/
[s20]: https://crystalmark.info/en/software/crystaldiskinfo/crystaldiskinfo-install/
[s22]: https://support.logi.com/hc/en-us/articles/26554436904727-How-do-I-update-Logi-Options
[s23]: https://support.claude.com/en/articles/12622703-deploy-claude-desktop-for-windows
[s24]: https://developers.openai.com/docs/enterprise/windows-deployment
[s25]: https://mise.jdx.dev/installing-mise.html#windows-script
[s26]: https://github.com/microsoft/PowerToys/blob/v0.103.3622/doc/dsc/profile-resource.md#key-names
[s27]: https://github.com/microsoft/PowerToys/blob/v0.103.3622/src/dsc/v3/PowerToys.DSC/Models/FunctionData/SettingsFunctionData%601.cs#L94
[s28]: https://github.com/microsoft/PowerToys/blob/v0.103.3622/src/modules/powerrename/lib/Settings.cpp#L16
[s29]: https://github.com/risu729/dotfiles/issues/4810
