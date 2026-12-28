<div align="center">

<img src="docs/icon.png" width="128" alt="Pult icon: a remote control with a terminal on its screen">

# Pult

**Claude Code on your Mac, driven from your iPhone.**

Start a task by voice, watch Claude work, open the result. Your Mac does the work, the phone is the remote.

![iOS 17+](https://img.shields.io/badge/iOS-17%2B-FF7A1A) ![SwiftUI](https://img.shields.io/badge/SwiftUI-native-FF7A1A) ![License: MIT](https://img.shields.io/badge/license-MIT-FF7A1A)

<table>
  <tr>
    <td><img src="docs/projects.png" width="250" alt="List of projects with the state of Claude in each"></td>
    <td><img src="docs/claude.png" width="250" alt="Claude Code fixing a bug in the terminal"></td>
    <td><img src="docs/result.png" width="250" alt="The page Claude has just made, open in the app"></td>
  </tr>
  <tr>
    <td align="center">What Claude is doing in each project</td>
    <td align="center">The real Claude Code, not a copy</td>
    <td align="center">The page it has just made</td>
  </tr>
</table>

</div>

## What it does

- **All your projects.** Lists the projects in a folder on the Mac and shows where Claude is working, waiting for you or done.
- **Keeps going without you.** [Herdr](https://herdr.dev) keeps Claude running on the Mac when the phone disconnects. Come back to the same conversation.
- **Terminal and saved commands.** Open a plain shell, or save a command such as a log tail and start it with one tap.
- **Voice.** Speech becomes text on the phone itself with [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR), Telegram's speech model. Works offline; recordings never leave the phone and are deleted after recognition.
- **Photos and files.** Send Claude a photo or a document. Each project has its own unsent draft.
- **Results.** Opens documents, HTML pages and sites running on the Mac's `localhost`.
- **Pairing by QR code.** No keys to copy by hand.

## Setup

You need macOS with Remote Login turned on, Xcode, Claude Code, and Herdr (`brew install herdr`).

1. Run `tools/speech.sh`. It downloads the speech model (34 MB) that goes into the app.
2. Open `Pult.xcodeproj`, choose your signing team and run the app on your iPhone. If Xcode asks for the Metal toolchain, run `xcodebuild -downloadComponent MetalToolchain`.
3. On the Mac, run `tools/pair.swift` and scan the code.

Dictation is set to Russian. The model also knows English and Ukrainian: change `"ru"` and the hint in `Pult/Speech.swift`.

The phone must be able to reach the Mac: the same network, or a private one such as Tailscale.

With a free Apple ID the app has to be reinstalled every 7 days. To rebuild and install an update, run `tools/install.sh` in a terminal on the Mac itself.

## Security

The app gets the same access to the Mac as your user account over SSH. The phone's private key stays in its Keychain, and the Mac's host key is pinned. The pairing code lasts five minutes and works once. The code has not had an independent security review.

## Status

Builds with Xcode 27.3 and runs on an iPhone 16 Pro Max. Young project: expect rough edges. The interface is in Russian for now.

## Built with

[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) for the terminal, [Citadel](https://github.com/orlandos-nl/Citadel) for SSH, [TinyASR](https://github.com/dkaraush/tinyasr) for speech, [Herdr](https://herdr.dev) on the Mac.

## License

The code in this repository is [MIT](LICENSE). TinyASR in `Vendor` is [GPL-3.0](Vendor/TinyASR-LICENSE), unmodified and built by `tools/tinyasr.sh`, so the built app as a whole falls under GPL-3.0.
