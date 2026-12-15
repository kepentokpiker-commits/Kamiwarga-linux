# Kamiwarga-linux

Rootfs Ubuntu arm64 lengkap dengan systemd sebagai PID 1, tanpa desktop. Rootfs tidak disimpan di git: dibangun otomatis oleh GitHub Actions dan dipublish sebagai Release asset.

## Isi repo

- `build-rootfs.sh`: build rootfs dengan debootstrap (Ubuntu noble, arm64)
- `packages.txt`: daftar paket (systemd, dbus, netplan, openssh-server, sudo, dll.)
- `overlay/`: file yang disalin ke rootfs (unit firstboot untuk SSH host key)
- `.github/workflows/build.yml`: workflow build (`workflow_dispatch`)

## Build lewat GitHub Actions

1. Opsional: Settings > Secrets > Actions > tambah `ROOTFS_PASSWORD` (default `ubuntu`).
2. Tab Actions > Build Ubuntu arm64 rootfs > Run workflow.
3. Hasil ada di Releases: `kamiwarga-ubuntu-noble-arm64.tar.zst`, `.img.zst` (ext4), dan `SHA256SUMS`.

Satu file Release maksimal 2 GiB. Kalau image ext4 melebihi itu, turunkan `img_size`.

## Build manual (di host Ubuntu/Debian)

```
sudo apt install debootstrap qemu-user-static binfmt-support zstd e2fsprogs ubuntu-keyring
sudo MAKE_IMG=1 ./build-rootfs.sh
```

Variabel: `SUITE`, `ROOTFS_HOSTNAME`, `ROOTFS_USER`, `ROOTFS_PASSWORD`, `ROOTFS_TZ`, `ROOTFS_LOCALE`, `MAKE_IMG`, `IMG_SIZE`.

## Pakai

Tarball:

```
mkdir -p /mnt/rootfs
zstd -dc kamiwarga-ubuntu-noble-arm64.tar.zst | tar --numeric-owner --xattrs --acls -xpf - -C /mnt/rootfs
```

Image ext4:

```
zstd -d kamiwarga-ubuntu-noble-arm64.img.zst
mount -o loop kamiwarga-ubuntu-noble-arm64.img /mnt/rootfs
```

Login awal: user `isbah`, password `ubuntu` (wajib diganti saat login pertama). Akun root dikunci.

## Catatan

- Tidak ada kernel, modul kernel, dan firmware di rootfs. Rootfs memakai kernel device.
- `machine-id` dan SSH host key dibuat saat boot pertama.
- Jaringan lewat netplan + systemd-networkd (DHCP di `e*`, `host0`, `usb*`).
- Skrip ini belum dites build penuh; jalankan workflow sekali dan cek lognya.
