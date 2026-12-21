# Diktovka for iPhone

Diktovka runs TinyASR with its bundled models on an iPhone running iOS 17 or
later. It supports Uzbek Latin, revised Uzbek Latin, Uzbek Cyrillic, Russian,
and English. The punctuation switch removes commas and final periods.

To dictate, open Diktovka and tap **Gapirish**. The app stops after a short pause
in speech, or when you tap **To‘xtatish**. It copies the recognized text to
the local clipboard, ready to paste. The microphone is used in the foreground.

The **Diktovkani boshlash** action is available in Shortcuts after installing
Diktovka. Add it to a shortcut, then add the shortcut to the Home Screen or
assign it under **Settings → Action Button → Shortcut** on supported iPhones.
The first recording may show an iOS microphone permission prompt.

## Build and install

Use Xcode with the iOS SDK and Rust installed through rustup. Install the Rust
targets for the destinations you use:

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
# Only needed for an Intel simulator:
rustup target add x86_64-apple-ios
```

The build uses `models/` in the repository. If the models are in a different
directory, set `DIKTOVKA_MODELS_DIR` in Xcode's build settings or pass it to
`xcodebuild`. The required files are `uz.tzf.gz`, `en-ru-uk.tzf.gz`, and
`silero_vad.onnx.gz`. The build checks their pinned Git blob hashes.

Open `ios/Diktovka.xcodeproj`, select **Diktovka**, and choose a simulator or
a connected iPhone. For the phone, select your team under **Signing &
Capabilities** before running. Builds from the GitHub iPhone workflow are
unsigned. An iPhone requires a development-signed build or a distributed
version signed for the device.
