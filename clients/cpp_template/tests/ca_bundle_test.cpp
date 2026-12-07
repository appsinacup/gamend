#include <doctest/doctest.h>

#include <chrono>
#include <condition_variable>
#include <mutex>
#include <string>

#include "gamend/ca_bundle.hpp"
#include "gamend/transport.hpp"
#if defined(GAMEND_WITH_CURL)
#include "gamend/curl_transport.hpp"
#endif
#if defined(GAMEND_WITH_IXWEBSOCKET)
#include "gamend/ix_websocket_transport.hpp"
#endif

using gamend::CaBundle;

namespace {

const char* const kPem =
    "-----BEGIN CERTIFICATE-----\n"
    "MIIBszCCAVmgAwIBAgIUEXAMPLE\n"
    "-----END CERTIFICATE-----\n";

// Waits, with a deadline, for a transport's completion on its own thread.
struct Waiter {
  std::mutex mutex;
  std::condition_variable ready;
  bool done = false;
  std::string error;

  void finish(std::string why) {
    std::lock_guard<std::mutex> lock(mutex);
    done = true;
    error = std::move(why);
    ready.notify_all();
  }

  bool wait() {
    std::unique_lock<std::mutex> lock(mutex);
    return ready.wait_for(lock, std::chrono::seconds(5), [this] { return done; });
  }
};

}  // namespace

TEST_CASE("a CA bundle is the default, a file or PEM text") {
  CHECK(CaBundle().kind() == CaBundle::Kind::Default);
  CHECK(CaBundle::file("").kind() == CaBundle::Kind::Default);

  const CaBundle file = CaBundle::file("/etc/ssl/rootCA.pem");
  CHECK(file.kind() == CaBundle::Kind::File);
  CHECK(file.value() == "/etc/ssl/rootCA.pem");
  CHECK(file.problem().empty());

  const CaBundle pem = CaBundle::pem(kPem);
  CHECK(pem.kind() == CaBundle::Kind::Pem);
  CHECK(pem.value() == kPem);
  CHECK(pem.problem().empty());
}

TEST_CASE("PEM text with no certificate is refused, never read as the default") {
  CHECK(CaBundle::pem("").problem() == "the CA bundle's PEM text is empty");
  CHECK(CaBundle::pem("/etc/ssl/rootCA.pem").problem() ==
        "the CA bundle's PEM text has no -----BEGIN CERTIFICATE----- block");
}

#if defined(GAMEND_WITH_CURL)
TEST_CASE("the curl transport fails a request on a refused CA bundle") {
  auto http = gamend::make_curl_transport(CaBundle::pem(""));
  Waiter waiter;
  gamend::HttpRequest request;
  request.method = "GET";
  // Never contacted: the bundle fails the request before it starts.
  request.url = "https://127.0.0.1:9/";
  http->send(request, [&](gamend::HttpResponse reply) { waiter.finish(reply.error); });
  REQUIRE(waiter.wait());
  CHECK(waiter.error == "the CA bundle's PEM text is empty");
}
#endif

#if defined(GAMEND_WITH_IXWEBSOCKET)
TEST_CASE("the IXWebSocket transport fails to open on a refused CA bundle") {
  auto socket = gamend::make_ix_websocket_transport(CaBundle::pem("not a certificate"));
  Waiter waiter;
  gamend::WebSocketHandlers handlers;
  handlers.on_error = [&](std::string error) { waiter.finish(std::move(error)); };
  socket->open("wss://127.0.0.1:9/socket", std::move(handlers));
  REQUIRE(waiter.wait());
  CHECK(waiter.error == "the CA bundle's PEM text has no -----BEGIN CERTIFICATE----- block");
}
#endif
