// The libcurl HTTP transport (CMake option `GAMEND_WITH_CURL`, on by
// default): one worker thread per transport drives a multi handle, so calls
// run side by side and none of them blocks the game thread.
#pragma once

#include <memory>
#include <string>

#include "gamend/ca_bundle.hpp"
#include "gamend/export.hpp"
#include "gamend/transport.hpp"

namespace gamend {

GAMEND_EXPORT std::unique_ptr<HttpTransport> make_curl_transport();

/// Verify HTTPS using the certificates in a PEM file at ca_bundle_path.
/// An empty path uses libcurl's default trust configuration.
GAMEND_EXPORT std::unique_ptr<HttpTransport> make_curl_transport(std::string ca_bundle_path);

/// Verify HTTPS using `ca_bundle`: `CaBundle::file(path)` or
/// `CaBundle::pem(text)`. PEM text needs libcurl 7.77 or later.
GAMEND_EXPORT std::unique_ptr<HttpTransport> make_curl_transport(CaBundle ca_bundle);

}  // namespace gamend
