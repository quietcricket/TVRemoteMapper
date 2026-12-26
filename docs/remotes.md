# Remote reference

Hardware facts for people and coding agents configuring TVRemoteMapper. See the [example config](../config.example.json) for how the names are used. **Seen** means the code was logged from the real remote. **Expected** means it is the standard HID code but nobody has logged it yet. **Reported** means it comes from [MiVibe Remote](https://github.com/wyuzhi/MiVibe-Remote), which supports the same model. Correct this file when you confirm one.

## Known to work

- Third-party Chromecast remote, `18d1:9450`
- Xiaomi Bluetooth Remote 2 (RC001), `2717:32b8`

[ATVVoice](https://github.com/b0o/atvvoice#supported-devices) lists more remotes that work with the same protocol on Linux. They are likely to work here but nobody has tried them. Philips remotes need an extra handshake that TVRemoteMapper does not have yet.

## Third-party Chromecast remote, `18d1:9450`

| | |
| --- | --- |
| Bluetooth name | `Chromecast Remote` |
| HID manufacturer / model | `zhuhai_jieli` / `hid_mouse`, a third-party copy, not made by Google. The faults below may not apply to a genuine G9N9N, which nobody has tried here. |
| Voice | ATVV v1.0, 16 kHz ADPCM, hold-to-talk |
| CAPS_RESP | `0b 01 00 02 03 00 f7 01 00` |
| Audio frames | advertises 247 bytes, sends 128 |
| Pairing | hold Back + Home until the light pulses |

| Button | Config name | Status |
| --- | --- | --- |
| Mic | `mic` | seen, over the voice channel |
| OK | `consumer:0x41` | seen |
| Up / Down | `consumer:0x42` / `consumer:0x43` | seen |
| Left / Right | `consumer:0x44` / `consumer:0x45` | seen, and confirmed by switching tabs |
| Volume Up / Down | `consumer:0xe9` / `consumer:0xea` | seen |
| Back / Home | `consumer:0x224` / `consumer:0x223` | expected |
| Mute / Power | `consumer:0xe2` / `consumer:0x30` | expected |

**Faulty button reports.** The descriptor declares 4-byte consumer reports (ID 2: a 16-bit usage and a button byte). The remote sends 3 bytes, for example `02 43 00` for Down. macOS rejects every one, so IOHIDManager, `hidutil` and other remapping tools see nothing, and the buttons do nothing on a Mac by default. The app detects this and reads the reports with overlapping GET_REPORT requests.

- Some presses are missed: at least 7 of 29 in one session. The app logs `MISSED a button press`.
- The first few presses ever are lost while the fault is being detected. The result is remembered.
- Reading stops after 30 idle minutes to save the remote's battery, and the next press only wakes it. Pressing Mic also wakes it. The battery cost has not been measured.

**Not every G9N9N has this fault.** [Remote Buddy's guide](https://remote.zfdang.com/device.html) reports that hardware `0x0110` with firmware 26.2 sends normal reports, while `0x0110` with firmware 26.0, firmware 26.7, and the `zhuhai_jieli` `0x011B` version do not. Shops rarely say which one they sell.

**Voice timing.** The first audio frame comes about 0.35 s after AUDIO_START, and AUDIO_STOP about 1 s after the last frame. Taps shorter than about 1.3 s carry no audio but still trigger the `mic` action.

## Xiaomi Bluetooth Remote 2 (RC001), `2717:32b8`

| | |
| --- | --- |
| Bluetooth name | `小米蓝牙语音遥控器` |
| HID manufacturer / model | `MIOM` / `RC001` |
| Voice | ATVV v1.0, 16 kHz ADPCM, hold-to-talk |
| CAPS_RESP | `0b 01 00 02 03 00 78 00 00` |
| Audio frames | advertises 120 bytes, sends 120 |

| Button | Config name | Status |
| --- | --- | --- |
| Mic | `mic` | seen, over the voice channel |
| Mic, second signal | `key:0x3e` (F5) | seen; matched to Mic by behaviour, not by a dedicated test |
| Right / Left | `key:0x4f` / `key:0x50` | seen |
| Down / Up | `key:0x51` / `key:0x52` | seen |
| OK | `key:0x28` | seen |
| Home / Power | `key:0x4a` / `key:0x66` | seen |
| Back / Menu | `key:0xf1` / `key:0x65` | reported |
| Volume Up / Down | `key:0x80` / `key:0x81` | reported |

**Buying.** Check that the back says RC001, because an infrared-only version exists. The 2 Pro (RC003) adds NFC and USB-C charging. It is reported to work the same way and to use the same ID, `2717:32b8`, but nobody has tried it here. Both are sold officially only in China, for about ¥99, or around ¥60 for the 2 Pro on sale. Each hold of the mic button is reported to stop after about 60 seconds.

**Buttons are ordinary keyboard keys** and reach macOS correctly, so nothing is missed and no extra reading is needed. Unconfigured buttons keep their normal key.

**Mic also holds F5.** Without `"key:0x3e": "none"`, holding Mic repeats F5 in the active app.

The descriptor also has three 120-byte vendor reports (IDs 6 to 8, usage page `0xff00`). Their purpose is unknown, and voice does not need them.

## G10S Pro BT, not tried

Everything here is reported by [Remote Buddy](https://remote.zfdang.com/device.html), not tested with TVRemoteMapper.

- Pair it over Bluetooth, where it appears as `G10_REMOTE`, by holding OK + Back. Don't use the USB receiver it comes with.
- Tap the mic button to start and tap again to stop, instead of holding it.
- The G10, G10S and G10S Pro have no Bluetooth. Only the G10S Pro BT does.

## Adding a remote

1. Pair it in System Settings and run the app. It must offer the ATVV service, `AB5E0001-5A21-4F05-BC7D-AF01F617B664`. Siri Remotes do not work this way.
2. Take the model ID from the log line `<name>: model xxxx:xxxx`.
3. Press each button once, slowly and in a known order. Match the `button ...` lines to that order.
4. Hold Mic and speak. The `take ended` line gives frame sizes, duration and peak level.
5. If holding Mic also logs a `button`, set that button to `none`.
6. Add a section here, marking each code seen, reported or expected.
