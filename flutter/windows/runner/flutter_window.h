#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
// The window property that marks the running Cascade's window, and the
// WM_COPYDATA tag a second launch hands its fallwater-cascade:// link over with
// (main.cpp, lib/platform/url_actions.dart).
constexpr const wchar_t kUrlActionsProp[] = L"CascadeUrlActions";
constexpr ULONG_PTR kUrlActionsCopyData = 0x43534355;  // "UCSC"

class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // cascade/url: links a second launch passed over.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> url_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
