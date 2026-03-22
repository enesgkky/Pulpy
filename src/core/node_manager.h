#pragma once

#include <string>

namespace pulpy {

class NodeManager {
public:
    // Get the path to the cached Node.js binary, downloading if needed
    // Returns empty string on failure
    static std::string ensureNode(const std::string& version = "20.11.1");

    // Get the cache directory (~/.pulpy/cache/node/)
    static std::string getCacheDir();

    // Get the platform identifier (e.g. "darwin-arm64", "linux-x64")
    static std::string getPlatformId();

private:
    static bool downloadNode(const std::string& version, const std::string& destDir);
    static bool extractNode(const std::string& archivePath, const std::string& destDir,
                            const std::string& version);
};

} // namespace pulpy
