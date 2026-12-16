#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#include "pen_input.h"

#include <windows.h>
#include <commctrl.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <cstring>
#include <memory>
#include <vector>

namespace {
// Flutter 3.24's Windows embedder drops pen-promoted mouse messages and
// doesn't expose Windows Ink pressure. Listen only on the opted-in view.
class PenChannel {
 public:
  explicit PenChannel(flutter::FlutterViewController* controller)
      : hwnd_(controller->view()->GetNativeWindow()),
        channel_(controller->engine()->messenger(), "org.mumudesk/pen",
                 &flutter::StandardMethodCodec::GetInstance()) {
    FARPROC proc = GetProcAddress(GetModuleHandleW(L"user32.dll"),
                                 "GetPointerPenInfo");
    static_assert(sizeof(proc) == sizeof(read_), "unexpected Windows ABI");
    std::memcpy(&read_, &proc, sizeof(read_));
  }

  ~PenChannel() { SetEnabled(false); }

  static void Register(flutter::FlutterViewController* controller) {
    auto state = std::make_shared<PenChannel>(controller);
    state->channel_.SetMethodCallHandler(
        [state](const flutter::MethodCall<>& call,
                std::unique_ptr<flutter::MethodResult<>> result) {
          if (call.method_name() != "enable" || !call.arguments() ||
              !std::holds_alternative<bool>(*call.arguments())) {
            result->NotImplemented();
            return;
          }
          result->Success(flutter::EncodableValue(
              state->SetEnabled(std::get<bool>(*call.arguments()))));
        });
  }

 private:
  HWND hwnd_;
  flutter::MethodChannel<> channel_;
  decltype(&GetPointerPenInfo) read_ = nullptr;
  UINT32 pointer_ = 0;
  bool enabled_ = false;

  bool SetEnabled(bool enable) {
    if (enabled_ == enable) return true;
    if (!enable) {
      pointer_ = 0;
      enabled_ = false;
      if (hwnd_) RemoveWindowSubclass(hwnd_, WindowProc, 1);
      return true;
    }
    if (!read_ || !hwnd_) return false;
    enabled_ = SetWindowSubclass(hwnd_, WindowProc, 1,
                                 reinterpret_cast<DWORD_PTR>(this)) != FALSE;
    return enabled_;
  }

  void Send(const std::vector<int32_t>& data) {
    channel_.InvokeMethod("sample", std::make_unique<flutter::EncodableValue>(data));
  }

  void Cancel() {
    if (pointer_) Send({4, 0, 0, 0, 0, 0, 0, 0});
    pointer_ = 0;
  }

  bool Handle(UINT msg, WPARAM wparam) {
    const UINT32 id = GET_POINTERID_WPARAM(wparam);
    if (msg == WM_CANCELMODE || msg == WM_KILLFOCUS ||
        (msg == WM_POINTERCAPTURECHANGED && id == pointer_)) {
      Cancel();
      return false;
    }
    if (msg != WM_POINTERDOWN && msg != WM_POINTERUP && msg != WM_POINTERUPDATE)
      return false;
    if (msg != WM_POINTERDOWN && (!pointer_ || id != pointer_)) return false;

    POINTER_PEN_INFO pen = {};
    if (!read_(id, &pen)) {
      if (id == pointer_) Cancel();
      return false;
    }
    POINT position = pen.pointerInfo.ptPixelLocation;
    if ((pen.pointerInfo.pointerFlags & POINTER_FLAG_CANCELED) ||
        !ScreenToClient(hwnd_, &position)) {
      Cancel();
      return true;
    }
    if (msg == WM_POINTERDOWN) {
      Cancel();
      pointer_ = id;
    }
    const int32_t phase = msg == WM_POINTERDOWN ? 1 : msg == WM_POINTERUP ? 3 : 2;
    const auto pressure = (pen.penMask & PEN_MASK_PRESSURE) ? pen.pressure : 512u;
    Send({phase, position.x, position.y, static_cast<int32_t>(pressure),
          (pen.penMask & PEN_MASK_TILT_X) ? pen.tiltX : 0,
          (pen.penMask & PEN_MASK_TILT_Y) ? pen.tiltY : 0,
          (pen.penFlags & (PEN_FLAG_INVERTED | PEN_FLAG_ERASER)) ? 1 : 0,
          (pen.penFlags & PEN_FLAG_BARREL) ? 1 : 0});
    if (phase == 3) pointer_ = 0;
    return true;
  }

  static LRESULT CALLBACK WindowProc(HWND hwnd, UINT msg, WPARAM wparam,
                                    LPARAM lparam, UINT_PTR subclass,
                                    DWORD_PTR data) {
    auto* self = reinterpret_cast<PenChannel*>(data);
    if (msg == WM_NCDESTROY) {
      RemoveWindowSubclass(hwnd, WindowProc, subclass);
      self->enabled_ = false;
      self->hwnd_ = nullptr;
    } else if (self->enabled_ && self->Handle(msg, wparam)) {
      return 0;
    }
    return DefSubclassProc(hwnd, msg, wparam, lparam);
  }
};
}  // namespace

void RegisterMuMuPenInput(flutter::FlutterViewController* controller) {
  PenChannel::Register(controller);
}
