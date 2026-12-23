#ifndef RUNNER_SESSION_LOCK_H_
#define RUNNER_SESSION_LOCK_H_

#include <gio/gio.h>

// Tells when logind locks this session: its Lock signal (`loginctl
// lock-session`, an idle daemon) and its LockedHint, which the screen locker
// sets. Compositors without a ScreenSaver service on the session bus (sway,
// Hyprland) say it nowhere else.
//
// GIO alone, so that session_lock_test.cc can try it against a logind of
// its own.
typedef struct _SessionLock SessionLock;
typedef void (*SessionLockCallback)(gpointer data);

// Finds this process's session and watches it. `locked` is called on the
// main context that is the default here, once for each thing logind says.
SessionLock* session_lock_watch(GDBusConnection* system_bus,
                                SessionLockCallback locked, gpointer data);

// Stops; `locked` is not called again.
void session_lock_unwatch(SessionLock* self);

#endif  // RUNNER_SESSION_LOCK_H_
