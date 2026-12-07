#include "gamend/curl_transport.hpp"

#include <curl/curl.h>

#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>

namespace gamend {
namespace {

std::once_flag curl_ready;

struct Transfer {
  HttpRequest request;
  std::function<void(HttpResponse)> done;
  CURL* easy = nullptr;
  curl_slist* headers = nullptr;
  std::string received;
  char error[CURL_ERROR_SIZE] = {};

  ~Transfer() {
    if (headers != nullptr) curl_slist_free_all(headers);
    if (easy != nullptr) curl_easy_cleanup(easy);
  }
};

size_t collect(char* data, size_t size, size_t count, void* user) {
  static_cast<Transfer*>(user)->received.append(data, size * count);
  return size * count;
}

class CurlTransport final : public HttpTransport {
 public:
  explicit CurlTransport(CaBundle ca_bundle)
      : ca_bundle_(std::move(ca_bundle)), ca_problem_(ca_bundle_.problem()) {
    std::call_once(curl_ready, [] { curl_global_init(CURL_GLOBAL_DEFAULT); });
    multi_ = curl_multi_init();
    worker_ = std::thread([this] { run(); });
  }

  ~CurlTransport() override {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      stopping_ = true;
    }
    curl_multi_wakeup(multi_);
    worker_.join();
    curl_multi_cleanup(multi_);
  }

  void send(HttpRequest request, std::function<void(HttpResponse)> done) override {
    auto transfer = std::make_unique<Transfer>();
    transfer->request = std::move(request);
    transfer->done = std::move(done);
    {
      std::lock_guard<std::mutex> lock(mutex_);
      queue_.push_back(std::move(transfer));
    }
    curl_multi_wakeup(multi_);
  }

 private:
  // Only the worker touches the multi handle and the easy handles; `send`
  // hands transfers over through the queue and wakes it.
  void run() {
    std::deque<std::unique_ptr<Transfer>> active;
    for (;;) {
      std::deque<std::unique_ptr<Transfer>> fresh;
      {
        std::lock_guard<std::mutex> lock(mutex_);
        if (stopping_) break;
        fresh.swap(queue_);
      }
      for (auto& transfer : fresh) {
        if (const char* error = start_error(*transfer)) {
          HttpResponse reply;
          reply.error = error;
          transfer->done(std::move(reply));
        } else {
          active.push_back(std::move(transfer));
        }
      }

      int running = 0;
      curl_multi_perform(multi_, &running);
      int left = 0;
      while (CURLMsg* message = curl_multi_info_read(multi_, &left)) {
        if (message->msg != CURLMSG_DONE) continue;
        CURL* easy = message->easy_handle;
        CURLcode result = message->data.result;
        for (auto it = active.begin(); it != active.end(); ++it) {
          if ((*it)->easy != easy) continue;
          std::unique_ptr<Transfer> transfer = std::move(*it);
          active.erase(it);
          curl_multi_remove_handle(multi_, easy);
          complete(*transfer, result);
          break;
        }
      }
      curl_multi_poll(multi_, nullptr, 0, 1000, nullptr);
    }
    // Stopping: what is still in flight is dropped with its completion, as
    // the interface allows.
    for (auto& transfer : active) curl_multi_remove_handle(multi_, transfer->easy);
  }

  const char* start_error(Transfer& transfer) {
    transfer.easy = curl_easy_init();
    if (transfer.easy == nullptr) return "could not start the request";
    const HttpRequest& request = transfer.request;
    CURL* easy = transfer.easy;
    if (const char* error = trust(easy)) return error;
    curl_easy_setopt(easy, CURLOPT_URL, request.url.c_str());
    curl_easy_setopt(easy, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(easy, CURLOPT_TIMEOUT_MS, static_cast<long>(request.timeout.count()));
    curl_easy_setopt(easy, CURLOPT_ACCEPT_ENCODING, "");
    curl_easy_setopt(easy, CURLOPT_WRITEFUNCTION, collect);
    curl_easy_setopt(easy, CURLOPT_WRITEDATA, &transfer);
    curl_easy_setopt(easy, CURLOPT_ERRORBUFFER, transfer.error);
    for (const auto& [name, value] : request.headers) {
      transfer.headers = curl_slist_append(transfer.headers, (name + ": " + value).c_str());
    }
    // curl adds `Expect: 100-continue` to large bodies; the server would
    // answer it, but it costs a round trip for nothing.
    transfer.headers = curl_slist_append(transfer.headers, "Expect:");
    curl_easy_setopt(easy, CURLOPT_HTTPHEADER, transfer.headers);
    if (request.method == "GET") {
      curl_easy_setopt(easy, CURLOPT_HTTPGET, 1L);
    } else {
      curl_easy_setopt(easy, CURLOPT_CUSTOMREQUEST, request.method.c_str());
    }
    if (!request.body.empty()) {
      curl_easy_setopt(easy, CURLOPT_POSTFIELDSIZE_LARGE,
                       static_cast<curl_off_t>(request.body.size()));
      curl_easy_setopt(easy, CURLOPT_POSTFIELDS, request.body.data());
    }
    curl_easy_setopt(easy, CURLOPT_PRIVATE, &transfer);
    if (curl_multi_add_handle(multi_, easy) != CURLM_OK) return "could not start the request";
    return nullptr;
  }

  // Point the handle at the bundle. A bundle the transport cannot use fails
  // the request; it never falls back to the default trust.
  const char* trust(CURL* easy) const {
    if (!ca_problem_.empty()) return ca_problem_.c_str();
    CURLcode result = CURLE_OK;
    switch (ca_bundle_.kind()) {
      case CaBundle::Kind::Default:
        return nullptr;
      case CaBundle::Kind::File:
        result = curl_easy_setopt(easy, CURLOPT_CAINFO, ca_bundle_.value().c_str());
        break;
      case CaBundle::Kind::Pem: {
#if LIBCURL_VERSION_NUM >= 0x074D00
        // CURL_BLOB_COPY: curl keeps its own copy, so the handle does not
        // borrow the transport's string.
        curl_blob blob{};
        blob.data = const_cast<char*>(ca_bundle_.value().data());
        blob.len = ca_bundle_.value().size();
        blob.flags = CURL_BLOB_COPY;
        result = curl_easy_setopt(easy, CURLOPT_CAINFO_BLOB, &blob);
        break;
#else
        return "this libcurl is older than 7.77 and cannot take a CA bundle as PEM text";
#endif
      }
    }
    return result == CURLE_OK ? nullptr : curl_easy_strerror(result);
  }

  static void complete(Transfer& transfer, CURLcode result) {
    HttpResponse reply;
    if (result == CURLE_OK) {
      long status = 0;
      curl_easy_getinfo(transfer.easy, CURLINFO_RESPONSE_CODE, &status);
      reply.status = static_cast<int>(status);
      reply.body = std::move(transfer.received);
    } else {
      reply.error = transfer.error[0] != '\0' ? transfer.error : curl_easy_strerror(result);
    }
    transfer.done(std::move(reply));
  }

  const CaBundle ca_bundle_;
  const std::string ca_problem_;
  CURLM* multi_ = nullptr;
  std::thread worker_;
  std::mutex mutex_;
  std::deque<std::unique_ptr<Transfer>> queue_;
  bool stopping_ = false;
};

}  // namespace

std::unique_ptr<HttpTransport> make_curl_transport() { return make_curl_transport(CaBundle()); }

std::unique_ptr<HttpTransport> make_curl_transport(std::string ca_bundle_path) {
  return make_curl_transport(CaBundle::file(std::move(ca_bundle_path)));
}

std::unique_ptr<HttpTransport> make_curl_transport(CaBundle ca_bundle) {
  return std::make_unique<CurlTransport>(std::move(ca_bundle));
}

}  // namespace gamend
