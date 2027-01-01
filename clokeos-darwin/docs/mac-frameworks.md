# Mac frameworks on ClokeOS: how they behave and why

`macapps/` builds Foundation, AppKit, CoreData and friends from Darling's sources plus our own files. This page is the map: which file does what,
and which behaviour was measured on a Mac before it was written. Logic Pro 12 (arm64) is the largest test; the rounds that led here are in
[logic-launch.md](logic-launch.md), the base system in [pd26.md](pd26.md), sound in [audio-stack.md](audio-stack.md).

## How code gets in

* **Patches:** `patches/<repo>/<path>.sed` is applied to a copy of the file with `sed -E` at build time. The downloaded sources stay untouched.
* **Own files** next to the build scripts. Categories replace Darling's main methods; sources that are empty shells upstream are left out of the
  file list (`appkit.sh`, `foundation.sh`).
* **AppCompat:** `/Library/ClokeOS/AppCompat/<bundle id>.plist` holds environment and libraries for one program (`com.apple.logic10.plist`).
* **Stubs** for closed Apple frameworks come from `stubgen/`. `overrides/<Name>.c` holds the parts with real behaviour; `// provides:` lists the
  symbols the generator must not stub, `// reexport: AppKit` passes on a framework we build ourselves.
* A Swift symbol no library has becomes a trap in `/usr/lib/sov/<n>.dylib`; the name is in the crash report.
* An unknown selector does not end the program. It is logged as `[clokeos-lenient] -[Class selector]` in `~/Library/Logs/ClokeOS/<App>.log`.
* WS (Wayland) and X11 backends are both loaded in every process, so a hook in a backend must chain and must not run twice.

## Foundation and CoreFoundation

| File | Content |
|---|---|
| `cfurlprops.m` | resource values of URLs, packages, `CFURLEnumerator` |
| `cfcache.m` | `NSCache` |
| `fndcopy.m`, `fndfiles.m` | copy, move, replace, directory enumeration, volumes, display names |
| `fnddirs.m` | search paths for all domains, `URLForDirectory:`, item replacement folders |
| `fndundo.m`, `fnddates.m`, `fndlayout.m` | undo manager, dates, attributed string helpers |

* **NSCache** without a limit never throws anything away. Over a limit the least recently used entry goes first and entries used more than once stay
  longer; the delegate is told, then discardable content gets `discardContentIfPossible`. Darling asked *every* discardable object to discard itself on
  *each* insertion, so Logic's mixer lost each part right after drawing it. One known difference: with a count limit of 1 Apple also drops the entry just added.
* **`FSFindFolder`/`FSPathMakeRef`** called `CFURLGetFSRef`, which called them back until the stack was full. A guard per thread stops that.
* **Archives:** secure unarchiving is implemented, and private classes are written under the names Apple uses.

## CoreData (`coredata/`)

Own implementation on SQLite: model from `.mom`, fetch requests with predicates, relationships, faults. `CLOKE_COREDATA_SQL=1` logs the
statements. Apple's stores can be read (Logic's sound library). Stores written by us are not accepted by Apple's CoreData.

## AppKit

* **Views and layout:** Auto Layout with its own solver (`autolayout.m`, `alsolver.c`), stack, grid, collection and view based table views,
  storyboards, split view controllers. Intrinsic sizes, default font sizes and hugging were measured on a Mac.
* **Layers** (`softlayers.m`): `CALayer` trees are painted by the view that owns them; there is no render server. A changed layer marks its view through
  `NSView`'s own `setNeedsDisplay:`, never through an override: on a Mac a view does not hear about layer changes. Logic's mixer marks all its parts
  as outdated in that override, and since drawing changes layers it never finished. Setting an equal value does nothing.
* **Look** (`glass.m`, `popup.m`, `menus.m`, `toolbar.m`, `modernviews.m`): Liquid Glass controls with the accent colour, light and dark. Default buttons
  answer Return, key equivalents follow the key window, `flagsChanged` is sent.
* **Rounded buttons** are drawn at every height with the Mac's measurements: the body is 24, 20 or 16 points high and centred in the frame. Programs
  built with an older SDK get the older, narrower body.
* **Other scripts** (`fontnames.m`, `NSBidiHelper.m.sed`, `ctline.m`): fontconfig picks a substitute font for characters the chosen font lacks, with the
  same weight. Chinese characters and kana follow the preferred languages (simplified Chinese forms if none is Chinese, Japanese or Korean, as on
  macOS), Hangul uses the Korean font. Hebrew and Arabic run from right to left, Arabic letters are joined, in text fields and in CoreText lines.
  Brackets are paired. Glyph order matches Apple's CoreText for 16 sample lines, except that the ligature lam-alef keeps an empty second glyph.
* **Hindi, Thai, emoji** (`clusterglyphs.c`, `clusters.m`): HarfBuzz from the base image shapes them. The text system expects one glyph per 16-bit
  character, so each group of characters becomes one virtual glyph (numbers from 0xC000) that knows its parts, positions and width; the group's other
  characters get an empty glyph. Emoji sequences (families, flags, skin tones, keycaps) are one character for the caret, selection and delete; compared
  with macOS, two differences: a click inside an emoji puts the caret behind it (macOS: before it), and forward delete takes a Hindi conjunct with its
  vowel at once (macOS: in two steps). Backspace is bound as 0x7F, the code macOS sends. Emoji are drawn in colour from `/Library/ClokeOS/Emoji/ClokeOSEmoji.ttf`, which `macapps/emoji/glass.py` makes from Noto Color Emoji
  (glossy glass look, details unchanged); layout uses the one-colour Noto Emoji, which also shows when a picture is missing. Only Mac programs draw
  them: the base image's FreeType cannot read PNG. Not done: line breaks inside Thai text, which has no spaces, and glyph outlines
  (`CTFontCreatePathForGlyph`) of such groups. The fonts Noto Sans Thai and Noto Sans Devanagari are added by `pd26/build.sh`. The Unicode tables come from Darling's `UNIDATA` at build time (`macapps/bididata.py`).
* **Sheets, alerts, popovers** (`sheets.m`, `alert.m`): the parent is dimmed. `documents.m` has the save question and hides known extensions.
* **Clip views** drop their cached transform when the document view changes. Otherwise a second column in a browser was drawn upside down.
* **Images** are looked up in the program's own bundle only.
* **Menu bar:** the bridge sends settled menus only, so opening a project does not flood the bar.

## Metal without a GPU (`swmetal.m`)

The virtual machine has no Metal device. `swmetal.m` implements device, buffers, textures, command encoding, `MTKView` and a rasteriser on the CPU.
Shaders in a program are LLVM bitcode, which nothing here can compile; each supported one is written again in C and found **by name** in `shaders[]`.
If one is missing, `newFunctionWithName:` returns nil, prints `[clokeos-metal] Shader fehlt: …`, and the program takes its fallback.
`MTLCreateSystemDefaultDevice` therefore still returns nil. Only `CGDirectDisplayCopyCurrentMetalDevice` hands out the device; Logic draws its playhead
with it. `CVDisplayLink` is a thread that calls back 60 times a second.

Not there: depth, multisampling, compute, mipmaps.

## Sound

Without a sound card `CoreAudio.c` looks for `tools/audio_sink.py` on the VM host (`CLOKEOS_VM_AUDIO=1 ./run.sh`); otherwise a silent device keeps time, so
transport and meters work. `CLOKE_CA_PORT`, `CLOKE_CA_DEVICE=<file>` (WAV), `CLOKE_CA_STATS=1` and `CLOKE_CA_TRACE=1` help with tests.

**Logic's sounds** are not part of ClokeOS. Copy your own `~/Music/Logic Pro Library.bundle` from the Mac to `~/Music`; the library then lists the
patches it finds there, and samples load. Downloading content inside Logic has not been tried.

## Open

* `imp_implementationWithBlock` aborts on PD 26.5 (its trampolines need executable memory); `objc_claimAutoreleasedReturnValue` is missing in libobjc.
* SwiftUI, Charts and RealityKit are stubs.
* Text is 3 to 10 % wider than on a Mac, since the system font is Inter.
* After many hard kills of programs the compositor stops mapping windows until it restarts.
* No HD audio driver in the arm64 kernel collection.

## Administrator rights

When a program wants to change something only root may change, the system asks for an administrator's name and password, as
macOS does. The pieces are in `pd26/admin`:

- `pdauthd` (root, a fork of PureDarwin's) decides. It knows from the kernel which program asks and keeps a grant for five minutes.
- `SecurityAgent` shows the dialog. It runs in an account of its own, so the program that asks never sees the password.
- `security_authtrampoline` (setuid root) runs one program for a grant that `pdauthd` confirms.

Programs reach it through `AuthorizationCopyRights`, through `-[NSWorkspace requestAuthorizationOfType:completionHandler:]` and
`+[NSFileManager fileManagerWithAuthorization:]` (`macapps/appkit/authorization.m`), and ClokeOS' own programs through
`pd26/admin/CLAdmin.h`. `AuthorizationExecuteWithPrivileges`, deprecated since 10.7, is still refused.

The dialog guards against accidents and against programs that play by the rules. It is not a wall yet: members of `admin` can
still use `sudo` without a password.
