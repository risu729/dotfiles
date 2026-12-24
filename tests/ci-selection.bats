#!/usr/bin/env bats
# shellcheck shell=bash
# Bats supplies its test directory and captures command output.
# shellcheck disable=SC2154

setup() {
	bats_require_minimum_version 1.7.0
	export CI_PULL_REQUEST=false
	root=$(cd "${BATS_TEST_DIRNAME}/.." && pwd)
	cd "${root}" || exit
	# shellcheck source=mise-tasks/ci/select
	source "${root}/mise-tasks/ci/select"
}

assert_selection() {
	local linux="$1" macos="$2" worker="$3" windows="$4" expected
	shift 4
	expected=$(printf 'linux=%s\nmacos=%s\nworker=%s\nwindows=%s' "${linux}" "${macos}" "${worker}" "${windows}")
	run -0 select_checks "$@"
	[[ ${output} == "${expected}" ]]
}

@test "empty path list skips expensive checks" {
	assert_selection false false false false
}

@test "documentation skips expensive checks" {
	assert_selection false false false false README.md 'docs/file with spaces.md'
}

@test "installed Markdown selects installers" {
	assert_selection true true false false unix/home/.agents/AGENTS.md
}

@test "Linux system configuration selects installers" {
	assert_selection true true false false unix/codex/config.toml
	assert_selection true true false false unix/ssh/ca.pub
	assert_selection true false false false unix/systemd/wsl-cloudflare-ip.service
	assert_selection true false false false mise.linux.toml mise/linux-services.toml
	# The personal profile includes this fallback on macOS as well.
	assert_selection true true false false mise/linux-files.toml
}

@test "macOS configuration selects only the macOS installer" {
	assert_selection false true false false macos/setup-kanata.sh mise.macos.toml
}

@test "Unix installer selects installer and Worker checks" {
	assert_selection true true true false unix/install.sh
}

@test "Worker source selects the Linux installer and Worker checks" {
	assert_selection true false true false worker/src/index.ts worker/pnpm-lock.yaml
}

@test "Windows scripts select Worker and Windows checks" {
	assert_selection false false true true win/install.ps1
}

@test "Windows package tests select only Windows checks" {
	assert_selection false false false true tests/windows-packages.ps1 tests/fixtures/winget.cs
}

@test "toolchain changes select every expensive check" {
	assert_selection true true true true mise.toml mise.lock
}

@test "shared task configuration selects every expensive check" {
	assert_selection true true true true mise-tasks/verify/installation
}

@test "bootstrap configuration selects every expensive check" {
	local path
	for path in .config/mise/conf.d/bootstrap.toml .miserc.toml mise.personal.toml package.json compose.ci.yml; do
		assert_selection true true true true "${path}"
	done
}

@test "inputs of the jobs that always run skip expensive checks" {
	assert_selection false false false false hk.pkl worker/hk.pkl tombi.toml .oxfmtrc.json .oxlintrc.json
	assert_selection false false false false .github/renovate.json5 .github/arbitre.yaml tests/mise-lock.bats
	assert_selection false false false false .mise/locks/npm-renovate/45.49.6~aa673d8d/aube-lock.yaml
}

@test "CI workflow changes select every expensive check" {
	assert_selection true true true true .github/workflows/ci.yml
	assert_selection true true true true .github/actions/setup-mise/action.yml
}

@test "other workflows skip expensive checks" {
	assert_selection false false false false .github/workflows/codeql.yml .github/workflows/mise-audit.yml
}

@test "unknown paths select every expensive check" {
	assert_selection true true true true unknown-new-file
}

@test "mixed paths retain every affected check" {
	assert_selection true true true false README.md unix/home/.bashrc worker/src/index.ts
}

@test "full runs select every expensive check" {
	run -0 env CI_FULL=true bash mise-tasks/ci/select
	[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
}

@test "unavailable base falls back to every expensive check" {
	run -0 --separate-stderr env BASE_SHA=nonexistent-base HEAD_SHA=HEAD CI_FULL=false bash mise-tasks/ci/select
	[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
	[[ ${stderr} == *'running the full suite'* ]]
}

@test "identical revisions skip expensive checks" {
	run -0 env BASE_SHA=HEAD HEAD_SHA=HEAD CI_FULL=false bash mise-tasks/ci/select
	[[ ${output} == $'linux=false\nmacos=false\nworker=false\nwindows=false' ]]
}

setup_changed_repository() {
	cd "${BATS_TEST_TMPDIR}" || exit
	git -c init.defaultBranch=main init --quiet
	git config user.name 'Selection test'
	git config user.email 'selection@example.invalid'
	git config commit.gpgsign false
	git config core.hooksPath /dev/null
	mkdir -p unix/home
	printf 'managed\n' >unix/home/.bashrc
	git add .
	git commit --quiet -m initial
}

@test "renaming a managed file into docs still selects installers" {
	setup_changed_repository
	mkdir docs
	git mv unix/home/.bashrc 'docs/file with spaces.md'
	git commit --quiet -m rename
	run -0 env BASE_SHA=HEAD^ HEAD_SHA=HEAD CI_FULL=false bash "${root}/mise-tasks/ci/select"
	[[ ${output} == $'linux=true\nmacos=true\nworker=false\nwindows=false' ]]
}

@test "deleting a managed file still selects installers" {
	setup_changed_repository
	git rm unix/home/.bashrc
	git commit --quiet -m delete
	run -0 env BASE_SHA=HEAD^ HEAD_SHA=HEAD CI_FULL=false bash "${root}/mise-tasks/ci/select"
	[[ ${output} == $'linux=true\nmacos=true\nworker=false\nwindows=false' ]]
}

setup_diverged_repository() {
	setup_changed_repository
	git checkout --quiet -b proposal
	printf 'documentation\n' >README.md
	git add README.md
	git commit --quiet -m docs
	git checkout --quiet main
	mkdir -p worker/src
	printf 'base-only change\n' >worker/src/index.ts
	git add worker/src/index.ts
	git commit --quiet -m 'advance target'
}

setup_tools_repository() {
	setup_changed_repository
	cp "${root}/mise.toml" "${root}/mise.lock" .
	mkdir -p .github/workflows
	cp "${root}/.github/workflows/actions.lock" .github/workflows/
	git add .
	git commit --quiet -m tools
}

# Give one tool another version, as Renovate does in both files.
bump_tool() {
	local key="$1"
	awk -v key="${key}" '
		index($0, key " = ") == 1 { sub(/"v?[0-9][^"]*"/, "\"999.0.0\""); found = 1 }
		{ print }
		END { exit !found }
	' mise.toml >mise.toml.new
	mv mise.toml.new mise.toml
	awk -v key="${key}" '
		/^\[/ { current = index($0, "tools." key "]") || index($0, "tools." key ".") }
		current && /^(version|checksum|url) = / { sub(/".*"/, "\"999.0.0\""); found = 1 }
		{ print }
		END { exit !found }
	' mise.lock >mise.lock.new
	mv mise.lock.new mise.lock
}

select_last_commit() {
	run -0 env BASE_SHA=HEAD^ HEAD_SHA=HEAD CI_FULL=false bash "${root}/mise-tasks/ci/select"
}

@test "every listed lint tool is a root tool whose update skips expensive checks" {
	setup_tools_repository
	local tool key
	for tool in "${lint_tools[@]}"; do
		key=${tool}
		[[ ${tool} != *:* ]] || key="\"${tool}\""
		bump_tool "${key}"
	done
	git commit --quiet --all -m bump
	select_last_commit
	[[ ${output} == $'linux=false\nmacos=false\nworker=false\nwindows=false' ]]
}

@test "updates of tools that the installers or the Worker use select every expensive check" {
	setup_tools_repository
	local key
	for key in aube bats bun github-cli node; do
		bump_tool "${key}"
		bump_tool tombi
		git commit --quiet --all -m "bump ${key}"
		select_last_commit
		[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
	done
}

@test "a lockfile-only update of a used tool selects every expensive check" {
	setup_tools_repository
	bump_tool node
	git checkout --quiet mise.toml
	git commit --quiet --all -m relock
	select_last_commit
	[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
}

@test "mise.toml changes other than lint tool versions select every expensive check" {
	setup_tools_repository
	local expression
	for expression in \
		's/^min_version = .*/min_version = "2099.1.1"/' \
		's/^hk = .*/hk = { version = "2.18.0", os = ["linux"] }/' \
		's/^run = "bats tests"/run = "bats --jobs 2 tests"/' \
		'/^tombi = /d'; do
		sed "${expression}" mise.toml >mise.toml.new
		mv mise.toml.new mise.toml
		git commit --quiet --all -m change
		select_last_commit
		[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
	done
}

@test "options of a lint tool in its own table select every expensive check" {
	setup_tools_repository
	printf '\n[tools.hk]\nversion = "2.18.0"\n' >>mise.toml
	git commit --quiet --all -m table
	printf 'os = ["linux"]\n' >>mise.toml
	git commit --quiet --all -m option
	select_last_commit
	[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
}

@test "a comparison that fails for both revisions selects every expensive check" {
	setup_tools_repository
	bump_tool tombi
	git commit --quiet --all -m bump
	mkdir "${BATS_TEST_TMPDIR}/bin"
	printf '#!/bin/sh\nexit 1\n' >"${BATS_TEST_TMPDIR}/bin/awk"
	chmod +x "${BATS_TEST_TMPDIR}/bin/awk"
	PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" select_last_commit
	[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
}

# Replace the locked commit of one action, as relocking a moved tag does.
relock_action() {
	awk -v action="$1" '
		/^    [^ ]/ { current = index($0, "\047" action "@") }
		current && /commit:/ { sub(/sha1-[0-9a-f]+/, "sha1-0000"); found = 1 }
		{ print }
		END { exit !found }
	' .github/workflows/actions.lock >actions.lock.new
	mv actions.lock.new .github/workflows/actions.lock
	git commit --quiet --all -m "relock $1"
	select_last_commit
}

@test "relocking an action selects expensive checks only when ci.yml uses it" {
	setup_tools_repository
	relock_action github/codeql-action
	[[ ${output} == $'linux=false\nmacos=false\nworker=false\nwindows=false' ]]
	relock_action actions/checkout
	[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
}

@test "relocking selects every expensive check when actions of ci.yml use other actions" {
	setup_tools_repository
	awk '
		{ print }
		/^    .risu729\/wrangler-deploy-action@.*:$/ { print "        uses:"; print "            - \047github/codeql-action@v4\047" }
	' .github/workflows/actions.lock >actions.lock.new
	mv actions.lock.new .github/workflows/actions.lock
	git commit --quiet --all -m nested
	relock_action github/codeql-action
	[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
}

@test "relocking selects every expensive check when the lockfile format is unknown" {
	setup_tools_repository
	tr -d "'" <.github/workflows/actions.lock >actions.lock.new
	mv actions.lock.new .github/workflows/actions.lock
	git commit --quiet --all -m format
	sed '/actions.checkout@.*:$/,/commit:/s/sha1-.*/sha1-0000/' .github/workflows/actions.lock >actions.lock.new
	mv actions.lock.new .github/workflows/actions.lock
	git commit --quiet --all -m relock
	select_last_commit
	[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
}

@test "a deleted mise.lock selects every expensive check" {
	setup_tools_repository
	git rm --quiet mise.lock
	git commit --quiet -m delete
	run -0 --separate-stderr env BASE_SHA=HEAD^ HEAD_SHA=HEAD CI_FULL=false bash "${root}/mise-tasks/ci/select"
	[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
}

@test "PR selection ignores changes made only on an advancing target branch" {
	setup_diverged_repository
	run -0 env BASE_SHA=main HEAD_SHA=proposal CI_PULL_REQUEST=true bash "${root}/mise-tasks/ci/select"
	[[ ${output} == $'linux=false\nmacos=false\nworker=false\nwindows=false' ]]
}

@test "direct revision comparisons still include differences on both sides" {
	setup_diverged_repository
	run -0 env BASE_SHA=main HEAD_SHA=proposal bash "${root}/mise-tasks/ci/select"
	[[ ${output} == $'linux=true\nmacos=false\nworker=true\nwindows=false' ]]
}

@test "stacked PR selection excludes inherited parent changes" {
	setup_changed_repository
	printf 'parent change\n' >>unix/home/.bashrc
	git commit --quiet --all -m parent
	git branch parent
	printf 'child documentation\n' >README.md
	git add README.md
	git commit --quiet -m child
	run -0 env BASE_SHA=parent HEAD_SHA=HEAD CI_PULL_REQUEST=true bash "${root}/mise-tasks/ci/select"
	[[ ${output} == $'linux=false\nmacos=false\nworker=false\nwindows=false' ]]
}

@test "PR selection preserves changed and deleted installer inputs" {
	setup_diverged_repository
	git checkout --quiet proposal
	git rm unix/home/.bashrc
	git commit --quiet -m 'remove managed shell'
	run -0 env BASE_SHA=main HEAD_SHA=HEAD CI_PULL_REQUEST=true bash "${root}/mise-tasks/ci/select"
	[[ ${output} == $'linux=true\nmacos=true\nworker=false\nwindows=false' ]]
}

@test "PR selection falls back to the full suite without a common ancestor" {
	setup_changed_repository
	git checkout --quiet --orphan unrelated
	git commit --quiet -m unrelated
	run -0 --separate-stderr env BASE_SHA=main HEAD_SHA=HEAD CI_PULL_REQUEST=true bash "${root}/mise-tasks/ci/select"
	[[ ${output} == $'linux=true\nmacos=true\nworker=true\nwindows=true' ]]
	[[ ${stderr} == *'Cannot find PR merge base'* ]]
}
