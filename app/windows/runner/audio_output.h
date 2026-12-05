#ifndef RUNNER_AUDIO_OUTPUT_H_
#define RUNNER_AUDIO_OUTPUT_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

// Passthrough on Windows (issue #179): asks the audio output, before a title plays, whether it
// takes a codec's bitstream (IEC 61937 in exclusive mode), so an output that can't (Bluetooth)
// gets decoded sound at once instead of mpv trying and failing first.
//
// Channel liquiflux/audio:
// - bitstream {device: mpv's audio-device ("auto" or "wasapi/<endpoint id>"), codec: ac3, eac3,
//   dts or truehd}: false when the output says it can't, true when it can, null when it
//   couldn't tell.
class AudioOutputChannel {
 public:
  explicit AudioOutputChannel(flutter::BinaryMessenger* messenger);
  ~AudioOutputChannel();

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_AUDIO_OUTPUT_H_
