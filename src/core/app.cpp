#include "pulpy/app.h"
#include "pulpy/config.h"
#include "pulpy/window.h"
#include "pulpy/packager.h"
#include "core/utils.h"
#include <filesystem>
#include <fstream>
#include <sstream>
#include <iostream>
#include <memory>

#ifdef __APPLE__
#include <mach-o/dyld.h>
#elif defined(_WIN32)
#include <windows.h>
#elif defined(__linux__)
#include <unistd.h>
#include <climits>
#endif

namespace fs = std::filesystem;

namespace pulpy {

static std::string getPulpyDir() {
#ifdef __APPLE__
    uint32_t size = 0;
    _NSGetExecutablePath(nullptr, &size);
    std::string path(size, '\0');
    _NSGetExecutablePath(path.data(), &size);
    return fs::path(path).parent_path().string();
#elif defined(_WIN32)
    char path[MAX_PATH];
    GetModuleFileNameA(nullptr, path, MAX_PATH);
    return fs::path(path).parent_path().string();
#elif defined(__linux__)
    char path[PATH_MAX];
    ssize_t len = readlink("/proc/self/exe", path, sizeof(path) - 1);
    if (len != -1) {
        path[len] = '\0';
        return fs::path(path).parent_path().string();
    }
    return ".";
#else
    return ".";
#endif
}

int App::ui() {
    std::cout << "[Pulpy] Opening UI..." << std::endl;

    // Find ui.html relative to binary
    std::string binDir = getPulpyDir();
    std::vector<std::string> searchPaths = {
        binDir + "/../src/ui/ui.html",
        binDir + "/../../src/ui/ui.html",
        "/usr/local/share/pulpy/ui.html",
    };

    std::string uiHtml;
    for (const auto& path : searchPaths) {
        if (fs::exists(path)) {
            std::ifstream file(fs::canonical(path));
            std::stringstream buf;
            buf << file.rdbuf();
            uiHtml = buf.str();
            break;
        }
    }

    if (uiHtml.empty()) {
        std::cerr << "[Pulpy] Error: Could not find ui.html" << std::endl;
        return 1;
    }

    WindowConfig config;
    config.title = "Pulpy";
    config.width = 700;
    config.height = 680;
    config.resizable = true;

    // Find assets directory relative to binary
    std::string assetsDir;
    std::vector<std::string> assetsPaths = {
        binDir + "/../assets",
        binDir + "/../../assets",
        binDir + "/assets",
    };
    for (const auto& ap : assetsPaths) {
        if (fs::exists(ap) && fs::is_directory(ap)) {
            assetsDir = fs::canonical(ap).string();
            break;
        }
    }

    if (!assetsDir.empty()) {
        config.iconPath = assetsDir + "/icons/icon-512.png";

        // Read icon-128 and encode as base64 data URI for HTML injection
        std::string iconFile = assetsDir + "/icons/icon-128.png";
        if (fs::exists(iconFile)) {
            std::ifstream ifs(iconFile, std::ios::binary);
            std::string iconData((std::istreambuf_iterator<char>(ifs)),
                                  std::istreambuf_iterator<char>());

            static const char b64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
            std::string encoded;
            int val = 0, valb = -6;
            for (unsigned char c : iconData) {
                val = (val << 8) + c;
                valb += 8;
                while (valb >= 0) {
                    encoded.push_back(b64[(val >> valb) & 0x3F]);
                    valb -= 6;
                }
            }
            if (valb > -6) encoded.push_back(b64[((val << 8) >> (valb + 8)) & 0x3F]);
            while (encoded.size() % 4) encoded.push_back('=');

            std::string dataUri = "data:image/png;base64," + encoded;
            // Replace placeholder src in HTML
            std::string placeholder = "icons/icon-128.png";
            auto pos = uiHtml.find(placeholder);
            if (pos != std::string::npos) {
                uiHtml.replace(pos, placeholder.size(), dataUri);
            }
        }
    }

    auto window = Window::create(config);
    window->openHTML(uiHtml);

    return 0;
}

int App::dev(const std::string& input_path) {
    std::string abs_path = fs::absolute(input_path).string();

    std::cout << "[Pulpy] Dev mode: " << abs_path << std::endl;

    AppConfig config;
    try {
        config = Config::loadFromDirectory(abs_path);
    } catch (const std::exception& e) {
        std::cerr << "[Pulpy] Error: " << e.what() << std::endl;
        return 1;
    }

    std::string html_path = abs_path + "/" + config.entry;
    std::cout << "[Pulpy] Opening: " << html_path << std::endl;

    auto window = Window::create(config.window);
    window->open(html_path);

    return 0;
}

int App::pack(const std::string& input_path) {
    std::string abs_path = fs::absolute(input_path).string();

    std::cout << "[Pulpy] Packaging: " << abs_path << std::endl;

    AppConfig config;
    try {
        config = Config::loadFromDirectory(abs_path);
    } catch (const std::exception& e) {
        std::cerr << "[Pulpy] Error: " << e.what() << std::endl;
        return 1;
    }

    auto packager = Packager::create();
    bool success = packager->package(abs_path, config);

    return success ? 0 : 1;
}

int App::pack(const AppConfig& config) {
    std::string abs_path = fs::absolute(config.buildOutputDir).string();

    std::cout << "[Pulpy] Packaging: " << abs_path << std::endl;
    std::cout << "[Pulpy] Framework: " << frameworkToString(config.framework) << std::endl;
    std::cout << "[Pulpy] Bundler: " << bundlerToString(config.bundler) << std::endl;
    std::cout << "[Pulpy] Mode: " << packModeToString(config.mode) << std::endl;

    AppConfig resolved;
    try {
        resolved = Config::loadWithWizardData(abs_path, config);
    } catch (const std::exception& e) {
        std::cerr << "[Pulpy] Error: " << e.what() << std::endl;
        return 1;
    }

    for (auto target : resolved.targets) {
        std::cout << "[Pulpy] Building for " << targetPlatformToString(target) << "...\n";

        // Currently only macOS is fully implemented
        if (target != TargetPlatform::macOS) {
            std::cerr << "[Pulpy] Warning: " << targetPlatformToString(target)
                      << " packaging is not yet implemented\n";
            continue;
        }

        auto packager = Packager::create();
        bool success = packager->package(abs_path, resolved);

        if (!success) {
            return 1;
        }

        // Show output path (base directory - timestamp subfolder is inside)
        std::string outputBase;
        if (!resolved.outputDir.empty()) {
            outputBase = resolved.outputDir;
        } else {
            const char* home = std::getenv("HOME");
            if (home) {
                outputBase = std::string(home) + "/.pulpy/builds/" + resolved.name;
            } else {
                outputBase = "dist/" + resolved.name;
            }
        }
        std::cout << "\n[Pulpy] Output directory: " << outputBase << "\n";

        // Offer to open in Finder (macOS only)
        #ifdef __APPLE__
        std::cout << "  Open in Finder? (y/n) [y]: ";
        std::string answer;
        std::getline(std::cin, answer);
        answer.erase(0, answer.find_first_not_of(" \t"));
        if (answer.empty() || answer == "y" || answer == "Y") {
            std::string cmd = "open " + shellEscape(outputBase);
            std::system(cmd.c_str());
        }
        #endif
    }

    return 0;
}

int App::history() {
    auto entries = getBuildHistory();

    if (entries.empty()) {
        std::cout << "No builds found.\n";
        return 0;
    }

    std::cout << "Build History:\n\n";

    // Find max app name length for alignment
    size_t maxNameLen = 0;
    for (const auto& e : entries) {
        if (e.appName.size() > maxNameLen) maxNameLen = e.appName.size();
    }

    for (const auto& e : entries) {
        std::cout << "  " << e.appName;
        // Pad to align columns
        for (size_t i = e.appName.size(); i < maxNameLen + 4; i++) std::cout << ' ';
        std::cout << e.timestamp << "    " << e.buildDir << "\n";
    }

    return 0;
}

} // namespace pulpy
