/**
 * Pulpy Unified Runtime
 *
 * This is the minimal binary that ships inside the packaged .app bundle.
 * Behavior is determined by the PulpyPackMode key in Info.plist:
 *   - "Server" mode: starts a Node.js server and opens WebView to localhost
 *   - Default (static) mode: opens WebView and loads index.html from Resources
 * Includes the Pulpy Bridge for JS <-> Native communication.
 */

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import <UserNotifications/UserNotifications.h>
#include <string>
#include <functional>
#include <unordered_map>
#include <filesystem>
#include <fstream>
#include <sstream>

namespace fs = std::filesystem;

// ============================================================
// Inline Bridge (self-contained for the runtime binary)
// ============================================================

using BridgeCallback = std::function<void(const std::string&)>;
using BridgeHandler = std::function<void(const std::string&, const std::string&, BridgeCallback)>;

static std::unordered_map<std::string, BridgeHandler> g_modules;

static std::string jsonEscape(const std::string& s) {
    std::string r;
    for (char c : s) {
        switch (c) {
            case '"':  r += "\\\""; break;
            case '\\': r += "\\\\"; break;
            case '\n': r += "\\n"; break;
            case '\r': r += "\\r"; break;
            case '\t': r += "\\t"; break;
            default:   r += c;
        }
    }
    return r;
}

static std::string jsonUnescape(const std::string& s) {
    std::string result;
    for (size_t i = 0; i < s.size(); i++) {
        if (s[i] == '\\' && i + 1 < s.size()) {
            switch (s[i + 1]) {
                case '/':  result += '/';  i++; break;
                case '"':  result += '"';  i++; break;
                case '\\': result += '\\'; i++; break;
                case 'n':  result += '\n'; i++; break;
                case 'r':  result += '\r'; i++; break;
                case 't':  result += '\t'; i++; break;
                default:   result += s[i]; break;
            }
        } else {
            result += s[i];
        }
    }
    return result;
}

static std::string jsonGet(const std::string& json, const std::string& key) {
    // Search for the key ensuring it's a proper JSON key (preceded by { or ,)
    std::string search = "\"" + key + "\"";
    size_t pos = 0;
    while (pos < json.size()) {
        pos = json.find(search, pos);
        if (pos == std::string::npos) return "";

        // Verify this is a key (not inside a value) by checking nesting
        // Simple check: find the colon after the key
        size_t colonPos = json.find(':', pos + search.size());
        if (colonPos == std::string::npos) return "";

        // Check there's only whitespace between the closing quote and colon
        bool validKey = true;
        for (size_t i = pos + search.size(); i < colonPos; i++) {
            if (json[i] != ' ' && json[i] != '\t') {
                validKey = false;
                break;
            }
        }

        if (validKey) {
            pos = colonPos + 1;
            break;
        }
        pos += search.size();
    }

    if (pos >= json.size()) return "";

    // Skip whitespace
    while (pos < json.size() && (json[pos] == ' ' || json[pos] == '\t')) pos++;

    if (pos >= json.size()) return "";

    if (json[pos] == '"') {
        pos++;
        std::string raw;
        while (pos < json.size()) {
            if (json[pos] == '\\' && pos + 1 < json.size()) {
                raw += json[pos];
                raw += json[pos + 1];
                pos += 2;
            } else if (json[pos] == '"') {
                break;
            } else {
                raw += json[pos];
                pos++;
            }
        }
        return jsonUnescape(raw);
    }
    auto end = json.find_first_of(",}", pos);
    if (end == std::string::npos) return "";
    std::string val = json.substr(pos, end - pos);
    while (!val.empty() && val.back() == ' ') val.pop_back();
    return val;
}

static void registerRuntimeModules() {
    // File System
    g_modules["fs"] = [](const std::string& method, const std::string& params, BridgeCallback cb) {
        if (method == "readFile") {
            std::string path = jsonGet(params, "path");
            if (!fs::exists(path)) { cb("{\"error\":\"File not found\"}"); return; }
            std::ifstream f(path); std::stringstream buf; buf << f.rdbuf();
            cb("{\"data\":\"" + jsonEscape(buf.str()) + "\"}");
        } else if (method == "writeFile") {
            std::string path = jsonGet(params, "path"), content = jsonGet(params, "content");
            std::ofstream f(path);
            if (!f.is_open()) { cb("{\"error\":\"Cannot write file\"}"); return; }
            f << content; f.close(); cb("{\"success\":true}");
        } else if (method == "exists") {
            cb("{\"exists\":" + std::string(fs::exists(jsonGet(params, "path")) ? "true" : "false") + "}");
        } else if (method == "readDir") {
            std::string path = jsonGet(params, "path");
            if (!fs::exists(path)) { cb("{\"error\":\"Dir not found\"}"); return; }
            std::string entries = "["; bool first = true;
            for (const auto& e : fs::directory_iterator(path)) {
                if (!first) entries += ",";
                entries += "\"" + jsonEscape(e.path().filename().string()) + "\""; first = false;
            }
            cb("{\"entries\":" + entries + "]}");
        }
    };

    // Clipboard
    g_modules["clipboard"] = [](const std::string& method, const std::string& params, BridgeCallback cb) {
        if (method == "read") {
            NSString* text = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
            cb("{\"text\":\"" + jsonEscape(text ? [text UTF8String] : "") + "\"}");
        } else if (method == "write") {
            NSPasteboard* pb = [NSPasteboard generalPasteboard]; [pb clearContents];
            [pb setString:[NSString stringWithUTF8String:jsonGet(params, "text").c_str()] forType:NSPasteboardTypeString];
            cb("{\"success\":true}");
        }
    };

    // Notification
    g_modules["notification"] = [](const std::string& method, const std::string& params, BridgeCallback cb) {
        if (method == "send") {
            UNMutableNotificationContent* content = [[UNMutableNotificationContent alloc] init];
            content.title = [NSString stringWithUTF8String:jsonGet(params, "title").c_str()];
            content.body = [NSString stringWithUTF8String:jsonGet(params, "body").c_str()];
            UNNotificationRequest* req = [UNNotificationRequest requestWithIdentifier:[[NSUUID UUID] UUIDString] content:content trigger:nil];
            UNUserNotificationCenter* center = [UNUserNotificationCenter currentNotificationCenter];
            [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert|UNAuthorizationOptionSound) completionHandler:^(BOOL g, NSError* e){}];
            [center addNotificationRequest:req withCompletionHandler:nil];
            cb("{\"success\":true}");
        }
    };

    // System — version is read from Info.plist at runtime (standalone binary has no PULPY_VERSION macro)
    g_modules["system"] = [](const std::string& method, const std::string& params, BridgeCallback cb) {
        if (method == "platform") cb("{\"platform\":\"macos\"}");
        else if (method == "version") {
            NSString* ver = [[NSBundle mainBundle] infoDictionary][@"CFBundleShortVersionString"] ?: @"0.0.0";
            cb("{\"version\":\"" + jsonEscape([ver UTF8String]) + "\"}");
        }
    };
}

static NSString* getInjectedJS() {
    return @R"JS(
    window.pulpy = (function() {
        let callbackId = 0;
        const callbacks = {};
        window.__pulpy_resolve = function(id, result) {
            if (callbacks[id]) { callbacks[id].resolve(JSON.parse(result)); delete callbacks[id]; }
        };
        window.__pulpy_reject = function(id, error) {
            if (callbacks[id]) { callbacks[id].reject(new Error(error)); delete callbacks[id]; }
        };
        function invoke(module, method, params) {
            return new Promise(function(resolve, reject) {
                const id = String(callbackId++);
                callbacks[id] = { resolve, reject };
                window.webkit.messageHandlers.pulpy.postMessage({ module, method, params: params || {}, callbackId: id });
            });
        }
        return {
            fs: {
                readFile: (path) => invoke('fs', 'readFile', { path }),
                writeFile: (path, content) => invoke('fs', 'writeFile', { path, content }),
                exists: (path) => invoke('fs', 'exists', { path }),
                readDir: (path) => invoke('fs', 'readDir', { path })
            },
            window: {
                setTitle: (title) => invoke('window', 'setTitle', { title }),
                setSize: (w, h) => invoke('window', 'setSize', { width: w, height: h }),
                minimize: () => invoke('window', 'minimize', {}),
                toggleFullscreen: () => invoke('window', 'toggleFullscreen', {})
            },
            notification: { send: (title, body) => invoke('notification', 'send', { title, body }) },
            clipboard: { read: () => invoke('clipboard', 'read', {}), write: (text) => invoke('clipboard', 'write', { text }) },
            system: { platform: () => invoke('system', 'platform', {}), version: () => invoke('system', 'version', {}) }
        };
    })();
    )JS";
}

// ============================================================
// Message Handler
// ============================================================

@interface RuntimeMessageHandler : NSObject <WKScriptMessageHandler>
@property (strong, nonatomic) WKWebView* webView;
@property (strong, nonatomic) NSWindow* window;
@end

@implementation RuntimeMessageHandler

- (void)userContentController:(WKUserContentController*)controller
      didReceiveScriptMessage:(WKScriptMessage*)message {
    NSDictionary* body = message.body;
    NSString* module = body[@"module"];
    NSString* method = body[@"method"];
    NSString* cbId = body[@"callbackId"];

    NSData* paramsData = [NSJSONSerialization dataWithJSONObject:body[@"params"] options:0 error:nil];
    NSString* paramsJson = [[NSString alloc] initWithData:paramsData encoding:NSUTF8StringEncoding];

    std::string modStr = [module UTF8String];
    std::string methStr = [method UTF8String];
    std::string paramStr = [paramsJson UTF8String];

    WKWebView* wv = self.webView;
    NSWindow* win = self.window;

    // Window module (needs NSWindow access)
    if (modStr == "window") {
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([method isEqualToString:@"setTitle"]) [win setTitle:body[@"params"][@"title"]];
            else if ([method isEqualToString:@"setSize"]) {
                NSRect f = [win frame];
                f.size = NSMakeSize([body[@"params"][@"width"] intValue], [body[@"params"][@"height"] intValue]);
                [win setFrame:f display:YES animate:YES];
            }
            else if ([method isEqualToString:@"minimize"]) [win miniaturize:nil];
            else if ([method isEqualToString:@"toggleFullscreen"]) [win toggleFullScreen:nil];

            NSString* js = [NSString stringWithFormat:@"window.__pulpy_resolve('%@', '{\"success\":true}')", cbId];
            [wv evaluateJavaScript:js completionHandler:nil];
        });
        return;
    }

    // Other modules
    auto it = g_modules.find(modStr);
    if (it != g_modules.end()) {
        std::string cbIdStr = [cbId UTF8String];
        it->second(methStr, paramStr, [wv, cbIdStr](const std::string& result) {
            dispatch_async(dispatch_get_main_queue(), ^{
                NSString* r = [NSString stringWithUTF8String:result.c_str()];
                r = [r stringByReplacingOccurrencesOfString:@"'" withString:@"\\'"];
                NSString* js = [NSString stringWithFormat:@"window.__pulpy_resolve('%s', '%@')", cbIdStr.c_str(), r];
                [wv evaluateJavaScript:js completionHandler:nil];
            });
        });
    }
}

@end

// ============================================================
// CORS Proxy — routes cross-origin requests through NSURLSession
// ============================================================

@interface PulpyCORSProxyHandler : NSObject <WKURLSchemeHandler>
@end

@implementation PulpyCORSProxyHandler

- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {
    NSURL *requestURL = urlSchemeTask.request.URL;
    NSURLComponents *components = [NSURLComponents componentsWithURL:requestURL resolvingAgainstBaseURL:NO];

    NSString *targetURLString = nil;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"target"]) {
            targetURLString = item.value;
            break;
        }
    }

    if (!targetURLString) {
        [urlSchemeTask didFailWithError:[NSError errorWithDomain:@"PulpyCORSProxy" code:400
            userInfo:@{NSLocalizedDescriptionKey: @"Missing target URL"}]];
        return;
    }

    // Handle CORS preflight (OPTIONS) immediately
    if ([urlSchemeTask.request.HTTPMethod isEqualToString:@"OPTIONS"]) {
        NSDictionary *corsHeaders = @{
            @"Access-Control-Allow-Origin": @"*",
            @"Access-Control-Allow-Methods": @"GET, POST, PUT, DELETE, PATCH, OPTIONS",
            @"Access-Control-Allow-Headers": @"*",
            @"Access-Control-Max-Age": @"86400",
            @"Content-Length": @"0"
        };
        NSHTTPURLResponse *optionsResponse = [[NSHTTPURLResponse alloc]
            initWithURL:requestURL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:corsHeaders];
        @try {
            [urlSchemeTask didReceiveResponse:optionsResponse];
            [urlSchemeTask didReceiveData:[NSData data]];
            [urlSchemeTask didFinish];
        } @catch (NSException *e) {}
        return;
    }

    NSURL *targetURL = [NSURL URLWithString:targetURLString];
    if (!targetURL) {
        [urlSchemeTask didFailWithError:[NSError errorWithDomain:@"PulpyCORSProxy" code:400
            userInfo:@{NSLocalizedDescriptionKey: @"Invalid target URL"}]];
        return;
    }

    NSMutableURLRequest *proxyRequest = [NSMutableURLRequest requestWithURL:targetURL];
    proxyRequest.HTTPMethod = urlSchemeTask.request.HTTPMethod;
    proxyRequest.HTTPBody = urlSchemeTask.request.HTTPBody;

    NSDictionary *origHeaders = urlSchemeTask.request.allHTTPHeaderFields;
    for (NSString *key in origHeaders) {
        if ([key caseInsensitiveCompare:@"Host"] == NSOrderedSame) continue;
        if ([key caseInsensitiveCompare:@"Origin"] == NSOrderedSame) continue;
        if ([key caseInsensitiveCompare:@"Referer"] == NSOrderedSame) continue;
        [proxyRequest setValue:origHeaders[key] forHTTPHeaderField:key];
    }

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:proxyRequest
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            @try {
                if (error) { [urlSchemeTask didFailWithError:error]; return; }

                NSHTTPURLResponse *httpResp = (NSHTTPURLResponse *)response;
                NSMutableDictionary *headers = [NSMutableDictionary dictionaryWithDictionary:[httpResp allHeaderFields]];
                headers[@"Access-Control-Allow-Origin"] = @"*";
                headers[@"Access-Control-Allow-Methods"] = @"GET, POST, PUT, DELETE, PATCH, OPTIONS";
                headers[@"Access-Control-Allow-Headers"] = @"*";
                headers[@"Access-Control-Expose-Headers"] = @"*";

                NSHTTPURLResponse *corsResponse = [[NSHTTPURLResponse alloc]
                    initWithURL:requestURL
                    statusCode:httpResp.statusCode
                    HTTPVersion:@"HTTP/1.1"
                    headerFields:headers];

                [urlSchemeTask didReceiveResponse:corsResponse];
                if (data) [urlSchemeTask didReceiveData:data];
                [urlSchemeTask didFinish];
            } @catch (NSException *e) {}
        }];
    [task resume];
}

- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {}

@end

// ============================================================
// DevKit Log Console
// ============================================================

@interface DevKitLogConsole : NSObject
@property (strong, nonatomic) NSWindow* window;
@property (strong, nonatomic) NSTextView* textView;
- (void)appendLog:(NSString*)text level:(NSString*)level;
- (void)showWindow;
@end

@implementation DevKitLogConsole

- (instancetype)init {
    self = [super init];
    if (self) {
        NSRect frame = NSMakeRect(0, 0, 700, 500);
        NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
            | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
        _window = [[NSWindow alloc] initWithContentRect:frame styleMask:style
                                                backing:NSBackingStoreBuffered defer:NO];
        [_window setTitle:@"Developer Log Console"];
        [_window center];
        [_window setReleasedWhenClosed:NO];
        [_window setBackgroundColor:[NSColor colorWithRed:0.05 green:0.07 blue:0.09 alpha:1.0]];

        NSScrollView* scrollView = [[NSScrollView alloc] initWithFrame:[[_window contentView] bounds]];
        [scrollView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
        [scrollView setHasVerticalScroller:YES];
        [scrollView setBorderType:NSNoBorder];
        [scrollView setBackgroundColor:[NSColor colorWithRed:0.05 green:0.07 blue:0.09 alpha:1.0]];

        _textView = [[NSTextView alloc] initWithFrame:[[scrollView contentView] bounds]];
        [_textView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
        [_textView setEditable:NO];
        [_textView setSelectable:YES];
        [_textView setFont:[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular]];
        [_textView setBackgroundColor:[NSColor colorWithRed:0.05 green:0.07 blue:0.09 alpha:1.0]];
        [_textView setTextColor:[NSColor whiteColor]];
        [_textView setTextContainerInset:NSMakeSize(8, 8)];

        [scrollView setDocumentView:_textView];
        [_window setContentView:scrollView];
    }
    return self;
}

- (void)appendLog:(NSString*)text level:(NSString*)level {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSColor* color = [NSColor whiteColor];
        NSString* prefix = @"";

        if ([level isEqualToString:@"stdout"]) {
            color = [NSColor colorWithRed:0.25 green:0.73 blue:0.31 alpha:1.0];
            prefix = @"[NODE] ";
        } else if ([level isEqualToString:@"stderr"]) {
            color = [NSColor colorWithRed:0.97 green:0.32 blue:0.29 alpha:1.0];
            prefix = @"[NODE] ";
        } else if ([level isEqualToString:@"warn"]) {
            color = [NSColor colorWithRed:0.98 green:0.65 blue:0.20 alpha:1.0];
            prefix = @"[JS:WARN] ";
        } else if ([level isEqualToString:@"error"]) {
            color = [NSColor colorWithRed:0.97 green:0.32 blue:0.29 alpha:1.0];
            prefix = @"[JS:ERROR] ";
        } else if ([level isEqualToString:@"log"]) {
            color = [NSColor whiteColor];
            prefix = @"[JS:LOG] ";
        } else if ([level isEqualToString:@"info"]) {
            color = [NSColor colorWithRed:0.53 green:0.82 blue:0.97 alpha:1.0];
            prefix = @"[JS:INFO] ";
        } else if ([level isEqualToString:@"net-req"]) {
            color = [NSColor colorWithRed:0.55 green:0.55 blue:0.55 alpha:1.0];
            prefix = @"[NET] ";
        } else if ([level isEqualToString:@"net-ok"]) {
            color = [NSColor colorWithRed:0.25 green:0.73 blue:0.31 alpha:1.0];
            prefix = @"[NET] ";
        } else if ([level isEqualToString:@"net-err"]) {
            color = [NSColor colorWithRed:0.97 green:0.32 blue:0.29 alpha:1.0];
            prefix = @"[NET] ";
        }

        NSDateFormatter* fmt = [[NSDateFormatter alloc] init];
        [fmt setDateFormat:@"HH:mm:ss.SSS"];
        NSString* timestamp = [fmt stringFromDate:[NSDate date]];

        NSString* line = [NSString stringWithFormat:@"%@ %@%@\n", timestamp, prefix, text];

        NSDictionary* attrs = @{
            NSForegroundColorAttributeName: color,
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular]
        };
        NSAttributedString* attrStr = [[NSAttributedString alloc] initWithString:line attributes:attrs];
        [[self.textView textStorage] appendAttributedString:attrStr];

        [self.textView scrollRangeToVisible:NSMakeRange([[self.textView string] length], 0)];
    });
}

- (void)showWindow {
    [self.window makeKeyAndOrderFront:nil];
}

@end

// ============================================================
// DevKit Message Handler (captures console + network from JS)
// ============================================================

static DevKitLogConsole* g_devKitConsole = nil;

@interface DevKitMessageHandler : NSObject <WKScriptMessageHandler>
@end

@implementation DevKitMessageHandler

- (void)userContentController:(WKUserContentController*)controller
      didReceiveScriptMessage:(WKScriptMessage*)message {
    if (!g_devKitConsole) return;
    NSDictionary* body = message.body;
    NSString* text = body[@"text"] ?: @"";
    NSString* level = body[@"level"] ?: @"log";
    [g_devKitConsole appendLog:text level:level];
}

@end

// ============================================================
// Shared WebView configuration helpers
// ============================================================

static NSString* getCORSProxyJS(BOOL isServerMode) {
    if (isServerMode) {
        // Server mode: proxy through same-origin /__pulpy_proxy/ path (handled by Node.js middleware)
        return @R"JS(
        (function() {
            var origFetch = window.fetch;
            window.fetch = function(input, init) {
                var url;
                if (typeof input === 'string') url = input;
                else if (input && input.url) url = input.url;
                else url = String(input);
                try {
                    var u = new URL(url, window.location.href);
                    if (u.origin !== window.location.origin && u.protocol.indexOf('http') === 0) {
                        var proxyUrl = '/__pulpy_proxy/' + encodeURIComponent(u.href);
                        console.log('[Pulpy CORS] Proxying fetch: ' + u.href);
                        var proxyInit = init ? Object.assign({}, init) : {};
                        if (typeof input !== 'string' && input instanceof Request) {
                            return origFetch.call(this, new Request(proxyUrl, {
                                method: input.method, headers: input.headers,
                                body: input.body, redirect: input.redirect
                            }), proxyInit);
                        }
                        return origFetch.call(this, proxyUrl, proxyInit);
                    }
                } catch(e) { console.log('[Pulpy CORS] Error: ' + e.message); }
                return origFetch.apply(this, arguments);
            };
            var origXHROpen = XMLHttpRequest.prototype.open;
            XMLHttpRequest.prototype.open = function(method, url) {
                try {
                    var u = new URL(url, window.location.href);
                    if (u.origin !== window.location.origin && u.protocol.indexOf('http') === 0) {
                        var proxyUrl = '/__pulpy_proxy/' + encodeURIComponent(u.href);
                        console.log('[Pulpy CORS] Proxying XHR: ' + u.href);
                        arguments[1] = proxyUrl;
                    }
                } catch(e) {}
                return origXHROpen.apply(this, arguments);
            };
        })();
        )JS";
    } else {
        // Static mode: proxy through pulpy-cors:// custom scheme (handled by NSURLSession)
        return @R"JS(
        (function() {
            var origFetch = window.fetch;
            window.fetch = function(input, init) {
                var url;
                if (typeof input === 'string') url = input;
                else if (input && input.url) url = input.url;
                else url = String(input);
                try {
                    var u = new URL(url, window.location.href);
                    if (u.origin !== window.location.origin && u.protocol.indexOf('http') === 0) {
                        var proxyUrl = 'pulpy-cors://proxy?target=' + encodeURIComponent(u.href);
                        console.log('[Pulpy CORS] Proxying fetch: ' + u.href);
                        var proxyInit = init ? Object.assign({}, init) : {};
                        if (typeof input !== 'string' && input instanceof Request) {
                            return origFetch.call(this, new Request(proxyUrl, {
                                method: input.method, headers: input.headers,
                                body: input.body, redirect: input.redirect
                            }), proxyInit);
                        }
                        return origFetch.call(this, proxyUrl, proxyInit);
                    }
                } catch(e) { console.log('[Pulpy CORS] Error: ' + e.message); }
                return origFetch.apply(this, arguments);
            };
            var origXHROpen = XMLHttpRequest.prototype.open;
            XMLHttpRequest.prototype.open = function(method, url) {
                try {
                    var u = new URL(url, window.location.href);
                    if (u.origin !== window.location.origin && u.protocol.indexOf('http') === 0) {
                        var proxyUrl = 'pulpy-cors://proxy?target=' + encodeURIComponent(u.href);
                        console.log('[Pulpy CORS] Proxying XHR: ' + u.href);
                        arguments[1] = proxyUrl;
                    }
                } catch(e) {}
                return origXHROpen.apply(this, arguments);
            };
        })();
        )JS";
    }
}

static NSString* getDevKitConsoleOverrideJS() {
    return @R"JS(
    (function() {
        var dk = window.webkit.messageHandlers.pulpyDevKit;
        function dkSend(level, text) {
            try { dk.postMessage({ text: text, level: level }); } catch(e) {}
        }
        var origLog = console.log;
        var origWarn = console.warn;
        var origError = console.error;
        var origInfo = console.info;
        function fmtArgs(args) {
            return Array.prototype.slice.call(args).map(function(a) {
                if (typeof a === 'object') { try { return JSON.stringify(a); } catch(e) { return String(a); } }
                return String(a);
            }).join(' ');
        }
        console.log = function() { dkSend('log', fmtArgs(arguments)); origLog.apply(console, arguments); };
        console.warn = function() { dkSend('warn', fmtArgs(arguments)); origWarn.apply(console, arguments); };
        console.error = function() { dkSend('error', fmtArgs(arguments)); origError.apply(console, arguments); };
        console.info = function() { dkSend('info', fmtArgs(arguments)); origInfo.apply(console, arguments); };
        var origFetch = window.fetch;
        window.fetch = function(input, init) {
            var method = (init && init.method) ? init.method.toUpperCase() : 'GET';
            var url = (typeof input === 'string') ? input : (input && input.url ? input.url : String(input));
            dkSend('net-req', method + ' ' + url);
            return origFetch.apply(this, arguments).then(function(response) {
                var level = (response.ok) ? 'net-ok' : 'net-err';
                var msg = response.status + ' ' + method + ' ' + url;
                if (!response.ok) {
                    response.clone().text().then(function(body) {
                        var preview = body.substring(0, 300);
                        dkSend('net-err', msg + ' | ' + preview);
                    }).catch(function() { dkSend(level, msg); });
                } else {
                    dkSend(level, msg);
                }
                return response;
            }).catch(function(err) {
                dkSend('net-err', 'FAILED ' + method + ' ' + url + ' | ' + err.message);
                throw err;
            });
        };
        var OrigXHR = window.XMLHttpRequest;
        window.XMLHttpRequest = function() {
            var xhr = new OrigXHR();
            var _method = 'GET', _url = '';
            var origOpen = xhr.open;
            xhr.open = function(method, url) {
                _method = method.toUpperCase();
                _url = url;
                dkSend('net-req', _method + ' ' + _url);
                return origOpen.apply(xhr, arguments);
            };
            xhr.addEventListener('load', function() {
                var level = (xhr.status >= 200 && xhr.status < 400) ? 'net-ok' : 'net-err';
                var msg = xhr.status + ' ' + _method + ' ' + _url;
                if (level === 'net-err') {
                    var preview = (xhr.responseText || '').substring(0, 300);
                    dkSend('net-err', msg + ' | ' + preview);
                } else { dkSend(level, msg); }
            });
            xhr.addEventListener('error', function() {
                dkSend('net-err', 'FAILED ' + _method + ' ' + _url + ' | Network Error');
            });
            return xhr;
        };
    })();
    )JS";
}

// ============================================================
// Unified App Delegate
// ============================================================

@interface PulpyAppDelegate : NSObject <NSApplicationDelegate>
@property (strong, nonatomic) NSWindow* window;
@property (strong, nonatomic) WKWebView* webView;
@property (assign) BOOL isServerMode;
@property (assign) BOOL devKitEnabled;
// Server mode properties
@property (strong, nonatomic) NSTask* nodeTask;
@property (assign) int serverPort;
@property (strong, nonatomic) NSPipe* stdoutPipe;
@property (strong, nonatomic) NSPipe* stderrPipe;
@end

@implementation PulpyAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification*)notification {
    registerRuntimeModules();

    NSDictionary* info = [[NSBundle mainBundle] infoDictionary];
    NSString* appName = info[@"CFBundleName"] ?: @"Pulpy App";
    int width = [info[@"PulpyWindowWidth"] intValue] ?: 1200;
    int height = [info[@"PulpyWindowHeight"] intValue] ?: 800;
    BOOL resizable = [info[@"PulpyWindowResizable"] boolValue];
    BOOL fullscreen = [info[@"PulpyWindowFullscreen"] boolValue];
    self.devKitEnabled = [info[@"PulpyDevKit"] boolValue];

    // Determine mode from Info.plist
    NSString* packMode = info[@"PulpyPackMode"] ?: @"Static";
    self.isServerMode = [packMode isEqualToString:@"Server"];

    if (self.isServerMode) {
        self.serverPort = [info[@"PulpyServerPort"] intValue] ?: 3000;
    }

    if (fullscreen) resizable = YES;

    NSRect frame = NSMakeRect(0, 0, width, height);
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable;
    if (resizable) style |= NSWindowStyleMaskResizable;

    self.window = [[NSWindow alloc] initWithContentRect:frame styleMask:style backing:NSBackingStoreBuffered defer:NO];
    [self.window setTitle:appName];
    [self.window center];

    if (fullscreen) {
        [self.window toggleFullScreen:nil];
    }

    // Setup DevKit console if enabled
    if (self.devKitEnabled) {
        g_devKitConsole = [[DevKitLogConsole alloc] init];
    }

    // Setup message handler
    RuntimeMessageHandler* handler = [[RuntimeMessageHandler alloc] init];
    handler.window = self.window;

    // WebView with bridge
    WKWebViewConfiguration* config = [[WKWebViewConfiguration alloc] init];

    // Register CORS proxy scheme handler (used in static mode)
    PulpyCORSProxyHandler* corsProxy = [[PulpyCORSProxyHandler alloc] init];
    [config setURLSchemeHandler:corsProxy forURLScheme:@"pulpy-cors"];

    [config.userContentController addScriptMessageHandler:handler name:@"pulpy"];

    if (self.devKitEnabled) {
        DevKitMessageHandler* devKitHandler = [[DevKitMessageHandler alloc] init];
        [config.userContentController addScriptMessageHandler:devKitHandler name:@"pulpyDevKit"];
    }

    WKUserScript* script = [[WKUserScript alloc] initWithSource:getInjectedJS()
        injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES];
    [config.userContentController addUserScript:script];

    // CORS proxy JS
    WKUserScript* corsScript = [[WKUserScript alloc] initWithSource:getCORSProxyJS(self.isServerMode)
        injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO];
    [config.userContentController addUserScript:corsScript];

    // DevKit console override
    if (self.devKitEnabled) {
        WKUserScript* devKitScript = [[WKUserScript alloc] initWithSource:getDevKitConsoleOverrideJS()
            injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO];
        [config.userContentController addUserScript:devKitScript];
    }

    self.webView = [[WKWebView alloc] initWithFrame:frame configuration:config];
    handler.webView = self.webView;

    if (self.isServerMode) {
        // Server mode: show loading splash, start Node.js, poll for readiness
        NSString* loadingHTML = [NSString stringWithFormat:@R"HTML(
        <!DOCTYPE html>
        <html>
        <head><style>
            body { background: #0d1117; color: #e6edf3; font-family: -apple-system, sans-serif;
                   display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }
            .loader { text-align: center; }
            .spinner { width: 40px; height: 40px; border: 3px solid #30363d; border-top-color: #f97316;
                       border-radius: 50%%; animation: spin 0.8s linear infinite; margin: 0 auto 16px; }
            @keyframes spin { to { transform: rotate(360deg); } }
            p { color: #8b949e; font-size: 14px; }
        </style></head>
        <body><div class="loader"><div class="spinner"></div><p>Starting server...</p></div></body>
        </html>
        )HTML"];
        [self.webView loadHTMLString:loadingHTML baseURL:nil];

        NSString* serverEntry = info[@"PulpyServerEntry"] ?: @"server.js";
        [self startNodeServer:serverEntry];
        [self pollServerReadiness];
    } else {
        // Static mode: load index.html from Resources
        NSString* resourcePath = [[NSBundle mainBundle] resourcePath];
        NSString* htmlPath = [resourcePath stringByAppendingPathComponent:@"index.html"];
        NSURL* fileURL = [NSURL fileURLWithPath:htmlPath];
        [self.webView loadFileURL:fileURL allowingReadAccessToURL:[NSURL fileURLWithPath:resourcePath]];
    }

    [self.window setContentView:self.webView];
    [self.window makeKeyAndOrderFront:nil];
}

// ============================================================
// Server Mode: Node.js management
// ============================================================

- (void)startNodeServer:(NSString*)serverEntry {
    NSString* resourcePath = [[NSBundle mainBundle] resourcePath];
    NSString* nodePath = [resourcePath stringByAppendingPathComponent:@"node"];
    NSString* serverDir = [resourcePath stringByAppendingPathComponent:@"server"];
    NSString* serverScript = [serverDir stringByAppendingPathComponent:serverEntry];

    self.nodeTask = [[NSTask alloc] init];
    [self.nodeTask setExecutableURL:[NSURL fileURLWithPath:nodePath]];

    // Load CORS proxy middleware before the server script
    NSString* proxyModule = [serverDir stringByAppendingPathComponent:@"__pulpy_proxy.js"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:proxyModule]) {
        [self.nodeTask setArguments:@[@"--require", proxyModule, serverScript]];
    } else {
        [self.nodeTask setArguments:@[serverScript]];
    }

    // Set PORT environment variable
    NSMutableDictionary* env = [[[NSProcessInfo processInfo] environment] mutableCopy];
    env[@"PORT"] = [NSString stringWithFormat:@"%d", self.serverPort];
    env[@"NODE_ENV"] = @"production";

    // Load .env file from Resources if it exists
    NSString* envFilePath = [resourcePath stringByAppendingPathComponent:@".env"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:envFilePath]) {
        NSString* envContent = [NSString stringWithContentsOfFile:envFilePath encoding:NSUTF8StringEncoding error:nil];
        if (envContent) {
            NSArray* lines = [envContent componentsSeparatedByString:@"\n"];
            for (NSString* line in lines) {
                NSString* trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if ([trimmed length] == 0 || [trimmed hasPrefix:@"#"]) continue;
                NSRange eqRange = [trimmed rangeOfString:@"="];
                if (eqRange.location == NSNotFound) continue;
                NSString* key = [[trimmed substringToIndex:eqRange.location]
                    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                NSString* value = [[trimmed substringFromIndex:eqRange.location + 1]
                    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if ([value length] >= 2) {
                    unichar first = [value characterAtIndex:0];
                    unichar last = [value characterAtIndex:[value length] - 1];
                    if ((first == '"' && last == '"') || (first == '\'' && last == '\'')) {
                        value = [value substringWithRange:NSMakeRange(1, [value length] - 2)];
                    }
                }
                if ([key length] > 0) {
                    env[key] = value;
                }
            }
            NSLog(@"[Pulpy] Loaded .env file from Resources");
        }
    }

    [self.nodeTask setEnvironment:env];
    [self.nodeTask setCurrentDirectoryURL:[NSURL fileURLWithPath:serverDir]];

    self.stdoutPipe = [NSPipe pipe];
    self.stderrPipe = [NSPipe pipe];
    [self.nodeTask setStandardOutput:self.stdoutPipe];
    [self.nodeTask setStandardError:self.stderrPipe];

    // Set up pipe reading for DevKit
    if (self.devKitEnabled && g_devKitConsole) {
        self.stdoutPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle* handle) {
            NSData* data = [handle availableData];
            if (data.length > 0) {
                NSString* output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                if (output) {
                    NSArray* lines = [output componentsSeparatedByString:@"\n"];
                    for (NSString* line in lines) {
                        if ([line length] > 0) {
                            [g_devKitConsole appendLog:line level:@"stdout"];
                        }
                    }
                }
            }
        };

        self.stderrPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle* handle) {
            NSData* data = [handle availableData];
            if (data.length > 0) {
                NSString* output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                if (output) {
                    NSArray* lines = [output componentsSeparatedByString:@"\n"];
                    for (NSString* line in lines) {
                        if ([line length] > 0) {
                            [g_devKitConsole appendLog:line level:@"stderr"];
                        }
                    }
                }
            }
        };
    }

    NSError* error = nil;
    [self.nodeTask launchAndReturnError:&error];
    if (error) {
        NSLog(@"[Pulpy] Failed to start Node.js: %@", error.localizedDescription);
    } else {
        NSLog(@"[Pulpy] Node.js server started on port %d", self.serverPort);
    }
}

- (void)pollServerReadiness {
    __weak PulpyAppDelegate* weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
        PulpyAppDelegate* strongSelf = weakSelf;
        if (!strongSelf) return;

        NSString* urlStr = [NSString stringWithFormat:@"http://127.0.0.1:%d", strongSelf.serverPort];
        NSURL* url = [NSURL URLWithString:urlStr];
        NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:url];
        [request setTimeoutInterval:1.0];

        NSURLSessionDataTask* task = [[NSURLSession sharedSession]
            dataTaskWithRequest:request
            completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (error) {
                        [strongSelf pollServerReadiness];
                    } else {
                        NSLog(@"[Pulpy] Server ready, loading app...");
                        NSURL* appURL = [NSURL URLWithString:
                            [NSString stringWithFormat:@"http://127.0.0.1:%d", strongSelf.serverPort]];
                        NSURLRequest* appRequest = [NSURLRequest requestWithURL:appURL];
                        [strongSelf.webView loadRequest:appRequest];
                    }
                });
            }];
        [task resume];
    });
}

// ============================================================
// Common
// ============================================================

- (void)showLogConsole:(id)sender {
    if (g_devKitConsole) {
        [g_devKitConsole showWindow];
    }
}

- (void)applicationWillTerminate:(NSNotification*)notification {
    // Clean up server mode resources
    if (self.stdoutPipe) {
        self.stdoutPipe.fileHandleForReading.readabilityHandler = nil;
    }
    if (self.stderrPipe) {
        self.stderrPipe.fileHandleForReading.readabilityHandler = nil;
    }
    if (self.nodeTask && [self.nodeTask isRunning]) {
        NSLog(@"[Pulpy] Terminating Node.js server...");
        [self.nodeTask terminate];
        [self.nodeTask waitUntilExit];
    }
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender { return YES; }

@end

// ============================================================
// Main
// ============================================================

int main(int argc, const char* argv[]) {
    @autoreleasepool {
        NSApplication* app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];

        NSMenu* menubar = [[NSMenu alloc] init];
        NSMenuItem* appMenuItem = [[NSMenuItem alloc] init];
        [menubar addItem:appMenuItem];
        [app setMainMenu:menubar];

        NSMenu* appMenu = [[NSMenu alloc] init];
        NSDictionary* info = [[NSBundle mainBundle] infoDictionary];
        NSString* appName = info[@"CFBundleName"] ?: @"Pulpy App";
        [appMenu addItemWithTitle:[@"Quit " stringByAppendingString:appName] action:@selector(terminate:) keyEquivalent:@"q"];
        [appMenuItem setSubmenu:appMenu];

        // Edit menu
        NSMenuItem* editMenuItem = [[NSMenuItem alloc] init];
        [menubar addItem:editMenuItem];
        NSMenu* editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
        [editMenu addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
        [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
        [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
        [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
        [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
        [editMenuItem setSubmenu:editMenu];

        // Developer menu (conditional on PulpyDevKit)
        BOOL devKitEnabled = [info[@"PulpyDevKit"] boolValue];
        if (devKitEnabled) {
            NSMenuItem* devMenuItem = [[NSMenuItem alloc] init];
            [menubar addItem:devMenuItem];
            NSMenu* devMenu = [[NSMenu alloc] initWithTitle:@"Developer"];
            NSMenuItem* logItem = [devMenu addItemWithTitle:@"Show Log Console"
                                                     action:@selector(showLogConsole:)
                                              keyEquivalent:@"L"];
            [logItem setKeyEquivalentModifierMask:NSEventModifierFlagCommand | NSEventModifierFlagShift];
            [devMenuItem setSubmenu:devMenu];
        }

        PulpyAppDelegate* delegate = [[PulpyAppDelegate alloc] init];
        [app setDelegate:delegate];
        [app activateIgnoringOtherApps:YES];
        [app run];
    }
    return 0;
}
