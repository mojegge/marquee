# Real-Debrid library in Jellyfin on TrueNAS SCALE

This optional mount exposes the files in your account's torrents folder. Marquee search results do not create files. Jellyfin stores metadata and may cache or transcode during playback.

1. In the SCALE host shell as root, confirm that `rclone mount --help` works and `/dev/fuse` exists. Stop if either is absent. Avoid modifying the appliance OS. Check the Jellyfin app's numeric group ID and replace 568 below if different.
2. Use an admin-only dataset for the script and configuration. Keep both outside all shared, web and media folders. Substitute your pool and dataset paths throughout. Create an empty subdirectory inside a separate media dataset as the mount point. Give Jellyfin traversal permission on its parents.
3. Save [mount-debrid.sh](mount-debrid.sh) as a root-owned file in the private dataset. In the host shell run the following commands.

```sh
umask 077
rclone config --config /mnt/POOL/private/rd.conf
chmod 600 /mnt/POOL/private/rd.conf
sh /mnt/POOL/private/mount-debrid.sh /mnt/POOL/private/rd.conf /mnt/POOL/media/rd 568
```

In the interactive config create a remote named `rd`, type WebDAV, vendor Other, URL `https://dav.real-debrid.com/`. Use the WebDAV username and password from your account. The password stored by rclone is reversible. Never share that file.

4. Verify `ls /mnt/POOL/media/rd` shows the expected folders. In Apps → Jellyfin → Edit → Storage, add the mount directory as a **read-only Host Path** at `/media/rd`. Restart Jellyfin after mounting. Check the directory inside its app shell before scanning.
5. In Jellyfin Dashboard → Libraries add a dedicated Mixed Movies and Shows library for `/media/rd`. Restrict its users. Mixed release names may require manual identification. Disable real-time monitoring and intensive video analysis for this remote library. Set a scheduled library scan, for example hourly. Remote folders refresh after five minutes on access.
6. In SCALE Init/Shutdown Scripts add the same shell command starting with `sh` as a Post Init command with a 180-second timeout. After reboot verify both host and app listings. If Jellyfin starts before the mount, restart the app after the mount is ready. A container with private mount propagation cannot see a late mount. Avoid scanning while disconnected. Avoid simultaneous Real-Debrid playback from different public IPs.

To disconnect, remove the library and Host Path from Jellyfin, disable the startup command, then unmount with `umount /mnt/POOL/media/rd`. This does not delete remote files.
