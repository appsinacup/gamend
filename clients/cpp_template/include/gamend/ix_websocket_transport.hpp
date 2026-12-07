// The IXWebSocket transport (CMake option `GAMEND_WITH_IXWEBSOCKET`, on by
// default). IXWebSocket runs the socket on its own thread; its automatic
// reconnect is off, since reconnecting (with a fresh token, and rejoining
// the topics) is the realtime layer's job.
#pragma once

#include <memory>
#include <string>

#include "gamend/ca_bundle.hpp"
#include "gamend/export.hpp"
#include "gamend/transport.hpp"

namespace gamend {

GAMEND_EXPORT std::unique_ptr<WebSocketTransport> make_ix_websocket_transport();

/// Verify WSS using the certificates in a PEM file at ca_bundle_path.
/// An empty path uses IXWebSocket's system trust configuration.
GAMEND_EXPORT std::unique_ptr<WebSocketTransport> make_ix_websocket_transport(
    std::string ca_bundle_path);

/// Verify WSS using `ca_bundle`: `CaBundle::file(path)` or
/// `CaBundle::pem(text)`.
GAMEND_EXPORT std::unique_ptr<WebSocketTransport> make_ix_websocket_transport(
    CaBundle ca_bundle);

}  // namespace gamend
