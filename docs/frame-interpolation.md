# Frame interpolation (mpv video filter + external mpv MAKO/lsfg)

The desktop player can raise the frame rate of a video from Settings › Glitch ›
Anime › **Frame interpolation** (`프레임 보간`). The setting is stored as
`glitch_frame_interpolation_mode` next to the other Glitch settings, so it is
included in backups and Live Sync like the upscale mode.

| Choice | Value | mpv filter | Cost |
| --- | --- | --- | --- |
| Off | `off` | – | – |
| Low (frame blending) | `framerate` | `@glitchfi:framerate=fps=<target>` | low (CPU, slice-threaded) |
| High (motion interpolation) | `minterpolate` | `@glitchfi:minterpolate=fps=<target>` | high (CPU, single-threaded) |

Apple keeps its existing `VTFrameInterpolation` choice. Android is not offered a
frame interpolation choice (the tile is hidden when a platform has only Off).

The picker shows what each level does and what it costs under the setting row
and on every option. The overlay stats (`Overlay stats` / `오버레이 통계`) show
the active level, or `(inactive)` when the filter is not running.

## Adaptive target: the display refresh rate

The output fps is **not** a fixed 2×. It is the display refresh rate reported
by Flutter (`Display.refreshRate`, rounded; fallback 60 Hz when missing or
outside 30–240 Hz):

* 60 Hz display → target 60 fps (30 fps source → 60, 24 fps source → 60);
* 120 Hz display → target 120 fps; 144 Hz → 144 fps;
* source already at or above the target (for example 60 fps on 60 Hz, or
  59.94 fps) → **interpolation is off** (the filter is removed, no toast);
* source fps is read from mpv's `container-fps`; the filter is re-evaluated
  when it changes (new video).

Pure helpers in `lib/glitch/providers/video_enhance_glitch.dart`:
`displayRefreshRateGlitch`, `frameInterpolationTargetFpsGlitch`,
`frameInterpolationDownshiftGlitch`.

## How it is applied

`VideoEnhanceRuntimeGlitch` (`lib/glitch/modules/anime/video_enhance_glitch.dart`)
listens to `videoInterpolationModeProviderGlitch` and to mpv's `container-fps`.
When a mode with a filter is selected and the target is above the source, after
the first frame it runs the mpv command

```
vf add @glitchfi:<filter>          # fps = display refresh rate
```

and removes it with `vf remove @glitchfi` when the mode changes, is turned
off, or the source is already at/above the target. The `@glitchfi` label keeps
any other `vf` chain entries (for example from `mpv.conf`) intact; the filter
is inserted at the end of the chain, before libmpv's own conversion. Direct
`setProperty` of `vf` is avoided because it would replace an external filter
list.

If mpv rejects the filter (for example on a build without
`libavfilter`/the filter, or for an unsupported mode), a toast says the mode
could not be applied instead of failing silently.

### Overload guard and automatic downshift

The guard watches `frame-drop-count` over a 4 second window. If the number of
dropped frames reaches `source fps × 4` (120 at 30 fps), the level steps down
automatically:

* High (`minterpolate`) → Low (`framerate`), with a toast;
* Low (`framerate`) → Off, with a toast.

A new video (changed `container-fps`) or a new pick in the setting retries
from the requested level. The overlay stats show the level actually running.

## External mpv: MAKO / lsfg-vk frame generation

`lsfg-vk` and MAKO Renderer are Vulkan implicit layers, so they only see a
Vulkan swapchain. The Linux app renders Flutter with Impeller's OpenGLES
backend and `media_kit_video` renders libmpv through its OpenGL render API into
a Flutter texture (EGL/FBO, `vo: libmpv`). There is no Vulkan swapchain, so a
Vulkan layer cannot attach to the embedded player (verified with `LSFGVK_ENV=1`:
the app starts with `Using the Impeller rendering backend (OpenGLESSDF)` and
never creates a lsfg-vk log).

Because of that, the app offers an **external mpv** path:

Settings › Glitch › Player › **External player (MAKO/lsfg)**
(`glitch_external_player_mode`: `off` / `mako` / `lsfg`).

When set, `AnimePlayerView._openMedia` resolves the stream URL and headers as
usual (including the HLS proxy and Mihon roots), then hands them to a separate
mpv process instead of opening the embedded player:

* executable lookup: `MANGAYOMI_MPV`, `~/.local/bin/mpv`, `/usr/bin/mpv`,
  `/usr/local/bin/mpv`, then `PATH`; if none is found the app toasts and falls
  back to the in-app player;
* arguments: `--no-config --force-window=yes --keep-open=no --vo=gpu
  --gpu-api=vulkan --gpu-context=x11vk` (or `waylandvk` when `DISPLAY` is
  empty) `--hwdec=auto-safe --osc=yes --osd-level=1 --title=... --start=<pos>
  --input-ipc-server=<socket>`, plus `--user-agent`, `--referrer` and
  `--http-header-fields` from the stream headers;
* environment for **MAKO**: `ENABLE_MAKO=1 MAKO_ENV=1
  MAKO_FRAME_GENERATION_MODEL=mako-fg MAKO_FRAME_GENERATION_ENABLED=1
  MAKO_FRAME_GENERATION_PROVISIONED=1 MAKO_MULTIPLIER=2 MAKO_FLOW_SCALE=0.8
  MAKO_FG_MODE=balanced MAKO_ADAPTIVE=0 DISABLE_LSFGVK=1 DISABLE_LSFG=1
  DISABLE_MAKO_SPATIAL_SCALING=1`;
* environment for **lsfg-vk**: `LSFGVK_ENV=1 LSFGVK_DLL_PATH=<Lossless
  Scaling/lsfg-vk.dll> LSFGVK_MULTIPLIER=2 LSFGVK_FLOW_SCALE=0.8
  DISABLE_MAKO=1`;
* the app reads `time-pos` from mpv's IPC socket (`observe_property`), updates
  the in-app position, and saves the last position when mpv exits; closing the
  player or changing episode kills the mpv process.

### Verified on Miriam (2026-12-26)

* mpv 0.41.0 (Fedora 45 RPM, extracted to
  `~/ShareDrive/Hermes/.hermes/tools/mpv/root` with its private libs
  `libmujs`, `liblua-5.1`, `libuchardet`, `libXpresent`; wrapper
  `~/ShareDrive/Hermes/.hermes/tools/mpv/mpv` symlinked as `~/.local/bin/mpv`).
* MAKO Renderer 5.9.0 / MAKO FG V1.34, RTX 3070, Xvfb, 640×360 30 fps sample:
  `MAKO Renderer: render layer active`, `operation=fixed-plan base_fps=30.0015
  multiplier=2 observed_output_fps=60.0029`.
* The exact app command line (including `--start=1.000`,
  `--input-ipc-server`, `--osc=yes`, `--hwdec=auto-safe`) was run under Xvfb:
  MAKO active, 30 → 60 fps, and 130 `time-pos` IPC samples were received.
* lsfg-vk 2.0.0 is installed (`~/.local/bin/lsfg-run`), but the Lossless
  Scaling folder currently has no `lsfg-vk.dll` (Steam updated to the original
  app), so the lsfg mode could not be exercised end to end; the environment
  path is the same one verified earlier with vkcube.

### Limitations of the external path

* It is a separate mpv window: the in-app player controls, overlays, custom
  buttons, AniSkip and subtitle/audio track selection do not apply to it; mpv
  uses its own OSC and track selection. Subtitles are whatever mpv finds in
  the stream (external subtitle files selected in the app are not forwarded).
* Torrent playback stays in the in-app player.
* The external window is not embedded; the app's player screen stays behind
  it and shows no video while mpv runs.
* MAKO/lsfg are 2× fixed multipliers in this path; the adaptive display-refresh
  target applies to the in-app mpv filters above.

## Measured cost (in-app filters)

Measured on 2026-12-25 on the Miriam desktop (AMD Ryzen 5 5600X, 12 threads),
using the `libmpv.so.2` bundled in the 0.9.666 AppImage, `vo=null`, `--untimed`,
`testsrc2` H.264 samples; timings are wall clock for the whole clip (CPU time
was ~1 core for minterpolate):

| Sample | Off | Low (`framerate`) | High (`minterpolate`, default `mi_mode=mci`) | `minterpolate`, `mi_mode=blend` |
| --- | --- | --- | --- | --- |
| 640×360, 30 fps, 8 s | 0.078 s (103× realtime) | 0.056 s (142×) | 13.68 s (0.58× realtime) | 0.275 s (29×) |
| 1280×720, 30 fps, 3 s | 0.081 s (37×) | 0.060 s (50×) | 23.07 s (0.13× realtime) | – |

Realtime playback (`--untimed=no`, 640×360 30 fps): Low reports
`estimated-vf-fps=60.000` and `frame-drop-count=0`; High also reports 60 fps but
the drop counter climbs to ~124 after 5.5 s (the 4 s guard sees roughly 90–120
drops and steps down). At 720p High is much worse.

Practical guidance: **Low** is safe for realtime playback (it blends adjacent
frames; it is not motion compensated). **High** uses FFmpeg's motion-compensated
interpolation and is single-threaded, so it is only usable on low-resolution
material on a fast core; the UI marks it as high CPU load and the overload
guard steps it down when frames start dropping.

## Limitations (in-app filters)

* Motion estimation is CPU-only (FFmpeg `minterpolate`); the GPU is not used by
  the filter. `lsfg-vk`/MAKO cannot be attached to the player's OpenGL texture
  — use the external mpv option for that.
* High is not recommended above ~360p–480p on current desktop CPUs; expect it
  to step down at 720p and above.
* Combinations with external `mpv.conf` `vf` filters and shader upscales were
  not exhaustively tested; the labeled `vf add`/`remove` only touches its own
  entry. (Shaders use `glsl-shaders`, a separate chain.)
* Android has no such setting; Apple uses `VTFrameInterpolation` instead.

## Verification

```bash
flutter test test/glitch/modules/anime/video_enhance_glitch_test.dart \
  test/glitch/modules/anime/video_enhance_tiles_glitch_test.dart \
  test/glitch/services/external_mpv_glitch_test.dart
flutter analyze --no-pub --no-fatal-infos --no-fatal-warnings
flutter build linux --debug --no-pub
```

The unit/widget tests cover filter strings, the display-refresh target
(60/120/144 Hz, source at/above target → off), the downshift ladder,
per-platform choices, localized labels and cost text, the row/picker UI, and a
runtime test that applies the filter on playback
(`vf add @glitchfi:minterpolate=fps=60.000`), removes it when the source is
60 fps on a 60 Hz display, swaps it live and removes it when turned off. The
external mpv environment/argument builders are unit-tested; the mpv + MAKO
command line was verified under Xvfb as described above.
