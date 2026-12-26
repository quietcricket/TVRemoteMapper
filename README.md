# TVRemoteMapper

**Turn a cheap Bluetooth TV remote into a vibe key for your Mac.** Hold the mic button to dictate, and use the other buttons to drive your coding agent.

There is no settings screen and no audio driver. You tell your coding agent what each button should do, and it sets that up.

You need macOS 14.2 or later and a voice remote that uses Google's ATVV protocol, as many Android TV and Google TV remotes do. See [remotes known to work](docs/remotes.md).

## Start

1. Pair the remote in System Settings → Bluetooth.
2. Paste this into your coding agent, changing the buttons to suit you:

   > Clone https://github.com/quietcricket/TVRemoteMapper, read its README and set it up for my remote. Mic should hold Right Command, OK should press Enter, and Left and Right should switch tabs.

3. Allow the permissions macOS asks for, and choose **TVRemoteMapper** as the microphone in your dictation app.

To change a button later, just ask your agent.

## For agents

What the code won't tell you:

- **Setup:** building needs Apple's Command Line Tools (`xcode-select --install`), not Xcode. Run `./build.sh`, then `./run.sh`. Only the user can grant the permissions: System Audio Recording, Bluetooth, Input Monitoring and Accessibility. Restart with `./run.sh` afterwards.
- **Buttons:** set them in `~/.config/tvremotemapper/config.json`, starting from [the example](config.example.json). Changes apply on save, and mistakes appear in the log as `CONFIG ERROR`.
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
