#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>

#include <cstdint>

#include "resource.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

/// Where the window was left. In the registry and not in the app's settings:
/// Dart writes those, and they are not read yet when the window is made.
constexpr const wchar_t kPlacementRegKey[] =
    L"Software\\Hesperia Labs\\Vaelik";
constexpr const wchar_t kPlacementRegValue[] = L"WindowPlacement";

// What that value holds, in screen pixels.
struct StoredPlacement {
  int32_t left;
  int32_t top;
  int32_t width;
  int32_t height;
  int32_t maximized;
};

// False with nothing stored, or nothing that can be used.
bool LoadPlacement(window_fit::Frame* frame, bool* maximized) {
  StoredPlacement stored = {};
  DWORD size = sizeof(stored);
  if (RegGetValue(HKEY_CURRENT_USER, kPlacementRegKey, kPlacementRegValue,
                  RRF_RT_REG_BINARY, nullptr, &stored,
                  &size) != ERROR_SUCCESS ||
      size != sizeof(stored)) {
    return false;
  }
  const window_fit::Frame kept = {stored.left, stored.top, stored.width,
                                  stored.height};
  if (!window_fit::Plausible(kept)) {
    return false;
  }
  *frame = kept;
  *maximized = stored.maximized == 1;
  return true;
}

// The part of |monitor| that the taskbar leaves free.
bool GetWorkArea(HMONITOR monitor, window_fit::Frame* area) {
  MONITORINFO info = {};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfo(monitor, &info)) {
    return false;
  }
  const RECT& work = info.rcWork;
  *area = {work.left, work.top, work.right - work.left,
           work.bottom - work.top};
  return area->width > 0 && area->height > 0;
}

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Scale helper to convert logical scaler values to physical using passed in
// scale factor
int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

// The smallest that a window of |style| may be on |monitor|, with its frame.
SIZE MinimumSize(HMONITOR monitor, DWORD style, DWORD ex_style) {
  const double scale_factor = FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
  RECT frame = {0, 0, Scale(window_fit::kMinWidth, scale_factor),
                Scale(window_fit::kMinHeight, scale_factor)};
  AdjustWindowRectEx(&frame, style, FALSE, ex_style);
  return {frame.right - frame.left, frame.bottom - frame.top};
}

// Puts |frame| inside |monitor|, as big as it has to be there. False if it
// cannot tell, and then |frame| is as it was.
bool FitInMonitor(HMONITOR monitor, window_fit::Frame* frame) {
  window_fit::Frame area = {};
  if (!GetWorkArea(monitor, &area)) {
    return false;
  }
  const SIZE least = MinimumSize(monitor, WS_OVERLAPPEDWINDOW, 0);
  *frame = window_fit::Fit(*frame, area, least.cx, least.cy);
  return true;
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Size& size,
                         bool remember) {
  Destroy();
  remember_ = remember;
  shown_ = false;
  maximized_ = false;

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  // Made where it goes: moved there later from a monitor with another scale,
  // WM_DPICHANGED would resize it, a bit more on every start.
  bool placed = false;
  if (remember && LoadPlacement(&frame_, &maximized_)) {
    // The nearest monitor, if the one it was on is gone.
    const RECT rect = {frame_.left, frame_.top, frame_.left + frame_.width,
                       frame_.top + frame_.height};
    placed = FitInMonitor(MonitorFromRect(&rect, MONITOR_DEFAULTTONEAREST),
                          &frame_);
  }
  if (!placed) {
    HMONITOR monitor = MonitorFromPoint({0, 0}, MONITOR_DEFAULTTOPRIMARY);
    double scale_factor = FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
    const int width = Scale(size.width, scale_factor);
    const int height = Scale(size.height, scale_factor);
    window_fit::Frame area = {};
    frame_ = GetWorkArea(monitor, &area)
                 ? window_fit::Center(width, height, area)
                 : window_fit::Frame{0, 0, width, height};
  }

  HWND window = CreateWindow(window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
                             frame_.left, frame_.top, frame_.width,
                             frame_.height, nullptr, nullptr,
                             GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);

  return OnCreate();
}

bool Win32Window::Show() {
  const bool maximize = maximized_;
  BOOL was_visible =
      ShowWindow(window_handle_, maximize ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL);
  // The first call may follow what the shortcut says instead of this one.
  if (maximize && !IsZoomed(window_handle_) && !IsIconic(window_handle_)) {
    ShowWindow(window_handle_, SW_SHOWMAXIMIZED);
  }
  maximized_ = IsZoomed(window_handle_);
  shown_ = true;
  return was_visible;
}

void Win32Window::SavePlacement() {
  if (!remember_ || !shown_ || IsIconic(window_handle_)) {
    return;
  }
  if (maximized_) {
    // The size to go back to is the one from before, but on the monitor it
    // is on now: the keyboard takes it to another without resizing it.
    FitInMonitor(MonitorFromWindow(window_handle_, MONITOR_DEFAULTTONEAREST),
                 &frame_);
  } else {
    RECT rect;
    if (!GetWindowRect(window_handle_, &rect)) {
      return;
    }
    frame_ = {rect.left, rect.top, rect.right - rect.left,
              rect.bottom - rect.top};
  }
  const StoredPlacement stored = {frame_.left, frame_.top, frame_.width,
                                  frame_.height, maximized_ ? 1 : 0};
  // If it cannot be written, the next start opens as the last that was.
  HKEY key;
  if (RegCreateKeyEx(HKEY_CURRENT_USER, kPlacementRegKey, 0, nullptr, 0,
                     KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return;
  }
  RegSetValueEx(key, kPlacementRegValue, 0, REG_BINARY,
                reinterpret_cast<const BYTE*>(&stored), sizeof(stored));
  RegCloseKey(key);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      return 0;
    }
    case WM_GETMINMAXINFO: {
      auto info = reinterpret_cast<MINMAXINFO*>(lparam);
      const SIZE least =
          MinimumSize(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                      GetWindowLong(hwnd, GWL_STYLE),
                      GetWindowLong(hwnd, GWL_EXSTYLE));
      info->ptMinTrackSize.x = least.cx;
      info->ptMinTrackSize.y = least.cy;
      return 0;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      // Only on the change: resizing by hand sends one of these per step.
      if (shown_ && (wparam == SIZE_MAXIMIZED || wparam == SIZE_RESTORED) &&
          maximized_ != (wparam == SIZE_MAXIMIZED)) {
        maximized_ = wparam == SIZE_MAXIMIZED;
        SavePlacement();
      }
      return 0;
    }

    // Moved or resized by hand. Kept now and not on the way out: the process
    // does not always end through its window.
    case WM_EXITSIZEMOVE:
      SavePlacement();
      return 0;

    // Maximized, to another monitor with the keyboard: nothing else tells.
    case WM_MOVE:
      if (shown_ && maximized_ && IsZoomed(hwnd)) {
        SavePlacement();
      }
      break;

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}
