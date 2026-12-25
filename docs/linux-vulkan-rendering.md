# Linux Vulkan (Impeller) rendering — Flutter 3.50.4 investigation

The Linux desktop app cannot switch to Impeller's Vulkan backend with the
Flutter SDK it builds against (3.50.4). There is no run/build flag or
environment variable that selects Vulkan on the Linux GTK embedder; the app
stays on Impeller's OpenGL ES backend (`OpenGLESSDF`) or, with Impeller
disabled, Skia's OpenGL backend. Because the process never creates a Vulkan
instance or swapchain, `lsfg-vk` / MAKO frame-generation layers cannot attach
to the app or to its embedded media_kit player.

Checked 2026-12-25 on the Miriam desktop (Bazzite/Fedora 45, RTX 3070) with
Flutter 3.50.4 (framework `fd84ba6db8`, engine `9cd60c2018`, Dart 3.14.4) and
the debug Linux bundle under `Xvfb` with an isolated `HOME`.

## What the SDK actually offers

| Mechanism | Linux behaviour (3.50.4) |
| --- | --- |
| `flutter run --enable-impeller` | Documented as ignored outside Android/iOS. The Linux engine already defaults Impeller to on (`fl_dart_project.cc`: `self->enable_impeller = TRUE`). |
| `flutter build linux` | No renderer/Impeller option exists. |
| `FLUTTER_LINUX_RENDERER` | Only `software` is recognised; anything other than `opengl` prints `Unknown renderer type '...', defaulting to opengl`. `fl_engine.cc` only ever sets `kSoftware` or `kOpenGL`. |
| Engine switch `--impeller-backend=vulkan` | Parsed into `Settings::requested_rendering_backend` (`shell/common/switch_defs.h`, `switches.cc`), but only read by the Android and `flutter_tester` shells (`shell/platform/android/flutter_main.cc`, `shell/testing/tester_main.cc`). The Linux embedder ignores it. |
| `FLUTTER_ENGINE_SWITCHES` / `FLUTTER_ENGINE_SWITCH_<n>` | Reaches the engine (values omit the leading `--`), e.g. `--enable-impeller=false` works, but there is no Vulkan option to send. |

Source-level constraints in `engine/src/flutter/shell/platform/linux/`:

* `fl_engine.cc` builds only a `kOpenGL` or `kSoftware` `FlutterRendererConfig`;
  `fl_engine_start()` returns `Unsupported renderer type` for `kVulkan` and
  `kMetal`. When Impeller is enabled it always adds `--enable-impeller` and
  `--impeller-use-sdfs`, producing the `OpenGLESSDF` backend.
* `fl_view.cc` has only software, OpenGL and Wayland subsurface renderers.
  There is no Vulkan manager/surface file and no Vulkan call in the Linux
  embedder (the only `kVulkan` occurrence is the rejected `switch` case).
* Git history in the installed SDK has no Linux Vulkan embedder commit. The
  recent Linux Impeller work is default-on and SDF only: `fa137457bad`
  ("Turn linux impeller on by default"), `dcae056e7ef` ("adds linux impeller
  project flag"), `a760f441ff1` ("opts the linux embedder into sdf rendering").
* Even though `libflutter_linux_gtk.so` contains shared Impeller/embedder
  Vulkan strings (`Using the Impeller rendering backend (Vulkan).` is present
  in the binary), the GTK shell never selects that path and does not export
  the embedder API (`FlutterEngineRun` is not exported), so an app fork cannot
  call a Vulkan embedder path either.

Upstream Flutter has open work for Linux/GTK Vulkan (issue `flutter/flutter#181711`
and draft/opt-in PRs `#183382`, `#189584`, `#193405` at the time of this check),
but none of it is in 3.50.4.

## Runtime checks

Run from the repo with the debug bundle and the AppImage's bundled `libmpv` on
`LD_LIBRARY_PATH`, under `Xvfb` with a throwaway `HOME`:

```bash
xvfb-run -a -s "-screen 0 1280x800x24" \
  env FLUTTER_ENGINE_SWITCHES=1 FLUTTER_ENGINE_SWITCH_1=impeller-backend=vulkan \
  build/linux/x64/debug/bundle/mangayomi-glitch
```

| Environment | Renderer log line | Result |
| --- | --- | --- |
| baseline | `Using the Impeller rendering backend (OpenGLESSDF).` | UI renders normally |
| `FLUTTER_LINUX_RENDERER=vulkan` | warning `Unknown renderer type 'vulkan', defaulting to opengl` + `OpenGLESSDF` | identical screenshot to baseline |
| `FLUTTER_ENGINE_SWITCHES=1`, `FLUTTER_ENGINE_SWITCH_1=impeller-backend=vulkan` | `OpenGLESSDF`, no error/warning | identical screenshot to baseline |
| `FLUTTER_ENGINE_SWITCH_1=impeller-backend=opengles` | `OpenGLESSDF` | identical screenshot to baseline |
| `FLUTTER_ENGINE_SWITCH_1=enable-impeller=false` | no Impeller line (legacy Skia OpenGL path) | UI still renders; proves the switch plumbing works |
| `FLUTTER_ENGINE_SWITCH_1=enable-vulkan-validation` | `OpenGLESSDF` | ignored because no Vulkan backend |

The screenshots for baseline, `FLUTTER_LINUX_RENDERER=vulkan` and
`impeller-backend=vulkan` were byte-identical (SHA-256
`49ddba8c1b945c555c9a25c2bbf57ef2806ee5f67a408bf12d63b9015a8b6e81`).

### lsfg-vk / MAKO layer attempts

Tested the app with `LSFGVK_ENV=1` (environment profile) and with
`VK_INSTANCE_LAYERS=VK_LAYER_LSFGVK_frame_generation` +
`VK_LAYER_PATH=~/.local/share/vulkan/implicit_layer.d` and debug logging. No
`(lsfg-vk)` line appeared in the app log and no layer log file was created,
because the process never calls `vkCreateInstance` — there is no Vulkan
instance for the layer to hook.

## Alternatives

1. **Keep frame interpolation in mpv (current).** The existing
   `@glitchfi:framerate` / `@glitchfi:minterpolate` `vf` filters (documented
   in `docs/frame-interpolation.md` on the `feat/frame-interpolation-levels`
   branch) work inside media_kit's libmpv output. They use CPU, not GPU.
2. **Separate mpv window using Vulkan output (implemented).** The bundled
   `libmpv.so.2` includes mpv's Vulkan output (`vo=gpu`, `gpu-api=vulkan`,
   `gpu-context=x11vk`/`waylandvk`; strings contain `video/out/vulkan/`).
   A probe with `vo=gpu`, `gpu-api=vulkan`, `gpu-context=x11vk`, `wid`-less
   window and 640×360 H.264 sample created a Vulkan instance/device and
   configured `VO: [gpu]` on the RTX 3070. With `LSFGVK_ENV=1` the lsfg-vk
   layer logged `Loaded lsfg-vk layer version 2.0.0`, `Hooked new Vulkan
   instance creation`, `Hooked new Vulkan device creation` and `Hooked new
   Vulkan swapchain creation` for that mpv swapchain. The app now ships this
   as Glitch › Upscale › Anime › **MAKO frame interpolation (adaptive)**: it
   launches a separate mpv with Vulkan output under MAKO's adaptive scheduler
   (see `docs/frame-interpolation.md`). Verified with mpv 0.41.0 +
   MAKO Renderer 5.9.0: 30 fps source, target 60 fps → adaptive ramp to 60 fps.
   It loses in-app overlays/controls over the video surface.
3. **Wait for / track upstream Flutter Linux Vulkan.** When a Flutter release
   ships the opt-in GTK Vulkan embedder, re-run the checks above with
   `--impeller-backend=vulkan` (or the released equivalent) and then attach
   `lsfg-run` to the app process; no app-level rendering change should be
   needed, only a new build with that SDK.
4. **A custom engine build is not viable for this fork.** The Linux GTK shell
   has no Vulkan surface/swapchain implementation and the shared library does
   not export the embedder API; adding it belongs upstream (see PRs above),
   not in the app repository.

## Reproduction notes

* `FLUTTER_ENGINE_SWITCH_<n>` values must not include the `--` prefix;
  `shell/platform/common/engine_switches.cc` prepends `--`. Passing
  `--impeller-backend=vulkan` there silently becomes `----impeller-backend=vulkan`.
* Set an isolated `HOME`/`XDG_*` when running the debug bundle so the user's
  Isar DB and settings are untouched.
* The debug bundle needs `libmpv.so.2` from the AppImage (or system libmpv) in
  `LD_LIBRARY_PATH`; the build directory itself does not bundle it.

## Experimental fork engine (linux-vulkan-renderer-3.50.4) — not shipped in 0.9.666+glitch-miriam.6

On 2026-12-26 an engine fork proved that the GTK embedder can present Impeller's
Vulkan backend directly:

* Fork: `https://github.com/HaYanJongSeong/flutter`, branch
  `linux-vulkan-renderer-3.50.4`, commit `1444baa0a3d` (`[linux] Add
  experimental Vulkan renderer for the GTK embedder`, 8 files). It adds
  `fl_vulkan_manager.{h,cc}` / `fl_view_renderer_vulkan.{h,cc}` and
  `FLUTTER_LINUX_RENDERER=vulkan`; verified under Xvfb with an RTX 3070 and
  llvmpipe (`Impeller rendering backend (VulkanSDF)`, resize 1280x720 ->
  800x500 -> 1100x700).
* Why it is not integrated into the `.6` AppImage yet:
  1. Only a `host_debug_unopt` engine artifact exists (`libflutter_linux_gtk.so`);
     the AppImage needs a release/profile Linux-x64 engine build (`flutter_linux_gtk`
     for the release runtime) and an A/B validation on the real session.
  2. The minimal fork renderer does not implement `FlutterCompositor` layers,
     platform views or external textures (`external_texture_frame_callback`,
     `FlTexture`). The in-app media_kit `Video` texture would not render, which
     breaks normal playback; MAKO currently works because X11-embed puts mpv in
     a Vulkan child window (`docs/x11-embed-mako.md`).
  3. Only the X11 (XWayland) surface path was tested; the Wayland surface path
     is untested (and the user session is KDE Wayland, so it would force
     `GDK_BACKEND=x11` + `FLUTTER_LINUX_RENDERER=vulkan`).
  4. No vsync/frame-pacing tuning or unit tests for the new manager.
* Follow-up needed before it can ship: release engine build, compositor +
  external texture support (upstream #193003 / #189584 alignment), Wayland
  subsurface presentation, and app smoke tests (video, covers, input).
