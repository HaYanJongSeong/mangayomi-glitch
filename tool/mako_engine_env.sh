# Sourced before GTK initialization. Keep the stock renderer when disabled.
mako_engine_init() {
  [ "${MANGAYOMI_MAKO_ENGINE:-auto}" != 0 ] || return 0
  [ "${DISABLE_MAKO:-0}" != 1 ] || return 0
  [ -n "${DISPLAY:-}" ] || return 0
  data=${XDG_DATA_HOME:-$HOME/.local/share}
  setting=$data/com.kodjodevf.mangayomi.glitch/glitch_external_player_mode
  if [ -f "$setting" ]; then
    case "$(tr -d '[:space:]' < "$setting")" in true|mako|on) ;; *) return 0 ;; esac
  fi
  vkdir=$HERE/usr/lib/glitch-vulkan
  [ -s "$vkdir/libflutter_linux_gtk.so" ] || return 0
  [ -r "$data/vulkan/implicit_layer.d/VkLayer_MAKO_render.json" ] || return 0
  export LD_LIBRARY_PATH="$vkdir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  export GDK_BACKEND=x11 FLUTTER_LINUX_RENDERER=vulkan MANGAYOMI_MAKO_ENGINE=1
  export MANGAYOMI_X11_EMBED=0 ENABLE_MAKO=1 MAKO_ENV=1 DISABLE_LSFGVK=1 DISABLE_LSFG=1
  export MAKO_FRAME_GENERATION_MODEL=mako-fg MAKO_FRAME_GENERATION_ENABLED=1 MAKO_FRAME_GENERATION_PROVISIONED=1
  unset MAKO_MULTIPLIER MAKO_PROFILE MAKO_CONFIG MAKO_PARTITIONED_REAL_FPS MAKO_GPU_HEADROOM_PERCENT MAKO_ULTRA_PERFORMANCE MAKO_FRAME_GENERATION_REFRESH_THRESHOLD MAKO_PERFORMANCE_MODE
  export MANGAYOMI_FOLLOW_VIDEO=1
  export MAKO_ADAPTIVE=1
  export MAKO_TARGET_FPS=60
  export MAKO_SWAPCHAIN_IMAGE_COUNT_COMPATIBILITY=0 MAKO_EXTRA_SWAPCHAIN_IMAGE=1
  # Only MAKO controls frame generation and pacing. Preserve unrelated layers.
  export MANGAYOMI_FRAME_SPACING=0
  case ":${VK_INSTANCE_LAYERS:-}:" in
    *:VK_LAYER_GLITCH_frame_spacing:*)
      VK_INSTANCE_LAYERS=$(printf '%s' "$VK_INSTANCE_LAYERS" | tr ':' '\n' | awk 'length && $0 != "VK_LAYER_GLITCH_frame_spacing"' | paste -sd: -)
      export VK_INSTANCE_LAYERS ;;
  esac
  export MAKO_ADAPTIVE_TARGET_REFRESH_RATE=0
  export MAKO_ADAPTIVE_AUTO_BASE_FPS_CAP=0
  export MAKO_ADAPTIVE_FRACTIONAL_REAL_FRAME_PRIORITY=auto
  export MAKO_ADAPTIVE_MAX_MULTIPLIER=3
  export MAKO_ADAPTIVE_STABLE_CADENCE=1
  export MAKO_DYNAMIC_CADENCE_RECOVERY=1
  export MAKO_DYNAMIC_CADENCE_PROBE_INTERVAL_SECONDS=3
  export MAKO_BASE_FPS_CAP=0
  export MAKO_FLOW_SCALE=0.8 MAKO_FG_MODE=balanced DISABLE_MAKO_SPATIAL_SCALING=1
  export XMODIFIERS="${XMODIFIERS:-@im=fcitx}"
}
mako_engine_init