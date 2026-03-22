#pragma once

#include "pulpy/bridge.h"
#include <functional>
#include <string>

namespace pulpy {

// Register all native modules on the bridge
void registerNativeModules(Bridge& bridge);

// Set the JS evaluator function (used for progress streaming from background threads)
void setJSEvaluator(std::function<void(const std::string&)> evaluator);

} // namespace pulpy
