# ClokeOS

**A Mac-like operating system on Apple's open-source XNU kernel, with its own Liquid Glass desktop. Apps from the Mac, Linux, Windows and Android run side by side.**

![The ClokeOS desktop with Fundus and the Dock](clokeos-darwin/screenshots/4.0/desktop.jpg)

### [Download ClokeOS 4.0 "Venus" beta](https://github.com/cloke-tech/ClokeOS/releases/latest)

For x86_64 PCs and virtual machines, and as an arm64 image for virtual machines on Macs with Apple silicon.

## A look around

| | |
|---|---|
| ![Settings](clokeos-darwin/screenshots/4.0/settings.jpg)<br>**Settings**, arranged like on the Mac | ![Web](clokeos-darwin/screenshots/4.0/web.jpg)<br>**Web**, the browser on WebKit |
| ![Player](clokeos-darwin/screenshots/4.0/player.jpg)<br>**Player** for movies and music | ![Control Center](clokeos-darwin/screenshots/4.0/control-center.jpg)<br>**Control Center**, here in dark mode |
| ![Launchpad](clokeos-darwin/screenshots/4.0/launchpad.jpg)<br>**Launchpad** | ![Recovery](clokeos-darwin/screenshots/4.0/recovery.jpg)<br>**Recovery** and installer |

- **Ten languages**, all regions, 80 keyboard layouts
- **Five icon styles**, light and dark, 14 wallpapers, or a Windows-like taskbar if you prefer
- **Bluetooth headphones and AirPods** with battery, noise control and spatial audio
- **Sleeps** when the lid closes, **updates** over GitHub, **recovers** from its own Recovery

## Apps from other systems

| From | Runs through | For example |
|---|---|---|
| Mac | Darling's frameworks | Cocoa and Swift apps, StuffIt Expander |
| Linux | tux, ClokeOS' Linux layer | Firefox, GTK apps, OpenGL and Vulkan |
| Windows | Raven | Steam installs and starts |
| Android | Android Translation Layer | F-Droid apps, `.apk` by double click |
| iPhone | ClokeOS' own UIKit | unencrypted `.ipa`, on arm64 |

`cloke install <name>` in the Terminal finds an app in all of these sources.

## Install

1. Download `clokeos-4.0-x86_64.img.xz` and unpack it.
2. Write it to a USB stick of 8 GB or more, for example with balenaEtcher. In a virtual machine, attach it as a disk (UEFI, 4 GB of memory).
3. Start from it with Secure Boot off and choose **Install ClokeOS**. The disk you pick is erased.

A setup assistant does the rest. 3.0 cannot be updated to 4.0, it is a new installation.

### On a Mac with Apple silicon

Unpack `clokeos-4.0-arm64.img.xz` and attach it in [UTM](https://mac.getutm.app) as a VirtIO disk of a virtualized machine: UEFI, 4 GB of memory, display `virtio-gpu-gl-pci` (the Mac's GPU then draws the desktop). It starts right into the setup assistant, nothing to install.

Web, Homebrew, Mac and Linux apps are in. Windows apps and software update are not there yet, and sound is untested. If the machine does not turn itself off after Shut Down, stop it in UTM.

## It is a beta

- Tested mostly in virtual machines, on real hardware on one notebook so far. Keep a backup.
- Graphics, Wi-Fi and Bluetooth depend on the PC. A driver that stops the start is switched off at the next one.
- AirPods were only checked against a simulated pair, and the microphone does not work yet.
- Movies are decoded in software. Updates are checked by SHA-256 but not signed yet.
- The translations have not been read by native speakers.

Something broken? [Open an issue](https://github.com/cloke-tech/ClokeOS/issues).

## Read more

[How 4.0 works and how to build it](clokeos-darwin/docs/pd26.md) · [Drivers](clokeos-darwin/docs/drivers.md) · [Android apps](clokeos-darwin/docs/android-apps.md) · [iPhone apps](clokeos-darwin/docs/ios-apps.md) · [cloke, the package manager](clokeos-darwin/docs/cloke.md) · [ClokeOS 3.0](clokeos-darwin/docs/clokeos-3.md)

ClokeOS stands on the work of others, above all [PureDarwin](https://github.com/PureDarwin/PureDarwin), [Darling](https://github.com/darlinghq/darling), [Raven](https://github.com/mirkobrombin/raven) and WebKit. Wallpapers by [Pixel Makes Art](https://www.instagram.com/pixelmakesart), used with permission. [All credits and licenses](clokeos-darwin/docs/credits.md)
