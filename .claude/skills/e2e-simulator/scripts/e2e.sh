#!/usr/bin/env bash
# Helpers for the e2e-simulator skill. See ../SKILL.md.
#
# Overrides:
#   DEVELOPER_DIR    Xcode to use, when more than one is installed
#   E2E_PROJECT      default: "Shared Schedule.xcodeproj"
#   E2E_SCHEME       default: "Shared Schedule"
#   E2E_BUNDLE_ID    default: com.Kyoi.Shared-Schedule
#   E2E_SUPABASE_URL default: http://127.0.0.1:54321 (Config/Debug.xcconfig)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUNDLE_ID="${E2E_BUNDLE_ID:-com.Kyoi.Shared-Schedule}"
PROJECT="${E2E_PROJECT:-Shared Schedule.xcodeproj}"
SCHEME="${E2E_SCHEME:-Shared Schedule}"
SUPABASE_URL="${E2E_SUPABASE_URL:-http://127.0.0.1:54321}"
STAMP_DIR="$HOME/Library/Caches/e2e-simulator"

# The main checkout, even when this runs from a git worktree
repo_root() {
	local common
	common="$(git -C "$SCRIPT_DIR" rev-parse --path-format=absolute --git-common-dir)"
	dirname "$common"
}

# Prints the Xcode developer dir. Never changes xcode-select.
resolve_developer_dir() {
	if [[ -n "${DEVELOPER_DIR:-}" ]]; then
		echo "$DEVELOPER_DIR"
		return
	fi
	local selected
	selected="$(xcode-select -p 2>/dev/null || true)"
	if [[ "$selected" == */Contents/Developer ]]; then
		echo "$selected"
		return
	fi
	local found=() app
	for app in /Applications/Xcode*.app; do
		[[ -d "$app/Contents/Developer" ]] && found+=("$app/Contents/Developer")
	done
	if [[ ${#found[@]} -eq 1 ]]; then
		echo "${found[0]}"
		return
	fi
	if [[ ${#found[@]} -eq 0 ]]; then
		echo "MISSING: no Xcode found in /Applications" >&2
	else
		echo "MISSING: several Xcodes found, set DEVELOPER_DIR to one of: ${found[*]}" >&2
	fi
	return 1
}

setup_env() {
	DEVELOPER_DIR="$(resolve_developer_dir)" || return 1
	export DEVELOPER_DIR
	export MAESTRO_CLI_NO_ANALYTICS=1
	export PATH="$PATH:$HOME/.maestro/bin"
}

build_settings() {
	(cd "$(repo_root)" && xcodebuild -showBuildSettings \
		-project "$PROJECT" \
		-scheme "$SCHEME" \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$1" 2>/dev/null)
}

# Reads all of its input: exiting early can kill the writer with SIGPIPE when the
# settings outgrow the pipe buffer, which pipefail turns into a failure.
setting() {
	awk -F' = ' -v key="$1" '$1 ~ "^ *" key "$" && !found { print $2; found = 1 }'
}

# Changes that can affect the build. Markdown, docs/, and .claude/ can't, so they
# don't count.
code_changes() {
	git -C "$1" status --porcelain | grep -vE '\.md"?$| "?(docs|\.claude)/' || true
}

# Identifies the code a build would contain: "<sha>" or "<sha>+dirty"
code_state() {
	local state
	state="$(git -C "$1" rev-parse --short HEAD)"
	[[ -z "$(code_changes "$1")" ]] || state="$state+dirty"
	echo "$state"
}

current_stamp() {
	code_state "$(repo_root)"
}

# Hashes the whole installed app. Debug code lives in <App>.debug.dylib, not the
# main executable, so hashing the executable alone wouldn't notice a new build.
installed_hash() {
	local app
	app="$(xcrun simctl get_app_container "$1" "$BUNDLE_ID" app)" || return 1
	(cd "$app" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum | shasum | cut -d' ' -f1)
}

# Whether the installed app is known to match the current checkout
build_status() {
	local udid="$1" stamp_file="$STAMP_DIR/$1.stamp" built built_hash current
	if [[ ! -f "$stamp_file" ]]; then
		echo "build unknown (not built by e2e.sh), rebuild"
		return
	fi
	built="$(sed -n 1p "$stamp_file")"
	built_hash="$(sed -n 2p "$stamp_file")"
	if [[ "$built_hash" != "$(installed_hash "$udid")" ]]; then
		echo "build differs, rebuild (the installed app isn't the one e2e.sh installed)"
		return
	fi
	current="$(current_stamp)"
	if [[ "$built" == "$current" && "$current" != *dirty* ]]; then
		echo "build matches checkout ($built)"
	else
		echo "build differs, rebuild (built: $built, now: $current)"
	fi
}

check_backend() {
	local status=0
	if ! docker info >/dev/null 2>&1; then
		echo "MISSING Docker isn't running. Ask the user to open Docker Desktop, then run: supabase start"
		return 1
	fi
	echo "OK      Docker"
	local code
	code="$(curl -s -o /dev/null -w '%{http_code}' "$SUPABASE_URL/auth/v1/health" || true)"
	if [[ "$code" == "200" ]]; then
		echo "OK      Local Supabase: $SUPABASE_URL"
	else
		echo "MISSING Local Supabase at $SUPABASE_URL (HTTP $code). Run: supabase start. Right after db reset GoTrue can return 500 for a few seconds"
		status=1
	fi
	if ! grep -q '127.0.0.1:54321' "$(repo_root)/Config/Debug.xcconfig" 2>/dev/null; then
		echo "WARN    Config/Debug.xcconfig doesn't point at 127.0.0.1:54321, so the app may not use local Supabase"
	fi
	return "$status"
}

cmd_doctor() {
	local root status=0
	root="$(repo_root)"

	if setup_env; then
		echo "OK      Xcode: $DEVELOPER_DIR"
	else
		return 1
	fi

	if command -v maestro >/dev/null 2>&1; then
		echo "OK      Maestro: $(maestro --version 2>/dev/null | tail -1)"
	else
		echo "MISSING Maestro. Ask before installing: curl -fsSL https://get.maestro.mobile.dev | bash"
		status=1
	fi

	if java -version >/dev/null 2>&1; then
		echo "OK      Java: $(java -version 2>&1 | head -1)"
	else
		echo "MISSING Java, which Maestro needs. Ask before installing."
		status=1
	fi

	echo "OK      Repo: $root ($(git -C "$root" branch --show-current) @ $(git -C "$root" rev-parse --short HEAD))"
	[[ -z "$(code_changes "$root")" ]] || echo "WARN    Repo has uncommitted code changes, and the build will include them"

	check_backend || status=1

	echo "Booted simulators:"
	local booted line udid
	booted="$(xcrun simctl list devices booted | grep '(Booted)' || true)"
	if [[ -z "$booted" ]]; then
		echo "MISSING none booted. Available: e2e.sh sim list devices available"
		status=1
	else
		while IFS= read -r line; do
			udid="$(echo "$line" | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')"
			if xcrun simctl get_app_container "$udid" "$BUNDLE_ID" data >/dev/null 2>&1; then
				echo "$line | app installed | $(build_status "$udid")"
			else
				echo "$line | app not installed"
			fi
		done <<<"$booted"
	fi
	return "$status"
}

cmd_build() {
	local udid="${1:?usage: e2e.sh build <udid>}"
	setup_env
	local stamp
	stamp="$(current_stamp)"
	(cd "$(repo_root)" && xcodebuild build \
		-project "$PROJECT" \
		-scheme "$SCHEME" \
		-configuration Debug \
		-destination "platform=iOS Simulator,id=$udid" \
		-quiet)
	local settings product
	settings="$(build_settings "$udid")"
	product="$(echo "$settings" | setting TARGET_BUILD_DIR)/$(echo "$settings" | setting FULL_PRODUCT_NAME)"
	xcrun simctl install "$udid" "$product"
	mkdir -p "$STAMP_DIR"
	printf '%s\n%s\n' "$stamp" "$(installed_hash "$udid")" >"$STAMP_DIR/$udid.stamp"
	echo "Installed $product ($stamp)"
}

cmd_flow() {
	local udid="${1:?usage: e2e.sh flow <udid> <out_dir> <flow.yaml>}"
	local out="${2:?usage: e2e.sh flow <udid> <out_dir> <flow.yaml>}"
	local flow="${3:?usage: e2e.sh flow <udid> <out_dir> <flow.yaml>}"
	setup_env
	mkdir -p "$out"
	local status=0
	maestro --device "$udid" test --debug-output "$out" "$flow" || status=$?
	echo "Flow exit code: $status"
	echo "Output: $(ls -td "$out"/.maestro/tests/*/ 2>/dev/null | head -1)"
	return "$status"
}

cmd_snap() {
	local udid="${1:?usage: e2e.sh snap <udid> <out_dir> <name>}"
	local out="${2:?usage: e2e.sh snap <udid> <out_dir> <name>}"
	local name="${3:?usage: e2e.sh snap <udid> <out_dir> <name>}"
	setup_env
	mkdir -p "$out"
	maestro --device "$udid" hierarchy >"$out/$name.json" 2>/dev/null
	xcrun simctl io "$udid" screenshot "$out/$name.png" >/dev/null 2>&1
	echo "Screenshot: $out/$name.png"
	python3 -I "$SCRIPT_DIR/show_hierarchy.py" "$out/$name.json"
}

prefs_plist() {
	local container
	container="$(xcrun simctl get_app_container "$1" "$BUNDLE_ID" data)" || return 1
	echo "$container/Library/Preferences/$BUNDLE_ID.plist"
}

# A key or plist that isn't there is already deleted. Any other failure is real.
delete_pref() {
	[[ -f "$2" ]] || return 0
	plutil -lint -s "$2" >/dev/null || return 1
	plutil -type "$1" "$2" >/dev/null 2>&1 || return 0
	plutil -remove "$1" "$2" >/dev/null
}

# Reads a string setting, such as app.theme.selected or app.language.selected.
# Terminates the app first, because the file can lag behind a running app.
cmd_pref_get() {
	local udid="${1:?usage: e2e.sh pref-get <udid> <key>}"
	local key="${2:?usage: e2e.sh pref-get <udid> <key>}"
	setup_env
	xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
	local plist
	plist="$(prefs_plist "$udid")"
	plutil -extract "$key" raw -o - "$plist" 2>/dev/null || echo "(not set)"
}

# Writes a string setting and relaunches. Use --delete to remove it.
cmd_pref_set() {
	local udid="${1:?usage: e2e.sh pref-set <udid> <key> <string>|--delete}"
	local key="${2:?usage: e2e.sh pref-set <udid> <key> <string>|--delete}"
	local value="${3:?usage: e2e.sh pref-set <udid> <key> <string>|--delete}"
	setup_env
	xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true
	local plist status=0
	plist="$(prefs_plist "$udid")"
	if [[ "$value" == "--delete" ]]; then
		delete_pref "$key" "$plist" || status=$?
	else
		[[ -f "$plist" ]] || plutil -create xml1 "$plist" || status=$?
		[[ "$status" -ne 0 ]] || plutil -replace "$key" -string "$value" "$plist" || status=$?
	fi
	xcrun simctl launch "$udid" "$BUNDLE_ID" >/dev/null
	if [[ "$status" -ne 0 ]]; then
		echo "FAILED to change $key, relaunched the app" >&2
		return "$status"
	fi
	echo "Set $key, relaunched the app"
}

# Runs simctl with the right Xcode, for anything without its own command
cmd_sim() {
	setup_env
	xcrun simctl "$@"
}

case "${1:-}" in
	doctor) shift; cmd_doctor "$@" ;;
	build) shift; cmd_build "$@" ;;
	flow) shift; cmd_flow "$@" ;;
	snap) shift; cmd_snap "$@" ;;
	pref-get) shift; cmd_pref_get "$@" ;;
	pref-set) shift; cmd_pref_set "$@" ;;
	sim) shift; cmd_sim "$@" ;;
	*)
		cat >&2 <<-'USAGE'
			usage: e2e.sh doctor
			       e2e.sh build <udid>
			       e2e.sh flow <udid> <out_dir> <flow.yaml>
			       e2e.sh snap <udid> <out_dir> <name>
			       e2e.sh pref-get <udid> <key>
			       e2e.sh pref-set <udid> <key> <string>|--delete
			       e2e.sh sim <simctl args...>
		USAGE
		exit 2
		;;
esac
