// Dedicated scRGB swap chain. Flutter's normal texture surface is SDR.
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <d3d11.h>
#include <dxgi1_6.h>
#include <wrl/client.h>
#include <algorithm>
#include <cstdint>
#include <cwchar>
#include <memory>
#include <new>

namespace {
using Microsoft::WRL::ComPtr;

// On hybrid machines the HDR monitor may not belong to the default GPU.
// Prefer the remote window's monitor, then another active HDR output.
bool FindHdrOutput(HMONITOR& monitor, ComPtr<IDXGIAdapter1>& adapter) {
    const auto preferred = MonitorFromWindow(GetForegroundWindow(), MONITOR_DEFAULTTOPRIMARY);
    ComPtr<IDXGIFactory1> factory;
    if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return false;
    for (UINT i = 0; ; ++i) {
        ComPtr<IDXGIAdapter1> candidate;
        if (FAILED(factory->EnumAdapters1(i, &candidate))) break;
        for (UINT j = 0; ; ++j) {
            ComPtr<IDXGIOutput> output;
            if (FAILED(candidate->EnumOutputs(j, &output))) break;
            ComPtr<IDXGIOutput6> advanced;
            DXGI_OUTPUT_DESC1 info{};
            if (FAILED(output.As(&advanced)) || FAILED(advanced->GetDesc1(&info)) ||
                !info.AttachedToDesktop || !info.Monitor || info.BitsPerColor < 10 ||
                info.ColorSpace != DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020) continue;
            if (!monitor || info.Monitor == preferred) {
                monitor = info.Monitor;
                adapter = candidate;
                if (monitor == preferred) return true;
            }
        }
    }
    return monitor != nullptr;
}

LRESULT CALLBACK PreviewProc(HWND window, UINT msg, WPARAM w, LPARAM l) {
    if (msg == WM_ERASEBKGND) return 1;
    if (msg == WM_KEYDOWN && w == VK_ESCAPE) {
        DestroyWindow(window);
        return 0;
    }
    return DefWindowProcW(window, msg, w, l);
}

struct Preview {
    HWND window = nullptr;
    HMONITOR monitor = nullptr;
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;
    ComPtr<IDXGISwapChain3> chain;
    UINT width = 0, height = 0;
    ULONGLONG checked = 0;
    ULONGLONG sampled = GetTickCount64();
    UINT frames = 0;
    bool visible = false;

    ~Preview() {
        chain.Reset();
        if (window && IsWindow(window)) DestroyWindow(window);
    }

    bool check_output() {
        ComPtr<IDXGIOutput> output;
        ComPtr<IDXGIOutput6> advanced;
        DXGI_OUTPUT_DESC1 info{};
        UINT support = 0;
        if (FAILED(chain->GetContainingOutput(&output)) ||
            FAILED(output.As(&advanced)) || FAILED(advanced->GetDesc1(&info)) ||
            info.ColorSpace != DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020 ||
            info.BitsPerColor < 10 ||
            FAILED(chain->CheckColorSpaceSupport(DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709, &support)) ||
            !(support & DXGI_SWAP_CHAIN_COLOR_SPACE_SUPPORT_FLAG_PRESENT) ||
            FAILED(chain->SetColorSpace1(DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709))) {
            return false;
        }
        monitor = info.Monitor;
        checked = GetTickCount64();
        return true;
    }

    bool init() {
        WNDCLASSW wc{};
        wc.hInstance = GetModuleHandleW(nullptr);
        wc.lpszClassName = L"MuMuDesk.HdrPreview";
        wc.lpfnWndProc = PreviewProc;
        wc.hCursor = LoadCursorW(nullptr, MAKEINTRESOURCEW(32512));
        if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;
        MONITORINFO screen{};
        screen.cbSize = sizeof(screen);
        ComPtr<IDXGIAdapter1> selected;
        if (!FindHdrOutput(monitor, selected) || !GetMonitorInfoW(monitor, &screen)) return false;
        const auto work = screen.rcWork;
        window = CreateWindowExW(0, wc.lpszClassName, L"MuMuDesk  |  HDR  |  scRGB",
            WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX, work.left + 16, work.top + 16,
            400, 240, nullptr, nullptr, wc.hInstance, nullptr);
        if (!window) return false;

        if (FAILED(D3D11CreateDevice(selected.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0, D3D11_SDK_VERSION,
            &device, nullptr, &context))) return false;
        ComPtr<IDXGIDevice> dxgi;
        ComPtr<IDXGIAdapter> adapter;
        ComPtr<IDXGIFactory2> factory;
        if (FAILED(device.As(&dxgi)) || FAILED(dxgi->GetAdapter(&adapter)) ||
            FAILED(adapter->GetParent(IID_PPV_ARGS(&factory)))) return false;
        DXGI_SWAP_CHAIN_DESC1 desc{};
        desc.Width = 400;
        desc.Height = 240;
        desc.Format = DXGI_FORMAT_R16G16B16A16_FLOAT;
        desc.SampleDesc.Count = 1;
        desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        desc.BufferCount = 2;
        desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
        desc.Scaling = DXGI_SCALING_STRETCH;
        desc.AlphaMode = DXGI_ALPHA_MODE_IGNORE;
        ComPtr<IDXGISwapChain1> initial;
        if (FAILED(factory->CreateSwapChainForHwnd(device.Get(), window, &desc, nullptr, nullptr, &initial)) ||
            FAILED(initial.As(&chain))) return false;
        factory->MakeWindowAssociation(window, DXGI_MWA_NO_ALT_ENTER);
        return check_output();
    }

    bool resize(UINT w, UINT h) {
        MONITORINFO info{};
        info.cbSize = sizeof(info);
        if (!GetMonitorInfoW(monitor, &info)) return false;
        const RECT r = info.rcWork;
        const auto factor = std::min(1., std::min((r.right - r.left - 64.) / w,
                                                 (r.bottom - r.top - 96.) / h));
        if (factor <= 0) return false;
        RECT bounds{0, 0, LONG(w * factor), LONG(h * factor)};
        if (!AdjustWindowRect(&bounds, DWORD(GetWindowLongPtrW(window, GWL_STYLE)), FALSE)) return false;
        const int win_w = bounds.right - bounds.left, win_h = bounds.bottom - bounds.top;
        if (!SetWindowPos(window, nullptr, (r.right + r.left - win_w) / 2,
            (r.bottom + r.top - win_h) / 2, win_w, win_h, SWP_NOACTIVATE | SWP_NOZORDER)) return false;
        if (FAILED(chain->ResizeBuffers(2, w, h, DXGI_FORMAT_R16G16B16A16_FLOAT, 0)) ||
            !check_output()) return false;
        width = w;
        height = h;
        return true;
    }
};
}  // namespace

extern "C" void* mumudesk_hdr_create() {
    std::unique_ptr<Preview> view(new (std::nothrow) Preview());
    if (!view || !view->init()) return nullptr;
    return view.release();
}

extern "C" int mumudesk_hdr_pump(void* handle) {
    auto& view = *static_cast<Preview*>(handle);
    MSG msg{};
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    if (!IsWindow(view.window)) return 0;
    const auto now = GetTickCount64();
    if (view.visible && now - view.sampled >= 1000) {
        wchar_t text[96] = {};
        const double fps = 1000. * view.frames / (now - view.sampled);
        std::swprintf(text, 96, L"MuMuDesk  |  HDR scRGB  |  %u x %u  |  %.1f FPS",
                      view.width, view.height, fps);
        SetWindowTextW(view.window, text);
        view.frames = 0;
        view.sampled = now;
    }
    if (IsIconic(view.window)) return 2;
    if (GetTickCount64() - view.checked >= 1000 ||
        MonitorFromWindow(view.window, MONITOR_DEFAULTTONEAREST) != view.monitor) {
        if (!view.check_output()) return -1;
    }
    return 1;
}

extern "C" int mumudesk_hdr_present(void* handle, const uint8_t* data, size_t size,
                                   UINT width, UINT height) {
    auto& view = *static_cast<Preview*>(handle);
    if (!data || !width || !height || width > 1280 || height > 720 ||
        size != size_t(width) * height * 8 || !IsWindow(view.window)) return 0;
    if ((width != view.width || height != view.height) && !view.resize(width, height)) return 0;
    ComPtr<ID3D11Texture2D> back;
    if (FAILED(view.chain->GetBuffer(0, IID_PPV_ARGS(&back)))) return 0;
    view.context->UpdateSubresource(back.Get(), 0, nullptr, data, width * 8, 0);
    if (!view.visible) {
        ShowWindow(view.window, SW_SHOWNOACTIVATE);
        view.visible = true;
    }
    const HRESULT hr = view.chain->Present(1, 0);
    if (hr == S_OK) ++view.frames;
    return hr == S_OK ? 1 : hr == DXGI_STATUS_OCCLUDED ? 2 : 0;
}

extern "C" void mumudesk_hdr_destroy(void* handle) {
    delete static_cast<Preview*>(handle);
}
