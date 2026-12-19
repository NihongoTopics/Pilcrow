// The Win32 dialogs Pilcrow shows: TaskDialogIndirect for alerts (its structures are packed, so they
// are filled here rather than from Swift) and the shell's IFileOpenDialog and IFileSaveDialog.
#include "PilcrowWebView.h"

#include <windows.h>
#include <commctrl.h>
#include <shobjidl.h>
#include <wrl.h>

#include <string>
#include <vector>

using Microsoft::WRL::ComPtr;

namespace {

std::wstring Wide(const char *s) {
    if (!s) return {};
    int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, nullptr, 0);
    if (n <= 1) return {};
    std::wstring w(static_cast<size_t>(n - 1), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s, -1, w.data(), n);
    return w;
}

std::string Utf8(const wchar_t *w) {
    if (!w) return {};
    int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
    if (n <= 1) return {};
    std::string s(static_cast<size_t>(n - 1), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w, -1, s.data(), n, nullptr, nullptr);
    return s;
}

HRESULT Path(IShellItem *item, PilcrowFileCallback callback, void *context) {
    LPWSTR path = nullptr;
    HRESULT hr = item->GetDisplayName(SIGDN_FILESYSPATH, &path);
    if (FAILED(hr)) return hr;
    callback(context, Utf8(path).c_str());
    CoTaskMemFree(path);
    return S_OK;
}

constexpr int firstButton = 100;

} // namespace

extern "C" {

int32_t PilcrowTaskDialog(void *owner, const char *window_title, const char *instruction, const char *content,
                          const char *const *buttons, int32_t count, int32_t default_index, int32_t cancel,
                          int32_t *chosen) {
    std::wstring title = Wide(window_title), main = Wide(instruction), body = Wide(content);
    std::vector<std::wstring> labels;
    for (int32_t i = 0; i < count; i++) labels.push_back(Wide(buttons[i]));
    std::vector<TASKDIALOG_BUTTON> items;
    for (int32_t i = 0; i < count; i++) items.push_back({firstButton + i, labels[static_cast<size_t>(i)].c_str()});

    TASKDIALOGCONFIG config{};
    config.cbSize = sizeof(config);
    config.hwndParent = static_cast<HWND>(owner);
    config.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION | TDF_POSITION_RELATIVE_TO_WINDOW;
    config.dwCommonButtons = cancel ? TDCBF_CANCEL_BUTTON : 0;
    config.pszWindowTitle = title.c_str();
    config.pszMainInstruction = main.c_str();
    config.pszContent = body.empty() ? nullptr : body.c_str();
    config.cButtons = static_cast<UINT>(items.size());
    config.pButtons = items.empty() ? nullptr : items.data();
    config.nDefaultButton = default_index >= 0 && default_index < count
        ? firstButton + default_index : (cancel ? IDCANCEL : 0);

    int button = 0;
    HRESULT hr = TaskDialogIndirect(&config, &button, nullptr, nullptr);
    if (chosen) *chosen = button >= firstButton && button < firstButton + count ? button - firstButton : -1;
    return hr;
}

int32_t PilcrowFileOpen(void *owner, const char *title, const char *accept, const char *filter_name,
                        const char *patterns, int32_t multiple, PilcrowFileCallback each, void *context) {
    ComPtr<IFileOpenDialog> dialog;
    HRESULT hr = CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
    if (FAILED(hr)) return hr;
    FILEOPENDIALOGOPTIONS options = 0;
    dialog->GetOptions(&options);
    options |= FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST | FOS_PATHMUSTEXIST;
    if (multiple) options |= FOS_ALLOWMULTISELECT;
    dialog->SetOptions(options);
    std::wstring caption = Wide(title), ok = Wide(accept), name = Wide(filter_name), spec = Wide(patterns);
    if (!caption.empty()) dialog->SetTitle(caption.c_str());
    if (!ok.empty()) dialog->SetOkButtonLabel(ok.c_str());
    if (!spec.empty()) {
        COMDLG_FILTERSPEC filter{name.c_str(), spec.c_str()};
        dialog->SetFileTypes(1, &filter);
        dialog->SetFileTypeIndex(1);
    }
    hr = dialog->Show(static_cast<HWND>(owner));
    if (FAILED(hr)) return hr;
    ComPtr<IShellItemArray> results;
    hr = dialog->GetResults(&results);
    if (FAILED(hr)) return hr;
    DWORD count = 0;
    results->GetCount(&count);
    for (DWORD i = 0; i < count; i++) {
        ComPtr<IShellItem> item;
        if (SUCCEEDED(results->GetItemAt(i, &item))) Path(item.Get(), each, context);
    }
    return S_OK;
}

int32_t PilcrowFileSave(void *owner, const char *title, const char *name, PilcrowFileCallback done, void *context) {
    ComPtr<IFileSaveDialog> dialog;
    HRESULT hr = CoCreateInstance(CLSID_FileSaveDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
    if (FAILED(hr)) return hr;
    FILEOPENDIALOGOPTIONS options = 0;
    dialog->GetOptions(&options);
    dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_OVERWRITEPROMPT | FOS_PATHMUSTEXIST);
    std::wstring caption = Wide(title), file = Wide(name);
    if (!caption.empty()) dialog->SetTitle(caption.c_str());
    if (!file.empty()) dialog->SetFileName(file.c_str());
    hr = dialog->Show(static_cast<HWND>(owner));
    if (FAILED(hr)) return hr;
    ComPtr<IShellItem> item;
    hr = dialog->GetResult(&item);
    if (FAILED(hr)) return hr;
    return Path(item.Get(), done, context);
}

} // extern "C"
