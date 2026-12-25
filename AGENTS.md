# Maintenance Notes

- `wsl` is a compatibility symlink to `unix/` so existing installations keep
  working after a pull, before bootstrap replaces their old links. Use `unix/`
  for new source paths.
- Bootstrap hooks and declarations live in `.config/mise/conf.d/`; keep
  repository tools, tasks, and relative dotfile sources in root configs
  to preserve their lockfile ownership and path resolution. Platform and
  personal overlays remain in `mise.<env>.toml`.
- Root mise configuration bootstraps the machine and provides repository tools;
  `unix/home/.config/mise/` becomes the user's global mise configuration. Put
  tool changes in the configuration that owns them.
- `unix/home/.codex/AGENTS.md` is installed as global agent instructions,
  including Claude Code and Cursor mappings. Repository-only guidance belongs
  here.
- The Worker substitutes empty ref, profile, and origin assignments in the
  installers. Changes to those assignments in `unix/install.sh` or
  `win/install.ps1` must stay compatible with `worker/src/index.ts`.

## Development

From the repository root, `mise install` installs the pinned tools, and mise
installs the root and Worker dependencies with Aube (see
[Dependencies](#dependencies)). Bun remains the runtime for Bun-specific
scripts and tests; Worker package binaries run through
`aube exec --no-install --` after mise prepares their dependencies.
Git hooks use `mise exec` with `exec_auto_install = false`: lazy globals do not
prevent eager installation of unrelated non-lazy globals. Keep required hook
tools installed explicitly; lazy command providers still install on use even
with this setting.

Outside CI, the postinstall hook in `mise.toml` also runs `hk install --mise`,
which installs the git hooks. Commit through the pre-commit hook, which runs the
hk checks on the staged files before CI does; do not bypass it with
`git commit --no-verify` or `HK=0`.

| Task                            | Command                          |
| ------------------------------- | -------------------------------- |
| Lint and format with fixes      | `mise run check`                 |
| Lint without fixes              | `mise run check --lint`          |
| Check selected files            | `mise exec -- hk check <files>`  |
| Check current registry backends | `mise run verify:mise-backends`  |
| Check the global lockfiles      | `mise run verify:mise-lock`      |
| Bats shell regressions          | `mise run test:bats`             |
| Worker tests                    | `mise run worker:test`           |
| Both test suites                | `mise run test`                  |
| Affected test suites            | `mise run --affected --tag test` |

Tasks live in [`mise.toml`](mise.toml) under `[tasks]`, the Worker tasks
included. Put a file task in `mise-tasks/`, which mise loads by default, instead
of adding a `tasks.toml` or `[task_config] includes` (risu, 2026-12-18). The
global config (`unix/home/.config/mise/config.toml`) sets no `includes` either:
mise loads `~/.config/mise/tasks` among its default global task directories,
which also include `~/mise-tasks`, `~/.mise-tasks`, `~/.mise/tasks` and
`~/mise/tasks`.

The backend check reads both the repository and installed-global configuration
sources, for bare and personal profiles. CI runs it on Linux and macOS with the
latest mise registry; it fails when `mise backends switch --dry-run` proposes a
migration. Explicit backend choices remain intentional overrides. Update the
appropriate scope with `mise backends switch` (or `--global` for the installed
global configuration), repeat with `-E personal`, and commit the generated
lockfiles. Run the check again to confirm there are no remaining migrations.

The global lockfile check runs `mise lock --check --global` on the
installed-global configuration, for bare and personal profiles, in the Lint job
with the pinned mise. It fails when a locked install would reject
`unix/home/.config/mise/mise.lock` or `mise.personal.lock`, for example after a
tool or tool option changed without relocking. It runs offline and resolves
`latest` from the lockfile, so newer upstream releases never fail it; Renovate's
lock file maintenance bumps them. Relock with
`MISE_CONFIG_DIR=unix/home/.config/mise mise lock --global`, then again with
`MISE_ENV=personal`.

Lock platforms (owner decision, 2026-12-18): the root `mise.toml` locks mise's
default platforms except Intel macOS, and the global config the same list
without Windows. A tool without a build for one of them is excluded with its
`os` option (mise's registry already does this for `bats`, which has no Windows
build); `os` cannot exclude only musl, so a tool without a musl build cannot
stay. Keep the global list in `unix/home/.config/mise/config.toml`: Renovate
relocks the global config from that directory, where the root list would apply
otherwise.

Worker tests fetch installer scripts from GitHub at the checked-out commit;
that commit must be pushed before running them. Bats tests use local fixtures.
For one shell suite, use
`mise exec -- bats tests/installer-revisions.bats`.

The `test` tag selects only the one-shot Bats and Worker suites. To check a
branch, run `mise run --affected --affected-base origin/main --tag test`. This
includes committed, uncommitted, and untracked changes; add
`--affected-explain --dry-run` to inspect the selection. Source paths include
the installer scripts and shared tool pins. Changes confined to root
documentation files select neither suite. Explicit `mise run test` and
individual test commands always execute, even after a successful run with
unchanged inputs. Installer tasks and watchers are deliberately outside the tag;
CI retains its full validations and separate installer-job selection.

[CI Behavior](docs/ci.md) lists the jobs, tested revisions and required results
for each event. Update it when you change `ci.yml`.

On a PR, [`mise-tasks/ci/select`](mise-tasks/ci/select) limits the installer,
Worker and Windows jobs to what the diff can affect. Linting configuration, the
other workflows and version updates of tools that only linters run select none
of them, and Worker changes skip macOS, which has the fewest runners. A path or
a `mise.toml` change it does not recognize selects everything. Pushes to `main`,
the weekly **Upstream Health** run and manual full runs always run everything,
so `main` still checks that the installers can install every updated tool. Only
the `Windows installer (WSL)` job skips pushes to `main`. The
Lint job runs `mise lock --check`, which fails when `mise.lock` lacks a platform
of any root tool. When
an installer, the Worker or their tests start to use a tool, remove it from
`lint_tools` there.

To compare with a fetched baseline without changing your checkout, use
`mise run --at origin/main test`. Mise runs that revision's own configuration in
a temporary detached worktree, then removes it. Use the explicit `test` task
when the baseline predates test tags. The pushed-revision requirement for
Worker tests still applies.

One-shot test suites print a short success summary and show the newest 64 KiB
of output on failure. Mise saves the latest piped output (the newest 4 MiB per
task); use `mise tasks log test:bats` or `mise tasks log worker:test` to replay
it, and `mise tasks history --summary` for recent timings and failures. Use
`mise run --output interleave test` when you need live output. For a structured
result, pass `--report-file` with a path outside the checkout, for example
`mise run --report-file /tmp/dotfiles-tests.json test`. Dev servers and watchers
keep streaming their output, and CI passes `--output interleave` to keep the
full test output in its logs.

Installer integration tests perform a real bootstrap. On a disposable machine,
use `TEST_PROFILE=bare mise run test:installer-linux` or
`TEST_PROFILE=personal mise run test:installer-macos`; both tasks accept either
profile and install twice. Linux needs Docker and the `wsl-amd64.wsl` image
prepared by CI. The macOS task changes the Mac running it. Local
`mise run test:installer-macos` runs share a host lock across checkouts and
profiles, so two bootstraps cannot modify the same home or services at once. CI
calls the script directly on its disposable runner before mise has been
installed. Both require `GIT_COMMIT_SHA` (default: `HEAD`) to be available on
GitHub.

`tests/windows-wsl.ps1` runs the Windows installer twice with a real WSL
distribution, including systemd. It refuses to run outside GitHub Actions,
because it changes the machine: to reproduce a failure, push the commit and run
the CI workflow manually on that branch. The job is not a required check, since
it also depends on WSL prereleases. It cannot cover these parts, so check them
by hand on a disposable Windows 11 machine when they change:

- enabling the Windows features and restarting (WSL is already set up on the
  runner), and starting without administrator rights
- installing the applications of `win/mise.toml` (Logi Options+ fails on Windows
  Server; `tests/windows-winget-smoke.ps1` installs only Microsoft Edit)
- signing in to GitHub (`unix/setup-git.ts`)

To inspect an existing installation without reinstalling, use
`TEST_PROFILE=personal mise run verify:installation` (or `bare`). This includes
`mise doctor` in a fresh interactive shell and treats warnings as failures, then
runs the named `mise doctor project` checks. The pinned mise version recognizes
deliberately uninstalled lazy tools, so diagnostics need no missing-tool error
filter. All reported warnings, errors and command failures remain fatal.
Project diagnostics alone:
`TEST_PROFILE=personal mise --cd mise/doctor doctor project` (or `bare`); append
`--json` for per-check results. These checks inspect an installed machine, not a
development checkout. Ordinary `mise doctor`, root-level `mise doctor project`,
and hk lint runs do not run them.

The opt-in configuration lives in `mise/doctor/mise.toml` and retains the active
mise profile. Probes resolve paths from the repository root. Linux Bash and
macOS Zsh checks start fresh interactive shells. Failed checks include repair
hints; probe output is hidden by mise, so run the command in its hint when more
detail is needed. `bash -x` shows the failing assertion and expanded paths.

### Dependencies

Only the mise deps providers in [`mise.toml`](mise.toml) install the
`package.json` dependencies: `[deps.aube-root]` for the repository root and
`[deps.aube-worker]` for `worker/`. With `auto = true`, `mise run` and
`mise exec` run `aube install --frozen-lockfile` first and skip it while the
sources (`package.json`, `pnpm-lock.yaml`, `.npmrc`) are unchanged and
`node_modules` exists. This covers CI and the git hooks, which
`hk install --mise` runs through `mise x`.

- Prefer a built-in provider and set only what differs from its defaults. These
  two are custom providers, so they must set `sources` and `outputs`: the
  built-in `aube` provider requires `aube-lock.yaml`, and the built-in `pnpm`
  provider has one id for both directories and would still need `run` and
  `sources` (for `.npmrc`) overridden.
- Do not add an install task, an install command inside a task, or a CI step
  such as `mise deps` or `aube install` before `mise run`. Run
  `mise deps <provider>` explicitly only when no earlier `mise run` or
  `mise exec` in the same job has installed the dependencies: before a step
  that needs `node_modules` without going through mise, or before a step that
  runs with `--no-deps`. The Worker test, artifact verification, Preview and
  production deploy jobs and the Worker container
  ([`worker/docker/entrypoint.sh`](worker/docker/entrypoint.sh)) do that with
  `mise deps aube-worker`, since they need only the Worker dependencies.
- `[deps]` is experimental in mise, so `experimental = true` stays in
  `[settings]` while the repository uses it.

## Bootstrap Inspection

Inspect the same repository and profile used by the installer before applying
changes. From this checkout, use `mise -E personal bootstrap status --json`
for the personal profile, or `MISE_ENV='' mise bootstrap status --json` for the
shared profile. Omitting `-E` alone can retain the machine's personal default.
Add `--missing` when drift should make the command exit unsuccessfully.

Use `mise -E personal bootstrap plan --json --detailed-exitcode` for the
resource change plan: exit 0 means no changes, 2 means changes, and 1 means an
error or unknown state. The plan covers packages, accounts, files, services,
firewall rules, Compose resources, and Git repositories; it lists hooks but
never counts them as changes. It does not plan dotfiles, shell activation,
macOS defaults, LaunchAgents and LaunchDaemons, systemd user units, the login
shell, tools, or the `bootstrap` task. Use
`mise -E personal bootstrap --dry-run` to preview the whole bootstrap, and
`mise -E personal dot diff` to review managed dotfile content separately.

These are native mise inspection commands; do not run them through a task that
prepares dependencies first. Inspecting trusted templates can evaluate their
`exec()` expressions.

## Worker Maintenance

Run tasks from the repository root: `mise run worker:dev` starts the local
server, `mise run worker:preview` previews a build, and
`mise run worker:test:watch` opens the Vitest UI.
`mise run worker:build` builds the production artifact.

Production uses the exact Worker artifact validated by CI, with its source
revision and checksum; do not rebuild it during deployment. Main pushes deploy
after all checks pass. For a manual deployment, run **CI** on `main` with
**Deploy the validated Worker** enabled. **Upstream Health** never deploys.

Deployment uses repository variable `CLOUDFLARE_ACCOUNT_ID` and the existing
repository secret `CLOUDFLARE_API_TOKEN`. Production targets the `production`
Environment and Preview targets `preview`; both can use the repository secret
without reading or re-entering its value. An Environment secret with the same
name takes precedence if added later. Moving the token to Environment secrets is
a separate migration: validate both deployment paths before removing the
repository copy. All Worker jobs live in `ci.yml`; only the Preview and
production deploy jobs reference Cloudflare credentials, and artifact validation
runs without them. The token needs `Individual Workers Editor` scoped to
`dotfiles-worker` on account `risu`. Production uploads the validated artifact
with `cf workers versions create --prebuilt --mode production`, then deploys
that exact version with `cf workers deployments create` to 100% of traffic. It
then reconciles the declared Custom Domain, workers.dev and Preview URL
settings.

The pinned `cf` release candidate reads `worker/cloudflare.config.ts` and builds
with Vite. CI archives `.cloudflare/output/v1` and always uses `--prebuilt` when
uploading. PRs use named Workers Previews. CI lets `wrangler-deploy-action` run
`cf previews deploy` without `--prebuilt`, Cloudflare's documented flow, so cf
builds with Preview context and drops production domains. The deploy runs in a
job required by the branch ruleset, so a broken Preview build or deployment
blocks merging. Fork PRs only run validation; runs without Preview credentials,
such as Dependabot's, skip the Preview. Superseded PR runs are cancelled with
the rest of CI. Before deploying, the job checks that the PR is open at the
tested head, so re-running an old run cannot replace the current Preview.
Because cf builds while holding the API token, build-time code from
same-repository PRs, including Renovate's dependency updates, can read it.
Cloudflare's documented Preview flow has the same premise; keep the token scoped
to this Worker. The pinned `wrangler-deploy-action` v3 runs cf for previews, dry
runs, and production. It reads back the deployment to verify the exact version
at 100%. Use `deploy-triggers: true` for production; dry-run and Preview keep it
false. The action owns the beta CLI output contract; validate CLI and action
upgrades together.

Previews of closed PRs are not deleted. Cloudflare evicts the least recently
deployed Preview once a Worker reaches its Preview limit, and this Worker has
no storage bindings whose data would outlive the PR. A closed PR's Preview
only stays reachable at its unadvertised Preview URL until it is evicted.
Revisit cleanup if the Worker gains storage bindings or secrets.

The owner selected routine trigger reconciliation on 2026-11-11. The shared
action checks Custom Domain changesets before publication and before trigger
deployment, then verifies the resulting attachments. Conflicts and authorization
errors stop the release. Keep the existing Worker-scoped credential; verify its
actual legacy endpoint access and add only demonstrated necessary grants. The
public account API permission table does not prove the legacy endpoint needs
broad script rights. No new routes, schedules or bindings are introduced. Domain
removal or modifying an existing attachment requires separately reviewed
maintenance. Production concurrency remains the single-writer boundary;
changeset checks are not atomic.

The Worker container copies mise from `jdxcode/mise` on Docker Hub, the same
image mise publishes to `ghcr.io/jdx/mise`. Renovate's Docker datasource only
reads release timestamps from Docker Hub, so GHCR tags skipped the one-day
release cooldown and moved ahead of the other mise pins, which failed the
Dockerfile's `MISE_VERSION` check until the pins caught up. The owner chose
Docker Hub on 2026-11-13 to keep the digest pin and the cooldown. mise pushes
the Docker Hub tag shortly after publishing the GitHub release, so the image can
still trail the pins for up to about an hour; the next Renovate run aligns them.

## Language

Use English for everything published to GitHub: repository files, code comments,
commit messages, branch names, and the titles, descriptions and comments of pull
requests and issues. Preserve intentional localizations, locale-specific
fixtures, quoted source text, and data whose exact wording is required for
correctness.

## Generated Lockfiles

Generate `pnpm-lock.yaml` and `worker/pnpm-lock.yaml` with Aube; do not edit
these generated files by hand. Both packages retain pnpm v9 lockfiles so
Renovate can refresh them with its standard pnpm support. Install dependencies
and run package binaries with Aube; the lockfile format does not select the
local package manager.

Use `aube install --lockfile-only` in the affected package after changing its
manifest, then run any `mise run` task, which reinstalls through the deps
provider (`aube install --frozen-lockfile`), and commit the manifest and
lockfile together. The package-local `.npmrc` files keep new lockfiles in
pnpm format. Do not run `aube import`, which would create a higher-precedence
`aube-lock.yaml`.

## Issue Labels

Label each issue when opening it. When you encounter an issue missing a
type or an applicable area, infer the missing labels from the report and
discussion and add them without asking. Preserve existing labels. Use only
labels already available in this repository. Keep pull requests unlabeled.

Choose a primary type from `type: bug`, `type: feature`, `type: refactor`,
`type: docs`, `type: task` and `type: security`. Use `type: security` for
security work, including alongside a more specific type such as `type: bug`
when both apply.

Choose the closest applicable area. Use `area: windows`, `area: wsl` or
`area: macos` for platform setup and behavior. Use `area: tooling` for
shared tool configuration, `area: worker` for the Cloudflare Worker,
`area: ci` for CI workflows and `area: dependencies` for dependency updates.

## Change Workflow

- The optional `Audit mise tools` job runs on PRs that change mise TOML
  files, `mise.lock` or the audit workflow, on every push to `main`, daily
  and on manual dispatch. It checks supported project tools against
  OSV. Review warnings and code scanning alerts when adding or updating
  tools. Findings do not block merging. An incomplete audit fails the job.
  This covers the root project. Global profiles under `unix/home` are
  outside its scope.
- Keep one scope per pull request.
- Branch from the latest `main`, or from a prerequisite PR's branch when
  stacking under the global agent rules. Do not push to `main` directly.
- Write commit messages and PR titles as Conventional Commits, for example
  `feat(macos): disable display dimming on battery` or
  `chore(deps): update dependency hk to v2.12.0`.
- Pull requests are squash-merged. GitHub uses the PR title as the squash commit
  subject only for multi-commit PRs; a single-commit PR keeps its commit
  subject, and the commit body is the concatenated commit messages, not the PR
  description. When merging, set the squash commit subject to the PR title.
- Every PR not opened by Renovate, including documentation-only PRs, needs a
  review by a reviewer that did not write the change (for an agent-authored PR,
  a separate review agent) before merging. Address each finding and summarize
  the review in the PR description.
- Before merging, wait for all CI jobs. Check the required jobs on the final
  PR head and the separate CodeQL rule. Investigate unexpected skips. Never
  skip, disable or weaken a test or check to get CI green.
- When adding, removing or renaming validation jobs, update the required
  contexts in [infra](https://github.com/risu729/infra) in the same rollout.
  Matrix guards skip on success or an intentional exclusion. Check the matrix
  jobs and `Select checks` outputs when reviewing a skip.
- Do not write an ADR, code or a PR for a design still under discussion with the
  owner. Propose it to the owner first and start only after explicit approval.
- Branches of merged PRs are deleted automatically. Delete branches of closed or
  abandoned PRs and other stale branches you created; leave `renovate/*`
  branches to Renovate.
- In another repository, merge only what the handbook's
  [repository ownership][repository-ownership] page allows (risu, 2026-12-20),
  under that repository's own review, CI and release rules.
- Merging to `main` deploys the Worker to production once CI passes (see [Worker
  Maintenance](#worker-maintenance)). This repository has no releases.

## Configuration Defaults

Do not set a configuration option to the value its tool already uses. Leave it
unset unless the repository needs a different value. This applies to every tool
configuration here, including `.github/renovate.json5`, the `mise*.toml` files,
`hk.pkl`, `tsconfig.json` and the configuration files this repository installs.
Check the default in the tool's source at the version in use (see [External
Tools](#external-tools)), not in its documentation.

A value equal to the default is still needed when it overrides a different value
from an extended preset or an earlier rule, for example a Renovate
`packageRules` entry that restores a default changed by [the shared
preset](https://github.com/risu729/renovate-config). Keep such a value and say
in a comment what it overrides.

The default must be the same in every tool version the repository allows, such
as each mise version from `min_version`. When an older allowed version has a
different default, raise the minimum in the same change or keep the value.
The configuration files this repository installs, such as the global mise
config, have no `min_version` of their own. Treat them as requiring the mise
version in the root `mise.toml` and `unix/install.sh`.

## Design Decisions

Record every design decision in this repository. Nothing should live only in a
chat, an issue thread or agent memory.

- Large decisions get an ADR at `docs/adr/NNNN-kebab-case-title.md`, numbered
  from `0001`, with Status, Context, Decision and Consequences sections. The
  status of a new ADR is `Accepted (YYYY-MM-DD)`, since designs under discussion
  are not written down yet. A replaced ADR stays in place with its status set to
  `Superseded by NNNN`.
- Smaller decisions go in the `docs/` page, README section or AGENTS.md section
  that owns the behavior.
- Rules for agents working on this repository live in this file. Global agent
  rules live in `unix/home/.codex/AGENTS.md`, which mise links to
  `~/.claude/CLAUDE.md` and Cursor. Do not add a repository-level `CLAUDE.md`.
- Recorded decisions are the current design and stay in force until a change is
  approved. They are not proof that the design is right: when a better design
  exists, propose it with its reasoning.

## External Tools

This repository depends heavily on mise, hk, Renovate, Aube, Bun and
Cloudflare's `cf` CLI. When their behavior matters and is unclear, read their
source code at the version in use (`mise.toml`, `mise.lock`, the
`unix/home/.config/mise/` configuration and the package lockfiles) instead of
guessing or relying on documentation alone. Cite the file and line you relied
on, as a permalink at the tag or commit of that version (or the npm package
version when there is no tag), in the PR or document that depends on it.

Every mise configuration here that installs a tool with the npm backend, as
`npm:<package>` or through a registry shorthand that `mise.lock` resolves to
`backend = "npm:..."`, also configures `node`. mise can
install these packages without node (with its embedded aube by default) and
uses node only when the configuration already has it
([`get_dependencies`][mise-npm-deps]). The installed command still runs the
package's script with the first `node` on PATH: the embedded aube writes a shim
that runs `exec node <script>` ([`generate_posix_shim`][aube-posix-shim]), and
bun links the script with its `#!/usr/bin/env node` shebang. Without node in
the configuration the tool runs on whatever node the runner or machine has,
which can be older than the package's `engines.node`.

## Related Repositories

The shared configuration repositories release independently; consumers pin a
released version, and Renovate updates the pin.

- [renovate-config](https://github.com/risu729/renovate-config) provides the
  Renovate preset. Consumers extend it in `.github/renovate.json5`, for example
  `extends: ["github>risu729/renovate-config#3.23.2"]`.
- [repo-checks](https://github.com/risu729/repo-checks) provides hk
  `presets.pkl` and `helpers.pkl`. Consumers amend and import them in `hk.pkl`
  by tagged URL, for example
  `https://raw.githubusercontent.com/risu729/repo-checks/v3.1.0/presets.pkl`.
- [tsconfigs](https://github.com/risu729/tsconfigs) provides the npm package
  `@risu729/tsconfigs`. Consumers pin it in `package.json`, for example
  `"@risu729/tsconfigs": "3.0.1"`, and extend it from `tsconfig.json`.
- [wrangler-deploy-action](https://github.com/risu729/wrangler-deploy-action)
  provides a GitHub Action that deploys prebuilt Cloudflare Workers with `cf`.
  Like the shared configurations, it releases independently. Callers reference
  the exact release tag, for example
  `uses: risu729/wrangler-deploy-action@v4.2.0`, their
  `.github/workflows/actions.lock` records its commit, and Renovate updates
  both.

[dotfiles](https://github.com/risu729/dotfiles),
[github-notification-cleanup][gnc] and
[fuyugomori](https://github.com/risu729/fuyugomori) consume all three shared
configurations and call wrangler-deploy-action.
[railnet](https://github.com/risu729/railnet) consumes the shared configurations
and calls wrangler-deploy-action. wrangler-deploy-action uses renovate-config
and repo-checks. The shared configuration repositories also consume each other:
renovate-config uses repo-checks and tsconfigs, tsconfigs uses renovate-config
and repo-checks, and repo-checks uses renovate-config.

The shared configuration repositories and wrangler-deploy-action also have
other consumers. Before changing one, follow its AGENTS.md.

## Renovate Pull Requests

Keep Renovate PRs unlabeled, including updates under `worker/`.

The handbook decides [who acts on an update][repository-ownership] and describes
the [daily review][daily-review]. The Repos project maintains this repository,
so it handles every update here.

Renovate automerges what its settings allow; do not merge those PRs by hand. For
a major update, or a grouped PR containing one (risu, 2026-12-20):

- Read the release notes and changelog, and the source at the new version when
  they are unclear. Check how the update affects this repository.
- When it needs a code or configuration change, or brings a feature worth
  adopting, make the change in a separate PR. Include the update itself there
  when both must land together.
- Merge it once nothing is left to change, following the merge rules in
  [Change Workflow](#change-workflow).

Never push to a Renovate branch, or close or reopen its PR; request a rebase
from Renovate instead.

The [shared preset][preset] (consumers pin a release of it, so check the pinned
tag when it differs from `main`) waits one day after a timestamped release
(`minimumReleaseAge`), except for `risu729/**` and `@risu729/**` packages. It
automerges minor, patch, pin, digest and lock file maintenance updates, and
every update of mise itself, including majors, since mise uses CalVer. Renovate
enables GitHub auto-merge on them, so GitHub merges each one once the required
checks pass (Renovate's default `platformAutomerge: true`). A Renovate PR
that stays open usually has a failing check or is a major update.

When a Renovate PR fails, find the root cause instead of retrying. The same
update often lands in several of risu729's repositories at once, for example a
shared dev tool such as hk, oxlint or mise. Check the same update in the other
repositories, fix the cause once, and apply the same fix to every affected
repository where [repository ownership][repository-ownership] assigns the update
to Repos. When the cause is in a shared configuration repository, fix it there
with a `fix:` or `feat:` commit so that a release is published; consumers
receive it through the Renovate update of their pin.

[repository-ownership]: https://github.com/risu729/handbook/blob/main/agents/repository-ownership.md
[daily-review]: https://github.com/risu729/handbook/blob/main/agents/scheduled-tasks.md
[preset]: https://github.com/risu729/renovate-config/blob/main/src/default.json5
[gnc]: https://github.com/risu729/github-notification-cleanup
[mise-npm-deps]: https://github.com/jdx/mise/blob/v2026.11.8/src/backend/npm.rs#L1039-L1046
[aube-posix-shim]: https://github.com/aubepkg/aube/blob/v2.10.0/crates/aube-linker/src/sys.rs#L1093-L1124
