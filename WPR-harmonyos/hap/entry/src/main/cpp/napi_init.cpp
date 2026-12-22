// Minimal HarmonyOS native probe for the WPR -> HarmonyOS port.
//
// Goal: determine on real HarmonyOS 7.0 hardware whether a dlopen'd
// interpreter-only Mono .so can load and execute IL from a managed assembly,
// without ever generating machine code at runtime.
//
// Hard constraint: HarmonyOS 5.0+ forbids anonymous mmap(PROT_EXEC).
// Our desktop experiment (tools/mono_interp_probe.sh) showed that stock
// Mono 6.12 --interpreter still creates 2 anonymous RWX mappings, so the
// libmonointerp.so used here must be built with `--enable-minimal=jit
// --enable-interpreter` and patched to remove those allocations before this
// probe can succeed. `probeRuntime()` reports the baseline on device first.

#include <napi/native_api.h>
#include <dlfcn.h>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>

namespace {

// Count anonymous executable mappings in our own process (no pathname column).
int countAnonymousExecMappings() {
    std::ifstream maps("/proc/self/maps");
    if (!maps) return -1;
    int count = 0;
    std::string line;
    while (std::getline(maps, line)) {
        std::istringstream iss(line);
        std::string range, perms, tok;
        int fields = 0;
        while (iss >> tok) ++fields;
        // /proc/self/maps: range perms offset dev inode [pathname]
        // Anonymous mappings have exactly 5 fields (no pathname).
        iss.clear();
        iss.str(line);
        iss >> range >> perms;
        if (perms.find('x') != std::string::npos && fields == 5) {
            ++count;
        }
    }
    return count;
}

// Mono C ABI entry points resolved via dlsym (no JIT, no dynamic stubs).
extern "C" {
typedef void* (*MonoInitVersionFn)(const char*, const char*);
typedef void* (*MonoAssemblyOpenFn)(const char*, void*);
typedef void* (*MonoAssemblyGetImageFn)(void*);
typedef void* (*MonoClassFromNameFn)(void*, const char*, const char*);
typedef void* (*MonoClassGetMethodFromNameFn)(void*, const char*, int);
typedef void* (*MonoRuntimeInvokeFn)(void*, void*, void**, void**);
typedef void* (*MonoObjectUnboxFn)(void*);
}

std::string gStatus = "not probed";

napi_value toNapiString(napi_env env, const std::string& s) {
    napi_value out;
    napi_create_string_utf8(env, s.c_str(), s.size(), &out);
    return out;
}

napi_value ProbeRuntime(napi_env env, napi_callback_info info) {
    std::ostringstream oss;
    int anon = countAnonymousExecMappings();
    oss << "anonymous executable mappings: " << anon << "\n";

    void* handle = dlopen("libmonointerp.so", RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        oss << "dlopen(libmonointerp.so): FAILED\n" << dlerror() << "\n"
            << "Stage interpreter-only Mono .so in entry/libs/arm64-v8a/ first.\n";
    } else {
        oss << "dlopen(libmonointerp.so): OK\n";
        void* sym = dlsym(handle, "mono_jit_init_version");
        oss << "mono_jit_init_version: " << (sym ? "found" : "missing") << "\n";
        dlclose(handle);
    }
    gStatus = oss.str();
    return toNapiString(env, gStatus);
}

napi_value RunIlProbe(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    char path[1024] = {0};
    size_t len = 0;
    if (argc < 1 || napi_get_value_string_utf8(env, argv[0], path, sizeof(path), &len) != napi_ok) {
        return toNapiString(env, "usage: runIlProbe(assemblyPath)");
    }

    void* handle = dlopen("libmonointerp.so", RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        return toNapiString(env, std::string("dlopen failed: ") + dlerror());
    }

    auto init_version = reinterpret_cast<MonoInitVersionFn>(dlsym(handle, "mono_jit_init_version"));
    auto assembly_open = reinterpret_cast<MonoAssemblyOpenFn>(dlsym(handle, "mono_assembly_open"));
    auto get_image = reinterpret_cast<MonoAssemblyGetImageFn>(dlsym(handle, "mono_assembly_get_image"));
    auto class_from_name = reinterpret_cast<MonoClassFromNameFn>(dlsym(handle, "mono_class_from_name"));
    auto get_method = reinterpret_cast<MonoClassGetMethodFromNameFn>(dlsym(handle, "mono_class_get_method_from_name"));
    auto runtime_invoke = reinterpret_cast<MonoRuntimeInvokeFn>(dlsym(handle, "mono_runtime_invoke"));
    auto unbox = reinterpret_cast<MonoObjectUnboxFn>(dlsym(handle, "mono_object_unbox"));

    if (!init_version || !assembly_open || !get_image || !class_from_name ||
        !get_method || !runtime_invoke || !unbox) {
        dlclose(handle);
        return toNapiString(env, "required Mono C API symbols missing");
    }

    void* domain = init_version("wpr-ohos", "v4.0.30319");
    void* assembly = assembly_open(path, nullptr);
    if (!domain || !assembly) {
        dlclose(handle);
        return toNapiString(env, "mono_jit_init_version or mono_assembly_open failed");
    }

    void* image = get_image(assembly);
    void* klass = class_from_name(image, "Probe", "Entry");
    void* method = klass ? get_method(klass, "Run", 0) : nullptr;
    if (!method) {
        dlclose(handle);
        return toNapiString(env, "Probe.Entry.Run() not found in assembly");
    }

    void* exc = nullptr;
    void* result = runtime_invoke(method, nullptr, nullptr, &exc);
    if (exc || !result) {
        dlclose(handle);
        return toNapiString(env, "IL execution threw an exception");
    }
    int value = *static_cast<int*>(unbox(result));
    dlclose(handle);
    return toNapiString(env, "IL executed OK, Probe.Entry.Run() = " + std::to_string(value));
}

napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"probeRuntime", nullptr, ProbeRuntime, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runIlProbe", nullptr, RunIlProbe, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}

static napi_module wprinterpModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "wprinterp",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterWprInterpModule() {
    napi_module_register(&wprinterpModule);
}

} // namespace
