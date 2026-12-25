# pdbluetoothd for ClokeOS

PureDarwin's Bluetooth daemon (`src/Userspace/pdbluetoothd`, commit 88547f14, MPL-2.0 OR BSD-2-Clause) runs Apache NimBLE for
Bluetooth LE keyboards and mice. ClokeOS adds a host for classic Bluetooth in the same process: headphones, their buttons and
volume, and what AirPods report and accept.

| File | What it does |
| --- | --- |
| `hci_mux.c` | One controller, two hosts: one command at a time, events and data go to the host they belong to |
| `cgap.c` | Inquiry, pairing, link keys, encryption, reconnecting |
| `l2cap.c`, `sdp.c` | Channels and the service directory |
| `avdtp.c`, `sbc.c` | A2DP source with an SBC encoder of its own |
| `avrcp.c` | Buttons and absolute volume |
| `aap.c` | AirPods: battery, noise control, ear detection, head movement |
| `spatial.c` | Two virtual loudspeakers in a room, fixed or following the head |
| `audio.c` | The headphones as an output of `coreaudiod` (`../coreaudiod`) |
| `api.c` | State and commands for Settings, Control Center and the menu bar (JSON lines on `/var/run/clokeos-bluetooth`) |
| `realtek.c` | Firmware for Realtek's chips (`/Library/Firmware/rtl_bt` or `/usr/share/firmware/rtl_bt`) and the antenna they share with Wi-Fi |
| `snoop.c` | Capture in btsnoop format, keys blanked (`pdbluetoothd -b FILE`) |

What is known about the AirPods protocol comes from the description in [librepods](https://github.com/librepods-org/librepods); the
code here is written from scratch and does not pretend to be an Apple device.

`test/all.sh DIR` builds the daemon for the Mac with the address and undefined-behaviour sanitizers and runs it against a simulated
controller and headphones (`test/sim.py`); needs Python 3 and ffmpeg, which decodes the sound independently. `test/live.py` offers the
same simulated devices to a virtual machine: `pdbluetoothd -H tcp:10.0.2.2:PORT` there uses them instead of a USB controller.
`fetch.sh` gets NimBLE and Mbed TLS at the commits PureDarwin pins, `build.sh DIR` builds.
