#!/usr/bin/env bats
# shellcheck shell=bash
# shellcheck disable=SC2154

setup() {
	bats_require_minimum_version 1.7.0
	root=$(cd "${BATS_TEST_DIRNAME}/.." && pwd)
	fixture="${BATS_TEST_TMPDIR}/discovery"
	local_mise=${LOCAL_CONFIG_TEST_MISE:-$(command -v mise)}
	mkdir -p "${fixture}/config" "${fixture}/project"
	printf '[settings]\nexperimental = true\n' >"${fixture}/config/config.toml"
	# Use the production declarations and templates, changing only the destination.
	bun - "${root}" "${fixture}" <<'JS'
import { resolve } from "node:path";
const [root, fixture] = process.argv.slice(2);
const config = Bun.TOML.parse(await Bun.file(`${root}/mise.toml`).text());
const group = config.dotfile_groups.config;
const sourceRoot = resolve(config.settings.dotfiles.root.replace("{{ config_root }}", root), group.root);
let output = "[settings]\nexperimental = true\n";
for (const key of ["~/.config/mise/miserc.toml", "~/.config/mise/miserc.local.toml/profile"]) {
  const declared = group.entries[key];
  const inferred = key.slice(group.target.length + 1) + (declared?.mode === "template" ? ".tera" : "");
  const entry = declared && { ...declared, source: declared.source ?? inferred };
  if (!entry) throw new Error(`Missing declaration: ${key}`);
  output += `\n[dotfiles.${JSON.stringify(key.replace("~/.config/mise", `${fixture}/config`))}]\n`;
  for (const [name, value] of Object.entries(entry)) {
    output += `${name} = ${JSON.stringify(name === "source" ? resolve(sourceRoot, value) : value)}\n`;
  }
}
await Bun.write(`${fixture}/project/mise.toml`, output);
JS
}

isolated() {
	env -u MISE_CONFIG_FILE -u MISE_GLOBAL_CONFIG_FILE MISE_ASDF_COMPAT=0 MISE_USE_TOML=1 MISE_CONFIG_DIR="${fixture}/config" MISE_SYSTEM_CONFIG_DIR="${fixture}/system" \
		MISE_DATA_DIR="${fixture}/data" MISE_STATE_DIR="${fixture}/state" \
		MISE_CACHE_DIR="${fixture}/cache" MISE_CEILING_PATHS="${fixture}" \
		MISE_TRUSTED_CONFIG_PATHS="${fixture}" MISE_OFFLINE=true CI=true \
		"${local_mise}" --cd "${fixture}/project" "$@"
}

@test "machine profile discovery preserves unrelated local settings across profile changes" {
	cat >"${fixture}/config/miserc.local.toml" <<'TOML'
# Keep this machine's discovery boundary.
ceiling_paths = ["/machine-boundary"]
env = ["old"]
TOML
	MISE_ENV=personal isolated dot apply --yes --force
	grep -F 'env = ["personal"]' "${fixture}/config/miserc.local.toml"
	grep -F 'ceiling_paths = ["/machine-boundary"]' "${fixture}/config/miserc.local.toml"
	grep -F '# Keep this machine' "${fixture}/config/miserc.local.toml"
	run ! grep -q '^env =' "${fixture}/config/miserc.toml"

	MISE_ENV='' isolated dot apply --yes --force
	grep -F 'env = []' "${fixture}/config/miserc.local.toml"
	grep -F 'ceiling_paths = ["/machine-boundary"]' "${fixture}/config/miserc.local.toml"
	grep -F 'auto_env = true' "${fixture}/config/miserc.toml"
}

@test "new global tools and dotfiles are routed to machine-owned fragments" {
	bun - "${root}" "${fixture}" <<'JS'
const [root, fixture] = process.argv.slice(2);
const config = Bun.TOML.parse(await Bun.file(`${root}/unix/home/.config/mise/config.toml`).text());
let output = "[settings]\nexperimental = true\n[settings.write_targets]\n";
for (const [name, path] of Object.entries(config.settings.write_targets)) {
  output += `${name} = ${JSON.stringify(path.replace("~/.config/mise", `${fixture}/config`))}\n`;
}
await Bun.write(`${fixture}/config/config.toml`, output);
JS
	cp "${fixture}/config/config.toml" "${fixture}/before.toml"
	mkdir -p "${fixture}/data/plugins/asdf-routing-fixture/bin"
	cat >"${fixture}/data/plugins/asdf-routing-fixture/bin/install" <<'SH'
#!/bin/sh
mkdir -p "$ASDF_INSTALL_PATH/bin"
printf '#!/bin/sh\necho fixture\n' >"$ASDF_INSTALL_PATH/bin/routing-fixture"
chmod +x "$ASDF_INSTALL_PATH/bin/routing-fixture"
SH
	chmod +x "${fixture}/data/plugins/asdf-routing-fixture/bin/install"
	# Neither modern nor legacy caller overrides may escape the fixture.
	printf '# host sentinel\n' >"${fixture}/host.toml"
	cp "${fixture}/host.toml" "${fixture}/host-global.toml"
	MISE_CONFIG_FILE="${fixture}/host.toml" MISE_GLOBAL_CONFIG_FILE="${fixture}/host-global.toml" \
		MISE_ENV='' isolated use --global asdf:routing-fixture@1.0.0
	grep -Fx '# host sentinel' "${fixture}/host.toml"
	cmp "${fixture}/host.toml" "${fixture}/host-global.toml"
	grep -F '1.0.0' "${fixture}/config/conf.d/90-tools.local.toml"
	cmp "${fixture}/before.toml" "${fixture}/config/config.toml"

	printf 'machine setting\n' >"${fixture}/machine.conf"
	MISE_ENV='' isolated dot add --yes --no-apply --source "${fixture}/source.conf" "${fixture}/machine.conf"
	grep -F 'machine.conf' "${fixture}/config/conf.d/92-dotfiles.local.toml"
	cmp "${fixture}/before.toml" "${fixture}/config/config.toml"
}
