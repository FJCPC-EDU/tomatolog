#include "flutter_window.h"

#include <optional>
#include <shellapi.h>
#include <flutter/standard_method_codec.h>

static std::wstring ToWide(const std::string& value) {
  int size = MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), nullptr, 0);
  std::wstring result(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), result.data(), size);
  return result;
}

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  NOTIFYICONDATAW tray = {};
  tray.cbSize = sizeof(tray);
  tray.hWnd = GetHandle();
  tray.uID = 1;
  tray.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE;
  tray.uCallbackMessage = WM_APP + 1;
  tray.hIcon = LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(101));
  wcscpy_s(tray.szTip, L"Tomatolog");
  Shell_NotifyIconW(NIM_ADD, &tray);
  desktop_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "tomatolog/desktop",
      &flutter::StandardMethodCodec::GetInstance());
  desktop_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "setKeepScreenOn") {
      const auto* enabled = std::get_if<bool>(call.arguments());
      SetThreadExecutionState(ES_CONTINUOUS | ((enabled && *enabled) ? ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED : 0));
      result->Success();
      return;
    }
    if (call.method_name() != "notify") { result->NotImplemented(); return; }
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!args) { result->Error("arguments", "Expected notification map"); return; }
    auto text = [args](const char* key) {
      auto it = args->find(flutter::EncodableValue(key));
      if (it == args->end()) return std::wstring();
      auto value = std::get_if<std::string>(&it->second);
      return value ? ToWide(*value) : std::wstring();
    };
    NOTIFYICONDATAW info = {};
    info.cbSize = sizeof(info);
    info.hWnd = GetHandle();
    info.uID = 1;
    info.uFlags = NIF_INFO;
    info.dwInfoFlags = NIIF_INFO;
    wcsncpy_s(info.szInfoTitle, text("title").c_str(), _TRUNCATE);
    wcsncpy_s(info.szInfo, text("body").c_str(), _TRUNCATE);
    BOOL sent = Shell_NotifyIconW(NIM_MODIFY, &info);
    MessageBeep(MB_ICONINFORMATION);
    result->Success(flutter::EncodableValue(sent != FALSE));
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  NOTIFYICONDATAW tray = {};
  tray.cbSize = sizeof(tray);
  tray.hWnd = GetHandle();
  tray.uID = 1;
  Shell_NotifyIconW(NIM_DELETE, &tray);
  desktop_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_APP + 1:
      if (lparam == WM_LBUTTONUP || lparam == NIN_BALLOONUSERCLICK) {
        ShowWindow(hwnd, SW_RESTORE);
        SetForegroundWindow(hwnd);
      }
      return 0;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
