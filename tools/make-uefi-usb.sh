#!/bin/bash
# make-uefi-usb.sh — Create dual-mode (UEFI + Legacy/CSM) bootable USB for ForthOS
# Usage: sudo bash tools/make-uefi-usb.sh /dev/sdX [image-path]
#
# Creates a USB that boots ForthOS both ways:
#   - Legacy/CSM mode: GRUB BIOS → linux16 memdisk → ForthOS in real mode
#   - UEFI mode: GRUB EFI → multiboot2 kernel + the image as a module, which
#     serves the blocks the way memdisk does (docs/TASK_UEFI_3_4.md)
#
set -euo pipefail

DEVICE="${1:-}"
IMGPATH="${2:-/home/bbrown/projects/forthos/build/bmforth.img}"
MEMDISK="/usr/lib/syslinux/memdisk"
MOUNTPOINT="/mnt/forthusb"

if [ -z "$DEVICE" ]; then
    echo "Usage: sudo bash $0 /dev/sdX [image-path]"
    exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "Error: must run as root (sudo)"
    exit 1
fi

if [ ! -f "$IMGPATH" ]; then
    echo "Error: $IMGPATH not found. Run 'make' first."
    exit 1
fi

if [ ! -f "$MEMDISK" ]; then
    echo "Error: syslinux memdisk not found at $MEMDISK"
    echo "Install with: sudo apt install syslinux-common"
    exit 1
fi

# Safety: refuse to touch NVMe (system drives)
if [[ "$DEVICE" == *nvme* ]]; then
    echo "Error: refusing to write to NVMe device (system drive)"
    exit 1
fi

DEVSIZE=$(lsblk -bno SIZE "$DEVICE" 2>/dev/null | head -1)
DEVMODEL=$(lsblk -no MODEL "$DEVICE" 2>/dev/null | head -1 | xargs)
echo "=== ForthOS UEFI+Legacy USB Builder ==="
echo "Device:  $DEVICE"
echo "Size:    $(( DEVSIZE / 1048576 )) MB"
echo "Model:   $DEVMODEL"
echo ""
echo "WARNING: This will DESTROY all data on $DEVICE"
echo "Press Enter to continue, Ctrl+C to abort..."
read

# Step 1: Unmount and wipe
echo "[1/8] Unmounting and wiping $DEVICE..."
umount ${DEVICE}* 2>/dev/null || true
wipefs -af "$DEVICE"
dd if=/dev/zero of="$DEVICE" bs=1M count=10 status=none  # zero first 10MB (GPT + partitions)

# Step 2: Create GPT with BIOS boot + ESP
echo "[2/8] Creating GPT partition table..."
sgdisk --zap-all "$DEVICE"
sgdisk -n 1:2048:+1M   -t 1:ef02 -c 1:"BIOS Boot"  "$DEVICE"   # BIOS boot partition
sgdisk -n 2:0:0        -t 2:ef00 -c 2:"EFI System"  "$DEVICE"   # ESP = rest of device (payload is ~20MB; fixed +200M broke 120M sticks)
partprobe "$DEVICE"
sleep 1

# Step 3: Format ESP as FAT32
echo "[3/8] Formatting ESP as FAT32..."
mkfs.vfat -F 32 -n FORTHBOOT "${DEVICE}2"

# Step 4: Mount and create directory structure
echo "[4/8] Mounting and copying files..."
mkdir -p "$MOUNTPOINT"
mount "${DEVICE}2" "$MOUNTPOINT"
mkdir -p "$MOUNTPOINT/boot/grub"
mkdir -p "$MOUNTPOINT/EFI/BOOT"

# Step 5: Copy memdisk and ForthOS image
cp "$MEMDISK"  "$MOUNTPOINT/memdisk"
cp "$IMGPATH"  "$MOUNTPOINT/forth.img"
# The UEFI console font's license travels with the image (SIL OFL 1.1)
python3 "$(dirname "$0")/make_font_blocks.py" --license "$MOUNTPOINT/FONT-LICENSE.txt" \
    || echo "warning: FONT-LICENSE.txt not written (font package absent: no font in the image either)"

# Step 6: Write grub.cfg
echo "[5/8] Writing GRUB configuration..."
cat > "$MOUNTPOINT/boot/grub/grub.cfg" << 'GRUBCFG'
set timeout=3
set default=0

if [ "$grub_platform" = "pc" ]; then
    # BIOS/Legacy/CSM mode — this path actually boots ForthOS
    menuentry "ForthOS — Bare Metal Forth" {
        linux16 /memdisk raw
        initrd16 /forth.img
    }
    # The in-machine test image (TASK_FORTH_TEST_RUNNER): forth.img's
    # bytes plus test blocks, by the same memdisk path. Never the default.
    menuentry "ForthOS — test image (in-machine tests)" {
        linux16 /memdisk raw
        initrd16 /forth-test.img
    }
    menuentry "Reboot" {
        reboot
    }
else
    # UEFI mode: GRUB loads the kernel by multiboot2 (only the kernel part
    # of forth.img, by the header's address tag) and the whole image as a
    # module; the kernel serves its blocks from the module. The standalone
    # GRUB's root is its own built-in memdisk, so find the stick first; it
    # sees the stick's partitions only once part_gpt is loaded, and passes
    # the kernel a framebuffer only with a video driver loaded: the firmware's
    # GOP, what a real machine offers (all_video also loads bochs, which
    # set QEMU's VGA to 24 bpp directly; UEFI-4 draws at 32).
    menuentry "ForthOS — Bare Metal Forth (UEFI)" {
        insmod part_gpt
        insmod fat
        insmod efi_gop
        search --no-floppy --set=root --file /forth.img
        multiboot2 /forth.img
        module2 /forth.img
        boot
    }
    # The in-machine test image on a UEFI boot: the same path, the test
    # image as the kernel's file and as its module. Never the default.
    menuentry "ForthOS — test image (in-machine tests, UEFI)" {
        insmod part_gpt
        insmod fat
        insmod efi_gop
        search --no-floppy --set=root --file /forth-test.img
        multiboot2 /forth-test.img
        module2 /forth-test.img
        boot
    }
    menuentry "Reboot to BIOS Setup" {
        fwsetup
    }
    menuentry "GRUB Command Line" {
        commandline
    }
fi
GRUBCFG

# Step 7: Install GRUB for BIOS (i386-pc) — writes to BIOS boot partition
echo "[6/8] Installing GRUB for BIOS/Legacy boot..."
grub-install --target=i386-pc \
    --boot-directory="$MOUNTPOINT/boot" \
    --recheck \
    "$DEVICE"

# Step 8: Build and install GRUB EFI standalone
echo "[7/8] Building GRUB EFI standalone image..."
grub-mkstandalone --format=x86_64-efi \
    --output="$MOUNTPOINT/EFI/BOOT/BOOTX64.EFI" \
    --locales="" \
    --fonts="" \
    --themes="" \
    "boot/grub/grub.cfg=$MOUNTPOINT/boot/grub/grub.cfg"

# Done
echo "[8/8] Syncing and unmounting..."
sync
umount "$MOUNTPOINT"
rmdir "$MOUNTPOINT"

echo ""
echo "=== SUCCESS ==="
echo "USB device $DEVICE is now a dual-mode ForthOS boot drive."
echo ""
echo "On the HP laptop:"
echo "  1. Insert USB, power on, press F9 for Boot Menu"
echo "  2. Select the USB entry WITHOUT 'UEFI:' prefix"
echo "  3. GRUB will load -> 'ForthOS — Bare Metal Forth' boots automatically in 3s"
echo ""
echo "Files on ESP:"
ls -la "$MOUNTPOINT" 2>/dev/null || true
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL "$DEVICE"
