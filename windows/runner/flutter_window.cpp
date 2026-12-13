#include "flutter_window.h"

#include <optional>
#include <cassert>
#include <cstdint>
#include <cstdlib>
#include <cstdio>
#include <shellapi.h>
#include <flutter/standard_method_codec.h>

#include "window_placement_math.h"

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
    if (call.method_name() == "centerOnWorkArea") {
      POINT cursor{};
      GetCursorPos(&cursor);
      HMONITOR monitor = MonitorFromPoint(cursor, MONITOR_DEFAULTTOPRIMARY);
      MONITORINFO monitor_info{};
      monitor_info.cbSize = sizeof(monitor_info);
      RECT current{};
      if (!GetMonitorInfoW(monitor, &monitor_info) ||
          !GetWindowRect(GetHandle(), &current)) {
        result->Error("window_placement", "Cannot query monitor work area/window bounds");
        return;
      }
      const WindowPlacementRect work_area{
          monitor_info.rcWork.left, monitor_info.rcWork.top,
          monitor_info.rcWork.right, monitor_info.rcWork.bottom};
      const WindowPlacementRect window_bounds{
          current.left, current.top, current.right, current.bottom};
      const auto centered = CenterRectInWorkArea(work_area, window_bounds);
      if (!SetWindowPos(GetHandle(), nullptr, centered.left, centered.top, 0, 0,
                        SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE)) {
        result->Error("window_placement", "SetWindowPos failed");
        return;
      }

      // A cross-DPI move synchronously delivers WM_DPICHANGED, whose suggested
      // rect may replace the position above. Recenter the resulting physical
      // bounds once more on the originally selected work area.
      RECT after_dpi_change{};
      if (!GetWindowRect(GetHandle(), &after_dpi_change)) {
        result->Error("window_placement", "Cannot query bounds after DPI change");
        return;
      }
      const auto final_position = CenterRectInWorkArea(
          work_area, {after_dpi_change.left, after_dpi_change.top,
                      after_dpi_change.right, after_dpi_change.bottom});
      if (!SetWindowPos(GetHandle(), nullptr, final_position.left,
                        final_position.top, 0, 0,
                        SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE)) {
        result->Error("window_placement", "Final DPI-aware centering failed");
        return;
      }

      RECT actual{};
      GetWindowRect(GetHandle(), &actual);
      const long horizontal_error =
          (actual.left + actual.right) -
          (monitor_info.rcWork.left + monitor_info.rcWork.right);
      const long vertical_error =
          (actual.top + actual.bottom) -
          (monitor_info.rcWork.top + monitor_info.rcWork.bottom);
      assert(std::abs(horizontal_error) <= 1 && std::abs(vertical_error) <= 1);
      wchar_t placement_log[256];
      swprintf_s(placement_log,
                 L"[Tomatolog.Center] work=(%ld,%ld)-(%ld,%ld) "
                 L"window=(%ld,%ld)-(%ld,%ld) center_delta_half_px=(%ld,%ld)\n",
                 monitor_info.rcWork.left, monitor_info.rcWork.top,
                 monitor_info.rcWork.right, monitor_info.rcWork.bottom,
                 actual.left, actual.top, actual.right, actual.bottom,
                 horizontal_error, vertical_error);
      OutputDebugStringW(placement_log);
      const auto coordinate = [](long value) {
        return static_cast<int32_t>(value);
      };
      result->Success(flutter::EncodableValue(
          flutter::EncodableMap{{flutter::EncodableValue("workArea"),
                                 flutter::EncodableList{
                                     coordinate(monitor_info.rcWork.left),
                                     coordinate(monitor_info.rcWork.top),
                                     coordinate(monitor_info.rcWork.right),
                                     coordinate(monitor_info.rcWork.bottom)}},
                                {flutter::EncodableValue("windowBounds"),
                                 flutter::EncodableList{
                                     coordinate(actual.left),
                                     coordinate(actual.top),
                                     coordinate(actual.right),
                                     coordinate(actual.bottom)}},
                                {flutter::EncodableValue("centerDeltaHalfPx"),
                                 flutter::EncodableList{
                                     coordinate(horizontal_error),
                                     coordinate(vertical_error)}}}));
      return;
    }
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
