#!/usr/bin/env python3
"""UTM-VM aus einem arm64-Abbild bauen: utm.py <clokeos-…-arm64.img> <ausgabe.utm> [GB]

Vergrößert eine Kopie des Abbilds (GPT, ext4) auf die gewünschte Plattengröße und legt sie als qcow2 mit passender config.plist ab.
Braucht e2fsprogs und qemu aus Homebrew."""
import os, plistlib, random, shutil, struct, subprocess, sys, uuid, zlib

def grow(path, size, write_it):
    """letzte Partition bis ans Ende der Platte (size Byte) rechnen; liefert (Start, Länge) in Byte. write_it schreibt beide GPT-Köpfe neu"""
    if write_it:
        os.truncate(path, size)
    with open(path, 'r+b') as f:
        f.seek(512)
        head = bytearray(f.read(512))
        assert head[:8] == b'EFI PART'
        hsize, = struct.unpack_from('<I', head, 12)
        table, count, esize = struct.unpack_from('<QII', head, 72)
        f.seek(table * 512)
        ent = bytearray(f.read(count * esize))
        used = [i for i in range(count) if any(ent[i * esize:i * esize + 16])]
        last = max(used, key=lambda i: struct.unpack_from('<Q', ent, i * esize + 40)[0])
        start, = struct.unpack_from('<Q', ent, last * esize + 32)
        end_lba = size // 512 - 1
        tsize = (count * esize + 511) // 512
        end = (end_lba - tsize - 1) // 2048 * 2048 - 1
        struct.pack_into('<Q', ent, last * esize + 40, end)
        def write(my, other, entries):
            struct.pack_into('<QQ', head, 24, my, other)
            struct.pack_into('<Q', head, 48, end_lba - tsize - 1)
            struct.pack_into('<Q', head, 72, entries)
            struct.pack_into('<I', head, 88, zlib.crc32(bytes(ent)))
            struct.pack_into('<I', head, 16, 0)
            struct.pack_into('<I', head, 16, zlib.crc32(bytes(head[:hsize])))
            f.seek(entries * 512); f.write(ent)
            f.seek(my * 512); f.write(head)
        if write_it:
            write(1, end_lba, table)
            write(end_lba, 1, end_lba - tsize)
            f.seek(446 + 12); f.write(struct.pack('<I', min(end_lba, 0xffffffff)))     # Schutz-MBR
    return start * 512, (end + 1 - start) * 512

def tool(name):
    for d in ('/opt/homebrew/opt/e2fsprogs/sbin', '/usr/local/opt/e2fsprogs/sbin', '/opt/homebrew/bin', '/usr/local/bin'):
        if os.access(os.path.join(d, name), os.X_OK):
            return os.path.join(d, name)
    sys.exit(name + ' fehlt (brew install e2fsprogs qemu)')

def main():
    img, out = sys.argv[1:3]
    gb = int(sys.argv[3]) if len(sys.argv) > 3 else 32
    data, disk, icon = os.path.join(out, 'Data'), str(uuid.uuid4()).upper(), 'clokeos.png'
    if os.path.exists(out):
        sys.exit(out + ' gibt es schon')
    os.makedirs(data)
    raw = os.path.join(data, 'raw.img')
    if subprocess.run(['cp', '-c', img, raw], stderr=subprocess.DEVNULL).returncode:
        shutil.copyfile(img, raw)
    off, length = grow(raw, gb << 30, False)
    fs = '%s?offset=%d' % (raw, off)
    r = subprocess.run([tool('e2fsck'), '-f', '-p', fs], capture_output=True, text=True)
    if r.returncode > 1:
        sys.exit('e2fsck: ' + r.stdout + r.stderr)
    # resize2fs kürzt eine größere Datei am Ende auf die Größe des Dateisystems, ohne den Versatz zu beachten: vorher genau so lang
    # machen, dann bleibt alles stehen, und die Partitionstabelle erst danach schreiben
    os.truncate(raw, length)
    subprocess.run([tool('resize2fs'), fs, str(length // 4096)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    grow(raw, gb << 30, True)
    r = subprocess.run([tool('e2fsck'), '-f', '-n', fs], capture_output=True, text=True)
    print(r.stdout.strip().split('\n')[-1])
    if r.returncode:
        sys.exit('e2fsck nach dem Vergrößern: ' + r.stdout + r.stderr)
    subprocess.run([tool('qemu-img'), 'convert', '-f', 'raw', '-O', 'qcow2', raw, os.path.join(data, disk + '.qcow2')], check=True)
    os.remove(raw)
    pic = os.environ.get('CLOKEOS_ICON', os.path.expanduser('~/ClokeOS-work/stage/icons/apps/installer.png'))
    if os.path.exists(pic):
        shutil.copyfile(pic, os.path.join(data, icon))
    else:
        icon = None
    mac = [0x52, 0x54, 0x00] + [random.randrange(256) for _ in range(3)]
    config = {
        'Backend': 'QEMU', 'ConfigurationVersion': 4,
        'Information': {'Name': 'ClokeOS 4.0', 'Icon': icon or 'linux', 'IconCustom': bool(icon), 'UUID': str(uuid.uuid4()).upper(),
                        'Notes': 'ClokeOS 4.0 Venus (arm64). Shut down from the ClokeOS menu, then stop the machine in UTM.'},
        'System': {'Architecture': 'aarch64', 'Target': 'virt', 'CPU': 'default', 'CPUCount': 4, 'CPUFlagsAdd': [], 'CPUFlagsRemove': [],
                   'ForceMulticore': False, 'JITCacheSize': 0, 'MemorySize': 4096},
        # wie run.sh: virtio-gpu, virtio-blk, virtio-net; mit GL zeichnet die Grafikkarte des Mac den Schreibtisch, ohne rechnet es die CPU der VM
        'QEMU': {'Hypervisor': True, 'UEFIBoot': True, 'AdditionalArguments': [], 'BalloonDevice': False,
                 'DebugLog': False, 'PS2Controller': False, 'RNGDevice': False, 'RTCLocalTime': False, 'TPMDevice': False, 'TSO': False},
        'Display': [{'Hardware': 'virtio-gpu-gl-pci', 'DynamicResolution': False, 'NativeResolution': False, 'DownscalingFilter': 'Linear',
                     'UpscalingFilter': 'Linear'}],
        'Drive': [{'Identifier': disk, 'ImageName': disk + '.qcow2', 'ImageType': 'Disk', 'Interface': 'VirtIO', 'InterfaceVersion': 1, 'ReadOnly': False}],
        'Input': {'MaximumUsbShare': 3, 'UsbBusSupport': '3.0', 'UsbSharing': False},
        'Network': [{'Hardware': 'virtio-net-pci', 'IsolateFromHost': False, 'MacAddress': ':'.join('%02X' % b for b in mac), 'Mode': 'Emulated',
                     'PortForward': []}],
        'Serial': [], 'Sound': [],
        'Sharing': {'ClipboardSharing': False, 'DirectoryShareMode': 'None', 'DirectoryShareReadOnly': False},
    }
    with open(os.path.join(out, 'config.plist'), 'wb') as f:
        plistlib.dump(config, f)
    print('gebaut:', out)

main()
