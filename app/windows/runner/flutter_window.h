#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <memory>

#include "win32_window.h"

// The property that marks the window of the single instance, for a second one
// to find it (main.cpp). The class and the title are no use: the class is that
// of any Flutter app, and with VAELIK_DATA the title is the same.
constexpr const wchar_t kSingleInstanceMark[] =
    L"com.hesperialabs.vaelik.main";

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|,
  // marked as the one a second instance brings to the front if |single|.
  FlutterWindow(const flutter::DartProject& project, bool single);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> security_channel_;
  bool privacy_pending_ = false;
  bool security_ready_ = false;
  void RedactForSystemLock();
  bool single_;
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
