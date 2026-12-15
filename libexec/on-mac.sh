#!/bin/bash
# pawpress — the part that runs on the Mac.
#
# You never run this file yourself: `pawpress` on the server sends it over the
# SSH tunnel and calls one of the commands at the bottom. Nothing is installed
# on the Mac for this; it only uses what macOS and Xcode already have.
#
# Why drive the Xcode app instead of running `xcodebuild` over SSH?
# Code signing needs the login keychain, and an SSH session can't unlock it
# (you get "errSecInternalComponent"). The Xcode app the user has open already
# has access, so we ask *it* to press ▶ via AppleScript.
#
# Human-readable progress goes to stderr; stdout is only for data (screenshots).
# Written for the bash 3.2 that ships with macOS.

set -u
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin:$PATH"

say() { echo "$*" >&2; }
die() { echo "pawpress: $*" >&2; exit 1; }
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# Finds the open Xcode window for a project path. AppleScript compares text
# without case, which matches how macOS treats paths.
WS_FN='on ws_for(p)
	tell application "Xcode"
		repeat with d in workspace documents
			try
				if (path of d) is p then return contents of d
			end try
		end repeat
	end tell
	error "not open in Xcode: " & p
end ws_for'

# xa '<applescript with "on run argv">' args...
xa() {
	local body="$1"
	shift
	printf '%s\n%s\n' "$WS_FN" "$body" | osascript - "$@"
}

need_gui() {
	local who
	who=$(stat -f %Su /dev/console 2>/dev/null || echo "")
	if [ "$who" = "root" ] || [ -z "$who" ]; then
		die "nobody is logged in on the Mac's screen, so Xcode can't run. Log in on the Mac once (the screen can stay locked)."
	fi
}

open_project() {
	local proj="$1" i r
	[ -e "$proj" ] || die "project not found on the Mac: $proj"
	need_gui
	# Opening the project (not just Xcode) skips the welcome window.
	open -a Xcode "$proj" || die "couldn't open Xcode"
	for i in $(seq 1 120); do
		r=$(xa 'on run argv
	try
		set ws to my ws_for(item 1 of argv)
		tell application "Xcode"
			if loaded of ws then return "ready"
		end tell
	end try
	return ""
end run' "$proj" 2>/dev/null)
		[ "$r" = "ready" ] && return 0
		sleep 1
	done
	die "Xcode didn't finish opening $proj after 2 minutes"
}

# DerivedData folder Xcode uses for this project (its info.plist names the project).
derived_for() {
	local want d got
	want=$(lower "$1")
	for d in "$HOME/Library/Developer/Xcode/DerivedData"/*/; do
		[ -f "$d/info.plist" ] || continue
		got=$(/usr/libexec/PlistBuddy -c 'Print WorkspacePath' "$d/info.plist" 2>/dev/null || true)
		if [ -n "$got" ] && [ "$(lower "$got")" = "$want" ]; then
			echo "${d%/}"
			return 0
		fi
	done
	return 1
}

# Newest built .app for a platform (iphoneos / iphonesimulator), or nothing.
product_app() {
	local dd
	dd=$(derived_for "$1") || return 0
	ls -td "$dd"/Build/Products/*-"$2"/*.app 2>/dev/null | head -1
}

# Where the app is installed on a phone right now (changes with every install).
device_container() {
	local target="$1" bid="$2" tmp url
	tmp=$(mktemp -t pawpress)
	xcrun devicectl device info apps --device "$target" --bundle-id "$bid" --json-output "$tmp" >/dev/null 2>&1 || true
	url=$(plutil -extract result.apps.0.url raw -o - "$tmp" 2>/dev/null || true)
	rm -f "$tmp"
	url="${url#file://}"
	echo "${url%/}"
}

# Is the phone locked right now? Prints true / false (empty if unknown).
phone_locked() {
	local tmp v
	tmp=$(mktemp -t pawpress)
	xcrun devicectl device info lockState --device "$1" --json-output "$tmp" >/dev/null 2>&1 || true
	v=$(plutil -extract result.passcodeRequired raw -o - "$tmp" 2>/dev/null || true)
	rm -f "$tmp"
	echo "$v"
}

bundle_id() {
	[ -n "$1" ] && /usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$1/Info.plist" 2>/dev/null || true
}

# PIDs of our app running on the target, one per line.
# On a phone, every Capacitor app is called "App", so we match the folder the
# app is installed in, not its name.
app_pids() {
	local plat="$1" target="$2" app="$3" exe bid dir
	[ -n "$app" ] || return 0
	exe=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$app/Info.plist" 2>/dev/null || true)
	bid=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist" 2>/dev/null || true)
	[ -n "$bid" ] || return 0
	if [ "$plat" = "iphonesimulator" ]; then
		xcrun simctl spawn booted launchctl list 2>/dev/null |
			awk -v b="UIKitApplication:$bid[" 'index($3, b) == 1 && $1 != "-" { print $1 }'
	else
		dir=$(device_container "$target" "$bid")
		[ -n "$dir" ] || return 0
		xcrun devicectl device info processes --device "$target" 2>/dev/null |
			awk -v d="$dir/$exe" '$2 == d { print $1 }'
	fi
}

new_pid() { # new_pid "<before>" "<now>" → a pid in now that wasn't in before
	local p
	for p in $2; do
		case " $(echo $1) " in *" $p "*) ;; *) echo "$p"; return 0 ;; esac
	done
	return 1
}

cmd_check() {
	local proj="$1"
	say "Mac:      macOS $(sw_vers -productVersion), logged in on screen: $(stat -f %Su /dev/console)"
	say "Xcode:    $(xcodebuild -version 2>/dev/null | head -1 || echo 'not found')"
	if [ -n "$proj" ]; then
		if [ -e "$proj" ]; then say "Project:  $proj"; else say "Project:  NOT FOUND: $proj"; fi
	fi
	local phones
	phones=$(xcrun devicectl list devices 2>/dev/null | awk 'NR > 2 && NF { print "          " $0 }')
	say "Devices Xcode can see:"
	if [ -n "$phones" ]; then say "$phones"; else say "          (none — plug in or pair your phone once in Xcode)"; fi
}

cmd_devices() {
	local proj="$1"
	open_project "$proj"
	xa 'on run argv
	set ws to my ws_for(item 1 of argv)
	set out to ""
	tell application "Xcode"
		repeat with d in run destinations of ws
			try
				set out to out & (platform of d) & tab & (name of d) & linefeed
			end try
		end repeat
	end tell
	return out
end run' "$proj" | awk -F '\t' 'NF == 2 && !seen[$0]++ {
		kind = ($1 == "iphonesimulator") ? "simulator" : "device"
		printf "  %-10s %s\n", kind, $2
	}' >&2
}

cmd_run() {
	local proj="$1" target="$2" plat="$3" scheme="$4" timeout="$5" before="$6"
	local app pids0 r status="" pid start elapsed seen_build=0 done_at="" where0="" where told=0

	if [ -n "$before" ]; then
		say "· running before-command: $before"
		/bin/zsh -i -c "$before" >&2 2>&1 </dev/null || die "before-command failed"
	fi

	open_project "$proj"

	app=$(product_app "$proj" "$plat")
	pids0=$(app_pids "$plat" "$target" "$app" | tr '\n' ' ')
	# Where it's installed on the phone now; a new folder later means the install went through.
	[ "$plat" = "iphoneos" ] && [ -n "$app" ] && where0=$(device_container "$target" "$(bundle_id "$app")")

	r=$(xa 'on run argv
	set ws to my ws_for(item 1 of argv)
	set wantName to item 2 of argv
	set wantPlat to item 3 of argv
	set wantScheme to item 4 of argv
	tell application "Xcode"
		if wantScheme is not "" then
			try
				set active scheme of ws to scheme wantScheme of ws
			on error
				return "no-scheme"
			end try
		end if
		set found to missing value
		repeat with d in run destinations of ws
			try
				if (name of d) is wantName and (wantPlat is "" or (platform of d) is wantPlat) then
					set found to contents of d
					exit repeat
				end if
			end try
		end repeat
		if found is missing value then return "no-destination"
		set active run destination of ws to found
		run ws
	end tell
	return "pressed"
end run' "$proj" "$target" "$plat" "$scheme") || die "Xcode didn't accept the run: $r"

	case "$r" in
		no-scheme) die "no scheme called \"$scheme\" in this project" ;;
		no-destination) die "Xcode has no run destination called \"$target\" — see: pawpress devices" ;;
		pressed) say "· pressed ▶ in Xcode → $target" ;;
		*) die "unexpected answer from Xcode: $r" ;;
	esac

	start=$(date +%s)
	while :; do
		elapsed=$(($(date +%s) - start))
		[ "$elapsed" -lt "$timeout" ] || die "gave up after ${timeout}s (Xcode status: ${status:-unknown})"
		sleep 2

		status=$(xa 'on run argv
	set ws to my ws_for(item 1 of argv)
	tell application "Xcode"
		try
			set r to last scheme action result of ws
			set s to (status of r) as text
		on error
			return "starting"
		end try
		if s is in {"failed", "error occurred", "cancelled"} then
			set msg to s
			try
				set em to error message of r
				if em is not missing value then set msg to msg & linefeed & em
			end try
			try
				repeat with e in build errors of r
					set msg to msg & linefeed & (message of e)
				end repeat
			end try
			return msg
		end if
		return s
	end tell
end run' "$proj" 2>/dev/null || echo "starting")

		case "$status" in
			failed* | "error occurred"* | cancelled*)
				say "✗ $status"
				exit 1
				;;
			running)
				[ "$seen_build" = 1 ] || { say "· building…"; seen_build=1; }
				;;
		esac

		# First build ever: the .app only appears now.
		[ -n "$app" ] || app=$(product_app "$proj" "$plat")

		if pid=$(new_pid "$pids0" "$(app_pids "$plat" "$target" "$app")"); then
			say "✓ installed and opened on $target ($(( $(date +%s) - start ))s, pid $pid)"
			return 0
		fi
		# On a locked phone, the install goes through but Xcode waits (still "running")
		# until it's unlocked to open the app. Say so instead of waiting silently.
		if [ "$plat" = "iphoneos" ] && [ "$told" = 0 ] && [ "$status" = "running" ] && [ -n "$app" ]; then
			where=$(device_container "$target" "$(bundle_id "$app")")
			if [ -n "$where" ] && [ "$where" != "$where0" ]; then
				told=1
				if [ "$(phone_locked "$target")" = "true" ]; then
					say "· installed. The phone is locked: unlock it and Xcode will open the app."
				else
					say "· installed, opening…"
				fi
			fi
		fi

		if [ "$status" = "succeeded" ]; then
			# Built and installed. Give it a moment to show up running.
			[ -n "${done_at:-}" ] || done_at=$(date +%s)
			if [ $(($(date +%s) - done_at)) -ge 10 ]; then
				say "✓ built and installed on $target ($(( done_at - start ))s), but it didn't open by itself."
				say "  Maybe the phone was locked, or it's asking to verify the developer"
				say "  (Settings → General → VPN & Device Management). Open the app by hand."
				return 0
			fi
		fi
	done
}

# When the phone build's signature expires: "<epoch> <ISO date>", or nothing if
# there's no phone build yet. Read from the profile Xcode embedded in the app.
cmd_expiry() {
	local app prov tmp d e
	app=$(product_app "$1" iphoneos)
	[ -n "$app" ] || return 0
	prov="$app/embedded.mobileprovision"
	[ -f "$prov" ] || return 0
	tmp=$(mktemp -t pawpress)
	security cms -D -i "$prov" >"$tmp" 2>/dev/null || true
	d=$(plutil -extract ExpirationDate raw -o - "$tmp" 2>/dev/null || true)
	rm -f "$tmp"
	[ -n "$d" ] || return 0
	e=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$d" +%s 2>/dev/null) || return 0
	echo "$e $d"
}

# Can Xcode reach the phone right now (paired, same network or plugged in)? yes / no
cmd_phone_ready() {
	if xcrun devicectl list devices 2>/dev/null |
		awk -v n="$1" 'index($0, n "  ") == 1' | grep -Eq '[[:space:]]available'; then
		echo yes
	else
		echo no
	fi
}

# --- popup: a glass card on the Mac's screen (mac/popup.swift, built here on first use)
POPUP_DIR="$HOME/Library/Application Support/pawpress"
POPUP_APP="$POPUP_DIR/Popup.app"

cmd_popup_sha() { cat "$POPUP_DIR/popup.sha" 2>/dev/null || true; }

# The server has just written the source to $POPUP_DIR/popup.swift.
cmd_popup_build() {
	local sha="$1"
	mkdir -p "$POPUP_APP/Contents/MacOS"
	cat >"$POPUP_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.pawpress.popup</string>
<key>CFBundleExecutable</key><string>Popup</string>
<key>CFBundleName</key><string>pawpress</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
	xcrun swiftc -O -parse-as-library "$POPUP_DIR/popup.swift" -o "$POPUP_APP/Contents/MacOS/Popup" >&2 ||
		die "couldn't build the popup (it needs macOS 26 and Xcode 26)"
	echo "$sha" >"$POPUP_DIR/popup.sha"
}

# $1: the card as base64 JSON. Prints the clicked button (nothing if none).
cmd_popup() {
	local tmp
	need_gui
	[ -x "$POPUP_APP/Contents/MacOS/Popup" ] || die "the popup isn't built yet"
	tmp=$(mktemp -d -t pawpress)
	printf '%s' "$1" | base64 -D >"$tmp/card.json"
	open -n -W "$POPUP_APP" --args "$tmp/card.json"
	cat "$tmp/result.txt" 2>/dev/null || true
	rm -rf "$tmp"
}

cmd_shot() {
	local wait="$1" tmp
	[ "$wait" -gt 0 ] 2>/dev/null && sleep "$wait"
	xcrun simctl list devices booted 2>/dev/null | grep -q Booted || die "no simulator is running — start one with: pawpress sim"
	tmp=$(mktemp -t pawpress)
	if ! xcrun simctl io booted screenshot --type=png "$tmp.png" >/dev/null 2>&1; then
		rm -f "$tmp" "$tmp.png"
		die "simulator screenshot failed"
	fi
	cat "$tmp.png"
	rm -f "$tmp" "$tmp.png"
}

cmd_stop() {
	local proj="$1" sim="$2"
	xa 'on run argv
	try
		set ws to my ws_for(item 1 of argv)
		tell application "Xcode" to stop ws
	end try
end run' "$proj" >/dev/null 2>&1 || true
	say "· stopped the app in Xcode"
	if [ "$sim" = "1" ]; then
		xcrun simctl shutdown all >/dev/null 2>&1 || true
		osascript -e 'tell application "Simulator" to quit' >/dev/null 2>&1 || true
		say "· shut down the simulator"
	fi
}

cmd="${1:-}"
shift || true
case "$cmd" in
	check) cmd_check "${1:-}" ;;
	devices) cmd_devices "$1" ;;
	run) cmd_run "$1" "$2" "$3" "${4:-}" "${5:-600}" "${6:-}" ;;
	shot) cmd_shot "${1:-0}" ;;
	expiry) cmd_expiry "$1" ;;
	popup-sha) cmd_popup_sha ;;
	popup-build) cmd_popup_build "$1" ;;
	popup) cmd_popup "$1" ;;
	phone-ready) cmd_phone_ready "$1" ;;
	stop) cmd_stop "${1:-}" "${2:-0}" ;;
	*) die "unknown command: $cmd" ;;
esac
