#include <unistd.h>

#include "my_application.h"

int main(int argc, char** argv) {
  MyApplication* app = my_application_new();
  const int status = g_application_run(G_APPLICATION(app), argc, argv);
  const gboolean asked_again = my_application_asked_again(app);
  g_object_unref(app);
  // In the place of this process and not beside it: the vault is still locked
  // until this one is gone.
  if (asked_again) execv("/proc/self/exe", argv);
  return status;
}
