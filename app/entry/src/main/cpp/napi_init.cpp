// Octave HarmonyOS NAPI bridge: embeds the real GNU Octave 11.3.0 core
// interpreter (liboctave + liboctinterp, cross-compiled for
// aarch64-unknown-linux-ohos / musl with Flang 21 + OpenBLAS LAPACK) and
// exposes synchronous eval() calls to ArkTS.
//
// Flow: initBridge(filesDir) sets OCTAVE_HOME / HOME / TMPDIR and initializes a
// single octave::cli_application + octave::interpreter; eval(code) calls the
// builtin `evalc` through interpreter::feval so printed output is captured and
// the last value returned as JSON (with numeric matrix data for Canvas plots).

#include "napi/native_api.h"

#include <dlfcn.h>
#include <sys/stat.h>
#include <unistd.h>

#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "CMatrix.h"
#include "Matrix.h"
#include "interpreter.h"
#include "octave.h"
#include "ov.h"
#include "ovl.h"
#include "quit.h"

#define BRIDGE_OCTAVE_VERSION "11.3.0"
#define BRIDGE_NAME "octave-ohos-bridge/1.0"

using octave::cli_application;
using octave::interpreter;

static cli_application *g_app = nullptr;
static interpreter *g_interp = nullptr;
static bool g_ready = false;
static std::string g_files_dir;
static std::string g_lib_dir;
static std::string g_init_error;
static std::vector<std::string> g_argv_storage;
static std::vector<char *> g_argv;

static std::string json_escape(const std::string &s) {
  std::string o;
  o.reserve(s.size() + 16);
  for (size_t i = 0; i < s.size(); i++) {
    unsigned char c = static_cast<unsigned char>(s[i]);
    switch (c) {
      case '"': o += "\\\""; break;
      case '\\': o += "\\\\"; break;
      case '\n': o += "\\n"; break;
      case '\r': o += "\\r"; break;
      case '\t': o += "\\t"; break;
      case '\b': o += "\\b"; break;
      case '\f': o += "\\f"; break;
      default:
        if (c < 0x20) {
          char buf[8];
          snprintf(buf, sizeof buf, "\\u%04x", c);
          o += buf;
        } else {
          o += static_cast<char>(c);
        }
    }
  }
  return o;
}

static std::string num_json(double v) {
  if (std::isnan(v) || std::isinf(v)) return "null";
  char buf[48];
  snprintf(buf, sizeof buf, "%.17g", v);
  return std::string(buf);
}

static std::string fmt_scalar(double v) {
  char buf[48];
  snprintf(buf, sizeof buf, "%.10g", v);
  return std::string(buf);
}

static std::string dir_of_file(const char *path) {
  if (!path) return "";
  std::string p(path);
  size_t pos = p.find_last_of('/');
  if (pos == std::string::npos) return ".";
  return p.substr(0, pos);
}

static std::string do_eval(const std::string &code) {
  if (!g_ready || !g_interp) {
    std::string e = g_init_error.empty() ? "Octave interpreter is not initialized" : g_init_error;
    return "{\"ok\":false,\"kind\":\"none\",\"output\":\"\",\"value\":\"\",\"error\":\"" +
           json_escape(e) + "\",\"elapsed_ms\":0}";
  }
  auto t0 = std::chrono::steady_clock::now();
  std::string out, value_s, errmsg, kind = "none";
  long rows = 0, cols = 0;
  bool truncated = false, is_complex = false, has_matrix = false;
  std::vector<double> data, imag;
  bool ok = true;

  try {
    octave_value_list args;
    args(0) = code;
    octave_value_list ret = g_interp->feval("evalc", args, 2);
    if (ret.length() > 0) {
      try {
        if (ret(0).is_string()) out = ret(0).string_value();
      } catch (...) {
      }
    }
    if (ret.length() > 1) {
      octave_value v = ret(1);
      if (!v.is_undefined() && !v.isempty()) {
        if (v.is_string()) {
          kind = "string";
          try {
            value_s = v.string_value();
          } catch (...) {
            kind = "other";
          }
        } else if (v.iscomplex()) {
          kind = "matrix";
          is_complex = true;
          try {
            ComplexMatrix cm = v.complex_matrix_value();
            rows = cm.rows();
            cols = cm.columns();
            const long total = rows * cols;
            const long cap = 4096;
            truncated = total > cap;
            long n = total > cap ? cap : total;
            data.reserve(static_cast<size_t>(n));
            imag.reserve(static_cast<size_t>(n));
            for (long j = 0; j < cols && static_cast<long>(data.size()) < n; j++) {
              for (long i = 0; i < rows && static_cast<long>(data.size()) < n; i++) {
                std::complex<double> z = cm(i, j);
                data.push_back(z.real());
                imag.push_back(z.imag());
              }
            }
            has_matrix = true;
          } catch (...) {
            has_matrix = false;
            kind = "other";
          }
        } else if (v.isnumeric() || v.islogical() || v.isreal()) {
          kind = "matrix";
          try {
            Matrix m = v.matrix_value();
            rows = m.rows();
            cols = m.columns();
            const long total = rows * cols;
            const long cap = 4096;
            truncated = total > cap;
            long n = total > cap ? cap : total;
            data.reserve(static_cast<size_t>(n));
            for (long j = 0; j < cols && static_cast<long>(data.size()) < n; j++) {
              for (long i = 0; i < rows && static_cast<long>(data.size()) < n; i++) {
                data.push_back(m(i, j));
              }
            }
            has_matrix = true;
          } catch (...) {
            has_matrix = false;
            kind = "other";
          }
        } else {
          kind = "other";
        }

        if (has_matrix && kind == "matrix") {
          if (rows == 1 && cols == 1) {
            if (is_complex) {
              double re = data.empty() ? 0.0 : data[0];
              double im = imag.empty() ? 0.0 : imag[0];
              value_s = fmt_scalar(re) + (im >= 0.0 ? " + " : " - ") +
                        fmt_scalar(std::fabs(im)) + "i";
            } else {
              value_s = data.empty() ? "0" : fmt_scalar(data[0]);
            }
          } else if (is_complex) {
            value_s = "[" + std::to_string(rows) + "x" + std::to_string(cols) +
                      " complex matrix]";
          } else if (rows == 1 || cols == 1) {
            long n = rows * cols;
            long show = n > 12 ? 12 : n;
            for (long k = 0; k < show; k++) {
              if (k) value_s += "  ";
              value_s += fmt_scalar(data[static_cast<size_t>(k)]);
            }
            if (n > show) value_s += "  ...";
          } else {
            value_s = "[" + std::to_string(rows) + "x" + std::to_string(cols) + " matrix]";
          }
        }
      }
    }
  } catch (const octave::execution_exception &e) {
    ok = false;
    errmsg = e.what();
  } catch (const std::exception &e) {
    ok = false;
    errmsg = e.what();
  } catch (...) {
    ok = false;
    errmsg = "unknown C++ exception from Octave";
  }

  auto t1 = std::chrono::steady_clock::now();
  long ms = static_cast<long>(
      std::chrono::duration_cast<std::chrono::milliseconds>(t1 - t0).count());

  std::string js = "{\"ok\":";
  js += ok ? "true" : "false";
  js += ",\"kind\":\"" + kind + "\"";
  js += ",\"output\":\"" + json_escape(out) + "\"";
  js += ",\"value\":\"" + json_escape(value_s) + "\"";
  js += ",\"error\":\"" + json_escape(errmsg) + "\"";
  js += ",\"rows\":" + std::to_string(rows);
  js += ",\"cols\":" + std::to_string(cols);
  js += ",\"complex\":";
  js += is_complex ? "true" : "false";
  js += ",\"truncated\":";
  js += truncated ? "true" : "false";
  js += ",\"has_matrix\":";
  js += has_matrix ? "true" : "false";
  if (has_matrix) {
    js += ",\"data\":[";
    for (size_t i = 0; i < data.size(); i++) {
      if (i) js += ",";
      js += num_json(data[i]);
    }
    js += "],\"imag\":[";
    for (size_t i = 0; i < imag.size(); i++) {
      if (i) js += ",";
      js += num_json(imag[i]);
    }
    js += "]";
  }
  js += ",\"elapsed_ms\":" + std::to_string(ms) + "}";
  return js;
}

static std::string ArgString(napi_env env, napi_value v) {
  size_t len = 0;
  if (napi_get_value_string_utf8(env, v, nullptr, 0, &len) != napi_ok) {
    return std::string();
  }
  std::string s(len, '\0');
  size_t copied = 0;
  napi_get_value_string_utf8(env, v, &s[0], len, &copied);
  s.resize(copied);
  return s;
}

static napi_value MakeString(napi_env env, const std::string &s) {
  napi_value out = nullptr;
  napi_create_string_utf8(env, s.c_str(), s.size(), &out);
  return out;
}

static bool init_interpreter(const std::string &files_dir) {
  if (g_ready) return true;
  if (g_interp != nullptr) {
    // previous failed attempt: report cached error
    return false;
  }

  g_files_dir = files_dir;
  Dl_info info;
  memset(&info, 0, sizeof info);
  if (dladdr(reinterpret_cast<void *>(&init_interpreter), &info) != 0 &&
      info.dli_fname != nullptr) {
    g_lib_dir = dir_of_file(info.dli_fname);
  }

  std::string oct_home = files_dir + "/octave";
  std::string tmpdir = files_dir + "/tmp";
  mkdir(tmpdir.c_str(), 0700);

  setenv("OCTAVE_HOME", oct_home.c_str(), 1);
  setenv("OCTAVE_EXEC_HOME", oct_home.c_str(), 1);
  setenv("HOME", files_dir.c_str(), 1);
  setenv("TMPDIR", tmpdir.c_str(), 1);
  setenv("TERM", "dumb", 1);

  // Make dlopen() of bundled .oct modules / sibling libs resolve from the
  // directory this bridge .so was loaded from.
  if (!g_lib_dir.empty()) {
    const char *old = getenv("LD_LIBRARY_PATH");
    std::string lp = g_lib_dir;
    if (old != nullptr && old[0] != '\0') {
      lp += ":";
      lp += old;
    }
    setenv("LD_LIBRARY_PATH", lp.c_str(), 1);
  }

  try {
    g_argv_storage.clear();
    g_argv_storage.push_back("octave");
    g_argv_storage.push_back("--no-gui");
    g_argv_storage.push_back("--quiet");
    g_argv_storage.push_back("--no-history");
    g_argv_storage.push_back("--no-window-system");
    g_argv_storage.push_back("--no-line-editing");
    g_argv_storage.push_back("--no-init-all");
    g_argv.clear();
    for (size_t i = 0; i < g_argv_storage.size(); i++) {
      g_argv.push_back(const_cast<char *>(g_argv_storage[i].c_str()));
    }
    g_argv.push_back(nullptr);

    g_app = new cli_application(static_cast<int>(g_argv_storage.size()), g_argv.data());
    g_interp = &g_app->create_interpreter();
    g_interp->initialize();
    g_ready = true;
    g_init_error.clear();
    return true;
  } catch (const std::exception &e) {
    g_init_error = std::string("interpreter init failed: ") + e.what();
  } catch (...) {
    g_init_error = "interpreter init failed: unknown C++ exception";
  }
  g_interp = nullptr;
  if (g_app != nullptr) {
    delete g_app;
    g_app = nullptr;
  }
  g_ready = false;
  return false;
}

static napi_value InitBridge(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  std::string files_dir = argc > 0 ? ArgString(env, args[0]) : std::string();
  if (files_dir.empty()) {
    return MakeString(env,
                      "{\"ok\":false,\"error\":\"initBridge(filesDir): empty filesDir\"}");
  }
  bool ok = init_interpreter(files_dir);
  std::string js = "{\"ok\":";
  js += ok ? "true" : "false";
  js += ",\"bridge\":\"" BRIDGE_NAME "\"";
  js += ",\"version\":\"" BRIDGE_OCTAVE_VERSION "\"";
  js += ",\"files_dir\":\"" + json_escape(g_files_dir) + "\"";
  js += ",\"lib_dir\":\"" + json_escape(g_lib_dir) + "\"";
  js += ",\"octave_home\":\"" + json_escape(g_files_dir + "/octave") + "\"";
  js += ",\"error\":\"" + json_escape(ok ? "" : g_init_error) + "\"}";
  return MakeString(env, js);
}

static napi_value Eval(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  std::string code = argc > 0 ? ArgString(env, args[0]) : std::string();
  return MakeString(env, do_eval(code));
}

static napi_value Reset(napi_env env, napi_callback_info info) {
  (void)info;
  return MakeString(env, do_eval("clear all; close all;"));
}

static napi_value Version(napi_env env, napi_callback_info info) {
  (void)info;
  std::string js = "{\"bridge\":\"" BRIDGE_NAME "\",\"octave\":\"" BRIDGE_OCTAVE_VERSION
                   "\",\"initialized\":";
  js += g_ready ? "true" : "false";
  js += "}";
  return MakeString(env, js);
}

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor desc[] = {
      {"initBridge", nullptr, InitBridge, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"eval", nullptr, Eval, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"reset", nullptr, Reset, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"version", nullptr, Version, nullptr, nullptr, nullptr, napi_default, nullptr},
  };
  napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
  return exports;
}
EXTERN_C_END

static napi_module octaveBridgeModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "octave_bridge",
    .nm_priv = ((void *)0),
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterOctaveBridgeModule(void) {
  napi_module_register(&octaveBridgeModule);
}
