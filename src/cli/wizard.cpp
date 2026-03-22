#include "wizard.h"
#include "core/detector.h"
#include "core/utils.h"
#include <iostream>
#include <sstream>
#include <algorithm>
#include <cstdlib>
#include <filesystem>
#include <fstream>

namespace fs = std::filesystem;

namespace pulpy {

int Wizard::promptSelect(const std::string& title,
                         const std::vector<std::string>& options) {
    std::cout << "\n  " << title << "\n\n";
    for (size_t i = 0; i < options.size(); i++) {
        std::cout << "    " << (i + 1) << ") " << options[i] << "\n";
    }
    std::cout << "\n  Select [1-" << options.size() << "]: ";

    std::string line;
    while (std::getline(std::cin, line)) {
        try {
            int choice = std::stoi(line);
            if (choice >= 1 && choice <= static_cast<int>(options.size())) {
                return choice - 1;
            }
        } catch (...) {}
        std::cout << "  Invalid choice. Select [1-" << options.size() << "]: ";
    }
    return 0;
}

std::vector<int> Wizard::promptMultiSelect(const std::string& title,
                                           const std::vector<std::string>& options) {
    std::cout << "\n  " << title << "\n\n";
    for (size_t i = 0; i < options.size(); i++) {
        std::cout << "    " << (i + 1) << ") " << options[i] << "\n";
    }
    std::cout << "\n  Select (comma-separated, e.g. 1,2,3): ";

    std::vector<int> selected;
    std::string line;
    while (std::getline(std::cin, line)) {
        selected.clear();
        std::stringstream ss(line);
        std::string token;
        bool valid = true;

        while (std::getline(ss, token, ',')) {
            // Trim whitespace
            token.erase(0, token.find_first_not_of(" \t"));
            token.erase(token.find_last_not_of(" \t") + 1);
            try {
                int choice = std::stoi(token);
                if (choice >= 1 && choice <= static_cast<int>(options.size())) {
                    selected.push_back(choice - 1);
                } else {
                    valid = false;
                    break;
                }
            } catch (...) {
                valid = false;
                break;
            }
        }

        if (valid && !selected.empty()) {
            return selected;
        }
        std::cout << "  Invalid input. Select (comma-separated, e.g. 1,2): ";
    }
    return { 0 };
}

std::string Wizard::promptText(const std::string& prompt,
                               const std::string& defaultValue) {
    if (defaultValue.empty()) {
        std::cout << "  " << prompt << ": ";
    } else {
        std::cout << "  " << prompt << " [" << defaultValue << "]: ";
    }

    std::string line;
    std::getline(std::cin, line);

    // Trim whitespace
    line.erase(0, line.find_first_not_of(" \t"));
    line.erase(line.find_last_not_of(" \t") + 1);

    return line.empty() ? defaultValue : line;
}

bool Wizard::promptYesNo(const std::string& prompt, bool defaultValue) {
    std::string defStr = defaultValue ? "Y/n" : "y/N";
    std::cout << "  " << prompt << " [" << defStr << "]: ";

    std::string line;
    std::getline(std::cin, line);

    // Trim whitespace
    line.erase(0, line.find_first_not_of(" \t"));
    line.erase(line.find_last_not_of(" \t") + 1);

    if (line.empty()) return defaultValue;
    return (line == "y" || line == "Y" || line == "yes" || line == "Yes");
}

AppConfig Wizard::run() {
    AppConfig config;

    std::cout << "\n  \u2501\u2501\u2501 Pulpy Pack Wizard \u2501\u2501\u2501\n";

    // Step 1: Framework
    std::vector<std::string> frameworks = { "React", "Vue", "Angular", "Vanilla JS/HTML" };
    int fwIdx = promptSelect("Select Framework:", frameworks);
    Framework fw;
    switch (fwIdx) {
        case 0: fw = Framework::React; break;
        case 1: fw = Framework::Vue; break;
        case 2: fw = Framework::Angular; break;
        default: fw = Framework::Vanilla; break;
    }
    config.framework = fw;

    // Step 2: Bundler (filtered by framework)
    auto bundlers = bundlersForFramework(fw);
    std::vector<std::string> bundlerNames;
    for (auto b : bundlers) {
        std::string name = bundlerToString(b);
        if (bundlerToMode(b) == PackMode::Server) {
            name += " [SSR]";
        }
        bundlerNames.push_back(name);
    }
    int bIdx = promptSelect("Select Bundler:", bundlerNames);
    config.bundler = bundlers[bIdx];
    config.mode = bundlerToMode(config.bundler);

    std::cout << "\n  Mode: " << packModeToString(config.mode) << "\n";

    // Step 3: Target Platforms
    std::vector<std::string> platforms = {
        "macOS",
        "Windows (coming soon)",
        "Linux (coming soon)"
    };
    auto platformIndices = promptMultiSelect("Select Target Platforms:", platforms);
    config.targets.clear();
    for (int idx : platformIndices) {
        if (idx == 0) {
            config.targets.push_back(TargetPlatform::macOS);
        } else if (idx == 1) {
            std::cout << "  Note: Windows packaging is not yet available.\n";
        } else if (idx == 2) {
            std::cout << "  Note: Linux packaging is not yet available.\n";
        }
    }
    if (config.targets.empty()) {
        std::cout << "  Defaulting to macOS.\n";
        config.targets.push_back(TargetPlatform::macOS);
    }

    // Step 4: Build directory / Project root (needed for metadata detection)
    std::string projectPath;
    if (isSSRBundler(config.bundler)) {
        // SSR mode: ask for project root and validate
        config.buildOutputDir = promptText("Project Root Directory", ".");
        projectPath = config.buildOutputDir;

        bool validated = false;
        while (!validated) {
            auto validation = Detector::validateProjectRoot(config.buildOutputDir, config.bundler);

            std::cout << "\n  \u2501\u2501\u2501 Project Validation \u2501\u2501\u2501\n\n";
            for (const auto& check : validation.checks) {
                std::cout << "    " << (check.passed ? "\u2713" : "\u2717") << " " << check.label << "\n";
            }
            std::cout << "\n";

            if (validation.allPassed) {
                std::cout << "  All checks passed!\n";
                validated = true;
            } else {
                // Offer to fix failed checks
                for (const auto& check : validation.checks) {
                    if (!check.passed && !check.fixAction.empty()) {
                        bool doFix = promptYesNo(check.label + " - " + check.fixLabel + "?", true);
                        if (doFix) {
                            std::string cmd;
                            if (check.fixAction == "npm_install") {
                                cmd = "cd " + shellEscape(config.buildOutputDir) + " && npm install";
                            } else if (check.fixAction == "npm_run_build") {
                                cmd = "cd " + shellEscape(config.buildOutputDir) + " && npm run build";
                            }
                            if (!cmd.empty()) {
                                std::cout << "\n  Running: " << cmd << "\n\n";
                                std::system(cmd.c_str());
                                std::cout << "\n";
                            }
                        }
                    } else if (!check.passed && check.fixAction.empty()) {
                        std::cerr << "  Error: " << check.label << " - cannot continue without this.\n";
                        std::cerr << "  Please fix and try again.\n";
                    }
                }
                // Re-validate after fixes
                std::cout << "\n  Re-validating...\n";
            }
        }
    } else {
        // Static mode: ask for build directory as before
        std::string defDir = defaultBuildDir(config.bundler);
        config.buildOutputDir = promptText("Build Output Directory", defDir);
        projectPath = config.buildOutputDir;
    }

    // Step 5: Detect metadata from project
    auto meta = Detector::detectMetadata(projectPath);

    // Step 6: App details (pre-filled from metadata)
    std::string defaultName = meta.name.empty() ? "My App" : meta.name;
    std::string defaultVersion = meta.version.empty() ? "1.0.0" : meta.version;

    if (!meta.name.empty()) {
        std::cout << "\n  Detected: " << meta.name << " v" << meta.version << "\n";
    }

    config.name = promptText("App Name", defaultName);
    config.version = promptText("Version", defaultVersion);

    // Step 7: Window mode
    std::vector<std::string> windowModes = { "Custom Size", "Fullscreen" };
    int wmIdx = promptSelect("Window Mode:", windowModes);
    config.fullscreen = (wmIdx == 1);

    if (!config.fullscreen) {
        std::string widthStr = promptText("Window Width", "1200");
        std::string heightStr = promptText("Window Height", "800");
        try { config.window.width = std::stoi(widthStr); } catch (...) {}
        try { config.window.height = std::stoi(heightStr); } catch (...) {}
    }

    // Step 8: Icon
    if (!meta.iconPath.empty()) {
        std::cout << "\n  Detected icon: " << meta.iconPath << "\n";
        bool useIcon = promptYesNo("Use detected icon?", true);
        if (useIcon) {
            config.iconPath = meta.iconPath;
        } else {
            config.iconPath = promptText("Icon path (leave empty to skip)");
        }
    } else {
        config.iconPath = promptText("Icon path (leave empty to skip)");
    }

    // Step 9: Output directory
    const char* home = std::getenv("HOME");
    std::string defaultOutput;
    if (home) {
        defaultOutput = std::string(home) + "/.pulpy/builds/" + config.name;
    } else {
        defaultOutput = "dist";
    }
    config.outputDir = promptText("Output Directory", defaultOutput);

    // Step 10: .env file
    std::string envPath = projectPath + "/.env";
    if (fs::exists(envPath)) {
        std::cout << "\n  Found .env file in project directory.\n";
        bool includeEnv = promptYesNo("Include .env variables in package?", true);
        if (includeEnv) {
            config.envVars = parseEnvFile(envPath);

            std::cout << "  Loaded " << config.envVars.size() << " env variable(s):\n";
            for (const auto& kv : config.envVars) {
                std::cout << "    " << kv.first << "=" << kv.second << "\n";
            }

            bool editEnv = promptYesNo("Edit env variables?", false);
            if (editEnv) {
                std::cout << "  (Enter key=value to add, 'del N' to remove, 'done' to finish)\n";
                while (true) {
                    std::cout << "  env> ";
                    std::string cmd;
                    if (!std::getline(std::cin, cmd)) break;
                    cmd.erase(0, cmd.find_first_not_of(" \t"));
                    cmd.erase(cmd.find_last_not_of(" \t") + 1);
                    if (cmd == "done" || cmd.empty()) break;
                    if (cmd.substr(0, 4) == "del ") {
                        try {
                            int idx = std::stoi(cmd.substr(4)) - 1;
                            if (idx >= 0 && idx < (int)config.envVars.size()) {
                                config.envVars.erase(config.envVars.begin() + idx);
                                std::cout << "  Removed.\n";
                            }
                        } catch (...) {}
                    } else {
                        auto eqPos = cmd.find('=');
                        if (eqPos != std::string::npos) {
                            config.envVars.push_back({cmd.substr(0, eqPos), cmd.substr(eqPos + 1)});
                            std::cout << "  Added.\n";
                        }
                    }
                }
            }
        }
    }

    // Step 11: Server port (for SSR)
    if (config.mode == PackMode::Server) {
        std::string portStr = promptText("Server Port", "3000");
        try {
            config.serverPort = std::stoi(portStr);
        } catch (...) {
            config.serverPort = 3000;
        }
    }

    // Step 12: DevKit
    config.devKitEnabled = promptYesNo("Enable Development Kit (Log Console)?", false);

    // Summary
    std::cout << "\n  \u2501\u2501\u2501 Configuration Summary \u2501\u2501\u2501\n\n";
    std::cout << "    Framework:  " << frameworkToString(config.framework) << "\n";
    std::cout << "    Bundler:    " << bundlerToString(config.bundler) << "\n";
    std::cout << "    Mode:       " << packModeToString(config.mode) << "\n";
    std::cout << "    Targets:    ";
    for (size_t i = 0; i < config.targets.size(); i++) {
        if (i > 0) std::cout << ", ";
        std::cout << targetPlatformToString(config.targets[i]);
    }
    std::cout << "\n";
    std::cout << "    App:        " << config.name << " v" << config.version << "\n";
    std::cout << "    Window:     " << (config.fullscreen ? "Fullscreen" :
        std::to_string(config.window.width) + "x" + std::to_string(config.window.height)) << "\n";
    if (!config.iconPath.empty())
        std::cout << "    Icon:       " << config.iconPath << "\n";
    std::cout << "    Build Dir:  " << config.buildOutputDir << "\n";
    std::cout << "    Output Dir: " << config.outputDir << "\n";
    if (!config.envVars.empty())
        std::cout << "    Env Vars:   " << config.envVars.size() << " variable(s)\n";
    if (config.mode == PackMode::Server) {
        std::cout << "    Port:       " << config.serverPort << "\n";
    }
    if (config.devKitEnabled)
        std::cout << "    DevKit:     Enabled\n";
    std::cout << "\n";

    return config;
}

} // namespace pulpy
