#ifdef __APPLE__

#include "pulpy/packager.h"
#include "core/node_manager.h"
#include "core/utils.h"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <cstdlib>
#include <unordered_map>
#include <mach-o/dyld.h>

namespace fs = std::filesystem;

namespace pulpy {

class MacOSPackager : public Packager {
public:
    bool package(const std::string& input_path, const AppConfig& config,
                 ProgressCallback progress = nullptr) override {
        auto report = [&progress](const std::string& msg, const std::string& type) {
            std::cout << "[Pulpy] " << msg << "\n";
            if (progress) progress(msg, type);
        };

        std::string app_name = config.name;

        // Determine output directory with timestamp
        // Format: {base}/{app-name}/{app-name}-DDMMYYYY-HH-MM
        std::string dist_dir = buildOutputPath(app_name, config.outputDir);
        fs::create_directories(dist_dir);

        std::string app_dir = dist_dir + "/" + app_name + ".app";
        std::string contents_dir = app_dir + "/Contents";
        std::string macos_dir = contents_dir + "/MacOS";
        std::string resources_dir = contents_dir + "/Resources";

        report("Packaging '" + app_name + "' for macOS...", "info");
        report("Mode: " + packModeToString(config.mode), "info");
        report("Output: " + dist_dir, "info");

        // Step 1: Create .app bundle structure
        report("Creating .app bundle...", "info");
        fs::create_directories(macos_dir);
        fs::create_directories(resources_dir);

        // Step 2: Compile runtime binary (static or SSR)
        report("Compiling runtime...", "info");
        if (!compileRuntime(macos_dir, app_name, "runtime.mm")) {
            report("Error: Failed to compile runtime", "error");
            return false;
        }

        // Step 3: Copy assets
        if (config.mode == PackMode::Server) {
            // Rebuild project with production env values
            if (!config.envVars.empty()) {
                report("Rebuilding with production environment...", "info");
                if (!rebuildSSRProject(input_path, config, report)) {
                    report("Error: Failed to rebuild project", "error");
                    return false;
                }
            }

            std::string server_dir = resources_dir + "/server";
            fs::create_directories(server_dir);

            if (!copySSRAssets(input_path, server_dir, config)) {
                report("Error: Failed to copy server files", "error");
                return false;
            }

            // Generate CORS proxy middleware (loaded via --require before server.js)
            report("Setting up CORS proxy...", "info");
            generateCORSProxyMiddleware(server_dir);

            // Copy Node.js binary to Resources/node
            report("Embedding Node.js...", "info");
            std::string nodeBin = NodeManager::ensureNode();
            if (nodeBin.empty()) {
                report("Error: Failed to obtain Node.js binary", "error");
                return false;
            }
            std::string nodeDest = resources_dir + "/node";
            fs::copy_file(nodeBin, nodeDest, fs::copy_options::overwrite_existing);
            std::string chmodCmd = "chmod +x " + shellEscape(nodeDest);
            std::system(chmodCmd.c_str());

            // Write .env file for runtime server-side variables
            if (!config.envVars.empty()) {
                report("Writing .env file...", "info");
                std::ofstream envFile(resources_dir + "/.env");
                for (const auto& kv : config.envVars) {
                    envFile << kv.first << "=" << kv.second << "\n";
                }
                envFile.close();
            }
        } else {
            // Static: copy web assets directly to Resources
            report("Copying web assets...", "info");
            if (!copyAssets(input_path, resources_dir)) {
                report("Error: Failed to copy assets", "error");
                return false;
            }

            // Patch env values in static build files too
            if (!config.envVars.empty()) {
                report("Patching environment values in build...", "info");
                replaceEnvValuesInBuild(input_path, resources_dir, config, report);
            }
        }

        // Step 3.5: Convert and copy icon if provided
        if (!config.iconPath.empty() && fs::exists(config.iconPath)) {
            report("Processing app icon...", "info");
            if (!convertAndCopyIcon(config.iconPath, resources_dir, app_name)) {
                report("Warning: Icon conversion failed, continuing without icon", "info");
            }
        }

        // Step 4: Generate Info.plist
        report("Generating Info.plist...", "info");
        if (!generateInfoPlist(contents_dir, config)) {
            report("Error: Failed to generate Info.plist", "error");
            return false;
        }

        // Step 5: Create .dmg
        report("Creating .dmg...", "info");
        if (!createDmg(dist_dir, app_dir, app_name)) {
            report("Error: Failed to create .dmg", "error");
            return false;
        }

        report("Done! Output:", "success");
        report(".app -> " + app_dir, "success");
        report(".dmg -> " + dist_dir + "/" + app_name + ".dmg", "success");
        return true;
    }

private:
    std::string getPulpyBinaryDir() {
        uint32_t size = 0;
        _NSGetExecutablePath(nullptr, &size);
        std::string path(size, '\0');
        _NSGetExecutablePath(path.data(), &size);
        return fs::path(path).parent_path().string();
    }

    bool compileRuntime(const std::string& output_dir, const std::string& app_name,
                        const std::string& runtime_file) {
        std::string bin_dir = getPulpyBinaryDir();

        std::vector<std::string> search_paths = {
            bin_dir + "/../src/runtime/" + runtime_file,
            fs::current_path().string() + "/../src/runtime/" + runtime_file,
            "/usr/local/share/pulpy/" + runtime_file,
        };

        std::string runtime_src;
        for (const auto& path : search_paths) {
            if (fs::exists(path)) {
                runtime_src = fs::canonical(path).string();
                break;
            }
        }

        if (runtime_src.empty()) {
            std::cerr << "[Pulpy] Error: Could not find " << runtime_file << "\n";
            return false;
        }

        std::string output_binary = output_dir + "/" + app_name;
        std::string cmd = "clang++ -std=c++17 -ObjC++ -O2 -fobjc-arc"
            " -framework Cocoa -framework WebKit -framework UserNotifications"
            " -o " + shellEscape(output_binary) +
            " " + shellEscape(runtime_src);

        int result = std::system(cmd.c_str());
        return result == 0;
    }

    bool copySSRAssets(const std::string& input_path, const std::string& server_dir,
                       const AppConfig& config) {
        // SSR mode: input_path is the project root
        std::string project_root = input_path;

        if (config.bundler == Bundler::NextSSR) {
            std::string dot_next_path = project_root + "/.next";
            return copyNextSSR(dot_next_path, server_dir, project_root, config);
        } else if (config.bundler == Bundler::NuxtSSR) {
            std::string output_path = project_root + "/.output";
            return copyNuxtSSR(output_path, server_dir, config);
        } else {
            // Generic SSR: just copy everything + generate bootstrap
            std::cout << "[Pulpy] Copying server files...\n";
            if (!copyAssets(input_path, server_dir)) return false;
            return generateBootstrapServer(server_dir, config);
        }
    }

    bool copyNextSSR(const std::string& dot_next_path, const std::string& server_dir,
                     const std::string& project_root, const AppConfig& config) {
        // Check for standalone build first (ideal)
        std::string standalone_dir = dot_next_path + "/standalone";
        if (fs::exists(standalone_dir)) {
            std::cout << "[Pulpy] Found Next.js standalone build, copying...\n";
            if (!copyAssets(standalone_dir, server_dir)) return false;

            // Standalone needs static files copied separately
            std::string static_src = dot_next_path + "/static";
            std::string static_dest = server_dir + "/.next/static";
            if (fs::exists(static_src)) {
                fs::create_directories(static_dest);
                copyAssets(static_src, static_dest);
            }

            // public/ folder
            std::string public_src = project_root + "/public";
            std::string public_dest = server_dir + "/public";
            if (fs::exists(public_src)) {
                fs::create_directories(public_dest);
                copyAssets(public_src, public_dest);
            }
            return true;
        }

        // No standalone — create a bootstrap that uses next programmatically
        std::cout << "[Pulpy] No standalone build found. Creating bootstrap server...\n";
        std::cout << "[Pulpy] Copying .next build...\n";

        // Copy .next directory
        std::string next_dest = server_dir + "/.next";
        fs::create_directories(next_dest);
        if (!copyAssets(dot_next_path, next_dest)) return false;

        // Copy node_modules (only next and its deps)
        std::string nm_src = project_root + "/node_modules";
        if (fs::exists(nm_src)) {
            std::cout << "[Pulpy] Copying node_modules...\n";
            std::string nm_dest = server_dir + "/node_modules";
            fs::create_directories(nm_dest);
            if (!copyAssets(nm_src, nm_dest)) return false;
        } else {
            std::cerr << "[Pulpy] Warning: node_modules not found at " << nm_src << "\n";
        }

        // Copy package.json
        std::string pkg_src = project_root + "/package.json";
        if (fs::exists(pkg_src)) {
            fs::copy_file(pkg_src, server_dir + "/package.json",
                          fs::copy_options::overwrite_existing);
        }

        // Copy public/ if exists
        std::string public_src = project_root + "/public";
        if (fs::exists(public_src)) {
            std::string public_dest = server_dir + "/public";
            fs::create_directories(public_dest);
            copyAssets(public_src, public_dest);
        }

        // Copy next.config.* if exists
        for (const auto& ext : { ".js", ".mjs", ".ts" }) {
            std::string cfg = project_root + "/next.config" + ext;
            if (fs::exists(cfg)) {
                fs::copy_file(cfg, server_dir + "/next.config" + ext,
                              fs::copy_options::overwrite_existing);
                break;
            }
        }

        // Generate bootstrap server.js
        std::ofstream f(server_dir + "/server.js");
        if (!f.is_open()) return false;
        f << "const { createServer } = require('http');\n"
          << "const next = require('next');\n"
          << "const path = require('path');\n"
          << "\n"
          << "const dir = __dirname;\n"
          << "const port = parseInt(process.env.PORT, 10) || " << config.serverPort << ";\n"
          << "const app = next({ dev: false, dir: dir });\n"
          << "const handle = app.getRequestHandler();\n"
          << "\n"
          << "app.prepare().then(() => {\n"
          << "  createServer((req, res) => handle(req, res)).listen(port, '127.0.0.1', () => {\n"
          << "    console.log('[Pulpy] Next.js server running on http://127.0.0.1:' + port);\n"
          << "  });\n"
          << "});\n";
        f.close();

        std::cout << "[Pulpy] Bootstrap server.js created\n";
        return true;
    }

    bool copyNuxtSSR(const std::string& output_path, const std::string& server_dir,
                     const AppConfig& config) {
        std::cout << "[Pulpy] Copying Nuxt SSR output...\n";
        if (!copyAssets(output_path, server_dir)) return false;

        // Nuxt .output typically has its own server/index.mjs entry
        std::string nuxt_entry = server_dir + "/server/index.mjs";
        if (fs::exists(nuxt_entry)) {
            // Generate a bootstrap that runs the Nuxt server entry
            std::ofstream f(server_dir + "/server.js");
            if (!f.is_open()) return false;
            f << "const port = parseInt(process.env.PORT, 10) || " << config.serverPort << ";\n"
              << "process.env.PORT = String(port);\n"
              << "process.env.HOST = '127.0.0.1';\n"
              << "import('./server/index.mjs');\n";
            f.close();
        }
        return true;
    }

    bool generateBootstrapServer(const std::string& server_dir, const AppConfig& config) {
        std::string entry = server_dir + "/server.js";
        if (fs::exists(entry)) return true; // already has a server.js

        std::ofstream f(entry);
        if (!f.is_open()) return false;
        f << "const http = require('http');\n"
          << "const fs = require('fs');\n"
          << "const path = require('path');\n"
          << "const port = parseInt(process.env.PORT, 10) || " << config.serverPort << ";\n"
          << "\n"
          << "// Generic SSR bootstrap - serves files from current directory\n"
          << "const server = http.createServer((req, res) => {\n"
          << "  const filePath = path.join(__dirname, req.url === '/' ? 'index.html' : req.url);\n"
          << "  fs.readFile(filePath, (err, data) => {\n"
          << "    if (err) { res.writeHead(404); res.end('Not found'); return; }\n"
          << "    res.writeHead(200); res.end(data);\n"
          << "  });\n"
          << "});\n"
          << "server.listen(port, '127.0.0.1', () => {\n"
          << "  console.log('[Pulpy] Server running on http://127.0.0.1:' + port);\n"
          << "});\n";
        f.close();
        return true;
    }

    bool copyAssets(const std::string& input_path, const std::string& dest_dir) {
        try {
            for (const auto& entry : fs::recursive_directory_iterator(input_path)) {
                std::string relative = fs::relative(entry.path(), input_path).string();
                std::string dest = dest_dir + "/" + relative;

                if (entry.is_directory()) {
                    fs::create_directories(dest);
                } else {
                    fs::create_directories(fs::path(dest).parent_path());
                    fs::copy_file(entry.path(), dest, fs::copy_options::overwrite_existing);
                }
            }
            return true;
        } catch (const std::exception& e) {
            std::cerr << "[Pulpy] Copy error: " << e.what() << "\n";
            return false;
        }
    }

    bool convertAndCopyIcon(const std::string& icon_path, const std::string& resources_dir,
                            const std::string& app_name) {
        std::string iconset_dir = resources_dir + "/AppIcon.iconset";
        fs::create_directories(iconset_dir);

        // Generate icon sizes required for macOS .icns
        std::vector<std::pair<int, std::string>> sizes = {
            {16, "icon_16x16.png"}, {32, "icon_16x16@2x.png"},
            {32, "icon_32x32.png"}, {64, "icon_32x32@2x.png"},
            {128, "icon_128x128.png"}, {256, "icon_128x128@2x.png"},
            {256, "icon_256x256.png"}, {512, "icon_256x256@2x.png"},
            {512, "icon_512x512.png"}, {1024, "icon_512x512@2x.png"},
        };

        for (const auto& [size, filename] : sizes) {
            std::string cmd = "sips -z " + std::to_string(size) + " " + std::to_string(size)
                + " " + shellEscape(icon_path) + " --out " + shellEscape(iconset_dir + "/" + filename) + " 2>/dev/null";
            std::system(cmd.c_str());
        }

        // Convert iconset to icns
        std::string icns_path = resources_dir + "/AppIcon.icns";
        std::string cmd = "iconutil -c icns " + shellEscape(iconset_dir) + " -o " + shellEscape(icns_path) + " 2>/dev/null";
        int result = std::system(cmd.c_str());

        // Clean up iconset directory
        std::error_code icnEc;
        fs::remove_all(iconset_dir, icnEc);

        return result == 0 && fs::exists(icns_path);
    }

    // Rebuild the SSR project with the user's env values so that NEXT_PUBLIC_*
    // and similar build-time variables are baked in correctly.
    bool rebuildSSRProject(const std::string& project_root, const AppConfig& config,
                           std::function<void(const std::string&, const std::string&)> report) {
        std::string envPath = project_root + "/.env";
        std::string envBackupPath = project_root + "/.env.pulpy.bak";
        bool hadOriginalEnv = fs::exists(envPath);

        // Back up original .env
        if (hadOriginalEnv) {
            std::error_code bakEc;
            fs::copy_file(envPath, envBackupPath, fs::copy_options::overwrite_existing, bakEc);
            if (bakEc) {
                report("Warning: Could not backup .env: " + bakEc.message(), "info");
            }
        }

        // Write production .env with user's values
        if (!config.envVars.empty()) {
            report("Writing production .env...", "info");
            std::ofstream envFile(envPath);
            for (const auto& kv : config.envVars) {
                envFile << kv.first << "=" << kv.second << "\n";
            }
            envFile.close();
        }

        // Run npm run build
        report("Building project (npm run build)...", "info");
        std::string buildCmd = "cd " + shellEscape(project_root) + " && npm run build";
        int result = std::system(buildCmd.c_str());

        // Restore original .env
        std::error_code envEc;
        if (hadOriginalEnv) {
            fs::copy_file(envBackupPath, envPath, fs::copy_options::overwrite_existing, envEc);
            fs::remove(envBackupPath, envEc);
            report("Restored original .env", "info");
        } else if (!config.envVars.empty()) {
            // We created a new .env that didn't exist before, remove it
            fs::remove(envPath, envEc);
        }

        if (result != 0) {
            report("Error: Build failed (exit code " + std::to_string(result) + ")", "error");
            return false;
        }

        report("Build completed successfully", "info");
        return true;
    }

    // Replace env values that were edited by the user in the built JS/HTML files.
    // Next.js (and similar frameworks) bake NEXT_PUBLIC_* env vars into the JS bundle
    // at build time. If the user changes them in the pack wizard, the old values are
    // still hardcoded in the build output. This method reads the original .env,
    // compares with user-edited values, and does find-replace across all build files.
    void replaceEnvValuesInBuild(const std::string& project_root,
                                 const std::string& build_dir,
                                 const AppConfig& config,
                                 std::function<void(const std::string&, const std::string&)> report) {
        std::string envPath = project_root + "/.env";
        if (!fs::exists(envPath) || config.envVars.empty()) return;

        // Parse original .env
        std::unordered_map<std::string, std::string> origEnv;
        auto parsed = parseEnvFile(envPath);
        for (const auto& kv : parsed) {
            origEnv[kv.first] = kv.second;
        }

        // Build replacement pairs: old_value → new_value (only for changed values)
        std::vector<std::pair<std::string, std::string>> replacements;
        for (const auto& kv : config.envVars) {
            auto it = origEnv.find(kv.first);
            if (it != origEnv.end() && it->second != kv.second && !it->second.empty()) {
                replacements.push_back({it->second, kv.second});
                report("Replacing env: " + kv.first + " (" + it->second + " -> " + kv.second + ")", "info");
            }
        }

        if (replacements.empty()) return;

        int fileCount = 0;
        for (const auto& entry : fs::recursive_directory_iterator(build_dir)) {
            if (!entry.is_regular_file()) continue;
            auto ext = entry.path().extension().string();
            if (ext != ".js" && ext != ".html" && ext != ".json" && ext != ".mjs" && ext != ".css") continue;

            // Skip very large files (>10MB) to avoid memory issues
            if (fs::file_size(entry.path()) > 10 * 1024 * 1024) continue;

            std::ifstream f(entry.path(), std::ios::binary);
            std::string content((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
            f.close();

            bool modified = false;
            for (const auto& rep : replacements) {
                size_t pos = 0;
                while ((pos = content.find(rep.first, pos)) != std::string::npos) {
                    content.replace(pos, rep.first.length(), rep.second);
                    pos += rep.second.length();
                    modified = true;
                }
            }

            if (modified) {
                std::ofstream out(entry.path(), std::ios::binary);
                out << content;
                out.close();
                fileCount++;
            }
        }

        if (fileCount > 0) {
            report("Patched env values in " + std::to_string(fileCount) + " file(s)", "info");
        }
    }

    void generateCORSProxyMiddleware(const std::string& server_dir) {
        std::string path = server_dir + "/__pulpy_proxy.js";
        std::ofstream f(path);
        if (!f.is_open()) return;
        f << R"JS(// Pulpy CORS proxy middleware (loaded via --require)
(function() {
    const http = require('http');
    const https = require('https');
    const { URL } = require('url');
    const orig = http.createServer;
    http.createServer = function(listener) {
        const wrapped = function(req, res) {
            if (req.url && req.url.startsWith('/__pulpy_proxy/')) {
                if (req.method === 'OPTIONS') {
                    res.writeHead(204, {
                        'access-control-allow-origin': '*',
                        'access-control-allow-methods': 'GET,POST,PUT,DELETE,PATCH,OPTIONS',
                        'access-control-allow-headers': '*',
                        'access-control-max-age': '86400'
                    });
                    res.end();
                    return;
                }
                const targetUrl = decodeURIComponent(req.url.slice('/__pulpy_proxy/'.length));
                try {
                    const url = new URL(targetUrl);
                    const proto = url.protocol === 'https:' ? https : http;
                    const h = Object.assign({}, req.headers);
                    h.host = url.host;
                    delete h.referer;
                    delete h.origin;
                    const p = proto.request(targetUrl, { method: req.method, headers: h }, function(r) {
                        res.writeHead(r.statusCode, r.headers);
                        r.pipe(res);
                    });
                    p.on('error', function(e) {
                        if (!res.headersSent) { res.writeHead(502); res.end(e.message); }
                    });
                    req.pipe(p);
                } catch(e) {
                    res.writeHead(400);
                    res.end(e.message);
                }
                return;
            }
            return listener.apply(this, arguments);
        };
        return orig.call(this, wrapped);
    };
    console.log('[Pulpy] CORS proxy middleware loaded');
})();
)JS";
        f.close();
    }

    bool generateInfoPlist(const std::string& contents_dir, const AppConfig& config) {
        std::string plist_path = contents_dir + "/Info.plist";
        std::ofstream plist(plist_path);
        if (!plist.is_open()) return false;

        std::string safeName = xmlEscape(config.name);
        std::string safeVersion = xmlEscape(config.version);
        std::string bundleId = sanitizeBundleId(config.name);

        plist << "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
              << "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\"\n"
              << "  \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
              << "<plist version=\"1.0\">\n"
              << "<dict>\n"
              << "  <key>CFBundleName</key>\n"
              << "  <string>" << safeName << "</string>\n"
              << "  <key>CFBundleDisplayName</key>\n"
              << "  <string>" << safeName << "</string>\n"
              << "  <key>CFBundleIdentifier</key>\n"
              << "  <string>com.pulpy." << bundleId << "</string>\n"
              << "  <key>CFBundleVersion</key>\n"
              << "  <string>" << safeVersion << "</string>\n"
              << "  <key>CFBundleShortVersionString</key>\n"
              << "  <string>" << safeVersion << "</string>\n"
              << "  <key>CFBundleExecutable</key>\n"
              << "  <string>" << safeName << "</string>\n"
              << "  <key>CFBundlePackageType</key>\n"
              << "  <string>APPL</string>\n"
              << "  <key>LSMinimumSystemVersion</key>\n"
              << "  <string>11.0</string>\n"
              << "  <key>NSHighResolutionCapable</key>\n"
              << "  <true/>\n"
              << "  <key>PulpyWindowWidth</key>\n"
              << "  <integer>" << config.window.width << "</integer>\n"
              << "  <key>PulpyWindowHeight</key>\n"
              << "  <integer>" << config.window.height << "</integer>\n"
              << "  <key>PulpyWindowResizable</key>\n"
              << "  <" << (config.window.resizable ? "true" : "false") << "/>\n";

        // Icon
        if (!config.iconPath.empty()) {
            plist << "  <key>CFBundleIconFile</key>\n"
                  << "  <string>AppIcon</string>\n";
        }

        // Fullscreen
        plist << "  <key>PulpyWindowFullscreen</key>\n"
              << "  <" << (config.fullscreen ? "true" : "false") << "/>\n";

        // DevKit
        plist << "  <key>PulpyDevKit</key>\n"
              << "  <" << (config.devKitEnabled ? "true" : "false") << "/>\n";

        // App Transport Security - allow all network connections
        plist << "  <key>NSAppTransportSecurity</key>\n"
              << "  <dict>\n"
              << "    <key>NSAllowsArbitraryLoads</key>\n"
              << "    <true/>\n"
              << "    <key>NSAllowsLocalNetworking</key>\n"
              << "    <true/>\n"
              << "  </dict>\n";

        // SSR-specific keys
        if (config.mode == PackMode::Server) {
            plist << "  <key>PulpyPackMode</key>\n"
                  << "  <string>Server</string>\n"
                  << "  <key>PulpyServerPort</key>\n"
                  << "  <integer>" << config.serverPort << "</integer>\n"
                  << "  <key>PulpyServerEntry</key>\n"
                  << "  <string>server.js</string>\n";
        }

        plist << "</dict>\n"
              << "</plist>\n";

        plist.close();
        return true;
    }

    bool createDmg(const std::string& dist_dir, const std::string& app_dir,
                   const std::string& app_name) {
        std::string dmg_path = dist_dir + "/" + app_name + ".dmg";
        std::error_code dmgEc;
        fs::remove(dmg_path, dmgEc);

        std::string cmd = "hdiutil create"
            " -volname " + shellEscape(app_name) +
            " -srcfolder " + shellEscape(app_dir) +
            " -ov -format UDZO"
            " " + shellEscape(dmg_path);

        int result = std::system(cmd.c_str());
        return result == 0;
    }
};

// Factory method
std::unique_ptr<Packager> Packager::create() {
    return std::make_unique<MacOSPackager>();
}

} // namespace pulpy

#endif // __APPLE__
