#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shlobj.h>
#include <windows.h>

#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

bool FocusExistingInstance() {
  for (int attempt = 0; attempt < 30; ++attempt) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW",
                                  L"ai_studio_multiple_creator");
    if (existing != nullptr) {
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      } else if (::IsWindowVisible(existing)) {
        ::ShowWindow(existing, SW_SHOW);
      }
      if (::IsWindowVisible(existing)) {
        ::SetForegroundWindow(existing);
      }
      return true;
    }
    if (attempt < 29) {
      ::Sleep(100);
    }
  }
  return false;
}

bool EnsureDirectoryPath(const std::wstring& path) {
  const DWORD attrs = ::GetFileAttributesW(path.c_str());
  if (attrs != INVALID_FILE_ATTRIBUTES) {
    return (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0;
  }
  if (::CreateDirectoryW(path.c_str(), nullptr)) {
    return true;
  }
  return ::GetLastError() == ERROR_ALREADY_EXISTS;
}

// Acquire an exclusive lock file under %APPDATA% (matching path_provider's
// application support directory and shared across Terminal Services sessions).
// Returns INVALID_HANDLE_VALUE on failure; *already_running is true when
// another instance holds the lock.
HANDLE AcquireInstanceLock(bool* already_running) {
  *already_running = false;
  PWSTR app_data_raw = nullptr;
  const HRESULT hr = ::SHGetKnownFolderPath(
      FOLDERID_RoamingAppData, KF_FLAG_CREATE, nullptr, &app_data_raw);
  if (SUCCEEDED(hr) && app_data_raw != nullptr) {
    std::wstring dir = app_data_raw;
    ::CoTaskMemFree(app_data_raw);
    dir += L"\\com.topitech";
    const bool company_ok = EnsureDirectoryPath(dir);
    dir += L"\\ai_studio_multiple_creator";
    const bool product_ok = company_ok && EnsureDirectoryPath(dir);
    if (product_ok) {
      const std::wstring lock_path = dir + L"\\instance.lock";
      HANDLE lock_file = ::CreateFileW(
          lock_path.c_str(),
          GENERIC_READ | GENERIC_WRITE,
          0,  // Exclusive access across all sessions for this user.
          nullptr,
          OPEN_ALWAYS,
          FILE_ATTRIBUTE_NORMAL,
          nullptr);
      if (lock_file != INVALID_HANDLE_VALUE) {
        return lock_file;
      }
      if (::GetLastError() == ERROR_SHARING_VIOLATION) {
        *already_running = true;
      }
      return INVALID_HANDLE_VALUE;
    }
  } else if (app_data_raw != nullptr) {
    ::CoTaskMemFree(app_data_raw);
  }
  return INVALID_HANDLE_VALUE;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // WebView2 user-data folders and the SQLite library cannot safely be shared
  // by multiple app processes. Keep a single instance across sessions and focus
  // the existing window when the user launches the app again.
  bool already_running = false;
  HANDLE instance_lock = AcquireInstanceLock(&already_running);
  if (instance_lock == INVALID_HANDLE_VALUE) {
    if (already_running) {
      FocusExistingInstance();
      return EXIT_SUCCESS;
    }
    return EXIT_FAILURE;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  const HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  int exit_code = EXIT_SUCCESS;
  {
    flutter::DartProject project(L"data");

    std::vector<std::string> command_line_arguments =
        GetCommandLineArguments();

    project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

    FlutterWindow window(project);
    Win32Window::Point origin(10, 10);
    Win32Window::Size size(1280, 720);
    if (!window.Create(L"ai_studio_multiple_creator", origin, size)) {
      exit_code = EXIT_FAILURE;
    } else {
      window.SetQuitOnClose(true);

      ::MSG msg;
      BOOL ret = 0;
      while ((ret = ::GetMessage(&msg, nullptr, 0, 0)) > 0) {
        ::TranslateMessage(&msg);
        ::DispatchMessage(&msg);
      }
      if (ret == -1) {
        exit_code = EXIT_FAILURE;
      }
    }
  }

  if (SUCCEEDED(com_hr)) {
    ::CoUninitialize();
  }
  if (instance_lock != INVALID_HANDLE_VALUE) {
    ::CloseHandle(instance_lock);
  }
  return exit_code;
}
