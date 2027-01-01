# Drivers: kernel, graphics, Wi-Fi (PureDarwin 26.5 base, x86_64)

How ClokeOS builds the kernel and its loadable drivers, what it changes in PureDarwin's, how a start survives a driver that
does not work, and how the optional NVIDIA driver gets in. State of 2026-12-23.

**Not tested on real hardware yet:** Intel graphics (`i915`), Realtek Wi-Fi with the fixes below and NVIDIA. Everything marked
"VM" ran in QEMU, which has none of these devices.

## What comes from where

| Part | Built by | Ends up in the image as |
|---|---|---|
| Boot kernel collection and auxiliary kernel collection | `pd26/kernel.sh`: PureDarwin's Nix recipe on commit `5ee7658a` (2026-12-30) with ClokeOS's patches | `EFI/BOOT/kernel` on the EFI partition, `/Library/KernelCollections/AuxiliaryKernelExtensions.kc` |
| `cloke-drivers`, `cloke-bootargs`, `cloke-unzstd` | `pd26/drivers/build.sh`, Apple clang | `/usr/libexec` |
| `cloke-graphics` (Python) | as is | `/usr/bin` |
| `cloke-nvml` (a small Linux program) | `pd26/drivers/build.sh`, clang and `ld.lld` for Linux | `/usr/libexec` |
| `elftrans`, `elfaot`, glibc | `pd26/drivers/parts.nix`, PureDarwin's and nixpkgs' recipes | `/usr/bin`, `/lib64`, `/lib/x86_64-linux-gnu` |
| Firmware for Realtek, Intel and Ralink Wi-Fi and for Radeon cards | `pd26/drivers/parts.nix` | `/Library/Firmware`; the base image has none of it, and no Wi-Fi driver finds a network without it |

`pd26/release.sh` runs all of it. The result of `parts.nix` is kept per commit and recipe in `~/ClokeOS-work/out/pd26-parts`.

### The two kernel collections are a pair

The auxiliary collection is linked against one boot collection and carries its id (`_BootKCID`). With any other boot kernel
the system starts, but **no driver from the auxiliary collection loads**: no `i915`, `amdgpu`, `nouveau`, `radeon`, no Intel
Wi-Fi. That is what 4.0 alpha 1 got wrong: it shipped its own kernel next to PureDarwin's auxiliary collection. `kernel.sh`
therefore always writes both files (`<out>` and `<out>.aux.kc`), `build.sh` takes both through `CLOKEOS_KERNEL`, and an update
replaces both (see "Updates").

## Nix VM

PureDarwin's kernel recipe needs Linux. `pd26/nix.sh` drives a Lima VM named `pdnix` (`CLOKEOS_NIX_VM`), starts it when needed
and leaves it running; `limactl stop pdnix` ends it. Set up once:

    limactl start --name=pdnix --cpus=8 --memory=14 --disk=75 \
      --set='.vmType = "vz" | .vmOpts.vz.rosetta = {"enabled": true, "binfmt": true}' template:ubuntu
    limactl shell pdnix        # then install Nix (multi-user) inside

`/etc/nix/nix.custom.conf` in the VM (or `nix.conf`), then restart `nix-daemon`:

    experimental-features = nix-command flakes
    extra-platforms = x86_64-linux
    extra-sandbox-paths = /mnt/lima-rosetta
    extra-substituters = https://hydra.lab004.dev
    extra-trusted-public-keys = hydra.lab004.dev-1:gPXVaEarmWgIFDuqmpf+9gXetBCC9jxzkZg+CZ8cC+M=

The last two lines are PureDarwin's own build cache. With it a kernel build compiles only what the patches touch. The checkout
(`~/pd-main` in the VM) is reset to the commit on every build, so changes belong into `pd26/kernel/*.patch` or
`pd26/wifi-fixes.py`, not into the VM.

    pd26/kernel.sh                       # kernel and auxiliary collection
    CLOKEOS_WIFI_DEBUG=1 pd26/kernel.sh  # the same with Wi-Fi diagnostics, for test sticks only

## Changes to PureDarwin's kernel drivers

`pd26/kernel-tree.sh` applies them to a clean checkout:

* `ahci-signature.patch`: SATA disks the firmware did not touch while starting.
* `pdacpi-i2c-pci.patch`: Intel LPSS I2C controllers that are PCI devices, so the HP 15s touchpad is found.
* `upstream/*.patch`: later fixes of PureDarwin, unchanged. The folder exists only while the commit above lacks something we need;
  at `5ee7658a` nothing is missing.
* `pdacpi-power.patch`: idle with MWAIT, hardware P-states, the lid, residency counters (`machdep.power.*`).
* `wakeups.patch`: fewer wakeups while idle, none that could be avoided while asleep (`pd26.md`, "Sleep, lid and idle"): USB and
  serial backstops, the touchpad's polling and its sleep mode, the headphone jack.
* `iogopfb-handover.patch`: the framebuffer of the firmware says which driver is expected to take over (`PDDRMExpected`), and
  takes NVIDIA's driver into account.
* `pddrm-hdr.patch`: HDR10 for the displays of the DRM drivers (`pd26.md`, "Color, calibration and HDR"). The compositor's connection gets one more
  method (16): brightest point, brightest frame and black, and from then on a pair of 10 bit buffers, ST 2084 and BT.2020. Mode changes, another monitor and the
  end of the connection go back to 8 bits by themselves. `PDDisplayHDR` in the I/O registry is there while display, connector and plane can do it. The hardware
  cursor is refused in HDR, its pixels would be read as far too bright. Compiled for all five drivers, not tried on hardware yet.
* `optical/` and `usb-optical.patch`: CD, DVD, HD DVD and Blu-ray drives on USB. PureDarwin treats every USB storage device as a disk; the patch asks what it
  is, and `ClokeOptical` takes the drives: tray, eject button, kind of disc, table of contents, sector sizes (2048, and 2352 for audio), the `DKIOCCD…`
  calls of macOS. `optical/optical.py <checkout> [--test]` adds it to a checkout; `--test` also builds a drive that exists only in memory and takes
  images (`optical/test`), for VMs only, never for a release. Not covered: drives on SATA. Tried with QEMU's drive, not with a real one yet.
* `pdnvloader-rtx.patch`: NVIDIA's driver is an option (below), and Turing, Ampere and Ada cards run without GSP firmware.
* `wifi-fixes.py`: Realtek `rtw88`. On the HP 15s (RTL8821CE) the radio received during a scan and went silent after the
  authentication frame. Cause: PureDarwin's sx(9) ignored `SX_RECURSE`, and rtw88 takes the lock of the interface list twice
  on the first frame from its own access point, so the thread that fetches the frames locked itself out. Joining a network
  with the fix is not confirmed on hardware yet. The older work from the search stays in: the antenna for Wi-Fi alone, no
  PCIe L1, no idle power saving, polling for frames an interrupt missed.

Two patches of 4.0 Beta 2 are gone, PureDarwin does both itself now: waiting for keyboard and mouse with `select` and `kqueue`, and
switching displays off and dimming them. The latter is a new interface, the IOService class `PDDisplayPanel` with one entry per
panel (`PanelPriority`, `PanelLevel`, `PanelRange`, `PanelOn`; user client type 0, selector 0 sets the level, 1 the power).
`pd26/include/clokepanel.h` is our side of it, for Settings, `cloke-powerd` and the menu bar. The brightness keys work in the kernel;
the menu bar shows the new level (`MenuBar/LevelHUD.m`), and Control Center has a slider when there is a panel to dim. VMs have
none, so slider and display were checked with a simulated panel only.

**Known fault in 4.0 Beta 2:** a kernel panic (page fault at address 0x14e) while starting on computers with a Realtek RTL8821CE.
`rtw_pci_probe` asked the PCI bridge above the card for its vendor, and PureDarwin finds no bridge for this card. PureDarwin has
fixed it since. With Beta 2, the start after a panic works because `cloke-drivers` then leaves the extra drivers out; the boot
argument `-noaux` does the same by hand.

## From the firmware's picture to the driver's

The firmware's framebuffer (`IOGOPFramebuffer`) shows the picture until a graphics driver publishes its own. The compositor
used to keep writing into the old one, which means a black screen as soon as the driver switches the display. Now `neuswc`

* waits up to 40 seconds for a driver that the kernel expects, as long as nothing says it gave up,
* moves to the driver's framebuffer when that appears later, without ending the session,
* composites with OpenGL once there is a GPU (Mesa in the base image has `iris`, `crocus`, `radeonsi` and `nouveau`), and with
  the processor otherwise.

Tested in a VM: the wait, the move, and compositing with OpenGL on `llvmpipe` (`NEUSWC_ENV="ARGON_GPU=soft"` in
`/etc/neuswc.env`).

## The driver guard

`cloke-drivers boot` (LaunchDaemon `org.puredarwin.pdkext`) loads the auxiliary collection and remembers in
`/var/db/clokeos-drivers` how that went, per computer, graphics cards and kernel. Before loading it writes "loading" to the
disk; a desktop that stands for two minutes turns it into "ok". If a start finds "loading", the last one did not come through:

1. the next start leaves the drivers out,
2. the one after that tries them once more, **carefully**: `neuswc` composites with the processor, so a GPU that hangs while
   rendering still gives a picture. If this works it stays that way,
3. if it fails too, the drivers stay off until `cloke-drivers retry`, a new kernel or another graphics card.

Switching the computer off by hand within the first two minutes counts as a failure as well: that is what people do in front of
a black screen. The boot argument `-noaux` starts without the drivers and without changing what is remembered. System Settings →
Graphics shows the state and has "Try Again". Tested in a VM through hard power cuts, clean shutdowns and good starts.

## NVIDIA (optional)

Without the option an NVIDIA card runs with `nouveau` or on the firmware's picture. System Settings → Graphics, or
`cloke-graphics`, installs NVIDIA's driver 580.196.07:

    cloke-graphics nvidia download                    # from NVIDIA's server, checked against a fixed SHA-256
    cloke-graphics nvidia licence
    cloke-graphics nvidia install --accept-licence    # used from the next start (boot argument pdnv)
    cloke-graphics nvidia remove

ClokeOS does not contain or distribute any file of NVIDIA's driver. The package is downloaded by the person who wants it, whose
decision the licence is, and stays unmodified. PureDarwin's `PDNVLoader` in the boot kernel loads it; Linux programs such as
`nvidia-smi` run through PureDarwin's `elftrans`.

| Cards | Boot argument | State |
|---|---|---|
| Maxwell, Pascal, Volta (GTX 750 to Titan V) | `pdnv=1` | as in PureDarwin's own NVIDIA image |
| Turing, Ampere, Ada (GTX 16, RTX 20, 30, 40) | `pdnv=2` | **experimental**, without GSP firmware (`NVreg_EnableGpuFirmware=0`); never ran on a card |
| Kepler and older, Blackwell (RTX 50) | none | not supported by this driver generation, or only with the open kernel modules |

`cloke-graphics status` names the card and what it can use.

### Performance mode

`cloke-graphics perf performance` uses NVIDIA's documented management library (NVML) through `cloke-nvml`: persistence mode, the
highest power limit the card allows and, where the card offers it, clock offsets chosen by the user. The settings are lost at
every start, so the guard sets them again after a start that came through, with its own crash record.

The idea came from [NVDRIVER](https://github.com/nvdriver/nvdriver). Its widely quoted gains come mostly from overclocking a
Tesla V100's memory beyond what NVIDIA's driver permits. ClokeOS does not take that part: NVIDIA's licence forbids working around
technical limits, and it would only concern few cards.

## Updates

`clokeos-update` downloads into a `.part` file, reports its progress to Settings and continues where an earlier download stopped. The
file only gets its name when its checksum is right; if it is wrong, the download starts once more from the beginning. An update that
is interrupted three times while it is applied is dropped, and the old system stays.

The archive holds every file the image build writes into PureDarwin's system (`inject.sh` keeps the list in
`CLOKEOS_INJECT_LIST`), except settings the installed system may have changed. It adds and replaces files, it never deletes one, and
it does not carry PureDarwin's own files: a newer base image means a new installation or an image update through Recovery.

At the next start `clokeos-update boot` unpacks everything beside the old files as `<name>.clokeos-new` and renames it afterwards.
Power loss while unpacking leaves the old system as it was; power loss while renaming is finished by the next start. The archive is
only taken from a folder that root or an administrator owns, since `/var/tmp` is open to everyone.

Kernel and auxiliary collection travel in it as `/usr/standalone/ClokeOS/{kernel,aux.kc}`. After the files, `cloke-bootargs kernel`
writes the kernel beside `boot-args.txt` on this system's EFI partition (only where `ext4-uuid` names this system), then the
auxiliary collection goes in place and the computer restarts. If the kernel cannot be written, the old pair stays.

`/etc/clokeos-release` has a `BUILD` (4A2, 4A10, 4B1, …), and so has the manifest. `clokeos-update` compares it when the versions are
equal. `CLOKEOS_BUILD` sets it for `release.sh` and has to go up with every published build.

## Boot arguments

| Argument | Meaning |
|---|---|
| `-noaux` | safe start without the auxiliary drivers |
| `pdnv=0`, `1`, `2` | NVIDIA's driver off, for Maxwell to Volta, also for RTX cards |
| `pdnouveau=1`, `2` | `nouveau` up to Volta (default), also for newer cards |
| `pdi915=0` | leave Intel graphics on the firmware's picture |

`cloke-bootargs show`, `edit +name=value -name` changes the line of the running system.

## Test stick

`pd26/Installer/{clokeos-diag,save-log,org.clokeos.diag.plist}` are for a test stick only and never part of a release. They write
kernel log, guard state, graphics and Wi-Fi state to `start<n>-1.txt` and `start<n>-2.txt` on the stick's EFI partition, several
times per start, so that a black screen leaves a trace too. They also try to join a network with a wrong password on purpose, which
shows how far authentication, association and key exchange get.
