#pragma once

#include "pulpy/config.h"
#include <string>
#include <vector>

namespace pulpy {

class Wizard {
public:
    // Run the full interactive wizard and return a configured AppConfig
    static AppConfig run();

    // Individual prompt helpers (stdin-based, no ncurses)
    static int promptSelect(const std::string& title,
                            const std::vector<std::string>& options);

    static std::vector<int> promptMultiSelect(const std::string& title,
                                              const std::vector<std::string>& options);

    static std::string promptText(const std::string& prompt,
                                  const std::string& defaultValue = "");

    static bool promptYesNo(const std::string& prompt, bool defaultValue = true);
};

} // namespace pulpy
