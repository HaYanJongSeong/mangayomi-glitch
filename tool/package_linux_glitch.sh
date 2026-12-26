#!/bin/sh
set -eu
output=$1
bundle=build/linux/x64/release/bundle
app=build/linux/AppDir
tool=build/linux/linuxdeploy-x86_64.AppImage
digest=c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d

library() {
  ldconfig -p | awk -v name="$1" 'index($1, name ".") == 1 && $1 ~ /\.so\.[0-9]+$/ { print $NF; found = 1; exit } END { exit !found }'
}

test -x "$bundle/mangayomi-glitch"
if ! echo "$digest  $tool" | sha256sum -c - > /dev/null 2>&1; then
  curl -sSfL -o "$tool" https://github.com/linuxdeploy/linuxdeploy/releases/download/1-alpha-20251107-1/linuxdeploy-x86_64.AppImage
  echo "$digest  $tool" | sha256sum -c -
fi
chmod +x "$tool"

rm -rf build/linux/AppDir
mkdir -p "$app/usr/bin" "$app/usr/lib" "$app/usr/share/icons"
cp -r "$bundle"/* "$app/usr/bin/"
cp -rL linux/packaging/icons/* "$app/usr/share/icons"
mpv=$(library libmpv.so)
test -e "$app/usr/bin/lib/libmpv.so" || ln -s "${mpv##*/}" "$app/usr/lib/libmpv.so"
avif=$(library libavif.so)
for version in 16 15 14; do
  test "${avif##*/}" = "libavif.so.$version" || ln -s "${avif##*/}" "$app/usr/lib/libavif.so.$version"
done
sed -e 's|^Exec=.*|Exec=mangayomi-glitch|' -e 's|^Name=.*|Name=Mangayomi Glitch|' linux/mangayomi.desktop > "$app/mangayomi.desktop"
# GTK 3 resolves its input-method modules from a distro-specific path
# (/usr/lib/<tuple>/gtk-3.0/3.0.0/immodules). That path doesn't exist on other
# distros, so the bundled GTK silently falls back to GtkIMContextSimple and
# IME input (fcitx5/ibus; e.g. Korean/CJK) is impossible. Bundle the build
# host's im-wayland.so (Wayland text-input) and im-xim.so (X11/XWayland) and
# let AppRun point GTK_IM_MODULE_FILE at them.
immodule_dir="$app/usr/lib/gtk-3.0/3.0.0/immodules"
for module in im-wayland.so im-xim.so im-fcitx5.so; do
  immodule=$(find /usr/lib /usr/lib64 -path "*/gtk-3.0/3.0.0/immodules/$module" 2>/dev/null | head -n 1 || true)
  if [ -n "$immodule" ]; then
    mkdir -p "$immodule_dir"
    cp -L "$immodule" "$immodule_dir/$module"
  fi
done
if [ -n "${GLITCH_FCITX_ROOT:-}" ]; then
  mkdir -p "$immodule_dir"
  cp -L "$GLITCH_FCITX_ROOT/gtk-3.0/3.0.0/immodules/im-fcitx5.so" "$immodule_dir/"
  cp -L "$GLITCH_FCITX_ROOT/libFcitx5GClient.so.2" "$app/usr/lib/"
fi
if [ -n "${GLITCH_VK_ENGINE:-}" ]; then
  mkdir -p "$app/usr/lib/glitch-vulkan"
  cp -L "$GLITCH_VK_ENGINE" "$app/usr/lib/glitch-vulkan/libflutter_linux_gtk.so"
  cp tool/mako_engine_env.sh "$app/usr/lib/glitch-vulkan/env.sh"
  # MAKO owns output pacing; do not bundle the legacy spacing layer.
  cp tool/mako_hud_run.sh "$app/usr/lib/glitch-vulkan/hud.sh"
fi
cat > "$app/AppRun" <<'EOF'
#!/bin/sh
SELF=$(readlink -f "$0")
HERE=${SELF%/*}
export PATH="${HERE}/usr/bin/:${PATH}"
LD_LIBRARY_PATH="${HERE}/usr/bin/lib:${HERE}/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for fallback in "${HERE}"/usr/fallback/*; do
  /sbin/ldconfig -p 2> /dev/null | grep -q "${fallback##*/}" || LD_LIBRARY_PATH="${LD_LIBRARY_PATH}:${fallback}"
done
export LD_LIBRARY_PATH
if [ -r "$HERE/usr/lib/glitch-vulkan/env.sh" ]; then
  . "$HERE/usr/lib/glitch-vulkan/env.sh"
fi
IMMODULES="${HERE}/usr/lib/gtk-3.0/3.0.0/immodules"
if [ -f "${IMMODULES}/im-wayland.so" ] || [ -f "${IMMODULES}/im-xim.so" ]; then
  IMMODULES_CACHE="${XDG_RUNTIME_DIR:-/tmp}/mangayomi-immodules.cache"
  : > "${IMMODULES_CACHE}"
  if [ -f "${IMMODULES}/im-wayland.so" ]; then
    printf '%s\n%s\n\n' \
      "\"${IMMODULES}/im-wayland.so\"" \
      "\"wayland\" \"Wayland\" \"gtk30\" \"/usr/share/locale\" \"\"" \
      >> "${IMMODULES_CACHE}"
  fi
  if [ -f "${IMMODULES}/im-xim.so" ]; then
    printf '%s\n%s\n\n' \
      "\"${IMMODULES}/im-xim.so\"" \
      "\"xim\" \"X Input Method\" \"gtk30\" \"/usr/share/locale\" \"ko:ja:th:zh\"" \
      >> "${IMMODULES_CACHE}"
  fi
  export GTK_IM_MODULE_FILE="${IMMODULES_CACHE}"
fi
# The wayland immodule only works on GDK's Wayland backend. On X11 (an X11
# session, GDK_BACKEND=x11, or MANGAYOMI_X11_EMBED=1 which forces x11) the
# app needs XIM instead; fcitx5/ibus expose an XIM server on the display.
backend="${GDK_BACKEND%%,*}"
if [ "${MANGAYOMI_X11_EMBED:-0}" != "0" ] && [ -z "${backend:-}" ]; then
  backend=x11
fi
if [ "${backend:-}" = "x11" ] || { [ -z "${backend:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; }; then
  if [ -z "${GTK_IM_MODULE:-}" ] || [ "${GTK_IM_MODULE:-}" = "wayland" ]; then
    GTK_IM_MODULE=xim
    export GTK_IM_MODULE
  fi
elif [ -n "${WAYLAND_DISPLAY:-}" ] && [ -z "${GTK_IM_MODULE:-}" ]; then
  GTK_IM_MODULE=wayland
  export GTK_IM_MODULE
fi
if [ -r "$IMMODULES/im-fcitx5.so" ] && [ -n "${XDG_RUNTIME_DIR:-}" ]; then
  cache="$XDG_RUNTIME_DIR/glitch-fcitx5-${HERE##*/}.cache"
  if (umask 077; printf '%s\n%s\n\n' "\"$IMMODULES/im-fcitx5.so\"" '"fcitx5" "Fcitx 5" "fcitx5-gtk" "/usr/share/locale" "ko:zh:ja"' > "$cache.$$") && mv -f "$cache.$$" "$cache"; then
    export GTK_IM_MODULE_FILE="$cache" GTK_IM_MODULE=fcitx5 XMODIFIERS=@im=fcitx
  fi
fi
if [ "${MANGAYOMI_MAKO_ENGINE:-0}" = 1 ] && [ -r "$HERE/usr/lib/glitch-vulkan/hud.sh" ]; then
  exec /usr/bin/bash "$HERE/usr/lib/glitch-vulkan/hud.sh" "$HERE/usr/bin/mangayomi-glitch" "$@"
fi
exec "${HERE}/usr/bin/mangayomi-glitch" "$@"
EOF
chmod +x "$app/AppRun"
for name in libasound.so libjack.so libpipewire-0.3.so libusb-1.0.so; do
  fallback=$(library "$name") || continue
  mkdir -p "$app/usr/fallback/${fallback##*/}"
  cp -L "$fallback" $(ldd "$fallback" | awk '/libdb-/ { print $3 }') "$app/usr/fallback/${fallback##*/}/"
done

set -- --appdir "$app" --desktop-file "$app/mangayomi.desktop" \
  --icon-file "$app/usr/share/icons/hicolor/512x512/apps/mangayomi.png" \
  --executable "$app/usr/bin/mangayomi-glitch" --output appimage
for name in libjpeg.so libpng16.so; do
  set -- "$@" --library "$(library "$name")"
done
set -- "$@" --library "$avif"
for bundled in "$app"/usr/bin/lib/*.so*; do
  set -- "$@" --exclude-library "${bundled##*/}"
done
if find "$app" -type f -name '*.so*' -exec objdump -T {} + 2> /dev/null | grep -o 'GLIBC_2\.[0-9]*' | awk -F. '$2 > 39' | grep -m 1 .; then exit 1; fi
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 LDAI_OUTPUT="$output" "$tool" "$@"
ls -la "$output"