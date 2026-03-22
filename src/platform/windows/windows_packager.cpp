#ifdef _WIN32

#include "pulpy/packager.h"
#include <iostream>
#include <memory>

namespace pulpy {

class WindowsPackager : public Packager {
public:
    bool package(const std::string& input_path, const AppConfig& config,
                 ProgressCallback progress = nullptr) override {
        std::cerr << "[Pulpy] Windows packaging is not yet implemented.\n";
        std::cerr << "[Pulpy] Please use macOS for now.\n";
        return false;
    }
};

std::unique_ptr<Packager> Packager::create() {
    return std::make_unique<WindowsPackager>();
}

} // namespace pulpy

#endif // _WIN32
