#!/bin/sh
# Run on the SCALE host with a private config outside the library and web root.
set -eu
umask 077
config=${1:?Pass the absolute path of the private rclone config}
target=${2:?Pass an existing empty directory under /mnt}
gid=${3:?Pass the Jellyfin app group ID}
case "$gid" in ''|*[!0-9]*) exit 2;; esac
case "$config" in /*) ;; *) exit 2;; esac
[ -f "$config" ] && [ "$(stat -c '%u:%a' "$config")" = 0:600 ] || {
 echo "Expected a root-owned config with permissions 600" >&2; exit 1;
}
[ -d "$target" ] && [ "$(realpath "$target")" = "$target" ] || exit 2
case "$target" in /mnt/*/*) ;; *) exit 2;; esac
if mountpoint -q "$target"; then
 [ "$(findmnt -n -o SOURCE --target "$target")" = marquee-debrid ] && exit 0
 echo "Use an empty directory inside a dataset, not an existing mount" >&2
 exit 1
fi
[ -z "$(find "$target" -mindepth 1 -maxdepth 1 -print -quit)" ] || exit 1
[ -c /dev/fuse ] || { echo 'Host FUSE is unavailable' >&2; exit 1; }
rclone --config "$config" lsf rd:torrents --max-depth 1 >/dev/null
exec rclone --config "$config" mount rd:torrents "$target" --daemon --daemon-wait 45s \
  --devname marquee-debrid --read-only --allow-other --gid "$gid" \
  --file-perms 0440 --dir-perms 0550 --dir-cache-time 5m --poll-interval 0 \
  --vfs-cache-mode off --buffer-size 8M
