#!/usr/bin/env bash
# Read-only probes used by mise/doctor/mise.toml. Use bash -x for failure details.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

assert_link() {
	test -L "$1" && test -e "$1"
}
assert_absent() {
	test ! -e "$1" && test ! -L "$1"
}

assert_hotkey() {
	local shortcuts parameters enabled
	shortcuts=$(defaults export com.apple.symbolichotkeys -)
	parameters=$(plutil -extract "AppleSymbolicHotKeys.$1.value.parameters" json -o - - <<<"${shortcuts}")
	test "${parameters}" = "[32,49,$2]"
	enabled=$(plutil -extract "AppleSymbolicHotKeys.$1.enabled" raw -o - - <<<"${shortcuts}")
	test "${enabled}" = true
}

assert_profile() {
	# Machine-owned TOML keeps its formatting and comments when a merge is unchanged.
	bun -e '
		const config = Bun.TOML.parse(await Bun.file(process.argv[1]).text());
		const expected = process.argv[2] === "personal" ? ["personal"] : [];
		if (JSON.stringify(config.env) !== JSON.stringify(expected)) process.exit(1);
	' "${HOME}/.config/mise/miserc.local.toml" "$1"
}

case "${1:?Specify shared, profile, linux, or macos}" in
shared)
	assert_link "${HOME}/.config/mise/config.toml"
	assert_link "${HOME}/.config/git/config"
	mise which eza
	mise which kubectl
	mise bootstrap files status --missing
	mise dotfiles status --missing "${HOME}/.codex/config.toml/shared" "${HOME}/.codex/config.toml/mcp"
	;;
# `mise current` exits 0 even when no version is selected; inspect stdout.
profile)
	selected_glab=$(mise current glab)
	case "${TEST_PROFILE:-}" in
	personal)
		assert_profile personal
		assert_link "${HOME}/.ssh/config"
		assert_link "${HOME}/.config/git/personal.gitconfig"
		assert_link "${HOME}/.config/git/unsw.gitconfig"
		test -d "${HOME}/.ghr/github.com/risu729/biwa/.git"
		[[ -n ${selected_glab} ]]
		;;
	bare)
		assert_profile bare
		assert_absent "${HOME}/.ssh/config"
		assert_absent "${HOME}/.config/git/personal.gitconfig"
		assert_absent "${HOME}/.config/git/unsw.gitconfig"
		assert_absent "${HOME}/.ghr/github.com/risu729/biwa"
		if [[ -n ${selected_glab} ]]; then
			echo 'Bare installation enabled a personal tool' >&2
			exit 1
		fi
		;;
	*)
		echo 'Set TEST_PROFILE=bare or personal' >&2
		exit 1
		;;
	esac
	;;
linux)
	assert_link "${HOME}/.bashrc"
	assert_link "${HOME}/.config/mimeapps.list"
	assert_link "${HOME}/.local/bin/wsl-open"
	if [[ ${TEST_PROFILE} == personal ]]; then
		test -f /etc/ssh/sshd_config.d/10-cloudflare-access.conf
	else
		assert_absent /etc/ssh/sshd_config.d/10-cloudflare-access.conf
	fi
	;;
macos)
	mise bootstrap macos defaults status --missing
	assert_hotkey 60 262144  # input source: Control-Space
	assert_hotkey 64 1048576 # Spotlight: Command-Space
	assert_hotkey 65 1572864 # Finder search: Command-Option-Space
	test -d "${HOME}/Pictures/Screenshots"
	grep --quiet '^source .*/\.config/zsh/zshrc"$' "${HOME}/.zshrc"
	assert_link "${HOME}/.config/zsh/zshrc"
	test ! -L "${HOME}/.bashrc"
	assert_absent "${HOME}/.config/mimeapps.list"
	assert_absent "${HOME}/.local/bin/wsl-open"
	test -d /Applications/Ghostty.app
	;;
*)
	echo 'Unknown installation probe' >&2
	exit 1
	;;
esac
