#ifdef __linux__

#include <gtk/gtk.h>
#include <webkit2/webkit2.h>
#include <string>
#include "pulpy/window.h"

namespace pulpy {

class LinuxWindow : public Window {
    WindowConfig config_;

public:
    LinuxWindow(const WindowConfig& config) : config_(config) {}

    void openHTML(const std::string& html_content,
                  const std::string& base_path = "") override {
        gtk_init(nullptr, nullptr);

        GtkWidget* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
        gtk_window_set_title(GTK_WINDOW(window), config_.title.c_str());
        gtk_window_set_default_size(GTK_WINDOW(window), config_.width, config_.height);
        gtk_window_set_resizable(GTK_WINDOW(window), config_.resizable ? TRUE : FALSE);
        gtk_window_set_position(GTK_WINDOW(window), GTK_WIN_POS_CENTER);

        g_signal_connect(window, "destroy", G_CALLBACK(gtk_main_quit), nullptr);

        WebKitWebView* webview = WEBKIT_WEB_VIEW(webkit_web_view_new());

        webkit_web_view_load_html(webview, html_content.c_str(), nullptr);

        gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(webview));

        gtk_widget_show_all(window);
        gtk_main();
    }

    void open(const std::string& html_path) override {
        gtk_init(nullptr, nullptr);

        // Create window
        GtkWidget* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
        gtk_window_set_title(GTK_WINDOW(window), config_.title.c_str());
        gtk_window_set_default_size(GTK_WINDOW(window), config_.width, config_.height);
        gtk_window_set_resizable(GTK_WINDOW(window), config_.resizable ? TRUE : FALSE);
        gtk_window_set_position(GTK_WINDOW(window), GTK_WIN_POS_CENTER);

        // Close handler
        g_signal_connect(window, "destroy", G_CALLBACK(gtk_main_quit), nullptr);

        // Create WebView
        WebKitWebView* webview = WEBKIT_WEB_VIEW(webkit_web_view_new());

        // Load HTML file
        std::string uri = "file://" + html_path;
        webkit_web_view_load_uri(webview, uri.c_str());

        // Add WebView to window
        gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(webview));

        gtk_widget_show_all(window);
        gtk_main();
    }
};

// Factory method
std::unique_ptr<Window> Window::create(const WindowConfig& config) {
    return std::make_unique<LinuxWindow>(config);
}

} // namespace pulpy

#endif // __linux__
