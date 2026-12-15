// Linux only: GTK 4 and WebKitGTK 6.0 for PilcrowLinux, with small helpers for what Swift
// can't call directly (macros, casts, varargs).
#include <gtk/gtk.h>
#include <adwaita.h>
#include <webkit/webkit.h>
#include <jsc/jsc.h>
#include <glib-unix.h>

// libdispatch's main queue, as CoreFoundation's run loop drives it on Linux: an eventfd that is
// readable while the main queue has work, and the call that does the work.
extern int _dispatch_get_main_queue_handle_4CF(void);
extern void _dispatch_main_queue_callback_4CF(void *msg);

static inline gulong pl_connect(gpointer instance, const char *signal, GCallback handler, gpointer data, GClosureNotify destroy) {
    return g_signal_connect_data(instance, signal, handler, data, destroy, (GConnectFlags)0);
}
static inline gulong pl_connect_after(gpointer instance, const char *signal, GCallback handler, gpointer data, GClosureNotify destroy) {
    return g_signal_connect_data(instance, signal, handler, data, destroy, G_CONNECT_AFTER);
}
static inline GtkWidget *pl_widget(gpointer p) { return GTK_WIDGET(p); }
static inline GtkWindow *pl_window(gpointer p) { return GTK_WINDOW(p); }
static inline GtkBox *pl_box(gpointer p) { return GTK_BOX(p); }
static inline GtkButton *pl_button(gpointer p) { return GTK_BUTTON(p); }
static inline GtkLabel *pl_label(gpointer p) { return GTK_LABEL(p); }
static inline GtkPaned *pl_paned(gpointer p) { return GTK_PANED(p); }
static inline GtkHeaderBar *pl_headerbar(gpointer p) { return GTK_HEADER_BAR(p); }
static inline GtkApplication *pl_application(gpointer p) { return GTK_APPLICATION(p); }
static inline GtkApplicationWindow *pl_appwindow(gpointer p) { return GTK_APPLICATION_WINDOW(p); }
static inline GtkEditable *pl_editable(gpointer p) { return GTK_EDITABLE(p); }
static inline GtkEntry *pl_entry(gpointer p) { return GTK_ENTRY(p); }
static inline GtkStack *pl_stack(gpointer p) { return GTK_STACK(p); }
static inline void pl_set_button(gpointer p, guint b) { gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(p), b); }
static inline GtkFrame *pl_frame(gpointer p) { return GTK_FRAME(p); }
static inline AdwPreferencesDialog *pl_prefdialog(gpointer p) { return ADW_PREFERENCES_DIALOG(p); }
static inline AdwPreferencesPage *pl_prefpage(gpointer p) { return ADW_PREFERENCES_PAGE(p); }
static inline AdwPreferencesGroup *pl_prefgroup(gpointer p) { return ADW_PREFERENCES_GROUP(p); }
static inline AdwPreferencesRow *pl_prefrow(gpointer p) { return ADW_PREFERENCES_ROW(p); }
static inline AdwActionRow *pl_actionrow(gpointer p) { return ADW_ACTION_ROW(p); }
static inline GtkSpinButton *pl_spinbutton(gpointer p) { return GTK_SPIN_BUTTON(p); }
static inline GtkCheckButton *pl_checkbutton(gpointer p) { return GTK_CHECK_BUTTON(p); }
static inline GtkSpinner *pl_spinner(gpointer p) { return GTK_SPINNER(p); }
static inline GtkMenuButton *pl_menubutton(gpointer p) { return GTK_MENU_BUTTON(p); }
static inline GtkToggleButton *pl_togglebutton(gpointer p) { return GTK_TOGGLE_BUTTON(p); }
static inline GtkSearchEntry *pl_searchentry(gpointer p) { return GTK_SEARCH_ENTRY(p); }
static inline GApplication *pl_gapplication(gpointer p) { return G_APPLICATION(p); }
static inline GActionMap *pl_actionmap(gpointer p) { return G_ACTION_MAP(p); }
static inline GAction *pl_action(gpointer p) { return G_ACTION(p); }
static inline GSimpleAction *pl_simpleaction(gpointer p) { return G_SIMPLE_ACTION(p); }
static inline GMenuModel *pl_menumodel(gpointer p) { return G_MENU_MODEL(p); }
static inline GObject *pl_object(gpointer p) { return G_OBJECT(p); }
static inline GListModel *pl_listmodel(gpointer p) { return G_LIST_MODEL(p); }
static inline GFile *pl_file(gpointer p) { return G_FILE(p); }
static inline GtkEventController *pl_controller(gpointer p) { return GTK_EVENT_CONTROLLER(p); }
static inline WebKitWebView *pl_webview(gpointer p) { return WEBKIT_WEB_VIEW(p); }
static inline WebKitNavigationPolicyDecision *pl_navdecision(gpointer p) { return WEBKIT_NAVIGATION_POLICY_DECISION(p); }
static inline WebKitPolicyDecision *pl_decision(gpointer p) { return WEBKIT_POLICY_DECISION(p); }
static inline GtkNative *pl_native(gpointer p) { return GTK_NATIVE(p); }
static inline GtkTextView *pl_textview(gpointer p) { return GTK_TEXT_VIEW(p); }
static inline GtkCheckButton *pl_check(gpointer p) { return GTK_CHECK_BUTTON(p); }
static inline GtkDropDown *pl_dropdown(gpointer p) { return GTK_DROP_DOWN(p); }
static inline GtkPopover *pl_popover(gpointer p) { return GTK_POPOVER(p); }
static inline GtkScrolledWindow *pl_scrolled(gpointer p) { return GTK_SCROLLED_WINDOW(p); }
static inline GtkStyleProvider *pl_styleprovider(gpointer p) { return GTK_STYLE_PROVIDER(p); }
static inline GtkCenterBox *pl_centerbox(gpointer p) { return GTK_CENTER_BOX(p); }
static inline GtkOverlay *pl_overlay(gpointer p) { return GTK_OVERLAY(p); }
static inline GtkGrid *pl_grid(gpointer p) { return GTK_GRID(p); }
static inline GtkSpinButton *pl_spin(gpointer p) { return GTK_SPIN_BUTTON(p); }
static inline GtkSwitch *pl_switch(gpointer p) { return GTK_SWITCH(p); }
static inline GtkCalendar *pl_calendar(gpointer p) { return GTK_CALENDAR(p); }
static inline GtkListBox *pl_listbox(gpointer p) { return GTK_LIST_BOX(p); }
static inline GtkListBoxRow *pl_listboxrow(gpointer p) { return GTK_LIST_BOX_ROW(p); }
static inline GtkFileDialog *pl_filedialog(gpointer p) { return GTK_FILE_DIALOG(p); }
static inline AdwDialog *pl_adwdialog(gpointer p) { return ADW_DIALOG(p); }
static inline AdwAlertDialog *pl_alertdialog(gpointer p) { return ADW_ALERT_DIALOG(p); }
static inline AdwStatusPage *pl_statuspage(gpointer p) { return ADW_STATUS_PAGE(p); }
static inline AdwToolbarView *pl_toolbarview(gpointer p) { return ADW_TOOLBAR_VIEW(p); }
static inline AdwHeaderBar *pl_adwheaderbar(gpointer p) { return ADW_HEADER_BAR(p); }
static inline AdwEntryRow *pl_entryrow(gpointer p) { return ADW_ENTRY_ROW(p); }
static inline AdwSwitchRow *pl_switchrow(gpointer p) { return ADW_SWITCH_ROW(p); }
static inline AdwSpinRow *pl_spinrow(gpointer p) { return ADW_SPIN_ROW(p); }
static inline AdwComboRow *pl_comborow(gpointer p) { return ADW_COMBO_ROW(p); }
static inline AdwToastOverlay *pl_toastoverlay(gpointer p) { return ADW_TOAST_OVERLAY(p); }
static inline GdkSurface *pl_surface(gpointer p) { return GDK_SURFACE(p); }

static inline GVariant *pl_variant_string(const char *s) { return g_variant_new_string(s); }
// A dictionary of one string, for webkit_web_view_call_async_javascript_function's arguments.
static inline GVariant *pl_one_string_dict(const char *key, const char *value) {
    GVariantBuilder b;
    g_variant_builder_init(&b, G_VARIANT_TYPE("a{sv}"));
    g_variant_builder_add(&b, "{sv}", key, g_variant_new_string(value));
    return g_variant_builder_end(&b);
}

// gtk_application_set_accels_for_action takes a NULL-terminated array.
static inline void pl_set_accels(GtkApplication *app, const char *action, const char *a, const char *b) {
    const char *accels[3] = { a, b, NULL };
    if (!a) { accels[0] = NULL; } else if (!b) { accels[1] = NULL; }
    gtk_application_set_accels_for_action(app, action, accels);
}
static inline void pl_menu_item_set_string(GMenuItem *item, const char *name, const char *value) {
    g_menu_item_set_attribute_value(item, name, g_variant_new_string(value));
}
