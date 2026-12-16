// Loaded at runtime so older Windows versions keep their regular mouse path.
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#ifndef NTDDI_VERSION
#define NTDDI_VERSION 0x0A000006
#endif
#include <windows.h>
#include <cstdint>
#include <cstring>
#include <map>
#include <mutex>

namespace {
template<class T> T resolve(const char* name) {
    FARPROC raw = GetProcAddress(GetModuleHandleW(L"user32.dll"), name);
    T fn = nullptr;
    static_assert(sizeof(fn) == sizeof(raw), "unexpected Windows ABI");
    std::memcpy(&fn, &raw, sizeof(fn));
    return fn;
}

struct PenApi {
    decltype(&CreateSyntheticPointerDevice) create =
        resolve<decltype(create)>("CreateSyntheticPointerDevice");
    decltype(&InjectSyntheticPointerInput) send =
        resolve<decltype(send)>("InjectSyntheticPointerInput");
    decltype(&DestroySyntheticPointerDevice) destroy =
        resolve<decltype(destroy)>("DestroySyntheticPointerDevice");
};

const PenApi api;
struct Pen {
    HSYNTHETICPOINTERDEVICE device = nullptr;
    bool touching = false;
    POINTER_TYPE_INFO last = {};
};
std::mutex pen_mutex;
std::map<int32_t, Pen> pens;

void release(Pen& pen, bool cancel) {
    if (!pen.touching) return;
    auto& info = pen.last.penInfo;
    info.pointerInfo.pointerFlags = POINTER_FLAG_UP |
        (cancel ? POINTER_FLAG_CANCELED : POINTER_FLAG_NONE);
    info.pressure = 0;
    if (!api.send(pen.device, &pen.last, 1)) {
        api.destroy(pen.device);
        pen.device = nullptr;
    }
    pen.touching = false;
}
} // namespace

extern "C" bool mumudesk_pen_available() {
    return api.create && api.send && api.destroy;
}

// Phase numbers are the PenEvent.Phase values in message.proto.
extern "C" void mumudesk_pen_input(int32_t connection, int32_t phase,
                                  int32_t x, int32_t y, uint32_t pressure,
                                  int32_t tilt_x, int32_t tilt_y,
                                  bool eraser, bool barrel) {
    if (!mumudesk_pen_available()) return;
    std::lock_guard<std::mutex> guard(pen_mutex);
    if (phase == 3 || phase == 4) {
        auto it = pens.find(connection);
        if (it == pens.end()) return;
        release(it->second, phase == 4);
        if (phase == 4) {
            if (it->second.device) api.destroy(it->second.device);
            pens.erase(it);
        }
        return;
    }
    if (phase != 1 && phase != 2) return;
    if (phase == 2 && !pens.count(connection)) return;
    auto& pen = pens[connection];
    if (phase == 1 && pen.touching) release(pen, true);
    if (phase == 2 && !pen.touching) return;
    const int left = GetSystemMetrics(SM_XVIRTUALSCREEN);
    const int top = GetSystemMetrics(SM_YVIRTUALSCREEN);
    if (x < left || y < top ||
        x >= left + GetSystemMetrics(SM_CXVIRTUALSCREEN) ||
        y >= top + GetSystemMetrics(SM_CYVIRTUALSCREEN)) {
        release(pen, true);
        return;
    }
    if (!pen.device) {
        pen.device = api.create(PT_PEN, 1, POINTER_FEEDBACK_NONE);
        if (!pen.device) return;
    }
    POINTER_TYPE_INFO data = {};
    data.type = PT_PEN;
    auto& info = data.penInfo;
    info.pointerInfo.pointerType = PT_PEN;
    info.pointerInfo.pointerId = 1;
    info.pointerInfo.ptPixelLocation = {x, y};
    info.pointerInfo.pointerFlags = POINTER_FLAG_INRANGE | POINTER_FLAG_INCONTACT |
        POINTER_FLAG_FIRSTBUTTON | (phase == 1 ? POINTER_FLAG_DOWN : POINTER_FLAG_UPDATE);
    info.penMask = PEN_MASK_PRESSURE | PEN_MASK_TILT_X | PEN_MASK_TILT_Y;
    info.penFlags = (eraser ? PEN_FLAG_ERASER | PEN_FLAG_INVERTED : PEN_FLAG_NONE) |
                    (barrel ? PEN_FLAG_BARREL : PEN_FLAG_NONE);
    info.pressure = pressure;
    info.tiltX = tilt_x;
    info.tiltY = tilt_y;
    if (api.send(pen.device, &data, 1)) {
        pen.touching = true;
        pen.last = data;
    } else {
        api.destroy(pen.device);
        pen = {};
    }
}
