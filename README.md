# Pult

Claude Code on your Mac, driven from your iPhone. A native SwiftUI app that connects over SSH.

**Status: early.** It works in the iOS simulator. It has not been tested on a real iPhone yet, and voice input, the camera and the QR scanner are untested.

## What it does

- Lists the projects in a folder on the Mac and shows what Claude is doing in each.
- Opens Claude Code in a terminal. [Herdr](https://herdr.dev) keeps it running on the Mac when the phone disconnects.
- Sends text, voice, photos and files, with a separate draft for each project.
- Shows the results: documents, HTML pages and sites running on the Mac's `localhost`.
- Turns speech into text with Whisper on the Mac. Recordings go only to the Mac and are deleted after recognition.
- Pairs by QR code.

## Security

The app gets the same access to the Mac as your user account over SSH. The phone's private key stays in its Keychain, and the Mac's host key is pinned. The pairing code lasts five minutes and works once. The code has not had an independent security review.

## Setup

You need macOS with Remote Login turned on, Xcode 16.3 or later, Claude Code, and Herdr (`brew install herdr`).

1. Open `Pult.xcodeproj`, choose your signing team and run the app.
2. On the Mac, run `tools/pair.swift` and scan the code.
3. For dictation, run `tools/whisper.sh` on the Mac. It installs [whisper.cpp](https://github.com/ggml-org/whisper.cpp) and downloads a 574 MB model.

The phone must be able to reach the Mac: the same network, or a private one such as Tailscale.

The interface is in Russian.

Built with [Citadel](https://github.com/orlandos-nl/Citadel) and [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm).
