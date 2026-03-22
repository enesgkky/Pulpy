#include "pulpy/app.h"
#include "pulpy/config.h"
#include "pulpy/version.h"
#include "cli/wizard.h"
#include <iostream>
#include <string>
#include <sstream>

void print_help() {
    std::cout << "Pulpy v" PULPY_VERSION " - Pack web apps into desktop applications\n\n"
              << "Usage:\n"
              << "  pulpy                          Open Pulpy desktop UI\n"
              << "  pulpy pack                     Start interactive pack wizard\n"
              << "  pulpy pack --input <path>      Package with defaults (backward-compatible)\n"
              << "  pulpy dev  --input <path>      Preview in a WebView window\n"
              << "  pulpy history                  Show build history\n"
              << "  pulpy --help                   Show this help message\n"
              << "  pulpy --version                Show version\n\n"
              << "Pack flags:\n"
              << "  --input, -i <path>             Build output directory\n"
              << "  --framework <name>             react, vue, angular, vanilla\n"
              << "  --bundler <name>               vite, next-static, next-ssr, nuxt-static,\n"
              << "                                 nuxt-ssr, angular-cli, angular-universal,\n"
              << "                                 tanstack-start, webpack, none\n"
              << "  --platform <name>              macos, windows, linux (comma-separated)\n"
              << "  --output, -o <path>            Output directory\n"
              << "  --fullscreen                   Open app in fullscreen mode\n"
              << "  --icon <path>                  Path to app icon\n"
              << "  --devkit                       Enable Development Kit (Log Console)\n";
}

void print_version() {
    std::cout << "Pulpy v" PULPY_VERSION "\n";
}

std::string parse_flag(int argc, char* argv[], const std::string& flag) {
    for (int i = 2; i < argc; i++) {
        std::string arg = argv[i];
        if (arg == flag && i + 1 < argc) {
            return argv[i + 1];
        }
    }
    return "";
}

bool has_flag(int argc, char* argv[], const std::string& flag) {
    for (int i = 2; i < argc; i++) {
        if (std::string(argv[i]) == flag) return true;
    }
    return false;
}

int main(int argc, char* argv[]) {
    pulpy::App app;

    // No arguments = open UI
    if (argc < 2) {
        return app.ui();
    }

    std::string command = argv[1];

    if (command == "--help" || command == "-h") {
        print_help();
        return 0;
    }

    if (command == "--version" || command == "-v") {
        print_version();
        return 0;
    }

    if (command == "history") {
        return app.history();
    }

    if (command == "dev") {
        std::string input_path = parse_flag(argc, argv, "--input");
        if (input_path.empty()) input_path = parse_flag(argc, argv, "-i");
        if (input_path.empty()) {
            std::cerr << "Error: --input path is required\n"
                      << "Usage: pulpy dev --input <path>\n";
            return 1;
        }
        return app.dev(input_path);
    }

    if (command == "pack") {
        std::string input_path = parse_flag(argc, argv, "--input");
        if (input_path.empty()) input_path = parse_flag(argc, argv, "-i");
        std::string framework_str = parse_flag(argc, argv, "--framework");
        std::string bundler_str = parse_flag(argc, argv, "--bundler");
        std::string platform_str = parse_flag(argc, argv, "--platform");
        std::string output_str = parse_flag(argc, argv, "--output");
        if (output_str.empty()) output_str = parse_flag(argc, argv, "-o");
        std::string icon_str = parse_flag(argc, argv, "--icon");
        bool fullscreen = has_flag(argc, argv, "--fullscreen");
        bool devkit = has_flag(argc, argv, "--devkit");

        // If --input is provided without wizard flags, use legacy behavior
        if (!input_path.empty() && framework_str.empty() && bundler_str.empty()) {
            return app.pack(input_path);
        }

        // If no --input, launch interactive wizard
        if (input_path.empty() && framework_str.empty()) {
            pulpy::AppConfig config = pulpy::Wizard::run();
            return app.pack(config);
        }

        // Flags provided: build config from flags
        pulpy::AppConfig config;
        if (!framework_str.empty()) {
            config.framework = pulpy::stringToFramework(framework_str);
        }
        if (!bundler_str.empty()) {
            config.bundler = pulpy::stringToBundler(bundler_str);
            config.mode = pulpy::bundlerToMode(config.bundler);
        }
        if (!platform_str.empty()) {
            config.targets.clear();
            // Parse comma-separated platforms
            std::string token;
            std::istringstream ss(platform_str);
            while (std::getline(ss, token, ',')) {
                // Trim
                token.erase(0, token.find_first_not_of(" \t"));
                token.erase(token.find_last_not_of(" \t") + 1);
                config.targets.push_back(pulpy::stringToTargetPlatform(token));
            }
        }
        if (!input_path.empty()) {
            config.buildOutputDir = input_path;
        } else {
            config.buildOutputDir = pulpy::defaultBuildDir(config.bundler);
        }

        // New flags
        config.outputDir = output_str;
        config.iconPath = icon_str;
        config.fullscreen = fullscreen;
        config.devKitEnabled = devkit;

        return app.pack(config);
    }

    std::cerr << "Unknown command: " << command << "\n";
    print_help();
    return 1;
}
