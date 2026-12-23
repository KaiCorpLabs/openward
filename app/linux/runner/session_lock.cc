#include "session_lock.h"

#include <unistd.h>

static const gchar kLogin[] = "org.freedesktop.login1";
static const gchar kManagerPath[] = "/org/freedesktop/login1";
static const gchar kManager[] = "org.freedesktop.login1.Manager";
static const gchar kSession[] = "org.freedesktop.login1.Session";

struct _SessionLock {
  GDBusConnection* bus;
  GCancellable* cancellable;
  SessionLockCallback locked;
  gpointer data;
  guint lock_subscription;
  guint hint_subscription;
};

static void on_lock(GDBusConnection*, const gchar*, const gchar*, const gchar*,
                    const gchar*, GVariant*, gpointer data) {
  SessionLock* self = static_cast<SessionLock*>(data);
  self->locked(self->data);
}

static void on_properties(GDBusConnection*, const gchar*, const gchar*,
                          const gchar*, const gchar*, GVariant* parameters,
                          gpointer data) {
  if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(sa{sv}as)"))) return;
  g_autoptr(GVariant) changed = g_variant_get_child_value(parameters, 1);
  gboolean hint = FALSE;
  if (!g_variant_lookup(changed, "LockedHint", "b", &hint) || !hint) return;
  SessionLock* self = static_cast<SessionLock*>(data);
  self->locked(self->data);
}

// logind signals from the session's own path, never from the
// `session/auto` alias: a match on the alias would hear nothing.
static void subscribe(SessionLock* self, const gchar* path) {
  self->lock_subscription = g_dbus_connection_signal_subscribe(
      self->bus, kLogin, kSession, "Lock", path, nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE, on_lock, self, nullptr);
  self->hint_subscription = g_dbus_connection_signal_subscribe(
      self->bus, kLogin, "org.freedesktop.DBus.Properties",
      "PropertiesChanged", path, kSession, G_DBUS_SIGNAL_FLAGS_NONE,
      on_properties, self, nullptr);
}

static void ask(SessionLock* self, const gchar* method, GVariant* arguments,
                GAsyncReadyCallback answered) {
  // Async: a system bus that takes its time does not hold the window back.
  g_dbus_connection_call(self->bus, kLogin, kManagerPath, kManager, method,
                         arguments, G_VARIANT_TYPE("(o)"),
                         G_DBUS_CALL_FLAGS_NONE, -1, self->cancellable,
                         answered, self);
}

// Subscribes to the session in an answer. False if there is none and it can
// be asked for another way: cancelled, `self` is gone.
static gboolean take(GObject* bus, GAsyncResult* result, gpointer data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) answer = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(bus), result, &error);
  if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) return TRUE;
  if (answer == nullptr) return FALSE;
  const gchar* path = nullptr;
  g_variant_get(answer, "(&o)", &path);
  subscribe(static_cast<SessionLock*>(data), path);
  return TRUE;
}

static void on_session_by_pid(GObject* bus, GAsyncResult* result,
                              gpointer data) {
  // No session here (no logind, a service): the ScreenSaver services and
  // the time without use are what is left.
  take(bus, result, data);
}

static void on_session(GObject* bus, GAsyncResult* result, gpointer data) {
  if (take(bus, result, data)) return;
  // A logind older than `auto` (systemd 243), or elogind.
  ask(static_cast<SessionLock*>(data), "GetSessionByPID",
      g_variant_new("(u)", static_cast<guint32>(getpid())),
      on_session_by_pid);
}

SessionLock* session_lock_watch(GDBusConnection* system_bus,
                                SessionLockCallback locked, gpointer data) {
  SessionLock* self = g_new0(SessionLock, 1);
  self->bus = G_DBUS_CONNECTION(g_object_ref(system_bus));
  self->cancellable = g_cancellable_new();
  self->locked = locked;
  self->data = data;
  // `auto`: the session this process is in or, started by the user's
  // service manager as desktops do, the one on the user's screen.
  ask(self, "GetSession", g_variant_new("(s)", "auto"), on_session);
  return self;
}

void session_lock_unwatch(SessionLock* self) {
  g_cancellable_cancel(self->cancellable);
  if (self->lock_subscription != 0) {
    g_dbus_connection_signal_unsubscribe(self->bus, self->lock_subscription);
  }
  if (self->hint_subscription != 0) {
    g_dbus_connection_signal_unsubscribe(self->bus, self->hint_subscription);
  }
  g_object_unref(self->cancellable);
  g_object_unref(self->bus);
  g_free(self);
}
