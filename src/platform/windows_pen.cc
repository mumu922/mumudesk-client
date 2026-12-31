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
    uint64_t activation = 0;
    POINTER_TYPE_INFO last = {};
};
std::mutex pen_mutex;
std::map<int32_t, Pen> pens;

bool release(Pen& pen, bool cancel) {
    if (!pen.touching) return true;
    auto& info = pen.last.penInfo;
    info.pointerInfo.pointerFlags = POINTER_FLAG_UP |
        (cancel ? POINTER_FLAG_CANCELED : POINTER_FLAG_NONE);
    info.pressure = 0;
    if (!api.send(pen.device, &pen.last, 1)) {
        api.destroy(pen.device);
        pen.device = nullptr;
    }
    pen.touching = false;
    return pen.device != nullptr;
}
} // namespace

extern "C" bool mumudesk_pen_available() {
    return api.create && api.send && api.destroy;
}

// Phase numbers are the PenEvent.Phase values in message.proto.
// Return 1 for the first injected contact, -1 on failure, 0 for no reply.
extern "C" int32_t mumudesk_pen_input(int32_t connection, int32_t phase,
                                  int32_t x, int32_t y, uint32_t pressure,
                                  int32_t tilt_x, int32_t tilt_y,
                                  bool eraser, bool barrel, uint64_t activation) {
    if (!mumudesk_pen_available()) return phase == 1 ? -1 : 0;
    std::lock_guard<std::mutex> guard(pen_mutex);
    if (phase == 3 || phase == 4) {
        auto it = pens.find(connection);
        if (it == pens.end()) return 0;
        if (activation && activation != it->second.activation) return 0;
        const bool released = release(it->second, phase == 4);
        if (phase == 4) {
            if (it->second.device) api.destroy(it->second.device);
            pens.erase(it);
        }
        return released || phase == 4 ? 0 : -1;
    }
    if (phase != 1 && phase != 2) return 0;
    if (phase == 2 && !pens.count(connection)) return 0;
    auto& pen = pens[connection];
    if (phase == 1 && pen.touching) release(pen, true);
    if (phase == 2 && (!pen.touching || activation != pen.activation)) return 0;
    const bool first = !pen.device || activation != pen.activation;
    const int left = GetSystemMetrics(SM_XVIRTUALSCREEN);
    const int top = GetSystemMetrics(SM_YVIRTUALSCREEN);
    if (x < left || y < top ||
        x >= left + GetSystemMetrics(SM_CXVIRTUALSCREEN) ||
        y >= top + GetSystemMetrics(SM_CYVIRTUALSCREEN)) {
        release(pen, true);
        if (pen.device) api.destroy(pen.device);
        pens.erase(connection);
        return -1;
    }
    if (!pen.device) {
        pen.device = api.create(PT_PEN, 1, POINTER_FEEDBACK_NONE);
        if (!pen.device) {
            pens.erase(connection);
            return -1;
        }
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
        pen.activation = activation;
        pen.last = data;
        return first ? 1 : 0;
    } else {
        api.destroy(pen.device);
        pens.erase(connection);
        return -1;
    }
}
