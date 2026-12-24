#!/bin/bash
# Every probe handles its own failures, so none relies on set -e in a condition
# or a command substitution.
# shellcheck disable=SC2310,SC2311
set -euo pipefail

# macOS lets only the user approve the Karabiner driver and Kanata's privacy
# permissions, and the setup succeeds without them. Report what is missing, or go
# through it in System Settings with --guide. Exits 1 while Kanata is not ready.
mode=${1:-report}
case "${mode}" in
report | --guide) ;;
*)
	echo "Usage: $0 [--guide]" >&2
	exit 2
	;;
esac
kanata='/Library/Application Support/Kanata/kanata'
log=${KANATA_LOG:-/var/log/kanata.log}
privacy='x-apple.systempreferences:com.apple.preference.security'

driver_enabled() {
	local extensions
	extensions=$(systemextensionsctl list 2>&1) || true
	[[ ${extensions} =~ org\.pqrs\.Karabiner-DriverKit-VirtualHIDDevice[^$'\n']*'[activated enabled]' ]]
}

# Print one field of the service, such as "pid" or "last exit code".
service_field() {
	local service
	service=$(launchctl print system/dev.kanata.kanata 2>/dev/null) || true
	awk -F ' = ' -v name="$1" '{ sub(/^[ \t]+/, "") } $1 == name { print $2; exit }' <<<"${service}"
}

# Kanata waits 2 seconds, then exits when a permission is missing, and launchd
# restarts it 10 seconds later (ThrottleInterval). A process that lives through a
# 5-second sample has passed those checks. Sample for longer than the interval,
# so that a new approval is seen.
kanata_running() {
	local before after
	for _ in 1 2 3 4; do
		before=$(service_field pid)
		sleep 5
		after=$(service_field pid)
		if [[ -n ${before} && ${before} == "${after}" ]]; then
			return 0
		fi
	done
	return 1
}

# The reason is the last line of the log; older lines may be about approvals
# given since. Kanata checks Input Monitoring first and reports one permission.
exit_reason() {
	local exit_code last
	exit_code=$(service_field 'last exit code')
	case "${exit_code}" in
	'')
		echo not-loaded
		return
		;;
	0)
		echo stopped
		return
		;;
	*) ;;
	esac
	last=$(awk 'NF { line = $0 } END { print line }' "${log}" 2>/dev/null) || true
	case "${last}" in
	*'macOS Input Monitoring permission'*) echo input-monitoring ;;
	*'macOS Accessibility permission'*) echo accessibility ;;
	*) echo unknown ;;
	esac
}

explain() {
	case "$1" in
	driver)
		echo 'The Karabiner driver is not enabled. Turn it on in System Settings > General > Login Items & Extensions > Driver Extensions.'
		echo 'If it is not listed there, see /var/log/kanata-driver-activation.log.'
		;;
	input-monitoring)
		echo "Kanata lacks Input Monitoring. Allow ${kanata} in System Settings > Privacy & Security > Input Monitoring."
		;;
	accessibility)
		echo "Kanata lacks Accessibility. Allow ${kanata} in System Settings > Privacy & Security > Accessibility."
		;;
	not-loaded) echo 'The Kanata service is not loaded. Run macos/setup-kanata.sh to install it.' ;;
	stopped)
		# Left Control-Space-Escape is Kanata's emergency exit; launchd keeps it stopped.
		echo 'Kanata was stopped. Start it with: sudo launchctl kickstart system/dev.kanata.kanata'
		;;
	*) echo "Kanata does not keep running. See ${log}." ;;
	esac
}

open_settings() {
	case "$1" in
	driver) open 'x-apple.systempreferences:com.apple.LoginItems-Settings.extension' ;;
	input-monitoring) open "${privacy}?Privacy_ListenEvent" ;;
	accessibility) open "${privacy}?Privacy_Accessibility" ;;
	*) return 1 ;;
	esac
}

# Print every known problem, one per line. Kanata cannot start without the
# driver either, so an unexplained exit counts only when the driver is enabled.
find_problems() {
	local driver=true reason
	if ! driver_enabled; then
		driver=false
		echo driver
	fi
	if ! kanata_running; then
		reason=$(exit_reason)
		if [[ ${reason} != unknown || ${driver} == true ]]; then
			echo "${reason}"
		fi
	fi
}

previous=''
while true; do
	problems=$(find_problems)
	if [[ -z ${problems} ]]; then
		echo 'Kanata is running and its driver is enabled.'
		exit 0
	fi
	if [[ ${mode} == report ]]; then
		while IFS= read -r problem; do
			explain "${problem}"
		done <<<"${problems}"
		echo "Run ${BASH_SOURCE[0]} --guide to go through these steps."
		exit 1
	fi
	problem=${problems%%$'\n'*}
	explain "${problem}"
	case "${problem}" in
	not-loaded | stopped | unknown) exit 1 ;;
	*) ;;
	esac
	if [[ ${problem} != driver ]]; then
		echo 'If it is not listed, add it with the + button; Command-Shift-G accepts the path.'
		if [[ ${problem} == "${previous}" ]]; then
			# The binary is ad-hoc signed, so an entry is tied to one build.
			echo 'Still not allowed. If it is listed and turned on, the entry belongs to an older binary: remove it and add it again.'
		fi
	fi
	open_settings "${problem}" || echo 'Could not open System Settings; open it yourself.' >&2
	read -r -p 'Press Enter to check again, or enter q to stop: ' answer
	if [[ ${answer} == q ]]; then
		exit 1
	fi
	previous=${problem}
done
