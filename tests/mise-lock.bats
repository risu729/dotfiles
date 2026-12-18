#!/usr/bin/env bats
# shellcheck shell=bash
# Bats supplies test paths and captured output.
# Each Bats test has its own shell and deliberately exports independent fixtures.
# shellcheck disable=SC2030,SC2031,SC2154

setup() {
	bats_require_minimum_version 1.7.0
	REAL_MISE=$(command -v mise)
	export REPOSITORY="${BATS_TEST_TMPDIR}/repository"
	export GLOBAL="${REPOSITORY}/unix/home/.config/mise"
	export FAKE_CALLS="${BATS_TEST_TMPDIR}/calls"
	mkdir -p "${REPOSITORY}/mise-tasks/verify" "${GLOBAL}" "${BATS_TEST_TMPDIR}/bin"
	cp "${BATS_TEST_DIRNAME}/../mise-tasks/verify/mise-lock" "${REPOSITORY}/mise-tasks/verify/mise-lock"
	for lockfile in mise.lock mise.personal.lock; do
		printf '# fixture\n' >"${GLOBAL}/${lockfile}"
	done
	cat >"${BATS_TEST_TMPDIR}/bin/mise" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf '%s|%s|%s|%s\n' "${MISE_ENV:-bare}" "${MISE_CONFIG_DIR}" "${MISE_GLOBAL_CONFIG_FILE:-unset}" "${MISE_LOCKED_SCOPES:-unset}" >>"${FAKE_CALLS}"
[[ ${*} == *'lock --check --global'* ]]
[[ ${MISE_AUTO_ENV} == true ]]
profile=${MISE_ENV:-bare}
if [[ ${profile} == "${FAKE_TARGET:-personal}" ]]; then
  case ${FAKE_RESULT:-clean} in
    stale) echo '  - jq@latest is not in the lockfile' >&2; exit 1 ;;
    empty) exit 0 ;;
    unconfigured) echo '! No tools configured to lock'; exit 0 ;;
    warning) echo 'mise WARN skipping tool stub' >&2 ;;
  esac
fi
[[ ${profile} == personal ]] && printf '✓ %s/mise.personal.lock is up to date (1 tool version, 1 platform entry)\n' "${MISE_CONFIG_DIR}"
printf '✓ %s/mise.lock is up to date (1 tool version, 1 platform entry)\n  jq@1.8.2 for linux-x64: checksum only\n' "${MISE_CONFIG_DIR}"
STUB
	chmod +x "${BATS_TEST_TMPDIR}/bin/mise"
	export PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
}

@test "lock check covers both profiles of the repository's global config without caller overrides" {
	export MISE_ENV=unrelated MISE_GLOBAL_CONFIG_FILE=/nonexistent MISE_LOCKED_SCOPES=project
	export MISE_CONFIG_DIR=/nonexistent
	run -0 bash "${REPOSITORY}/mise-tasks/verify/mise-lock"
	count=$(wc -l <"${FAKE_CALLS}")
	[[ ${count} -eq 2 ]]
	grep -Fxq "bare|${GLOBAL}|unset|unset" "${FAKE_CALLS}"
	grep -Fxq "personal|${GLOBAL}|unset|unset" "${FAKE_CALLS}"
	# The per-platform listing stays out of the log.
	[[ ${output} != *'for linux-x64'* ]]
}

@test "lock check reports both profiles when the first one is stale" {
	export FAKE_RESULT=stale FAKE_TARGET=bare
	run -1 bash "${REPOSITORY}/mise-tasks/verify/mise-lock"
	[[ ${output} == *'jq@latest is not in the lockfile'* ]]
	[[ ${output} == *'mise lock --global'* ]]
	count=$(wc -l <"${FAKE_CALLS}")
	[[ ${count} -eq 2 ]]
}

@test "lock check fails closed without an explicit clean result" {
	for result in empty unconfigured warning; do
		export FAKE_RESULT=${result}
		run -1 bash "${REPOSITORY}/mise-tasks/verify/mise-lock"
	done
}

@test "lock check rejects a missing lockfile" {
	rm "${GLOBAL}/mise.personal.lock"
	run -1 bash "${REPOSITORY}/mise-tasks/verify/mise-lock"
	[[ ${output} == *'Missing lockfile: unix/home/.config/mise/mise.personal.lock'* ]]
	[[ ! -e ${FAKE_CALLS} ]]
}

# The installed mise proves the profile discovery and that `latest` resolves
# from the lockfile offline. The entry is a real one, so the check needs no network.
real_fixture() {
	PATH="$(dirname "${REAL_MISE}"):${PATH}"
	export PATH
	printf '[settings]\nexperimental = true\nlockfile = true\n[tools]\njq = "latest"\n' >"${GLOBAL}/config.toml"
	printf '[tools]\njq = "1.8"\n' >"${GLOBAL}/config.personal.toml"
	cat >"${GLOBAL}/mise.lock" <<'LOCK'
lockfile_version = 5

[[tools.jq]]
version = "1.8.1"
backend = "aqua:jqlang/jq"
specifiers = ["latest"]

[tools.jq."platforms.linux-x64"]
checksum = "sha256:020468de7539ce70ef1bceaf7cde2e8c4f2ca6c3afb84642aabc5c97d9fc2a0d"
url = "https://github.com/jqlang/jq/releases/download/jq-1.8.1/jq-linux-amd64"
LOCK
	sed 's/specifiers = \["latest"\]/specifiers = ["1.8"]/' "${GLOBAL}/mise.lock" >"${GLOBAL}/mise.personal.lock"
}

@test "real mise accepts a lockfile whose latest pin is older than upstream, offline" {
	real_fixture
	cp "${GLOBAL}/mise.lock" "${BATS_TEST_TMPDIR}/current.lock"
	HTTPS_PROXY=http://127.0.0.1:9 HTTP_PROXY=http://127.0.0.1:9 run -0 bash "${REPOSITORY}/mise-tasks/verify/mise-lock"
	[[ ${output} == *'mise.personal.lock is up to date'* ]]
	cmp "${BATS_TEST_TMPDIR}/current.lock" "${GLOBAL}/mise.lock"
}

@test "real mise rejects a bare global tool missing from the lockfile" {
	real_fixture
	printf 'yq = "latest"\n' >>"${GLOBAL}/config.toml"
	run -1 bash "${REPOSITORY}/mise-tasks/verify/mise-lock"
	[[ ${output} == *'yq@latest is not in the lockfile'* ]]
}

@test "real mise rejects a personal request the personal lockfile does not bind" {
	real_fixture
	printf '[tools]\njq = "1.7"\n' >"${GLOBAL}/config.personal.toml"
	run -1 bash "${REPOSITORY}/mise-tasks/verify/mise-lock"
	[[ ${output} == *'mise.personal.lock would fail a locked install'* ]]
	[[ ${output} == *'jq@1.7'* ]]
}
