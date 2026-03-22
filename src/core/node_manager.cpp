#include "node_manager.h"
#include "core/utils.h"
#include <filesystem>
#include <iostream>
#include <cstdlib>

namespace fs = std::filesystem;

namespace pulpy {

std::string NodeManager::getCacheDir() {
    const char* home = std::getenv("HOME");
    if (!home) home = "/tmp";
    return std::string(home) + "/.pulpy/cache/node";
}

std::string NodeManager::getPlatformId() {
#if defined(__APPLE__)
    #if defined(__aarch64__) || defined(__arm64__)
        return "darwin-arm64";
    #else
        return "darwin-x64";
    #endif
#elif defined(__linux__)
    #if defined(__aarch64__)
        return "linux-arm64";
    #else
        return "linux-x64";
    #endif
#elif defined(_WIN32)
    return "win-x64";
#else
    return "linux-x64";
#endif
}

std::string NodeManager::ensureNode(const std::string& version) {
    std::string cacheDir = getCacheDir();
    std::string nodeBinary = cacheDir + "/node";

#if defined(_WIN32)
    nodeBinary += ".exe";
#endif

    // If already cached, return it
    if (fs::exists(nodeBinary)) {
        std::cout << "[Pulpy] Using cached Node.js: " << nodeBinary << "\n";
        return nodeBinary;
    }

    // Download
    std::cout << "[Pulpy] Node.js not found in cache, downloading v" << version << "...\n";
    fs::create_directories(cacheDir);

    if (!downloadNode(version, cacheDir)) {
        std::cerr << "[Pulpy] Error: Failed to download Node.js\n";
        return "";
    }

    if (!fs::exists(nodeBinary)) {
        std::cerr << "[Pulpy] Error: Node.js binary not found after extraction\n";
        return "";
    }

    // Make executable
#if !defined(_WIN32)
    std::string chmodCmd = "chmod +x " + shellEscape(nodeBinary);
    std::system(chmodCmd.c_str());
#endif

    std::cout << "[Pulpy] Node.js v" << version << " cached at: " << nodeBinary << "\n";
    return nodeBinary;
}

bool NodeManager::downloadNode(const std::string& version, const std::string& destDir) {
    std::string platform = getPlatformId();

    // Determine archive extension
    std::string ext = ".tar.gz";
#if defined(_WIN32)
    ext = ".zip";
#endif

    std::string filename = "node-v" + version + "-" + platform;
    std::string archiveUrl = "https://nodejs.org/dist/v" + version + "/"
                            + filename + ext;

    std::string archivePath = destDir + "/node-download" + ext;

    // Download using curl
    std::cout << "[Pulpy] Downloading: " << archiveUrl << "\n";
    std::string curlCmd = "curl -fSL --progress-bar -o "
                         + shellEscape(archivePath) + " " + shellEscape(archiveUrl);
    int result = std::system(curlCmd.c_str());
    if (result != 0) {
        std::cerr << "[Pulpy] curl failed with exit code: " << result << "\n";
        return false;
    }

    // Extract
    if (!extractNode(archivePath, destDir, version)) {
        return false;
    }

    // Clean up archive
    fs::remove(archivePath);
    return true;
}

bool NodeManager::extractNode(const std::string& archivePath, const std::string& destDir,
                               const std::string& version) {
    std::string platform = getPlatformId();
    std::string dirname = "node-v" + version + "-" + platform;

#if defined(_WIN32)
    // Windows: unzip and copy node.exe
    std::string unzipCmd = "powershell -Command \"Expand-Archive -Path '"
                          + archivePath + "' -DestinationPath '" + destDir + "' -Force\""; // archivePath/destDir are internal paths
    int result = std::system(unzipCmd.c_str());
    if (result != 0) return false;

    std::string nodeSrc = destDir + "/" + dirname + "/node.exe";
    std::string nodeDest = destDir + "/node.exe";
    fs::copy_file(nodeSrc, nodeDest, fs::copy_options::overwrite_existing);
#else
    // Unix: extract tar.gz, pull out the node binary only
    std::string tarCmd = "tar -xzf " + shellEscape(archivePath) + " -C " + shellEscape(destDir)
                        + " " + shellEscape(dirname + "/bin/node") + " 2>/dev/null";
    int result = std::system(tarCmd.c_str());
    if (result != 0) {
        std::cerr << "[Pulpy] tar extraction failed\n";
        return false;
    }

    // Move the node binary to cache root
    std::string nodeSrc = destDir + "/" + dirname + "/bin/node";
    std::string nodeDest = destDir + "/node";

    if (fs::exists(nodeSrc)) {
        fs::rename(nodeSrc, nodeDest);
    } else {
        std::cerr << "[Pulpy] Node binary not found at: " << nodeSrc << "\n";
        return false;
    }
#endif

    // Clean up extracted directory
    fs::remove_all(destDir + "/" + dirname);
    return true;
}

} // namespace pulpy
