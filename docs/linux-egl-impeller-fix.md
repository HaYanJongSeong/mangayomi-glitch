# Linux: H/W video rendering under Impeller (EGL context fix)

## Problem

On Linux the release build logs, at the start of every video, play:

```
media_kit: VideoOutput: EGL display or context is invalid.
media_kit: VideoOutput: S/W rendering.
```

Flutter 3.50.4 renders Linux with Impeller (`OpenGLESSDF`) on the raster
thread's own EGL context; the GTK platform thread has no current EGL context
when `media_kit_video`'s `VideoOutputManager.Create` handler runs. media_kit's
isolated-context H/W path therefore never initialized and every stream used
the S/W pixel-buffer copy path.

## Fix

`media_kit_video/linux/video_output.cc` in a fork of
`codeflation.com/april/media-kit` (glitch branch):

- fork: <https://github.com/HaYanJongSeong/media-kit> (branch `fix/linux-egl-impeller`)
- `b3e09a8d` — when no EGL context is current, obtain Flutter's EGL display
  from the default `GdkDisplay` (X11/Wayland platform display) and create a
  temporary 1x1 pbuffer GLES2 context to set up the isolated mpv render
  context/texture, then destroy the temporary context.
- `2cc62954` — on X11 the Flutter GTK embedder leaves its GDK GLX context
  current on the platform thread and Mesa returns `EGL_BAD_ACCESS` for
  `eglMakeCurrent()`; save/release the GLX context around the temporary EGL
  setup and restore it afterwards.

`pubspec.yaml` now points `media_kit`, `media_kit_video`,
`media_kit_libs_video` and the `media_kit` override at that fork commit.

## Verification (Linux debug build, Xvfb :93 + Mesa llvmpipe)

`flutter build linux --debug --no-pub` succeeded with Flutter 3.50.4.
Running the built bundle with an isolated HOME and playing a stream / local
video logs:

```
media_kit: VideoOutput: Flutter's EGL config ID: 4
media_kit: VideoOutput: Using Flutter's EGL config.
media_kit: VideoOutput: H/W rendering with isolated EGL context.
...
VideoOutput.Resize ... width: 1280, height: 720
```

No `EGL display or context is invalid.` / `S/W rendering.` lines appear and
the video frame renders and advances (20 s H.264 test clip: two screenshots
1 s apart, RMSE 0.19).

Note: Xvfb has no GPU, so this verifies the EGL H/W texture path selection
and rendering; real GPU output still needs a check on the Wayland session.
