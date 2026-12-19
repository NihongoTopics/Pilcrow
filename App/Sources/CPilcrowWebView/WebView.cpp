// PilcrowWebView: WRL over the WebView2 SDK. See the header for the contract.
#include "PilcrowWebView.h"

#include <windows.h>
#include <objbase.h>
#include <shlwapi.h>
#include <wrl.h>
#include <WebView2.h>
#include <WebView2EnvironmentOptions.h>

#include <algorithm>
#include <atomic>
#include <cstdlib>
#include <functional>
#include <map>
#include <limits>
#include <set>
#include <string>
#include <utility>
#include <vector>

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Make;

namespace {

std::wstring Widen(const char *s) {
    if (!s) return {};
    int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, nullptr, 0);
    if (n <= 1) return {};
    std::wstring w(static_cast<size_t>(n), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s, -1, w.data(), n);
    w.pop_back();
    return w;
}

std::string Narrow(const wchar_t *w) {
    if (!w) return {};
    int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
    if (n <= 1) return {};
    std::string s(static_cast<size_t>(n), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w, -1, s.data(), n, nullptr, nullptr);
    s.pop_back();
    return s;
}

// The one environment every view shares, created with the first view.
struct Environment {
    std::wstring userDataDir, arguments, scheme;
    ComPtr<ICoreWebView2Environment> env;
    HRESULT failure = S_OK;
    bool starting = false;
    std::vector<std::function<void()>> waiting;

    void Finish() {
        auto ops = std::move(waiting);
        waiting.clear();
        for (auto &op : ops) op();
    }

    void Start() {
        starting = true;
        auto options = Make<CoreWebView2EnvironmentOptions>();
        if (!arguments.empty()) options->put_AdditionalBrowserArguments(arguments.c_str());
        if (!scheme.empty()) {
            auto registration = Make<CoreWebView2CustomSchemeRegistration>(scheme.c_str());
            registration->put_TreatAsSecure(TRUE);
            registration->put_HasAuthorityComponent(TRUE);
            const wchar_t *origins[] = {L"*"};
            registration->SetAllowedOrigins(1, origins);
            ICoreWebView2CustomSchemeRegistration *registrations[] = {registration.Get()};
            ComPtr<ICoreWebView2EnvironmentOptions4> options4;
            if (SUCCEEDED(options.As(&options4))) options4->SetCustomSchemeRegistrations(1, registrations);
        }
        HRESULT hr = CreateCoreWebView2EnvironmentWithOptions(
            nullptr, userDataDir.empty() ? nullptr : userDataDir.c_str(), options.Get(),
            Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
                [this](HRESULT result, ICoreWebView2Environment *created) -> HRESULT {
                    if (FAILED(result) || !created) failure = FAILED(result) ? result : E_POINTER;
                    else env = created;
                    Finish();
                    return S_OK;
                }).Get());
        if (FAILED(hr)) {
            failure = hr;
            Finish();
        }
    }

    void With(std::function<void()> op) {
        if (env || FAILED(failure)) { op(); return; }
        waiting.push_back(std::move(op));
        if (!starting) Start();
    }
};

Environment environment;

} // namespace

struct PilcrowWebViewResponder {
    ICoreWebView2Environment *env = nullptr;
    ComPtr<ICoreWebView2WebResourceResponse> response;
};

struct PilcrowWebView {
    std::atomic<long> refs{1};
    HWND parent = nullptr;
    PilcrowWebViewCallbacks cb{};
    bool destroyed = false;
    bool ready = false;
    int pendingSetup = 0;
    std::vector<std::function<void()>> queue;    // waiting for ready
    std::vector<std::function<void()>> deferred; // navigations waiting for init scripts

    ComPtr<ICoreWebView2Controller> controller;
    ComPtr<ICoreWebView2> view;
    std::vector<std::pair<ComPtr<ICoreWebView2Frame>, EventRegistrationToken>> frames;
    std::vector<std::function<void()>> removeHandlers;

    // Init scripts by handle: WebView2's id once it is known; handles removed before that.
    uint32_t nextScript = 0;
    std::map<uint32_t, std::wstring> scriptIDs;
    std::vector<uint32_t> removedEarly;
    std::vector<std::pair<std::wstring, bool>> endScripts;
    int pendingEndScripts = 0;
    bool completionPending = false;
    UINT64 completedID = 0;
    BOOL completedOK = FALSE;
    int32_t completedStatus = 0;

    std::wstring EndSource(bool mainFrame) {
        std::wstring source;
        for (auto &entry : endScripts) {
            if (mainFrame || entry.second) { source += entry.first; source += L"\n;\n"; }
        }
        return source;
    }

    void CompleteNavigation() {
        if (destroyed || pendingEndScripts || !completionPending) return;
        completionPending = false;
        if (cb.on_navigation_completed)
            cb.on_navigation_completed(cb.context, completedID, completedOK ? 1 : 0, completedStatus);
    }

    void EndTopScripts() {
        auto source = EndSource(true);
        if (source.empty()) return;
        pendingEndScripts++;
        AddRef();
        HRESULT hr = view->ExecuteScript(
            source.c_str(),
            Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
                [this](HRESULT, LPCWSTR) -> HRESULT {
                    pendingEndScripts--;
                    CompleteNavigation();
                    Release();
                    return S_OK;
                }).Get());
        if (FAILED(hr)) { pendingEndScripts--; Release(); }
    }

    // Navigations the view starts itself: the URLs not yet seen starting, and the IDs of those started and not
    // yet completed.
    std::vector<std::wstring> ownURLs;
    std::set<UINT64> ownIDs;

    struct Hold {
        PilcrowWebView *owner;
        explicit Hold(PilcrowWebView *v) : owner(v) { owner->AddRef(); }
        ~Hold() { owner->Release(); }
    };

    void AddRef() { refs.fetch_add(1); }
    void Release() {
        if (refs.fetch_sub(1) == 1) delete this;
    }

    void Submit(std::function<void()> op) {
        if (destroyed) return;
        if (ready) op(); else queue.push_back(std::move(op));
    }

    void SubmitNavigation(std::function<void()> op) {
        Submit([this, op = std::move(op)]() mutable {
            if (pendingSetup > 0) deferred.push_back(std::move(op)); else op();
        });
    }

    void FlushDeferred() {
        if (pendingSetup > 0 || destroyed) return;
        auto ops = std::move(deferred);
        deferred.clear();
        for (auto &op : ops) { if (destroyed) return; op(); }
    }

    void Fail(HRESULT hr) {
        queue.clear();
        deferred.clear();
        if (!destroyed && cb.on_ready) cb.on_ready(cb.context, hr);
    }

    void Start() {
        AddRef();
        environment.With([this] {
            if (destroyed) { Release(); return; }
            if (!environment.env) { Fail(environment.failure); Release(); return; }
            HRESULT h = environment.env->CreateCoreWebView2Controller(
                parent,
                Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                    [this](HRESULT r, ICoreWebView2Controller *c) -> HRESULT {
                        OnController(r, c);
                        Release();
                        return S_OK;
                    }).Get());
            if (FAILED(h)) { Fail(h); Release(); }
        });
    }

    template <typename Interface, typename Remove>
    void Remember(ComPtr<Interface> source, EventRegistrationToken token, Remove remove) {
        removeHandlers.push_back([source, token, remove] { (source.Get()->*remove)(token); });
    }

    void Message(ICoreWebView2WebMessageReceivedEventArgs *args, bool mainFrame) {
        Hold hold(this);
        if (destroyed || !cb.on_message) return;
        LPWSTR json = nullptr, source = nullptr;
        HRESULT hr = args->get_WebMessageAsJson(&json);
        HRESULT sourceHR = args->get_Source(&source);
        if (SUCCEEDED(hr) && SUCCEEDED(sourceHR) && json && source) {
            std::string text = Narrow(json), origin = Narrow(source);
            cb.on_message(cb.context, text.c_str(), origin.c_str(), mainFrame ? 1 : 0);
        }
        CoTaskMemFree(json);
        CoTaskMemFree(source);
    }

    // Keeps every frame (and the frames in it) for messages and scripts until it goes.
    // A frame in a frame (`nested`) asks about its navigations itself; the view's
    // FrameNavigationStarting has those of the top frame's children.
    void TrackFrame(ICoreWebView2Frame *raw, bool nested) {
        ComPtr<ICoreWebView2Frame> frame = raw;
        EventRegistrationToken destroyedToken{};
        frame->add_Destroyed(
            Callback<ICoreWebView2FrameDestroyedEventHandler>(
                [this](ICoreWebView2Frame *sender, IUnknown *) -> HRESULT {
                    Hold hold(this);
                    if (destroyed) return S_OK;
                    frames.erase(std::remove_if(frames.begin(), frames.end(),
                                                [sender](auto &entry) { return entry.first.Get() == sender; }),
                                 frames.end());
                    return S_OK;
                }).Get(), &destroyedToken);
        frames.emplace_back(frame, destroyedToken);
        ComPtr<ICoreWebView2Frame2> frame2;
        if (SUCCEEDED(frame.As(&frame2))) {
            EventRegistrationToken token{};
            frame2->add_WebMessageReceived(
                Callback<ICoreWebView2FrameWebMessageReceivedEventHandler>(
                    [this](ICoreWebView2Frame *, ICoreWebView2WebMessageReceivedEventArgs *args) -> HRESULT {
                        Message(args, false);
                        return S_OK;
                    }).Get(), &token);
            Remember(frame2, token, &ICoreWebView2Frame2::remove_WebMessageReceived);
            frame2->add_DOMContentLoaded(
                Callback<ICoreWebView2FrameDOMContentLoadedEventHandler>(
                    [this](ICoreWebView2Frame *sender, ICoreWebView2DOMContentLoadedEventArgs *) -> HRESULT {
                        Hold hold(this);
                        if (destroyed) return S_OK;
                        auto source = EndSource(false);
                        ComPtr<ICoreWebView2Frame2> target;
                        if (!source.empty() && SUCCEEDED(sender->QueryInterface(IID_PPV_ARGS(&target))))
                            target->ExecuteScript(source.c_str(), nullptr);
                        return S_OK;
                    }).Get(), &token);
            Remember(frame2, token, &ICoreWebView2Frame2::remove_DOMContentLoaded);
        }
        ComPtr<ICoreWebView2Frame7> frame7;
        if (SUCCEEDED(frame.As(&frame7))) {
            EventRegistrationToken token{};
            frame7->add_FrameCreated(
                Callback<ICoreWebView2FrameChildFrameCreatedEventHandler>(
                    [this](ICoreWebView2Frame *, ICoreWebView2FrameCreatedEventArgs *args) -> HRESULT {
                        Hold hold(this);
                        ComPtr<ICoreWebView2Frame> child;
                        if (!destroyed && SUCCEEDED(args->get_Frame(&child)) && child) TrackFrame(child.Get(), true);
                        return S_OK;
                    }).Get(), &token);
            Remember(frame7, token, &ICoreWebView2Frame7::remove_FrameCreated);
        }
        if (nested && frame2) {
            EventRegistrationToken navigation{};
            frame2->add_NavigationStarting(
                Callback<ICoreWebView2FrameNavigationStartingEventHandler>(
                    [this](ICoreWebView2Frame *, ICoreWebView2NavigationStartingEventArgs *args) -> HRESULT {
                        return Starting(args, false);
                    }).Get(), &navigation);
            Remember(frame2, navigation, &ICoreWebView2Frame2::remove_NavigationStarting);
        }
    }

    HRESULT Starting(ICoreWebView2NavigationStartingEventArgs *args, bool mainFrame) {
        Hold hold(this);
        if (destroyed) return S_OK;
        LPWSTR uri = nullptr;
        args->get_Uri(&uri);
        std::string url = Narrow(uri);
        if (uri) CoTaskMemFree(uri);
        UINT64 id = 0;
        BOOL user = FALSE;
        args->get_NavigationId(&id);
        args->get_IsUserInitiated(&user);
        bool own = false;
        if (mainFrame) {
            auto pending = std::find(ownURLs.begin(), ownURLs.end(), Widen(url.c_str()));
            if (pending != ownURLs.end()) {
                ownURLs.erase(ownURLs.begin(), pending + 1);
                ownIDs.insert(id);
                own = true;
            } else {
                own = ownIDs.count(id) != 0;
            }
        }
        if (!cb.on_navigation_starting) return S_OK;
        if (!cb.on_navigation_starting(cb.context, url.c_str(), id, mainFrame ? 1 : 0, user ? 1 : 0, own ? 1 : 0))
            args->put_Cancel(TRUE);
        return S_OK;
    }

    void OnController(HRESULT res, ICoreWebView2Controller *c) {
        Hold hold(this);
        if (destroyed) { if (c) c->Close(); return; }
        if (FAILED(res) || !c) { Fail(FAILED(res) ? res : E_POINTER); return; }
        controller = c;
        HRESULT hr = controller->get_CoreWebView2(&view);
        if (FAILED(hr) || !view) { Fail(FAILED(hr) ? hr : E_POINTER); return; }

        ComPtr<ICoreWebView2Settings> settings;
        if (SUCCEEDED(view->get_Settings(&settings))) {
            settings->put_AreHostObjectsAllowed(FALSE);
            settings->put_IsStatusBarEnabled(FALSE);
            settings->put_IsZoomControlEnabled(FALSE);
            settings->put_AreDevToolsEnabled(std::getenv("PILCROW_INSPECTOR") ? TRUE : FALSE);
            ComPtr<ICoreWebView2Settings3> settings3;
            if (SUCCEEDED(settings.As(&settings3))) settings3->put_AreBrowserAcceleratorKeysEnabled(FALSE);
            ComPtr<ICoreWebView2Settings4> settings4;
            if (SUCCEEDED(settings.As(&settings4))) {
                settings4->put_IsGeneralAutofillEnabled(FALSE);
                settings4->put_IsPasswordAutosaveEnabled(FALSE);
            }
            ComPtr<ICoreWebView2Settings6> settings6;
            if (SUCCEEDED(settings.As(&settings6))) settings6->put_IsSwipeNavigationEnabled(FALSE);
        }

        EventRegistrationToken token{};
        view->add_NewWindowRequested(
            Callback<ICoreWebView2NewWindowRequestedEventHandler>(
                [](ICoreWebView2 *, ICoreWebView2NewWindowRequestedEventArgs *args) -> HRESULT {
                    return args->put_Handled(TRUE);
                }).Get(), &token);
        Remember(view, token, &ICoreWebView2::remove_NewWindowRequested);

        view->add_PermissionRequested(
            Callback<ICoreWebView2PermissionRequestedEventHandler>(
                [](ICoreWebView2 *, ICoreWebView2PermissionRequestedEventArgs *args) -> HRESULT {
                    return args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
                }).Get(), &token);
        Remember(view, token, &ICoreWebView2::remove_PermissionRequested);

        if (!environment.scheme.empty()) {
            std::wstring filter = environment.scheme + L":*";
            view->AddWebResourceRequestedFilter(filter.c_str(), COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);
        }
        view->AddWebResourceRequestedFilter(L"*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_DOCUMENT);
        view->add_WebResourceRequested(
            Callback<ICoreWebView2WebResourceRequestedEventHandler>(
                [this](ICoreWebView2 *, ICoreWebView2WebResourceRequestedEventArgs *args) -> HRESULT {
                    Hold hold(this);
                    if (destroyed || !cb.on_resource) return S_OK;
                    ComPtr<ICoreWebView2WebResourceRequest> request;
                    if (FAILED(args->get_Request(&request))) return S_OK;
                    LPWSTR uri = nullptr;
                    if (FAILED(request->get_Uri(&uri)) || !uri) return S_OK;
                    std::wstring wide = uri;
                    CoTaskMemFree(uri);
                    std::string url = Narrow(wide.c_str());
                    PilcrowWebViewResponder responder;
                    responder.env = environment.env.Get();
                    cb.on_resource(cb.context, url.c_str(), &responder);
                    if (!responder.response && !environment.scheme.empty() &&
                        _wcsnicmp(wide.c_str(), (environment.scheme + L":").c_str(), environment.scheme.size() + 1) == 0) {
                        environment.env->CreateWebResourceResponse(nullptr, 404, L"Not Found", L"", &responder.response);
                    }
                    if (responder.response) args->put_Response(responder.response.Get());
                    return S_OK;
                }).Get(), &token);
        Remember(view, token, &ICoreWebView2::remove_WebResourceRequested);

        view->add_WebMessageReceived(
            Callback<ICoreWebView2WebMessageReceivedEventHandler>(
                [this](ICoreWebView2 *, ICoreWebView2WebMessageReceivedEventArgs *args) -> HRESULT {
                    Message(args, true);
                    return S_OK;
                }).Get(), &token);
        Remember(view, token, &ICoreWebView2::remove_WebMessageReceived);

        view->add_NavigationStarting(
            Callback<ICoreWebView2NavigationStartingEventHandler>(
                [this](ICoreWebView2 *, ICoreWebView2NavigationStartingEventArgs *args) -> HRESULT {
                    return Starting(args, true);
                }).Get(), &token);
        Remember(view, token, &ICoreWebView2::remove_NavigationStarting);

        view->add_FrameNavigationStarting(
            Callback<ICoreWebView2NavigationStartingEventHandler>(
                [this](ICoreWebView2 *, ICoreWebView2NavigationStartingEventArgs *args) -> HRESULT {
                    return Starting(args, false);
                }).Get(), &token);
        Remember(view, token, &ICoreWebView2::remove_FrameNavigationStarting);

        view->add_NavigationCompleted(
            Callback<ICoreWebView2NavigationCompletedEventHandler>(
                [this](ICoreWebView2 *, ICoreWebView2NavigationCompletedEventArgs *args) -> HRESULT {
                    Hold hold(this);
                    if (destroyed || !cb.on_navigation_completed) return S_OK;
                    BOOL ok = FALSE;
                    UINT64 id = 0;
                    COREWEBVIEW2_WEB_ERROR_STATUS status = COREWEBVIEW2_WEB_ERROR_STATUS_UNKNOWN;
                    args->get_IsSuccess(&ok);
                    args->get_NavigationId(&id);
                    args->get_WebErrorStatus(&status);
                    ownIDs.erase(id);
                    completedID = id;
                    completedOK = ok;
                    completedStatus = ok ? 0 : static_cast<int32_t>(status);
                    completionPending = true;
                    CompleteNavigation();
                    return S_OK;
                }).Get(), &token);
        Remember(view, token, &ICoreWebView2::remove_NavigationCompleted);

        ComPtr<ICoreWebView2_2> view2;
        if (SUCCEEDED(view.As(&view2))) {
            view2->add_DOMContentLoaded(
                Callback<ICoreWebView2DOMContentLoadedEventHandler>(
                    [this](ICoreWebView2 *, ICoreWebView2DOMContentLoadedEventArgs *) -> HRESULT {
                        Hold hold(this);
                        if (!destroyed) EndTopScripts();
                        return S_OK;
                    }).Get(), &token);
            Remember(view2, token, &ICoreWebView2_2::remove_DOMContentLoaded);
        }

        view->add_HistoryChanged(
            Callback<ICoreWebView2HistoryChangedEventHandler>(
                [this](ICoreWebView2 *, IUnknown *) -> HRESULT {
                    Hold hold(this);
                    if (!destroyed && cb.on_history_changed) cb.on_history_changed(cb.context);
                    return S_OK;
                }).Get(), &token);
        Remember(view, token, &ICoreWebView2::remove_HistoryChanged);

        ComPtr<ICoreWebView2_4> view4;
        if (SUCCEEDED(view.As(&view4))) {
            view4->add_FrameCreated(
                Callback<ICoreWebView2FrameCreatedEventHandler>(
                    [this](ICoreWebView2 *, ICoreWebView2FrameCreatedEventArgs *args) -> HRESULT {
                        Hold hold(this);
                        ComPtr<ICoreWebView2Frame> frame;
                        if (!destroyed && SUCCEEDED(args->get_Frame(&frame)) && frame) TrackFrame(frame.Get(), false);
                        return S_OK;
                    }).Get(), &token);
            Remember(view4, token, &ICoreWebView2_4::remove_FrameCreated);
        }

        controller->add_AcceleratorKeyPressed(
            Callback<ICoreWebView2AcceleratorKeyPressedEventHandler>(
                [this](ICoreWebView2Controller *, ICoreWebView2AcceleratorKeyPressedEventArgs *args) -> HRESULT {
                    Hold hold(this);
                    if (destroyed || !cb.on_key) return S_OK;
                    COREWEBVIEW2_KEY_EVENT_KIND kind;
                    UINT key = 0;
                    COREWEBVIEW2_PHYSICAL_KEY_STATUS status{};
                    args->get_KeyEventKind(&kind);
                    args->get_VirtualKey(&key);
                    args->get_PhysicalKeyStatus(&status);
                    if (cb.on_key(cb.context, key, static_cast<int32_t>(kind), status.WasKeyDown ? 1 : 0))
                        args->put_Handled(TRUE);
                    return S_OK;
                }).Get(), &token);
        Remember(controller, token, &ICoreWebView2Controller::remove_AcceleratorKeyPressed);

        controller->add_GotFocus(
            Callback<ICoreWebView2FocusChangedEventHandler>(
                [this](ICoreWebView2Controller *, IUnknown *) -> HRESULT {
                    Hold hold(this);
                    if (!destroyed && cb.on_focus) cb.on_focus(cb.context);
                    return S_OK;
                }).Get(), &token);
        Remember(controller, token, &ICoreWebView2Controller::remove_GotFocus);

        if (std::getenv("PILCROW_DEBUG")) {
            ComPtr<ICoreWebView2DevToolsProtocolEventReceiver> receiver;
            if (SUCCEEDED(view->GetDevToolsProtocolEventReceiver(L"Runtime.consoleAPICalled", &receiver))) {
                receiver->add_DevToolsProtocolEventReceived(
                    Callback<ICoreWebView2DevToolsProtocolEventReceivedEventHandler>(
                        [this](ICoreWebView2 *, ICoreWebView2DevToolsProtocolEventReceivedEventArgs *args) -> HRESULT {
                            Hold hold(this);
                            LPWSTR json = nullptr;
                            if (!destroyed && cb.on_console && SUCCEEDED(args->get_ParameterObjectAsJson(&json)) && json)
                                cb.on_console(cb.context, Narrow(json).c_str());
                            if (json) CoTaskMemFree(json);
                            return S_OK;
                        }).Get(), &token);
                Remember(receiver, token, &ICoreWebView2DevToolsProtocolEventReceiver::remove_DevToolsProtocolEventReceived);
                view->CallDevToolsProtocolMethod(L"Runtime.enable", L"{}", nullptr);
            }
        }

        ComPtr<ICoreWebView2DevToolsProtocolEventReceiver> fetchReceiver;
        if (SUCCEEDED(view->GetDevToolsProtocolEventReceiver(L"Fetch.requestPaused", &fetchReceiver))) {
            fetchReceiver->add_DevToolsProtocolEventReceived(
                Callback<ICoreWebView2DevToolsProtocolEventReceivedEventHandler>(
                    [this](ICoreWebView2 *, ICoreWebView2DevToolsProtocolEventReceivedEventArgs *args) -> HRESULT {
                        Hold hold(this);
                        LPWSTR json = nullptr;
                        if (!destroyed && cb.on_protocol_event &&
                            SUCCEEDED(args->get_ParameterObjectAsJson(&json)) && json)
                            cb.on_protocol_event(cb.context, "Fetch.requestPaused", Narrow(json).c_str());
                        CoTaskMemFree(json);
                        return S_OK;
                    }).Get(), &token);
            Remember(fetchReceiver, token,
                     &ICoreWebView2DevToolsProtocolEventReceiver::remove_DevToolsProtocolEventReceived);
        }

        controller->put_IsVisible(TRUE);
        ApplyBounds();
        ready = true;
        auto ops = std::move(queue);
        queue.clear();
        for (auto &op : ops) { if (destroyed) return; op(); }
        if (!destroyed && cb.on_ready) cb.on_ready(cb.context, S_OK);
    }

    void ApplyBounds() {
        if (!controller) return;
        RECT r{};
        GetClientRect(parent, &r);
        controller->put_Bounds(r);
    }

    void Teardown() {
        destroyed = true;
        queue.clear();
        deferred.clear();
        for (auto &remove : removeHandlers) remove();
        removeHandlers.clear();
        for (auto &entry : frames) entry.first->remove_Destroyed(entry.second);
        frames.clear();
        if (controller) controller->Close();
        view.Reset();
        controller.Reset();
        cb = {};
    }
};

extern "C" {

void PilcrowWebView_Configure(const char *user_data_dir, const char *browser_arguments, const char *scheme) {
    if (environment.starting) return;
    environment.userDataDir = Widen(user_data_dir);
    environment.arguments = Widen(browser_arguments);
    environment.scheme = Widen(scheme);
}

PilcrowWebView *PilcrowWebView_Create(void *parent_hwnd, const PilcrowWebViewCallbacks *callbacks) {
    if (!parent_hwnd || !IsWindow(static_cast<HWND>(parent_hwnd))) return nullptr;
    auto *v = new PilcrowWebView();
    v->parent = static_cast<HWND>(parent_hwnd);
    if (callbacks) v->cb = *callbacks;
    v->Start();
    return v;
}

void PilcrowWebView_Destroy(PilcrowWebView *v) {
    if (!v || v->destroyed) return;
    v->Teardown();
    v->Release();
}

void PilcrowWebView_Resize(PilcrowWebView *v) {
    if (v) v->Submit([v] { v->ApplyBounds(); });
}

void PilcrowWebView_SetVisible(PilcrowWebView *v, int32_t visible) {
    if (v) v->Submit([v, visible] { v->controller->put_IsVisible(visible ? TRUE : FALSE); });
}

void PilcrowWebView_Focus(PilcrowWebView *v) {
    // A focus asked for before the view was ready runs later: by then another window may be in front, and
    // MoveFocus would bring this one back over it. The window gives its view the focus when it is activated.
    // A view that is ready takes the focus at once, as during WM_ACTIVATE the window may not be the
    // foreground one yet.
    if (!v) return;
    const bool deferred = !v->ready;
    v->Submit([v, deferred] {
        if (!deferred || GetForegroundWindow() == GetAncestor(v->parent, GA_ROOT))
            v->controller->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
    });
}

void PilcrowWebView_SetBackground(PilcrowWebView *v, uint32_t argb) {
    if (!v) return;
    v->Submit([v, argb] {
        ComPtr<ICoreWebView2Controller2> controller2;
        if (FAILED(v->controller.As(&controller2))) return;
        COREWEBVIEW2_COLOR color{static_cast<BYTE>(argb >> 24), static_cast<BYTE>(argb >> 16),
                                 static_cast<BYTE>(argb >> 8), static_cast<BYTE>(argb)};
        controller2->put_DefaultBackgroundColor(color);
    });
}

void PilcrowWebView_SetPageScripts(PilcrowWebView *v, int32_t allows) {
    if (!v) return;
    v->Submit([v, allows] {
        if (!v->cb.on_protocol_event) return;
        v->pendingSetup++;
        v->AddRef();
        HRESULT hr = v->view->CallDevToolsProtocolMethod(
            allows ? L"Fetch.disable" : L"Fetch.enable",
            allows ? L"{}" : L"{\"patterns\":[{\"urlPattern\":\"*\",\"resourceType\":\"Document\",\"requestStage\":\"Response\"}]}",
            Callback<ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
                [v](HRESULT result, LPCWSTR) -> HRESULT {
                    v->pendingSetup--;
                    if (!v->destroyed) {
                        if (FAILED(result) && v->cb.on_navigation_completed)
                            v->cb.on_navigation_completed(v->cb.context, 0, 0, result);
                        v->FlushDeferred();
                    }
                    v->Release();
                    return S_OK;
                }).Get());
        if (FAILED(hr)) {
            v->pendingSetup--;
            if (v->cb.on_navigation_completed) v->cb.on_navigation_completed(v->cb.context, 0, 0, hr);
            v->FlushDeferred();
            v->Release();
        }
    });
}

uint32_t PilcrowWebView_AddInitScript(PilcrowWebView *v, const char *script) {
    if (!v) return 0;
    uint32_t handle = ++v->nextScript;
    std::wstring w = Widen(script);
    v->Submit([v, w, handle] {
        v->pendingSetup++;
        v->AddRef();
        HRESULT hr = v->view->AddScriptToExecuteOnDocumentCreated(
            w.c_str(),
            Callback<ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler>(
                [v, handle](HRESULT result, LPCWSTR id) -> HRESULT {
                    v->pendingSetup--;
                    if (!v->destroyed && SUCCEEDED(result) && id) {
                        auto early = std::find(v->removedEarly.begin(), v->removedEarly.end(), handle);
                        if (early != v->removedEarly.end()) {
                            v->removedEarly.erase(early);
                            v->view->RemoveScriptToExecuteOnDocumentCreated(id);
                        } else {
                            v->scriptIDs[handle] = id;
                        }
                    }
                    if (!v->destroyed) v->FlushDeferred();
                    v->Release();
                    return S_OK;
                }).Get());
        if (FAILED(hr)) {
            v->pendingSetup--;
            if (v->cb.on_navigation_completed) v->cb.on_navigation_completed(v->cb.context, 0, 0, hr);
            v->FlushDeferred();
            v->Release();
        }
    });
    return handle;
}

void PilcrowWebView_RemoveInitScript(PilcrowWebView *v, uint32_t handle) {
    if (!v || handle == 0) return;
    v->Submit([v, handle] {
        auto found = v->scriptIDs.find(handle);
        if (found == v->scriptIDs.end()) { v->removedEarly.push_back(handle); return; }
        v->view->RemoveScriptToExecuteOnDocumentCreated(found->second.c_str());
        v->scriptIDs.erase(found);
    });
}

void PilcrowWebView_AddUserScript(PilcrowWebView *v, const char *script, int32_t all_frames, int32_t at_end) {
    if (!v || !script) return;
    if (at_end) {
        v->endScripts.emplace_back(Widen(script), all_frames != 0);
        return;
    }
    // A block or function wrapper would hide lexical bindings from later scripts. Abort skipped
    // frames before evaluating the source, suppressing only this particular sentinel exception.
    const std::string guard = all_frames ? "" :
        "if (window !== window.top) {\n"
        "  const skip = Object.freeze({});\n"
        "  addEventListener('error', function skipped(event) {\n"
        "    if (event.error === skip) { event.preventDefault(); removeEventListener('error', skipped); }\n"
        "  });\n"
        "  throw skip;\n"
        "}\n";
    std::string source = guard + script;
    PilcrowWebView_AddInitScript(v, source.c_str());
}

void PilcrowWebView_Navigate(PilcrowWebView *v, const char *url) {
    if (!v) return;
    std::wstring w = Widen(url);
    v->SubmitNavigation([v, w] {
        v->ownURLs.push_back(w);
        HRESULT hr = v->view->Navigate(w.c_str());
        if (FAILED(hr)) {
            v->ownURLs.pop_back();
            if (v->cb.on_navigation_completed) v->cb.on_navigation_completed(v->cb.context, 0, 0, hr);
        }
    });
}

void PilcrowWebView_Reload(PilcrowWebView *v) {
    if (!v) return;
    v->SubmitNavigation([v] {
        LPWSTR source = nullptr;
        v->view->get_Source(&source);
        v->ownURLs.push_back(source ? source : L"about:blank");
        CoTaskMemFree(source);
        // Page.reload with ignoreCache: WebKit's reload_bypass_cache.
        HRESULT hr = v->view->CallDevToolsProtocolMethod(L"Page.reload", L"{\"ignoreCache\":true}", nullptr);
        if (FAILED(hr)) {
            v->ownURLs.pop_back();
            if (v->cb.on_navigation_completed) v->cb.on_navigation_completed(v->cb.context, 0, 0, hr);
        }
    });
}

void PilcrowWebView_GoHistory(PilcrowWebView *v, int32_t back) {
    if (!v) return;
    v->SubmitNavigation([v, back] {
        if (back) v->view->GoBack(); else v->view->GoForward();
    });
}

void PilcrowWebView_ExecuteScript(PilcrowWebView *v, const char *script, int32_t all_frames) {
    if (!v) return;
    std::wstring w = Widen(script);
    v->Submit([v, w, all_frames] {
        v->view->ExecuteScript(w.c_str(), nullptr);
        if (!all_frames) return;
        for (auto &entry : v->frames) {
            ComPtr<ICoreWebView2Frame2> frame2;
            if (SUCCEEDED(entry.first.As(&frame2))) frame2->ExecuteScript(w.c_str(), nullptr);
        }
    });
}

void PilcrowWebView_Call(PilcrowWebView *v, const char *method, const char *params_json,
                         PilcrowWebViewCompletion completion, void *context) {
    if (!v) {
        if (completion) completion(context, E_INVALIDARG, nullptr);
        return;
    }
    std::wstring m = Widen(method), p = Widen(params_json ? params_json : "{}");
    v->Submit([v, m, p, completion, context] {
        v->AddRef();
        HRESULT hr = v->view->CallDevToolsProtocolMethod(
            m.c_str(), p.c_str(),
            Callback<ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
                [v, completion, context](HRESULT result, LPCWSTR json) -> HRESULT {
                    if (!v->destroyed && completion) completion(context, result, json ? Narrow(json).c_str() : nullptr);
                    v->Release();
                    return S_OK;
                }).Get());
        if (FAILED(hr)) {
            if (completion) completion(context, hr, nullptr);
            v->Release();
        }
    });
}

void PilcrowWebView_RespondData(PilcrowWebViewResponder *r, int32_t status, const char *reason,
                                const char *headers, const void *data, uint64_t length) {
    if (!r || !r->env || length > (std::numeric_limits<UINT>::max)() || (length && !data)) return;
    ComPtr<IStream> stream;
    stream.Attach(SHCreateMemStream(static_cast<const BYTE *>(data), static_cast<UINT>(length)));
    if (!stream) return;
    r->response.Reset();
    r->env->CreateWebResourceResponse(stream.Get(), status, Widen(reason).c_str(), Widen(headers).c_str(), &r->response);
}

int32_t PilcrowWebView_RespondFile(PilcrowWebViewResponder *r, int32_t status, const char *reason,
                                   const char *headers, const char *path) {
    if (!r || !r->env) return E_INVALIDARG;
    ComPtr<IStream> stream;
    HRESULT hr = SHCreateStreamOnFileEx(Widen(path).c_str(), STGM_READ | STGM_SHARE_DENY_NONE, FILE_ATTRIBUTE_NORMAL,
                                        FALSE, nullptr, &stream);
    if (FAILED(hr)) return hr;
    r->response.Reset();
    return r->env->CreateWebResourceResponse(stream.Get(), status, Widen(reason).c_str(), Widen(headers).c_str(),
                                             &r->response);
}

} // extern "C"
