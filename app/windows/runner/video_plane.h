#ifndef RUNNER_VIDEO_PLANE_H_
#define RUNNER_VIDEO_PLANE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// HDR video on Windows (lib/ui/player/video_plane.dart). Flutter draws into an 8-bit SDR
// swap chain, so an HDR picture can't go through a Flutter texture. Instead mpv draws into a
// window of its own (vo=gpu-next, d3d11, HDR10 when the monitor is in HDR) that sits behind
// the Flutter UI, and the UI is shown with per-pixel alpha so the picture shows where the
// player page is transparent, the same way the Android video plane works.
//
// Stock Flutter gives its view an opaque swap chain. InstallFlutterViewAlpha() (call it before
// the FlutterViewController is made) swaps that for a composition swap chain with
// premultiplied alpha, put on the view with DirectComposition above the view's child windows.
// It does that only when some monitor is in HDR at launch, so turning Windows HDR on while
// the app is open needs an app restart before the plane is used.
//
// Channel liquiflux/video_plane:
// - hdr: true when the monitor the window is on is in HDR (Windows "Use HDR" on) and the view
//   got its alpha. LIQUIFLUX_HDR_PLANE=0 in the environment turns all of this off.
// - show: makes the plane window and calls `surface` {wid, width, height} back with it.
// - hide: removes it.
// - aspect: ignored, mpv keeps the picture's shape inside its window itself.
void InstallFlutterViewAlpha();

class VideoPlaneChannel {
 public:
  VideoPlaneChannel(flutter::BinaryMessenger* messenger, HWND root, HWND view);
  ~VideoPlaneChannel();

  // The Flutter view changed size: the plane follows.
  void Resize();

 private:
  void Hide();

  HWND root_;
  HWND view_;
  HWND plane_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_VIDEO_PLANE_H_
