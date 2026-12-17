# pawpress

> This little tool exists because a kitten said: "pressing build over and over is so tiring."
>
> She makes an iPhone app on her Mac. Claude lives on a server and edits the code for her.
> Every time something changed, she had to walk over and press ▶ in Xcode herself.
> Now Claude follows a small tunnel to her Mac and presses it for her.
>
> All she has to do is pick up her phone and look.

[中文](README.zh.md)

Press ▶ in Xcode on your Mac, from your server: build, install on an iPhone or simulator, open it,
and find out whether it worked. It can also screenshot the simulator, so an AI agent can check its
own work before calling you over.

```
$ pawpress phone
· pressed ▶ in Xcode → My iPhone
· building…
✓ installed and opened on My iPhone (38s, pid 4127)
```

## Why

If your code is edited on a server, say by Claude Code or Codex living there, someone still has to
press ▶ on the Mac before the change shows up on the phone. When changes come often, clicking every
time gets old.

With pawpress:

- the agent finishes a change, installs it on your phone and opens it; you just pick up the phone.
  Even sitting at the computer, you stop clicking
- it can try a simulator first, check a screenshot, and fix the obvious before calling you
- if you can talk to the agent from your phone too (Claude Code's Remote Control, an SSH app, a chat
  bot), you don't need to be at the Mac at all: say it from bed, and the change lands on your phone.
  The Mac just has to be awake, on the same Wi-Fi as the phone

### When you need it

- **You changed native code** (the SwiftUI or UIKit parts): it has to be reinstalled, so yes
- **A web-based app with the web files bundled inside** (Capacitor's default): even a web change needs a reinstall, so yes
- **A web-based app that loads its pages from your server**: web changes show up when you reopen the app, so no; only native changes need it

## Why not just `xcodebuild`

Run `xcodebuild` over SSH and the build works, but signing doesn't: it needs the certificate in
your keychain, SSH can't unlock the keychain, and you get `errSecInternalComponent`. The usual fix
is putting your Mac password in a script.

pawpress never touches the keychain. It uses AppleScript, built into macOS, to ask the Xcode you
already have open to press ▶. Xcode signs with your account, as always.

## Requirements

- A Mac with Xcode, signed in to your Apple ID, where you've pressed ▶ by hand once. A free Apple ID works.
- A server your Mac can SSH into without a password.
- An iPhone paired with Xcode, on the same Wi-Fi as the Mac. Or just simulators.

## Install

**On the server:**

```sh
git clone https://github.com/1ceve/pawpress ~/pawpress
mkdir -p ~/.local/bin
ln -s ~/pawpress/bin/pawpress ~/.local/bin/pawpress
pawpress init
```

`init` makes a key for reaching the Mac, writes `~/.config/pawpress/config`, and prints a line to
run on the Mac.

**On the Mac:** turn on System Settings → General → Sharing → Remote Login, then run the line
`init` printed:

```sh
curl -fsSL https://raw.githubusercontent.com/1ceve/pawpress/main/mac/setup.sh | bash -s -- \
  --server me@203.0.113.7 \
  --allow "ssh-ed25519 AAAA... pawpress"
```

It sets up a reverse SSH tunnel from the Mac to your server, kept alive by launchd: it starts at
login and reconnects when it drops. Add `--dry-run` to see what it would do without changing
anything.

**Back on the server:** fill in `PAWPRESS_USER` and `PAWPRESS_PROJECT` in the config, then:

```sh
pawpress check     # can we reach the Mac?
pawpress devices   # copy your phone's name into PAWPRESS_PHONE
pawpress phone
```

## Getting the code onto the Mac

The code is edited on the server, but Xcode builds the copy on the Mac, so the new code has to get
there before ▶. The laziest way is to put it in the Xcode scheme, so it syncs whether pawpress
presses ▶ or you do:

1. In Xcode: Product → Scheme → Edit Scheme…
2. Expand Build on the left → Pre-actions → ＋ at the bottom → New Run Script Action
3. Paste one line, for example:

```sh
/bin/zsh -i -c 'cd ~/Code/MyApp && git pull' > /tmp/pawpress-sync.log 2>&1
```

Put whatever you use to move code inside the quotes: `git pull`, an `rsync` from the server, or your
own script. `zsh -i` reads your `~/.zshrc`, so your aliases work too.

If the sync fails (no network, say), the build still runs, with the last code. If something looks
stale, check `/tmp/pawpress-sync.log`.

If you'd rather not touch Xcode, set `PAWPRESS_BEFORE` in the config instead. Same effect, but it
only runs when pawpress presses ▶.

## Commands

| | |
|---|---|
| `pawpress phone` | install on your iPhone and open it |
| `pawpress sim [name]` | install on a simulator and open it |
| `pawpress run "<name>"` | install on any run destination |
| `pawpress shot [file] [--wait N]` | screenshot the simulator |
| `pawpress stop [--sim]` | stop the app; `--sim` also shuts the simulator down |
| `pawpress devices` | phones and simulators you can install on |
| `pawpress check` | test the connection |
| `pawpress renew` | if the signature expired, press ▶ again to renew it (see below) |
| `pawpress popup "text" [button…]` | show a little card on the Mac (see below) |


## Automatic renewal

Apps signed with a free Apple ID last 7 days, and Xcode only signs a new one after the old one has
expired. `pawpress renew` does just that: nothing while it's valid; once it has expired and the
phone is around, it presses ▶ once. Let cron run it every 15 minutes:

```sh
*/15 * * * * $HOME/.local/bin/pawpress renew >> $HOME/pawpress-renew.log 2>&1
```

The expiry is remembered on the server, so until it passes the Mac isn't touched at all. After
that, if the Mac is asleep or the phone is away, the round is skipped and the next one tries again. To
hear when it's done, set `PAWPRESS_NOTIFY` in the config, e.g. to send yourself a push.
Renewal installs whatever code is on the Mac at that moment.

The first real renewal (December 2026): the signature expired at 16:29, cron pressed ▶ at 16:30,
and 18 seconds later the phone was signed for another 7 days.

After that first renewal the app wouldn't open until we trusted the developer once more on the
phone: Settings → General → VPN & Device Management → your Apple ID → Trust. Until then Xcode said
"the Developer App Certificate is not trusted". The certificate itself hadn't changed (it lasts a
year); only the 7-day profile was new. Whether every renewal asks for this, we don't know yet: so
far it's one renewal, on iOS 26.

To renew before it expires (say, before a few days away from the Mac): on the Mac, move the profile
out of `~/Library/Developer/Xcode/UserData/Provisioning Profiles/`, then run `pawpress phone`. Xcode
asks Apple for a new one and the 7 days start over. We've tried this once (December 2026, Xcode 26):
the app hadn't expired yet, and it didn't ask to trust the developer. The phone had a proxy on and
asked to verify; with the proxy off, the app opened. `pawpress renew --force` won't do this: it
still waits for the expiry.

## Bonus: a little popup

`pawpress popup` lets the agent on the server ask you something on your Mac: a small Liquid Glass
card with a line of text and a few buttons. The button you click goes back to the agent, so it can
carry on without you typing in the terminal:

```sh
$ pawpress popup "It's on your phone. Take a look?" "Looked" "Later"
Looked
```

The first time, it's built on the Mac in a few seconds. If nobody clicks (5 minutes by default,
`--timeout` to change) or you press Esc, the agent gets nothing back (exit code 3). `--title` changes the
small line on top. Needs macOS 26.

## For Claude Code

Put [`skill/`](skill/SKILL.md) in `~/.claude/skills/pawpress/` on the server. Claude will install,
look at the simulator, fix what's off, and then call you.

## Security

- The tunnel only opens a port on the server's `127.0.0.1`. Nothing new faces the internet.
- The server's key is added to the Mac with `from="127.0.0.1,::1"`, so it only works through the tunnel.
- But anyone who can use that account on the server can log in to your Mac as you.
  **Your Mac is as safe as your server.** Allow only key logins there.
- It can't do anything that needs your password, read your keychain, see your screen, or click in apps.

## Limits

- The Mac must be awake with you logged in. A locked screen is fine (tested: phone install,
  simulator install and screenshots all work while locked). The tunnel drops while the Mac sleeps
  and reconnects when it wakes.
- Simulators can be screenshotted, not tapped. The phone can't be seen.
- Tested on macOS 26 with Xcode 26.

## Things we tripped over

pawpress already works around all of these. Useful if you're building something similar.

- **`xcodebuild` over SSH can't sign**: the keychain stays locked, `errSecInternalComponent`. Hence asking Xcode to press ▶.
- **Waking Xcode alone leaves it on the welcome window**: `open` the project and wait for `loaded`.
- **Xcode's status can't be trusted**: it's `running` both while building and while the app is open, and sometimes jumps straight to `succeeded`. Waiting on it once cost us nine minutes. pawpress watches for a new app process on the device instead.
- **A freshly opened project has no "last result" yet**: asking for one throws, so wrap it in `try`.
- **Reading the run destination's name right after setting it throws** (-1700), though ▶ still works. So don't read it back.
- **Every Capacitor app's process is called `App`**: with several on one phone, matching by name picks the wrong one. pawpress asks `devicectl` where this bundle id is installed and matches that folder.
- **Installed isn't opened**: when iOS wants you to verify the developer again, the app installs but can't open, and Xcode still says `succeeded`. pawpress says "installed, but it didn't open".
- **Reinstalling the very same build with a proxy / VPN on the phone gets stuck on verifying the developer**: we compared. Same build, proxy off: opens. Same build, proxy on: asks you to verify again. A fresh build, proxy on: opens. So normal edit-and-install never hits it; installing the same build over and over does. We don't know why. If it happens, turn the proxy off and verify, or route `ppq.apple.com` (where iOS checks developers) direct.
- **A locked phone still installs, but won't open**: Xcode stays `running` until you unlock it, then opens the app. pawpress notices the app's new install folder and tells you right away.
- **Under `curl | bash`, an `ssh` inside the script eats the rest of the script as input**: give it `</dev/null`.
- **`target` and `last` are reserved words in AppleScript**: don't use them as variable names.
- **Xcode may report a path in different case than you wrote it**: macOS is case-insensitive by default, so compare paths ignoring case.

## Uninstall

Mac: `bash setup.sh --uninstall`, then delete the `pawpress` line in `~/.ssh/authorized_keys`.
Server: delete the folder, the link, and `~/.config/pawpress`.

## License

MIT
