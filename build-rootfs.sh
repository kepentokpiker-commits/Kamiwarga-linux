#!/usr/bin/env bash
# Build rootfs Ubuntu arm64 (systemd, tanpa desktop) dengan debootstrap.
# Jalankan sebagai root di host Ubuntu/Debian (amd64 butuh qemu-user-static).
set -Eeuo pipefail

SUITE="${SUITE:-noble}"
ARCH="arm64"
MIRROR="${MIRROR:-http://ports.ubuntu.com/ubuntu-ports}"
ROOTFS_HOSTNAME="${ROOTFS_HOSTNAME:-kamiwarga}"
ROOTFS_USER="${ROOTFS_USER:-isbah}"
ROOTFS_PASSWORD="${ROOTFS_PASSWORD:-ubuntu}"   # dipaksa ganti saat login pertama
ROOTFS_TZ="${ROOTFS_TZ:-Asia/Jakarta}"
ROOTFS_LOCALE="${ROOTFS_LOCALE:-en_US.UTF-8}"
MAKE_IMG="${MAKE_IMG:-0}"                       # 1 = buat juga image ext4
IMG_SIZE="${IMG_SIZE:-3G}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="${OUT:-$HERE/out}"
WORK="${WORK:-$HERE/work}"
ROOTFS="$WORK/rootfs"
NAME="kamiwarga-ubuntu-${SUITE}-${ARCH}"

[ "$(id -u)" -eq 0 ] || { echo "Harus root (sudo)." >&2; exit 1; }
for t in debootstrap zstd tar; do
  command -v "$t" >/dev/null || { echo "Tool '$t' belum terpasang." >&2; exit 1; }
done
[ "$MAKE_IMG" = 1 ] && { command -v mke2fs >/dev/null || { echo "mke2fs (e2fsprogs) belum terpasang." >&2; exit 1; }; }

HOST_ARCH="$(dpkg --print-architecture)"
if [ "$HOST_ARCH" != "$ARCH" ] && [ ! -x /usr/bin/qemu-aarch64-static ]; then
  echo "Host $HOST_ARCH: pasang qemu-user-static dan binfmt-support dulu." >&2
  exit 1
fi

cleanup() {
  set +e
  for m in dev/pts dev proc sys; do
    mountpoint -q "$ROOTFS/$m" && umount -l "$ROOTFS/$m"
  done
}
trap cleanup EXIT

run() {
  chroot "$ROOTFS" /usr/bin/env -i HOME=/root TERM=linux LANG=C.UTF-8 \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    DEBIAN_FRONTEND=noninteractive "$@"
}

PKGS="$(grep -vE '^\s*(#|$)' "$HERE/packages.txt" | paste -sd, -)"

rm -rf "$WORK"
mkdir -p "$ROOTFS" "$OUT"

echo "==> [1/6] debootstrap $SUITE $ARCH"
debootstrap --arch="$ARCH" --foreign --variant=minbase \
  --components=main,universe --include="$PKGS" "$SUITE" "$ROOTFS" "$MIRROR"
[ "$HOST_ARCH" != "$ARCH" ] && install -D /usr/bin/qemu-aarch64-static "$ROOTFS/usr/bin/qemu-aarch64-static"

# Jangan jalankan service selama build di chroot
mkdir -p "$ROOTFS/usr/sbin"
printf '#!/bin/sh\nexit 101\n' > "$ROOTFS/usr/sbin/policy-rc.d"
chmod +x "$ROOTFS/usr/sbin/policy-rc.d"
cat /etc/resolv.conf > "$ROOTFS/etc/resolv.conf" 2>/dev/null || true

mkdir -p "$ROOTFS"/{dev,proc,sys}
mount --bind /dev "$ROOTFS/dev"
mkdir -p "$ROOTFS/dev/pts"
mount -t devpts devpts "$ROOTFS/dev/pts"
mount -t proc proc "$ROOTFS/proc"
mount -t sysfs sysfs "$ROOTFS/sys"

echo "==> [2/6] second stage"
chroot "$ROOTFS" /debootstrap/debootstrap --second-stage

echo "==> [3/6] apt sources + upgrade"
rm -f "$ROOTFS/etc/apt/sources.list"
cat > "$ROOTFS/etc/apt/sources.list.d/ubuntu.sources" <<EOF
Types: deb
URIs: $MIRROR
Suites: $SUITE ${SUITE}-updates ${SUITE}-backports ${SUITE}-security
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
run apt-get update
run apt-get -y dist-upgrade

echo "==> [4/6] konfigurasi sistem"
echo "$ROOTFS_HOSTNAME" > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/hosts" <<EOF
127.0.0.1 localhost
127.0.1.1 $ROOTFS_HOSTNAME
::1 localhost ip6-localhost ip6-loopback
EOF
echo "# Root dimount oleh init/initramfs. Tambahkan entri lain di sini." > "$ROOTFS/etc/fstab"

sed -i "s/^# *\(${ROOTFS_LOCALE//./\\.} \)/\1/" "$ROOTFS/etc/locale.gen"
grep -q "^${ROOTFS_LOCALE}" "$ROOTFS/etc/locale.gen" || echo "${ROOTFS_LOCALE} UTF-8" >> "$ROOTFS/etc/locale.gen"
run locale-gen
echo "LANG=${ROOTFS_LOCALE}" > "$ROOTFS/etc/default/locale"
ln -sf "/usr/share/zoneinfo/$ROOTFS_TZ" "$ROOTFS/etc/localtime"
echo "$ROOTFS_TZ" > "$ROOTFS/etc/timezone"

mkdir -p "$ROOTFS/etc/netplan"
cat > "$ROOTFS/etc/netplan/10-kamiwarga.yaml" <<'EOF'
network:
  version: 2
  renderer: networkd
  ethernets:
    en-all:
      match: {name: "e*"}
      dhcp4: true
      optional: true
    host0:
      match: {name: "host0"}
      dhcp4: true
      optional: true
    usb-all:
      match: {name: "usb*"}
      dhcp4: true
      optional: true
EOF
chmod 600 "$ROOTFS/etc/netplan/10-kamiwarga.yaml"

run useradd -m -s /bin/bash -G sudo,adm "$ROOTFS_USER"
echo "${ROOTFS_USER}:${ROOTFS_PASSWORD}" | run chpasswd
run chage -d 0 "$ROOTFS_USER"
run passwd -l root

echo "==> [5/6] overlay + service"
cp -a "$HERE/overlay/." "$ROOTFS/"
run systemctl set-default multi-user.target
run systemctl enable systemd-networkd.service systemd-resolved.service \
  systemd-timesyncd.service kamiwarga-firstboot.service
run systemctl disable systemd-networkd-wait-online.service || true
ln -sf ../run/systemd/resolve/stub-resolv.conf "$ROOTFS/etc/resolv.conf"

echo "==> [6/6] bersihkan + paketkan"
run apt-get -y autoremove --purge
run apt-get clean
rm -rf "$ROOTFS"/var/lib/apt/lists/* "$ROOTFS"/var/cache/apt/*.bin \
  "$ROOTFS"/tmp/* "$ROOTFS"/var/tmp/* "$ROOTFS"/root/.bash_history
rm -f "$ROOTFS"/etc/ssh/ssh_host_* "$ROOTFS/usr/sbin/policy-rc.d" \
  "$ROOTFS/usr/bin/qemu-aarch64-static"
: > "$ROOTFS/etc/machine-id"
rm -f "$ROOTFS/var/lib/dbus/machine-id"
ln -s /etc/machine-id "$ROOTFS/var/lib/dbus/machine-id"
find "$ROOTFS/var/log" -type f -exec truncate -s 0 {} +

cleanup
trap - EXIT

tar --numeric-owner --xattrs --acls -C "$ROOTFS" -cf - . \
  | zstd -19 -T0 -o "$OUT/$NAME.tar.zst" -f

if [ "$MAKE_IMG" = 1 ]; then
  rm -f "$WORK/$NAME.img"
  truncate -s "$IMG_SIZE" "$WORK/$NAME.img"
  mke2fs -t ext4 -L kamiwarga-root -F -d "$ROOTFS" "$WORK/$NAME.img"
  zstd -19 -T0 -f "$WORK/$NAME.img" -o "$OUT/$NAME.img.zst"
  rm -f "$WORK/$NAME.img"
fi

( cd "$OUT" && rm -f SHA256SUMS && sha256sum ./* > SHA256SUMS )
echo "Selesai. Hasil di: $OUT"
ls -lh "$OUT"
