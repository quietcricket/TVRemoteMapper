# TVRemoteMapper

**Turn a cheap Bluetooth TV remote into a vibe key for your Mac.** Hold the mic button to dictate, and use the other buttons to drive your coding agent.

There is no settings screen and no audio driver. You tell your coding agent what each button should do, and it sets that up.

**Dictation may get more accurate, too.** I noticed fewer mistakes with the remote than with my usual microphone. I haven't measured it, but it makes sense: the mic is close to your mouth, and its modest 16 kHz audio is what speech models like Whisper work with anyway.

You need macOS 14.2 or later and a Bluetooth TV remote **with a microphone**.

## Which remote to buy

**The remote must have a microphone.** Look for a mic button and "Bluetooth voice" in the description. Many remotes that look the same are infrared only and won't work.

**Already have a voice remote? Try it first.** Many Android TV and Google TV remotes work, as long as they use Google's ATVV voice protocol. Your agent can check. Apple's Siri Remote doesn't work.

**Buying one? I strongly recommend the Xiaomi, if you can get it.** It's well priced and well made, and it looks much better than the others. The catch is that **it's only sold officially in China**. Elsewhere you'd need an importer or a shop that ships from China, so check the total cost first.

| Remote | Rough price | Where | Verdict |
| --- | --- | --- | --- |
| **Xiaomi Bluetooth Remote 2** (RC001) or **2 Pro** (RC003) | about ¥99 (US$14) | China | **Strongly recommended.** I use the RC001. The 2 Pro adds NFC and USB-C charging, and is reported to work the same way. |
| G10S Pro BT | US$9–20 | eBay, AliExpress, Walmart | Easiest to find outside China. Reported to work by another project, but I haven't tried it. The name must include both "Pro" and "BT". |
| Third-party Chromecast remote (sold as G9N9N) | US$6–17, or ¥15 in China | eBay, Walmart | A gamble. Mine misses some presses, though other versions are reported to work properly. |

See [photos of all three](https://remote.zfdang.com/device.html) in Remote Buddy's guide (in Chinese). Prices were checked in December 2026. [More about each remote](docs/remotes.md).

## Start

1. Pair the remote in System Settings → Bluetooth.
2. Paste this into your coding agent, changing the buttons to suit you:

   > Clone https://github.com/quietcricket/TVRemoteMapper, read its README and set it up for my remote. Mic should start my dictation app, OK should press Enter, and Left and Right should switch tabs.

3. Allow the permissions macOS asks for, and choose **TVRemoteMapper** as the microphone in your dictation app.

**The default buttons are for coding agents in a terminal**, such as Claude Code or Codex running in [Herdr](https://herdr.dev): Left and Right switch tabs, Up and Down scroll, Home jumps to the bottom, Back deletes and Power clears the input line. If you use the Codex or Claude Code desktop app, tell your agent, and it will map the buttons to suit that app.

To change a button later, just ask your agent.

## Privacy

The app only listens to your remote's buttons, never your keyboard. It doesn't save your speech, and it contains no code that sends anything over the internet. Your dictation app has its own privacy policy.

## Start at login, stop or remove

- **Start at login:** run `./login.sh on`, or `./login.sh off` to undo it. Otherwise, run `./run.sh` after each restart.
- **Stop:** `pkill -x TVRemoteMapper`
- **Remove:** turn off start at login, stop the app, then delete this folder and `~/.config/tvremotemapper`.

## For agents

What the code won't tell you:

- **Setup:** building needs Apple's Command Line Tools (`xcode-select --install`), not Xcode. Run `./build.sh`, then `./run.sh`. Only the user can grant the permissions: System Audio Recording, Bluetooth, Input Monitoring and Accessibility. Restart with `./run.sh` afterwards. Once it works, offer to start it at login.
- **Buttons:** set them in `~/.config/tvremotemapper/config.json`, starting from [the example](config.example.json). Changes apply on save, and mistakes appear in the log as `CONFIG ERROR`.
- **Which app:** ask where the user runs their coding agent before copying the example, which is for Herdr and terminal apps. For a desktop app, look up its own shortcuts and confirm the mapping with the user. In Herdr, `["~/.local/bin/herdr-app", "do", "tab.next"]` and `tab.prev` switch tabs more reliably than the example's `ctrl+tab`.
- **Mic button:** it must hold the push-to-talk shortcut of *this user's* dictation app, so the example leaves `mic` out. Never guess it.
  1. Find the app and its shortcut in its settings. For example, Superwhisper's is `KeyboardShortcuts_pushToTalk` in `defaults read com.superduper.superwhisper`, where key code 54 is Right Command.
  2. Tell the user what you found and ask them to confirm it. If you found nothing, ask which app and shortcut they use.
  3. Set `mic` for their remote, such as `"mic": "right_command"`. It is held while they speak, so the app needs a push-to-talk shortcut, not one that toggles recording.
- **Check [docs/remotes.md](docs/remotes.md) first** for button codes and faults. For a new remote, follow its steps and add what you learn.
- **Finding buttons:** ask the user to press them in a stated order, then read `build/app.log`.
- **Permissions:** ad-hoc builds lose them on every rebuild. Set `SIGN_ID` to an identity from `security find-identity -v -p codesigning`.
- **Restarting:** use `./run.sh`. Launching the binary from a terminal gives the permission prompts to the terminal, and `kill -9` leaves the remote's original keys silenced.
- **Silent microphone:** until the user answers the audio recording prompt, apps that open the microphone hang for about a minute and then fail.
- **Bluetooth error 14:** the pairing is stale. The user must forget the remote and pair it again.
- **Holding a button** repeats its action, except `mic`, which holds its key instead. Remotes with faulty button reports never repeat, because their releases can get lost.
- **Scrolling:** `scroll_up` and `scroll_down` act on whatever is under the mouse pointer, like a real wheel.
- **Actions:** prefer an app's own command-line control to simulated shortcuts, which busy apps can drop.
- **Not tested:** recovery after the Mac sleeps, and battery cost on remotes with faulty button reports.

## Credits

Based on the protocol work in [ATVVoice](https://github.com/b0o/atvvoice) by Maddison Cohodas and contributors. Use that project on Linux.

MIT licensed.
