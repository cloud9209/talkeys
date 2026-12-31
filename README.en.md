<p align="center"><img src="docs/brand/talkeys-app-icon.png" width="128" alt="Talkeys"></p>

<p align="center"><b>English</b> | <a href="README.md">한국어</a></p>

# Talkeys

**Talk, and it types where your cursor is.** A free app for typing with your voice, on Mac and Windows.

<p align="center">
  <a href="https://github.com/cloud9209/talkeys/releases/latest/download/Talkeys.dmg"><img src="docs/brand/download-mac-en.svg" alt="Download for Mac" height="52"></a>
  &nbsp;
  <a href="https://github.com/cloud9209/talkeys/releases/download/win-v0.1.2/Talkeys-Setup-0.1.2.exe"><img src="docs/brand/download-windows-en.svg" alt="Download for Windows" height="52"></a>
  <br>
  <sub>Mac: Apple Silicon, macOS 26 or later · Windows: 64-bit Windows 10/11</sub>
</p>

- **Double-tap ⌘** (**Ctrl** on Windows) and start talking. Your words appear right in the text field where your cursor is. Double-tap again or press esc to stop.
- Works anywhere you can type: notes, messengers, browsers, the terminal, AI chats, and more.
- **Speech recognition runs only on your computer.** Your voice and text never leave it. Talkeys uses the internet only to download the speech model the first time.
- Built for Korean first, and also transcribes English and the other languages Cohere Transcribe 2 supports (14 in total).
- The app follows your Mac's language: Korean if Korean is your preferred language, English otherwise.

## Install on Mac

1. Click **Download for Mac** above to get [Talkeys.dmg](https://github.com/cloud9209/talkeys/releases/latest/download/Talkeys.dmg), open it, and drag Talkeys into your Applications folder.
2. Open Talkeys. The Talkeys icon (four slanted lines) appears in the menu bar.
3. Allow **Accessibility**: in System Settings > Privacy & Security > Accessibility, turn on Talkeys. Talkeys needs this to type into other apps and to catch the shortcut.
4. Allow **Microphone**: you'll be asked the first time you dictate.
5. The first time, Talkeys downloads a speech model (about 570MB). Click the menu bar icon to see the progress at the top of the menu.

**Requirements**: a Mac with Apple Silicon (M1 or later), macOS 26 or later.

## Install on Windows

1. Download and run [Talkeys-Setup-0.1.2.exe](https://github.com/cloud9209/talkeys/releases/download/win-v0.1.2/Talkeys-Setup-0.1.2.exe). No administrator rights needed.
   - It isn't code-signed yet, so Windows may show "Windows protected your PC". Click **More info > Run anyway**.
2. The Talkeys icon appears in the notification area at the bottom right of the taskbar. If you don't see it, look under **^**.
3. The first time, Talkeys downloads a speech model (about 470MB). Hover over the icon to see the progress.
4. Click into a text field, **double-tap Ctrl**, and start talking. Double-tap Ctrl again or press Esc to stop.

Right-click the icon to change the shortcut (double-tap Ctrl, Alt, or Shift), Light Mode, and Start with Windows. It updates itself while you are not dictating (if you installed 0.1.0, install 0.1.1 once by hand). It can't type into apps running as administrator.

**Requirements**: 64-bit Windows 10 or 11. Runs on the CPU; no graphics card needed.

## Settings

Change these from the menu bar icon.

- **Shortcut**: pick ⌘ double-tap (default), ⌥ double-tap, ⌃ double-tap, ⌥V, or ⌃⌥V, or choose **Custom…** and press any key combination you like.
- **Light Mode**: types only after each pause, so your Mac does less work. Turn it on while screen recording or streaming. It is off by default, so text appears while you speak.
- **Sound Effects**, **Listening Indicator Color**, and how soon the model is unloaded from memory when you're not using it.

## Updates

Talkeys checks for a new version once a day. When one is available, it downloads in the background and is applied the next time Talkeys starts. You can also choose **Check for Updates…** from the menu bar icon. If you are on 0.1.x, download and install 0.2.0 once by hand; automatic updates start with 0.2.0.

## Privacy

- Your voice is turned into text only by the model on your computer. Nothing is sent to a server.
- To help track down problems, Talkeys keeps the audio of your last dictation at `~/Library/Caches/Talkeys/last-session.wav` and an activity log at `~/Library/Logs/Talkeys.log`. Both are overwritten by the next dictation.

## License

[MIT](LICENSE). Licenses for the speech models and libraries are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Developer documentation (Korean) is in [README.md](README.md#개발-문서).
