#ifdef _WIN32

#include <windows.h>
#include <wrl.h>
#include <wil/com.h>
#include <WebView2.h>
#include <string>
#include "pulpy/window.h"

using namespace Microsoft::WRL;

namespace pulpy {

static std::wstring utf8ToWide(const std::string& str) {
    if (str.empty()) return L"";
    int size = MultiByteToWideChar(CP_UTF8, 0, str.c_str(), -1, nullptr, 0);
    std::wstring result(size - 1, 0);
    MultiByteToWideChar(CP_UTF8, 0, str.c_str(), -1, result.data(), size);
    return result;
}

class WindowsWindow : public Window {
    WindowConfig config_;

public:
    WindowsWindow(const WindowConfig& config) : config_(config) {}

    void openHTML(const std::string& html_content,
                  const std::string& base_path = "") override {
        HINSTANCE hInstance = GetModuleHandle(nullptr);

        WNDCLASSEXW wc = {};
        wc.cbSize = sizeof(WNDCLASSEXW);
        wc.lpfnWndProc = WindowProc;
        wc.hInstance = hInstance;
        wc.lpszClassName = L"PulpyWindow";
        wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
        RegisterClassExW(&wc);

        std::wstring title = utf8ToWide(config_.title);

        DWORD style = WS_OVERLAPPEDWINDOW;
        if (!config_.resizable) {
            style &= ~(WS_THICKFRAME | WS_MAXIMIZEBOX);
        }

        HWND hwnd = CreateWindowExW(
            0, L"PulpyWindow", title.c_str(),
            style,
            CW_USEDEFAULT, CW_USEDEFAULT,
            config_.width, config_.height,
            nullptr, nullptr, hInstance, nullptr
        );

        ShowWindow(hwnd, SW_SHOW);
        UpdateWindow(hwnd);

        CreateCoreWebView2EnvironmentWithOptions(
            nullptr, nullptr, nullptr,
            Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
                [hwnd, html_content](HRESULT result, ICoreWebView2Environment* env) -> HRESULT {
                    env->CreateCoreWebView2Controller(
                        hwnd,
                        Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                            [hwnd, html_content](HRESULT result, ICoreWebView2Controller* controller) -> HRESULT {
                                if (controller == nullptr) return E_FAIL;

                                wil::com_ptr<ICoreWebView2> webview;
                                controller->get_CoreWebView2(&webview);

                                RECT bounds;
                                GetClientRect(hwnd, &bounds);
                                controller->put_Bounds(bounds);

                                std::wstring content = utf8ToWide(html_content);
                                webview->NavigateToString(content.c_str());

                                return S_OK;
                            }
                        ).Get()
                    );
                    return S_OK;
                }
            ).Get()
        );

        MSG msg;
        while (GetMessage(&msg, nullptr, 0, 0)) {
            TranslateMessage(&msg);
            DispatchMessage(&msg);
        }
    }

    void open(const std::string& html_path) override {
        HINSTANCE hInstance = GetModuleHandle(nullptr);

        // Register window class
        WNDCLASSEXW wc = {};
        wc.cbSize = sizeof(WNDCLASSEXW);
        wc.lpfnWndProc = WindowProc;
        wc.hInstance = hInstance;
        wc.lpszClassName = L"PulpyWindow";
        wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
        RegisterClassExW(&wc);

        // Convert title to wide string
        std::wstring title = utf8ToWide(config_.title);

        // Create window
        DWORD style = WS_OVERLAPPEDWINDOW;
        if (!config_.resizable) {
            style &= ~(WS_THICKFRAME | WS_MAXIMIZEBOX);
        }

        HWND hwnd = CreateWindowExW(
            0, L"PulpyWindow", title.c_str(),
            style,
            CW_USEDEFAULT, CW_USEDEFAULT,
            config_.width, config_.height,
            nullptr, nullptr, hInstance, nullptr
        );

        ShowWindow(hwnd, SW_SHOW);
        UpdateWindow(hwnd);

        // Initialize WebView2
        CreateCoreWebView2EnvironmentWithOptions(
            nullptr, nullptr, nullptr,
            Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
                [hwnd, html_path](HRESULT result, ICoreWebView2Environment* env) -> HRESULT {
                    env->CreateCoreWebView2Controller(
                        hwnd,
                        Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                            [hwnd, html_path](HRESULT result, ICoreWebView2Controller* controller) -> HRESULT {
                                if (controller == nullptr) return E_FAIL;

                                wil::com_ptr<ICoreWebView2> webview;
                                controller->get_CoreWebView2(&webview);

                                // Resize WebView to fill window
                                RECT bounds;
                                GetClientRect(hwnd, &bounds);
                                controller->put_Bounds(bounds);

                                // Navigate to HTML file
                                std::wstring path = utf8ToWide(html_path);
                                std::wstring uri = L"file:///" + path;
                                webview->Navigate(uri.c_str());

                                return S_OK;
                            }
                        ).Get()
                    );
                    return S_OK;
                }
            ).Get()
        );

        // Message loop
        MSG msg;
        while (GetMessage(&msg, nullptr, 0, 0)) {
            TranslateMessage(&msg);
            DispatchMessage(&msg);
        }
    }

private:
    static LRESULT CALLBACK WindowProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
        switch (msg) {
            case WM_DESTROY:
                PostQuitMessage(0);
                return 0;
            case WM_SIZE: {
                // TODO: Resize WebView when window is resized
                return 0;
            }
        }
        return DefWindowProc(hwnd, msg, wParam, lParam);
    }
};

// Factory method
std::unique_ptr<Window> Window::create(const WindowConfig& config) {
    return std::make_unique<WindowsWindow>(config);
}

} // namespace pulpy

#endif // _WIN32
