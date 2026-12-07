// Which certificate authorities a shipped transport trusts: its default, the
// PEM file at a path, or PEM text the game already holds in memory (an
// embedded resource, an Android asset, a console's packaged file read into a
// string). Every choice still verifies the server's certificate and hostname.
#pragma once

#include <string>
#include <utility>

namespace gamend {

class CaBundle {
 public:
  enum class Kind { Default, File, Pem };

  /// The transport's default trust: libcurl's build-time configuration for
  /// HTTP, the operating system's certificates for WebSocket.
  CaBundle() = default;

  /// The certificates in the PEM file at `path`. An empty path is the default.
  static CaBundle file(std::string path) {
    return path.empty() ? CaBundle() : CaBundle(Kind::File, std::move(path));
  }

  /// The certificates in `text`: one or more `-----BEGIN CERTIFICATE-----`
  /// blocks, as a `.pem` file holds them. The transport copies the text.
  static CaBundle pem(std::string text) { return CaBundle(Kind::Pem, std::move(text)); }

  Kind kind() const { return kind_; }
  /// The path for `File`, the PEM text for `Pem`, empty for `Default`.
  const std::string& value() const { return value_; }

  /// Why a transport refuses this bundle, or empty when it takes it. A
  /// refused bundle fails every request and connection with this message
  /// rather than falling back to the default trust.
  std::string problem() const {
    if (kind_ != Kind::Pem) return {};
    if (value_.find(kMarker) == std::string::npos) {
      return value_.empty() ? "the CA bundle's PEM text is empty"
                            : "the CA bundle's PEM text has no -----BEGIN CERTIFICATE----- block";
    }
    return {};
  }

 private:
  static constexpr const char* kMarker = "-----BEGIN CERTIFICATE-----";

  CaBundle(Kind kind, std::string value) : kind_(kind), value_(std::move(value)) {}

  Kind kind_ = Kind::Default;
  std::string value_;
};

}  // namespace gamend
