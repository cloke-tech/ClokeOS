# iOS apps on ClokeOS

Status 2026-12-23: projects checked, design chosen, nothing runs yet (see "Status").

Goal: an `.ipa` opens by double click or `cloke install x.ipa`, lands in `/Applications` with its icon and runs in its
own window, as iPhone apps do on an Apple-silicon Mac.

## What does not run, on purpose

Apps from Apple's App Store are encrypted with FairPlay (`cryptid` other than 0 in `LC_ENCRYPTION_INFO`). ClokeOS does
**not** decrypt them, does not work around the encryption and does not help to. The installer recognises such a file and
says so. What runs are apps the user builds, and apps whose authors publish them unencrypted (for example `.ipa` files on
GitHub release pages).

No Apple binaries are shipped: neither the iOS SDK nor any framework from it is in the repository or in an image.

## Projects (checked 2026-12-23)

"Ship" says whether ClokeOS may carry it in an image or take code from it.

| Project | What it gives | License | State | Ship |
|---|---|---|---|---|
| [xtool](https://github.com/xtool-org/xtool) | builds SwiftPM packages into iOS apps, signs and installs them, on Linux and macOS; needs the iOS SDK from the user's own `Xcode.xip` | MIT | active, 1.26.0 (2026-12-21), AppImages for aarch64 and x86_64 | yes, without the SDK |
| [touchHLE](https://github.com/touchHLE/touchHLE) | emulator for 32-bit apps of iPhone OS 2 to 4.0; own implementations of the frameworks, ARM code through dynarmic; "never" 64-bit | MPL-2.0 | active, v0.3.0 (2026-10-01) | yes; changed MPL files stay open |
| [Chameleon](https://github.com/BigZaphod/Chameleon) | UIKit on top of AppKit, about 22,000 lines of Objective-C, API of iOS 3 to 5 | BSD-3-Clause | last commit 2015 | yes, with its notice |
| [WinObjC](https://github.com/microsoft/WinObjC) | UIKit, QuartzCore, Foundation for Windows, newer API than Chameleon (collection view, alert controller, layout anchors), drawing tied to XAML | MIT | archived, last commit 2022 | yes, single files where XAML is not involved |
| [zsign](https://github.com/zhlynn/zsign) | signs Mach-O files and `.ipa` | MIT | active | yes, not needed to run apps here: PureDarwin's kernel checks no signatures |
| [PlayCover](https://github.com/PlayCover/PlayCover), [PlayTools](https://github.com/PlayCover/PlayTools) | iOS apps on Apple-silicon Macs: rewrites the platform in the Mach-O header, maps keys to touches; relies on Apple's own UIKit | GPL-3.0, AGPL-3.0 | active | **approach only**, no code taken |
| [LiveContainer](https://github.com/LiveContainer/LiveContainer) | runs iOS apps inside another app without installing them | AGPL-3.0 | active | **approach only**, no code taken |

## Design

* **64-bit apps (arm64)** run natively. iOS and macOS share the arm64 calling convention, libobjc and libSystem names;
  what differs is the platform in the header, the framework paths (flat, no `Versions`) and UIKit. ClokeOS supplies
  `UIKit.framework` in `/Library/ClokeOS/IOSFrameworks`, based on Chameleon, on top of the Mac frameworks it already has
  (Foundation, AppKit, CoreGraphics, CoreText).
* **32-bit apps (armv6/armv7)** go to touchHLE.
* **One door:** one installer reads the `.ipa`, checks encryption and architecture and picks the way. It wraps the
  untouched iOS bundle in a Mac-style bundle, so Dock, Launchpad and Fundus need no special case.
* **Windows** have no separate title bar; the traffic lights sit in the status bar strip, which is part of the top safe
  area. Mouse button down, drag and up are one touch.
* **x86_64:** later through `a64run`, which belongs to `xlat/`.
* **xtool** builds apps on ClokeOS. The user supplies `Xcode.xip` and signs in to Apple, if at all, in person.

## Status

| Step | State |
|---|---|
| Projects and design | done |
| UIKit test app from an `.ipa` | open |
| Real open-source app | open |
| touchHLE | open |
| xtool | open |
