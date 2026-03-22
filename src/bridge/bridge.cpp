#include "pulpy/bridge.h"
#include <iostream>

namespace pulpy {

void Bridge::registerModule(const std::string& module, BridgeHandler handler) {
    modules_[module] = handler;
}

void Bridge::handleMessage(const std::string& module, const std::string& method,
                           const std::string& params, const std::string& callbackId,
                           BridgeCallback callback) {
    auto it = modules_.find(module);
    if (it == modules_.end()) {
        callback("{\"error\": \"Unknown module: " + module + "\"}");
        return;
    }

    it->second(method, params, callback);
}

std::string Bridge::getInjectedJS() {
    return R"JS(
    window.pulpy = (function() {
        let callbackId = 0;
        const callbacks = {};

        // Called by native code to resolve promises
        window.__pulpy_resolve = function(id, result) {
            if (callbacks[id]) {
                callbacks[id].resolve(JSON.parse(result));
                delete callbacks[id];
            }
        };

        window.__pulpy_reject = function(id, error) {
            if (callbacks[id]) {
                callbacks[id].reject(new Error(error));
                delete callbacks[id];
            }
        };

        function invoke(module, method, params) {
            return new Promise(function(resolve, reject) {
                const id = String(callbackId++);
                callbacks[id] = { resolve: resolve, reject: reject };
                window.webkit.messageHandlers.pulpy.postMessage({
                    module: module,
                    method: method,
                    params: params || {},
                    callbackId: id
                });
            });
        }

        return {
            fs: {
                readFile: function(path) {
                    return invoke('fs', 'readFile', { path: path });
                },
                writeFile: function(path, content) {
                    return invoke('fs', 'writeFile', { path: path, content: content });
                },
                exists: function(path) {
                    return invoke('fs', 'exists', { path: path });
                },
                readDir: function(path) {
                    return invoke('fs', 'readDir', { path: path });
                }
            },

            window: {
                setTitle: function(title) {
                    return invoke('window', 'setTitle', { title: title });
                },
                setSize: function(width, height) {
                    return invoke('window', 'setSize', { width: width, height: height });
                },
                minimize: function() {
                    return invoke('window', 'minimize', {});
                },
                toggleFullscreen: function() {
                    return invoke('window', 'toggleFullscreen', {});
                }
            },

            notification: {
                send: function(title, body) {
                    return invoke('notification', 'send', { title: title, body: body });
                }
            },

            clipboard: {
                read: function() {
                    return invoke('clipboard', 'read', {});
                },
                write: function(text) {
                    return invoke('clipboard', 'write', { text: text });
                }
            },

            system: {
                platform: function() {
                    return invoke('system', 'platform', {});
                },
                version: function() {
                    return invoke('system', 'version', {});
                }
            },

            dialog: {
                openFolder: function() {
                    return invoke('dialog', 'openFolder', {});
                },
                openFile: function() {
                    return invoke('dialog', 'openFile', {});
                }
            },

            pack: {
                run: function(inputPath, config) {
                    return invoke('pack', 'run', {
                        inputPath: inputPath,
                        name: config.name,
                        version: config.version,
                        width: config.width,
                        height: config.height,
                        framework: config.framework || 'vanilla',
                        bundler: config.bundler || 'none',
                        mode: config.mode || 'static',
                        platforms: config.platforms || 'macos',
                        fullscreen: config.fullscreen || 'false',
                        devKit: config.devKit || 'false',
                        outputDir: config.outputDir || '',
                        iconPath: config.iconPath || '',
                        envVars: config.envVars || ''
                    });
                },
                validate: function(projectRoot, bundler) {
                    return invoke('pack', 'validate', { projectRoot: projectRoot, bundler: bundler });
                },
                runCommand: function(projectRoot, command) {
                    return invoke('pack', 'runCommand', { projectRoot: projectRoot, command: command });
                },
                detectMetadata: function(projectRoot) {
                    return invoke('pack', 'detectMetadata', { projectRoot: projectRoot });
                },
                detectEnv: function(projectRoot) {
                    return invoke('pack', 'detectEnv', { projectRoot: projectRoot });
                },
                openInFinder: function(path) {
                    return invoke('pack', 'openInFinder', { path: path });
                },
                onProgress: function(handler) {
                    window.__pulpy_progress = handler;
                }
            }
        };
    })();
    )JS";
}

} // namespace pulpy
