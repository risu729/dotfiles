#!/bin/bash
set -euo pipefail

# Kanata's Caps Lock sends Control-Space. macOS gives the same shortcut to
# Spotlight while Spotlight's own entry is unset, and Spotlight wins. Finder
# search likewise takes Control-Option-Space from the next input source. Set the
# three explicitly; -dict-add keeps the other shortcuts.
hotkey() {
	local id=$1 modifiers=$2
	# parameters: ASCII code, virtual key code and modifier mask. Both codes are Space.
	defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add "${id}" \
		"<dict><key>enabled</key><true/><key>value</key><dict><key>parameters</key><array><integer>32</integer><integer>49</integer><integer>${modifiers}</integer></array><key>type</key><string>standard</string></dict></dict>"
}
control=262144
option=524288
command=1048576
hotkey 60 "${control}"            # Select the previous input source
hotkey 64 "${command}"            # Show Spotlight search
hotkey 65 "$((command | option))" # Show Finder search window

# Load the shortcuts into the current session.
if ! /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u; then
	echo 'Log out and back in to apply the keyboard shortcuts.' >&2
fi
