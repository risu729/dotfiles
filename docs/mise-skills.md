# Version-Matched Vendor Skills

Packslip tools fetch their declared skills during installation by default.
Bootstrap runs `mise --cd "$HOME" skills sync --global` to link the skills of
the active global tool versions into the home directory. `--global` selects
both the destination and global tool scope, even when run inside a project.
With `skills.dir` unset, mise uses `~/.agents/skills` if it exists, else
`~/.claude/skills`, else it creates `~/.agents/skills` and links
`~/.claude/skills` to it, so both Codex and Claude Code find the skills.
`skills.prune` makes every sync remove stale mise-owned links.
`skills.auto_sync` stays off because it would sync after every install in every
project and leave untracked `.agents/skills` links in linked worktrees.

Inspect available skills with `mise skills ls --json`. These links point into
the active tool installation; they are machine-local and should not be
committed. Mise preserves handwritten skills and reports conflicting names
without replacing them. Inside ordinary Git clones, mise excludes its links
through `.git/info/exclude`. Linked worktrees share that file, so mise does not
edit it there; inspect status before committing and keep the generated links out
of commits.

GitHub skills installed through `gh skill` or `skills add` remain independent:
mise only synchronizes skills declared by the installed Packslip release.
Installs, upgrades and directory changes do not synchronize links; rerun
`mise --cd "$HOME" skills sync --global` (or bootstrap) after upgrading global
tools, and `mise skills sync` in a project that wants project-level links.

Reference:
[Packslip resources](https://mise.jdx.dev/dev-tools/packslip-resources.html).
