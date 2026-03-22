#pragma once

#include <string>
#include <vector>
#include <utility>
#include <fstream>
#include <filesystem>
#include <ctime>
#include <cstdlib>
#include <algorithm>
#include <regex>

namespace pulpy {

// Escape a string for safe use in shell commands passed to std::system().
// Wraps the value in single quotes and escapes any embedded single quotes.
inline std::string shellEscape(const std::string& s) {
    std::string result = "'";
    for (char c : s) {
        if (c == '\'') {
            result += "'\\''";
        } else {
            result += c;
        }
    }
    result += "'";
    return result;
}

// Sanitize a string for use as a CFBundleIdentifier component.
// Only allows alphanumeric characters and hyphens; spaces become hyphens.
inline std::string sanitizeBundleId(const std::string& s) {
    std::string result;
    for (char c : s) {
        if (std::isalnum(static_cast<unsigned char>(c))) {
            result += c;
        } else if (c == ' ' || c == '_') {
            result += '-';
        } else if (c == '-') {
            result += '-';
        }
        // Other characters are stripped
    }
    return result;
}

// Escape a string for safe embedding in XML/plist values.
inline std::string xmlEscape(const std::string& s) {
    std::string result;
    for (char c : s) {
        switch (c) {
            case '&':  result += "&amp;"; break;
            case '<':  result += "&lt;"; break;
            case '>':  result += "&gt;"; break;
            case '"':  result += "&quot;"; break;
            default:   result += c;
        }
    }
    return result;
}

// Parse a .env file into key-value pairs.
// Handles comments, whitespace trimming, and quote stripping.
inline std::vector<std::pair<std::string, std::string>> parseEnvFile(const std::string& path) {
    std::vector<std::pair<std::string, std::string>> entries;
    std::ifstream envFile(path);
    if (!envFile.is_open()) return entries;

    std::string line;
    while (std::getline(envFile, line)) {
        if (line.empty() || line[0] == '#') continue;
        size_t start = line.find_first_not_of(" \t");
        if (start == std::string::npos) continue;
        line = line.substr(start);
        if (line.empty() || line[0] == '#') continue;

        auto eq = line.find('=');
        if (eq == std::string::npos) continue;

        std::string key = line.substr(0, eq);
        std::string value = line.substr(eq + 1);
        // Trim key
        while (!key.empty() && (key.back() == ' ' || key.back() == '\t')) key.pop_back();
        // Trim value leading whitespace
        size_t vs = value.find_first_not_of(" \t");
        if (vs != std::string::npos) value = value.substr(vs);
        else value = "";
        // Strip surrounding quotes
        if (value.size() >= 2 && ((value.front() == '"' && value.back() == '"') ||
                                  (value.front() == '\'' && value.back() == '\''))) {
            value = value.substr(1, value.size() - 2);
        }
        entries.push_back({key, value});
    }
    return entries;
}

// Validate that a path is within an allowed base directory (sandbox check).
// Returns the canonical path if valid, empty string if not.
inline std::string validatePathInSandbox(const std::string& path,
                                         const std::vector<std::string>& allowed_dirs) {
    try {
        auto canonical = std::filesystem::canonical(path);
        std::string canonical_str = canonical.string();
        for (const auto& dir : allowed_dirs) {
            auto canonical_dir = std::filesystem::canonical(dir);
            std::string dir_str = canonical_dir.string();
            // Check if the canonical path starts with the allowed directory
            if (canonical_str.compare(0, dir_str.size(), dir_str) == 0) {
                // Ensure it's a proper prefix (not just a substring match)
                if (canonical_str.size() == dir_str.size() ||
                    canonical_str[dir_str.size()] == '/') {
                    return canonical_str;
                }
            }
        }
    } catch (...) {
        // canonical() throws if path doesn't exist
    }
    return "";
}

// Build the timestamped output directory path for packaging.
// Format: {base}/{app-name}/{app-name}-DDMMYYYY-HH-MM
// Example: ~/.pulpy/builds/my-app/my-app-01012026-13-24
inline std::string buildOutputPath(const std::string& app_name,
                                    const std::string& explicit_output_dir = "") {
    std::string base_dir;
    if (!explicit_output_dir.empty()) {
        base_dir = explicit_output_dir;
    } else {
        const char* home = std::getenv("HOME");
        if (home) {
            base_dir = std::string(home) + "/.pulpy/builds/" + app_name;
        } else {
            base_dir = "dist/" + app_name;
        }
    }

    // Generate timestamp: DDMMYYYY-HH-MM
    std::time_t now = std::time(nullptr);
    std::tm* lt = std::localtime(&now);
    char ts[20];
    std::strftime(ts, sizeof(ts), "%d%m%Y-%H-%M", lt);

    return base_dir + "/" + app_name + "-" + ts;
}

struct BuildHistoryEntry {
    std::string appName;
    std::string buildDir;
    std::string timestamp;
    std::string appPath;
    std::string dmgPath;
    std::time_t sortTime;
};

inline std::vector<BuildHistoryEntry> getBuildHistory() {
    std::vector<BuildHistoryEntry> entries;

    const char* home = std::getenv("HOME");
    if (!home) return entries;

    std::string basePath = std::string(home) + "/.pulpy/builds";
    if (!std::filesystem::exists(basePath) || !std::filesystem::is_directory(basePath)) {
        return entries;
    }

    // Pattern: {name}-DDMMYYYY-HH-MM
    std::regex timestampRegex("^(.+)-(\\d{2})(\\d{2})(\\d{4})-(\\d{2})-(\\d{2})$");

    for (const auto& appDir : std::filesystem::directory_iterator(basePath)) {
        if (!appDir.is_directory()) continue;
        std::string appDirName = appDir.path().filename().string();

        for (const auto& buildDir : std::filesystem::directory_iterator(appDir.path())) {
            if (!buildDir.is_directory()) continue;
            std::string buildDirName = buildDir.path().filename().string();

            std::smatch match;
            if (!std::regex_match(buildDirName, match, timestampRegex)) continue;

            BuildHistoryEntry entry;
            entry.appName = appDirName;
            entry.buildDir = buildDir.path().string();

            int day = std::stoi(match[2].str());
            int month = std::stoi(match[3].str());
            int year = std::stoi(match[4].str());
            int hour = std::stoi(match[5].str());
            int minute = std::stoi(match[6].str());

            // Build human-readable timestamp
            char tsBuf[20];
            std::snprintf(tsBuf, sizeof(tsBuf), "%02d/%02d/%04d %02d:%02d",
                          day, month, year, hour, minute);
            entry.timestamp = tsBuf;

            // Build sortTime
            std::tm tm = {};
            tm.tm_year = year - 1900;
            tm.tm_mon = month - 1;
            tm.tm_mday = day;
            tm.tm_hour = hour;
            tm.tm_min = minute;
            entry.sortTime = std::mktime(&tm);

            // Check for .app and .dmg files
            for (const auto& file : std::filesystem::directory_iterator(buildDir.path())) {
                std::string ext = file.path().extension().string();
                if (ext == ".app") entry.appPath = file.path().string();
                else if (ext == ".dmg") entry.dmgPath = file.path().string();
            }

            entries.push_back(entry);
        }
    }

    std::sort(entries.begin(), entries.end(), [](const BuildHistoryEntry& a, const BuildHistoryEntry& b) {
        return a.sortTime > b.sortTime;
    });

    return entries;
}

} // namespace pulpy
