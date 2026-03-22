#include "pulpy/config.h"
#include <filesystem>
#include <stdexcept>
#include <algorithm>

namespace fs = std::filesystem;

namespace pulpy {

// --- Utility functions ---

std::vector<Bundler> bundlersForFramework(Framework fw) {
    switch (fw) {
        case Framework::React:
            return { Bundler::Vite, Bundler::NextStatic, Bundler::NextSSR, Bundler::Webpack };
        case Framework::Vue:
            return { Bundler::Vite, Bundler::NuxtStatic, Bundler::NuxtSSR, Bundler::Webpack };
        case Framework::Angular:
            return { Bundler::AngularCLI, Bundler::AngularUniversal };
        case Framework::Vanilla:
            return { Bundler::Vite, Bundler::Webpack, Bundler::None };
    }
    return { Bundler::None };
}

PackMode bundlerToMode(Bundler b) {
    switch (b) {
        case Bundler::NextSSR:
        case Bundler::NuxtSSR:
        case Bundler::AngularUniversal:
        case Bundler::TanStackStart:
            return PackMode::Server;
        default:
            return PackMode::Static;
    }
}

bool isSSRBundler(Bundler b) {
    switch (b) {
        case Bundler::NextSSR:
        case Bundler::NuxtSSR:
        case Bundler::AngularUniversal:
        case Bundler::TanStackStart:
            return true;
        default:
            return false;
    }
}

std::string defaultBuildDir(Bundler b) {
    switch (b) {
        case Bundler::Vite:           return "dist";
        case Bundler::NextStatic:     return "out";
        case Bundler::NextSSR:        return ".next";
        case Bundler::NuxtStatic:     return ".output/public";
        case Bundler::NuxtSSR:        return ".output";
        case Bundler::AngularCLI:     return "dist";
        case Bundler::AngularUniversal: return "dist";
        case Bundler::TanStackStart:  return ".output";
        case Bundler::Webpack:        return "dist";
        case Bundler::None:           return ".";
    }
    return ".";
}

// --- String conversion helpers ---

std::string frameworkToString(Framework fw) {
    switch (fw) {
        case Framework::React:   return "React";
        case Framework::Vue:     return "Vue";
        case Framework::Angular: return "Angular";
        case Framework::Vanilla: return "Vanilla";
    }
    return "Vanilla";
}

std::string bundlerToString(Bundler b) {
    switch (b) {
        case Bundler::Vite:              return "Vite";
        case Bundler::NextStatic:        return "Next.js (Static)";
        case Bundler::NextSSR:           return "Next.js (SSR)";
        case Bundler::NuxtStatic:        return "Nuxt (Static)";
        case Bundler::NuxtSSR:           return "Nuxt (SSR)";
        case Bundler::AngularCLI:        return "Angular CLI";
        case Bundler::AngularUniversal:  return "Angular Universal";
        case Bundler::TanStackStart:     return "TanStack Start";
        case Bundler::Webpack:           return "Webpack";
        case Bundler::None:              return "None";
    }
    return "None";
}

std::string packModeToString(PackMode m) {
    switch (m) {
        case PackMode::Static: return "Static";
        case PackMode::Server: return "Server";
    }
    return "Static";
}

std::string targetPlatformToString(TargetPlatform t) {
    switch (t) {
        case TargetPlatform::macOS:   return "macOS";
        case TargetPlatform::Windows: return "Windows";
        case TargetPlatform::Linux:   return "Linux";
    }
    return "macOS";
}

Framework stringToFramework(const std::string& s) {
    if (s == "react" || s == "React")     return Framework::React;
    if (s == "vue" || s == "Vue")         return Framework::Vue;
    if (s == "angular" || s == "Angular") return Framework::Angular;
    return Framework::Vanilla;
}

Bundler stringToBundler(const std::string& s) {
    if (s == "vite" || s == "Vite")                   return Bundler::Vite;
    if (s == "next-static" || s == "Next.js (Static)") return Bundler::NextStatic;
    if (s == "next-ssr" || s == "Next.js (SSR)")       return Bundler::NextSSR;
    if (s == "nuxt-static" || s == "Nuxt (Static)")    return Bundler::NuxtStatic;
    if (s == "nuxt-ssr" || s == "Nuxt (SSR)")          return Bundler::NuxtSSR;
    if (s == "angular-cli" || s == "Angular CLI")      return Bundler::AngularCLI;
    if (s == "angular-universal" || s == "Angular Universal") return Bundler::AngularUniversal;
    if (s == "tanstack-start" || s == "TanStack Start") return Bundler::TanStackStart;
    if (s == "webpack" || s == "Webpack")              return Bundler::Webpack;
    return Bundler::None;
}

TargetPlatform stringToTargetPlatform(const std::string& s) {
    if (s == "macos" || s == "macOS")     return TargetPlatform::macOS;
    if (s == "windows" || s == "Windows") return TargetPlatform::Windows;
    if (s == "linux" || s == "Linux")     return TargetPlatform::Linux;
    return TargetPlatform::macOS;
}

// --- Config loading ---

AppConfig Config::loadFromDirectory(const std::string& input_path) {
    AppConfig config;

    if (!fs::exists(input_path)) {
        throw std::runtime_error("Input path does not exist: " + input_path);
    }

    std::string entry_path = input_path + "/" + config.entry;
    if (!fs::exists(entry_path)) {
        throw std::runtime_error("index.html not found in: " + input_path);
    }

    return config;
}

AppConfig Config::loadWithWizardData(const std::string& input_path, const AppConfig& wizard) {
    AppConfig config = wizard;

    if (!input_path.empty()) {
        if (!fs::exists(input_path)) {
            throw std::runtime_error("Input path does not exist: " + input_path);
        }
        config.buildOutputDir = input_path;

        // For static mode, verify index.html exists
        if (config.mode == PackMode::Static) {
            std::string entry_path = input_path + "/" + config.entry;
            if (!fs::exists(entry_path)) {
                throw std::runtime_error("index.html not found in: " + input_path);
            }
        }
    }

    // Auto-set mode from bundler if not explicitly set
    config.mode = bundlerToMode(config.bundler);

    return config;
}

} // namespace pulpy
