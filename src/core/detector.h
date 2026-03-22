#pragma once

#include "pulpy/config.h"
#include <string>
#include <vector>

namespace pulpy {

struct PackageMetadata {
    std::string name;
    std::string version;
    std::string description;
    std::string iconPath;
};

struct ValidationCheck {
    std::string id;        // "package_json", "config_file", "node_modules", "build_output"
    std::string label;     // Human-readable description
    bool passed;
    std::string fixAction; // "" = none, "npm_install", "npm_run_build"
    std::string fixLabel;  // "Install Dependencies", "Run Build"
};

struct ProjectValidation {
    bool allPassed;
    std::string projectRoot;
    std::string buildDir;
    std::vector<ValidationCheck> checks;
};

class Detector {
public:
    // Validate build output for the given bundler
    static bool validateBuildOutput(const std::string& path, Bundler bundler, std::string& error);

    // Detect package metadata (name, version, icon) from project directory
    static PackageMetadata detectMetadata(const std::string& project_path);

    // Validate SSR project root: checks package.json, config, node_modules, build output
    static ProjectValidation validateProjectRoot(const std::string& root, Bundler bundler);
};

} // namespace pulpy
