#!/usr/bin/env bash
set -euo pipefail

ISO_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ ! -d "$ISO_DIR/live" ]; then
    echo "invalid dir."
    exit 1
fi

VER="$(sed 's/\\n \\l//g' /etc/issue | head -n 1 | xargs || true)"
if [ -z "$VER" ]; then
    VER="System"
fi

derive_disk() {
    local part="$1"
    if [[ "$part" =~ ^(nvme[0-9]+n[0-9]+|mmcblk[0-9]+)p[0-9]+$ ]]; then
        echo "/dev/${BASH_REMATCH[1]}"
    else
        echo "/dev/$(echo "$part" | sed 's/[0-9]*//g')"
    fi
}

step_partition_install() {
    echo "[+] Steps: Use GRUB to safely install a live system onto a specified disk/partition (non-destructive)..."
    if [ ! -d "$ISO_DIR" ]; then
        echo "[-] Error: ISO build directory not found: $ISO_DIR. Please run the packaging process first!"
        exit 1
    fi

    echo "[*] The list of disks and partitions currently in the system is as follows:"
    lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINT,LABEL

    echo ""
    read -r -p "Please enter the target partition name (e.g., sdb1 or sdc1): " TARGET_PART
    TARGET_PATH="/dev/$TARGET_PART"

    if [ ! -b "$TARGET_PATH" ]; then
        echo "[-] Error: Partition $TARGET_PATH does not exist!"
        exit 1
    fi

    TARGET_DISK="$(derive_disk "$TARGET_PART")"

    echo "=================================================="
    echo " Warning: You are about to copy files to partition $TARGET_PATH."
    echo " And write the GRUB bootloader to the MBR of the entire disk $TARGET_DISK!"
    echo "=================================================="
    read -r -p "Are you sure you want to continue? Please enter YES in uppercase to proceed: " CONFIRM

    if [ "$CONFIRM" != "YES" ]; then
        echo "[*] Operation cancelled."
        exit 0
    fi

    apt-get update
    apt-get install -y grub-pc-bin grub2-common rsync
    apt --fix-broken install

    MNT_DIR="/mnt/debian-target-part"
    mkdir -p "$MNT_DIR"

    echo "[*] Mounting target partition..."
    umount "$TARGET_PATH" 2>/dev/null || true
    mount -o rw "$TARGET_PATH" "$MNT_DIR"

    echo "[*] Copying Live system files to the partition..."
    mkdir -p "$MNT_DIR/live" "$MNT_DIR/boot"
    rsync -aHAX --info=progress2 "$ISO_DIR/live/" "$MNT_DIR/live/"
    rsync -aHAX --info=progress2 "$ISO_DIR/boot/" "$MNT_DIR/boot/"

    echo "[*] Installing and configuring the GRUB bootloader..."
    mkdir -p "$MNT_DIR/boot/grub"
    grub-install --target=i386-pc --boot-directory="$MNT_DIR/boot" "$TARGET_DISK"

    cat <<EOF > "$MNT_DIR/boot/grub/grub.cfg"
set timeout=20
set default=0

menuentry "Modular Live $VER Persistence" {
    search --no-floppy --set=root --file /boot/vmlinuz
    linux /boot/vmlinuz boot=live persistence persistence-label=ldata components splash
    initrd /boot/initrd.img
}

menuentry "Modular Live $VER" {
    search --no-floppy --set=root --file /boot/vmlinuz
    linux /boot/vmlinuz boot=live components splash
    initrd /boot/initrd.img
}
EOF

    echo "[*] Synchronizing data and unmounting..."
    sync
    umount "$MNT_DIR"
    echo "[+] Installation successful! GRUB has been successfully written to $TARGET_DISK via grub-install, and the boot menu has been configured."
}

step_partition_install
