#ifdef __APPLE__

#import <Cocoa/Cocoa.h>
#import <UserNotifications/UserNotifications.h>
#include "native_modules.h"
#include "pulpy/packager.h"
#include "pulpy/config.h"
#include "pulpy/version.h"
#include "core/detector.h"
#include "core/utils.h"
#include <filesystem>
#include <fstream>
#include <sstream>
#include <mach-o/dyld.h>
#include <dispatch/dispatch.h>
#include <set>
#include <mutex>

namespace fs = std::filesystem;

namespace pulpy {

// File-level JS evaluator for progress streaming from background threads
static std::function<void(const std::string&)> s_evaluateJS;

// Tracks paths explicitly selected by the user via dialog (openFolder/openFile)
static std::set<std::string> s_userSelectedPaths;
static std::mutex s_pathsMutex;

static void addUserSelectedPath(const std::string& path) {
    std::lock_guard<std::mutex> lock(s_pathsMutex);
    s_userSelectedPaths.insert(path);
}

// Allowlist-based path validation: only allows paths within the app bundle's
// Resources directory or within a directory the user explicitly selected via dialog.
static std::string validateFsPath(const std::string& path) {
    if (path.empty()) return "";
    try {
        std::string normalized = fs::weakly_canonical(fs::path(path)).string();

        // 1) Allow paths inside the app bundle's Resources directory
        NSString* resourcePath = [[NSBundle mainBundle] resourcePath];
        if (resourcePath) {
            std::string resRoot = [resourcePath UTF8String];
            if (normalized == resRoot ||
                (normalized.size() > resRoot.size() &&
                 normalized[resRoot.size()] == '/' &&
                 normalized.compare(0, resRoot.size(), resRoot) == 0)) {
                return normalized;
            }
        }

        // 2) Allow paths inside user-selected directories
        {
            std::lock_guard<std::mutex> lock(s_pathsMutex);
            for (const auto& allowed : s_userSelectedPaths) {
                if (normalized == allowed ||
                    (normalized.size() > allowed.size() &&
                     normalized[allowed.size()] == '/' &&
                     normalized.compare(0, allowed.size(), allowed) == 0)) {
                    return normalized;
                }
            }
        }
    } catch (...) {}
    return "";
}

void setJSEvaluator(std::function<void(const std::string&)> evaluator) {
    s_evaluateJS = evaluator;
}

static std::string jsonEscape(const std::string& s) {
    std::string result;
    for (char c : s) {
        switch (c) {
            case '"':  result += "\\\""; break;
            case '\\': result += "\\\\"; break;
            case '\n': result += "\\n"; break;
            case '\r': result += "\\r"; break;
            case '\t': result += "\\t"; break;
            default:   result += c;
        }
    }
    return result;
}

// Unescape JSON string value (handles \/ \" \\ \n \r \t)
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

// Simple JSON value extractor (for flat objects) with proper key matching
static std::string jsonGet(const std::string& json, const std::string& key) {
    std::string search = "\"" + key + "\"";
    size_t pos = 0;
    while (pos < json.size()) {
        pos = json.find(search, pos);
        if (pos == std::string::npos) return "";

        // Verify this is a key by checking for colon after it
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
        // String value — find closing quote (skip escaped quotes)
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
    } else {
        // Number or other value
        auto end = json.find_first_of(",}", pos);
        if (end == std::string::npos) return "";
        std::string val = json.substr(pos, end - pos);
        // Trim whitespace
        while (!val.empty() && val.back() == ' ') val.pop_back();
        return val;
    }
}

// Helper to escape for JS single-quote strings
static std::string jsEscapeSingle(const std::string& s) {
    std::string out;
    for (char c : s) {
        if (c == '\'') out += "\\'";
        else if (c == '\\') out += "\\\\";
        else if (c == '\n') out += "\\n";
        else if (c == '\r') out += "\\r";
        else out += c;
    }
    return out;
}

void registerNativeModules(Bridge& bridge) {

    // --- File System Module ---
    bridge.registerModule("fs", [](const std::string& method, const std::string& params,
                                    BridgeCallback callback) {
        if (method == "readFile") {
            std::string path = jsonGet(params, "path");
            std::string safePath = validateFsPath(path);
            if (safePath.empty() || !fs::exists(safePath)) {
                callback("{\"error\": \"File not found: " + jsonEscape(path) + "\"}");
                return;
            }
            std::ifstream file(safePath);
            std::stringstream buf;
            buf << file.rdbuf();
            callback("{\"data\": \"" + jsonEscape(buf.str()) + "\"}");
        }
        else if (method == "writeFile") {
            std::string path = jsonGet(params, "path");
            std::string safePath = validateFsPath(path);
            if (safePath.empty()) {
                callback("{\"error\": \"Access denied: " + jsonEscape(path) + "\"}");
                return;
            }
            std::string content = jsonGet(params, "content");
            std::ofstream file(safePath);
            if (!file.is_open()) {
                callback("{\"error\": \"Cannot write to: " + jsonEscape(path) + "\"}");
                return;
            }
            file << content;
            file.close();
            callback("{\"success\": true}");
        }
        else if (method == "exists") {
            std::string path = jsonGet(params, "path");
            std::string safePath = validateFsPath(path);
            if (safePath.empty()) {
                callback("{\"exists\": false}");
                return;
            }
            bool exists = fs::exists(safePath);
            callback("{\"exists\": " + std::string(exists ? "true" : "false") + "}");
        }
        else if (method == "readDir") {
            std::string path = jsonGet(params, "path");
            std::string safePath = validateFsPath(path);
            if (safePath.empty() || !fs::exists(safePath)) {
                callback("{\"error\": \"Directory not found\"}");
                return;
            }
            std::string entries = "[";
            bool first = true;
            for (const auto& entry : fs::directory_iterator(safePath)) {
                if (!first) entries += ",";
                entries += "\"" + jsonEscape(entry.path().filename().string()) + "\"";
                first = false;
            }
            entries += "]";
            callback("{\"entries\": " + entries + "}");
        }
        else {
            callback("{\"error\": \"Unknown fs method: " + method + "\"}");
        }
    });

    // --- Clipboard Module ---
    bridge.registerModule("clipboard", [](const std::string& method, const std::string& params,
                                           BridgeCallback callback) {
        if (method == "read") {
            NSPasteboard* pb = [NSPasteboard generalPasteboard];
            NSString* text = [pb stringForType:NSPasteboardTypeString];
            std::string result = text ? [text UTF8String] : "";
            callback("{\"text\": \"" + jsonEscape(result) + "\"}");
        }
        else if (method == "write") {
            std::string text = jsonGet(params, "text");
            NSPasteboard* pb = [NSPasteboard generalPasteboard];
            [pb clearContents];
            [pb setString:[NSString stringWithUTF8String:text.c_str()]
                  forType:NSPasteboardTypeString];
            callback("{\"success\": true}");
        }
        else {
            callback("{\"error\": \"Unknown clipboard method: " + method + "\"}");
        }
    });

    // --- Notification Module ---
    bridge.registerModule("notification", [](const std::string& method, const std::string& params,
                                              BridgeCallback callback) {
        if (method == "send") {
            std::string title = jsonGet(params, "title");
            std::string body = jsonGet(params, "body");

            NSString* bundleId = [[NSBundle mainBundle] bundleIdentifier];
            if (bundleId == nil) {
                callback("{\"success\": true, \"note\": \"Notifications require packaged .app\"}");
                return;
            }

            @try {
                UNMutableNotificationContent* content = [[UNMutableNotificationContent alloc] init];
                content.title = [NSString stringWithUTF8String:title.c_str()];
                content.body = [NSString stringWithUTF8String:body.c_str()];

                UNNotificationRequest* request = [UNNotificationRequest
                    requestWithIdentifier:[[NSUUID UUID] UUIDString]
                    content:content
                    trigger:nil];

                UNUserNotificationCenter* center = [UNUserNotificationCenter currentNotificationCenter];
                [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound)
                    completionHandler:^(BOOL granted, NSError* error) {}];
                [center addNotificationRequest:request withCompletionHandler:nil];

                callback("{\"success\": true}");
            } @catch (NSException* e) {
                callback("{\"success\": true, \"note\": \"Notifications require packaged .app\"}");
            }
        }
        else {
            callback("{\"error\": \"Unknown notification method: " + method + "\"}");
        }
    });

    // --- System Module ---
    bridge.registerModule("system", [](const std::string& method, const std::string& params,
                                        BridgeCallback callback) {
        if (method == "platform") {
            #if defined(__APPLE__)
                callback("{\"platform\": \"macos\"}");
            #elif defined(_WIN32)
                callback("{\"platform\": \"windows\"}");
            #elif defined(__linux__)
                callback("{\"platform\": \"linux\"}");
            #else
                callback("{\"platform\": \"unknown\"}");
            #endif
        }
        else if (method == "version") {
            callback("{\"version\": \"" PULPY_VERSION "\"}");
        }
        else {
            callback("{\"error\": \"Unknown system method: " + method + "\"}");
        }
    });

    // --- Dialog Module ---
    bridge.registerModule("dialog", [](const std::string& method, const std::string& params,
                                        BridgeCallback callback) {
        if (method == "openFolder") {
            NSOpenPanel* panel = [NSOpenPanel openPanel];
            [panel setCanChooseDirectories:YES];
            [panel setCanChooseFiles:NO];
            [panel setAllowsMultipleSelection:NO];
            [panel setShowsHiddenFiles:YES];
            [panel setMessage:@"Select your web app build directory"];

            if ([panel runModal] == NSModalResponseOK) {
                NSString* path = [[panel URL] path];
                std::string pathStr = [path UTF8String];
                addUserSelectedPath(pathStr);
                callback("{\"path\": \"" + jsonEscape(pathStr) + "\"}");
            } else {
                callback("{\"path\": \"\"}");
            }
        }
        else if (method == "openFile") {
            NSOpenPanel* panel = [NSOpenPanel openPanel];
            [panel setCanChooseDirectories:NO];
            [panel setCanChooseFiles:YES];
            [panel setAllowsMultipleSelection:NO];
            #pragma clang diagnostic push
            #pragma clang diagnostic ignored "-Wdeprecated-declarations"
            [panel setAllowedFileTypes:@[@"png", @"ico", @"icns", @"jpg", @"jpeg"]];
            #pragma clang diagnostic pop
            [panel setMessage:@"Select an icon file"];

            if ([panel runModal] == NSModalResponseOK) {
                NSString* path = [[panel URL] path];
                std::string pathStr = [path UTF8String];
                addUserSelectedPath(pathStr);
                callback("{\"path\": \"" + jsonEscape(pathStr) + "\"}");
            } else {
                callback("{\"path\": \"\"}");
            }
        }
        else {
            callback("{\"error\": \"Unknown dialog method: " + method + "\"}");
        }
    });

    // --- Pack Module (for UI) ---
    bridge.registerModule("pack", [](const std::string& method, const std::string& params,
                                      BridgeCallback callback) {
        if (method == "validate") {
            std::string projectRoot = jsonGet(params, "projectRoot");
            std::string bundlerStr = jsonGet(params, "bundler");

            if (projectRoot.empty()) {
                callback("{\"error\": \"projectRoot is required\"}");
                return;
            }

            Bundler bundler = stringToBundler(bundlerStr);
            auto validation = Detector::validateProjectRoot(projectRoot, bundler);

            // Build JSON response
            std::string json = "{\"allPassed\": " + std::string(validation.allPassed ? "true" : "false")
                + ", \"buildDir\": \"" + jsonEscape(validation.buildDir) + "\""
                + ", \"checks\": [";

            for (size_t i = 0; i < validation.checks.size(); i++) {
                if (i > 0) json += ",";
                const auto& c = validation.checks[i];
                json += "{\"id\": \"" + jsonEscape(c.id) + "\""
                    + ", \"label\": \"" + jsonEscape(c.label) + "\""
                    + ", \"passed\": " + (c.passed ? "true" : "false")
                    + ", \"fixAction\": \"" + jsonEscape(c.fixAction) + "\""
                    + ", \"fixLabel\": \"" + jsonEscape(c.fixLabel) + "\"}";
            }
            json += "]}";
            callback(json);
        }
        else if (method == "runCommand") {
            std::string projectRoot = jsonGet(params, "projectRoot");
            std::string command = jsonGet(params, "command");

            if (projectRoot.empty() || command.empty()) {
                callback("{\"success\": false, \"error\": \"projectRoot and command are required\"}");
                return;
            }

            std::string cmd;
            if (command == "npm_install") {
                cmd = "cd " + shellEscape(projectRoot) + " && npm install";
            } else if (command == "npm_run_build") {
                cmd = "cd " + shellEscape(projectRoot) + " && npm run build";
            } else {
                callback("{\"success\": false, \"error\": \"Unknown command: " + jsonEscape(command) + "\"}");
                return;
            }

            int result = std::system(cmd.c_str());
            callback("{\"success\": " + std::string(result == 0 ? "true" : "false") + "}");
        }
        else if (method == "detectMetadata") {
            std::string projectRoot = jsonGet(params, "projectRoot");
            if (projectRoot.empty() || validateFsPath(projectRoot).empty()) {
                callback("{\"error\": \"projectRoot is required or access denied\"}");
                return;
            }

            auto meta = Detector::detectMetadata(projectRoot);
            std::string json = "{\"name\": \"" + jsonEscape(meta.name) + "\""
                + ", \"version\": \"" + jsonEscape(meta.version) + "\""
                + ", \"description\": \"" + jsonEscape(meta.description) + "\""
                + ", \"iconPath\": \"" + jsonEscape(meta.iconPath) + "\"}";
            callback(json);
        }
        else if (method == "detectEnv") {
            std::string projectRoot = jsonGet(params, "projectRoot");
            if (projectRoot.empty() || validateFsPath(projectRoot).empty()) {
                callback("{\"found\": false, \"entries\": []}");
                return;
            }

            std::string envPath = projectRoot + "/.env";
            if (!fs::exists(envPath)) {
                callback("{\"found\": false, \"entries\": []}");
                return;
            }

            auto envVars = parseEnvFile(envPath);
            std::string entries = "[";
            bool first = true;
            for (const auto& kv : envVars) {
                if (!first) entries += ",";
                entries += "{\"key\": \"" + jsonEscape(kv.first) + "\", \"value\": \"" + jsonEscape(kv.second) + "\"}";
                first = false;
            }
            entries += "]";
            callback("{\"found\": true, \"entries\": " + entries + "}");
        }
        else if (method == "getHistory") {
            auto history = getBuildHistory();
            std::string json = "{\"entries\": [";
            for (size_t i = 0; i < history.size(); i++) {
                if (i > 0) json += ",";
                json += "{\"name\": \"" + jsonEscape(history[i].appName) + "\""
                    + ", \"buildDir\": \"" + jsonEscape(history[i].buildDir) + "\""
                    + ", \"timestamp\": \"" + jsonEscape(history[i].timestamp) + "\""
                    + ", \"appPath\": \"" + jsonEscape(history[i].appPath) + "\""
                    + ", \"dmgPath\": \"" + jsonEscape(history[i].dmgPath) + "\"}";
            }
            json += "]}";
            callback(json);
        }
        else if (method == "openInFinder") {
            std::string path = jsonGet(params, "path");
            if (path.empty() || validateFsPath(path).empty()) {
                callback("{\"success\": false, \"error\": \"path is required or access denied\"}");
                return;
            }
            NSString* nsPath = [NSString stringWithUTF8String:path.c_str()];
            [[NSWorkspace sharedWorkspace] selectFile:nsPath inFileViewerRootedAtPath:@""];
            callback("{\"success\": true}");
        }
        else if (method == "run") {
            std::string inputPath = jsonGet(params, "inputPath");
            std::string name = jsonGet(params, "name");
            std::string version = jsonGet(params, "version");
            std::string widthStr = jsonGet(params, "width");
            std::string heightStr = jsonGet(params, "height");
            std::string frameworkStr = jsonGet(params, "framework");
            std::string bundlerStr = jsonGet(params, "bundler");
            std::string modeStr = jsonGet(params, "mode");
            std::string platformsStr = jsonGet(params, "platforms");
            std::string fullscreenStr = jsonGet(params, "fullscreen");
            std::string outputDir = jsonGet(params, "outputDir");
            std::string iconPath = jsonGet(params, "iconPath");
            std::string envVarsStr = jsonGet(params, "envVars");

            // Validate input path
            if (!fs::exists(inputPath)) {
                callback("{\"success\": false, \"error\": \"Input path not found\"}");
                return;
            }

            // Build AppConfig from wizard params
            AppConfig config;
            config.name = name.empty() ? "My App" : name;
            config.version = version.empty() ? "1.0.0" : version;

            if (!widthStr.empty()) {
                try { config.window.width = std::stoi(widthStr); } catch (...) {}
            }
            if (!heightStr.empty()) {
                try { config.window.height = std::stoi(heightStr); } catch (...) {}
            }

            if (!frameworkStr.empty()) {
                config.framework = stringToFramework(frameworkStr);
            }
            if (!bundlerStr.empty()) {
                config.bundler = stringToBundler(bundlerStr);
            }

            // Set mode from bundler or explicit mode
            config.mode = bundlerToMode(config.bundler);
            if (modeStr == "server") {
                config.mode = PackMode::Server;
            }

            // Fullscreen
            config.fullscreen = (fullscreenStr == "true");

            // DevKit
            std::string devKitStr = jsonGet(params, "devKit");
            config.devKitEnabled = (devKitStr == "true");

            // Output directory
            config.outputDir = outputDir;

            // Icon path
            config.iconPath = iconPath;

            // Parse platforms
            if (!platformsStr.empty()) {
                config.targets.clear();
                std::stringstream ss(platformsStr);
                std::string token;
                while (std::getline(ss, token, ',')) {
                    token.erase(0, token.find_first_not_of(" \t"));
                    token.erase(token.find_last_not_of(" \t") + 1);
                    config.targets.push_back(stringToTargetPlatform(token));
                }
            }

            // SSR mode: inputPath is project root, derive buildOutputDir
            if (isSSRBundler(config.bundler)) {
                config.buildOutputDir = inputPath + "/" + defaultBuildDir(config.bundler);
            } else {
                config.buildOutputDir = inputPath;
            }

            // For static mode, validate index.html
            if (config.mode == PackMode::Static && !fs::exists(inputPath + "/index.html")) {
                callback("{\"success\": false, \"error\": \"index.html not found in build directory\"}");
                return;
            }

            // Parse env vars from comma-separated "key=value" pairs
            // (envVars is passed as pipe-separated key=value pairs from JS)
            if (!envVarsStr.empty()) {
                std::stringstream ess(envVarsStr);
                std::string pair;
                while (std::getline(ess, pair, '|')) {
                    auto eq = pair.find('=');
                    if (eq != std::string::npos) {
                        config.envVars.push_back({pair.substr(0, eq), pair.substr(eq + 1)});
                    }
                }
            }

            // Determine final output dir for response (timestamped)
            std::string finalOutputDir = buildOutputPath(config.name, config.outputDir);

            // Run packaging on background thread
            auto callbackCopy = callback;
            auto configCopy = config;
            std::string inputPathCopy = inputPath;
            std::string outputDirCopy = finalOutputDir;

            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                auto packager = Packager::create();

                ProgressCallback progressCb = [](const std::string& msg, const std::string& type) {
                    if (s_evaluateJS) {
                        std::string js = "if(window.__pulpy_progress) window.__pulpy_progress('"
                            + jsEscapeSingle(msg) + "', '" + jsEscapeSingle(type) + "')";
                        s_evaluateJS(js);
                    }
                };

                bool success = packager->package(inputPathCopy, configCopy, progressCb);

                std::string result;
                if (success) {
                    result = "{\"success\": true, \"appPath\": \""
                        + jsonEscape(outputDirCopy + "/" + configCopy.name + ".app")
                        + "\", \"dmgPath\": \""
                        + jsonEscape(outputDirCopy + "/" + configCopy.name + ".dmg")
                        + "\", \"outputDir\": \"" + jsonEscape(outputDirCopy) + "\"}";
                } else {
                    result = "{\"success\": false, \"error\": \"Packaging failed. Check console for details.\"}";
                }

                callbackCopy(result);
            });
        } else {
            callback("{\"error\": \"Unknown pack method: " + method + "\"}");
        }
    });
}

} // namespace pulpy

#endif // __APPLE__
