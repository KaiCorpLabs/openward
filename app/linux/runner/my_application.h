#ifndef FLUTTER_MY_APPLICATION_H_
#define FLUTTER_MY_APPLICATION_H_

#include <gtk/gtk.h>

G_DECLARE_FINAL_TYPE(MyApplication,
                     my_application,
                     MY,
                     APPLICATION,
                     GtkApplication)

/**
 * my_application_new:
 *
 * Creates a new Flutter-based application.
 *
 * Returns: a new #MyApplication.
 */
MyApplication* my_application_new();

/**
 * my_application_asked_again:
 *
 * Whether somebody opened the app again while it was quitting: once it has
 * ended, there is another to open.
 */
gboolean my_application_asked_again(MyApplication* self);

#endif  // FLUTTER_MY_APPLICATION_H_
