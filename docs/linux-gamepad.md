# Linux gamepad support (in-app evdev) and pad UI

Mangayomi Glitch can be driven with a gamepad on Linux without Steam Input,
`xboxdrv`, `antimicrox` or any other OS-level key remapper: the app reads the
kernel evdev gamepad itself and injects the same logical keys a keyboard/remote
sends into Flutter's global key pipeline. Existing focus traversal, buttons,
dialogs, readers, the player and the TV screens therefore respond unchanged.
On top of that, a pad-optimised UI layer (hint bar, strong focus highlight,
item detail panel, virtual mouse cursor) appears while a gamepad is connected.

## Controls

| Gamepad | evdev | Action |
| --- | --- | --- |
| D-pad, hat (`ABS_HAT0X/Y`) | `BTN_DPAD_*`, `ABS_HAT0X/Y` | Arrow keys (focus traversal; page turn in the reader; seek/volume in the player) |
| A / ✕ (South) | `BTN_SOUTH` (0x130) | `enter` (activate focused widget) |
| B / ○ (East) | `BTN_EAST` (0x131) | `gameButtonB` (back) |
| Start / Options | `BTN_START` (0x13b) | `mediaPlayPause` (player play/pause) |
| Left / right stick | `ABS_X/Y`, `ABS_RX/RY` | Virtual mouse cursor movement (in-app) |
| L3 (left stick click) | `BTN_THUMBL` (0x13d) | Right click (secondary mouse button) |
| R3 (right stick click) | `BTN_THUMBR` (0x13e) | Left click (primary mouse button) |

Holding a direction repeats like a keyboard (400 ms delay, then every 100 ms).
Confirm, Back and Play never repeat, so a held button cannot activate twice or
pop two routes. Back (`gameButtonB`) is handled by
`GamepadBackGlitch` at the root of the desktop app (`GoRouter.canPop()` →
`GoRouter.pop()`), mirroring the mouse back button; dialogs, TV menus and any
inner focus handler consume it first.

The analog sticks no longer move focus. They drive an in-app virtual mouse
cursor: both sticks move it (the more deflected one wins), with a 0.18
deadzone and a 1.6 power curve up to 1000 px/s. The cursor is injected through
`GestureBinding.handlePointerEvent` at its position, so buttons, covers,
reader pages and player controls react exactly like a real mouse — without
moving the desktop cursor or touching other applications. R3 is the primary
(left) click and L3 the secondary (right) click. The cursor hides after 4 s
without stick/click input.

## Why gamepad input did not reach the app before

Two independent gates dropped input even though the reader opened the device:

1. **Window focus gate.** The adapter ignored every control while
   `window_manager` reported the window unfocused. On this desktop the focus
   events arrive late/incorrectly (for example `focused=false` while the app
   was on screen), so presses were logged as `ignored ... window unfocused`.
   The gamepad now behaves like a media remote: it drives the app whenever the
   window is not minimized (`isMinimized()` at startup plus
   minimize/restore events); minimizing releases held keys and pauses input.
2. **No focused widget on fresh screens.** Desktop screens often open with
   only a focus scope focused. An arrow key then has nothing to traverse from
   and is dropped (`handled=false focus=Root Focus Scope`). The first
   D-pad/stick-direction press now focuses the first focusable widget in the
   current scope (falling back to the root scope) and is consumed; later
   presses traverse and Enter activates normally.

The device side was verified healthy: `/dev/input/event*` has a logind
`uaccess` ACL for the user, the scanner accepts the Xbox 360 pad and the
GameSir G7 Pro (XInput), and no process grabs the device (`EVIOCGRAB` is not
used). Steam Input is not required.

## How it works

* `lib/glitch/services/gamepad_evdev_glitch.dart` — pure Dart (no Flutter):
  * discovers gamepads by sysfs capabilities: a joystick/gamepad button
    (`0x120..0x13f`) **and** an ABS X/Y/hat axis, which excludes keyboards,
    mice and uinput keyboard+mouse aggregates;
  * reads `/dev/input/eventN` on a dedicated isolate with `poll(2)` (250 ms
    timeout) + `read(2)` via `dart:ffi`/libc; `EVIOCGABS` supplies each axis
    range so signed 16-bit (xpad) and 0..255 (hid-playstation, etc.) sticks
    normalise the same way;
  * decodes `EV_KEY`/`EV_ABS` into press/release transitions for the seven
    key-navigation controls, plus normalised pointer axes and stick-click
    events (R3 → primary, L3 → secondary).
* `lib/glitch/services/gamepad_keyboard_glitch.dart` — maps controls to
  `LogicalKeyboardKey`s, injects synthetic `KeyDownEvent` / `KeyRepeatEvent` /
  `KeyUpEvent` with `HardwareKeyboard.instance.handleKeyEvent` and the
  FocusManager key handler registered on `KeyEventManager.keyMessageHandler`
  (the same path a native key takes). Injected events use their own physical
  key ids (`0x0067616d....`), so a held physical arrow and a gamepad arrow do
  not overwrite or release each other. `GamepadGlitch` rescans `/dev/input`
  every 2 s for hotplug, keeps one reader isolate per device, exposes
  `connected` / `pressedGlyphs` notifiers for the UI, and releases held keys
  and pointer buttons when a device disappears.
* `lib/glitch/services/gamepad_pointer_glitch.dart` — the virtual mouse:
  integrates stick deflection into a cursor position, dispatches
  `PointerAddedEvent` / `PointerHoverEvent` / `PointerDownEvent` /
  `PointerUpEvent` through Flutter's `GestureBinding`, and exposes a
  `GamepadPointerStateGlitch` snapshot for the overlay cursor.
* `lib/glitch/modules/widgets/gamepad_back_glitch.dart` — root Back handler.
* `lib/glitch/modules/gamepad_ui/` — the pad UI layer:
  * `gamepad_ui_overlay_glitch.dart` — `GamepadUiOverlayGlitch` sits above
    every screen (wired in `main.dart` on Linux) and draws, only while a
    gamepad is connected:
    * **button hint bar** — per-screen hints from `gamepad_hints_glitch.dart`
      (player: seek/volume, select, back, play/pause, cursor, clicks; reader:
      previous/next page, select, back, cursor, clicks; other screens: move,
      select, back, cursor, clicks). The chip of a pressed button lights up
      (input feedback).
    * **strong focus highlight** — a glowing accent outline (3 px ring +
      blurred glow + subtle white inner line) around the focused widget's
      render box, with a short pop-in and a gentle pulse. Covers also keep
      their own accent ring and 1.06 lift.
    * **scroll-focus sync** — when the focused widget is outside its
      scrollable's viewport, `Scrollable.ensureVisible` scrolls just enough to
      reveal it (no movement when already visible).
    * **selected item detail panel** — title, thumbnail and info lines for the
      focused item. Items publish details with `GamepadDetailScopeGlitch`
      (library grid/list, history rows, global search cards); the overlay
      walks up from the focused widget's element to the nearest scope.
    * **virtual cursor** — an arrow at the pointer position with a click ring.
  * `gamepad_ui_settings_glitch.dart` — persisted toggles
    (`glitch_gamepad_ui.json`): hint bar, strong focus highlight, detail
    panel. Defaults are on. The hint bar only appears while connected,
    whatever the toggle says.
  * `gamepad_ui_tiles_glitch.dart` — Glitch › Gamepad settings section with
    connection status and the three toggles.
* `lib/glitch/modules/main_view/post_launch_glitch.dart` starts the adapter
  once after the first frame; `lib/main.dart` wires the Back handler and the
  pad UI overlay into the desktop builder.

No device is grabbed (`EVIOCGRAB` is not used), so the kernel still delivers
the gamepad to other applications. The gamepad acts like a media remote: as
long as the app window is not minimized it receives input even when another
window (chat, browser, ...) currently has the keyboard focus. Only a minimized
window ignores gamepad input; unplugging a device or minimizing the window
releases anything held.

## Diagnostics

Every attach/detach/skip, focus change, window minimize/restore and (in verbose
mode) raw evdev event, decoded control and injected key is written with a
`[gamepad]` prefix to the app log (Settings › Enable logs → `logs.txt`). For a
terminal launch of a release build set `MANGAYOMI_GAMEPAD_LOG=1` to also print
them to stderr:

```bash
MANGAYOMI_GAMEPAD_LOG=1 ./mangayomi_glitch.appimage
```

Example lines: `scan found 2: event271(Microsoft X-Box 360 pad), ...`,
`attached "Microsoft X-Box 360 pad" (/dev/input/event271)`,
`raw event273 type=3 code=10 value=1`, `control right press`,
`inject right down -> Arrow Right handled=true focus=...`.

The reader waits with `poll(2)` (250 ms timeout) instead of a blocking
`read(2)`, so the isolate reaches a VM safepoint regularly and stays
interruptible: `Isolate.kill` stops a reader promptly, and closing the window
never hangs Dart's shutdown while a gamepad is attached.

## Permissions and opt-out

Gamepad event nodes get a systemd-logind `uaccess` ACL for the user on the
active seat (`/dev/input/eventN` → `user:Miriam:rw-`), which is what the app
relies on. No root is needed. If a session does not grant that ACL, the reader
opens fail and the log says `reader could not open ... (errno=13)`; the rest
of the app works as before. Steam Input exclusively grabbing a controller from
the compositor hides its evdev node; disable Steam Input for the gamepad, or
use the controller in its normal Linux gamepad mode (the Steam Controller's
lizard keyboard+mouse mode has no gamepad evdev node).

Set `MANGAYOMI_GAMEPAD=0` in the environment to disable the adapter. On every
non-Linux platform it is inert.

## Verification

```bash
flutter test test/glitch/services/gamepad_evdev_glitch_test.dart \
  test/glitch/services/gamepad_keyboard_glitch_test.dart \
  test/glitch/services/gamepad_pointer_glitch_test.dart \
  test/glitch/modules/widgets/gamepad_back_glitch_test.dart \
  test/glitch/modules/gamepad_ui/gamepad_ui_glitch_test.dart
flutter test test/core/architecture/architecture_test.dart
flutter analyze --no-pub --no-fatal-infos --no-fatal-warnings
flutter build linux --debug --no-pub
```

On a real Linux desktop the decoder can be probed against `/dev/input` with a
Dart CLI script using `GamepadEvdevScannerGlitch.scan()` and
`spawnGamepadEvdevReaderGlitch`; pressing A/B/Start, the D-pad/hat, the sticks
and L3/R3 should print the matching control/pointer events.
