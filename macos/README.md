# Diktovka for macOS

Diktovka is a menu bar app for local dictation. Hold the shortcut while you speak
and release it to insert text into the focused app. Under **Tugma**, choose F8
(the default), Control + Option + Space, Option + Space, or record your own
keyboard shortcut. Diktovka remembers the selected shortcut. The menu remembers your choice
of Uzbek Latin, revised Uzbek Latin, Uzbek Cyrillic, Russian, or English.
Choose **O‘zbekcha (yangi lotin)** for the revised spellings (ç, ş, ö, ğ).
**O‘zbekcha (lotin)** uses the 1995 spellings (ch, sh, o‘, g‘).

Enable the microphone when macOS prompts you. Diktovka then opens Accessibility
settings if needed. Enable Diktovka there, or add the installed copy from
Applications if it is missing. To reopen the relevant permission step, choose
**Ruxsatlarni sozlash** from the menu or press and release the shortcut. On a Mac keyboard that uses
F8 for Play/Pause, enable standard function keys in System Settings → Keyboard →
Keyboard Shortcuts → Function Keys, or hold **Fn + F8**. Diktovka sends the standard **Command + V** shortcut if the original app and
window are still focused. The most recent transcription is available under
**Oxirgi matnni nusxalash** in the menu. Recording is limited to five minutes per press.

## Build from source

Use macOS 13 or newer, Xcode Command Line Tools, and a Rust toolchain that
supports Edition 2024. The build produces a native app for the current Mac's
architecture and applies an ad-hoc signature.

Use the `.gz` files in the supplied `Diktovka.app/Contents/Resources` or download
them from upstream revision `fcb04d3b46fde69a6f73461a75567f94d613f0f9`.
The build script verifies all three files against their Git blob IDs.

- [uz.tzf.gz](https://raw.githubusercontent.com/dkaraush/tinyasr/fcb04d3b46fde69a6f73461a75567f94d613f0f9/models/uz.tzf.gz)
- [en-ru-uk.tzf.gz](https://raw.githubusercontent.com/dkaraush/tinyasr/fcb04d3b46fde69a6f73461a75567f94d613f0f9/models/en-ru-uk.tzf.gz)
- [silero_vad.onnx.gz](https://raw.githubusercontent.com/dkaraush/tinyasr/fcb04d3b46fde69a6f73461a75567f94d613f0f9/models/silero_vad.onnx.gz)

```sh
macos/build.sh /path/to/model-directory /path/to/output-directory
/path/to/output-directory/Diktovka.app/Contents/MacOS/Diktovka --check-models
/path/to/output-directory/Diktovka.app/Contents/MacOS/Diktovka --transcribe uz-Latn /path/to/16khz-mono.wav
```

Diktovka and the bundled TinyASR source and model files are provided under
GPL-3.0-or-later. TinyASR uses Silero VAD (MIT) and models trained primarily on
YODAS v3 (CC BY 3.0). See the upstream README and LICENSE for attribution.

## macOS installer

The package installs Diktovka into Applications on Apple silicon or Intel Macs
running macOS 13 or newer. Quit an older copy of Diktovka before installing.
Open Diktovka from Applications, then grant microphone and Accessibility access
to the installed copy when macOS asks.

To build the package, make the `aarch64-apple-darwin` and
`x86_64-apple-darwin` Rust targets available, then run:

```sh
macos/package.sh /path/to/model-directory /path/to/Diktovka-macOS.pkg
```

For distribution, set `DIKTOVKA_APP_SIGN_IDENTITY` to a Developer ID Application
identity and `DIKTOVKA_INSTALLER_SIGN_IDENTITY` to a Developer ID Installer
identity while building. Set `DIKTOVKA_NOTARY_PROFILE` to the saved Notary
Service Keychain profile to notarize and staple the installer. Pass a third
path to attach the app’s own ticket from that submission and export it as a ZIP:

```sh
macos/package.sh /path/to/models /path/to/Diktovka-macOS.pkg /path/to/Diktovka-app.zip
```

## Offline Uzbek read-aloud

Choose **O‘zbekcha ovoz chiqarib o‘qish…** from the menu bar, then paste text
in Uzbek Latin or Cyrillic and choose **O‘qish**. If you dictated text earlier,
the editor starts with the last transcription. Choose **O‘qishni to‘xtatish**
to stop playback. Read-aloud does not request microphone or Accessibility permissions.

TTS-enabled builds require macOS 13.4 or newer. Fetch the pinned
[OvozAI model](https://huggingface.co/ali10x/ovoz-tts-v1) (Apache-2.0) and
[ONNX Runtime](https://github.com/microsoft/onnxruntime) (MIT) once at build time.
The app bundles the model, frontend, runtime and notices, and plays audio locally.

```sh
macos/prepare-tts.sh /path/to/new-tts-directory
DIKTOVKA_TTS_DIR=/path/to/new-tts-directory macos/build.sh /path/to/models /path/to/output
```

Set the same `DIKTOVKA_TTS_DIR` when running `macos/package.sh` for an installer
with read-aloud.
