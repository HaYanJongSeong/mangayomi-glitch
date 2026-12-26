#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#include <X11/Xlib.h>
#endif

#include <cmath>

#include "flutter/generated_plugin_registrant.h"

// GLITCH
#ifndef APP_TITLE
#define APP_TITLE "Mangayomi"
#endif

// GLITCH: X11 child-window embed for external mpv (XWayland, GDK_BACKEND=x11).
//
// Flutter's Linux GTK embedder only renders with OpenGL ES / software, so the
// app never creates a Vulkan swapchain and Vulkan layers (MAKO frame
// generation) cannot attach to it. When the app runs on X11 (XWayland), Dart
// can ask this channel for an X11 child window placed over the player and
// launch mpv with `--wid=<xid> --vo=gpu --gpu-api=vulkan --gpu-context=x11vk`.
// mpv then owns a Vulkan swapchain inside the Flutter window, which MAKO (or
// lsfg-vk) can hook. On Wayland the channel reports unavailable and Dart keeps
// using the separate mpv window.
static constexpr char kEmbedChannelName[] = "glitch/x11_embed";

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  // GLITCH: GtkOverlay hosting the Flutter view and the X11 embed area.
  GtkWidget* embed_overlay;
  GtkWidget* embed_area;
  FlMethodChannel* embed_channel;
  guint embed_fit_timer;
  int embed_fit_ticks;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// GLITCH: X11 embed helpers -------------------------------------------------

static gboolean embed_display_is_x11() {
#ifdef GDK_WINDOWING_X11
  GdkDisplay* display = gdk_display_get_default();
  return display != nullptr && GDK_IS_X11_DISPLAY(display);
#else
  return FALSE;
#endif
}

static gboolean embed_value_to_double(FlValue* value, double* out) {
  if (value == nullptr) return FALSE;
  switch (fl_value_get_type(value)) {
    case FL_VALUE_TYPE_INT:
      *out = static_cast<double>(fl_value_get_int(value));
      return TRUE;
    case FL_VALUE_TYPE_FLOAT:
      *out = fl_value_get_float(value);
      return TRUE;
    default:
      return FALSE;
  }
}

static gboolean embed_parse_rect(FlValue* args, int* x, int* y, int* width,
                                 int* height) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return FALSE;
  }
  double dx = 0, dy = 0, dw = 0, dh = 0;
  if (!embed_value_to_double(fl_value_lookup_string(args, "x"), &dx) ||
      !embed_value_to_double(fl_value_lookup_string(args, "y"), &dy) ||
      !embed_value_to_double(fl_value_lookup_string(args, "width"), &dw) ||
      !embed_value_to_double(fl_value_lookup_string(args, "height"), &dh)) {
    return FALSE;
  }
  if (dx < 0) dx = 0;
  if (dy < 0) dy = 0;
  if (dw < 1) dw = 1;
  if (dh < 1) dh = 1;
  if (dx > 32768) dx = 32768;
  if (dy > 32768) dy = 32768;
  if (dw > 32768) dw = 32768;
  if (dh > 32768) dh = 32768;
  *x = static_cast<int>(std::lround(dx));
  *y = static_cast<int>(std::lround(dy));
  *width = static_cast<int>(std::lround(dw));
  *height = static_cast<int>(std::lround(dh));
  return TRUE;
}

static void embed_apply_rect(GtkWidget* area, int x, int y, int width,
                             int height) {
  gtk_widget_set_margin_start(area, x);
  gtk_widget_set_margin_top(area, y);
  gtk_widget_set_margin_end(area, 0);
  gtk_widget_set_margin_bottom(area, 0);
  gtk_widget_set_size_request(area, width, height);
}

#ifdef GDK_WINDOWING_X11
// mpv creates its own child window inside the embed area at mpv's default
// size (320x200), not the area size. Stretch every child window to the area so
// the video fills the Flutter rect (mpv letterboxes it and reconfigures its
// swapchain on the resulting ConfigureNotify). Returns TRUE when a child was
// resized.
static gboolean embed_fit_child_windows(GtkWidget* area) {
  if (!gtk_widget_get_realized(area)) return FALSE;
  GdkWindow* window = gtk_widget_get_window(area);
  if (window == nullptr || !GDK_IS_X11_WINDOW(window)) return FALSE;
  GtkAllocation allocation;
  gtk_widget_get_allocation(area, &allocation);
  int scale = gtk_widget_get_scale_factor(area);
  if (scale < 1) scale = 1;
  const int width = allocation.width * scale;
  const int height = allocation.height * scale;
  if (width <= 0 || height <= 0) return FALSE;
  Display* display = GDK_WINDOW_XDISPLAY(window);
  Window root = 0, parent = 0, *children = nullptr;
  unsigned int count = 0;
  if (!XQueryTree(display, GDK_WINDOW_XID(window), &root, &parent, &children,
                  &count)) {
    return FALSE;
  }
  gboolean resized = FALSE;
  for (unsigned int i = 0; i < count; i++) {
    XWindowAttributes attributes;
    if (XGetWindowAttributes(display, children[i], &attributes) != 0 &&
        attributes.width == width && attributes.height == height) {
      continue;
    }
    XWindowChanges changes;
    changes.x = 0;
    changes.y = 0;
    changes.width = width;
    changes.height = height;
    changes.border_width = 0;
    XConfigureWindow(display, children[i],
                     CWX | CWY | CWWidth | CWHeight | CWBorderWidth, &changes);
    resized = TRUE;
  }
  if (children != nullptr) XFree(children);
  if (resized) XFlush(display);
  return resized;
}

static gboolean embed_fit_tick(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  GtkWidget* area = self->embed_area;
  if (area == nullptr || !gtk_widget_get_visible(area)) {
    self->embed_fit_timer = 0;
    return G_SOURCE_REMOVE;
  }
  if (embed_fit_child_windows(area) || --self->embed_fit_ticks <= 0) {
    self->embed_fit_timer = 0;
    return G_SOURCE_REMOVE;
  }
  return G_SOURCE_CONTINUE;
}

// mpv spawns after Dart receives the XID, so its child window appears later
// without any size-allocate on the area. Watch briefly for it and stretch it
// once (the size-allocate handler keeps it fitted on later resizes).
static void embed_start_fit_watch(MyApplication* self) {
  if (self->embed_fit_timer != 0) {
    g_source_remove(self->embed_fit_timer);
    self->embed_fit_timer = 0;
  }
  self->embed_fit_ticks = 100;  // up to 10 s at 100 ms
  self->embed_fit_timer = g_timeout_add(100, embed_fit_tick, self);
}
#endif

static void embed_area_size_allocate(GtkWidget* area, GdkRectangle* allocation,
                                     gpointer user_data) {
  (void)allocation;
  (void)user_data;
#ifdef GDK_WINDOWING_X11
  embed_fit_child_windows(area);
#endif
}

static gboolean embed_area_draw(GtkWidget* area, cairo_t* cr,
                                gpointer user_data) {
  (void)area;
  (void)user_data;
  cairo_set_source_rgb(cr, 0.0, 0.0, 0.0);
  cairo_paint(cr);
  return TRUE;
}

static void embed_method_call(FlMethodChannel* channel,
                              FlMethodCall* method_call, gpointer user_data) {
  (void)channel;
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(GError) error = nullptr;

  if (g_strcmp0(method, "isAvailable") == 0) {
    gboolean available = embed_display_is_x11() && self->embed_area != nullptr;
    g_autoptr(FlValue) result = fl_value_new_bool(available);
    fl_method_call_respond_success(method_call, result, &error);
    return;
  }

  if (g_strcmp0(method, "show") == 0) {
    if (!embed_display_is_x11() || self->embed_area == nullptr) {
      g_autoptr(FlValue) result = fl_value_new_null();
      fl_method_call_respond_success(method_call, result, &error);
      return;
    }
    int x = 0, y = 0, width = 0, height = 0;
    if (!embed_parse_rect(args, &x, &y, &width, &height)) {
      fl_method_call_respond_error(method_call, "bad-args",
                                   "show expects x, y, width and height",
                                   nullptr, &error);
      return;
    }
    GtkWidget* area = self->embed_area;
    embed_apply_rect(area, x, y, width, height);
    gtk_widget_show(area);
    if (!gtk_widget_get_realized(area)) gtk_widget_realize(area);
#ifdef GDK_WINDOWING_X11
    embed_start_fit_watch(self);
#endif
    guint64 xid = 0;
#ifdef GDK_WINDOWING_X11
    GdkWindow* window = gtk_widget_get_window(area);
    if (window != nullptr && GDK_IS_X11_WINDOW(window)) {
      xid = static_cast<guint64>(gdk_x11_window_get_xid(window));
    }
#endif
    if (xid == 0) {
      fl_method_call_respond_error(method_call, "no-xid",
                                   "embed area has no X11 window", nullptr,
                                   &error);
      return;
    }
    g_autoptr(FlValue) result = fl_value_new_int(static_cast<int64_t>(xid));
    fl_method_call_respond_success(method_call, result, &error);
    return;
  }

  if (g_strcmp0(method, "updateRect") == 0) {
    int x = 0, y = 0, width = 0, height = 0;
    if (self->embed_area == nullptr ||
        !embed_parse_rect(args, &x, &y, &width, &height)) {
      fl_method_call_respond_error(method_call, "bad-args",
                                   "updateRect expects x, y, width and height",
                                   nullptr, &error);
      return;
    }
    embed_apply_rect(self->embed_area, x, y, width, height);
    g_autoptr(FlValue) result = fl_value_new_bool(true);
    fl_method_call_respond_success(method_call, result, &error);
    return;
  }

  if (g_strcmp0(method, "hide") == 0) {
    if (self->embed_area != nullptr) gtk_widget_hide(self->embed_area);
    g_autoptr(FlValue) result = fl_value_new_bool(true);
    fl_method_call_respond_success(method_call, result, &error);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, &error);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GList* windows = gtk_application_get_windows(GTK_APPLICATION(application));
  if (windows) {
    gtk_window_present(GTK_WINDOW(windows->data));
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, APP_TITLE);  // GLITCH
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, APP_TITLE);  // GLITCH
  }

  gtk_window_set_default_size(window, 1280, 720);

  // GLITCH: host the Flutter view in a GtkOverlay so the X11 embed area can
  // sit on top of it.
  GtkWidget* overlay = gtk_overlay_new();
  gtk_container_add(GTK_CONTAINER(window), overlay);
  gtk_widget_show(overlay);
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  // Keep the engine alive through widget destruction. Release our reference
  // at window finalization; forcing dispose invalidates live plugin clients.
  if (g_strcmp0(g_getenv("MANGAYOMI_MAKO_ENGINE"), "1") == 0) {
    g_object_set_data_full(G_OBJECT(window), "glitch-engine-lifetime",
                           g_object_ref(fl_view_get_engine(view)), g_object_unref);
  }
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(overlay), GTK_WIDGET(view));

  // GLITCH: X11 child window for external mpv (hidden until Dart calls show).
  GtkWidget* area = gtk_drawing_area_new();
  gtk_widget_set_halign(area, GTK_ALIGN_START);
  gtk_widget_set_valign(area, GTK_ALIGN_START);
  gtk_widget_set_no_show_all(area, TRUE);
  gtk_widget_set_size_request(area, 1, 1);
  g_signal_connect(area, "draw", G_CALLBACK(embed_area_draw), nullptr);
  g_signal_connect(area, "size-allocate", G_CALLBACK(embed_area_size_allocate),
                   nullptr);
  gtk_overlay_add_overlay(GTK_OVERLAY(overlay), area);
  self->embed_overlay = overlay;
  self->embed_area = area;

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->embed_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      kEmbedChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->embed_channel,
                                            embed_method_call, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments, int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
     g_warning("Failed to register: %s", error->message);
     *exit_status = 1;
     return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return FALSE;
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->embed_fit_timer != 0) {
    g_source_remove(self->embed_fit_timer);
    self->embed_fit_timer = 0;
  }
  g_clear_object(&self->embed_channel);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     "flags", G_APPLICATION_HANDLES_COMMAND_LINE | G_APPLICATION_HANDLES_OPEN,
                                     nullptr));
}