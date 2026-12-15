---
name: pawpress
description: Build and run the user's iOS app on their Mac from this server — on their iPhone or on a simulator — and screenshot the simulator to check your work. Use when the user asks you to "press play / build / run / install it on my phone", or after you change iOS code and want to see the result.
---

# pawpress

You live on a server; the user's Mac (with Xcode) is reachable through an SSH tunnel.
`pawpress` asks the user's own Xcode to press ▶ — you don't need them at the Mac.

## Commands

```
pawpress check            reach the Mac? Xcode version? which phones are paired?
pawpress devices          names of every run destination (phones, simulators)
pawpress sim [name]       build → install → open on a simulator
pawpress shot FILE --wait 5
                          screenshot the simulator into FILE (then read the image)
pawpress stop --sim       stop the app and shut the simulator down
pawpress phone            build → install → open on the user's iPhone
pawpress renew            re-sign once the free 7-day signature has expired (meant for cron)
pawpress popup "text" [button ...]
                          a small card on the Mac's screen; prints the button clicked
                          (exit 3 if nobody did). Use it sparingly — to say it's on the
                          phone, or ask a quick question when the user is at the Mac.
```

Settings live in `~/.config/pawpress/config` (project path, phone name, simulator, optional
command to run on the Mac before building, e.g. pulling the code).

## A good loop

1. Change the code, and make sure the Mac has it (a `PAWPRESS_BEFORE` command, the user's sync
   script, or the scheme's own pre-action).
2. `pawpress sim`, then `pawpress shot /tmp/shot.png --wait 5` and look at the image.
   Fix what is obviously wrong before bothering the user.
3. `pawpress stop --sim` when you're done looking.
4. `pawpress phone`, then tell the user it's on their phone and what to try.

## Things to know

- Exit code 0 means it's built and installed. Read the last line: "installed and opened", or
  "installed, but it didn't open" (the phone is locked, or asking the user to verify the
  developer — tell them). On failure, the build errors are printed: fix them and run again.
- Only one pawpress drives Xcode at a time; if another one (e.g. cron renewing) is running, wait
  and try again.
- Don't replace this with `xcodebuild` over SSH: code signing needs the keychain, which an SSH
  session can't unlock (`errSecInternalComponent`). Driving the Xcode app avoids that.
- The Mac must be awake, with the user logged in (a locked screen is fine). If it can't be
  reached, ask the user to wake it.
- The phone must be paired with Xcode and on the same Wi-Fi as the Mac (or plugged in).
- You can only *see* the simulator (screenshots). You can't tap anything, and you can't see the
  phone: ask the user what they see there.
- A simulator runs the real app against real servers. Shut it down when finished.
- With a free Apple ID, apps expire 7 days after signing. If it stops opening, run
  `pawpress phone` again. A first install may need the user to trust the developer in
  Settings → General → VPN & Device Management.
- You are acting on someone's own computer: do what they asked, and tell them what you did.
