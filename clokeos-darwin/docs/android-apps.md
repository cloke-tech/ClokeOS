# Android apps

Android apps (APK files, or apps from F-Droid) run in their own windows on the ClokeOS desktop, next to Mac, Linux and
Windows programs. The code is in `android/`, brought into the image by `pd26/android.sh`.

```
cloke install org.billthefarmer.currency --from fdroid
cloke install ~/Downloads/some.apk        # or double-click the file
```

## What was looked at

| Project | Licence | What it gives | Used |
|---|---|---|---|
| [Android Translation Layer](https://gitlab.com/android_translation_layer/android_translation_layer) (ATL) | GPL-3.0-only | Android's framework classes written anew on GTK 4: an app becomes one Linux process with one window | yes, Alpine's package, unmodified |
| [art_standalone](https://gitlab.com/android_translation_layer/art_standalone) | Apache-2.0 | Android's runtime ART (runs the app's DEX code) built for a normal Linux | yes, Alpine's package, unmodified |
| [bionic_translation](https://gitlab.com/android_translation_layer/bionic_translation) | Apache-2.0 | loads the app's native libraries, which expect Android's C library, on musl | yes, Alpine's package, unmodified |
| [waydroid](https://github.com/waydroid/waydroid) | GPL-3.0 | a whole Android in a Linux container | no: needs the Linux kernel's binder driver, namespaces and cgroups. XNU has none of them and tux does not emulate them |
| Android emulator (AOSP, QEMU) | GPL-2.0 / Apache-2.0 | a whole Android in a virtual machine | no: a system image of over 1 GB, one window for all apps, and QEMU would need Hypervisor support inside ClokeOS |

ATL fits ClokeOS best: tux already runs Linux programs, each app gets a real window, and only about 260 MB are loaded.
The price is coverage. ATL implements part of Android's framework, so an app that calls a missing class stops with an
exception. See "What does not work".

**Google Play is not part of this and nothing works around it.** There is no Play Store, no Play Services, no licence
check removal and no attempt to pass Play Integrity or similar device checks. Apps that need them do not run.

## How it works

```
Currency.app/Contents/MacOS/androidapp      a copy of tux-low, reads Resources/tux-command
  └ /TUX-android                            Alpine edge: ATL, ART, GTK 4, Mesa (installed with the first app)
      └ android-run <package>.apk           options that hold for every app
          └ android-translation-layer       + libclokeos-atl.so (LD_PRELOAD): window look and fixes
```

* **Its own Linux root.** ATL is only in Alpine edge/testing. `/TUX-android` keeps edge apart from the stable `/TUX`.
* **Memory below 4 GiB (arm64).** ART keeps object references in 32 bits, so its heap must lie below 4 GiB. XNU on arm64
  kills any program whose `__PAGEZERO` is smaller than 4 GiB. `pd26/arm64/lowmem.py` changes that one limit in the
  image's kernel to 4 KiB (the same change is in `pd26/arm64/pd.patch` for the next source build). A page zero stays
  mandatory and every program not linked for low addresses keeps its 4 GiB. The program that uses it is `tux-low`,
  separate from `tux`, so no other Linux program loses the guard. x86_64 XNU has no such rule.
* **Signals.** ART needs real-time signals, the register state in Linux's layout inside a signal handler, and
  `MADV_DONTNEED` that really returns zeroed memory. `tux-low` has these on both processors. `android/test_sigctx.py` checks
  the register state on x86_64.
* **4 KiB pages (arm64).** ART and Android libraries assume 4 KiB pages, arm64 XNU maps 16 KiB. `tux/page4k.c` (only in
  `tux-low`) emulates the difference. Kernels since 2026-12-26 give a program with a small `__PAGEZERO` real 4 KiB pages; the
  file therefore works with the page size the process has. Images built before 2027 with such a kernel carry a `tux-low` that expects 16 KiB:
  no Android app starts there ("Out of memory" for every library). `android/test_page4k.py` checks it.
* **Interpreter only.** ART runs without its JIT and without a precompiled boot image. Both need work of their own;
  apps start in seconds, but heavy Java code is slow. Native code (games) runs at full speed.
* **Window.** `android/atl-window.c` removes GTK's title bar and draws a strip in the app's colour with ClokeOS's traffic
  lights, title and back arrow, with rounded corners. Esc and the arrow are Android's Back. The traffic lights stay hidden until
  the pointer is close to them or heads roughly towards them.
* **Sound** goes through ALSA's PulseAudio plug-in to the PulseAudio server that `tux-session` starts (from `/TUX`, else from
  `/TUX-android`). Its output has the same limit as for all Linux programs: today it only reaches a Mac that hosts the VM. Short game sounds (SoundPool) are opened when they are
  first played. GStreamer's code generator (orc) runs under tux on both architectures and gives
  the same samples as its C functions.

Fixes in tux that came out of this and help all Linux programs: real file locks (SQLite's WAL mode), `sigaltstack`
reporting the previous stack, CPU clocks of a single thread, and `/Applications` visible to Linux programs.

## Trust

* F-Droid's catalog: `entry.jar` must be signed with F-Droid's key (fingerprint fixed in `android/cloke_android.py`), names the
  SHA-256 of the index, and must not be older than the one already seen. The index names SHA-256 and signer of each APK.
* Every APK's own signature is checked as Android does: v3, else v2, else v1 (`android/apkfile.py`, only Python's
  standard library; RSA, RSA-PSS, ECDSA, DSA). An APK whose v2/v3 signature was stripped is refused. Unsigned ones too.
* An installed app is only replaced by one with the same signer and never by an older one. Key rotation (v3 proof of
  rotation, v3.1 blocks) is not followed: such an update is refused rather than trusted.
* **There is no sandbox.** Android's permissions are not enforced. An Android app runs like any other program of your
  user and can read your files. The App Store says so before it installs a file.
* `/TUX-android` belongs to root:staff and members of `staff` may write to it, as with `/Applications`. On a Mac shared by
  several people, one of them could therefore change the runtime that the others use.

## cloke, App Store, files

`cloke` has two backends: `fdroid` (catalog) and `android` (APK files). `install`, `list`, `update`, `remove`, `info` and `search`
work as for other software. The newest stable version whose native libraries fit the processor (or that has none) is
chosen. `cloke doctor` runs a small program in ART and reports the result. Before the runtime is installed, it checks that
the kernel can carry it and says that the first app loads it. The App Store and general searches offer F-Droid only
when that probe passes. General searches never wait for the catalog (20 MB): they use the copy that is there, and it is
renewed in the background (`cloke cache refresh`, also started by the App Store; daily with the runtime, weekly without).
`cloke update` also renews the runtime's packages and checks that ART still runs.
When the network breaks off while the runtime loads, `cloke` tries once more and then says so. An incomplete runtime (`cloke doctor` names it)
is completed by the next installation of an Android app.

Removing an app keeps its data in `~/.local/share/android_translation_layer/<package>.apk_`; `cloke` prints the path.

A system that came by file update (`clokeos-update`) has neither the patched arm64 kernel nor the folder `/TUX-android`:
`cloke doctor` says what is missing. It needs an image built with `pd26/build.sh`.

## Tested (2026-12-23)

**arm64** (VM with HVF, normal user uid 501). On a fresh image from `pd26/build.sh` (made from the finished 2026-12-17 image, so without
rebuilding the Mac frameworks) with a user from the setup assistant: `cloke doctor` before and after, double click on an APK with the
first loading of the runtime (2.5 to 5 minutes), a second installation at the same time, an installation killed and repeated, search,
`list`, `update`, `remove`, Launchpad, Dock icon, NewPipe and Apple Flinger with sound. The details of the apps (typing, clipboard, dark look,
a whole game) were tested on the working image before it.

| App | Kind | Result |
|---|---|---|
| [Currency](https://f-droid.org/packages/org.billthefarmer.currency/) 1.58 | simple, list, network | works: live rates, typing, copy and paste with ClokeOS apps |
| [NewPipe](https://f-droid.org/packages/org.schabi.newpipe/) 0.29.3 | lists, network, images | works: live list, thumbnails, dark look. Playing a video was not tested |
| [Apple Flinger](https://f-droid.org/packages/com.gitlab.ardash.appleflinger.android/) 1.6.1 | OpenGL ES game | playable with the mouse, sound works. Some letters and particles show wrong pieces of the texture |
| Compose sample, Gravity Defied, gles3jni, ATL's demo app | ATL's test set | work |

On 2026-12-31, on a 4B3 image of that day with the corrected `tux-low` and a freshly loaded runtime: Editor and Apple Flinger start (Flinger
seen up to its menu, sound not checked again), the traffic lights appear when the pointer heads for them or is near, vanish when it moves away, sideways or
out of the window, and the red one closes the app. NewPipe, Currency and Transistor were not repeated there.

With ClokeOS's additions (next section), on the arm64 VM as uid 501 on 2026-12-24:

| App | Result |
|---|---|
| [Editor](https://f-droid.org/packages/org.billthefarmer.editor/) 1.98 | works: typing over several lines, word count, save, open again, "Save as", the overflow menu, search with highlighted matches |
| [Signal Generator](https://f-droid.org/packages/org.billthefarmer.siggen/) 1.37 | starts; menu, settings page and the dark theme work (the choice is kept). Changing the wave form showed no visible effect, and the sound was not checked |
| [Transistor](https://f-droid.org/packages/org.y20k.transistor/) 4.3.11 | works: search, choosing and adding a station, logos, playing MP3 and AAC streams, switching stations, stop and play again; the list survives a restart. The large play button only works once a station was started from the list (before that the app says "Station not found."). Not tested: sleep timer, editing stations, HLS streams |

Flower finder (Google's RecyclerView sample) starts, but its list stays empty (`Resources$NotFoundException`).

### Additions to ATL (`android/api`)

ATL's framework classes have gaps that kept these apps from starting: no action bar, no settings pages, dialogs without their
own content, text fields with one line, no motion curves from resources, no selected state in lists, no single-line texts with "…",
no working `DownloadManager`, no services bound inside the app (media sessions). ClokeOS adds them without a build of ATL of its own:

- `android/api/src` holds new or replaced classes, `android/api/atl.patch` changes to ATL's own source. Both together are compiled to
  `android/clokeos-api.dex`, which is in the repository, so building an image needs no Android SDK.
- `cloke` puts this file in front of ATL's classes (`classes.dex`, ATL's own becomes `classes2.dex` in `api-impl.jar`). It only does so
  when ATL's file is exactly the build the additions were made for (SHA-256 in `clokeos-api.dex.txt`). After an ATL update that does not
  match, apps run with ATL's classes alone until the additions are built again; `cloke doctor` repairs or reports the state. An installed
  runtime takes over newer additions from a ClokeOS update with the next `cloke doctor` or app installation.
- `android/atl-native.c` has the GTK side: multi-line fields, scrolling, pop-up menus, the dark look of app themes. `android/atl-window.c`
  also lets dialogs grow with their content.

- `android/api/missing.py app.apk api-impl.jar clokeos-api.dex` lists the Android methods an app calls that do not exist here. `api-impl.jar`
  must be ATL's own from `/TUX-android`. Much of the list is for newer Android versions and is never called.

Downloads run inside the app and stop when it quits. Animated vector icons jump to their final picture. `getExternalFilesDir(type)` now
gives each type its own folder (before, all shared the app's main folder, which an app clearing its "temp" folder would have emptied);
files that an app had stored there with an earlier build stay in the main folder.

Known gaps on ClokeOS's side: no JIT (slow Java code), no sandbox, the menu bar keeps the name of the last Mac app, a
light/dark switch reaches an app when it starts (switching while it runs is not proven), camera, location, Bluetooth and
notifications are untested, one window per app.

**x86_64** (2026-12-24, VM without hardware acceleration, uid 501 in the installer's desktop session; not on a real PC): `cloke doctor`
says that ART runs; an installation cut off by a power loss was completed by running `cloke install` again; Currency shows live rates
and takes mouse and keyboard; Apple Flinger with its x86_64 library reaches its menu, with the same wrong letters as on arm64; Editor with ClokeOS's additions starts and takes text over several lines. A runtime that had lost WebKit while loading was noticed by
`cloke doctor` and completed by the next installation. Starting takes one to
three minutes under emulation. On the 4.0 build 4B3 of 2026-12-31 Transistor starts and Apple Flinger plays its button sound. Not tested on x86_64: radio stations in Transistor, game music, NewPipe, clipboard, the App Store card, and a real PC. `cloke` refuses apps that only have arm64 native code and says why; running them would need an arm64 translator.

`tux/gs.c` keeps the program's GS base across signals and `fork`. `android/test_gs.py` checks it with real `%gs` accesses, two threads and a
fast timer: no error in the x86_64 VM with an AVX processor and with one without AVX, with `tux` and `tux-low` (2026-12-24). Before
that fix, a signal that arrived while tux switched the base crashed the program. Threads that use AVX-512 are untested, QEMU cannot emulate it.
