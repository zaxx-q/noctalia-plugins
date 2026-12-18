# Hand Mirror

Check your camera from a Noctalia v5 bar widget or compositor shortcut.

Install Python 3 with Pillow 9.1 or newer and FFmpeg with Video4Linux2 support. Copying images also needs `wl-copy` from wl-clipboard. On Arch Linux the packages are `python`, `python-pillow`, `ffmpeg` and `wl-clipboard`.

```sh
noctalia msg plugins enable zaxx-q/hand_mirror
noctalia msg panel-toggle zaxx-q/hand_mirror:panel
```

Opening the panel starts the preview. It tries the lowest numbered `/dev/videoN` on first use and remembers the last working device path. If it disappears, choose another camera. Device numbers may change when you reconnect hardware. If you see an error, try another entry in the list. Some devices expose separate metadata nodes. Check access to the camera and close other apps using it before retrying.

- Scroll over the image to zoom from 1× to 3×. Drag to pan. Click the zoom value to reset.
- Use the flip button to switch orientation. Plugin settings control the default mirror orientation and save folder.
- Take a snapshot immediately or after 3, 5 or 10 seconds. Click the countdown to cancel.
- Review the frozen frame, then **Save**, **Copy** or **Discard** to return to live preview. Closing the panel discards an unconfirmed shot.

## Privacy and storage

The bundled Python helper opens the camera through FFmpeg only after the panel connects. It sends 640×480 frames at up to 20 fps through a same-user Unix socket in `$XDG_RUNTIME_DIR`. The image is center-cropped to 4:3. The helper stops capture during review and exits on close or disconnect. It uses no microphone or network.

Unsaved frames stay in memory. Save creates a private PNG in `~/Pictures/Snaps` by default, with the same mirror, crop and zoom as the preview. Copy sends the PNG to the Wayland clipboard, where a clipboard manager may keep it.

Inspired by [Loc Huynh’s Hand Mirror](https://github.com/hthienloc/dms-plugins/tree/main/handMirror). The helper implements the Noctalia pixel stream protocol demonstrated by the official Wallhaven plugin.
