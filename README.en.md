<p align="center"><img src="docs/brand/talkeys-app-icon.png" width="128" alt="Talkeys"></p>

<p align="center"><b>English</b> | <a href="README.md">한국어</a></p>

# Talkeys

**Talk, and it types where your cursor is.** A free Mac menu bar app for typing with your voice.

- **Double-tap ⌘** and start talking. Your words appear right in the text field where your cursor is. Double-tap ⌘ again or press esc to stop.
- Works anywhere you can type: notes, messengers, browsers, the terminal, AI chats, and more.
- **Speech recognition runs only on this Mac.** Your voice and text never leave it. Talkeys uses the internet only to download the speech model the first time.
- Built for Korean first, and also transcribes English and the other languages Cohere Transcribe 2 supports (14 in total).
- The app follows your Mac's language: Korean if Korean is your preferred language, English otherwise.

## Install

1. Download `Talkeys-<version>.dmg` from [Releases](../../releases/latest), open it, and drag Talkeys into your Applications folder.
2. Open Talkeys. The Talkeys icon (four slanted lines) appears in the menu bar.
3. Allow **Accessibility**: in System Settings > Privacy & Security > Accessibility, turn on Talkeys. Talkeys needs this to type into other apps and to catch the shortcut.
4. Allow **Microphone**: you'll be asked the first time you dictate.
5. The first time, Talkeys downloads a speech model (about 570MB). Click the menu bar icon to see the progress at the top of the menu.

**Requirements**: a Mac with Apple Silicon (M1 or later), macOS 26 or later.

## Settings

Change these from the menu bar icon.

- **Shortcut**: pick ⌘ double-tap (default), ⌥ double-tap, ⌃ double-tap, ⌥V, or ⌃⌥V, or choose **Custom…** and press any key combination you like.
- **Engine**: Cohere Transcribe 2 Nano (default, about 1GB memory), Cohere Transcribe 2 2B (more accurate, about 3GB memory), or Apple Built-in. If you installed `speech` with Homebrew, you can also pick Qwen3-ASR.
- **Sound Effects**, **Listening Indicator Color**, and how soon the model is unloaded from memory when you're not using it.

## Privacy

- Your voice is turned into text only by the model on this Mac. Nothing is sent to a server.
- To help track down problems, Talkeys keeps the audio of your last dictation at `~/Library/Caches/Talkeys/last-session.wav` and an activity log at `~/Library/Logs/Talkeys.log`. Both are overwritten by the next dictation.

## License

[MIT](LICENSE). Licenses for the speech models and libraries are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Developer documentation (Korean) is in [README.md](README.md#개발-문서).
