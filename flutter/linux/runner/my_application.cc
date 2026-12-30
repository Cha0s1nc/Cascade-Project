#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>
#include <string.h>

#include "flutter/generated_plugin_registrant.h"
#include "frame_guard.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Dart's cascade/window channel. isTiled: whether the window manager holds the
// window at a screen edge (lib/ui/compact_mode.dart).
static void window_method_cb(FlMethodChannel* channel, FlMethodCall* call, gpointer user_data) {
  if (g_strcmp0(fl_method_call_get_name(call), "isTiled") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  GdkWindow* window = gtk_widget_get_window(GTK_WIDGET(user_data));
  const int tiled = GDK_WINDOW_STATE_TILED | GDK_WINDOW_STATE_TOP_TILED | GDK_WINDOW_STATE_RIGHT_TILED |
                    GDK_WINDOW_STATE_BOTTOM_TILED | GDK_WINDOW_STATE_LEFT_TILED;
  g_autoptr(FlValue) result =
      fl_value_new_bool(window != nullptr && (gdk_window_get_state(window) & tiled) != 0);
  fl_method_call_respond_success(call, result, nullptr);
}

// Links like fallwater-cascade://next (lib/core/url_actions.dart). The app is not
// unique (G_APPLICATION_NON_UNIQUE: a second launch is a second Cascade, as it
// always was), so the running one owns this bus name, and a launch with a link
// hands the link to it and ends (my_application_local_command_line).
static const char kUrlBusName[] = APPLICATION_ID ".UrlActions";
static const char kUrlObjectPath[] = "/xyz/chaosinc/cascade/UrlActions";
static const char kUrlInterface[] = "xyz.chaosinc.cascade.UrlActions";
static const char kUrlIntrospection[] =
    "<node><interface name='xyz.chaosinc.cascade.UrlActions'>"
    "<method name='Open'><arg type='s' name='url' direction='in'/></method>"
    "</interface></node>";

static const char kUrlPrefix[] = "fallwater-cascade:";

static gboolean is_url_action(const gchar* arg) {
  return arg != nullptr && strlen(arg) <= 2048 && g_ascii_strncasecmp(arg, kUrlPrefix, strlen(kUrlPrefix)) == 0;
}

static void url_method_cb(GDBusConnection* connection, const gchar* sender, const gchar* object_path,
                          const gchar* interface_name, const gchar* method_name, GVariant* parameters,
                          GDBusMethodInvocation* invocation, gpointer user_data) {
  const gchar* url = nullptr;
  if (g_strcmp0(method_name, "Open") == 0) g_variant_get(parameters, "(&s)", &url);
  if (!is_url_action(url)) {
    g_dbus_method_invocation_return_error_literal(invocation, G_DBUS_ERROR, G_DBUS_ERROR_INVALID_ARGS,
                                                  "not a Cascade link");
    return;
  }
  g_autoptr(FlValue) value = fl_value_new_string(url);
  fl_method_channel_invoke_method(FL_METHOD_CHANNEL(user_data), "open", value, nullptr, nullptr, nullptr);
  g_dbus_method_invocation_return_value(invocation, nullptr);
}

static const GDBusInterfaceVTable kUrlVTable = {url_method_cb, nullptr, nullptr, {nullptr}};

static void url_bus_acquired_cb(GDBusConnection* connection, const gchar* name, gpointer user_data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GDBusNodeInfo) info = g_dbus_node_info_new_for_xml(kUrlIntrospection, &error);
  if (info == nullptr ||
      g_dbus_connection_register_object(connection, kUrlObjectPath, info->interfaces[0], &kUrlVTable,
                                        g_object_ref(user_data), g_object_unref, &error) == 0) {
    g_warning("URL actions: %s", error != nullptr ? error->message : "not registered");
  }
}

// Hands each link in |args| to a running Cascade; true when one took them.
static gboolean hand_over_url_actions(gchar** args) {
  gboolean any = FALSE;
  for (gchar** a = args; a != nullptr && *a != nullptr; a++) any = any || is_url_action(*a);
  if (!any) return FALSE;
  g_autoptr(GDBusConnection) bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (bus == nullptr) return FALSE;
  gboolean sent = FALSE;
  for (gchar** a = args; *a != nullptr; a++) {
    if (!is_url_action(*a)) continue;
    g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
        bus, kUrlBusName, kUrlObjectPath, kUrlInterface, "Open", g_variant_new("(s)", *a), nullptr,
        G_DBUS_CALL_FLAGS_NO_AUTO_START, 3000, nullptr, nullptr);
    if (reply != nullptr) sent = TRUE;
  }
  return sent;
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Always a header bar (client-side decorations), which Dart hides for the
  // in-line title bar (lib/ui/title_bar.dart). Hidden, it still leaves GTK's
  // shadow and resize edges, on GNOME and other window managers alike.
  gboolean use_header_bar = TRUE;
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "Cascade");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "Cascade");
  }

  // Cascade is dark only, so its window frame is too.
  g_object_set(gtk_settings_get_default(), "gtk-application-prefer-dark-theme", TRUE, NULL);
  gtk_window_set_default_size(window, 1280, 780);

  // Rounded corners: the window can be see-through (an alpha visual on X11;
  // Wayland always has one), Flutter clips its content to the radius
  // (lib/ui/title_bar.dart RoundedWindow), and GTK's own frame, which draws
  // the shadow and resize edges, takes the same radius. Maximized, GTK and
  // Flutter both go square.
  GdkVisual* visual = gdk_screen_get_rgba_visual(gtk_window_get_screen(window));
  if (visual != nullptr) gtk_widget_set_visual(GTK_WIDGET(window), visual);
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
  GtkCssProvider* css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(css,
      "window.background { background-color: transparent; }"
      "decoration { border-radius: 12px; }"
      ".maximized decoration, .fullscreen decoration, .tiled decoration { border-radius: 0; }",
      -1, nullptr);
  gtk_style_context_add_provider_for_screen(gtk_window_get_screen(window), GTK_STYLE_PROVIDER(css),
                                            GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  g_object_unref(css);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  install_frame_guard();
  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  // Transparent, so the rounded corners show what is behind the window.
  gdk_rgba_parse(&background_color, "#00000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  // Lives as long as the window, which it answers for.
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)),
                                                   "cascade/window", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, window_method_cb, window, nullptr);
  g_object_set_data_full(G_OBJECT(window), "cascade-window-channel", channel, g_object_unref);

  // Links a second launch passes on (hand_over_url_actions); the channel lives
  // as long as the window, and the bus name as long as the process.
  FlMethodChannel* url_channel = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)),
                                                       "cascade/url", FL_METHOD_CODEC(codec));
  g_object_set_data_full(G_OBJECT(window), "cascade-url-channel", url_channel, g_object_unref);
  g_bus_own_name(G_BUS_TYPE_SESSION, kUrlBusName, G_BUS_NAME_OWNER_FLAGS_NONE, url_bus_acquired_cb, nullptr,
                 nullptr, g_object_ref(url_channel), g_object_unref);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // A link for the Cascade that is already running goes to it, and this
  // launch ends there.
  if (hand_over_url_actions(*arguments + 1)) {
    *exit_status = 0;
    return TRUE;
  }
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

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
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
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

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
