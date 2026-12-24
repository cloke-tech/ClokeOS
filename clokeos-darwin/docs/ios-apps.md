# iOS apps on ClokeOS

Status 2026-12-24: 64-bit iOS apps run natively in their own window on arm64 (see "Status").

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
  `UIKit.framework` and `QuartzCore.framework` in `/Library/ClokeOS/IOSFrameworks`, written for ClokeOS (`ios/`), on top
  of the Mac frameworks it already has (Foundation, CoreGraphics, CoreText; AppKit only for the window). Chameleon and
  WinObjC were read for the approach; no code of theirs is in there.
* **32-bit apps (armv6/armv7)** go to touchHLE.
* **One door:** one installer reads the `.ipa`, checks encryption and architecture and picks the way. It wraps the
  untouched iOS bundle in a Mac-style bundle, so Dock, Launchpad and Fundus need no special case.
* **Windows** have no separate title bar; the traffic lights sit in the status bar strip, which is part of the top safe
  area. Mouse button down, drag and up are one touch.
* **x86_64:** later through `a64run`, which belongs to `xlat/`.
* **xtool** builds apps on ClokeOS. The user supplies `Xcode.xip` and signs in to Apple, if at all, in person.

## How an app gets in

`clokeos-ipa` (`ios/install/`, in the image `/usr/libexec/clokeos-ipa`) is behind the double click, `open` and `cloke`:

1. Unpack, read `Info.plist`, refuse encrypted files. `clokeos-ipa check x.ipa` reports what is missing without installing.
2. Rewrite the platform in every Mach-O from iOS to macOS (PureDarwin's kernel kills platform iOS). Libraries that do not
   exist here become weak, and so do single missing symbols; at start `UKBind.m` puts stand-ins there that log
   `[clokeos-uikit] fehlt: ...` once. The full list is in the app's `ios-report.json`.
3. Wrap as `/Applications/X.app/Contents/MacOS/<Prog>.app` with an icon made from the app's own.

Data lives in `~/Library/Containers/<bundle id>/Data`, the log in `~/Library/Logs/ClokeOS/<Name>.log`. A crash writes its
call chain there.

Windows open at 375x667 (iPhone) or 1024x768 (iPad only); `CLOKEOS_IOS_SIZE=1000x640` overrides that. Right click opens a context
menu, Option-drag is a second, mirrored finger. `CLOKEOS_IOS_TRACE=1` logs touches.

## Building

`ios/build.sh` compiles against UIKit's headers from the Command Line Tools (Mac Catalyst part, `ios/testsdk.py` builds the
search path); no Xcode and no iOS SDK. `ios/gen.py` adds what the headers name and nobody wrote yet: constants, empty
classes, a table of missing methods. `pd26/ios.sh` brings it into the image, called by `pd26/build.sh`. On x86_64 only the
installer is included, and it says why an app cannot run.

## Status

| Step | State |
|---|---|
| Projects and design | done |
| UIKit test app from an `.ipa` (`ios/demo`) | runs, checked in the arm64 VM (HVF) |
| Real open-source app | runs: Puzzles for iOS |
| touchHLE | open |
| xtool | open |

Checked in the VM (2026-12-24), last on a fresh image from `pd26/build.sh` (built with `CLOKEOS_NO_TUX=1`) and logged in as a normal
user (uid 501): install by double click and by `cloke install`, `cloke list`, `cloke remove`, icon in Launchpad and Dock, context menu;
labels, buttons, lists, navigation, scrolling, text with selection and clipboard, alerts, action sheets, light and dark;
collection views (flow, compositional, list, outline, swipe actions, animated changes), search controller, split view
narrow and wide, page view controller; compiled storyboards with static tables and segues. Encrypted and 32-bit files are refused with
the reason.

**Puzzles** ([ghewgill/puzzles](https://github.com/ghewgill/puzzles), unmodified): list, playing, undo, game and type menus,
seed entry, saved game. Missing: WebKit (`WKWebView`, the help page stays empty) and `AudioServicesPlaySystemSound` (no sound).

**iSH** ([ish-app/ish](https://github.com/ish-app/ish), release `.ipa`): stops at start. Missing: `mach_msg_server` and
`task_set_state` (its emulator catches faults with them), `WKWebView` (its terminal), `NSURLSession`, FileProvider. Its
storyboards load and were used as a test.

## Known gaps

* No WebKit, NSURLSession, CoreLocation, CoreData, AVFoundation, Metal, OpenGL ES, GameKit, StoreKit, SwiftUI.
* UIKit: no on-screen keyboard (the Mac keyboard types), no printing, no drag and drop between apps, no `UIDynamicAnimator`,
  curl pages scroll instead. Classes that exist only as empty shells are logged when used.
* Symbols (`systemImageNamed:`): own drawings for common names only; others show a circle and are logged.
* x86_64: needs `a64run` (`xlat/`) to start a program whose frameworks come from `IOSFrameworks`/`IOSLibs` in its arm64
  guest root (`/Library/ClokeOS/arm64`), including `DYLD_FRAMEWORK_PATH`, and to reach the Wayland socket. Not started.
