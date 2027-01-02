#ifndef RUNNER_WINDOW_STATE_H_
#define RUNNER_WINDOW_STATE_H_

#include <glib.h>

// The size of the window and whether it was maximized, in window.ini beside
// the vault. Not in settings.json: Dart rewrites that one whole, and this is
// needed before Dart starts. Nor where the window was: Wayland does not tell,
// and on X11 the window manager decides.
//
// GLib alone, so that window_state_test.cc needs no window.
typedef struct {
  // As gtk_window_get_size and gtk_window_set_default_size count them, and
  // never those of a maximized window.
  gint width;
  gint height;
  gboolean maximized;
} WindowState;

// Where it is kept: in `own_data` (VAELIK_DATA) or, if null, in the app's
// folder of the user's data. Null if there is nowhere.
gchar* window_state_path(const gchar* own_data, const gchar* application_id);

// What `path` holds or, if it is missing, broken or absurd, the size of the
// first time.
WindowState window_state_load(const gchar* path);

// False if it was not written. It only writes beside a vault: the folder is
// for Dart to make, with its permissions, and one without a vault may be
// anybody's.
gboolean window_state_save(const gchar* path, const WindowState* state);

// No bigger than a screen with this much room.
WindowState window_state_fit(WindowState state, gint width, gint height);

#endif  // RUNNER_WINDOW_STATE_H_
