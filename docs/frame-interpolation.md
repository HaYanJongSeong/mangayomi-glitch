# Frame interpolation (adaptive built-in + adaptive MAKO)

There are two independent on/off switches under Settings › Glitch › Upscale ›
Anime (also shown in the player's Glitch tab):

| Switch | Stored as | What it runs |
| --- | --- | --- |
| **Frame interpolation (adaptive)** / `프레임 보간 (적응형)` | `glitch_frame_interpolation_mode` (`true`/`false`) | Built-in mpv `vf` filter; desktop blends (`framerate`), Apple uses `vt_interpolate` |
| **MAKO frame interpolation (adaptive)** / `MAKO 프레임 보간 (적응형)` | `glitch_external_player_mode` (`true`/`false`) | External mpv (Vulkan output) with MAKO's adaptive frame generation |

There are no Low/High levels and no multiplier or tier to pick. Android hides
the built-in toggle. Legacy saved values migrate: `framerate`, `minterpolate`
and `vtFrameInterpolation` count as **on** (`off` stays off); legacy
`glitch_external_player_mode` values `mako` count as on, `lsfg` and `off` as
off. `settings backup` includes both files.

## Shared adaptive rule: target the display refresh rate

The output target is **not** a fixed 2×. It is the display refresh rate reported
by Flutter (`Display.refreshRate`, rounded; fallback 60 Hz when missing or
outside 30–240 Hz):

* 60 Hz display → target 60 fps (30 fps source → 60, 24 fps source → 60);
* 120 Hz display → target 120 fps; 144 Hz → 144 fps;
* source already at or above the target (for example 60 fps on 60 Hz, or
  59.94 fps) → **nothing happens** (built-in: no filter is added; MAKO:
  adaptive target needs no generated frames).

Pure helpers in `lib/glitch/providers/video_enhance_glitch.dart`:
`displayRefreshRateGlitch`, `frameInterpolationTargetFpsGlitch`,
`frameInterpolationAdaptiveSupportedGlitch`, `frameInterpolationFilterGlitch`,
`decodeFrameInterpolationAdaptiveGlitch`.

## Built-in adaptive filter

`VideoEnhanceRuntimeGlitch` (`lib/glitch/modules/anime/video_enhance_glitch.dart`)
listens to `videoInterpolationAdaptiveProviderGlitch` and to mpv's
`container-fps`. When the switch is on and the target is above the source fps,
after the first frame it runs

```
vf add @glitchfi:framerate=fps=<display Hz>     # Apple: @glitchfi:vt_interpolate
```

and removes it with `vf remove @glitchfi` when the switch is turned off, the
source is already at/above the target, or the video changes. The `@glitchfi`
label keeps any other `vf` chain entries (for example from `mpv.conf`) intact;
the filter is inserted at the end of the chain, before libmpv's own conversion.
Direct `setProperty` of `vf` is avoided because it would replace an external
filter list.

Frame blending (`framerate`) is used because it is the only CPU filter that is
safe in realtime; measured `minterpolate` (motion compensated, single threaded)
was 0.58× realtime at 640×360 and 0.13× at 720p, so offering it as the adaptive
default would freeze playback before any load guard could react. If mpv rejects
the filter, a toast says frame interpolation could not be applied.

### Overload guard (automatic load handling)

The guard watches `frame-drop-count` over a 4 second window. If the number of
dropped frames reaches `source fps × 4` (120 at 30 fps), adaptive interpolation
turns itself off for that video with a toast. A new video (changed
`container-fps`) or turning the switch off and on again retries. The overlay
stats (`Overlay stats` / `오버레이 통계`) show `Adaptive` / `적응형` while the
filter is running, and the source → shown fps line when they differ.

## MAKO adaptive (external mpv)

`lsfg-vk` and MAKO Renderer are Vulkan implicit layers, so they only see a
Vulkan swapchain. The Linux app renders Flutter with Impeller's OpenGLES
backend and `media_kit_video` renders libmpv through its OpenGL render API into
a Flutter texture — there is no Vulkan swapchain, so a Vulkan layer cannot
attach to the embedded player. The MAKO switch therefore uses an external mpv:

* When on, `AnimePlayerView._openMedia` resolves the stream URL and headers as
  usual (including the HLS proxy and Mihon roots) and hands them to a separate
  mpv process instead of opening the embedded player. Torrent playback stays
  in the app.
* Executable lookup: `MANGAYOMI_MPV`, `~/.local/bin/mpv`, `/usr/bin/mpv`,
  `/usr/local/bin/mpv`, then `PATH`; if none is found the app toasts and falls
  back to the in-app player.
* Arguments: `--no-config --force-window=yes --keep-open=no --vo=gpu
  --gpu-api=vulkan --gpu-context=x11vk` (or `waylandvk` when `DISPLAY` is
  empty) `--hwdec=auto-safe --osc=yes --osd-level=1 --title=... --start=<pos>
  --input-ipc-server=<socket>`, plus `--user-agent`, `--referrer` and
  `--http-header-fields` from the stream headers.
* Environment (`ExternalMpvGlitch.environmentFor(targetFps: displayHz)`):
  `ENABLE_MAKO=1 MAKO_ENV=1 MAKO_FRAME_GENERATION_MODEL=mako-fg
  MAKO_FRAME_GENERATION_ENABLED=1 MAKO_FRAME_GENERATION_PROVISIONED=1
  MAKO_ADAPTIVE=1 MAKO_TARGET_FPS=<display Hz>
  MAKO_ADAPTIVE_TARGET_REFRESH_RATE=0 MAKO_FLOW_SCALE=0.8
  MAKO_FG_MODE=balanced DISABLE_LSFGVK=1 DISABLE_LSFG=1
  DISABLE_MAKO_SPATIAL_SCALING=1`.
  No `MAKO_MULTIPLIER` is passed: MAKO's adaptive scheduler chooses the
  multiplier needed to reach the target (up to its own 3× default cap) and
  sheds load automatically when the GPU cannot keep up. The app passes the
  display refresh rate so the target is the same 60/120/144 Hz rule as the
  built-in path, even when MAKO cannot read the display itself.
* The app reads `time-pos` from mpv's IPC socket (`observe_property`), updates
  the in-app position, and saves the last position when mpv exits; closing the
  player or changing episode kills the mpv process. lsfg-vk was removed from
  the UI in favour of MAKO.

### Verified on Miriam (2026-12-26)

* mpv 0.41.0 (Fedora RPM, extracted to
  `~/ShareDrive/Hermes/.hermes/tools/mpv/root` with its private libs
  `libmujs`, `liblua-5.1`, `libuchardet`, `libXpresent`; wrapper
  `~/ShareDrive/Hermes/.hermes/tools/mpv/mpv` symlinked as `~/.local/bin/mpv`).
* MAKO Renderer 5.9.0 / MAKO FG V1.34, RTX 3070, Xvfb, with the exact adaptive
  environment above (`MAKO_ADAPTIVE=1 MAKO_TARGET_FPS=60
  MAKO_ADAPTIVE_TARGET_REFRESH_RATE=0`):
  `target-driven frame generation enabled; mode=adaptive, target=60 fps,
  maximum multiplier=3x`; after the 3 s stabilization window it logged
  `operation=adaptive-ramp ... generated_limit=1` and
  `adaptive-ramp-accepted ... previous_output_fps=30.0004
  current_output_fps=60` for the 640×360 30 fps sample.
* Xvfb caps presentation at ~30 fps, so a 60 fps source could not be presented
  above 30 fps there; the "source at/above the target generates no frames"
  case is handled by MAKO's target-driven scheduler (target 60, base 60 → no
  generated outputs) and by `frameInterpolationTargetFpsGlitch` for the
  built-in path (unit tested).

### Limitations of the external path

* It is a separate mpv window: the in-app player controls, overlays, custom
  buttons, AniSkip and subtitle/audio track selection do not apply to it; mpv
  uses its own OSC and track selection. Subtitles are whatever mpv finds in
  the stream (external subtitle files selected in the app are not forwarded).
* Torrent playback stays in the in-app player.
* The external window is not embedded; the app's player screen stays behind
  it and shows no video while mpv runs.

## Measured cost (in-app filters, 2026-12-25)

Measured on the Miriam desktop (AMD Ryzen 5 5600X, 12 threads), using the
`libmpv.so.2` bundled in the 0.9.666 AppImage, `vo=null`, `--untimed`,
`testsrc2` H.264 samples; timings are wall clock for the whole clip (CPU time
was ~1 core for minterpolate):

| Sample | Off | `framerate` (blend) | `minterpolate` (motion) | `minterpolate`, `mi_mode=blend` |
| --- | --- | --- | --- | --- |
| 640×360, 30 fps, 8 s | 0.078 s (103× realtime) | 0.056 s (142×) | 13.68 s (0.58× realtime) | 0.275 s (29×) |
| 1280×720, 30 fps, 3 s | 0.081 s (37×) | 0.060 s (50×) | 23.07 s (0.13×) | – |

Realtime playback (`--untimed=no`, 640×360 30 fps): `framerate` reports
`estimated-vf-fps=60.000` and `frame-drop-count=0`; `minterpolate` also reports
60 fps but the drop counter climbs to ~124 after 5.5 s and at 720p it is much
worse. That is why the adaptive option uses `framerate` by default; there is no
motion-interpolated level to select.

## Verification

```bash
flutter test test/glitch/modules/anime/video_enhance_glitch_test.dart \
  test/glitch/modules/anime/video_enhance_tiles_glitch_test.dart \
  test/glitch/services/external_mpv_glitch_test.dart
flutter analyze --no-pub --no-fatal-infos --no-fatal-warnings
flutter build linux --release --no-pub
```

The unit/widget tests cover the filter strings, the display-refresh target
(60/120/144 Hz, source at/above target → off), the on/off switch labels and
tiles, legacy value migration, the external mpv adaptive environment/argument
builders, and a runtime test that adds the filter on playback, removes it for
a 60 fps source on 60 Hz, re-adds it for 30 fps and removes it when the switch
is turned off. The adaptive MAKO command line was verified under Xvfb as
described above.
