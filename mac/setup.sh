#!/bin/bash
# pawpress — Mac side. Run once, in Terminal on the Mac.
#
# It keeps a reverse SSH tunnel open from this Mac to your server, so that the
# server can reach this Mac's SSH at 127.0.0.1:<port> (on the server only).
# The tunnel starts at login and reconnects by itself when it drops.
#
#   bash setup.sh --server me@203.0.113.7 --allow "ssh-ed25519 AAAA... pawpress"
#   bash setup.sh --uninstall
#
# Options:
#   --server  how this Mac logs in to your server (user@host, or a Host from ~/.ssh/config)
#   --allow   the server's public key (from `pawpress init`). It is added to
#             ~/.ssh/authorized_keys and only accepted when it comes through the tunnel.
#   --port    port on the server for the tunnel (default 60022)
#   --identity  a key file for logging in to the server, if ssh doesn't find one by itself
#   --dry-run show what would happen, change nothing
#   --uninstall stop the tunnel and remove it
#
# Written for the bash 3.2 that ships with macOS.

set -eu

LABEL=com.pawpress.tunnel
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/pawpress-tunnel.log"
SERVER=""
PORT=60022
ALLOW=""
IDENTITY=""
DRY=0
MODE=install

die() { echo "pawpress: $*" >&2; exit 1; }
step() { echo "· $*"; }
run() { if [ "$DRY" = 1 ]; then echo "  (dry run) $*"; else "$@"; fi; }

while [ $# -gt 0 ]; do
	case "$1" in
		--server) SERVER="${2:-}"; shift 2 ;;
		--port) PORT="${2:-}"; shift 2 ;;
		--allow) ALLOW="${2:-}"; shift 2 ;;
		--identity) IDENTITY="${2:-}"; shift 2 ;;
		--dry-run) DRY=1; shift ;;
		--uninstall) MODE=uninstall; shift ;;
		-h | --help)
			echo 'usage: bash setup.sh --server user@host [--allow "ssh-ed25519 AAAA..."] [--port 60022] [--identity ~/.ssh/key] [--dry-run]'
			echo '       bash setup.sh --uninstall'
			exit 0
			;;
		*) die "unknown option: $1 (see --help)" ;;
	esac
done

[ "$(uname)" = "Darwin" ] || die "run this on the Mac, not on the server"
DOMAIN="gui/$(id -u)"

if [ "$MODE" = uninstall ]; then
	run launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
	run rm -f "$PLIST"
	step "tunnel stopped and removed"
	if grep -q 'pawpress' "$HOME/.ssh/authorized_keys" 2>/dev/null; then
		step "the server's key is still allowed in ~/.ssh/authorized_keys (the line ending in \"pawpress\"); delete that line to lock it out too"
	fi
	exit 0
fi

[ -n "$SERVER" ] || die "missing --server (how this Mac logs in to your server, e.g. me@203.0.113.7)"
case "$PORT" in '' | *[!0-9]*) die "--port must be a number" ;; esac
case "$SERVER$IDENTITY" in *[\<\>\&\"]*) die "--server / --identity can't contain < > & \"" ;; esac

# 1. Remote Login, so the server has something to talk to at the end of the tunnel.
if nc -z -G 3 127.0.0.1 22 </dev/null >/dev/null 2>&1; then
	step "Remote Login is on"
else
	open "x-apple.systempreferences:com.apple.Sharing-Settings.extension" 2>/dev/null || true
	die "turn on Remote Login first: System Settings → General → Sharing → Remote Login. Then run this again."
fi

# 2. Let the server's key in — but only through the tunnel (from=127.0.0.1).
if [ -n "$ALLOW" ]; then
	set -- $ALLOW
	[ $# -ge 2 ] || die "--allow should be a whole public key line, like \"ssh-ed25519 AAAA... pawpress\""
	keybody="$2"
	run mkdir -p "$HOME/.ssh"
	run chmod 700 "$HOME/.ssh"
	if grep -qF "$keybody" "$HOME/.ssh/authorized_keys" 2>/dev/null; then
		step "the server's key is already allowed"
	else
		line="from=\"127.0.0.1,::1\" $ALLOW"
		case "$ALLOW" in *pawpress*) ;; *) line="$line pawpress" ;; esac
		if [ "$DRY" = 1 ]; then
			echo "  (dry run) add to ~/.ssh/authorized_keys: $line"
		else
			echo "$line" >>"$HOME/.ssh/authorized_keys"
			chmod 600 "$HOME/.ssh/authorized_keys"
		fi
		step "allowed the server's key (only through the tunnel)"
	fi
else
	step "no --allow given: assuming the server can already log in here"
fi

# 3. This Mac must reach the server without a password, or the tunnel can't start on its own.
id_args=""
[ -n "$IDENTITY" ] && id_args="-i $IDENTITY"
# shellcheck disable=SC2086
# </dev/null: when this script itself arrives on stdin (curl | bash), ssh would eat the rest of it.
if ssh -o BatchMode=yes -o ConnectTimeout=15 $id_args "$SERVER" true </dev/null 2>/dev/null; then
	step "this Mac can log in to $SERVER"
else
	die "this Mac can't log in to $SERVER without a password yet.
  Make a key here (ssh-keygen -t ed25519), add the .pub to ~/.ssh/authorized_keys on the server,
  check that \`ssh $SERVER\` works without asking, then run this again."
fi

# 4. A launchd job that keeps the tunnel up.
id_xml=""
[ -n "$IDENTITY" ] && id_xml="<string>-i</string><string>$IDENTITY</string>"
plist="<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<!-- pawpress: reverse SSH tunnel to $SERVER, so it can reach this Mac at 127.0.0.1:$PORT.
     Remove with: bash setup.sh --uninstall -->
<plist version=\"1.0\"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array>
    <string>/usr/bin/ssh</string>
    <string>-N</string>
    <string>-o</string><string>BatchMode=yes</string>
    <string>-o</string><string>ExitOnForwardFailure=yes</string>
    <string>-o</string><string>ServerAliveInterval=30</string>
    <string>-o</string><string>ServerAliveCountMax=3</string>
    $id_xml
    <string>-R</string><string>127.0.0.1:$PORT:127.0.0.1:22</string>
    <string>$SERVER</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>20</integer>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>"

if [ "$DRY" = 1 ]; then
	echo "  (dry run) write $PLIST:"
	echo "$plist" | sed 's/^/    /'
	echo "  (dry run) launchctl bootstrap $DOMAIN $PLIST"
	exit 0
fi

mkdir -p "$(dirname "$PLIST")" "$(dirname "$LOG")"
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
echo "$plist" >"$PLIST"
plutil -lint "$PLIST" >/dev/null || die "the tunnel's settings file came out broken: $PLIST"
launchctl bootstrap "$DOMAIN" "$PLIST"
step "tunnel started (it will also start at every login)"

sleep 5
if launchctl print "$DOMAIN/$LABEL" 2>/dev/null | grep -q 'state = running'; then
	step "tunnel is up: the server can reach this Mac at 127.0.0.1:$PORT"
else
	echo "pawpress: the tunnel isn't staying up. Last lines of $LOG:" >&2
	tail -5 "$LOG" >&2 2>/dev/null || true
	echo "(\"remote port forwarding failed\" usually means another tunnel already uses port $PORT — pick another with --port, and set PAWPRESS_PORT the same on the server)" >&2
	exit 1
fi

cat <<EOF

Done. On the server, run: pawpress check

Tips:
  • The tunnel drops while the Mac sleeps and comes back when it wakes. To keep it up with the
    lid open and the screen off: System Settings → Battery → Options → "Prevent automatic sleeping
    on power adapter when the display is off".
  • In Xcode, sign in with your Apple ID (Settings → Accounts) and press ▶ by hand once, so
    signing is set up. The first install on a phone also needs: Settings → General →
    VPN & Device Management → trust your developer profile.
EOF
