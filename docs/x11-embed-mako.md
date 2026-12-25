# XWayland child-window embed for external mpv + MAKO

Goal: get a Vulkan swapchain with MAKO frame generation **inside** the
Mangayomi Glitch window without a Flutter Linux Vulkan backend.

Flutter 3.50.4 on Linux renders with Impeller OpenGL ES / Skia (see
`docs/linux-vulkan-rendering.md`); the app never creates a Vulkan instance, so
Vulkan implicit layers (MAKO Renderer, lsfg-vk) cannot attach. The adaptive
MAKO switch therefore hands playback to an external `mpv --vo=gpu
--gpu-api=vulkan`, which opens its own window. On X11/XWayland we can instead
embed that mpv output into a child window of the Flutter window: the app runs
with `GDK_BACKEND=x11`, asks the GTK runner for an X11 child window placed over
the video surface, and launches mpv with
`--wid=<xid> --gpu-api=vulkan --gpu-context=x11vk`. mpv then creates its
Vulkan swapchain inside that child window and MAKO's layer hooks it.

## Pieces

### Runner (`linux/my_application.cc`, `linux/main.cc`)

* The window content is a `GtkOverlay`: main child = `FlView`, overlay child =
  a hidden `GtkDrawingArea` (`embed_area`) that owns its own X11 `GdkWindow`.
  The area paints black and is only shown on demand.
* Method channel `glitch/x11_embed` (registered on the Flutter engine binary
  messenger):
  * `isAvailable` → bool: `GDK_IS_X11_DISPLAY(gdk_display_get_default())`
    (false on a native Wayland backend, so the Dart side falls back).
  * `show {x, y, width, height}` → int XID or null. Positions the area with
    `GtkOverlay` margins/size request, shows and realizes it, returns
    `gdk_x11_window_get_xid()`.
  * `updateRect {x, y, width, height}` → bool: moves/resizes the area after a
    Flutter layout change.
  * `hide` → bool: hides the area.
* `size-allocate` on the area stretches every child X window (mpv creates one
  inside the XID) to the area size via `XConfigureWindow`, multiplied by the
  GTK scale factor. mpv sees a ConfigureNotify and reconfigures its swapchain
  and letterboxing.
* `main.cc`: `MANGAYOMI_X11_EMBED=1` (any value except `0`) sets
  `GDK_BACKEND=x11` before GTK starts, unless the caller already set
  `GDK_BACKEND`. The app can also simply be started with `GDK_BACKEND=x11`.

### Dart

* `lib/glitch/services/x11_embed_glitch.dart`: `X11EmbedGlitch` wraps the
  channel (`isAvailable`, `show`, `updateRect`, `hide`). All errors
  (`MissingPluginException`, `PlatformException`) fall back to
  null/false/no-op. `MANGAYOMI_X11_EMBED=0` disables it.
* `lib/glitch/services/external_mpv_glitch.dart`:
  * `argumentsFor(..., int? wid)`: adds `--wid=<wid>` and forces
    `--gpu-context=x11vk` (mpv's `--wid` is X11/Windows only). The adaptive
    MAKO environment (`environmentFor`) is unchanged: `ENABLE_MAKO=1`,
    `MAKO_ENV=1`, `MAKO_FRAME_GENERATION_*`, `MAKO_ADAPTIVE=1`,
    `MAKO_TARGET_FPS=<display Hz>` etc.
  * `launch(..., int? wid)`: passes `wid` through and logs
    `External mpv: embedded in X11 child window 0x…`. If
    `MANGAYOMI_MAKO_DIAGNOSTICS=<path>` is set, adds
    `MAKO_PRESENT_DIAGNOSTICS=1` and `MAKO_PRESENT_DIAGNOSTICS_LOG=<path>` to
    mpv's environment for log-based verification.
* `lib/glitch/modules/anime/utils/external_mpv_playback_glitch.dart`:
  * `openEpisode(..., Rect? Function()? embedRect)`: if a video-surface rect is
    available and `X11EmbedGlitch.show(rect)` returns an XID, mpv is launched
    with that `wid`. If mpv is missing or launch throws, the area is hidden and
    playback falls back to the in-app player (or the separate mpv window when
    the area is unavailable, e.g. native Wayland).
  * `updateEmbedRect(Rect?)` follows window/orientation/docked-layout changes
    (rounded rect, only sent when changed); `close()` / process exit kills mpv
    and hides the area.
* `lib/modules/anime/anime_player_view.dart`: the player `Stack` is wrapped in
  a `KeyedSubtree` with a `GlobalKey`; `_externalEmbedRect()` converts its
  `RenderBox` to Flutter-view coordinates (logical px, the same coordinates GTK
  uses for margins). `openEpisode` receives `embedRect`; a post-frame callback
  on rebuilds and `didChangeMetrics` call `updateEmbedRect` while embedded.

## Layout consequences

* The mpv surface is a native X11 child window stacked above the Flutter view,
  so anything Flutter draws over the video rect (in-player controls, gamepad
  highlight/virtual cursor overlay, toasts) is hidden behind it and pointer
  clicks there go to mpv, not Flutter. mpv's own OSC (`--osc=yes`) draws its
  controls inside the area; Flutter controls outside the rect still work.
* Keyboard focus stays on the Flutter window (mpv's child window is not focused
  by the window manager), so Flutter shortcuts keep working; mpv keyboard
  bindings may not receive keys.
* The embedded area covers the whole player rect (letterboxed video is
  rendered by mpv inside it).

## Verification so far (no app launch)

* `flutter analyze --no-pub --no-fatal-infos --no-fatal-warnings` on the changed
  Dart files: no issues.
* `flutter test --no-pub test/glitch/services/external_mpv_glitch_test.dart
  test/glitch/services/x11_embed_glitch_test.dart`: 10 tests pass (includes
  `--wid` + `x11vk` args and channel fallbacks).
* `flutter build linux --debug --no-pub` (mg-build container): compiles the
  runner with the new channel and X11 code.
* Offscreen GTK probe (standalone `gtk_embed_harness.cc` mirroring the
  runner's `GtkOverlay` + `GtkDrawingArea` + XID + `--wid` path, not the app)
  under `xvfb-run` with `GDK_BACKEND=x11` and the same MAKO environment:
  * area XID `0x200008`, mpv child window `0xa00002` 800×450 mapped inside it;
  * MAKO log: `using profile with name '(environment)'`,
    `operation=surface-provenance … origin=xlib`,
    `swapchain-create-observed … requested_width=800 requested_height=450
    requested_present_mode=2`, `fg-model selected=MAKO FG V1.34`,
    `adaptive-plan … base_fps=30.0 target_fps=60`,
    `adaptive-ramp previous_generated_limit=0 generated_limit=1`,
    present sequence increments by 2 per source frame;
  * screenshot shows the test pattern exactly in the 800×450 area at
    (100, 60) inside the 1000×620 window.

Real-session frame pacing, overlay/input feel and GPU load still need a user
test with the app.

## Launch / test (user runs)

The installed AppImage does not contain the embed code yet (it still only
starts the separate mpv window); the command below is useful for checking the
X11 IME workaround and the existing external-mpv fallback before a rebuilt
bundle is installed. The embedded path itself needs a rebuilt app.

```sh
GDK_BACKEND=x11 GTK_IM_MODULE=xim XMODIFIERS=@im=fcitx \
GTK_IM_MODULE_FILE=$HOME/ShareDrive/Hermes/.hermes/tools/mangayomi-gtk3-immodules/immodules.cache \
MANGAYOMI_MAKO_DIAGNOSTICS=/tmp/mako-x11.log \
~/AppImages/mangayomi_glitch.appimage
```

Rebuilt fork bundle:

```sh
cd build/linux/x64/release/bundle
GDK_BACKEND=x11 ./mangayomi-glitch            # or MANGAYOMI_X11_EMBED=1 ./mangayomi-glitch
```

Then enable Glitch › Upscale › Anime › **MAKO frame interpolation (adaptive)**
and play a non-torrent episode. Check:

* video plays inside the app window (no separate mpv window);
* app log: `External mpv: embedded in X11 child window 0x…`;
* `/tmp/mako-x11.log`: `origin=xlib`, `swapchain-create-observed` with the
  video-area size, `fg-model selected`, `adaptive-plan` with `target_fps`, and
  `generated_presented`/sequence stepping (2× on a 60 Hz source at 60 Hz
  target, subject to present-mode pacing);
* window resize, fullscreen, docked settings panel, close/back, and the
  separate-window fallback when `MANGAYOMI_X11_EMBED=0` or on Wayland.

## Korean / CJK input under X11 (IME impact and workaround)

The AppImage bundles GTK 3 from the build host; its input-method modules live
in the distro-specific `…/gtk-3.0/3.0.0/immodules` directory, which does not
exist on Bazzite/Fedora. Without `GTK_IM_MODULE_FILE` GTK falls back to
`GtkIMContextSimple` and Korean input is impossible (see the
`im-wayland` packaging fix). The current desktop entry therefore exports
`GTK_IM_MODULE=wayland` and a cache that only lists `im-wayland.so`.

With `GDK_BACKEND=x11` the GTK backend is X11, and the Wayland immodule cannot
connect to a Wayland text-input protocol (GDK is not Wayland). Result: Korean
composition breaks in X11 mode even though the Wayland session works. Fix:

* Use the XIM module (`im-xim.so`) for the X11 backend: set `GTK_IM_MODULE=xim`
  and keep `XMODIFIERS=@im=fcitx` (already set by
  `~/.config/environment.d/90-fcitx-xim.conf`; fcitx5 exposes an XIM server on
  the X display, including XWayland). `im-xim.so` for GTK 3.24.41 was extracted
  from Ubuntu `libgtk-3-0t64_3.24.41-4ubuntu1.1_amd64.deb` (sha256
  `252ea56c06abca8f14a1976a584c53e6c8715196ca294afcf71bcd992895ba9d`) and
  added next to `im-wayland.so` in
  `~/.hermes/tools/mangayomi-gtk3-immodules/`; the cache there now lists both
  (entries generated with Ubuntu's `gtk-query-immodules-3.0`).
* `tool/package_linux_glitch.sh` AppRun now bundles both modules (searching
  `/usr/lib` and `/usr/lib64`), writes both cache entries, and picks
  `GTK_IM_MODULE=xim` on X11 (also when `MANGAYOMI_X11_EMBED=1` forces x11) and
  `wayland` on Wayland when `GTK_IM_MODULE` is not already set (or when the
  desktop entry forced `wayland` on an x11 backend).
* If XIM is unavailable in a session (no fcitx5 XIM frontend), the alternative
  is fcitx5's GTK immodule (`im-fcitx5.so`, from Ubuntu
  `fcitx5-frontend-gtk3_5.1.1-1build2_amd64.deb`, sha256
  `bee66b01a4533a64ba1dd284ae8ea8fcab9b3d16ec7faaaa0978fe1dfcaa7487`) with
  `GTK_IM_MODULE=fcitx`; it needs `libFcitx5GClient.so.2`, which this host does
  not currently have, so the XIM route is the zero-dependency workaround here.
* Note the mpv child window never receives input-method events; typing only
  matters on Flutter widgets (search, settings), which stay on the GTK X11
  window and use the selected immodule.

This IME behaviour under `GDK_BACKEND=x11` still needs a user check (type
Korean in a search field in X11 mode).
