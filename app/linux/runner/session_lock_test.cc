// session_lock.cc against a logind of the test's own, on a bus of its own.
// Not part of the app: tool/test-linux-runner.sh builds and runs it.

#include "session_lock.h"

#include <unistd.h>

static const gchar kMine[] = "/org/freedesktop/login1/session/_32";
static const gchar kOther[] = "/org/freedesktop/login1/session/_37";
static const gchar kSession[] = "org.freedesktop.login1.Session";

static const gchar kManagerXml[] =
    "<node><interface name='org.freedesktop.login1.Manager'>"
    "<method name='GetSession'><arg type='s' direction='in'/>"
    "<arg type='o' direction='out'/></method>"
    "<method name='GetSessionByPID'><arg type='u' direction='in'/>"
    "<arg type='o' direction='out'/></method>"
    "</interface></node>";

struct Fixture {
  GTestDBus* daemon;
  GDBusConnection* logind;
  GDBusConnection* app;
  GDBusNodeInfo* node;
  gboolean knows_auto;
  gboolean knows_pid;
  int asked;
  int locked;
};

static void on_method(GDBusConnection*, const gchar*, const gchar*,
                      const gchar*, const gchar* method, GVariant* arguments,
                      GDBusMethodInvocation* invocation, gpointer data) {
  Fixture* f = static_cast<Fixture*>(data);
  f->asked++;
  gboolean known = FALSE;
  if (g_strcmp0(method, "GetSession") == 0) {
    const gchar* id = nullptr;
    g_variant_get(arguments, "(&s)", &id);
    known = f->knows_auto && g_strcmp0(id, "auto") == 0;
  } else {
    guint32 pid = 0;
    g_variant_get(arguments, "(u)", &pid);
    known = f->knows_pid && pid == static_cast<guint32>(getpid());
  }
  if (known) {
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(o)", kMine));
  } else {
    g_dbus_method_invocation_return_dbus_error(
        invocation, "org.freedesktop.login1.NoSuchSession", "No session");
  }
}

static const GDBusInterfaceVTable kVtable = {on_method, nullptr, nullptr, {}};

static GDBusConnection* connect(GTestDBus* daemon) {
  g_autoptr(GError) error = nullptr;
  GDBusConnection* bus = g_dbus_connection_new_for_address_sync(
      g_test_dbus_get_bus_address(daemon),
      static_cast<GDBusConnectionFlags>(
          G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT |
          G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION),
      nullptr, nullptr, &error);
  g_assert_no_error(error);
  return bus;
}

// Lets what is on its way arrive: nothing tells when nothing will come.
static void settle() {
  gboolean over = FALSE;
  g_timeout_add(
      150,
      [](gpointer data) -> gboolean {
        *static_cast<gboolean*>(data) = TRUE;
        return G_SOURCE_REMOVE;
      },
      &over);
  while (!over) g_main_context_iteration(nullptr, TRUE);
}

static void set_up(Fixture* f, gconstpointer) {
  f->knows_auto = f->knows_pid = TRUE;
  f->daemon = g_test_dbus_new(G_TEST_DBUS_NONE);
  g_test_dbus_up(f->daemon);
  f->logind = connect(f->daemon);
  f->app = connect(f->daemon);
  f->node = g_dbus_node_info_new_for_xml(kManagerXml, nullptr);
  g_dbus_connection_register_object(f->logind, "/org/freedesktop/login1",
                                    f->node->interfaces[0], &kVtable, f,
                                    nullptr, nullptr);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) owned = g_dbus_connection_call_sync(
      f->logind, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "RequestName",
      g_variant_new("(su)", "org.freedesktop.login1", 0), nullptr,
      G_DBUS_CALL_FLAGS_NONE, -1, nullptr, &error);
  g_assert_no_error(error);
}

static void tear_down(Fixture* f, gconstpointer) {
  g_dbus_node_info_unref(f->node);
  g_dbus_connection_close_sync(f->app, nullptr, nullptr);
  g_dbus_connection_close_sync(f->logind, nullptr, nullptr);
  g_object_unref(f->app);
  g_object_unref(f->logind);
  g_test_dbus_down(f->daemon);
  g_object_unref(f->daemon);
}

static SessionLock* watch(Fixture* f) {
  return session_lock_watch(
      f->app, [](gpointer data) { static_cast<Fixture*>(data)->locked++; }, f);
}

static void emit_lock(Fixture* f, const gchar* path) {
  g_dbus_connection_emit_signal(f->logind, nullptr, path, kSession, "Lock",
                                nullptr, nullptr);
}

static void emit_property(Fixture* f, const gchar* path, const gchar* name,
                          gboolean value) {
  GVariantBuilder changed;
  g_variant_builder_init(&changed, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&changed, "{sv}", name, g_variant_new_boolean(value));
  g_dbus_connection_emit_signal(
      f->logind, nullptr, path, "org.freedesktop.DBus.Properties",
      "PropertiesChanged",
      g_variant_new("(sa{sv}as)", kSession, &changed, nullptr), nullptr);
}

static void test_lock(Fixture* f, gconstpointer) {
  SessionLock* lock = watch(f);
  settle();
  g_assert_cmpint(f->asked, ==, 1);
  emit_lock(f, kMine);
  settle();
  g_assert_cmpint(f->locked, ==, 1);
  // Someone else's session, on the same machine.
  emit_lock(f, kOther);
  settle();
  g_assert_cmpint(f->locked, ==, 1);
  session_lock_unwatch(lock);
}

static void test_hint(Fixture* f, gconstpointer) {
  SessionLock* lock = watch(f);
  settle();
  emit_property(f, kMine, "LockedHint", TRUE);
  settle();
  g_assert_cmpint(f->locked, ==, 1);
  // Unlocked, idle, someone else's: none of them locks.
  emit_property(f, kMine, "LockedHint", FALSE);
  emit_property(f, kMine, "IdleHint", TRUE);
  emit_property(f, kOther, "LockedHint", TRUE);
  settle();
  g_assert_cmpint(f->locked, ==, 1);
  session_lock_unwatch(lock);
}

static void test_by_pid(Fixture* f, gconstpointer) {
  f->knows_auto = FALSE;
  SessionLock* lock = watch(f);
  settle();
  g_assert_cmpint(f->asked, ==, 2);
  emit_lock(f, kMine);
  settle();
  g_assert_cmpint(f->locked, ==, 1);
  session_lock_unwatch(lock);
}

static void test_no_session(Fixture* f, gconstpointer) {
  f->knows_auto = f->knows_pid = FALSE;
  SessionLock* lock = watch(f);
  settle();
  emit_lock(f, kMine);
  settle();
  g_assert_cmpint(f->locked, ==, 0);
  session_lock_unwatch(lock);
}

static void test_unwatch(Fixture* f, gconstpointer) {
  SessionLock* lock = watch(f);
  settle();
  // One on its way when it stops, and one after.
  emit_lock(f, kMine);
  g_dbus_connection_flush_sync(f->logind, nullptr, nullptr);
  session_lock_unwatch(lock);
  emit_lock(f, kMine);
  settle();
  g_assert_cmpint(f->locked, ==, 0);
  // Before it knows which session is its own.
  session_lock_unwatch(watch(f));
  settle();
  emit_lock(f, kMine);
  settle();
  g_assert_cmpint(f->locked, ==, 0);
}

int main(int argc, char** argv) {
  g_test_init(&argc, &argv, nullptr);
  const struct {
    const char* name;
    void (*run)(Fixture*, gconstpointer);
  } tests[] = {
      {"/session-lock/lock", test_lock},
      {"/session-lock/locked-hint", test_hint},
      {"/session-lock/by-pid", test_by_pid},
      {"/session-lock/no-session", test_no_session},
      {"/session-lock/unwatch", test_unwatch},
  };
  for (const auto& test : tests) {
    g_test_add(test.name, Fixture, nullptr, set_up, test.run, tear_down);
  }
  return g_test_run();
}
