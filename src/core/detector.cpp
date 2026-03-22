#include "detector.h"
#include <nlohmann/json.hpp>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <iostream>

namespace fs = std::filesystem;

namespace pulpy {

bool Detector::validateBuildOutput(const std::string& path, Bundler bundler, std::string& error) {
    if (!fs::exists(path)) {
        error = "Build directory does not exist: " + path;
        return false;
    }

    switch (bundler) {
        case Bundler::Vite:
        case Bundler::Webpack:
        case Bundler::NextStatic:
        case Bundler::NuxtStatic:
        case Bundler::AngularCLI:
        case Bundler::None: {
            // Static builds: must have index.html
            if (!fs::exists(path + "/index.html")) {
                error = "index.html not found in: " + path;
                return false;
            }
            return true;
        }
        case Bundler::NextSSR: {
            // Next.js SSR: .next directory with server files
            if (!fs::exists(path + "/server")) {
                error = "server/ directory not found in .next build: " + path;
                return false;
            }
            return true;
        }
        case Bundler::NuxtSSR: {
            // Nuxt SSR: .output with server directory
            if (!fs::exists(path + "/server")) {
                error = "server/ directory not found in Nuxt output: " + path;
                return false;
            }
            return true;
        }
        case Bundler::AngularUniversal: {
            // Angular Universal: dist with server directory
            if (!fs::exists(path + "/server")) {
                error = "server/ directory not found in Angular Universal build: " + path;
                return false;
            }
            return true;
        }
        case Bundler::TanStackStart: {
            // TanStack Start: .output with server
            if (!fs::exists(path + "/server")) {
                error = "server/ directory not found in TanStack Start output: " + path;
                return false;
            }
            return true;
        }
    }
    return true;
}

PackageMetadata Detector::detectMetadata(const std::string& project_path) {
    PackageMetadata meta;

    // Read package.json if exists
    std::string pkg_path = project_path + "/package.json";
    if (fs::exists(pkg_path)) {
        try {
            std::ifstream f(pkg_path);
            nlohmann::json pkg = nlohmann::json::parse(f);
            if (pkg.contains("name") && pkg["name"].is_string())
                meta.name = pkg["name"].get<std::string>();
            if (pkg.contains("version") && pkg["version"].is_string())
                meta.version = pkg["version"].get<std::string>();
            if (pkg.contains("description") && pkg["description"].is_string())
                meta.description = pkg["description"].get<std::string>();
        } catch (...) {
            // Failed to parse package.json, continue with empty metadata
        }
    }

    // Scan for icon files
    std::vector<std::string> icon_candidates = {
        project_path + "/public/icon.png",
        project_path + "/public/favicon.ico",
        project_path + "/public/logo.png",
        project_path + "/src/assets/icon.png",
        project_path + "/app/favicon.ico",
    };
    for (const auto& path : icon_candidates) {
        if (fs::exists(path)) {
            meta.iconPath = path;
            break;
        }
    }

    return meta;
}

ProjectValidation Detector::validateProjectRoot(const std::string& root, Bundler bundler) {
    ProjectValidation result;
    result.projectRoot = root;
    result.allPassed = true;

    // 1. package.json check
    {
        ValidationCheck check;
        check.id = "package_json";
        check.label = "package.json found";
        check.passed = fs::exists(root + "/package.json");
        check.fixAction = "";
        check.fixLabel = "";
        result.checks.push_back(check);
        if (!check.passed) result.allPassed = false;
    }

    // 2. Config file check (bundler-specific)
    {
        ValidationCheck check;
        check.id = "config_file";
        check.passed = false;
        check.fixAction = "";
        check.fixLabel = "";

        switch (bundler) {
            case Bundler::NextSSR:
                check.label = "Next.js config file found";
                check.passed = fs::exists(root + "/next.config.js") ||
                               fs::exists(root + "/next.config.mjs") ||
                               fs::exists(root + "/next.config.ts");
                break;
            case Bundler::NuxtSSR:
                check.label = "Nuxt config file found";
                check.passed = fs::exists(root + "/nuxt.config.js") ||
                               fs::exists(root + "/nuxt.config.ts");
                break;
            case Bundler::AngularUniversal:
                check.label = "Angular config file found";
                check.passed = fs::exists(root + "/angular.json");
                break;
            case Bundler::TanStackStart:
                check.label = "TanStack Start config found";
                check.passed = fs::exists(root + "/app.config.ts") ||
                               fs::exists(root + "/app.config.js");
                break;
            default:
                check.label = "Config file found";
                check.passed = true;
                break;
        }
        result.checks.push_back(check);
        if (!check.passed) result.allPassed = false;
    }

    // 3. node_modules check
    {
        ValidationCheck check;
        check.id = "node_modules";
        check.label = "node_modules installed";
        check.passed = fs::exists(root + "/node_modules");
        check.fixAction = check.passed ? "" : "npm_install";
        check.fixLabel = check.passed ? "" : "Install Dependencies";
        result.checks.push_back(check);
        if (!check.passed) result.allPassed = false;
    }

    // 4. Build output check (bundler-specific)
    {
        ValidationCheck check;
        check.id = "build_output";
        check.passed = false;
        check.fixAction = "";
        check.fixLabel = "";

        switch (bundler) {
            case Bundler::NextSSR:
                check.label = ".next build output found";
                check.passed = fs::exists(root + "/.next");
                result.buildDir = root + "/.next";
                break;
            case Bundler::NuxtSSR:
                check.label = ".output build output found";
                check.passed = fs::exists(root + "/.output");
                result.buildDir = root + "/.output";
                break;
            case Bundler::AngularUniversal:
                check.label = "dist build output found";
                check.passed = fs::exists(root + "/dist");
                result.buildDir = root + "/dist";
                break;
            case Bundler::TanStackStart:
                check.label = ".output build output found";
                check.passed = fs::exists(root + "/.output");
                result.buildDir = root + "/.output";
                break;
            default:
                check.label = "Build output found";
                check.passed = true;
                result.buildDir = root;
                break;
        }

        if (!check.passed) {
            check.fixAction = "npm_run_build";
            check.fixLabel = "Run Build";
        }
        result.checks.push_back(check);
        if (!check.passed) result.allPassed = false;
    }

    return result;
}

} // namespace pulpy
