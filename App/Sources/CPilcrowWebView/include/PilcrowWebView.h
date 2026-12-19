/* PilcrowWebView: a C ABI over WebView2 (Evergreen) and the Win32 dialogs Pilcrow uses, for Swift.
 *
 * Threading: everything is called on the UI thread, an STA that runs a Win32 message loop; every
 * callback comes on that thread. Strings are UTF-8 and NUL-terminated; pointers given to callbacks
 * are valid only during the callback.
 *
 * Every view shares one WebView2 environment, configured once by PilcrowWebView_Configure before the
 * first view is created. Operations issued before a view is ready are queued and run in order; init
 * scripts always take effect before a navigation issued after them. After PilcrowWebView_Destroy no
 * callback for that view is ever invoked again.
 *
 * HRESULTs are int32_t (S_OK == 0, failures negative).
 */
#ifndef PILCROW_WEBVIEW_H
#define PILCROW_WEBVIEW_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PilcrowWebView PilcrowWebView;
/* A request for a resource being answered inside on_resource. */
typedef struct PilcrowWebViewResponder PilcrowWebViewResponder;

/* COREWEBVIEW2_KEY_EVENT_KIND */
enum { PILCROW_KEY_DOWN = 0, PILCROW_KEY_UP = 1, PILCROW_SYSTEM_KEY_DOWN = 2, PILCROW_SYSTEM_KEY_UP = 3 };

typedef struct PilcrowWebViewCallbacks {
    void *context;

    /* Creation finished: hr == 0 usable; hr < 0 failed (the handle must still be destroyed). */
    void (*on_ready)(void *context, int32_t hr);

    /* Source is supplied by WebView2, never by the message payload. Frame messages are marked 0. */
    void (*on_message)(void *context, const char *json, const char *source, int32_t main_frame);

    /* A navigation of the top frame (main_frame != 0) or of a frame. `own` marks a navigation the
     * view started itself (Navigate, Reload). Return nonzero to allow it. */
    int32_t (*on_navigation_starting)(void *context, const char *uri, uint64_t navigation_id,
                                      int32_t main_frame, int32_t user_initiated, int32_t own);

    /* The top frame's navigation finished (success != 0), or failed with a
     * COREWEBVIEW2_WEB_ERROR_STATUS (or an HRESULT when navigation_id == 0). */
    void (*on_navigation_completed)(void *context, uint64_t navigation_id, int32_t success, int32_t status);

    /* A request for the custom scheme, or for a document of any scheme. Answer it with
     * PilcrowWebView_Respond* before returning; an unanswered custom-scheme request gets a 404, any
     * other goes to the network. */
    void (*on_resource)(void *context, const char *uri, PilcrowWebViewResponder *responder);

    /* The back-forward list changed (a navigation, a fragment, pushState). */
    void (*on_history_changed)(void *context);

    /* A key that WebView2 treats as an accelerator (with Ctrl or Alt, or one that types nothing),
     * while the page has the keyboard. Return nonzero if handled: the page doesn't get it. */
    int32_t (*on_key)(void *context, uint32_t virtual_key, int32_t kind, int32_t repeat);

    /* The page took the keyboard. */
    void (*on_focus)(void *context);

    /* A console message (DevTools Runtime.consoleAPICalled's parameters), when PILCROW_DEBUG is set. */
    void (*on_console)(void *context, const char *json);

    /* Fetch.requestPaused response events used to attach document CSP headers. The client must
     * continue each intercepted request with PilcrowWebView_Call. */
    void (*on_protocol_event)(void *context, const char *method, const char *json);
} PilcrowWebViewCallbacks;

typedef void (*PilcrowWebViewCompletion)(void *context, int32_t hr, const char *result_json);

/* The shared environment: user data folder, extra browser arguments, and a custom scheme served
 * through on_resource (secure, with an authority, open to every origin). Call before the first view. */
void PilcrowWebView_Configure(const char *user_data_dir, const char *browser_arguments, const char *scheme);

/* A view filling the client area of `parent_hwnd`. NULL only for invalid arguments. */
PilcrowWebView *PilcrowWebView_Create(void *parent_hwnd, const PilcrowWebViewCallbacks *callbacks);
void PilcrowWebView_Destroy(PilcrowWebView *view);

/* Fits the view to its parent's client area; call when the parent is resized. */
void PilcrowWebView_Resize(PilcrowWebView *view);
void PilcrowWebView_SetVisible(PilcrowWebView *view, int32_t visible);
void PilcrowWebView_Focus(PilcrowWebView *view);
/* The color shown before a page paints (0xAARRGGBB; alpha 0 or 255). */
void PilcrowWebView_SetBackground(PilcrowWebView *view, uint32_t argb);

/* Disables markup scripts while preserving host-injected scripts. Also intercepts document
 * responses for the client's CSP policy. This setup completes before subsequent navigations. */
void PilcrowWebView_SetPageScripts(PilcrowWebView *view, int32_t allows);

/* A script run in every frame at its document's creation, for every later navigation. Returns a
 * handle for PilcrowWebView_RemoveInitScript. */
uint32_t PilcrowWebView_AddInitScript(PilcrowWebView *view, const char *script);
void PilcrowWebView_RemoveInitScript(PilcrowWebView *view, uint32_t handle);

/* User scripts keep their top-level lexical bindings available to later host evaluations.
 * End scripts execute through WebView2 after DOMContentLoaded, not through page script elements. */
void PilcrowWebView_AddUserScript(PilcrowWebView *view, const char *script, int32_t all_frames, int32_t at_end);

void PilcrowWebView_Navigate(PilcrowWebView *view, const char *url);
/* Loads the page again, bypassing the cache. */
void PilcrowWebView_Reload(PilcrowWebView *view);
void PilcrowWebView_GoHistory(PilcrowWebView *view, int32_t back);

/* Runs a script for its effect in the top frame, and in every frame too if all_frames != 0. */
void PilcrowWebView_ExecuteScript(PilcrowWebView *view, const char *script, int32_t all_frames);

/* Calls a DevTools Protocol method. Errors (including an immediate one) come through the completion. */
void PilcrowWebView_Call(PilcrowWebView *view, const char *method, const char *params_json,
                         PilcrowWebViewCompletion completion, void *context);

/* Answers a request with bytes, or with a file's contents (fails if it can't be opened). `headers`
 * is "Name: value" lines separated by CRLF. */
void PilcrowWebView_RespondData(PilcrowWebViewResponder *responder, int32_t status, const char *reason,
                                const char *headers, const void *data, uint64_t length);
int32_t PilcrowWebView_RespondFile(PilcrowWebViewResponder *responder, int32_t status, const char *reason,
                                   const char *headers, const char *path);

/* --- Dialogs (modal: they run their own message loop) --- */

/* A task dialog with buttons in order; `default_index` is the default button's index, and `cancel`
 * adds a Cancel button. Esc and the close box choose -1. */
int32_t PilcrowTaskDialog(void *owner, const char *window_title, const char *instruction, const char *content,
                          const char *const *buttons, int32_t count, int32_t default_index, int32_t cancel,
                          int32_t *chosen);

typedef void (*PilcrowFileCallback)(void *context, const char *path);

/* An Open dialog; `patterns` is "*.pdf;*.html" (NULL or "" for no filter). `each` gets every file
 * chosen. Returns S_OK, or HRESULT_FROM_WIN32(ERROR_CANCELLED) when cancelled. */
int32_t PilcrowFileOpen(void *owner, const char *title, const char *accept, const char *filter_name,
                        const char *patterns, int32_t multiple, PilcrowFileCallback each, void *context);

/* A Save dialog that confirms replacing a file. */
int32_t PilcrowFileSave(void *owner, const char *title, const char *name, PilcrowFileCallback done, void *context);

#ifdef __cplusplus
}
#endif
#endif
