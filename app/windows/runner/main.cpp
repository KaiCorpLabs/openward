#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Another data folder, asked for on purpose: neither the single instance nor
// the place of its window are for it. main.dart reads it too.
bool HasOwnData() {
  return ::GetEnvironmentVariableW(L"VAELIK_DATA", nullptr, 0) != 0;
}

// Not in Debug: a test would bring the person's app to the front and be left
// without a window.
bool WantsSingleInstance() {
#ifdef NDEBUG
  return !HasOwnData();
#else
  return false;
#endif
}

BOOL CALLBACK FindMarked(HWND window, LPARAM found) {
  if (!::GetPropW(window, kSingleInstanceMark)) {
    return TRUE;
  }
  *reinterpret_cast<HWND*>(found) = window;
  return FALSE;
}

enum class Instance { kFirst, kSecond, kUnknown };

// Whether this is the only Vaelik of the session. If there is another, brings
// its window to the front. When it cannot tell, the app starts as always: the
// vault's own lock is what protects the data, and its message says so.
Instance FindInstance() {
  // Never released by hand: Windows does it when the process ends, and until
  // then the vault may still be open.
  HANDLE mutex =
      ::CreateMutexW(nullptr, TRUE, L"Local\\com.hesperialabs.vaelik");
  const DWORD error = ::GetLastError();
  if (!mutex) {
    // The other one runs as administrator, for instance.
    return Instance::kUnknown;
  }
  if (error != ERROR_ALREADY_EXISTS) {
    return Instance::kFirst;
  }
  const ULONGLONG deadline = ::GetTickCount64() + 5000;
  do {
    HWND window = nullptr;
    ::EnumWindows(FindMarked, reinterpret_cast<LPARAM>(&window));
    if (window) {
      // Async: does not wait for a window that is busy.
      if (::IsIconic(window)) ::ShowWindowAsync(window, SW_RESTORE);
      // Its open dialog, if it has one.
      ::SetForegroundWindow(::GetLastActivePopup(window));
      ::CloseHandle(mutex);
      return Instance::kSecond;
    }
    // It was closing, or died: now this is the first.
    const DWORD waited = ::WaitForSingleObject(mutex, 100);
    if (waited == WAIT_OBJECT_0 || waited == WAIT_ABANDONED) {
      return Instance::kFirst;
    }
    if (waited == WAIT_FAILED) break;
  } while (::GetTickCount64() < deadline);
  ::CloseHandle(mutex);
  return Instance::kUnknown;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Before the engine, which takes its time.
  const Instance instance_kind =
      WantsSingleInstance() ? FindInstance() : Instance::kUnknown;
  if (instance_kind == Instance::kSecond) {
    return EXIT_SUCCESS;
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, instance_kind == Instance::kFirst);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Vaelik", size, !HasOwnData())) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
