# Diktovka for Windows

Install Diktovka on 64-bit Windows 10 or 11 and open it from the Start menu.
Diktovka lives in the notification area. Under **Nutq tili**, choose
**O‘zbekcha (yangi lotin)** for ç, ş, ö, ğ or **O‘zbekcha (lotin)** for ch, sh, o‘, g‘.
Put the cursor in a text field, hold **F8** while you speak, and release it.
It transcribes offline using the models included in the installer. A recording
can last up to five minutes. Use **Oxirgi matnni nusxalash** to copy the last
transcription from the tray menu if automatic insertion is unavailable.

Windows microphone privacy must allow desktop apps to use the microphone.
Windows can prevent a standard app from sending keyboard input to applications
running with administrator privileges. Diktovka runs as the current user.

## Build

The build script requires Rust with target `x86_64-pc-windows-gnu`, Zig 0.15,
NSIS 3, ImageMagick, Git, and gzip. Use the same three pinned model archives as the [macOS
build](../macos/README.md). The installer is per user and includes an
uninstaller in Windows Settings.

```sh
windows/build.sh /path/to/model-directory /path/to/Diktovka-Windows-x64.exe
```

Diktovka and TinyASR are GPL-3.0-or-later. The TinyASR README includes model
and Silero VAD attribution.
