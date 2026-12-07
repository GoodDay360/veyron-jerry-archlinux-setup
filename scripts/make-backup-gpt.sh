#!/bin/bash
# Write a partition table ONLY to the backup GPT location (end of disk).
#
# For eMMCs whose first write-protect group is PERMANENTLY locked
# (`mmc writeprotect user get` shows "Permanent Write Protection" for group 0,
# and the primary GPT header at sector 1 reads "IGNOREME").
# The ChromeOS firmware skips an IGNOREME primary header and uses the backup GPT.
# Linux needs the `gpt` kernel option to do the same (see kpart-gpt).
#
# Layout written (sectors of 512 bytes):
#   1  Kernel  ChromeOS kernel, 16 MiB, priority=10 tries=5 successful=1
#   2  Root    Linux filesystem, rest of the disk
# Both start after the locked area (default: 8 MiB = 16384 sectors).
#
# Usage (as root on the Chromebook):
#   make-backup-gpt.sh /dev/mmcblk0
#   LOCKED_SECTORS=32768 make-backup-gpt.sh /dev/mmcblk0   # if the locked area is bigger
#
# It also works on a plain image file, for testing.
set -euo pipefail

DEV=${1:?usage: $0 /dev/mmcblkN}
LOCKED_SECTORS=${LOCKED_SECTORS:-16384}
KERNEL_START=$LOCKED_SECTORS
KERNEL_SIZE=32768
ROOT_START=$((KERNEL_START + KERNEL_SIZE))

if [ -b "$DEV" ]; then
  SECTORS=$(blockdev --getsz "$DEV")
else
  SECTORS=$(( $(stat -c %s "$DEV") / 512 ))
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
IMG=$WORK/disk.img

# Build the table on an empty sparse file of the same size, then copy its
# backup part (last 33 sectors: 32 sectors of entries + 1 header) to the disk.
truncate -s $((SECTORS * 512)) "$IMG"
sfdisk -q --no-reread --no-tell-kernel "$IMG" <<EOF
label: gpt
first-lba: 34
start=$KERNEL_START, size=$KERNEL_SIZE, type=FE3A2A5D-4F32-41A7-B725-ACCC3285A309, name="Kernel", attrs="GUID:49,51,52,54,56"
start=$ROOT_START, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="Root"
EOF
ROOT_SIZE=$(sfdisk -d "$IMG" | sed -n "s/.*start= *$ROOT_START, size= *\([0-9]*\).*/\1/p")

dd if="$IMG" of="$WORK/backup.bin" bs=512 skip=$((SECTORS - 33)) count=33 status=none
dd if="$WORK/backup.bin" of="$DEV" bs=512 seek=$((SECTORS - 33)) conv=notrunc,fsync status=none
sync

if dd if="$DEV" bs=512 skip=$((SECTORS - 33)) count=33 status=none | cmp -s - "$WORK/backup.bin"; then
  echo "OK: backup GPT written and verified on $DEV"
else
  echo "ERROR: read-back of the backup GPT does not match" >&2
  exit 1
fi

echo
echo "sfdisk sees:"
sfdisk -d "$DEV" 2>&1 | grep -E "corrupt|backup|Kernel|Root" || true
echo
echo "The running kernel will not show these partitions until it boots with 'gpt'."
echo "Until then, reach them with loop devices:"
echo "  KL=\$(losetup -f --show -o $((KERNEL_START * 512)) --sizelimit $((KERNEL_SIZE * 512)) $DEV)   # kernel partition"
echo "  RL=\$(losetup -f --show -o $((ROOT_START * 512)) --sizelimit $((ROOT_SIZE * 512)) $DEV)   # root partition"
