#include "my_application.h"
#include <initializer_list>

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "session_lock.h"
#include "window_state.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* security_channel;
  GtkWidget* privacy_cover;
  GtkWidget* security_view;
  GDBusConnection* session_bus;
  GDBusConnection* system_bus;
  gboolean security_ready;
  gboolean privacy_pending;
  guint session_subscriptions[3];
  guint sleep_subscription;
  SessionLock* session_lock;
  // Null before the first activate, and once it is gone.
  GtkWindow* window;
  // When it was first activated; 0 before.
  gint64 activated_at;
  // It is quitting, and somebody opened it again meanwhile.
  gboolean leaving;
  gboolean asked_again;
  gchar* window_state_path;
  // As it is in window.ini, or as it would be.
  WindowState window_state;
  guint window_state_timer;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// The native overlay covers the previous surface before Dart handles suspend.
static void redact_for_system_lock(MyApplication* self) {
  self->privacy_pending = TRUE;
  if (self->privacy_cover) gtk_widget_show(self->privacy_cover);
  if (self->security_view) gtk_widget_set_sensitive(self->security_view, FALSE);
  if (self->security_ready && self->security_channel) {
    fl_method_channel_invoke_method(self->security_channel, "suspend", nullptr, nullptr, nullptr, nullptr);
  }
}
static void security_signal(GDBusConnection*, const gchar*, const gchar*, const gchar*,
                            const gchar*, GVariant* parameters, gpointer data) {
  if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(b)"))) return;
  gboolean active = FALSE;
  g_variant_get(parameters, "(b)", &active);
  if (active) redact_for_system_lock(MY_APPLICATION(data));
}
static void security_method(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  const gchar* method = fl_method_call_get_name(call);
  if (g_strcmp0(method, "ready") == 0) {
    self->security_ready = TRUE;
    if (self->privacy_pending) redact_for_system_lock(self);
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "privacyReady") == 0) {
    self->privacy_pending = FALSE;
    if (self->privacy_cover) gtk_widget_hide(self->privacy_cover);
    if (self->security_view) gtk_widget_set_sensitive(self->security_view, TRUE);
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "leaving") == 0) {
    self->leaving = TRUE;
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else { fl_method_call_respond_not_implemented(call, nullptr); }
}

// Writes down the window as it is now, if it is not what was written.
static void save_window_state(MyApplication* self) {
  if (!self->window || !gtk_widget_get_visible(GTK_WIDGET(self->window))) return;
  GdkWindow* surface = gtk_widget_get_window(GTK_WIDGET(self->window));
  if (!surface) return;
  const GdkWindowState flags = gdk_window_get_state(surface);
  // It comes back from full screen as it was before.
  if (flags & GDK_WINDOW_STATE_FULLSCREEN) return;
  WindowState now = self->window_state;
  now.maximized = (flags & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  // Maximized, the size to go back to is the one there was.
  if (!now.maximized) gtk_window_get_size(self->window, &now.width, &now.height);
  const WindowState& saved = self->window_state;
  if (now.width == saved.width && now.height == saved.height && now.maximized == saved.maximized) return;
  if (window_state_save(self->window_state_path, &now)) self->window_state = now;
}
static gboolean window_settled_cb(gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  self->window_state_timer = 0;
  save_window_state(self);
  return G_SOURCE_REMOVE;
}
// Half a second after the last change: dragging a border makes many, and the
// size and the state of a window that is maximized come one after the other.
static void window_size_cb(MyApplication* self) {
  if (self->window_state_timer) g_source_remove(self->window_state_timer);
  self->window_state_timer = g_timeout_add(500, window_settled_cb, self);
}
static gboolean window_state_cb(MyApplication* self) {
  window_size_cb(self);
  return GDK_EVENT_PROPAGATE;
}

// The size and state of the last time. `title_height` is what the window has
// over the size that GTK counts.
static void restore_window_state(MyApplication* self, gint title_height) {
  g_free(self->window_state_path);
  self->window_state_path = window_state_path(g_getenv("VAELIK_DATA"), APPLICATION_ID);
  self->window_state = window_state_load(self->window_state_path);
  // Nothing says on which monitor it will open. Limited to the one with most
  // room, it does not shrink each time it opens on the big one of two.
  GdkRectangle most = {};
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(self->window));
  for (int i = 0; i < gdk_display_get_n_monitors(display); i++) {
    GdkRectangle area = {};
    gdk_monitor_get_workarea(gdk_display_get_monitor(display, i), &area);
    if (static_cast<gint64>(area.width) * area.height > static_cast<gint64>(most.width) * most.height) most = area;
  }
  const WindowState fitted = window_state_fit(self->window_state, most.width, most.height - title_height);
  gtk_window_set_default_size(self->window, fitted.width, fitted.height);
  if (fitted.maximized) gtk_window_maximize(self->window);
  // Until `self` is gone: the window may outlive it.
  g_signal_connect_object(self->window, "size-allocate", G_CALLBACK(window_size_cb), self, G_CONNECT_SWAPPED);
  g_signal_connect_object(self->window, "window-state-event", G_CALLBACK(window_state_cb), self, G_CONNECT_SWAPPED);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  // Somebody opened Vaelik again. Only its window comes to the front: a
  // second one would have another engine, and would take the security channel,
  // the privacy cover and the lock signals from the first. Before its first
  // frame there is nothing to show yet, and first_frame_cb will. If that does
  // not come, the empty window is better than none: it can be closed.
  if (self->activated_at) {
    if (self->leaving) {
      // This window is going: main.cc opens another once it has.
      self->asked_again = TRUE;
    } else if (self->window && (gtk_widget_get_visible(GTK_WIDGET(self->window)) ||
                                g_get_monotonic_time() - self->activated_at > 10 * G_USEC_PER_SEC)) {
      gtk_window_present(self->window);
    }
    return;
  }
  self->activated_at = g_get_monotonic_time();

  // The icon that is installed with the menu entry, by its name.
  gtk_window_set_default_icon_name(APPLICATION_ID);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  g_set_weak_pointer(&self->window, window);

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
  gint title_height = 0;
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Vaelik");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
    gtk_widget_get_preferred_height(GTK_WIDGET(header_bar), &title_height, nullptr);
  } else {
    gtk_window_set_title(window, "Vaelik");
  }

  // As on macOS: under 760×480 the window holds too little to work in.
  GdkGeometry hints = {};
  hints.min_width = 760;
  hints.min_height = 480;
  gtk_window_set_geometry_hints(window, nullptr, &hints, GDK_HINT_MIN_SIZE);
  restore_window_state(self, title_height);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  self->security_view = GTK_WIDGET(view);
  g_object_add_weak_pointer(G_OBJECT(view), reinterpret_cast<gpointer*>(&self->security_view));
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  GtkWidget* overlay = gtk_overlay_new();
  gtk_container_add(GTK_CONTAINER(overlay), GTK_WIDGET(view));
  self->privacy_cover = gtk_event_box_new();
  // CSS avoids deprecated GTK color APIs under the runner's -Werror policy.
  GtkCssProvider* css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(css, "* { background-color: black; }", -1, nullptr);
  gtk_style_context_add_provider(gtk_widget_get_style_context(self->privacy_cover), GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  g_object_unref(css);
  gtk_overlay_add_overlay(GTK_OVERLAY(overlay), self->privacy_cover);
  gtk_widget_set_no_show_all(self->privacy_cover, TRUE);
  gtk_widget_show(overlay);
  gtk_container_add(GTK_CONTAINER(window), overlay);
  g_object_add_weak_pointer(G_OBJECT(self->privacy_cover), reinterpret_cast<gpointer*>(&self->privacy_cover));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->security_channel = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)), "vaelik/security", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->security_channel, security_method, self, nullptr);
  self->session_bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (self->session_bus) {
    size_t subscription_index = 0;
    for (const char* service : {"org.freedesktop.ScreenSaver", "org.gnome.ScreenSaver", "org.cinnamon.ScreenSaver"}) {
      self->session_subscriptions[subscription_index++] = g_dbus_connection_signal_subscribe(self->session_bus, service, service, "ActiveChanged", nullptr, nullptr, G_DBUS_SIGNAL_FLAGS_NONE, security_signal, self, nullptr);
    }
  }
  self->system_bus = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, nullptr);
  if (self->system_bus) self->sleep_subscription = g_dbus_connection_signal_subscribe(self->system_bus, "org.freedesktop.login1", "org.freedesktop.login1.Manager", "PrepareForSleep", "/org/freedesktop/login1", nullptr, G_DBUS_SIGNAL_FLAGS_NONE, security_signal, self, nullptr);
  if (self->system_bus) {
    self->session_lock = session_lock_watch(
        self->system_bus,
        [](gpointer data) { redact_for_system_lock(MY_APPLICATION(data)); }, self);
  }

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    // A session bus that does not give the name, or a first Vaelik that does
    // not answer: it starts as always, and if the vault is taken, says so.
    g_warning("Vaelik cannot tell whether it is already open: %s", error->message);
    g_clear_error(&error);
    g_application_set_flags(application, G_APPLICATION_NON_UNIQUE);
    if (!g_application_register(application, nullptr, &error)) {
      g_warning("Failed to register: %s", error->message);
      *exit_status = 1;
      return TRUE;
    }
  }

  // In a second process, this activates the first one, and there is no more
  // to do here.
  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  // What changed in the last half second.
  g_clear_handle_id(&self->window_state_timer, g_source_remove);
  save_window_state(self);

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->security_channel) fl_method_channel_set_method_call_handler(self->security_channel, nullptr, nullptr, nullptr);
  g_clear_object(&self->security_channel);
  g_clear_pointer(&self->session_lock, session_lock_unwatch);
  if (self->session_bus) for (guint id : self->session_subscriptions) { if (id) g_dbus_connection_signal_unsubscribe(self->session_bus, id); }
  if (self->system_bus && self->sleep_subscription) g_dbus_connection_signal_unsubscribe(self->system_bus, self->sleep_subscription);
  g_clear_object(&self->session_bus);
  g_clear_object(&self->system_bus);
  g_clear_handle_id(&self->window_state_timer, g_source_remove);
  g_clear_weak_pointer(&self->window);
  g_clear_pointer(&self->window_state_path, g_free);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

// One Vaelik per session: opening it again brings its window to the front.
// Not with VAELIK_DATA, which asks for another profile on purpose, nor in
// Debug, where a test would activate the person's app and have no window.
static GApplicationFlags application_flags() {
#ifdef NDEBUG
  // No flags. The name of that value changed in GLib 2.74, and the old one is
  // an error under -Werror.
  if (!g_getenv("VAELIK_DATA")) return static_cast<GApplicationFlags>(0);
#endif
  return G_APPLICATION_NON_UNIQUE;
}

gboolean my_application_asked_again(MyApplication* self) { return self->asked_again; }

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     application_flags(), nullptr));
}
