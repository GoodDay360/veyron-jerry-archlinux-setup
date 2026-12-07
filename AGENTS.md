# AGENTS.md: installing Arch Linux ARM on a Veyron Jerry Chromebook

Instructions for an AI assistant helping a person through this install. The human-facing
guide is [`README.md`](README.md); this file adds the **checks**, **decision points** and
**known failure modes** you need to do it safely.

## Ground rules

1. **Confirm before anything destructive.** Wiping a USB stick, wiping the eMMC (it
   deletes ChromeOS) and writing firmware all need an explicit "yes" from the person, and
   you must first show them the exact device name you will write to.
2. **Identify disks by size and model, never by assumption.** On the PC, run
   `lsblk -o NAME,SIZE,TYPE,TRAN,MODEL` and pick the `usb` disk the person confirms. On
   the Chromebook, the eMMC is the ~14.7G disk that has `mmcblk*boot0/boot1` siblings.
   `mtdblock0` (4M) is the **firmware flash**: never write to it except in step F.
3. **Verify every step** with the check listed for it before moving on.
4. **One step at a time.** Many people doing this aren't Linux experts. Give short
   commands and say what output to expect.
5. The person may only be able to send you **photos of the Chromebook screen**. The
   kernel log lines just above a panic are the useful ones.
6. Once SSH works, it's easier to run commands yourself over SSH (key login for root:
   append the PC's public key to `/root/.ssh/authorized_keys`; root password login over
   SSH is disabled by default). Ask the person first.

## Questions to ask (and how to detect the answers)

| Question | Ask or detect | How |
|---|---|---|
| Is it really a Veyron Jerry? | Detect | ChromeOS `chrome://system` → `hwid` starts with `JERRY`; in Arch: `crossystem hwid fwid` |
| OK to delete ChromeOS? | **Ask** | Required for installing to the eMMC (step E). USB-only use keeps ChromeOS |
| Is the eMMC's first area permanently locked? | Detect | Step E1 |
| Is the firmware write-protect screw in? | Detect, then **ask** | `crossystem wpsw_cur`: `1` = screw in. Then ask whether they're willing to open the laptop (step F) |
| Wi-Fi chip: Marvell or Broadcom? | Detect | `cat /sys/bus/sdio/devices/*/vendor`: `0x02df` Marvell (`mlan0`), `0x02d0` Broadcom (`wlan0`) |
| Static IP or DHCP? Server use (24/7)? | **Ask** | Affects the netctl profile; the image already has the 24/7 tweaks |

## Step A: ChromeOS settings (before anything else)

Developer Mode: Esc+Refresh+Power, Ctrl+D, Enter, wait about 10 minutes. Then in the
ChromeOS shell (Ctrl+Alt+T, `shell`):

```
sudo crossystem dev_boot_usb=1 dev_boot_signed_only=0
```

**Check:** `crossystem dev_boot_usb dev_boot_signed_only` prints `1 0`.

Why now: on the mainline kernel, `crossystem` can't read or write these settings
(they show `(error)`). After ChromeOS is gone, the only other way to allow USB boot is
GBB flag `0x10` (step F), which needs the write-protect screw removed.

## Step B: USB stick (on a Linux PC)

Follow README step 2 exactly. Notes:
- `sfdisk` with the `attrs="GUID:49,51,52,54,56"` line replaces `cgpt add -P 10 -T 5 -S 1`
  (priority 10 = bits 49,51; tries 5 = bits 52,54; successful = bit 56). `cgpt` /
  `vboot-utils` are no longer in the official Arch x86 repositories.
- Use the **release image**, not the upstream `ArchLinuxARM-veyron-latest.tar.gz`. The
  upstream one ships kernel 3.14, which **panics** on some boards (backtrace through
  `rk3288_dmcfreq_work` → `clk_set_rate`). That kernel also can't mount an ext4 made by
  e2fsprogs ≥ 1.47 (`metadata_csum_seed`, `orphan_file`). The release image uses the
  mainline kernel, so neither problem applies.
- `sync` after `bsdtar` can take 5+ minutes (cheap sticks write at 1–4 MB/s). To show
  progress: `watch -n2 "grep -E '^(Dirty|Writeback):' /proc/meminfo"`.

**Check:** `sudo head -c 8 /dev/sdX1` prints `CHROMEOS`; `lsblk` shows a 16M and a
large partition.

## Step C: first boot, Wi-Fi, SSH

Ctrl+U at the white screen, log in as `root`/`root`, then:

```bash
pacman-key --init && pacman-key --populate archlinuxarm
wifi-menu
netctl enable <profile>        # NEVER hand-make the netctl@ symlink (see pitfalls)
passwd; passwd alarm
```

**Check:** `ip -4 addr` shows an address on `mlan0`/`wlan0`; `ping -c3 archlinux.org` works.

If `ip link` shows only `lo`: run `dmesg | grep -iE 'mwifiex|brcm|firmware'`.
`Direct firmware load for mrvl/sd8897_uapsta.bin failed with error -2` means the Marvell
firmware is missing. The image includes it at `/usr/lib/firmware/mrvl/`; if that file
somehow got deleted, get it from linux-firmware.git (`mrvl/sd8897_uapsta.bin`).

## Step D: update

`pacman -Syu`. Pitfalls:
- An OpenSSH upgrade makes the running sshd refuse new logins (`kex_exchange_identification:
  Connection reset by peer`) until `systemctl restart sshd`. Existing sessions keep
  working. Run long updates with `nohup … > log 2>&1 &` so a Wi-Fi drop doesn't kill
  pacman.
- On the USB stick, updates are slow (the `archlinux-keyring` step can take 10+ minutes).
  Don't let the person interrupt a kernel install.

## Step E: install to the eMMC (deletes ChromeOS: confirm first)

### E1. Detect the locked-area case

```bash
mmc writeprotect user get /dev/mmcblk0
dd if=/dev/mmcblk0 bs=512 skip=1 count=1 2>/dev/null | head -c 8; echo
```

- `Write Protect Groups 0-0 … Permanent Write Protection` and/or header `IGNOREME` →
  **locked** → E3.
- Everything `No Write Protection` and header `EFI PART` (or nothing) → **normal** → E2.

Symptoms that mean "locked": `lsblk` shows no partitions on a factory eMMC (Linux ignores an
`IGNOREME` primary GPT without the `gpt` kernel option); `wipefs` fails with
`failed to erase PMBR … Input/output error`; dmesg `I/O error, dev mmcblk0, sector 0 op
0x1:(WRITE)`. Writes beyond the locked group (8 MiB on the tested unit) succeed. Check
the eMMC's health too, so a worn chip isn't mistaken for this:
`cat /sys/bus/mmc/devices/mmc0:0001/{life_time,pre_eol_info}`: `0x01`–`0x05` and `0x01`
are healthy.

### E2. Normal eMMC

README step 6A. **Check:** `lsblk /dev/mmcblk0` shows p1 = 16M and p2 = the rest, before
copying.

### E3. Locked eMMC

The primary GPT (sector 1) is permanently `IGNOREME`. The ChromeOS firmware (cgptlib) skips
it and uses the **backup GPT** at the end of the disk. Linux does the same only with the
**`gpt`** kernel option. So:

1. `make-backup-gpt /dev/mmcblk0` writes only the backup GPT (Kernel at sector 16384,
   16 MiB; Root after it), reads it back and compares, and prints the `losetup` offsets.
   `LOCKED_SECTORS=` overrides 16384 if the locked group is bigger: use
   `Write Protect Group size` × number of locked groups, in 512-byte sectors.
2. Linux won't create `mmcblk0p1/p2` until it boots with `gpt` (`partx -a` fails), so use
   the printed `losetup` commands.
3. `mkfs.ext4` on the root loop device, mount it, `cp -ax / /mnt/emmc/`. Check that
   `find / -xdev | wc -l` equals `find /mnt/emmc -xdev | wc -l`.
4. `kpart-gpt <kernel-loop-device>` re-signs `/boot/vmlinux.kpart` with `gpt` appended to
   its command line (dev keys in `/etc/vboot-keys`) and writes it. Check:
   `dump_kernel_config <kernel-loop-device>` ends with `gpt`.
5. `umount`, `e2fsck -fn` the root loop device (must be clean), `losetup -d`.

The pacman hook `/etc/pacman.d/hooks/90-kpart-gpt.hook` re-runs `kpart-gpt` after every
`linux-armv7-chromebook` update. It finds the kernel partition as partition 1 of the disk
holding `/`. On the stick it's harmless (`gpt` works with a normal GPT too).

`vbutil_kernel` from the ALARM `vboot-utils` package links against `libcrypto.so.3`;
`openssl-3` (already in the image) provides it.

### After E

Power off, remove the stick, power on, Ctrl+D. **Check:** `findmnt -no SOURCE /` is
`/dev/mmcblk0p2`, Wi-Fi comes up by itself, `systemctl --failed` is empty.

## Step F: firmware (GBB) flags (optional, needs the write-protect screw removed)

Recommended value `0x1019`:

| Bit | Name | Why |
|---|---|---|
| `0x0001` | DEV_SCREEN_SHORT_DELAY | 2 s instead of 30 s at the white screen |
| `0x0008` | FORCE_DEV_SWITCH_ON | Space+Enter can't leave Developer Mode (which would make Arch unbootable) |
| `0x0010` | FORCE_DEV_BOOT_USB | Ctrl+U always works (rescue stick), even without crossystem |
| `0x1000` | DISABLE_LID_SHUTDOWN | Without it, rebooting with the lid closed powers the machine off |

1. `crossystem wpsw_cur`. If `1`: **ask** whether the person will open the case and remove
   the write-protect screw (power off, charger unplugged; screw over a round/half-moon pad).
   If they won't: skip step F and tell them the workarounds (Ctrl+D every boot; never
   Space+Enter at the white screen; reboot with the lid open; USB boot only works if step A
   was done). If they will: after reassembly `wpsw_cur` must read `0`.
2. **Back up first** and copy the backup **off the machine**: `dd if=/dev/mtd0 of=fw.bin bs=64k`
   twice, compare the hashes. Back-to-back reads can differ only in `RW_ELOG` (the event
   log); confirm with `futility dump_fmap -p fw.bin` and the byte offsets from `cmp -l`.
3. Make a copy, `futility gbb --set --flags=0x1019 copy.bin`, check with `cmp -l` that
   exactly 1–2 bytes in the GBB area changed.
4. Flash **only the GBB region**. Build a layout from the `GBB` line of
   `futility dump_fmap -p` (`start:end GBB`), then
   `flashrom -p linux_mtd:dev=0 -l layout.txt -i GBB -w copy.bin`. It must print
   `VERIFIED`. (`flashrom --wp-status` on `linux_mtd` reports the chip as an opaque chip
   with protection disabled once the screw is out.)
5. Read back: `futility gbb --get --flags` on a fresh `dd` of `/dev/mtd0` prints
   `0x00001019`.
6. Test: reboot with the lid closed; it should be back on the network in about 25 s.

## Already set up in the release image

| What | Where |
|---|---|
| Mainline kernel, registered with pacman | `linux-armv7`, `linux-armv7-chromebook` (old `linux-veyron` removed) |
| Marvell 88W8897 firmware | `/usr/lib/firmware/mrvl/sd8897_uapsta.bin` |
| Kernel re-sign + flash with `gpt` | `/usr/local/bin/kpart-gpt`, `/etc/pacman.d/hooks/90-kpart-gpt.hook`, `/etc/vboot-keys/` (public ChromeOS dev keys) |
| Backup-GPT writer | `/usr/local/bin/make-backup-gpt` |
| Never sleep, ignore lid | `/etc/systemd/logind.conf.d/10-server.conf`; sleep/suspend/hibernate targets masked |
| Screen off after 1 min | `/etc/systemd/system/console-blank.service` |
| Lid / ☼− (F6) / keyboard+touchpad screen control | `/usr/local/bin/screen-control`, `screen-control.service` |
| Tools | `vboot-utils`, `openssl-3`, `flashrom`, `mmc-utils`, `evtest`, `kitty-terminfo` |
| Removed for privacy | SSH host keys (regenerated on first boot), pacman keyring (run `pacman-key --init`), Wi-Fi profiles, logs, machine-id |

Copies of all custom files are in [`files/`](files), at their real paths.

## Pitfalls seen while building this

| Symptom | Cause | Fix |
|---|---|---|
| Kernel panic about 20 s into boot, `rk3288_dmcfreq` in the backtrace | Upstream 3.14 kernel's DRAM frequency scaling | Use the mainline kernel (release image) |
| `lsmod` empty, no Wi-Fi after hand-installing a kernel | No `modules.dep` (`depmod` never ran) | `depmod -a <kernel-version>`, reboot |
| `netctl@….service` fails: *Interface 'mlan0' does not exist* | Profile enabled with a hand-made symlink, so the `BindsTo=sys-subsystem-net-devices-mlan0.device` drop-in is missing | `netctl reenable <profile>` |
| netctl unit for a profile with a space in its name fails: *Profile does not exist* | systemd unit-name escaping | Use profile file names without spaces |
| Wi-Fi drops every few minutes (`reason code 3`) | Power saving | `ExecUpPost='iw dev mlan0 set power_save off \|\| true'` |
| `wipefs` / `sfdisk` I/O error at sector 0 | Locked eMMC | Step E3 |
| `vbutil_kernel: libcrypto.so.3` missing | `openssl` 4.x installed | `pacman -S openssl-3` |
| `/usr/share/vboot/devkeys` missing | ALARM `vboot-utils` doesn't ship dev keys | Get `kernel.keyblock` and `kernel_data_key.vbprivk` from `chromiumos/platform/vboot_reference` `tests/devkeys/` (already in `/etc/vboot-keys`) |
| Writing `consoleblank` in sysfs is denied at runtime | Parameter is read-only after boot | `setterm --blank N --powerdown N` on tty1 (console-blank.service) |
| Reboot with the lid closed → machine stays off | Firmware lid-shutdown | GBB `0x1000` |
