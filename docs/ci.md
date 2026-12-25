# CI Behavior

[`ci.yml`](../.github/workflows/ci.yml) is the only workflow with required
checks. It selects, validates and deploys, and [`health.yml`][health] calls the
same file every Sunday. Use the tables below to check that a change to the
workflow keeps its behavior.

## Jobs for Each Event

`Select checks`, `Lint`, `Mise backends`, `Bats` and `Worker (Vitest)` run for
every event. The last one tests the Worker source; its build and artifact steps
run only when the Worker is selected. "Selected" means that
[`mise-tasks/ci/select`][select] found a change that can affect the job.

| Event                        | Other checks | Preview     | Production |
| ---------------------------- | ------------ | ----------- | ---------- |
| Push to `main`               | all          | no          | yes        |
| Pull request                 | selected     | if selected | no         |
| PR that changes only `docs/` | none         | no          | no         |
| Pull request from a fork     | selected     | no          | no         |
| Manual run (`full`, default) | all          | no          | no         |
| Manual run without `full`    | selected     | no          | no         |
| Manual run with `deploy`     | all          | no          | on `main`  |
| Upstream Health              | all          | no          | no         |

- "Other checks" are the Linux and macOS installers, `Worker container`,
  `Windows packages` and `Verify Worker artifact`. The Preview follows the
  Worker's selection.
- A pull request is compared with the merge base of its head and its actual
  target, so a stacked pull request does not count its parent's changes. When
  the comparison fails, everything runs.
- The root Markdown files count as documentation too. Markdown files under
  `win/` and `unix/home/` do not: they select the jobs of their directory.
- A manual run without `full` is compared with the parent commit.
- Runs on `main` are never cancelled, but a newer push replaces one that is
  still waiting. Pushes therefore validate the whole tree instead of a diff.
- A newer push to a pull request cancels its older run.

## Tested Revisions

| Input                                     | Pull request          |
| ----------------------------------------- | --------------------- |
| Checkout, test scripts, artifact, Preview | GitHub's merge commit |
| Repository cloned by the tested installer | head commit           |
| Repository cloned by the Worker container | head commit           |

Every other event uses the commit of the run for all of them. The installers and
the container clone the repository themselves, as on a real machine. Once the
target branch has moved on, their files differ from the job's own checkout.

`Worker (Vitest)` packages the Worker as `worker-build`, together with its
revision and checksum. `Verify Worker artifact` and the production deployment
restore that artifact and reject one whose revision is not the revision of the
run. Production never rebuilds it. The Preview builds its own copy, because cf
needs the Preview context.

## Credentials

Only the two deploy jobs reference `CLOUDFLARE_API_TOKEN`. A Preview without any
Cloudflare credentials is skipped with a note in the job summary, and one with
only part of them fails. The Preview job also skips the deployment when the pull
request is closed or has a newer head. Upstream Health passes no secrets.

## Required Results

The ruleset in [infra](https://github.com/risu729/infra) requires the validation
jobs and the Preview by name. GitHub accepts a skipped required job, so a skip
must always be intentional:

- `Select checks` and `Worker (Vitest)` are required themselves. The pull
  request stays blocked when one fails, even though dependent jobs such as
  `Verify Worker artifact` are skipped.
- The check name of a matrix job contains its matrix value, for example
  `Linux installer (bare)`. The ruleset requires one guard job per matrix
  instead: `Mise backends`, `Linux installer`, `macOS installer` and
  `Worker container`. `macOS installer (bare)` is no matrix any more, since the
  Mac does not use the personal profile, but it keeps its guard and the required
  name.

| Matrix result                         | Guard     | Merge   |
| ------------------------------------- | --------- | ------- |
| Selected and passed                   | skipped   | allowed |
| Not selected and skipped              | skipped   | allowed |
| Failed, or skipped although selected  | failed    | blocked |
| Selection failed or gave no result    | failed    | blocked |
| Run cancelled before the matrix ended | cancelled | blocked |

`Mise backends` always runs, so its guard fails unless the matrix passed.

The production deployment needs every validation job to have succeeded, so an
unexpected skip stops it as well.

[health]: ../.github/workflows/health.yml
[select]: ../mise-tasks/ci/select
