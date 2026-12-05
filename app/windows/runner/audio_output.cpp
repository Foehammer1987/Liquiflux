#include "audio_output.h"

#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <audioclient.h>
#include <ksmedia.h>
#include <mmdeviceapi.h>
#include <mmreg.h>
#include <wrl/client.h>

#include <string>
#include <variant>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

std::string Arg(const EncodableMap* args, const char* key) {
  if (!args) return {};
  auto it = args->find(EncodableValue(key));
  if (it == args->end() || !std::holds_alternative<std::string>(it->second)) return {};
  return std::get<std::string>(it->second);
}

// The IEC 61937 format Windows documents for each codec ("Supporting IEC 61937 transmissions").
bool Format(const std::string& codec, WAVEFORMATEXTENSIBLE_IEC61937* f) {
  GUID sub;
  DWORD rate, channels, encoded_channels;
  if (codec == "ac3") {
    sub = KSDATAFORMAT_SUBTYPE_IEC61937_DOLBY_DIGITAL, rate = 48000, channels = 2, encoded_channels = 6;
  } else if (codec == "eac3") {
    sub = KSDATAFORMAT_SUBTYPE_IEC61937_DOLBY_DIGITAL_PLUS, rate = 192000, channels = 2, encoded_channels = 6;
  } else if (codec == "dts") {
    sub = KSDATAFORMAT_SUBTYPE_IEC61937_DTS, rate = 48000, channels = 2, encoded_channels = 6;
  } else if (codec == "truehd") {
    sub = KSDATAFORMAT_SUBTYPE_IEC61937_DOLBY_MLP, rate = 192000, channels = 8, encoded_channels = 8;
  } else {
    return false;
  }
  *f = {};
  WAVEFORMATEX& w = f->FormatExt.Format;
  w.wFormatTag = WAVE_FORMAT_EXTENSIBLE;
  w.nChannels = static_cast<WORD>(channels);
  w.nSamplesPerSec = rate;
  w.wBitsPerSample = 16;
  w.nBlockAlign = static_cast<WORD>(channels * 2);
  w.nAvgBytesPerSec = rate * w.nBlockAlign;
  w.cbSize = sizeof(WAVEFORMATEXTENSIBLE_IEC61937) - sizeof(WAVEFORMATEX);
  f->FormatExt.Samples.wValidBitsPerSample = 16;
  f->FormatExt.dwChannelMask = channels == 8 ? KSAUDIO_SPEAKER_7POINT1_SURROUND : KSAUDIO_SPEAKER_STEREO;
  f->FormatExt.SubFormat = sub;
  f->dwEncodedSamplesPerSec = 48000;
  f->dwEncodedChannelCount = encoded_channels;
  return true;
}

// false only when the output answers that it can't take the format; anything else (busy,
// unknown device, a driver that won't say) is "can't tell", and mpv tries as before.
EncodableValue TakesBitstream(const std::string& device, const std::string& codec) {
  WAVEFORMATEXTENSIBLE_IEC61937 f;
  if (!Format(codec, &f)) return EncodableValue();
  ComPtr<IMMDeviceEnumerator> devices;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices)))) {
    return EncodableValue();
  }
  ComPtr<IMMDevice> out;
  const std::string prefix = "wasapi/";
  HRESULT hr;
  if (device.rfind(prefix, 0) == 0) {
    const std::string id = device.substr(prefix.size());
    std::wstring wid(MultiByteToWideChar(CP_UTF8, 0, id.c_str(), -1, nullptr, 0), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, id.c_str(), -1, wid.data(), static_cast<int>(wid.size()));
    hr = devices->GetDevice(wid.c_str(), &out);
  } else {
    hr = devices->GetDefaultAudioEndpoint(eRender, eConsole, &out);
  }
  if (FAILED(hr)) return EncodableValue();
  ComPtr<IAudioClient> client;
  if (FAILED(out->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, &client))) return EncodableValue();
  hr = client->IsFormatSupported(AUDCLNT_SHAREMODE_EXCLUSIVE, &f.FormatExt.Format, nullptr);
  if (hr == S_OK) return EncodableValue(true);
  if (hr == AUDCLNT_E_UNSUPPORTED_FORMAT) return EncodableValue(false);
  return EncodableValue();
}

}  // namespace

AudioOutputChannel::AudioOutputChannel(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(messenger, "liquiflux/audio",
                                                                      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([](const flutter::MethodCall<EncodableValue>& call,
                                    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
    if (call.method_name() != "bitstream") return result->NotImplemented();
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    result->Success(TakesBitstream(Arg(args, "device"), Arg(args, "codec")));
  });
}

AudioOutputChannel::~AudioOutputChannel() {
  if (channel_) channel_->SetMethodCallHandler(nullptr);
}
