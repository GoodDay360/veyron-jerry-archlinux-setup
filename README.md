# Arch Linux ARM on the Veyron Jerry Chromebook

Turn an old **Veyron Jerry** Chromebook (Rockchip RK3288) into a small Arch Linux
machine or a 24/7 home server: modern kernel, Wi-Fi working, boots from the internal
drive, never sleeps, about 3–4 W.

Veyron Jerry Chromebooks were sold under several brands, including Hisense, Haier, CTL
and Positivo. In ChromeOS, `chrome://system` → `hwid` starts with `JERRY`.

> 🤖 Using an AI assistant? Point it at [`AGENTS.md`](AGENTS.md). It has the full
> procedure, the checks to run after each step and the questions to ask you.

---

## What you get

The [release image](https://github.com/GoodDay360/veyron-jerry-archlinux-setup/releases/latest)
is the official Arch Linux ARM Veyron image, already fixed and updated:

| Problem with the official image | Fixed in this image |
|---|---|
| Old 3.14 kernel **crashes** on some boards (`rk3288_dmcfreq` panic) | Modern mainline kernel (`linux-armv7` + `linux-armv7-chromebook`) |
| Wi-Fi doesn't work on Marvell boards (`sd8897_uapsta.bin` missing) | Marvell 88W8897 firmware included |
| Some eMMCs have a permanently locked first 8 MB, so normal installs fail | Tools and a hook that work around it |
| Sleeps when you close the lid | Never sleeps; lid only turns the screen off |
| Screen always on | Off after 1 min, with the lid, or with the ☼− key; any key turns it on |

Login: `root` / `root` and `alarm` / `alarm`. **Change both** (step 5).

---

## You need

- The Chromebook, charged and on its charger
- A USB stick, 4 GB or bigger (it will be **erased**)
- A Linux PC (or a Linux live USB) to prepare the stick
- About an hour

⚠️ Installing to the internal drive **deletes ChromeOS**. You can restore it later with a
ChromeOS recovery USB made with Google's *Chromebook Recovery Utility*.

---

## 1. Turn on Developer Mode and USB boot (in ChromeOS)

1. Hold **Esc + Refresh (⟳)** and press **Power**.
2. At the recovery screen press **Ctrl+D**, then **Enter**. Wait about 10 minutes.
   ChromeOS is wiped and starts fresh.
3. In ChromeOS press **Ctrl+Alt+T**, type `shell`, then run:
   ```
   sudo crossystem dev_boot_usb=1 dev_boot_signed_only=0
   ```

> Do step 3 now, while ChromeOS is still installed. On this kernel, `crossystem` can't
> change these settings from Arch.

## 2. Prepare the USB stick (on your Linux PC)

Find the stick's name with `lsblk`. Below it's `/dev/sdX`; **replace `sdX` everywhere**.
The wrong letter erases the wrong disk.

```bash
# Download the image and check it
curl -LO https://github.com/GoodDay360/veyron-jerry-archlinux-setup/releases/latest/download/ArchLinuxARM-veyron-jerry-rootfs.tar.xz
curl -LO https://github.com/GoodDay360/veyron-jerry-archlinux-setup/releases/latest/download/ArchLinuxARM-veyron-jerry-rootfs.tar.xz.sha256
sha256sum -c ArchLinuxARM-veyron-jerry-rootfs.tar.xz.sha256

# Erase and partition the stick: 16 MB kernel partition + root partition
sudo umount /dev/sdX* 2>/dev/null
sudo wipefs -a /dev/sdX
sudo sfdisk /dev/sdX <<'EOF'
label: gpt
start=8192, size=32768, type=FE3A2A5D-4F32-41A7-B725-ACCC3285A309, name="Kernel", attrs="GUID:49,51,52,54,56"
start=40960, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="Root"
EOF

# Format, unpack the image, write the kernel
sudo mkfs.ext4 -F /dev/sdX2
sudo mkdir -p /mnt/alarm
sudo mount /dev/sdX2 /mnt/alarm
sudo bsdtar -xpf ArchLinuxARM-veyron-jerry-rootfs.tar.xz -C /mnt/alarm
sudo dd if=/mnt/alarm/boot/vmlinux.kpart of=/dev/sdX1 bs=4M conv=fsync
sync                      # can take several minutes on a slow stick
sudo umount /mnt/alarm
```

Unplug the stick only after `umount` finishes.

## 3. Boot from the stick

1. Plug the stick into the Chromebook and power on.
2. At the white **"OS verification is OFF"** screen press **Ctrl+U**.
3. Log in as `root`, password `root`.

## 4. Connect to Wi-Fi

```bash
pacman-key --init
pacman-key --populate archlinuxarm
wifi-menu                 # pick your network, type the password
netctl list               # shows the profile name wifi-menu created
netctl enable <profile>   # connect automatically at boot
```

Always use `netctl enable`. A hand-made symlink starts Wi-Fi before the chip is ready.

Want a fixed IP? See [Static IP](#static-ip) below.

## 5. Change passwords and update

```bash
passwd            # root
passwd alarm
pacman -Syu
```

SSH is on: `ssh alarm@<chromebook-ip>` (then `su` for root).

> During `pacman -Syu`, if OpenSSH gets updated, new SSH logins fail with
> *"Connection reset"* until you run `systemctl restart sshd`. Update from the
> Chromebook's own keyboard, or restart sshd afterwards.

## 6. Install to the internal drive (no more USB stick)

First check whether your internal drive (eMMC) has a locked area. Run as root:

```bash
mmc writeprotect user get /dev/mmcblk0
```

### 6A. If it shows `No Write Protection` everywhere (normal drive)

```bash
wipefs -a /dev/mmcblk0
sfdisk /dev/mmcblk0 <<'EOF'
label: gpt
start=8192, size=32768, type=FE3A2A5D-4F32-41A7-B725-ACCC3285A309, name="Kernel", attrs="GUID:49,51,52,54,56"
start=40960, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="Root"
EOF
mkfs.ext4 -F /dev/mmcblk0p2
mkdir -p /mnt/emmc && mount /dev/mmcblk0p2 /mnt/emmc
cp -ax / /mnt/emmc/
dd if=/boot/vmlinux.kpart of=/dev/mmcblk0p1 bs=4M conv=fsync
sync && umount /mnt/emmc && poweroff
```

### 6B. If group 0 shows `Permanent Write Protection` (locked first 8 MB)

The partition table can't be written at the start of the drive. Instead, it goes in the
backup location at the end of the drive, and the kernel gets the `gpt` option:

```bash
make-backup-gpt /dev/mmcblk0          # writes + verifies the table, prints 2 losetup lines
KL=$(losetup -f --show -o 8388608 --sizelimit 16777216 /dev/mmcblk0)   # use the lines it printed
RL=$(losetup -f --show -o 25165824 --sizelimit <size it printed> /dev/mmcblk0)
mkfs.ext4 -F $RL
mkdir -p /mnt/emmc && mount $RL /mnt/emmc
cp -ax / /mnt/emmc/
kpart-gpt $KL                         # signs the kernel with "gpt" and writes it
sync && umount /mnt/emmc && losetup -d $KL $RL && poweroff
```

After this, kernel updates re-sign and re-flash automatically (pacman hook).

### Then

Remove the stick, power on and press **Ctrl+D** at the white screen.
Keep the stick: plug it in and press **Ctrl+U** to boot it as a rescue system.

## 7. Optional: faster boot, no accidental reset (firmware flags)

The Chromebook firmware has a few annoyances:
- The white screen waits **30 seconds** unless you press Ctrl+D.
- Pressing **Space** then **Enter** there turns off Developer Mode, so Arch won't boot.
- **Rebooting with the lid closed** powers it off instead.

Setting the firmware flags to `0x1019` fixes all three. It needs the **write-protect
screw** removed from the motherboard. Check:

```bash
crossystem wpsw_cur       # 1 = protected (screw in), 0 = unprotected
```

If it prints `1`: power off, unplug the charger, open the bottom cover and remove the
write-protect screw. It sits over a round/half-moon pad on the board; search for a photo
of "veyron jerry write protect screw". Boot again and check that it prints `0`. Then:

```bash
cd /root
dd if=/dev/mtd0 of=fw-backup.bin bs=64k            # BACKUP. Copy it off the machine!
cp fw-backup.bin fw-new.bin
futility gbb --set --flags=0x1019 fw-new.bin
futility gbb --get --flags fw-new.bin              # must print 0x00001019
futility dump_fmap -p fw-new.bin | grep ^GBB       # e.g. "GBB 1052672 978688"
printf '0x%08x:0x%08x GBB\n' 1052672 $((1052672 + 978688 - 1)) > layout.txt   # use YOUR numbers
flashrom -p linux_mtd:dev=0 -l layout.txt -i GBB -w fw-new.bin   # must end with VERIFIED
```

| Flag | Effect |
|---|---|
| `0x0001` | 2-second white screen |
| `0x0008` | Space can't turn off Developer Mode |
| `0x0010` | USB boot (Ctrl+U) always allowed |
| `0x1000` | Boots even with the lid closed |

If you'd rather not open the laptop: press **Ctrl+D** at each boot, never press
Space + Enter there, and reboot with the lid open.

---

## Everyday use

| Want to… | Do this |
|---|---|
| Turn the screen off | Press **☼−** (6th top-row key), or close the lid |
| Turn the screen on | Any other key, the touchpad, or open the lid |
| Change the auto screen-off time | Edit `--blank 1` (minutes) in `/etc/systemd/system/console-blank.service` |
| Switch Wi-Fi network | `wifi-menu`, then `netctl disable <old>` and `netctl enable <new>` |
| Stop the screen-control feature | `systemctl disable --now screen-control` |
| Allow sleep again | `systemctl unmask sleep.target suspend.target` and delete `/etc/systemd/logind.conf.d/10-server.conf` |

### Static IP

Edit your profile: `nano /etc/netctl/<profile>`. Replace `IP=dhcp` with your values:

```
IP=static
Address=('192.168.1.100/24')
Gateway='192.168.1.1'
DNS=('1.1.1.1')
ExecUpPost='iw dev mlan0 set power_save off || true'
```

The last line turns off Wi-Fi power saving, which causes lag and dropouts. Then run
`netctl restart <profile>`. The interface is `mlan0` on Marvell boards and `wlan0` on
Broadcom boards; check with `ip link`.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| Beep, or nothing happens on **Ctrl+U** | USB boot isn't enabled. Do step 1.3 in ChromeOS |
| `ip link` shows only `lo` | Wi-Fi firmware or driver missing. Check `dmesg \| grep -iE 'mwifiex\|brcm\|firmware'` |
| `wipefs`: *Input/output error* at offset 0x1fe | Your eMMC is locked. Use step 6B |
| `vbutil_kernel`: *libcrypto.so.3 not found* | `pacman -S openssl-3` |
| Wi-Fi doesn't connect after boot, log says *Interface does not exist* | `netctl reenable <profile>` |
| Shows the "ChromeOS is missing" screen | You left Developer Mode. Press **Ctrl+D**, then **Enter**, then **Ctrl+D** at the white screen |
| SSH warns `'xterm-kitty': unknown terminal type` | `pacman -S kitty-terminfo`, or `export TERM=xterm-256color` |

## What's in this repo

| Path | What it is |
|---|---|
| [`AGENTS.md`](AGENTS.md) | Full procedure for AI assistants, with checks and decision points |
| [`scripts/make-backup-gpt.sh`](scripts/make-backup-gpt.sh) | Writes a backup-only GPT for locked eMMCs (also in the image as `make-backup-gpt`) |
| [`files/`](files) | Copies of every custom file in the image, at their real paths |

Tested on a Positivo Veyron Jerry (firmware `Google_Veyron_Jerry.6588.197.0`,
SanDisk DF4016 16 GB eMMC with locked first 8 MB, Marvell 88W8897 Wi-Fi), kernel
7.3.8, December 2026.

---

Built by [GoodDay360](https://github.com/GoodDay360) with help from
[Claude](https://claude.ai) (Anthropic), which did the debugging, the locked-eMMC
workaround and these docs over SSH.
