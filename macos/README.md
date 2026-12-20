# Embr Voice for Mac

Local beta for Apple Silicon and macOS 14+. Build with the Swift compiler from Xcode Command Line Tools. From the repository root run

    bash macos/build.sh
    open "macos/build/Embr Voice.app"

This build is ad hoc signed for local testing. It uses Apple on-device speech recognition in US English. No API key or audio uploads. If unavailable, enable US English Dictation in System Settings → Keyboard and allow time for language assets to download.

1. Click Start dictation and grant Microphone and Speech Recognition access. Say a short phrase and stop. Check the transcript. Successful recognition replaces the clipboard.
2. Open a blank TextEdit document. Press Control + Option + Space, speak, then press again within 55 seconds. Press Command + V to paste.
3. Optional automatic paste requires Accessibility access. Enable Paste into the active app, grant access and repeat step 2 without Command + V. Keep the same app active. Switching apps should leave text on the clipboard without sending a paste.
4. Close the window and use the waveform menu to reopen it or quit.

The Mac prototype is independent of the Windows client. Cloud transcription and voice editing are not included.
