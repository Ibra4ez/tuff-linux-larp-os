#!/bin/sh
# Builds out/tuff-linux-larp-os.img. Runs as root inside an Alpine container:
#   docker run --rm -v "$PWD:/src" alpine:3.24 sh /src/build.sh
set -eu

KERNEL=6.18.71
KERNEL_SHA=d11c81147c62c5e79497a5b21c53e157cc76ffca768b677f52d8433664896536
FASTFETCH=2.73.1
FASTFETCH_SHA=56c00419319b5d5ea33c927da7977c08fcbf52e4a330d83cbd146d653482d71e

apk add --no-cache build-base bash bc bison flex perl linux-headers \
    elfutils-dev openssl-dev findutils diffutils gawk xz tar curl cmake \
    samurai busybox-static hwdata-pci mtools dosfstools sfdisk syslinux

mkdir -p /work /src/out
cd /work

fetch() { # url sha256 file
    curl -fsSL --retry 5 -o "$3" "$1"
    echo "$2  $3" | sha256sum -c -
}

# The kernel source downloads and unpacks while fastfetch compiles.
{
    fetch "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-$KERNEL.tar.xz" "$KERNEL_SHA" linux.tar.xz
    tar xf linux.tar.xz
} &
kernel_source=$!

echo "== fastfetch"
fetch "https://github.com/fastfetch-cli/fastfetch/archive/refs/tags/$FASTFETCH.tar.gz" \
    "$FASTFETCH_SHA" fastfetch.tar.gz
tar xf fastfetch.tar.gz
# Turn off every optional library: they are all for desktops.
off=$(grep -oE '(option|cmake_dependent_option)\(ENABLE_[A-Z0-9_]+' \
    "fastfetch-$FASTFETCH/CMakeLists.txt" | sed 's/.*(/-D/; s/$/=OFF/' | grep -v ENABLE_LTO)
# shellcheck disable=SC2086
cmake -G Ninja -S "fastfetch-$FASTFETCH" -B ff-build $off \
    -DCMAKE_BUILD_TYPE=MinSizeRel -DCMAKE_INSTALL_PREFIX=/usr \
    -DBINARY_LINK_TYPE=static -DIS_MUSL=ON -DBUILD_FLASHFETCH=OFF -DSET_TWEAK=OFF
cmake --build ff-build --target fastfetch
strip -s ff-build/fastfetch

echo "== root filesystem"
cp -r /src/rootfs rootfs
mkdir -p rootfs/bin rootfs/sbin rootfs/usr/bin rootfs/usr/sbin rootfs/usr/share/hwdata
cp /bin/busybox.static rootfs/bin/busybox
cp ff-build/fastfetch rootfs/usr/bin/fastfetch
chmod 755 rootfs/etc/rc rootfs/usr/bin/* rootfs/bin/busybox
for path in $(rootfs/bin/busybox --list-full); do
    [ -e "rootfs/$path" ] || { mkdir -p "rootfs/$(dirname "$path")"; ln -s /bin/busybox "rootfs/$path"; }
done
ln -sf /bin/busybox rootfs/init
# Only graphics-card names, so fastfetch can show the GPU without a 1.5 MB list.
awk 'BEGIN { print "" }
     /^#/ || /^$/ || /^\t\t/ { next }
     /^C / { exit }
     /^[0-9a-f]/ { v = $1; keep = v ~ /^(1002|10de|8086|1234|15ad|1af4|1b36)$/; if (keep) print; next }
     keep && (v != "8086" || /Graphics|Arc|Iris/)' \
    /usr/share/hwdata/pci.ids > rootfs/usr/share/hwdata/pci.ids
# About 160 real file names, evenly spread, for the power on/off show (/usr/bin/larp).
wait "$kernel_source"
mkdir -p rootfs/usr/share/larp
(cd "linux-$KERNEL" && find init kernel mm lib fs/proc fs/sysfs arch/x86/kernel arch/x86/mm \
    drivers/acpi drivers/tty drivers/usb/core drivers/usb/host drivers/hid drivers/input \
    -name '*.c' ! -path '*test*' | sort | sed 's/\.c$//') > sources.txt
awk -v n="$(wc -l < sources.txt)" 'int(NR * 160 / n) != int((NR - 1) * 160 / n)' \
    sources.txt > rootfs/usr/share/larp/files
[ "$(wc -l < rootfs/usr/share/larp/files)" -eq 160 ]
du -ak rootfs | sort -n | tail -8

echo "== kernel"
cd "linux-$KERNEL"
export ARCH=x86_64 KBUILD_BUILD_USER=tuff KBUILD_BUILD_HOST=larp
make KCONFIG_ALLCONFIG=/src/kernel.config allnoconfig
bad=0
while IFS= read -r line; do
    case $line in
        CONFIG_*) grep -qxF -- "$line" .config || { echo "DROPPED: $line"; bad=1; } ;;
        "# CONFIG_"*" is not set") o=${line#\# }; o=${o%% *}
            ! grep -q "^$o=" .config || { echo "STILL ON: $o"; bad=1; } ;;
    esac
done < /src/kernel.config
[ $bad = 0 ]
make -j"$(nproc)" bzImage
cd ..

echo "== USB image"
# One FAT32 partition. UEFI PCs start the kernel directly; older BIOS PCs go
# through syslinux to the very same file.
cp "linux-$KERNEL/arch/x86/boot/bzImage" BOOTX64.EFI
truncate -s 63M part.img
mkfs.vfat -F 32 -s 1 -h 2048 -n TUFFLARP part.img
mmd -i part.img ::/EFI ::/EFI/BOOT
mcopy -i part.img BOOTX64.EFI ::/EFI/BOOT/BOOTX64.EFI
printf 'DEFAULT tuff\nPROMPT 0\nLABEL tuff\n  LINUX /EFI/BOOT/BOOTX64.EFI\n' > syslinux.cfg
mcopy -i part.img syslinux.cfg ::/syslinux.cfg
syslinux --install part.img
img=/src/out/tuff-linux-larp-os.img
rm -f "$img"
truncate -s 64M "$img"
echo '2048,,c,*' | sfdisk --label dos "$img"
dd if=/usr/share/syslinux/mbr.bin of="$img" bs=440 count=1 conv=notrunc
dd if=part.img of="$img" bs=1M seek=1 conv=notrunc
cp BOOTX64.EFI /src/out/
ls -l /src/out
