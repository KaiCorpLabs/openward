#include "window_state.h"

static const gchar kGroup[] = "window";
static const WindowState kFirstTime = {1280, 720, FALSE};

// GTK itself keeps the window over its minimum, which counts the title bar:
// these only tell a size from nonsense.
static const gint kLeast = 200;
static const gint kMost = 1 << 16;

gchar* window_state_path(const gchar* own_data, const gchar* application_id) {
  if (own_data != nullptr) {
    return *own_data ? g_build_filename(own_data, "window.ini", nullptr)
                     : nullptr;
  }
  return g_build_filename(g_get_user_data_dir(), application_id, "window.ini",
                          nullptr);
}

WindowState window_state_load(const gchar* path) {
  // Only a file: opening a pipe would wait for somebody to write to it.
  if (path == nullptr || !g_file_test(path, G_FILE_TEST_IS_REGULAR)) {
    return kFirstTime;
  }
  g_autoptr(GKeyFile) file = g_key_file_new();
  if (!g_key_file_load_from_file(file, path, G_KEY_FILE_NONE, nullptr)) {
    return kFirstTime;
  }
  WindowState state = {};
  g_autoptr(GError) no_maximized = nullptr;
  // What is not a number comes back as 0.
  state.width = g_key_file_get_integer(file, kGroup, "width", nullptr);
  state.height = g_key_file_get_integer(file, kGroup, "height", nullptr);
  state.maximized =
      g_key_file_get_boolean(file, kGroup, "maximized", &no_maximized);
  if (no_maximized != nullptr || state.width < kLeast || state.width > kMost ||
      state.height < kLeast || state.height > kMost) {
    return kFirstTime;
  }
  return state;
}

gboolean window_state_save(const gchar* path, const WindowState* state) {
  if (path == nullptr) return FALSE;
  g_autofree gchar* folder = g_path_get_dirname(path);
  g_autofree gchar* vault = g_build_filename(folder, "vault.db", nullptr);
  if (!g_file_test(vault, G_FILE_TEST_IS_REGULAR)) return FALSE;

  g_autoptr(GKeyFile) file = g_key_file_new();
  g_key_file_set_integer(file, kGroup, "width", state->width);
  g_key_file_set_integer(file, kGroup, "height", state->height);
  g_key_file_set_boolean(file, kGroup, "maximized", state->maximized);
  gsize length = 0;
  g_autofree gchar* text = g_key_file_to_data(file, &length, nullptr);
  g_autoptr(GError) error = nullptr;
  // Whole or not at all, and private like the rest of the folder.
  if (!g_file_set_contents_full(path, text, static_cast<gssize>(length),
                                G_FILE_SET_CONTENTS_CONSISTENT, 0600,
                                &error)) {
    g_warning("The size of the window was not saved: %s", error->message);
    return FALSE;
  }
  return TRUE;
}

WindowState window_state_fit(WindowState state, gint width, gint height) {
  // A screen that does not say how much room it has limits nothing.
  if (width > 0) state.width = MIN(state.width, width);
  if (height > 0) state.height = MIN(state.height, height);
  return state;
}
