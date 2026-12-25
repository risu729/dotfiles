#!/usr/bin/env bats
# shellcheck shell=bash
# Bats supplies these variables; the setup function is invoked by Bats.
# shellcheck disable=SC2154
# macOS runs these tests with Bash 3.2, where a failing [[ ]] in the middle of a
# test does not stop it, so each one returns explicitly.

setup() {
	bats_require_minimum_version 1.7.0
	root=$(cd "${BATS_TEST_DIRNAME}/.." && pwd)
	# The script restores gh's configuration in its own repository, so run a copy.
	project="${BATS_TEST_TMPDIR}/project"
	mkdir -p "${project}/unix/home/.config/gh" "${BATS_TEST_TMPDIR}/bin" "${BATS_TEST_TMPDIR}/state"
	cp "${root}/unix/setup-git.ts" "${project}/unix/"
	echo 'managed: true' >"${project}/unix/home/.config/gh/config.yml"
	git -C "${project}" init --quiet
	git -C "${project}" add --all
	git -C "${project}" -c user.name=test -c user.email=test@example.com -c commit.gpgSign=false \
		commit --quiet --message initial
	export SETUP_GIT_STATE="${BATS_TEST_TMPDIR}/state"
	export PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
	export GITHUB_TOKEN=must-not-reach-gh
	case "$(uname -s)" in
	Darwin)
		clipboard=pbcopy
		opener=open
		;;
	*)
		clipboard=clip.exe
		opener=xdg-open
		;;
	esac
	stub gh <<'STUB'
#!/bin/bash
[[ -z ${GITHUB_TOKEN:-} ]] || exit 90
echo 'rewritten: by gh' >"${SETUP_GIT_CONFIG}"
printf '%s\n' "$*" >>"${SETUP_GIT_STATE}/gh"
if [[ $2 == status ]]; then
	# Like gh, succeed with an empty list when nobody is logged in.
	cat "${SETUP_GIT_STATE}/status.json" 2>/dev/null || echo '{"hosts":{}}'
	exit "${SETUP_GIT_STATUS_EXIT:-0}"
fi
printf '\n! First copy your one-time code: ABCD-1234\n' >&2
sleep 0.2
printf 'Open this URL to continue in your web browser: https://github.com/login/device\n' >&2
exit "${SETUP_GIT_LOGIN_STATUS:-0}"
STUB
	export SETUP_GIT_CONFIG="${project}/unix/home/.config/gh/config.yml"
	stub "${clipboard}" <<'STUB'
#!/bin/bash
cat >"${SETUP_GIT_STATE}/clipboard"
exit "${SETUP_GIT_CLIPBOARD_STATUS:-0}"
STUB
	stub "${opener}" <<'STUB'
#!/bin/bash
printf '%s' "$1" >"${SETUP_GIT_STATE}/opened"
exit "${SETUP_GIT_OPENER_STATUS:-0}"
STUB
}

stub() {
	cat >"${BATS_TEST_TMPDIR}/bin/$1"
	chmod +x "${BATS_TEST_TMPDIR}/bin/$1"
}

# Compare a recorded value byte for byte: a trailing newline would break the code.
assert_recorded() {
	printf '%s' "$2" | cmp - "${SETUP_GIT_STATE}/$1"
}

# Expect the status check and then the given gh commands.
assert_gh_calls() {
	printf '%s\n' 'auth status --active --hostname github.com --json hosts' "$@" |
		cmp - "${SETUP_GIT_STATE}/gh"
}

# The script also restores gh's configuration when authentication fails.
assert_config_restored() {
	run -0 cat "${SETUP_GIT_CONFIG}"
	[[ ${output} == 'managed: true' ]]
}

status_json() {
	printf '{"hosts":{"github.com":[{"active":true,"state":"%s","scopes":"%s"}]}}' "$1" "$2" \
		>"${SETUP_GIT_STATE}/status.json"
}

@test "a first login copies the exact code and opens the browser" {
	run -0 bun "${project}/unix/setup-git.ts"
	assert_recorded clipboard ABCD-1234
	assert_recorded opened https://github.com/login/device
	assert_gh_calls 'auth login --web --git-protocol https --scopes workflow,read:packages,project'
	# Working helpers need no manual fallback.
	[[ ${output} != *ABCD-1234* && ${output} != *login/device* ]] || return 1
	assert_config_restored
}

@test "a failing clipboard and browser show the code and the URL" {
	SETUP_GIT_CLIPBOARD_STATUS=1 SETUP_GIT_OPENER_STATUS=1 run -0 bun "${project}/unix/setup-git.ts"
	[[ ${output} == *'Enter it manually: ABCD-1234'* ]] || return 1
	[[ ${output} == *'Open it manually: https://github.com/login/device'* ]] || return 1
}

@test "an expired token or a failing status check starts a new login" {
	local login='auth login --web --git-protocol https --scopes workflow,read:packages,project'
	status_json error ''
	run -0 bun "${project}/unix/setup-git.ts"
	assert_gh_calls "${login}"
	rm "${SETUP_GIT_STATE}/gh"
	SETUP_GIT_STATUS_EXIT=1 run -0 bun "${project}/unix/setup-git.ts"
	assert_gh_calls "${login}"
}

@test "missing scopes refresh only those scopes" {
	status_json success 'gist, repo, workflow'
	run -0 bun "${project}/unix/setup-git.ts"
	assert_gh_calls 'auth refresh --hostname github.com --scopes read:packages,project'
}

@test "a complete login changes nothing" {
	status_json success 'gist, workflow, read:packages, project'
	run -0 bun "${project}/unix/setup-git.ts"
	assert_gh_calls
	[[ ! -e ${SETUP_GIT_STATE}/opened ]] || return 1
}

@test "a failed login reports the output of gh and restores its configuration" {
	SETUP_GIT_LOGIN_STATUS=4 run ! bun "${project}/unix/setup-git.ts"
	[[ ${output} == *'exited with code 4'* ]] || return 1
	assert_config_restored
}
