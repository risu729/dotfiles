#!/usr/bin/env bats
# shellcheck shell=bash
# Bats supplies these variables; the setup function is invoked by Bats.
# shellcheck disable=SC2154

setup() {
	bats_require_minimum_version 1.7.0
	root=$(cd "${BATS_TEST_DIRNAME}/.." && pwd)
	mkdir -p "${BATS_TEST_TMPDIR}/bin"
	export HOTKEY_TEST_CALLS="${BATS_TEST_TMPDIR}/calls"
	cat >"${BATS_TEST_TMPDIR}/bin/defaults" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >>"${HOTKEY_TEST_CALLS}"
STUB
	chmod +x "${BATS_TEST_TMPDIR}/bin/defaults"
	# Off macOS, activateSettings is missing, which exercises the logout hint.
	[[ ! -e /System/Library ]] || skip 'would change the shortcuts of this Mac'
	PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
}

@test "hotkeys merge only the three Space shortcuts and report a missing activation" {
	run -0 bash "${root}/macos/set-input-hotkeys.sh"
	[[ ${output} == *'Log out and back in'* ]]
	mapfile -t calls <"${HOTKEY_TEST_CALLS}"
	[[ ${#calls[@]} == 3 ]]
	local expected=('60 262144' '64 1048576' '65 1572864') index id mask
	for index in "${!expected[@]}"; do
		read -r id mask <<<"${expected[index]}"
		[[ ${calls[index]} == "write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add ${id} "* ]]
		[[ ${calls[index]} == *"<integer>32</integer><integer>49</integer><integer>${mask}</integer>"* ]]
		[[ ${calls[index]} == *'<key>enabled</key><true/>'* ]]
	done
}
