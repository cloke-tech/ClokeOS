# ClokeOS compositor

PureDarwin's Wayland compositor (`neuswc` with the `pdwm` manager, MIT) and its renderer `neuwld` (MIT), forked for
ClokeOS. `build.sh` builds `/bin/neuswc` on a Mac with Apple clang against headers and libraries taken from the
PureDarwin 26.5 image (`~/ClokeOS-work/pd26/sysroot`), pixman from the Raven sysroot and a host `wayland-scanner`
built from PD's vendored Wayland. `pd26/build.sh` puts the result into the image. `CLOKEOS_PD26=<folder>` uses another
work folder (it needs `sysroot`, `pd` and `build/{host,cross.ini}`), so two checkouts do not overwrite each other's build.

**Base: PureDarwin `88547f14`** (`src/ThirdParty/{neuswc,neuwld}`, `src/Userspace/Argon/pdwm`), merged on 2026-12-23; before that
`4edd63a`. To move on, merge three ways (old base, new base, this folder), `pdwm.c` included.

ClokeOS changes:

- `neuwld/renderer.c`, `neuwld/gl.c`: Liquid Glass after the background blur (saturation 1.45, inner light rim, refraction band at
  the edge of rounded glass areas), on the processor and with OpenGL. `CLOKE_GLASS=0` in the compositor's environment turns it off.
- `pdwm.c`: publishes the focused window's geometry, pid and title bar colour over notify(3) (`com.clokeos.focus.geometry`,
  `com.clokeos.focus.pid`, `com.clokeos.focus.titlecolor`, `com.clokeos.compositor`) for the menu bar's NT mode.
- `libswc/fb_darwin.c`, `fb.c`, `screen.c`, `output.c`, `output_management.c`: waits for the graphics driver the kernel expects, moves from the firmware's
  framebuffer to the driver's while the session runs, and composites with the processor on a careful start
  (`docs/drivers.md`).
- `libswc/clipboard.c`, `data.c`, `data_device.c`: the clipboard outlives the program that filled it; drag and drop between Fundus
  and Linux programs.
- `libswc/keyboard.c`, `linux_client.c`: Cmd works as Ctrl in Linux programs.
- `libswc/viewporter.c`, `xdg_shell.c`, `kde_decoration.c`: what Xwayland (through xwayland-satellite), GTK and
  Qt programs need, title bars drawn by `pddecor`.
