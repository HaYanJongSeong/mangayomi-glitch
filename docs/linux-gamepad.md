# Linux gamepad support (in-app evdev)

Mangayomi Glitch can be driven with a gamepad on Linux without Steam Input,
`xboxdrv`, `antimicrox` or any other OS-level key remapper: the app reads the
kernel evdev gamepad itself and injects the same logical keys a keyboard/remote
sends into Flutter's global key pipeline. Existing focus traversal, buttons,
dialogs, readers, the player and the TV screens therefore respond unchanged.

## Controls

| Gamepad | evdev | Injected key |
| --- | --- | --- |
| D-pad, left stick, hat (`ABS_HAT0X/Y`) | `BTN_DPAD_*`, `ABS_X/Y`, `ABS_HAT0X/Y` | Arrow keys |
| A / ✕ (South) | `BTN_SOUTH` (0x130) | `enter` |
| B / ○ (East) | `BTN_EAST` (0x131) | `gameButtonB` |
| Start / Options | `BTN_START` (0x13b) | `mediaPlayPause` |

Holding a direction repeats like a keyboard (400 ms delay, then every 100 ms).
Confirm, Back and Play never repeat, so a held button cannot activate twice or
pop two routes. Back (`gameButtonB`) is handled by
`GamepadBackGlitch` at the root of the desktop app (`GoRouter.canPop()` →
`GoRouter.pop()`), mirroring the mouse back button; dialogs, TV menus and any
inner focus handler consume it first.

The left stick uses a 0.5 deadzone and only its dominant axis; D-pad buttons,
hat and stick are merged per direction, so releasing one source keeps the
direction held while another still points there.

## How it works

* `lib/glitch/services/gamepad_evdev_glitch.dart` — pure Dart (no Flutter):
  * discovers gamepads by sysfs capabilities: a joystick/gamepad button
    (`0x120..0x13f`) **and** an ABS X/Y/hat axis, which excludes keyboards,
    mice and uinput keyboard+mouse aggregates;
  * reads `/dev/input/eventN` on a dedicated isolate with blocking `read(2)` via
    `dart:ffi`/libc; `EVIOCGABS` supplies each axis range so signed 16-bit
    (xpad) and 0..255 (hid-playstation, etc.) sticks normalise the same way;
  * decodes `EV_KEY`/`EV_ABS` into press/release transitions for seven
    semantic controls.
* `lib/glitch/services/gamepad_keyboard_glitch.dart` — maps those controls to
  `LogicalKeyboardKey`s, injects synthetic `KeyDownEvent` / `KeyRepeatEvent` /
  `KeyUpEvent` with `HardwareKeyboard.instance.handleKeyEvent` and the
  FocusManager key handler registered on `KeyEventManager.keyMessageHandler`
  (the same path a native key takes). Injected events use their own physical
  key ids (`0x0067616d....`), so a held physical arrow and a gamepad arrow do
  not overwrite or release each other in `HardwareKeyboard`'s pressed map.
  `GamepadGlitch` rescans `/dev/input` every 2 s for hotplug, keeps one reader
  isolate per device, logs attach/detach and releases held keys when a device
  disappears.
* `lib/glitch/modules/widgets/gamepad_back_glitch.dart` — root Back handler.
* `lib/glitch/modules/main_view/post_launch_glitch.dart` starts the adapter
  once after the first frame; `lib/main.dart` wires the Back handler into the
  desktop builder.

No device is grabbed (`EVIOCGRAB` is not used), so the kernel still delivers
the gamepad to other applications. Like keyboard input, gamepad keys only act
while the app window is focused (`window_manager` focus events); losing focus
releases anything held, so a background Mangayomi never navigates by itself.

The reader waits with `poll(2)` (250 ms timeout) instead of a blocking
`read(2)`, so the isolate reaches a VM safepoint regularly and stays
interruptible: `Isolate.kill` stops a reader promptly, and closing the window
never hangs Dart's shutdown while a gamepad is attached.

## Permissions and opt-out

Gamepad event nodes get a systemd-logind `uaccess` ACL for the user on the
active seat (`/dev/input/eventN` → `user:Miriam:rw-`), which is what the app
relies on. No root is needed. If a session does not grant that ACL, the reader
opens fail silently and the rest of the app works as before. Steam Input
exclusively grabbing a controller from the compositor hides its evdev node;
disable Steam Input for the gamepad, or use the controller in its normal
Linux gamepad mode (the Steam Controller's lizard keyboard+mouse mode has no
gamepad evdev node).

Set `MANGAYOMI_GAMEPAD=0` in the environment to disable the adapter. On every
non-Linux platform it is inert.

## Verification

```bash
flutter test test/glitch/services/gamepad_evdev_glitch_test.dart \
  test/glitch/services/gamepad_keyboard_glitch_test.dart \
  test/glitch/modules/widgets/gamepad_back_glitch_test.dart
flutter test test/core/architecture/architecture_test.dart
```

On a real Linux desktop the decoder can be probed against `/dev/input` with a
Dart CLI script using `GamepadEvdevScannerGlitch.scan()` and
`spawnGamepadEvdevReaderGlitch`; pressing A/B/Start, the D-pad/hat and the
left stick on any evdev gamepad should print `confirm`/`back`/`playPause` and
`up/down/left/right` press/release pairs.
