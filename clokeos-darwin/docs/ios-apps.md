# iOS apps on ClokeOS

Status 2026-12-31: 64-bit iOS apps run in their own window on arm64 (natively) and on x86_64 (simulator builds natively, arm64 apps through `a64run`), see "Status".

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
* **32-bit apps (armv6/armv7)** go to touchHLE, which runs under `tux`. See "Old 32-bit apps".
* **One door:** one installer reads the `.ipa`, checks encryption and architecture and picks the way. It wraps the
  untouched iOS bundle in a Mac-style bundle, so Dock, Launchpad and Fundus need no special case.
* **Windows** have no separate title bar; the traffic lights sit in the status bar strip, which is part of the top safe
  area. Mouse button down, drag and up are one touch.
* **x86_64:** an app with an x86_64 part (a simulator build) runs natively, an arm64 app through `a64run` (`xlat/`). See "x86_64".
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

## Apps from sources

The App Store page "iPhone & iPad" and `cloke` take apps from sources in the AltStore format, JSON lists in which developers publish their apps
unencrypted (`ios/store/cloke_ios.py`, in the image `/usr/libexec/clokeos-ios`):

```
cloke catalog --os ios                      all apps of all sources
cloke install com.rileytestut.Delta -y      or a name with --from altstore
cloke source [list | add <https address> | remove <name>]
```

* Built in are only sources run by the developers of the apps: AltStore, UTM, DolphiniOS. Collections by third parties can hold copied or changed
  apps; the user may add them, ClokeOS does not check them.
* Addresses must be https. A checksum in the source is checked, and the `.ipa` must carry the bundle id the source announced. Apps only for paying
  supporters and AltStore PAL's marketplace packages are left out. `cloke update` stays with the source an app came from.
* A source lists what exists, not what runs here. After installing, the App Store names frameworks that ClokeOS lacks.
* **No Apple ID.** Apps from Apple's App Store arrive encrypted with FairPlay, for the Mac too: Apple's store service decrypts Mac packages with keys
  bound to the device. Signing in would only yield files that ClokeOS refuses, so there is no such sign-in and no hook for tools that remove the encryption.

## x86_64

UIKit and the other frameworks are built for both processors. The installer picks the part to run and notes it as `ClokeOSiOSCPU` in the
wrapper's `Info.plist`:

* **x86_64 part in the app** (what Xcode builds for the simulator on an Intel Mac): runs natively. Simulator programs call `stat`, `readdir` and
  others under their plain names and mean the versions with 64-bit inode numbers; macOS and PureDarwin call those `...$INODE64`, so
  `libSystem.I.dylib` (`ios/shim/system.c`) passes them on.
* **arm64 only** (every published `.ipa`): runs through `a64run`. `pd26/a64-macfw.sh` puts the arm64 UIKit into the guest root
  `/Library/ClokeOS/arm64`. The wrapper holds a copy of `a64run` named like the program, because the Dock recognises an app by the path of its
  process; the copy is renewed at start when its size differs from the system's.
* 32-bit apps go to touchHLE as on arm64.

## Swift apps

Swift apps with UIKit run (arm64, checked with `ios/swift/demo.swift`, built with Xcode 27.3 for iOS 15 and iOS 17: window, buttons,
`JSONEncoder`, `UIAction`, `UIMenu`, bar button). They need the Swift Foundation overlay in the image (`swift/pd26-overlay.sh`,
docs/pd26.md "Swift apps on arm64"); an image built without it still runs Objective-C apps, Swift apps then lack symbols.

Since iOS 16 the Swift part of UIKit lives in UIKit itself. `ios/swift/UIKit.swift` has the beginning of it: `UIApplicationMain`,
`UIAction`, `UIMenu`, `UIButton(type:primaryAction:)`, two `UIBarButtonItem` initialisers and `==` for insets and offsets. The Swift runtime
is linked weakly. `libswiftUIKit` and `libswiftFoundation` in `IOSLibs` pass older apps (iOS 13 to 15) on to UIKit and Foundation.

Missing: the Swift value types (`UIButton.Configuration`, `UIListContentConfiguration`, `UICellAccessory`, diffable data sources, traits,
`UIHostingConfiguration`), `Codable` for insets, SwiftUI. The installer names every symbol an app misses.

## Old 32-bit apps (touchHLE)

touchHLE is built from its own release, unmodified (`ios/touchhle/build.sh`), and sits in the Linux tree at
`/usr/lib/touchhle`. The wrapper in `/Applications` holds a copy of `tux` as its program, so the Dock recognises the app, and calls
`ios/touchhle/run`, which gives every app its own touchHLE folder in its data container. Options for one app go into
`touchHLE_options.txt` there (`OPTIONS_HELP.txt` next to it lists them).

* SDL, OpenAL, Mesa and what they load at run time come from Alpine and are not in the image. The first install of an old app
  loads them if it may use `sudo`; otherwise an administrator runs `sudo /usr/libexec/clokeos-ipa setup` once.
* **No Apple libraries.** touchHLE's own download contains `libgcc_s` and `libstdc++` from Apple's iPhoneOS SDK. ClokeOS ships
  neither: `libgcc.sh` builds the first from LLVM (compiler-rt, libunwind), `libstdcxx.sh` the second from GCC 4.2.1 with the
  patches Apple published for it. The headers and the linker come from touchHLE's open-source SDK. Compared with the originals,
  only instantiations are missing that a program brings along itself. Libraries in
  `~/Library/Application Support/touchHLE/dylibs` replace the ones shipped.
* The window keeps the compositor's title bar: the games draw on the whole surface, and traffic lights on top would hide part of it.
* touchHLE knows iPhone OS 2 to 4 and a limited list of games (<https://appdb.touchhle.org/>). An app for iOS 5 to 10 is installed with
  a note and will often not start.
* touchHLE does not accept contributions written by AI. Nothing from this work may be sent there, neither patches nor reports.

## xtool

xtool and Swift for Linux need glibc, which Alpine does not have (`gcompat` is not enough). `/usr/bin/xtool` (`ios/xtool/xtool`)
therefore runs them under `tux` in a small Ubuntu 24.04 base of their own, `/Library/ClokeOS/xtool`. Nothing of it is in the image.

**It needs `tux` from 2026-12-24 or later.** With an older one `clokeos-swift` still downloads 1.1 GB, and the SDK installation and the build then
fail. Repeated on 2026-12-31 with the version on main: SDK installed, `ios/xtool/demo` built in 180 s, the `.ipa` installed by double click and started
(it needs the Swift Foundation overlay in the image, see "Swift apps"; without it the app crashes at start).
If you pack the SDK yourself to move it into ClokeOS, use `tar --format gnutar`: ClokeOS's `tar` stops at pax headers ("bad header").

1. `sudo xtool clokeos-setup` downloads the Ubuntu base and xtool 1.26.0 (about 85 MB, checksums are in the script).
2. `sudo xtool clokeos-swift` (arm64 only so far) adds the Swift 6.4.4 toolchain from swift.org (1.1 GB), 69 Ubuntu packages (62 MB) and LLVM's
   linker: about 3.4 GB on disk, 4.6 GB while it unpacks.
3. The iOS SDK comes from the user's own Xcode. The user downloads Xcode from Apple, signs in and accepts Apple's licence in person; ClokeOS neither
   ships nor downloads it. Either `xtool sdk install Xcode.xip` on ClokeOS (not tried yet: 3 GB download), or, on a Mac with Xcode,
   `XTL_CLI=1 xtool.app/Contents/MacOS/xtool sdk build /Applications/Xcode.app <folder> --arch arm64` and then
   `xtool sdk install <folder>/darwin.xtoolsdk` on ClokeOS. Both write to `~/.swiftpm/swift-sdks` of the user who runs them.
4. `xtool dev build --ipa` in a project gives `xtool/<Name>.ipa`; a double click or `cloke install` installs it.

`ios/xtool/demo` is a project to start from. xtool's own template uses SwiftUI, which ClokeOS does not have: a project has to use UIKit to run
here (see "Swift apps"). In the VM (one core) a first build takes about 280 s and a repeated one
about 95 s, 60 s of it "Planning", also when nothing changed.

What stood in the way, and where the answer is:

* **The linker (arm64).** Swift's own `ld64.lld` for Linux refuses every platform (a line in Swift's LLVM fork). xtool's is linked to the fixed
  address 0x400000, and Darwin gives arm64 programs nothing below 4 GiB; with `pd26/arm64/lowmem.py` it still starts at a random address above that.
  LLVM's unchanged linker works from version 23, the first that knows `arm64e.x1` from the SDK of Xcode 27. `clokeos-swift` takes it from
  Alpine edge (signature checked by `apk`) with its own musl. `ios/xtool/ld64.lld` starts it and `ios/xtool/llvm-lib` replaces Apple's
  `libtool -static`; the starter puts both into the installed SDK. When Alpine edge moves on, change the package name there. `dsymutil` has the same
  address problem and is not replaced: no `.dSYM`.
* **`tux`.** Five faults, all fixed on main since 2026-12-24, `tux/tests/tuxtest.py` checks them:
  netlink answers with process id 0 and refused `IP_RECVERR` (no host names in glibc programs); `close_range` of a vfork child closed the parent's
  files; a `close` on an epoll file in a vfork child made the start fail; `/proc/<tid>/stat` was missing (Swift's libdispatch aborts; a real process
  with the same number comes first); `sendfile` ignored its offset (Foundation's file copy never ended).
* **Failed starts are remembered.** swift-build keeps tool errors in `.build`: after a change to `tux` or the toolchain delete `.build` first.
* `dpkg` crashes under `tux` and Ubuntu's `apt` cannot check signatures there ("could not determine key fingerprint"). Do not switch the check off:
  `ios/xtool/debs.py` checks Ubuntu's signature on the Mac and writes `debs-arm64.txt` with checksums, `undeb.py` unpacks.

## Building

`ios/build.sh` compiles against UIKit's headers from the Command Line Tools (Mac Catalyst part, `ios/testsdk.py` builds the
search path); no Xcode and no iOS SDK. It builds for arm64 and x86_64. `ios/gen.py` adds what the headers name and nobody wrote yet: constants, empty
classes, a table of missing methods. `pd26/ios.sh` brings it into the image, called by `pd26/build.sh`.

**AppKit in the same process (2026-12-31).** The Mac AppKit extends `CALayer` with categories and method hooks written for Darling's
QuartzCore (`macapps/appkit/modernviews.m`, `softlayers.m`). They also land in the `CALayer` of `ios/QuartzCore`, and the two then call each
other in a circle: every iOS app crashed at start. `ios/QuartzCore/CLKOwn.m` notes its own methods when it loads, `UKBind.m` restores them
once AppKit is ready. Start an iOS app after changes to AppKit's layer code.

## Status

| Step | State |
|---|---|
| Projects and design | done |
| UIKit test app from an `.ipa` (`ios/demo`) | runs, checked in the arm64 VM (HVF) and on x86_64 (native simulator build, and the arm64 build through `a64run`) |
| Real open-source app | runs on arm64: Puzzles for iOS; on x86_64 the list appears, opening a game ends it (see "Known gaps") |
| touchHLE | runs its own test app from an `.ipa` on arm64 and x86_64; no real game tried yet |
| App Store page "iPhone & iPad" | list, icons, add and remove a source, install and remove an app checked on arm64; Clip (AltStore) installs, but needs SwiftUI and stops at start. None of the listed apps is known to run yet |
| Swift apps with UIKit | run on arm64 if the image has the Swift Foundation overlay; UIKit's Swift value types are missing |
| xtool | builds a UIKit project (`ios/xtool/demo`) into an `.ipa` on ClokeOS arm64, and that app runs (needs `tux` from 2026-12-24 or later) |

Checked in the VM (2026-12-24), last on a fresh image from `pd26/build.sh` (built with `CLOKEOS_NO_TUX=1`) and logged in as a normal
user (uid 501): install by double click and by `cloke install`, `cloke list`, `cloke remove`, icon in Launchpad and Dock, context menu;
labels, buttons, lists, navigation, scrolling, text with selection and clipboard, alerts, action sheets, light and dark;
collection views (flow, compositional, list, outline, swipe actions, animated changes), search controller, split view
narrow and wide, page view controller; compiled storyboards with static tables and segues. Encrypted files are refused with the reason.

**touchHLE** (2026-12-24, arm64, normal user): touchHLE's `TestApp` as an `.ipa`, installed by double click and by `cloke`, started from
Launchpad; window with OpenGL ES 1.1 (Mesa, in software), clicks, Dock icon, quit, removal. Its command-line tests pass, 105 of 105, and
`ios/touchhle/cxxtest.cpp` (exceptions, streams, strings, RTTI, 64-bit arithmetic, threads) passes 26 of 26 with the libraries built here, as armv6 and as armv7.

**Puzzles** ([ghewgill/puzzles](https://github.com/ghewgill/puzzles), unmodified): list, playing, undo, game and type menus,
seed entry, saved game. Missing: WebKit (`WKWebView`, the help page stays empty) and `AudioServicesPlaySystemSound` (no sound).

**iSH** ([ish-app/ish](https://github.com/ish-app/ish), release `.ipa`): stops at start. Missing: `mach_msg_server` and
`task_set_state` (its emulator catches faults with them), `WKWebView` (its terminal), `NSURLSession`, FileProvider. Its
storyboards load and were used as a test.

## Known gaps

* touchHLE: no commercial game tested (none is free), sound not tested, no graphics acceleration. Its window opens in the top left corner; there the compositor does not react to the traffic lights until the window is moved away from the screen edge.
* No WebKit, NSURLSession, CoreLocation, CoreData, AVFoundation, Metal, OpenGL ES, GameKit, StoreKit, SwiftUI.
* UIKit: no on-screen keyboard (the Mac keyboard types), no printing, no drag and drop between apps, no `UIDynamicAnimator`,
  curl pages scroll instead. Classes that exist only as empty shells are logged when used.
* Symbols (`systemImageNamed:`): own drawings for common names only; others show a circle and are logged.
* x86_64, arm64 apps: `a64run` aborts inside libdispatch when `dispatch_sync` meets a busy queue on a workloop
  (seen once in `_dispatch_event_loop_wait_for_ownership` and once in `_dispatch_lane_class_barrier_complete`). Puzzles hit it both times a game was
  opened, through `-[NSUserDefaults setObject:forKey:]`. Suspected, not confirmed: `kevent_id` / `sync_wait_ev` in `xlat/a64run.c`. xtool was not tried on x86_64.
