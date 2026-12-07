#include "gamend/ix_websocket_transport.hpp"

#include <ixwebsocket/IXNetSystem.h>
#include <ixwebsocket/IXWebSocket.h>

#include <memory>
#include <mutex>
#include <string>
#include <utility>

namespace gamend {
namespace {

std::once_flag net_ready;

class IxWebSocketTransport final : public WebSocketTransport {
 public:
  explicit IxWebSocketTransport(CaBundle ca_bundle) : ca_problem_(ca_bundle.problem()) {
    // Winsock on Windows; nothing elsewhere.
    std::call_once(net_ready, [] { ix::initNetSystem(); });
    socket_.disableAutomaticReconnection();
    if (ca_bundle.kind() == CaBundle::Kind::Default || !ca_problem_.empty()) return;
    std::string ca_file = ca_bundle.value();
    // IXWebSocket reserves these values for TLS modes. Here they are paths.
    if (ca_bundle.kind() == CaBundle::Kind::File && (ca_file == "NONE" || ca_file == "SYSTEM")) {
      ca_file.insert(0, "./");
    }
    // IXWebSocket reads a caFile holding a -----BEGIN CERTIFICATE----- block
    // as the certificates themselves (OpenSSL, mbedTLS, Network.framework),
    // which CaBundle::problem() has already checked PEM text for.
    tls_options_.caFile = std::move(ca_file);
    socket_.setTLSOptions(tls_options_);
  }

  ~IxWebSocketTransport() override { socket_.stop(); }

  void open(const std::string& url, WebSocketHandlers handlers) override {
    socket_.stop();
    if (!ca_problem_.empty()) {
      if (handlers.on_error) handlers.on_error(ca_problem_);
      return;
    }
#if defined(IXWEBSOCKET_USE_SECURE_TRANSPORT)
    if (!tls_options_.isUsingSystemDefaults()) {
      if (handlers.on_error) {
        handlers.on_error("IXWebSocket Secure Transport does not support custom CA bundles");
      }
      return;
    }
#endif
    socket_.setUrl(url);
    socket_.setOnMessageCallback(
        [handlers = std::move(handlers)](const ix::WebSocketMessagePtr& message) {
          switch (message->type) {
            case ix::WebSocketMessageType::Open:
              if (handlers.on_open) handlers.on_open();
              break;
            case ix::WebSocketMessageType::Message:
              if (message->binary) {
                if (handlers.on_binary) handlers.on_binary(message->str);
              } else if (handlers.on_text) {
                handlers.on_text(message->str);
              }
              break;
            case ix::WebSocketMessageType::Close:
              if (handlers.on_close) {
                handlers.on_close(message->closeInfo.code, message->closeInfo.reason);
              }
              break;
            case ix::WebSocketMessageType::Error:
              if (handlers.on_error) handlers.on_error(message->errorInfo.reason);
              break;
            default:
              break;
          }
        });
    socket_.start();
  }

  void send_text(std::string frame) override { socket_.sendText(frame); }

  void close() override { socket_.stop(); }

 private:
  const std::string ca_problem_;
  ix::SocketTLSOptions tls_options_;
  ix::WebSocket socket_;
};

}  // namespace

std::unique_ptr<WebSocketTransport> make_ix_websocket_transport() {
  return make_ix_websocket_transport(CaBundle());
}

std::unique_ptr<WebSocketTransport> make_ix_websocket_transport(std::string ca_bundle_path) {
  return make_ix_websocket_transport(CaBundle::file(std::move(ca_bundle_path)));
}

std::unique_ptr<WebSocketTransport> make_ix_websocket_transport(CaBundle ca_bundle) {
  return std::make_unique<IxWebSocketTransport>(std::move(ca_bundle));
}

}  // namespace gamend
