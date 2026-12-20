# Embr Voice for Mac

Local beta for Apple Silicon and macOS 14+. Build with the Swift compiler from Xcode Command Line Tools. From the repository root run

    bash macos/build.sh
    open "macos/build/Embr Voice.app"

This build is ad hoc signed for local testing. It uses Apple on-device speech recognition in US English. Local mode needs no key. Audio stays on the Mac. If unavailable, enable US English Dictation in System Settings → Keyboard and allow time for language assets to download.

The app starts in the menu bar without a Dock icon. Click the waveform to start and the stop icon to finish. Right-click for the transcript window, paste setting and Quit.

1. Click the waveform and grant Microphone and Speech Recognition access. Say a short phrase and stop. Check the transcript. Successful recognition replaces the clipboard.
2. Open a blank TextEdit document. Press Control + Option + Space, speak, then press again when finished. Press Command + V to paste.
3. Optional automatic paste requires Accessibility access. Enable Paste into the active app, grant access and repeat step 2 without Command + V. Keep the same app active. Switching apps should leave text on the clipboard without sending a paste.
4. Close the window and use the waveform menu to reopen it or quit.

The Mac prototype is independent of the Windows client. Cloud transcription and voice editing are not included.

## Menu bar checks

Right-click the waveform to toggle automatic paste. The preference survives a restart. Accessibility permission is still required for automatic pasting.

Dictate a phrase, copy something else, then start a second recording. Check that elapsed time increases. Right-click the stop icon and select Discard recording. The clipboard should still contain the unrelated text. Choose Copy last transcript to recover the first phrase. Only the last successful result is retained in memory until quit.

## 0.4 • Smart cleanup and long dictation

Local cleanup is the default. Like Windows, fewer than five words pass through unchanged. Longer dictations get basic filler removal, duplicate removal, capitalization and punctuation. Right-click → Copy original transcript recovers the unedited text from the last successful dictation.

For optional AI editing, right-click the waveform → OpenAI API Key… and paste a personal API key into the secure field. Save and Enable stores it in macOS Keychain. OpenAI Smart Cleanup sends the complete transcript after Stop to the Responses API (gpt-6-luna, store disabled). API charges apply. Turn the menu item off for local-only processing or use Remove Key. Discarding after Stop cannot recall a request already sent. A failed request falls back to local rules. Check the status in Show Embr Voice. Review names, numbers and corrections before using AI edits.

The microphone stays open until Stop or Discard. Recognition requests switch at a pause after 38 seconds or at 48 seconds. This removes the app timer cutoff. Words around boundaries may still be missed. Test for two minutes with numbered phrases across each boundary. Original and cleaned text remain in memory until replaced or quit. Successful results overwrite the clipboard.

Run the offline checks from macos/ with

    swiftc Cleanup.swift Tests.swift -o /tmp/embr-tests && /tmp/embr-tests

These simulate time and API replies. Live speech, Keychain and network access require separate testing.
