#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "audio_output.h"
#include "display_mode.h"
#include "video_plane.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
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

  // Match Frame Rate's monitor switching (display_mode.h).
  std::unique_ptr<DisplayModeChannel> display_modes_;
  // Whether the audio output takes a bitstream, for Passthrough (audio_output.h).
  std::unique_ptr<AudioOutputChannel> audio_output_;

  // The HDR picture's window behind the UI (video_plane.h).
  std::unique_ptr<VideoPlaneChannel> video_plane_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
