#!/usr/bin/env bats
# shellcheck shell=bash
# Bats supplies these variables; the setup function is invoked by Bats.
# shellcheck disable=SC2154

setup() {
	bats_require_minimum_version 1.7.0
	root=$(cd "${BATS_TEST_DIRNAME}/.." && pwd)
	check="${root}/macos/check-kanata.sh"
	state="${BATS_TEST_TMPDIR}/state"
	mkdir -p "${BATS_TEST_TMPDIR}/bin" "${state}"
	export KANATA_TEST_STATE="${state}"
	export KANATA_LOG="${state}/kanata.log"
	export PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
	# An approved machine: the driver is enabled and Kanata keeps its PID.
	echo 'activated enabled' >"${state}/driver"
	echo 42 >"${state}/pid"
	echo '(never exited)' >"${state}/exit-code"
	: >"${KANATA_LOG}"
	stub systemextensionsctl <<'STUB'
#!/bin/bash
cat <<LIST
1 extension(s)
--- com.apple.system_extension.driver_extension
enabled	active	teamID	bundleID (version)	name	[state]
*	*	G43BCU2T37	org.pqrs.Karabiner-DriverKit-VirtualHIDDevice (1.8.0/1.8.0)	org.pqrs.Karabiner-DriverKit-VirtualHIDDevice	[$(<"${KANATA_TEST_STATE}/driver")]
LIST
STUB
	# An empty PID file is a service between two crashes; "changing" is a new
	# process at every sample.
	stub launchctl <<'STUB'
#!/bin/bash
if [[ -e ${KANATA_TEST_STATE}/not-loaded ]]; then exit 113; fi
pid=$(<"${KANATA_TEST_STATE}/pid")
if [[ ${pid} == changing ]]; then pid=${RANDOM}${RANDOM}; fi
printf 'system/dev.kanata.kanata = {\n\tstate = x\n'
if [[ -n ${pid} ]]; then printf '\tpid = %s\n' "${pid}"; fi
printf '\tlast exit code = %s\n}\n' "$(<"${KANATA_TEST_STATE}/exit-code")"
STUB
	stub sleep <<'STUB'
#!/bin/bash
STUB
	# Opening a pane applies the next approval queued by the test, if any.
	stub open <<'STUB'
#!/bin/bash
echo "$1" >>"${KANATA_TEST_STATE}/opened"
next="${KANATA_TEST_STATE}/approve-$(wc -l <"${KANATA_TEST_STATE}/opened" | tr -d ' ')"
if [[ -f ${next} ]]; then source "${next}"; fi
exit "${OPEN_TEST_STATUS:-0}"
STUB
}

stub() {
	cat >"${BATS_TEST_TMPDIR}/bin/$1"
	chmod +x "${BATS_TEST_TMPDIR}/bin/$1"
}

deny() {
	: >"${state}/pid"
	echo 1 >"${state}/exit-code"
	echo "Error: kanata needs macOS $1 permission. Enable kanata in System Settings" >>"${KANATA_LOG}"
}

@test "an approved machine reports success without opening System Settings" {
	for argument in '' --guide; do
		run -0 bash "${check}" ${argument:+"${argument}"} </dev/null
		[[ ${output} == 'Kanata is running and its driver is enabled.' ]]
	done
	[[ ! -e ${state}/opened ]]
}

@test "a report lists the driver and the missing permission without opening panes" {
	echo 'activated waiting for user' >"${state}/driver"
	deny Accessibility
	run -1 bash "${check}"
	[[ ${output} == *'driver is not enabled'*'lacks Accessibility'*'--guide'* ]]
	[[ ! -e ${state}/opened ]]
}

@test "a driver waiting for approval does not add an unexplained exit" {
	echo 'activated waiting for user' >"${state}/driver"
	: >"${state}/pid"
	run -1 bash "${check}"
	[[ ${output} == *'driver is not enabled'* ]]
	[[ ${output} != *'does not keep running'* ]]
}

@test "a restarting service without a permission error points to the log" {
	echo changing >"${state}/pid"
	run -1 bash "${check}" --guide </dev/null
	[[ ${output} == *"does not keep running. See ${KANATA_LOG}"* ]]
	[[ ! -e ${state}/opened ]]
}

@test "the guide opens each pane in turn until everything is approved" {
	echo 'activated waiting for user' >"${state}/driver"
	deny 'Input Monitoring'
	cat >"${state}/approve-1" <<'STEP'
echo 'activated enabled' >"${KANATA_TEST_STATE}/driver"
STEP
	cat >"${state}/approve-2" <<'STEP'
echo 'kanata needs macOS Accessibility permission.' >>"${KANATA_LOG}"
STEP
	cat >"${state}/approve-3" <<'STEP'
echo 42 >"${KANATA_TEST_STATE}/pid"
STEP
	run -0 bash "${check}" --guide <<<$'\n\n\n'
	[[ ${output} != *'older binary'* ]]
	[[ $(<"${state}/opened") == *LoginItems-Settings.extension$'\n'*Privacy_ListenEvent$'\n'*Privacy_Accessibility ]]
}

@test "the guide explains a stale entry when a permission stays missing, and can be stopped" {
	deny Accessibility
	run -1 bash "${check}" --guide <<<$'\nq'
	[[ ${output} == *'older binary'* ]]
}

@test "the guide still waits when System Settings cannot be opened" {
	deny Accessibility
	OPEN_TEST_STATUS=1 run -1 bash "${check}" --guide <<<q
	[[ ${output} == *'open it yourself'* ]]
}

@test "a permission error followed by another error is not the reason" {
	deny Accessibility
	echo 'Error: failed to open keyboard device(s): grab failed' >>"${KANATA_LOG}"
	run -1 bash "${check}"
	[[ ${output} == *'does not keep running'* && ${output} != *Accessibility* ]]
}

@test "the emergency exit is reported as stopped despite an old permission error" {
	deny Accessibility
	echo 0 >"${state}/exit-code"
	run -1 bash "${check}" --guide </dev/null
	[[ ${output} == *'was stopped'*kickstart* && ${output} != *Accessibility* ]]
	[[ ! -e ${state}/opened ]]
}

@test "a service that is not loaded is reported despite an old permission error" {
	deny Accessibility
	touch "${state}/not-loaded"
	run -1 bash "${check}" --guide </dev/null
	[[ ${output} == *'not loaded'* && ${output} != *Accessibility* ]]
}

@test "an unknown argument is rejected" {
	run -2 bash "${check}" --unknown
	[[ ${output} == *'Usage:'* ]]
}
