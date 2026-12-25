# Frame interpolation (mpv video filter)

The desktop player can double the frame rate of a video from Settings › Glitch ›
Anime › **Frame interpolation** (`프레임 보간`). The setting is stored as
`glitch_frame_interpolation_mode` next to the other Glitch settings, so it is
included in backups and Live Sync like the upscale mode.

| Choice | Value | mpv filter | Cost |
| --- | --- | --- | --- |
| Off | `off` | – | – |
| Low (frame blending) | `framerate` | `@glitchfi:framerate=fps=<source×2>` | low (CPU, slice-threaded) |
| High (motion interpolation) | `minterpolate` | `@glitchfi:minterpolate=fps=<source×2>` | high (CPU, single-threaded) |

Apple keeps its existing `VTFrameInterpolation` choice. Android is not offered a
frame interpolation choice (the tile is hidden when a platform has only Off).

The picker shows what each level does and what it costs under the setting row
and on every option. The overlay stats (`Overlay stats` / `오버레이 통계`) show
the active level, or `(inactive)` when the filter is not running.

## Why not lsfg-vk / MAKO?

`lsfg-vk` and MAKO Renderer are Vulkan implicit layers, so they only see a
Vulkan swapchain. The Linux app renders Flutter with Impeller's OpenGLES
backend and `media_kit_video` renders libmpv through its OpenGL render API into
a Flutter texture (EGL/FBO, `vo: libmpv`). There is no Vulkan swapchain, so a
Vulkan layer cannot attach (verified with `LSFGVK_ENV=1`: the app starts with
`Using the Impeller rendering backend (OpenGLESSDF)` and never creates a
lsfg-vk log). Frame interpolation therefore has to live inside mpv.

## How it is applied

`VideoEnhanceRuntimeGlitch` (`lib/glitch/modules/anime/video_enhance_glitch.dart`)
listens to `videoInterpolationModeProviderGlitch` and to mpv's `container-fps`.
When a mode with a filter is selected, after the first frame it runs the mpv
command

```
vf add @glitchfi:<filter>          # fps = source fps × 2
```

and removes it with `vf remove @glitchfi` when the mode changes or is turned
off. The `@glitchfi` label keeps any other `vf` chain entries (for example from
`mpv.conf`) intact; the filter is inserted at the end of the chain, before
libmpv's own conversion. Direct `setProperty` of `vf` is avoided because it
would replace an external filter list.

If mpv rejects the filter (for example on a build without
`libavfilter`/the filter, or for an unsupported mode), a toast says the mode
could not be applied instead of failing silently.

### Overload guard

The existing guard watches `frame-drop-count` over a 4 second window. If the
number of dropped frames reaches `source fps × 4` (120 at 30 fps), the filter is
removed automatically and a toast says that frame interpolation was turned off
because too many frames are dropping. Switching to another mode retries.

## Measured cost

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
drops and can turn it off). At 720p High is much worse.

Practical guidance: **Low** is safe for realtime playback (it blends adjacent
frames; it is not motion compensated). **High** uses FFmpeg's motion-compensated
interpolation and is single-threaded, so it is only usable on low-resolution
material on a fast core; the UI marks it as high CPU load and the overload guard
turns it off when frames start dropping.

## Limitations

* Motion estimation is CPU-only (FFmpeg `minterpolate`); the GPU is not used by
  the filter. `lsfg-vk`/MAKO cannot be attached to the player's OpenGL texture.
* High is not recommended above ~360p–480p on current desktop CPUs; expect it
  to be auto-disabled at 720p and above.
* The filter doubles the source frame rate to a fixed `source × 2`; it does not
  adapt to display refresh rate.
* Combinations with external `mpv.conf` `vf` filters and shader upscales were
  not exhaustively tested; the labeled `vf add`/`remove` only touches its own
  entry. (Shaders use `glsl-shaders`, a separate chain.)
* Android has no such setting; Apple uses `VTFrameInterpolation` instead.

## Verification

```bash
flutter test test/glitch/modules/anime/video_enhance_glitch_test.dart \
  test/glitch/modules/anime/video_enhance_tiles_glitch_test.dart
flutter analyze --no-pub --no-fatal-infos --no-fatal-warnings
flutter build linux --debug --no-pub
```

The unit/widget tests cover filter strings, per-platform choices, localized
labels and cost text, the row/picker UI, and a runtime test that applies the
filter on playback (`vf add @glitchfi:minterpolate=fps=60.000`), swaps it live
and removes it when turned off. The mpv filter command itself was verified with
the AppImage's bundled `libmpv.so.2` against local 640×360 and 1280×720 samples
(`vf add @glitchfi:minterpolate=fps=60` accepted, `estimated-vf-fps` 30 → 60).
