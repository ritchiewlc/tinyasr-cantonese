# TinyASR Cantonese

A lightweight (~85 MB), 100% offline macOS menu-bar dictation app built for **mixed Hong Kong Cantonese and English** (`廣東話 + English`), powered by Telegram's [TinyASR](https://github.com/dkaraush/tinyasr) open-weight models.

No cloud APIs, no subscriptions, no Electron bloat, and no 2 GB downloads. Runs fast on Apple Silicon (tested on M1 8 GB RAM, macOS 27.2.1).

## Quick Install

Requires **Apple Silicon Mac**, **macOS 13+**, and **Xcode Command Line Tools** (`xcode-select --install`).

One line in Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/ritchiewlc/tinyasr-cantonese/main/install.sh | bash
```

Or add `--login` to launch automatically on startup:

```bash
curl -fsSL https://raw.githubusercontent.com/ritchiewlc/tinyasr-cantonese/main/install.sh | bash -s -- --login
```

Or clone and run locally:

```bash
git clone https://github.com/ritchiewlc/tinyasr-cantonese.git
cd tinyasr-cantonese
./install.sh
```

The installer downloads the upstream `tasr-bin` engine (`silero_vad.onnx` + `en-ru-uk.tzf`) from [tinyasr-desktop](https://github.com/rmay1er/tinyasr-desktop) and Telegram's hybrid Cantonese pack (`yue.tzf.gz`, 38 MiB) from [TelegramMessenger/TinyASR](https://huggingface.co/TelegramMessenger/TinyASR), compiles `src/main.swift` natively with `swiftc`, creates a local code-signing certificate in your login keychain (so macOS permissions stick across rebuilds), and installs `/Applications/TinyASR Cantonese.app`.

## First-Time Permissions

1. Allow **Microphone** when macOS prompts.
2. Open **System Settings > Privacy & Security > Accessibility** (labelled **Device Control and Data Access** on macOS 27+).
3. Add `/Applications/TinyASR Cantonese.app` and toggle it **ON**.

Click the waveform icon in your menu bar to confirm `Mic: OK | Paste: OK | AX: OK`.

## How to Use

- **Default shortcut**: press **`Left Command + Left Option`** (`Left ⌘+⌥`) once to start recording, press it again to stop and auto-paste into the focused text box.
- **Cancel**: press `Esc` mid-recording.
- **Unlimited length**: streams audio in chunks until you stop it (no recording timer).
- **Minimal pill HUD**: compact floating bar with live captions while you speak (`Tail Only`).
- **Auto paragraph breaks**: inserts blank lines on natural pauses (>= 1.2s after sentence punctuation) or long continuous runs.
- **Auto-backup clipboard + history**: keeps every transcript in your clipboard and saves the last 100 entries locally in `~/Library/Application Support/TinyASR-Cantonese/history.json` (click any recent entry in the menu bar to re-copy).
- **Optional English-only shortcut**: `en-ru-uk.tzf` (36 MB) is bundled inside the app; assign an **English-Only Shortcut** from the menu bar if you want higher accuracy for pure English sentences.

## Speed Tip

By default, **Live Captions** is ON so you can see words appear while you talk (~1.0s stop-to-paste because `tasr-bin` runs live + final decoding). Turn off **Live Captions** in the menu bar for near-instant **~200 ms** stop-to-paste.

## Honest Limitations

- **`yue.tzf` (42 MB INT4)** handles colloquial HK Cantonese and common English words well (`AI`, `project`, `presentation`, `lunch`, `work`), though niche proper nouns and long fast English clauses can still slip. Use the optional English-only shortcut (`en-ru-uk.tzf`) for pure English paragraphs.
- **Code signing**: this app is signed locally on your own Mac (not Apple-notarized), so `install.sh` creates a local `TinyASR Cantonese Local` certificate with Hardened Runtime and an embedded Designated Requirement. On macOS 27+, ad-hoc signing fails Accessibility/Device Control checks, which is why the local cert is included.
- **No model binaries in Git**: models are fetched directly from Hugging Face and GitHub Releases during installation.

## Troubleshooting

Check the local log if dictation or auto-paste does not behave as expected:

```bash
tail -n 30 "$HOME/Library/Application Support/TinyASR-Cantonese/debug.log"
```

## Uninstall

```bash
curl -fsSL https://raw.githubusercontent.com/ritchiewlc/tinyasr-cantonese/main/uninstall.sh | bash
```

(Or run `./uninstall.sh` from a cloned copy.)

## Credits & License

- App wrapper (`src/main.swift`, `install.sh`, `uninstall.sh`): **GPL-3.0**.
- Speech engine & library: [dkaraush/tinyasr](https://github.com/dkaraush/tinyasr) (GPL-3.0).
- Prebuilt `tasr-bin` binary & app icon: [rmay1er/tinyasr-desktop](https://github.com/rmay1er/tinyasr-desktop) (GPL-3.0).
- Speech models (`yue.tzf`, `en-ru-uk.tzf`): [TelegramMessenger/TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) (Apache-2.0).
- Voice activity detection: [Silero VAD](https://github.com/snakers4/silero-vad) (MIT).

See [LICENSE](LICENSE) and [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES).
