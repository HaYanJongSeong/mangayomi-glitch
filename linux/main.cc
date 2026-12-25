#include "my_application.h"

int main(int argc, char** argv) {
  // GLITCH: opt into the XWayland child-window embed path (external mpv with a
  // Vulkan swapchain + MAKO inside the Flutter window). Unless the caller has
  // already chosen a backend, force GTK to X11 so gdk_x11_window_get_xid works.
  const gchar* x11_embed = g_getenv("MANGAYOMI_X11_EMBED");
  if (x11_embed != nullptr && g_strcmp0(x11_embed, "0") != 0 &&
      g_getenv("GDK_BACKEND") == nullptr) {
    g_setenv("GDK_BACKEND", "x11", TRUE);
  }
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
