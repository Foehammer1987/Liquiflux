#include "video_plane.h"

#include <dcomp.h>
#include <dxgi1_6.h>
#include <flutter/standard_method_codec.h>
#include <wrl/client.h>

#include <cstdlib>
#include <mutex>

using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

namespace {

// ------------------------------------------------------------------ Flutter view with alpha

using CreateForHwndFn = HRESULT(STDMETHODCALLTYPE*)(IDXGIFactory2*, IUnknown*, HWND, const DXGI_SWAP_CHAIN_DESC1*,
                                                    const DXGI_SWAP_CHAIN_FULLSCREEN_DESC*, IDXGIOutput*,
                                                    IDXGISwapChain1**);
// IUnknown 3 + IDXGIObject 4 + IDXGIFactory 5 + IDXGIFactory1 2 + IsWindowedStereoEnabled.
constexpr int kCreateSwapChainForHwnd = 15;
CreateForHwndFn g_create_for_hwnd = nullptr;

std::mutex g_mutex;
ComPtr<IDCompositionDevice> g_dcomp;
ComPtr<IDCompositionTarget> g_target;
ComPtr<IDCompositionVisual> g_visual;

bool IsFlutterView(HWND hwnd) {
  wchar_t name[32] = {};
  return hwnd && GetClassNameW(hwnd, name, 32) && wcscmp(name, L"FLUTTERVIEW") == 0;
}

// Shows |chain| on |hwnd| above its child windows (the plane), once per view; a later swap
// chain (Flutter makes a new one when the window resizes) replaces the content.
bool Compose(IUnknown* device, HWND hwnd, IDXGISwapChain1* chain) {
  std::lock_guard<std::mutex> lock(g_mutex);
  if (!g_dcomp) {
    ComPtr<IDXGIDevice> dxgi;
    if (FAILED(device->QueryInterface(IID_PPV_ARGS(&dxgi)))) return false;
    if (FAILED(DCompositionCreateDevice(dxgi.Get(), IID_PPV_ARGS(&g_dcomp)))) return false;
    if (FAILED(g_dcomp->CreateTargetForHwnd(hwnd, TRUE, &g_target)) || FAILED(g_dcomp->CreateVisual(&g_visual)) ||
        FAILED(g_target->SetRoot(g_visual.Get()))) {
      g_visual.Reset();
      g_target.Reset();
      g_dcomp.Reset();
      return false;
    }
  }
  return SUCCEEDED(g_visual->SetContent(chain)) && SUCCEEDED(g_dcomp->Commit());
}

HRESULT STDMETHODCALLTYPE CreateForHwnd(IDXGIFactory2* factory, IUnknown* device, HWND hwnd,
                                        const DXGI_SWAP_CHAIN_DESC1* desc,
                                        const DXGI_SWAP_CHAIN_FULLSCREEN_DESC* fullscreen, IDXGIOutput* output,
                                        IDXGISwapChain1** chain) {
  if (desc && chain && IsFlutterView(hwnd)) {
    DXGI_SWAP_CHAIN_DESC1 d = *desc;
    d.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
    d.BufferCount = d.BufferCount < 2 ? 2 : d.BufferCount;
    d.Scaling = DXGI_SCALING_STRETCH;
    d.AlphaMode = DXGI_ALPHA_MODE_PREMULTIPLIED;
    ComPtr<IDXGISwapChain1> composed;
    if (SUCCEEDED(factory->CreateSwapChainForComposition(device, &d, output, &composed)) &&
        Compose(device, hwnd, composed.Get())) {
      *chain = composed.Detach();
      return S_OK;
    }
    OutputDebugStringW(L"Liquiflux: composition swap chain failed, the Flutter view stays opaque\n");
  }
  return g_create_for_hwnd(factory, device, hwnd, desc, fullscreen, output, chain);
}

// ------------------------------------------------------------------ plane window

constexpr wchar_t kPlaneClass[] = L"LiquifluxVideoPlane";

// |monitor| null: any monitor.
bool HdrOn(HMONITOR monitor) {
  ComPtr<IDXGIFactory1> factory;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return false;
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT a = 0; factory->EnumAdapters1(a, &adapter) != DXGI_ERROR_NOT_FOUND; a++) {
    ComPtr<IDXGIOutput> output;
    for (UINT o = 0; adapter->EnumOutputs(o, &output) != DXGI_ERROR_NOT_FOUND; o++) {
      ComPtr<IDXGIOutput6> output6;
      DXGI_OUTPUT_DESC1 desc = {};
      if (SUCCEEDED(output.As(&output6)) && SUCCEEDED(output6->GetDesc1(&desc)) &&
          (!monitor || desc.Monitor == monitor) && desc.ColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020) {
        return true;
      }
    }
  }
  return false;
}

}  // namespace

void InstallFlutterViewAlpha() {
  char off[2] = {};
  if (g_create_for_hwnd || (GetEnvironmentVariableA("LIQUIFLUX_HDR_PLANE", off, 2) && off[0] == '0')) return;
  // Only when a monitor is in HDR at launch: everyone else keeps Flutter's own swap chain.
  if (!HdrOn(nullptr)) return;
  ComPtr<IDXGIFactory2> factory;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return;
  // shortcut: patches dxgi's factory vtable (shared by every factory in the process, ANGLE's
  // too) since Flutter has no switch for an alpha swap chain; replace with an engine option
  // if Flutter ever gets one.
  void** vtable = *reinterpret_cast<void***>(factory.Get());
  DWORD old = 0;
  if (!VirtualProtect(&vtable[kCreateSwapChainForHwnd], sizeof(void*), PAGE_READWRITE, &old)) return;
  g_create_for_hwnd = reinterpret_cast<CreateForHwndFn>(vtable[kCreateSwapChainForHwnd]);
  vtable[kCreateSwapChainForHwnd] = reinterpret_cast<void*>(&CreateForHwnd);
  VirtualProtect(&vtable[kCreateSwapChainForHwnd], sizeof(void*), old, &old);
}

VideoPlaneChannel::VideoPlaneChannel(flutter::BinaryMessenger* messenger, HWND root, HWND view)
    : root_(root), view_(view) {
  WNDCLASSW plane_class = {};
  plane_class.lpfnWndProc = DefWindowProcW;
  plane_class.hInstance = GetModuleHandle(nullptr);
  plane_class.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
  plane_class.lpszClassName = kPlaneClass;
  RegisterClassW(&plane_class);

  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(messenger, "liquiflux/video_plane",
                                                                      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const flutter::MethodCall<EncodableValue>& call,
                                        std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
    const std::string& method = call.method_name();
    if (method == "hdr") {
      result->Success(EncodableValue(g_visual != nullptr && HdrOn(MonitorFromWindow(root_, MONITOR_DEFAULTTONEAREST))));
    } else if (method == "show") {
      if (!plane_) {
        RECT r;
        GetClientRect(view_, &r);
        // Disabled, so clicks and keys go on to the Flutter view, which is its parent.
        plane_ = CreateWindowExW(0, kPlaneClass, L"", WS_CHILD | WS_VISIBLE | WS_DISABLED | WS_CLIPSIBLINGS | WS_CLIPCHILDREN,
                                 0, 0, r.right, r.bottom, view_, nullptr, GetModuleHandle(nullptr), nullptr);
      }
      result->Success();
      if (plane_) Resize();
    } else if (method == "hide") {
      Hide();
      result->Success();
    } else if (method == "aspect") {
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}

VideoPlaneChannel::~VideoPlaneChannel() {
  if (channel_) channel_->SetMethodCallHandler(nullptr);
  Hide();
}

void VideoPlaneChannel::Resize() {
  if (!plane_) return;
  RECT r;
  GetClientRect(view_, &r);
  SetWindowPos(plane_, HWND_BOTTOM, 0, 0, r.right, r.bottom, SWP_NOACTIVATE);
  channel_->InvokeMethod("surface", std::make_unique<EncodableValue>(EncodableMap{
                                        {EncodableValue("wid"), EncodableValue(reinterpret_cast<int64_t>(plane_))},
                                        {EncodableValue("width"), EncodableValue(static_cast<int>(r.right))},
                                        {EncodableValue("height"), EncodableValue(static_cast<int>(r.bottom))},
                                    }));
}

void VideoPlaneChannel::Hide() {
  if (!plane_) return;
  DestroyWindow(plane_);
  plane_ = nullptr;
}
