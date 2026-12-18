# ClokeOS compositor

PureDarwin's Wayland compositor (`neuswc` with the `pdwm` manager, MIT) and its renderer `neuwld` (MIT), forked for
ClokeOS. `build.sh` builds `/bin/neuswc` on a Mac with Apple clang against headers and libraries taken from the
PureDarwin 26.5 image (`~/ClokeOS-work/pd26/sysroot`), pixman from the Raven sysroot and a host `wayland-scanner`
built from PD's vendored Wayland. `pd26/build.sh` puts the result into the image.

ClokeOS changes:

- `neuwld/renderer.c`: Liquid Glass after the background blur (saturation 1.45, inner light rim, refraction band at the edge of
  rounded glass areas). `CLOKE_GLASS=0` in the compositor's environment turns it off.
- `pdwm.c`: publishes the focused window's geometry and pid over notify(3) (`com.clokeos.focus.geometry`,
  `com.clokeos.focus.pid`, `com.clokeos.compositor`) for the menu bar's NT mode.
