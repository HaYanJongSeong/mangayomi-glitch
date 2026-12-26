# Pigeon 27.3.2 constructs new channels during teardown. Unregister directly.
if(TARGET url_launcher_linux_plugin)
  get_target_property(_url_dir url_launcher_linux_plugin SOURCE_DIR)
  set(_url_src "${_url_dir}/messages.g.cc")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${_url_src}")
  file(READ "${_url_src}" _url_code)
  set(_url_orig "${_url_code}")
  string(REPLACE [=[  g_autoptr(FlBasicMessageChannel) can_launch_url_channel =
      fl_basic_message_channel_new(messenger, can_launch_url_channel_name,
                                   FL_MESSAGE_CODEC(codec));
  fl_basic_message_channel_set_message_handler(can_launch_url_channel, nullptr,
                                               nullptr, nullptr);]=]
    "  fl_binary_messenger_set_message_handler_on_channel(messenger, can_launch_url_channel_name, nullptr, nullptr, nullptr);" _url_code "${_url_code}")
  string(REPLACE [=[  g_autoptr(FlBasicMessageChannel) launch_url_channel =
      fl_basic_message_channel_new(messenger, launch_url_channel_name,
                                   FL_MESSAGE_CODEC(codec));
  fl_basic_message_channel_set_message_handler(launch_url_channel, nullptr,
                                               nullptr, nullptr);]=]
    "  fl_binary_messenger_set_message_handler_on_channel(messenger, launch_url_channel_name, nullptr, nullptr, nullptr);" _url_code "${_url_code}")
  if(NOT _url_orig STREQUAL _url_code AND NOT _url_code MATCHES "fl_basic_message_channel_set_message_handler\\([^,]+, nullptr,")
    set(_url_out "${CMAKE_CURRENT_BINARY_DIR}/url_messages_glitch.cc")
    file(WRITE "${_url_out}" "${_url_code}")
    get_target_property(_url_sources url_launcher_linux_plugin SOURCES)
    list(REMOVE_ITEM _url_sources "messages.g.cc")
    set_property(TARGET url_launcher_linux_plugin PROPERTY SOURCES "${_url_sources};${_url_out}")
    target_include_directories(url_launcher_linux_plugin PRIVATE "${_url_dir}")
  endif()
endif()
# A pending fullscreen/minimized query can arrive after the view is detached.
if(TARGET window_manager_plugin)
  get_target_property(_wm_dir window_manager_plugin SOURCE_DIR)
  set(_wm_src "${_wm_dir}/window_manager_plugin.cc")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${_wm_src}")
  file(READ "${_wm_src}" _wm_code)
  foreach(_query is_full_screen is_minimized)
    set(_sig "static FlMethodResponse* ${_query}(WindowManagerPlugin* self) {")
    string(REPLACE "${_sig}
  GdkWindowState state = gdk_window_get_state(get_gdk_window(self));"
      "${_sig}
  FlView* view = fl_plugin_registrar_get_view(self->registrar);
  GtkWidget* top = view ? gtk_widget_get_toplevel(GTK_WIDGET(view)) : nullptr;
  GdkWindow* window = GTK_IS_WINDOW(top) ? gtk_widget_get_window(top) : nullptr;
  GdkWindowState state = window ? gdk_window_get_state(window) : static_cast<GdkWindowState>(0);"
      _wm_code "${_wm_code}")
  endforeach()
  set(_wm_out "${CMAKE_CURRENT_BINARY_DIR}/window_manager_glitch.cc")
  file(WRITE "${_wm_out}" "${_wm_code}")
  get_target_property(_wm_sources window_manager_plugin SOURCES)
  list(REMOVE_ITEM _wm_sources "window_manager_plugin.cc")
  set_property(TARGET window_manager_plugin PROPERTY SOURCES "${_wm_sources};${_wm_out}")
  target_include_directories(window_manager_plugin PRIVATE "${_wm_dir}")
endif()
