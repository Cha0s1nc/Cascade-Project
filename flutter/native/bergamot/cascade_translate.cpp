// The C API Cascade's Flutter app calls through dart:ffi (lib/engine/translator.dart).
// One handle is one loaded model; ct_translate blocks, so Dart calls it from a
// background isolate. Strings in and out are UTF-8.
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

#include "translator/parser.h"
#include "translator/response.h"
#include "translator/service.h"
#include "translator/translation_model.h"

// Not "using namespace": bergamot's Logger then clashes with marian's on MSVC.
using marian::bergamot::BlockingService;
using marian::bergamot::ResponseOptions;
using marian::bergamot::TranslationModel;
using marian::bergamot::parseOptionsFromString;

#ifdef _WIN32
#define CT_API extern "C" __declspec(dllexport)
#else
#define CT_API extern "C" __attribute__((visibility("default")))
#endif

namespace {
struct Handle {
  std::unique_ptr<BlockingService> service;
  std::shared_ptr<TranslationModel> model;
};
}  // namespace

// config_yaml is the model's bergamot config (absolute paths). Returns NULL on
// any failure: a missing file, a bad config, out of memory.
CT_API void *ct_load(const char *config_yaml) {
  try {
    auto h = std::make_unique<Handle>();
    h->service = std::make_unique<BlockingService>(BlockingService::Config{});
    h->model = std::make_shared<TranslationModel>(parseOptionsFromString(config_yaml, /*validate=*/false));
    return h.release();
  } catch (...) {
    return nullptr;
  }
}

// Translates count lines; returns count malloc'd strings (free with
// ct_free_result), or NULL when the engine threw.
CT_API char **ct_translate(void *handle, const char **lines, int count) {
  if (!handle || count <= 0) return nullptr;
  try {
    auto *h = static_cast<Handle *>(handle);
    std::vector<std::string> source(lines, lines + count);
    std::vector<ResponseOptions> options(count);
    auto responses = h->service->translateMultiple(h->model, std::move(source), options);
    auto **out = static_cast<char **>(std::calloc(count, sizeof(char *)));
    for (int i = 0; i < count; i++) {
      const std::string &text = responses[i].getTranslatedText();
      out[i] = static_cast<char *>(std::malloc(text.size() + 1));
      std::memcpy(out[i], text.c_str(), text.size() + 1);
    }
    return out;
  } catch (...) {
    return nullptr;
  }
}

CT_API void ct_free_result(char **result, int count) {
  if (!result) return;
  for (int i = 0; i < count; i++) std::free(result[i]);
  std::free(result);
}

CT_API void ct_unload(void *handle) { delete static_cast<Handle *>(handle); }
