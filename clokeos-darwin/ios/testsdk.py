#!/usr/bin/env python3
"""Baut auf dem Mac einen Behelfs-Sysroot, mit dem clang Mach-O-Dateien für die Plattform iOS (arm64) linkt.

    ios/testsdk.py <ziel-ordner>

Für die Test-Apps in ios/ genügt das; das echte iOS-SDK steckt nur in Xcode und wird weder gebraucht noch geladen. Die Header
sind Links in das macOS-SDK der Command Line Tools (UIKit usw. aus dessen Mac-Catalyst-Teil System/iOSSupport), die
.tbd-Listen werden umgeschrieben: Ziel arm64-ios und flache Pfade ohne Versions/, wie sie iOS-Programme erwarten.
Das Ergebnis enthält Teile von Apples SDK: es bleibt auf diesem Mac und kommt weder ins Repo noch ins Image."""
import os, re, shutil, subprocess, sys

dst = os.path.abspath(sys.argv[1])
sdk = os.path.realpath(subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip())
cat = os.path.join(sdk, "System/iOSSupport")
fwdir = "System/Library/Frameworks"
subdir = "System/Library/SubFrameworks"   # UIUtilities (Teile von UIKit seit 26)


def tbd(src, out):
    s = open(src, encoding="utf-8").read()
    if "arm64e-maccatalyst" not in s:   # nur für macOS: trotzdem anbieten, zum Beispiel libz
        s = s.replace("arm64e-macos", "arm64-ios")
    s = s.replace("arm64e-maccatalyst", "arm64-ios")
    s = s.replace("/System/iOSSupport", "")
    s = re.sub(r"(\.framework)/Versions/\w+/", r"\1/", s)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        f.write(s)


shutil.rmtree(dst, ignore_errors=True)
os.makedirs(os.path.join(dst, "usr/lib"))
os.symlink(os.path.join(sdk, "usr/include"), os.path.join(dst, "usr/include"))
for f in os.listdir(os.path.join(sdk, "usr/lib")):
    if f.endswith(".tbd"):
        tbd(os.path.join(sdk, "usr/lib", f), os.path.join(dst, "usr/lib", f))
for root, sub in ((sdk, fwdir), (cat, fwdir), (sdk, subdir), (cat, subdir)):   # Catalyst-Fassungen gehen vor
    base = os.path.join(root, sub)
    for fw in sorted(os.listdir(base)) if os.path.isdir(base) else []:
        name = fw[:-len(".framework")]
        t = os.path.join(base, fw, name + ".tbd")
        if not fw.endswith(".framework") or not (os.path.exists(t) or os.path.exists(os.path.join(base, fw, "Headers"))):
            continue
        d = os.path.join(dst, fwdir, fw)   # auch SubFrameworks: clang findet sie dort ohne weitere Suchpfade
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)
        for h in ("Headers", "Modules"):
            if os.path.exists(os.path.join(base, fw, h)):
                os.symlink(os.path.realpath(os.path.join(base, fw, h)), os.path.join(d, h))
        if os.path.exists(t):   # CoreAudioTypes besteht nur aus Headern
            tbd(t, os.path.join(d, name + ".tbd"))
print(dst)
