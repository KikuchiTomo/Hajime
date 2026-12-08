<p align="center">
  <a href="https://haji.men"><img src="docs/assets/hajime-logo.png" alt="Hajime IME" width="560"></a>
</p>

[![Website](https://img.shields.io/badge/website-haji.men-f2240f.svg)](https://haji.men)
[![Release](https://img.shields.io/github/v/release/KikuchiTomo/Hajime?filter=v*&sort=semver&label=release)](https://github.com/KikuchiTomo/Hajime/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20%7C%20Windows%2010%2B%20%7C%20Linux-lightgrey.svg)
[![Engine](https://img.shields.io/badge/engine-azooKey%20%2B%20Zenzai-6b4fbb.svg)](https://github.com/azooKey/AzooKeyKanaKanjiConverter)

A Japanese input method for macOS and Windows. Kana-kanji conversion uses the [azooKey](https://github.com/azooKey/AzooKeyKanaKanjiConverter) engine and the Zenzai neural language model.

Hajime IME is under active development, and its behavior may change.

## Features

- Live conversion
- Branch map of candidates
- Segment resizing, splitting, and retyping
- Automatic typo correction with suggestions
- English spelling correction
- English input mode
- Association
- Arithmetic, postal code, date and time, and symbol conversion
- Writing aids
- Handwriting input
- Dictionary import
- Customizable key bindings and themes
- Per-app input settings
- Settings sync and backup

## Installation

| OS | Requirements | Download |
|---|---|---|
| macOS | macOS 14 or later | [Latest release](https://github.com/KikuchiTomo/Hajime/releases/latest) |
| Windows | Windows 10 22H2 or later (64-bit) | [Latest release](https://github.com/KikuchiTomo/Hajime/releases/latest) |
| Linux | Ubuntu 22.04+, Debian 12+, Fedora, Arch Linux (x86_64; Fcitx 5 or IBus) | [Latest release](https://github.com/KikuchiTomo/Hajime/releases/latest) |

We recommend restarting your PC after installation.

## Code signing policy

macOS releases are signed with an Apple Developer ID certificate and notarized by Apple. The Windows installer is currently unsigned and will be signed with an open source code signing certificate issued by Certum. See the [code signing policy](https://haji.men/code-signing-policy/) page.

## License

MIT License ([LICENSE](LICENSE)).

Hajime IME uses azooKey (MIT) and the Zenzai model (Apache-2.0). Copyright notices are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and on the About page of the app's settings.

To report a vulnerability, see [SECURITY.md](SECURITY.md).

日本語: [README.md](README.md)
