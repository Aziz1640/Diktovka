# Diktovka updates

Diktovka 1.6 introduces **Yangilanishlarni tekshirish…** in the macOS menu bar
and Windows notification area menus. Install version 1.6 manually once if
upgrading from 1.5 or earlier.

## Build and publish a release

1. Update the public version and increment the build versions in
   `macos/Info.plist`, `windows/diktovka.rc`, and `windows/installer.nsi`.
2. Follow the platform build guides. Set `DIKTOVKA_SPARKLE_DIR` to the
   extracted official Sparkle 2.11.0 distribution and
   `DIKTOVKA_WINSPARKLE_DIR` to the extracted official WinSparkle 0.9.4
   distribution. Build the Developer ID signed and notarized Mac PKG and app
   ZIP and the Windows x64 setup EXE. Use filenames
   `Diktovka-macOS-VERSION.pkg`, `Diktovka-macOS-VERSION-app.zip`, and
   `Diktovka-Windows-x64-VERSION.exe`.
3. Run `bash release/make-appcasts.sh /path/to/assets /path/to/Sparkle/bin`.
   The signing keys are in the release Mac's Keychain under
   `Diktovka-macOS` and `Diktovka-Windows`. Keep them available for future
   releases. The repo contains their public keys.
4. Attach the three packages and both appcasts to the same draft GitHub
   Release with tag `vVERSION`. Verify the assets before publishing it as
   latest. The feeds are loaded from the latest release and their enclosure
   links pin each package to its version tag. Release ZIP and EXE bytes must
   remain identical to the bytes covered by their signatures.

The Windows updater verifies its installer with EdDSA. Windows Authenticode
signing is separate. If a Windows signing identity becomes available, sign
the installer before generating the appcasts.

For a macOS-only release, pass `macos` as the third argument to
`make-appcasts.sh`. Before publishing as latest, include the unchanged
`appcast-windows.xml` from the current public Windows release. Its enclosure
continues to point to the Windows installer at its existing version tag.
For the macOS 2.1 read-aloud build, set `DIKTOVKA_TTS_DIR` with the pinned
assets prepared by `macos/prepare-tts.sh`.
