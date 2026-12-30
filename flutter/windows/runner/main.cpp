#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <cctype>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Whether |arg| is a fallwater-cascade: link (lib/core/url_actions.dart).
bool IsUrlAction(const std::string& arg) {
  const std::string scheme = "fallwater-cascade:";
  if (arg.size() <= scheme.size() || arg.size() > 2048) return false;
  return std::equal(scheme.begin(), scheme.end(), arg.begin(), [](char a, char b) {
    return a == std::tolower(static_cast<unsigned char>(b));
  });
}

BOOL CALLBACK FindCascade(HWND hwnd, LPARAM found) {
  if (::GetPropW(hwnd, kUrlActionsProp) == nullptr) return TRUE;
  *reinterpret_cast<HWND*>(found) = hwnd;
  return FALSE;
}

// Windows starts a new cascade.exe for a link. When Cascade is already running,
// the link goes to it and this launch ends; true when that happened. Without a
// link nothing changes: a second Cascade starts as it always has.
bool HandOverUrlActions(const std::vector<std::string>& args) {
  std::vector<std::string> urls;
  for (const auto& a : args) {
    if (IsUrlAction(a)) urls.push_back(a);
  }
  if (urls.empty()) return false;
  HWND running = nullptr;
  ::EnumWindows(FindCascade, reinterpret_cast<LPARAM>(&running));
  if (running == nullptr) return false;
  // This launch came from a click, so it may bring the window forward; let
  // the running one do it for fallwater-cascade://show.
  DWORD pid = 0;
  ::GetWindowThreadProcessId(running, &pid);
  if (pid != 0) ::AllowSetForegroundWindow(pid);
  bool sent = false;
  for (const auto& url : urls) {
    COPYDATASTRUCT data{kUrlActionsCopyData, static_cast<DWORD>(url.size()),
                        const_cast<char*>(url.data())};
    DWORD_PTR result = 0;
    if (::SendMessageTimeoutW(running, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data),
                              SMTO_ABORTIFHUNG | SMTO_BLOCK, 3000, &result) != 0 &&
        result == TRUE) {
      sent = true;
    }
  }
  return sent;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  if (HandOverUrlActions(command_line_arguments)) {
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 780);
  if (!window.Create(L"Cascade", origin, size)) {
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
