# tuff linux larp os

A tiny text-only Linux that boots from a USB stick and runs [fastfetch](https://github.com/fastfetch-cli/fastfetch).

It is the Linux kernel, [BusyBox](https://busybox.net) and fastfetch packed into **one file**. The whole thing
loads into RAM, so you can pull the stick out once it has booted. It has no disk or network drivers: it
cannot touch the drives in your PC, and nothing you do in it is saved.

## Put it on a USB stick

Get the files from [Releases](../../releases). Pick one way:

- **Flash it (works on any 64-bit PC, erases the stick):** write `tuff-linux-larp-os.img` with
  [Rufus](https://rufus.ie) or [balenaEtcher](https://etcher.balena.io).
- **Copy it (UEFI PCs, keeps your files):** on a FAT32 stick, make the folders `EFI\BOOT` and put `BOOTX64.EFI` inside.

## Boot it

1. **Find your BitLocker recovery key first** if Windows encrypts your drive (many Windows 11 laptops do).
   Changing Secure Boot can make Windows ask for it. It is at <https://aka.ms/myrecoverykey>.
2. Restart into the BIOS/UEFI settings and turn **Secure Boot off** (this kernel is not signed).
3. Restart, open the boot menu, and pick the USB stick.

The OS pretends to compile itself at power on and to un-compile itself at power off. That is pure show, takes a few seconds
each way and lives in [`larp`](rootfs/usr/bin/larp).

fastfetch runs by itself. Type `cmds` to list commands and `poweroff` to shut down. Turn Secure Boot back on afterwards.

## How it is built

GitHub Actions does everything: [`build.sh`](build.sh) compiles it, then [`test.py`](test.py) boots the image from an
emulated USB stick in both UEFI and old BIOS mode, types on a USB keyboard and records the RAM used.

| File | What it is |
| --- | --- |
| [`kernel.config`](kernel.config) | the only kernel features switched on |
| [`rootfs/`](rootfs) | the files inside the OS (change the logo in `rootfs/etc/logo.txt`) |
| [`build.sh`](build.sh) | downloads the sources, compiles, makes the USB image |

Push a tag such as `v1.1` to publish a new release. The Linux kernel and BusyBox are GPL-2.0, syslinux is GPL-2.0+ and
fastfetch is MIT; `build.sh` names the exact kernel and fastfetch sources, and BusyBox and syslinux come from Alpine Linux 3.24.
