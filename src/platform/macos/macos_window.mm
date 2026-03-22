#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#include "pulpy/window.h"
#include "pulpy/bridge.h"
#include "bridge/native_modules.h"

// Message handler that receives JS messages and routes to Bridge
@interface PulpyMessageHandler : NSObject <WKScriptMessageHandler>
@property (assign) pulpy::Bridge* bridge;
@property (strong, nonatomic) WKWebView* webView;
@property (strong, nonatomic) NSWindow* window;
@end

@implementation PulpyMessageHandler

- (void)userContentController:(WKUserContentController*)controller
      didReceiveScriptMessage:(WKScriptMessage*)message {
    NSDictionary* body = message.body;
    NSString* module = body[@"module"];
    NSString* method = body[@"method"];
    NSString* cbId = body[@"callbackId"];

    // Convert params dict to JSON string
    NSData* paramsData = [NSJSONSerialization dataWithJSONObject:body[@"params"] options:0 error:nil];
    NSString* paramsJson = [[NSString alloc] initWithData:paramsData encoding:NSUTF8StringEncoding];

    std::string modStr = [module UTF8String];
    std::string methStr = [method UTF8String];
    std::string paramStr = [paramsJson UTF8String];
    std::string cbIdStr = [cbId UTF8String];

    WKWebView* wv = self.webView;
    NSWindow* win = self.window;

    // Handle window module here (needs access to NSWindow)
    if (modStr == "window") {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString* resultJson = @"{\"success\": true}";

            if ([method isEqualToString:@"setTitle"]) {
                NSString* title = body[@"params"][@"title"];
                [win setTitle:title];
            } else if ([method isEqualToString:@"setSize"]) {
                int w = [body[@"params"][@"width"] intValue];
                int h = [body[@"params"][@"height"] intValue];
                NSRect frame = [win frame];
                frame.size = NSMakeSize(w, h);
                [win setFrame:frame display:YES animate:YES];
            } else if ([method isEqualToString:@"minimize"]) {
                [win miniaturize:nil];
            } else if ([method isEqualToString:@"toggleFullscreen"]) {
                [win toggleFullScreen:nil];
            }

            NSString* js = [NSString stringWithFormat:@"window.__pulpy_resolve('%@', '%@')",
                            cbId, resultJson];
            [wv evaluateJavaScript:js completionHandler:nil];
        });
        return;
    }

    // Route to bridge for other modules — async-safe callback
    std::string cbIdCopy = cbIdStr;
    self.bridge->handleMessage(modStr, methStr, paramStr, cbIdCopy,
        [wv, cbIdCopy](const std::string& result) {
            std::string out;
            for (char c : result) {
                if (c == '\'') out += "\\'";
                else out += c;
            }
            std::string js = "window.__pulpy_resolve('" + cbIdCopy + "', '" + out + "')";
            NSString* jsStr = [NSString stringWithUTF8String:js.c_str()];
            dispatch_async(dispatch_get_main_queue(), ^{
                [wv evaluateJavaScript:jsStr completionHandler:nil];
            });
        }
    );
}

@end

namespace pulpy {

class MacOSWindow : public Window {
    WindowConfig config_;

    void setupAndRun(std::function<void(WKWebView*)> loadContent) {
        @autoreleasepool {
            [NSApplication sharedApplication];
            [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];

            // Set dock icon with Apple standard padding:
            // 1024x1024 canvas, 824x824 visible area, 100px padding each side
            if (!config_.iconPath.empty()) {
                NSString* iconPathStr = [NSString stringWithUTF8String:config_.iconPath.c_str()];
                NSImage* srcIcon = [[NSImage alloc] initWithContentsOfFile:iconPathStr];
                if (srcIcon) {
                    CGFloat canvasSize = 1024;
                    CGFloat padding = 100;
                    CGFloat visibleSize = 824;

                    NSImage* icon = [[NSImage alloc] initWithSize:NSMakeSize(canvasSize, canvasSize)];
                    [icon lockFocus];
                    [[NSColor clearColor] set];
                    NSRectFill(NSMakeRect(0, 0, canvasSize, canvasSize));
                    [srcIcon drawInRect:NSMakeRect(padding, padding, visibleSize, visibleSize)
                               fromRect:NSZeroRect
                              operation:NSCompositingOperationSourceOver
                               fraction:1.0];
                    [icon unlockFocus];
                    [NSApp setApplicationIconImage:icon];
                }
            }

            // Create menu bar
            NSMenu* menubar = [[NSMenu alloc] init];
            NSMenuItem* appMenuItem = [[NSMenuItem alloc] init];
            [menubar addItem:appMenuItem];
            [NSApp setMainMenu:menubar];

            NSMenu* appMenu = [[NSMenu alloc] init];
            NSString* appName = [NSString stringWithUTF8String:config_.title.c_str()];
            NSString* quitTitle = [@"Quit " stringByAppendingString:appName];
            NSMenuItem* quitMenuItem = [[NSMenuItem alloc]
                initWithTitle:quitTitle
                action:@selector(terminate:)
                keyEquivalent:@"q"];
            [appMenu addItem:quitMenuItem];
            [appMenuItem setSubmenu:appMenu];

            // Edit menu (enables Cmd+C, Cmd+V, Cmd+X, Cmd+A)
            NSMenuItem* editMenuItem = [[NSMenuItem alloc] init];
            [menubar addItem:editMenuItem];
            NSMenu* editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
            [editMenu addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
            [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
            [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
            [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
            [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
            [editMenuItem setSubmenu:editMenu];

            // Create window
            NSRect frame = NSMakeRect(0, 0, config_.width, config_.height);
            NSWindowStyleMask style = NSWindowStyleMaskTitled
                | NSWindowStyleMaskClosable
                | NSWindowStyleMaskMiniaturizable;

            if (config_.resizable) {
                style |= NSWindowStyleMaskResizable;
            }

            NSWindow* window = [[NSWindow alloc]
                initWithContentRect:frame
                styleMask:style
                backing:NSBackingStoreBuffered
                defer:NO];

            [window setTitle:[NSString stringWithUTF8String:config_.title.c_str()]];
            [window center];

            // Setup Bridge
            Bridge bridge;
            registerNativeModules(bridge);

            // Setup message handler
            PulpyMessageHandler* handler = [[PulpyMessageHandler alloc] init];
            handler.bridge = &bridge;
            handler.window = window;

            // Create WebView with bridge
            WKWebViewConfiguration* webConfig = [[WKWebViewConfiguration alloc] init];
            [webConfig.userContentController addScriptMessageHandler:handler name:@"pulpy"];

            // Inject JS API
            std::string jsApi = Bridge::getInjectedJS();
            WKUserScript* script = [[WKUserScript alloc]
                initWithSource:[NSString stringWithUTF8String:jsApi.c_str()]
                injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                forMainFrameOnly:YES];
            [webConfig.userContentController addUserScript:script];

            WKWebView* webView = [[WKWebView alloc] initWithFrame:frame configuration:webConfig];
            handler.webView = webView;

            // Set up JS evaluator for native_modules progress streaming
            setJSEvaluator([webView](const std::string& js) {
                NSString* jsStr = [NSString stringWithUTF8String:js.c_str()];
                dispatch_async(dispatch_get_main_queue(), ^{
                    [webView evaluateJavaScript:jsStr completionHandler:nil];
                });
            });

            // Load content
            loadContent(webView);

            [window setContentView:webView];
            [window makeKeyAndOrderFront:nil];
            [NSApp activateIgnoringOtherApps:YES];

            [NSApp run];
        }
    }

public:
    MacOSWindow(const WindowConfig& config) : config_(config) {}

    void open(const std::string& html_path) override {
        setupAndRun([&html_path](WKWebView* webView) {
            NSString* path = [NSString stringWithUTF8String:html_path.c_str()];
            NSURL* fileURL = [NSURL fileURLWithPath:path];
            NSURL* dirURL = [fileURL URLByDeletingLastPathComponent];
            [webView loadFileURL:fileURL allowingReadAccessToURL:dirURL];
        });
    }

    void openHTML(const std::string& html_content,
                  const std::string& base_path = "") override {
        setupAndRun([&html_content, &base_path](WKWebView* webView) {
            NSString* html = [NSString stringWithUTF8String:html_content.c_str()];
            NSURL* baseURL = nil;
            if (!base_path.empty()) {
                baseURL = [NSURL fileURLWithPath:
                    [NSString stringWithUTF8String:base_path.c_str()]
                    isDirectory:YES];
            }
            [webView loadHTMLString:html baseURL:baseURL];
        });
    }
};

// Factory method
std::unique_ptr<Window> Window::create(const WindowConfig& config) {
    return std::make_unique<MacOSWindow>(config);
}

} // namespace pulpy
