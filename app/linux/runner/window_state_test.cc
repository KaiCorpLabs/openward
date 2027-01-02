// window_state.cc with files of the test's own. Not part of the app:
// tool/test-linux-runner.sh builds and runs it.

#include "window_state.h"

#include <glib/gstdio.h>
#include <sys/stat.h>

#include <initializer_list>

struct Fixture {
  gchar* folder;
  gchar* path;
  gchar* vault;
};

static void set_up(Fixture* f, gconstpointer) {
  g_autoptr(GError) error = nullptr;
  f->folder = g_dir_make_tmp("vaelik-window-XXXXXX", &error);
  g_assert_no_error(error);
  f->path = g_build_filename(f->folder, "window.ini", nullptr);
  f->vault = g_build_filename(f->folder, "vault.db", nullptr);
  g_assert_true(g_file_set_contents(f->vault, "a vault", -1, nullptr));
}

static void tear_down(Fixture* f, gconstpointer) {
  g_unlink(f->path);
  g_unlink(f->vault);
  // Empty: no temporary file was left behind.
  g_assert_cmpint(g_rmdir(f->folder), ==, 0);
  g_free(f->folder);
  g_free(f->path);
  g_free(f->vault);
}

static void assert_state(const WindowState& got, gint width, gint height,
                         gboolean maximized) {
  g_assert_cmpint(got.width, ==, width);
  g_assert_cmpint(got.height, ==, height);
  g_assert_cmpint(got.maximized, ==, maximized);
}

static void test_saved(Fixture* f, gconstpointer) {
  const WindowState before = {1000, 700, TRUE};
  g_assert_true(window_state_save(f->path, &before));
  assert_state(window_state_load(f->path), 1000, 700, TRUE);
  const WindowState after = {1900, 433, FALSE};
  g_assert_true(window_state_save(f->path, &after));
  assert_state(window_state_load(f->path), 1900, 433, FALSE);

  struct stat info = {};
  g_assert_cmpint(stat(f->path, &info), ==, 0);
  g_assert_cmpint(info.st_mode & 0777, ==, 0600);
  g_autofree gchar* vault = nullptr;
  g_assert_true(g_file_get_contents(f->vault, &vault, nullptr, nullptr));
  g_assert_cmpstr(vault, ==, "a vault");
}

static void test_unreadable(Fixture* f, gconstpointer) {
  assert_state(window_state_load(nullptr), 1280, 720, FALSE);
  assert_state(window_state_load(f->path), 1280, 720, FALSE);
  assert_state(window_state_load(f->folder), 1280, 720, FALSE);
  for (const char* text : {
           "",
           "\x01\xff not an ini",
           "[window]\n",
           "[other]\nwidth=1000\nheight=700\nmaximized=false\n",
           "[window]\nwidth=1000\nheight=700\n",
           "[window]\nwidth=1000\nheight=700\nmaximized=perhaps\n",
           "[window]\nwidth=1000\nheight=tall\nmaximized=true\n",
           "[window]\nwidth=1000\nheight=0\nmaximized=true\n",
           "[window]\nwidth=-1000\nheight=700\nmaximized=false\n",
           "[window]\nwidth=70000\nheight=700\nmaximized=false\n",
           "[window]\nwidth=99999999999999999999\nheight=700\nmaximized=false\n",
       }) {
    g_assert_true(g_file_set_contents(f->path, text, -1, nullptr));
    assert_state(window_state_load(f->path), 1280, 720, FALSE);
  }
}

// Opening it would wait, and the app would never start.
static void test_pipe(Fixture* f, gconstpointer) {
  g_assert_cmpint(mkfifo(f->path, 0600), ==, 0);
  assert_state(window_state_load(f->path), 1280, 720, FALSE);
}

static void test_only_beside_a_vault(Fixture* f, gconstpointer) {
  const WindowState state = {1000, 700, FALSE};
  g_assert_false(window_state_save(nullptr, &state));
  g_autofree gchar* missing = g_build_filename(f->folder, "missing", nullptr);
  g_autofree gchar* inside = g_build_filename(missing, "window.ini", nullptr);
  g_assert_false(window_state_save(inside, &state));
  g_assert_false(g_file_test(missing, G_FILE_TEST_EXISTS));
  g_unlink(f->vault);
  g_assert_false(window_state_save(f->path, &state));
  g_assert_false(g_file_test(f->path, G_FILE_TEST_EXISTS));
}

static void test_path() {
  g_autofree gchar* own = window_state_path("/a folder", "com.example.app");
  g_assert_cmpstr(own, ==, "/a folder/window.ini");
  g_autofree gchar* user = window_state_path(nullptr, "com.example.app");
  g_autofree gchar* expected = g_build_filename(
      g_get_user_data_dir(), "com.example.app", "window.ini", nullptr);
  g_assert_cmpstr(user, ==, expected);
  // Not the folder it was started from.
  g_assert_null(window_state_path("", "com.example.app"));
}

static void test_fit() {
  const WindowState wide = {3000, 1000, TRUE};
  assert_state(window_state_fit(wide, 1920, 1080), 1920, 1000, TRUE);
  assert_state(window_state_fit(wide, 3840, 800), 3000, 800, TRUE);
  assert_state(window_state_fit(wide, 3840, 2100), 3000, 1000, TRUE);
  assert_state(window_state_fit(wide, 0, 0), 3000, 1000, TRUE);
}

int main(int argc, char** argv) {
  g_test_init(&argc, &argv, nullptr);
  const struct {
    const char* name;
    void (*run)(Fixture*, gconstpointer);
  } tests[] = {
      {"/window-state/saved", test_saved},
      {"/window-state/unreadable", test_unreadable},
      {"/window-state/pipe", test_pipe},
      {"/window-state/only-beside-a-vault", test_only_beside_a_vault},
  };
  for (const auto& test : tests) {
    g_test_add(test.name, Fixture, nullptr, set_up, test.run, tear_down);
  }
  g_test_add_func("/window-state/path", test_path);
  g_test_add_func("/window-state/fit", test_fit);
  return g_test_run();
}
