#ifndef _GNU_SOURCE
#define _GNU_SOURCE 1
#endif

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
#include <cstdlib>
#include <unistd.h>
#include <mutex>
#include <thread>
#include <signal.h>
#include <ucontext.h>
#include <execinfo.h>
#include <fcntl.h>
#include <cstdint>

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
typedef void (*MonoSetAotModeFn)(int);
typedef void (*MonoSetAssembliesPathFn)(const char*);
typedef void* (*MonoObjectToStringFn)(void*, void**);
typedef char* (*MonoStringToUtf8Fn)(void*);
typedef void (*MonoFreeFn)(void*);
typedef void* (*MonoThreadAttachFn)(void*);
typedef int (*SDLSetHintFn)(const char*, const char*);
typedef int (*SDLInitFn)(unsigned int);
typedef int (*SDLTouchAddFn)(long long, int, const char*);
typedef int (*SDLSendTouchFn)(long long, long long, void*, int, float, float, float);
typedef int (*SDLSendTouchMotionFn)(long long, long long, void*, float, float, float);
typedef unsigned int (*SDLWasInitFn)(unsigned int);
typedef int (*SDLGetNumTouchDevicesFn)();
}

std::string gStatus = "not probed";

static void* g_mono_handle = nullptr;
static void* g_mono_domain = nullptr;
static MonoAssemblyOpenFn g_assembly_open = nullptr;
static MonoAssemblyGetImageFn g_get_image = nullptr;
static MonoClassFromNameFn g_class_from_name = nullptr;
static MonoClassGetMethodFromNameFn g_get_method = nullptr;
static MonoRuntimeInvokeFn g_runtime_invoke = nullptr;
static MonoObjectUnboxFn g_unbox = nullptr;
static MonoSetAssembliesPathFn g_set_assemblies_path = nullptr;
static MonoObjectToStringFn g_object_to_string = nullptr;
static MonoStringToUtf8Fn g_string_to_utf8 = nullptr;
static MonoFreeFn g_mono_free = nullptr;
static MonoThreadAttachFn g_thread_attach = nullptr;
static thread_local bool g_mono_thread_attached = false;

static std::mutex g_monoInitMutex;
static std::string g_assemblyPaths;

static std::mutex g_fnaStateMutex;
static bool g_fnaRunning = false;
static std::string g_fnaStatus = "FNA not started";

static std::mutex g_wprStateMutex;
static bool g_wprRunning = false;
static std::string g_wprStatus = "尚未启动";

static std::mutex g_logMutex;
static std::string g_logPath;
static std::mutex g_managedLogMutex;
static std::string g_managedLogPath;
static void* g_sdl_handle = nullptr;
static SDLSetHintFn g_sdl_set_hint = nullptr;
static SDLInitFn g_sdl_init = nullptr;
static SDLTouchAddFn g_sdl_add_touch = nullptr;
static SDLSendTouchFn g_sdl_send_touch = nullptr;
static SDLSendTouchMotionFn g_sdl_send_touch_motion = nullptr;
static SDLWasInitFn g_sdl_was_init = nullptr;
static SDLGetNumTouchDevicesFn g_sdl_get_num_touch_devices = nullptr;
static bool g_sdl_touch_added = false;

// Diagnostic build: capture stdout/stderr (Mono/FNA errors) and fatal native
// signals. The crash handler only uses async-safe-ish raw syscalls plus
// dladdr/backtrace, and always re-raises so the OS still terminates/reports it.
static int g_crashFd = -1;
static volatile sig_atomic_t g_inCrash = 0;
alignas(16) static char g_altStack[64 * 1024];

// Called by FnaProbe over P/Invoke. Managed File I/O needs System.Native,
// which the minimal runtime does not provide yet; this writer uses the
// working C++ file path instead.
extern "C" __attribute__((visibility("default"))) void wpr_append_managed_log(const char* message) {
    if (!message || g_managedLogPath.empty()) {
        return;
    }
    std::lock_guard<std::mutex> lock(g_managedLogMutex);
    std::ofstream f(g_managedLogPath, std::ios::app);
    if (f) {
        f << message << "\n";
        f.flush();
    }
}

static std::string dirOf(const char* path) {
    std::string p = path ? path : "";
    auto pos = p.find_last_of("/\\");
    return pos == std::string::npos ? std::string(".") : p.substr(0, pos);
}

napi_value toNapiString(napi_env env, const std::string& s) {
    napi_value out;
    napi_create_string_utf8(env, s.c_str(), s.size(), &out);
    return out;
}

static void appendNativeLog(const std::string& line) {
    if (g_logPath.empty()) {
        return;
    }
    std::lock_guard<std::mutex> lock(g_logMutex);
    std::ofstream f(g_logPath, std::ios::app);
    if (f) {
        f << line << "\n";
        f.flush();
    }
}

static void writeAllFd(int fd, const char* data, size_t len) {
    if (fd < 0 || data == nullptr) {
        return;
    }
    while (len > 0) {
        ssize_t n = write(fd, data, len);
        if (n <= 0) {
            break;
        }
        data += n;
        len -= static_cast<size_t>(n);
    }
}

static void logCrashAddress(int fd, const char* label, uintptr_t addr) {
    char buf[1024];
    Dl_info info;
    int n;
    if (addr != 0 && dladdr(reinterpret_cast<void*>(addr), &info) != 0 && info.dli_fname != nullptr) {
        unsigned long offset = static_cast<unsigned long>(addr - reinterpret_cast<uintptr_t>(info.dli_fbase));
        n = snprintf(buf, sizeof(buf), "%s=%p %s+0x%lx\n", label, reinterpret_cast<void*>(addr), info.dli_fname, offset);
    } else {
        n = snprintf(buf, sizeof(buf), "%s=%p (no module)\n", label, reinterpret_cast<void*>(addr));
    }
    if (n > 0) {
        writeAllFd(fd, buf, static_cast<size_t>(n));
        writeAllFd(STDERR_FILENO, buf, static_cast<size_t>(n));
    }
}

static void crashSignalHandler(int sig, siginfo_t* info, void* context) {
    if (g_inCrash) {
        _exit(128 + sig);
    }
    g_inCrash = 1;
    int fd = g_crashFd;
    unsigned long pc = 0;
    unsigned long lr = 0;
    unsigned long sp = 0;
    unsigned long fault = 0;
    if (context != nullptr) {
        ucontext_t* uc = reinterpret_cast<ucontext_t*>(context);
        pc = static_cast<unsigned long>(uc->uc_mcontext.pc);
        lr = static_cast<unsigned long>(uc->uc_mcontext.regs[30]);
        sp = static_cast<unsigned long>(uc->uc_mcontext.sp);
        fault = static_cast<unsigned long>(uc->uc_mcontext.fault_address);
    }
    if (info != nullptr) {
        fault = reinterpret_cast<unsigned long>(info->si_addr);
    }
    char header[512];
    int n = snprintf(header, sizeof(header),
                     "\n=== CRASH signal=%d code=%d fault=%p pc=%p lr=%p sp=%p ===\n",
                     sig, info != nullptr ? info->si_code : 0,
                     reinterpret_cast<void*>(fault), reinterpret_cast<void*>(pc),
                     reinterpret_cast<void*>(lr), reinterpret_cast<void*>(sp));
    if (n > 0) {
        writeAllFd(fd, header, static_cast<size_t>(n));
        writeAllFd(STDERR_FILENO, header, static_cast<size_t>(n));
    }
    logCrashAddress(fd, "pc", static_cast<uintptr_t>(pc));
    logCrashAddress(fd, "lr", static_cast<uintptr_t>(lr));
    if (fd >= 0) {
        fsync(fd);
    }

    void* frames[64];
    int count = backtrace(frames, 64);
    char line[512];
    for (int i = 0; i < count; ++i) {
        uintptr_t addr = reinterpret_cast<uintptr_t>(frames[i]);
        Dl_info info2;
        if (addr != 0 && dladdr(reinterpret_cast<void*>(addr), &info2) != 0 && info2.dli_fname != nullptr) {
            unsigned long offset = static_cast<unsigned long>(addr - reinterpret_cast<uintptr_t>(info2.dli_fbase));
            n = snprintf(line, sizeof(line), "#%d %p %s+0x%lx\n", i, reinterpret_cast<void*>(addr), info2.dli_fname, offset);
        } else {
            n = snprintf(line, sizeof(line), "#%d %p\n", i, reinterpret_cast<void*>(addr));
        }
        if (n > 0) {
            writeAllFd(fd, line, static_cast<size_t>(n));
            writeAllFd(STDERR_FILENO, line, static_cast<size_t>(n));
        }
    }
    if (fd >= 0) {
        fsync(fd);
    }

    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = SIG_DFL;
    sigemptyset(&sa.sa_mask);
    sigaction(sig, &sa, nullptr);
    raise(sig);
    _exit(128 + sig);
}

static void installCrashHandlers() {
    static bool installed = false;
    if (installed) {
        return;
    }
    installed = true;
    stack_t ss;
    memset(&ss, 0, sizeof(ss));
    ss.ss_sp = g_altStack;
    ss.ss_size = sizeof(g_altStack);
    ss.ss_flags = 0;
    sigaltstack(&ss, nullptr);
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = crashSignalHandler;
    sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigemptyset(&sa.sa_mask);
    int signals[] = {SIGSEGV, SIGBUS, SIGABRT, SIGFPE, SIGILL, SIGTRAP};
    for (int s : signals) {
        sigaction(s, &sa, nullptr);
    }
}

static void redirectStdio(const std::string& dataDir) {
    fflush(nullptr);
    std::string path = dataDir + "/wpr_stdio.log";
    int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0666);
    if (fd < 0) {
        return;
    }
    dup2(fd, STDOUT_FILENO);
    dup2(fd, STDERR_FILENO);
    if (fd > STDERR_FILENO) {
        close(fd);
    }
    setvbuf(stdout, nullptr, _IONBF, 0);
    setvbuf(stderr, nullptr, _IONBF, 0);
    fprintf(stderr, "\n=== WPR stdio session ===\n");
    fflush(stderr);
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

static bool ensureMonoInitialized(const char* assemblyPath, std::string& error) {
    std::lock_guard<std::mutex> initLock(g_monoInitMutex);

    std::string dir = dirOf(assemblyPath);
    std::string baseDir = dir;
    const std::string fnaSuffix = "/fna";
    if (dir.size() > fnaSuffix.size() &&
        dir.compare(dir.size() - fnaSuffix.size(), fnaSuffix.size(), fnaSuffix) == 0) {
        baseDir = dir.substr(0, dir.size() - fnaSuffix.size());
    }
    std::string fnaDir = baseDir + "/fna";
    std::string assemblyPaths = baseDir + ":" + baseDir + "/Facades:" +
                               fnaDir + ":" + fnaDir + "/Facades";

    if (g_mono_domain) {
        // Mono was initialized by another native thread (for example the ArkTS
        // UI thread calling listGames at startup). Any other pthread that wants
        // to open assemblies or invoke managed code must be attached first;
        // otherwise Mono asserts in mono_thread_info_current and aborts when
        // the WPR worker thread starts.
        if (!g_mono_thread_attached && g_thread_attach) {
            g_thread_attach(g_mono_domain);
            g_mono_thread_attached = true;
            appendNativeLog("Mono thread attached to runtime");
        }
        if (g_set_assemblies_path && g_assemblyPaths != assemblyPaths) {
            g_set_assemblies_path(assemblyPaths.c_str());
            g_assemblyPaths = assemblyPaths;
        }
        setenv("MONO_PATH", assemblyPaths.c_str(), 1);
        return true;
    }

    void* handle = dlopen("libmonointerp.so", RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        error = std::string("dlopen failed: ") + dlerror();
        return false;
    }

    auto init_version = reinterpret_cast<MonoInitVersionFn>(dlsym(handle, "mono_jit_init_version"));
    auto assembly_open = reinterpret_cast<MonoAssemblyOpenFn>(dlsym(handle, "mono_assembly_open"));
    auto get_image = reinterpret_cast<MonoAssemblyGetImageFn>(dlsym(handle, "mono_assembly_get_image"));
    auto class_from_name = reinterpret_cast<MonoClassFromNameFn>(dlsym(handle, "mono_class_from_name"));
    auto get_method = reinterpret_cast<MonoClassGetMethodFromNameFn>(dlsym(handle, "mono_class_get_method_from_name"));
    auto runtime_invoke = reinterpret_cast<MonoRuntimeInvokeFn>(dlsym(handle, "mono_runtime_invoke"));
    auto unbox = reinterpret_cast<MonoObjectUnboxFn>(dlsym(handle, "mono_object_unbox"));
    auto set_aot_mode = reinterpret_cast<MonoSetAotModeFn>(dlsym(handle, "mono_jit_set_aot_mode"));
    auto set_assemblies_path = reinterpret_cast<MonoSetAssembliesPathFn>(dlsym(handle, "mono_set_assemblies_path"));
    auto object_to_string = reinterpret_cast<MonoObjectToStringFn>(dlsym(handle, "mono_object_to_string"));
    auto string_to_utf8 = reinterpret_cast<MonoStringToUtf8Fn>(dlsym(handle, "mono_string_to_utf8"));
    auto mono_free = reinterpret_cast<MonoFreeFn>(dlsym(handle, "mono_free"));
    auto thread_attach = reinterpret_cast<MonoThreadAttachFn>(dlsym(handle, "mono_thread_attach"));

    if (!init_version || !assembly_open || !get_image || !class_from_name ||
        !get_method || !runtime_invoke || !unbox || !set_aot_mode || !set_assemblies_path ||
        !thread_attach) {
        dlclose(handle);
        error = "required Mono C API symbols missing";
        return false;
    }

    std::string aotDir;
    Dl_info dli;
    if (dladdr(reinterpret_cast<void*>(&ProbeRuntime), &dli) != 0 && dli.dli_fname) {
        aotDir = dirOf(dli.dli_fname);
    }
    if (access((dir + "/mscorlib.dll").c_str(), R_OK) != 0) {
        dlclose(handle);
        error = "mscorlib.dll missing in " + dir;
        return false;
    }
    if (aotDir.empty() || access((aotDir + "/mscorlib.dll.so").c_str(), R_OK) != 0) {
        dlclose(handle);
        error = "mscorlib.dll.so missing in native lib dir: " + aotDir;
        return false;
    }

    set_assemblies_path(assemblyPaths.c_str());
    setenv("MONO_PATH", assemblyPaths.c_str(), 1);
    setenv("MONO_AOT_PATH", aotDir.c_str(), 1);
    // MONO_AOT_MODE_INTERP: full AOT + interpreter, trampolines come from mscorlib AOT image.
    set_aot_mode(5);
    void* domain = init_version("wpr-ohos", "v4.0.30319");
    if (!domain) {
        dlclose(handle);
        error = "mono_jit_init_version failed (dir=" + dir + ")";
        return false;
    }

    g_mono_handle = handle;
    g_mono_domain = domain;
    g_assembly_open = assembly_open;
    g_get_image = get_image;
    g_class_from_name = class_from_name;
    g_get_method = get_method;
    g_runtime_invoke = runtime_invoke;
    g_unbox = unbox;
    g_set_assemblies_path = set_assemblies_path;
    g_object_to_string = object_to_string;
    g_string_to_utf8 = string_to_utf8;
    g_mono_free = mono_free;
    g_thread_attach = thread_attach;
    // mono_jit_init_version attaches the initializing thread. Other threads
    // come through the early-return path above and are attached there.
    g_mono_thread_attached = true;
    // NOTE: do not call mono_domain_set_config here. In this AOT+interp
    // runtime the call crashes inside ensureMonoInitialized. FNA's
    // GetBaseDirectory fallback handles AppDomain.BaseDirectory == null.
    g_assemblyPaths = assemblyPaths;
    return true;
}

static void setFnaStatus(const std::string& status) {
    {
        std::lock_guard<std::mutex> lock(g_fnaStateMutex);
        g_fnaStatus = status;
    }
    appendNativeLog("[status] " + status);
}

static void clearFnaRunning() {
    std::lock_guard<std::mutex> lock(g_fnaStateMutex);
    g_fnaRunning = false;
}

static std::string invokeStaticInt(const char* assemblyPath,
                                   const char* nameSpace,
                                   const char* className,
                                   const char* methodName,
                                   const char* successPrefix) {
    std::string error;
    if (!ensureMonoInitialized(assemblyPath, error)) {
        return error;
    }

    void* assembly = g_assembly_open(assemblyPath, nullptr);
    if (!assembly) {
        return "mono_assembly_open failed";
    }

    void* image = g_get_image(assembly);
    void* klass = g_class_from_name(image, nameSpace, className);
    void* method = klass ? g_get_method(klass, methodName, 0) : nullptr;
    if (!method) {
        return std::string(nameSpace) + "." + className + "." + methodName + "() not found in assembly";
    }

    void* exc = nullptr;
    void* result = g_runtime_invoke(method, nullptr, nullptr, &exc);
    if (exc || !result) {
        return "static method invocation threw an exception";
    }
    int value = *static_cast<int*>(g_unbox(result));
    return std::string(successPrefix) + nameSpace + "." + className + "." + methodName +
           "() = " + std::to_string(value);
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

    return toNapiString(env, invokeStaticInt(path, "Probe", "Entry", "Run", "IL executed OK, "));
}

napi_value RunWprProbe(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    char path[1024] = {0};
    size_t len = 0;
    if (argc < 1 || napi_get_value_string_utf8(env, argv[0], path, sizeof(path), &len) != napi_ok) {
        return toNapiString(env, "usage: runWprProbe(assemblyPath)");
    }

    std::string result = invokeStaticInt(path, "WPR", "WprHarmonyProbe", "Run", "WPR core loaded, ");
    result += "\nanonymous executable mappings: " + std::to_string(countAnonymousExecMappings());
    return toNapiString(env, result);
}

napi_value RunFna(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value argv[4];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 4) {
        return toNapiString(env, "usage: runFna(surfaceId, width, height, assemblyPath)");
    }

    char surfaceId[64] = {0};
    char path[1024] = {0};
    size_t len = 0;
    int32_t width = 0;
    int32_t height = 0;
    if (napi_get_value_string_utf8(env, argv[0], surfaceId, sizeof(surfaceId), &len) != napi_ok ||
        napi_get_value_int32(env, argv[1], &width) != napi_ok ||
        napi_get_value_int32(env, argv[2], &height) != napi_ok ||
        napi_get_value_string_utf8(env, argv[3], path, sizeof(path), &len) != napi_ok) {
        return toNapiString(env, "runFna argument error");
    }
    if (surfaceId[0] == '\0' || width <= 0 || height <= 0 || path[0] == '\0') {
        return toNapiString(env, "runFna invalid surface or path");
    }

    std::string assemblyDir = dirOf(path);
    std::string baseDir = assemblyDir;
    const std::string fnaSuffix = "/fna";
    if (assemblyDir.size() > fnaSuffix.size() &&
        assemblyDir.compare(assemblyDir.size() - fnaSuffix.size(), fnaSuffix.size(), fnaSuffix) == 0) {
        baseDir = assemblyDir.substr(0, assemblyDir.size() - fnaSuffix.size());
    }
    g_logPath = baseDir + "/fna_native.log";
    std::string managedLogPath = baseDir + "/fna_managed.log";
    g_managedLogPath = managedLogPath;
    appendNativeLog("runFna called");
    appendNativeLog("surface=" + std::string(surfaceId) + " size=" + std::to_string(width) + "x" + std::to_string(height));
    appendNativeLog("assembly=" + std::string(path));

    {
        std::lock_guard<std::mutex> lock(g_fnaStateMutex);
        if (g_fnaRunning) {
            return toNapiString(env, "FNA already running");
        }
        g_fnaRunning = true;
        g_fnaStatus = "FNA starting";
    }
    appendNativeLog("[status] FNA starting");

    setenv("FNA_PROBE_WIDTH", std::to_string(width).c_str(), 1);
    setenv("FNA_PROBE_LOG", managedLogPath.c_str(), 1);
    setenv("FNA_PROBE_HEIGHT", std::to_string(height).c_str(), 1);
    setenv("SDL_VIDEODRIVER", "nativewindow", 1);
    setenv("SDL_NATIVEWINDOW_SURFACE_ID", surfaceId, 1);
    setenv("SDL_NATIVEWINDOW_WIDTH", std::to_string(width).c_str(), 1);
    setenv("SDL_NATIVEWINDOW_HEIGHT", std::to_string(height).c_str(), 1);
    setenv("FNA3D_FORCE_DRIVER", "OpenGL", 1);
    setenv("FNA3D_OPENGL_FORCE_ES3", "1", 1);
    setenv("SDL_OPENGL_ES_DRIVER", "1", 1);

    // Prefer the SDL hint API over environment-only hints. The FNA managed
    // layer and FNA3D read these through SDL_GetHint/SDL_GetHintBoolean.
    void* sdl = dlopen("libSDL2.so", RTLD_NOW | RTLD_LOCAL);
    if (sdl) {
        g_sdl_handle = sdl;
        g_sdl_set_hint = reinterpret_cast<SDLSetHintFn>(dlsym(sdl, "SDL_SetHint"));
        if (g_sdl_set_hint) {
            g_sdl_set_hint("SDL_NATIVEWINDOW_SURFACE_ID", surfaceId);
            g_sdl_set_hint("SDL_NATIVEWINDOW_WIDTH", std::to_string(width).c_str());
            g_sdl_set_hint("SDL_NATIVEWINDOW_HEIGHT", std::to_string(height).c_str());
            g_sdl_set_hint("FNA3D_FORCE_DRIVER", "OpenGL");
            g_sdl_set_hint("FNA3D_OPENGL_FORCE_ES3", "1");
            g_sdl_set_hint("SDL_OPENGL_ES_DRIVER", "1");
            appendNativeLog("SDL_SetHint applied");
        } else {
            appendNativeLog("SDL_SetHint symbol missing");
        }
        // FNAStopwatch uses SDL_GetTicks. Initialize the SDL timer subsystem
        // here (before the managed thread) so the first MediaPlayer timer read
        // in FrameworkDispatcher.Update does not run before SDL_Init.
        g_sdl_init = reinterpret_cast<SDLInitFn>(dlsym(sdl, "SDL_Init"));
        if (g_sdl_init) {
            int initResult = g_sdl_init(0x00000001u);
            appendNativeLog("SDL_Init(timer) result=" + std::to_string(initResult));
        } else {
            appendNativeLog("SDL_Init symbol missing");
        }
    } else {
        appendNativeLog(std::string("dlopen libSDL2.so failed: ") + dlerror());
    }

    std::string assemblyPath(path);
    std::thread([assemblyPath]() {
        std::string error;
        appendNativeLog("FNA thread start");
        setFnaStatus("FNA initializing Mono");
        if (!ensureMonoInitialized(assemblyPath.c_str(), error)) {
            setFnaStatus("FNA init failed: " + error);
            clearFnaRunning();
            return;
        }
        appendNativeLog("Mono initialized");

        void* assembly = g_assembly_open(assemblyPath.c_str(), nullptr);
        if (!assembly) {
            setFnaStatus("FNA mono_assembly_open failed");
            clearFnaRunning();
            return;
        }
        appendNativeLog("assembly opened");

        void* image = g_get_image(assembly);
        void* klass = g_class_from_name(image, "FnaProbe", "Program");
        void* method = klass ? g_get_method(klass, "Run", 0) : nullptr;
        if (!method) {
            setFnaStatus("FnaProbe.Program.Run() not found");
            clearFnaRunning();
            return;
        }
        if (klass) {
            void* managedProbe = g_get_method(klass, "ManagedProbe", 0);
            if (managedProbe) {
                void* probeExc = nullptr;
                void* probeResult = g_runtime_invoke(managedProbe, nullptr, nullptr, &probeExc);
                if (probeExc) {
                    appendNativeLog("ManagedProbe threw");
                } else if (probeResult) {
                    int probeValue = *static_cast<int*>(g_unbox(probeResult));
                    appendNativeLog("ManagedProbe result=" + std::to_string(probeValue));
                } else {
                    appendNativeLog("ManagedProbe returned null");
                }
            } else {
                appendNativeLog("ManagedProbe method not found");
            }
        }
        appendNativeLog("FnaProbe.Program.Run found, invoking");
        setFnaStatus("FNA running");

        void* exc = nullptr;
        void* result = g_runtime_invoke(method, nullptr, nullptr, &exc);
        if (exc) {
            std::string msg = "FNA managed exception";
            if (g_object_to_string && g_string_to_utf8) {
                void* conversionExc = nullptr;
                void* str = g_object_to_string(exc, &conversionExc);
                if (str) {
                    char* utf8 = g_string_to_utf8(str);
                    if (utf8) {
                        msg += ": ";
                        msg += utf8;
                        if (g_mono_free) {
                            g_mono_free(utf8);
                        }
                    }
                }
            }
            if (msg.size() > 4000) {
                msg.resize(4000);
            }
            setFnaStatus(msg);
        } else if (!result) {
            setFnaStatus("FNA Run returned null");
        } else {
            int value = *static_cast<int*>(g_unbox(result));
            setFnaStatus("FNA game exited, result=" + std::to_string(value));
        }
        clearFnaRunning();
    }).detach();

    return toNapiString(env, "FNA starting");
}

napi_value GetFnaStatus(napi_env env, napi_callback_info info) {
    (void)info;
    std::lock_guard<std::mutex> lock(g_fnaStateMutex);
    return toNapiString(env, g_fnaStatus);
}

static std::string managedExceptionText(void* exc) {
    std::string msg = "运行异常";
    if (!exc) {
        return msg;
    }
    if (g_object_to_string && g_string_to_utf8) {
        void* conversionExc = nullptr;
        void* str = g_object_to_string(exc, &conversionExc);
        if (str) {
            char* utf8 = g_string_to_utf8(str);
            if (utf8) {
                msg += ": ";
                msg += utf8;
                if (g_mono_free) {
                    g_mono_free(utf8);
                }
            }
        }
    }
    if (msg.size() > 4000) {
        msg.resize(4000);
    }
    return msg;
}

static void setWprStatus(const std::string& status) {
    {
        std::lock_guard<std::mutex> lock(g_wprStateMutex);
        g_wprStatus = status;
    }
    appendNativeLog("[wpr] " + status);
}

static void clearWprRunning() {
    std::lock_guard<std::mutex> lock(g_wprStateMutex);
    g_wprRunning = false;
}

static void configureWprSdl(const std::string& surfaceId, int width, int height) {
    appendNativeLog("WPR surface param=" + surfaceId + " " + std::to_string(width) + "x" + std::to_string(height));
    setenv("FNA_PROBE_WIDTH", std::to_string(width).c_str(), 1);
    setenv("FNA_PROBE_HEIGHT", std::to_string(height).c_str(), 1);
    setenv("SDL_VIDEODRIVER", "nativewindow", 1);
    setenv("SDL_NATIVEWINDOW_SURFACE_ID", surfaceId.c_str(), 1);
    setenv("SDL_NATIVEWINDOW_WIDTH", std::to_string(width).c_str(), 1);
    setenv("SDL_NATIVEWINDOW_HEIGHT", std::to_string(height).c_str(), 1);
    setenv("FNA3D_FORCE_DRIVER", "OpenGL", 1);
    setenv("FNA3D_OPENGL_FORCE_ES3", "1", 1);
    setenv("SDL_OPENGL_ES_DRIVER", "1", 1);

    const char* envSurface = getenv("SDL_NATIVEWINDOW_SURFACE_ID");
    appendNativeLog(std::string("WPR surface env=") + (envSurface ? envSurface : "(null)"));
    void* sdl = dlopen("libSDL2.so", RTLD_NOW | RTLD_LOCAL);
    if (!sdl) {
        appendNativeLog(std::string("WPR dlopen libSDL2.so failed: ") + dlerror());
        return;
    }
    g_sdl_handle = sdl;
    g_sdl_touch_added = false;
    g_sdl_set_hint = reinterpret_cast<SDLSetHintFn>(dlsym(sdl, "SDL_SetHint"));
    if (g_sdl_set_hint) {
        g_sdl_set_hint("SDL_NATIVEWINDOW_SURFACE_ID", surfaceId.c_str());
        g_sdl_set_hint("SDL_NATIVEWINDOW_WIDTH", std::to_string(width).c_str());
        g_sdl_set_hint("SDL_NATIVEWINDOW_HEIGHT", std::to_string(height).c_str());
        g_sdl_set_hint("FNA3D_FORCE_DRIVER", "OpenGL");
        g_sdl_set_hint("FNA3D_OPENGL_FORCE_ES3", "1");
        g_sdl_set_hint("SDL_OPENGL_ES_DRIVER", "1");
        g_sdl_set_hint("SDL_TOUCH_MOUSE_EVENTS", "0");
        appendNativeLog("WPR SDL_SetHint applied");
    }
    const char* (*sdlGetHint)(const char*) = reinterpret_cast<const char* (*)(const char*)>(dlsym(sdl, "SDL_GetHint"));
    if (sdlGetHint) {
        const char* hintSurface = sdlGetHint("SDL_NATIVEWINDOW_SURFACE_ID");
        appendNativeLog(std::string("WPR surface hint=") + (hintSurface ? hintSurface : "(null)"));
    } else {
        appendNativeLog("WPR SDL_GetHint missing");
    }
    g_sdl_init = reinterpret_cast<SDLInitFn>(dlsym(sdl, "SDL_Init"));
    if (g_sdl_init) {
        int initResult = g_sdl_init(0x00000001u);
        appendNativeLog("WPR SDL_Init(timer) result=" + std::to_string(initResult));
    }
    g_sdl_add_touch = reinterpret_cast<SDLTouchAddFn>(dlsym(sdl, "SDL_AddTouch"));
    g_sdl_send_touch = reinterpret_cast<SDLSendTouchFn>(dlsym(sdl, "SDL_SendTouch"));
    g_sdl_send_touch_motion = reinterpret_cast<SDLSendTouchMotionFn>(dlsym(sdl, "SDL_SendTouchMotion"));
    g_sdl_was_init = reinterpret_cast<SDLWasInitFn>(dlsym(sdl, "SDL_WasInit"));
    g_sdl_get_num_touch_devices = reinterpret_cast<SDLGetNumTouchDevicesFn>(dlsym(sdl, "SDL_GetNumTouchDevices"));
    appendNativeLog("WPR SDL touch symbols: add=" + std::string(g_sdl_add_touch ? "1" : "0") +
                    " send=" + std::string(g_sdl_send_touch ? "1" : "0") +
                    " motion=" + std::string(g_sdl_send_touch_motion ? "1" : "0") +
                    " wasinit=" + std::string(g_sdl_was_init ? "1" : "0"));
}

// HarmonyOS touch bridge. ArkTS forwards XComponent touches as normalized
// coordinates. SDL's touch device is registered lazily after FNA has
// initialized SDL video; SDL then pushes FINGERDOWN/MOTION/UP events that
// FNA's TouchPanel consumes.
napi_value SendTouch(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value argv[4];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 4) {
        return toNapiString(env, "usage: sendTouch(action, fingerId, x, y)");
    }
    int32_t action = 0;
    int32_t fingerId = 0;
    double x = 0.0;
    double y = 0.0;
    if (napi_get_value_int32(env, argv[0], &action) != napi_ok ||
        napi_get_value_int32(env, argv[1], &fingerId) != napi_ok ||
        napi_get_value_double(env, argv[2], &x) != napi_ok ||
        napi_get_value_double(env, argv[3], &y) != napi_ok) {
        return toNapiString(env, "sendTouch argument error");
    }
    if (!g_sdl_add_touch || !g_sdl_send_touch || !g_sdl_send_touch_motion || !g_sdl_was_init) {
        appendNativeLog("touch unavailable");
        return toNapiString(env, "touch unavailable");
    }
    if (!g_sdl_touch_added) {
        // FNA registers the SDL touch device during SDL video init so games
        // that check TouchPanel.GetCapabilities().IsConnected see it. Only add
        // it here as a fallback when no device exists yet.
        int existingDevices = g_sdl_get_num_touch_devices ? g_sdl_get_num_touch_devices() : 0;
        if (existingDevices <= 0) {
            if ((g_sdl_was_init(0x00000020u) & 0x00000020u) == 0) {
                appendNativeLog("touch waiting for SDL video");
                return toNapiString(env, "touch waiting for SDL video");
            }
            if (g_sdl_add_touch(1, 0, "ohos") < 0) {
                return toNapiString(env, "SDL_AddTouch failed");
            }
            appendNativeLog("touch device registered");
        } else {
            appendNativeLog("touch device already registered");
        }
        g_sdl_touch_added = true;
    }
    if (x < 0.0) x = 0.0;
    if (x > 1.0) x = 1.0;
    if (y < 0.0) y = 0.0;
    if (y > 1.0) y = 1.0;
    if (action == 0) {
        appendNativeLog("touch down id=" + std::to_string(fingerId) +
                        " x=" + std::to_string(static_cast<int>(x * 1000)) +
                        " y=" + std::to_string(static_cast<int>(y * 1000)));
    }
    int result = 0;
    if (action == 0) {
        result = g_sdl_send_touch(1, static_cast<long long>(fingerId), nullptr, 1,
                                  static_cast<float>(x), static_cast<float>(y), 1.0f);
    } else if (action == 1) {
        result = g_sdl_send_touch_motion(1, static_cast<long long>(fingerId), nullptr,
                                         static_cast<float>(x), static_cast<float>(y), 1.0f);
    } else {
        result = g_sdl_send_touch(1, static_cast<long long>(fingerId), nullptr, 0,
                                  static_cast<float>(x), static_cast<float>(y), 0.0f);
    }
    if (action == 0 || action == 2) {
        appendNativeLog(std::string("touch ") + (action == 0 ? "down" : "up") +
                        " result=" + std::to_string(result));
    }
    return toNapiString(env, "touch " + std::to_string(result));
}

enum class WprStartMode
{
    RunInstalled,
    RunXap,
    InstallOnly
};

static std::string startWprSession(WprStartMode mode,
                                   const std::string& assemblyPath,
                                   const std::string& surfaceId,
                                   int width,
                                   int height,
                                   const std::string& dataDir,
                                   const std::string& xapDir,
                                   const std::string& productId) {
    const bool runXap = mode == WprStartMode::RunXap;
    const bool installOnly = mode == WprStartMode::InstallOnly;
    const bool useXapDir = runXap || installOnly;

    g_logPath = dataDir + "/wpr_native.log";
    g_managedLogPath = dataDir + "/wpr_host.log";
    appendNativeLog("WPR start requested mode=" + std::string(installOnly ? "install" : (runXap ? "runXap" : "runInstalled")));
    appendNativeLog("assembly=" + assemblyPath + " dataDir=" + dataDir);
    if (useXapDir) {
        appendNativeLog("xapDir=" + xapDir);
    }
    if (!productId.empty()) {
        appendNativeLog("productId=" + productId);
    }

    {
        std::lock_guard<std::mutex> lock(g_wprStateMutex);
        if (g_wprRunning) {
            return "已有任务正在运行";
        }
        g_wprRunning = true;
        if (installOnly) {
            g_wprStatus = "正在导入 XAP…";
        } else if (runXap) {
            g_wprStatus = "正在准备 XAP…";
        } else {
            g_wprStatus = "正在启动…";
        }
    }
    appendNativeLog("[wpr] " + g_wprStatus);

    if (!installOnly) {
        // Diagnostic build: truncate the per-run crash file, then redirect the
        // process stdout/stderr so Mono/FNA/FNA3D errors survive a native crash.
        if (g_crashFd >= 0) {
            close(g_crashFd);
            g_crashFd = -1;
        }
        g_crashFd = open((dataDir + "/wpr_crash.log").c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0666);
        redirectStdio(dataDir);
        appendNativeLog("WPR stdio/crash logging enabled");
    }

    setenv("WPR_DATA_DIR", dataDir.c_str(), 1);
    setenv("WPR_LOG_FILE", (dataDir + "/wpr_host.log").c_str(), 1);
    if (useXapDir) {
        setenv("WPR_XAP_DIR", xapDir.c_str(), 1);
    } else {
        unsetenv("WPR_XAP_DIR");
    }
    if (!productId.empty()) {
        setenv("WPR_PRODUCT_ID", productId.c_str(), 1);
    } else {
        unsetenv("WPR_PRODUCT_ID");
    }
    if (!installOnly) {
        configureWprSdl(surfaceId, width, height);
    }

    std::thread([mode, assemblyPath, dataDir]() {
        const bool installOnly = mode == WprStartMode::InstallOnly;
        const bool runXap = mode == WprStartMode::RunXap;
        appendNativeLog("WPR thread start");
        std::string error;
        if (!ensureMonoInitialized(assemblyPath.c_str(), error)) {
            clearWprRunning();
            setWprStatus("初始化失败: " + error);
            return;
        }
        appendNativeLog("WPR Mono initialized");
        void* assembly = g_assembly_open(assemblyPath.c_str(), nullptr);
        if (!assembly) {
            clearWprRunning();
            setWprStatus("运行库加载失败");
            return;
        }
        appendNativeLog("WPR assembly opened");
        void* image = g_get_image(assembly);
        void* klass = g_class_from_name(image, "WPR", "WprHarmonyHost");
        const char* methodName = installOnly ? "InstallXapOnly" : (runXap ? "RunXap" : "RunInstalled");
        void* method = klass ? g_get_method(klass, methodName, 0) : nullptr;
        if (!method) {
            clearWprRunning();
            setWprStatus(std::string("内部组件缺失: ") + methodName);
            return;
        }
        if (installOnly) {
            setWprStatus("正在准备 XAP（首次导入可能需要一些时间）…");
        } else if (runXap) {
            setWprStatus("正在准备 XAP（首次启动可能需要一些时间）…");
        } else {
            setWprStatus("正在运行");
        }
        void* exc = nullptr;
        void* result = g_runtime_invoke(method, nullptr, nullptr, &exc);
        if (exc) {
            clearWprRunning();
            setWprStatus(managedExceptionText(exc));
        } else if (!result) {
            clearWprRunning();
            setWprStatus("内部调用返回空");
        } else {
            int code = *static_cast<int*>(g_unbox(result));
            clearWprRunning();
            setWprStatus(installOnly ? ("导入完成，结果=" + std::to_string(code))
                                     : ("运行结束，结果=" + std::to_string(code)));
        }
    }).detach();

    if (installOnly) {
        return "XAP import started";
    }
    return runXap ? "XAP install/run started" : "XAP start requested";
}

napi_value RunWpr(napi_env env, napi_callback_info info) {
    size_t argc = 6;
    napi_value argv[6];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 5) {
        return toNapiString(env, "usage: runWpr(assemblyPath, surfaceId, width, height, dataDir[, productId])");
    }
    char path[1024] = {0};
    char surfaceId[64] = {0};
    char dataDir[1024] = {0};
    char productId[256] = {0};
    size_t len = 0;
    int32_t width = 0;
    int32_t height = 0;
    if (napi_get_value_string_utf8(env, argv[0], path, sizeof(path), &len) != napi_ok ||
        napi_get_value_string_utf8(env, argv[1], surfaceId, sizeof(surfaceId), &len) != napi_ok ||
        napi_get_value_int32(env, argv[2], &width) != napi_ok ||
        napi_get_value_int32(env, argv[3], &height) != napi_ok ||
        napi_get_value_string_utf8(env, argv[4], dataDir, sizeof(dataDir), &len) != napi_ok) {
        return toNapiString(env, "runWpr argument error");
    }
    if (argc >= 6) {
        if (napi_get_value_string_utf8(env, argv[5], productId, sizeof(productId), &len) != napi_ok) {
            return toNapiString(env, "runWpr productId argument error");
        }
    }
    if (path[0] == '\0' || surfaceId[0] == '\0' || dataDir[0] == '\0' || width <= 0 || height <= 0) {
        return toNapiString(env, "runWpr invalid arguments");
    }
    return toNapiString(env, startWprSession(WprStartMode::RunInstalled, path, surfaceId, width, height, dataDir, "", productId));
}

napi_value RunXap(napi_env env, napi_callback_info info) {
    size_t argc = 6;
    napi_value argv[6];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 6) {
        return toNapiString(env, "usage: runXap(assemblyPath, surfaceId, width, height, dataDir, xapDir)");
    }
    char path[1024] = {0};
    char surfaceId[64] = {0};
    char dataDir[1024] = {0};
    char xapDir[1024] = {0};
    size_t len = 0;
    int32_t width = 0;
    int32_t height = 0;
    if (napi_get_value_string_utf8(env, argv[0], path, sizeof(path), &len) != napi_ok ||
        napi_get_value_string_utf8(env, argv[1], surfaceId, sizeof(surfaceId), &len) != napi_ok ||
        napi_get_value_int32(env, argv[2], &width) != napi_ok ||
        napi_get_value_int32(env, argv[3], &height) != napi_ok ||
        napi_get_value_string_utf8(env, argv[4], dataDir, sizeof(dataDir), &len) != napi_ok ||
        napi_get_value_string_utf8(env, argv[5], xapDir, sizeof(xapDir), &len) != napi_ok) {
        return toNapiString(env, "runXap argument error");
    }
    if (path[0] == '\0' || surfaceId[0] == '\0' || dataDir[0] == '\0' || xapDir[0] == '\0' ||
        width <= 0 || height <= 0) {
        return toNapiString(env, "runXap invalid arguments");
    }
    return toNapiString(env, startWprSession(WprStartMode::RunXap, path, surfaceId, width, height, dataDir, xapDir, ""));
}

napi_value InstallXap(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value argv[3];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 3) {
        return toNapiString(env, "usage: installXap(assemblyPath, dataDir, xapDir)");
    }
    char path[1024] = {0};
    char dataDir[1024] = {0};
    char xapDir[1024] = {0};
    size_t len = 0;
    if (napi_get_value_string_utf8(env, argv[0], path, sizeof(path), &len) != napi_ok ||
        napi_get_value_string_utf8(env, argv[1], dataDir, sizeof(dataDir), &len) != napi_ok ||
        napi_get_value_string_utf8(env, argv[2], xapDir, sizeof(xapDir), &len) != napi_ok) {
        return toNapiString(env, "installXap argument error");
    }
    if (path[0] == '\0' || dataDir[0] == '\0' || xapDir[0] == '\0') {
        return toNapiString(env, "installXap invalid arguments");
    }
    return toNapiString(env, startWprSession(WprStartMode::InstallOnly, path, "", 0, 0, dataDir, xapDir, ""));
}

napi_value ListGames(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 2) {
        return toNapiString(env, "[]");
    }
    char path[1024] = {0};
    char dataDir[1024] = {0};
    size_t len = 0;
    if (napi_get_value_string_utf8(env, argv[0], path, sizeof(path), &len) != napi_ok ||
        napi_get_value_string_utf8(env, argv[1], dataDir, sizeof(dataDir), &len) != napi_ok) {
        return toNapiString(env, "[]");
    }
    if (path[0] == '\0' || dataDir[0] == '\0') {
        return toNapiString(env, "[]");
    }
    {
        std::lock_guard<std::mutex> lock(g_wprStateMutex);
        if (g_wprRunning) {
            return toNapiString(env, "[]");
        }
    }
    g_logPath = std::string(dataDir) + "/wpr_native.log";
    g_managedLogPath = std::string(dataDir) + "/wpr_host.log";
    setenv("WPR_DATA_DIR", dataDir, 1);
    setenv("WPR_LOG_FILE", (std::string(dataDir) + "/wpr_host.log").c_str(), 1);
    std::string error;
    if (!ensureMonoInitialized(path, error)) {
        appendNativeLog("LIBRARY init failed: " + error);
        return toNapiString(env, "[]");
    }
    void* assembly = g_assembly_open(path, nullptr);
    if (!assembly) {
        appendNativeLog("LIBRARY mono_assembly_open failed");
        return toNapiString(env, "[]");
    }
    void* image = g_get_image(assembly);
    void* klass = g_class_from_name(image, "WPR", "WprHarmonyHost");
    void* method = klass ? g_get_method(klass, "ListInstalledJson", 0) : nullptr;
    if (!method) {
        appendNativeLog("LIBRARY ListInstalledJson method not found");
        return toNapiString(env, "[]");
    }
    void* exc = nullptr;
    void* result = g_runtime_invoke(method, nullptr, nullptr, &exc);
    if (exc) {
        appendNativeLog("LIBRARY exception: " + managedExceptionText(exc));
        return toNapiString(env, "[]");
    }
    if (!result) {
        return toNapiString(env, "[]");
    }
    std::string json;
    if (g_object_to_string && g_string_to_utf8) {
        void* conversionExc = nullptr;
        void* str = g_object_to_string(result, &conversionExc);
        if (str) {
            char* utf8 = g_string_to_utf8(str);
            if (utf8) {
                json = utf8;
                if (g_mono_free) {
                    g_mono_free(utf8);
                }
            }
        }
    }
    if (json.empty()) {
        json = "[]";
    }
    return toNapiString(env, json);
}

napi_value GetWprStatus(napi_env env, napi_callback_info info) {
    (void)info;
    std::lock_guard<std::mutex> lock(g_wprStateMutex);
    return toNapiString(env, g_wprStatus);
}

napi_value RunWprSelfTest(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value argv[2];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 2) {
        return toNapiString(env, "usage: runWprSelfTest(assemblyPath, dataDir)");
    }
    char path[1024] = {0};
    char dataDir[1024] = {0};
    size_t len = 0;
    if (napi_get_value_string_utf8(env, argv[0], path, sizeof(path), &len) != napi_ok ||
        napi_get_value_string_utf8(env, argv[1], dataDir, sizeof(dataDir), &len) != napi_ok) {
        return toNapiString(env, "runWprSelfTest argument error");
    }
    if (path[0] == '\0' || dataDir[0] == '\0') {
        return toNapiString(env, "runWprSelfTest invalid arguments");
    }
    g_logPath = std::string(dataDir) + "/wpr_native.log";
    g_managedLogPath = std::string(dataDir) + "/wpr_host.log";
    setenv("WPR_DATA_DIR", dataDir, 1);
    setenv("WPR_LOG_FILE", (std::string(dataDir) + "/wpr_host.log").c_str(), 1);
    std::string error;
    if (!ensureMonoInitialized(path, error)) {
        return toNapiString(env, "WPR self test init failed: " + error);
    }
    void* assembly = g_assembly_open(path, nullptr);
    if (!assembly) {
        return toNapiString(env, "WPR self test mono_assembly_open failed");
    }
    void* image = g_get_image(assembly);
    void* klass = g_class_from_name(image, "WPR", "WprHarmonyHost");
    void* method = klass ? g_get_method(klass, "SelfTest", 0) : nullptr;
    if (!method) {
        return toNapiString(env, "WPR self test method not found");
    }
    void* exc = nullptr;
    void* result = g_runtime_invoke(method, nullptr, nullptr, &exc);
    if (exc) {
        return toNapiString(env, managedExceptionText(exc));
    }
    if (!result) {
        return toNapiString(env, "WPR self test returned null");
    }
    int code = *static_cast<int*>(g_unbox(result));
    return toNapiString(env, "WPR file self-test result=" + std::to_string(code));
}

// Stop the running WPR game and return to the launcher UI. Invokes
// WPR.WprHarmonyHost.RequestExitGame -> FNA Game.RequestExit().
napi_value RequestWprExit(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv[1];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 1) {
        return toNapiString(env, "usage: requestWprExit(assemblyPath)");
    }
    char path[1024] = {0};
    size_t len = 0;
    if (napi_get_value_string_utf8(env, argv[0], path, sizeof(path), &len) != napi_ok ||
        path[0] == '\0') {
        return toNapiString(env, "requestWprExit invalid arguments");
    }
    {
        std::lock_guard<std::mutex> lock(g_wprStateMutex);
        if (!g_wprRunning) {
            return toNapiString(env, "no game running");
        }
    }
    std::string error;
    if (!ensureMonoInitialized(path, error)) {
        return toNapiString(env, "requestWprExit init failed: " + error);
    }
    void* assembly = g_assembly_open(path, nullptr);
    if (!assembly) {
        return toNapiString(env, "requestWprExit assembly open failed");
    }
    void* image = g_get_image(assembly);
    void* klass = g_class_from_name(image, "WPR", "WprHarmonyHost");
    void* method = klass ? g_get_method(klass, "RequestExitGame", 0) : nullptr;
    if (!method) {
        return toNapiString(env, "requestWprExit method not found");
    }
    void* exc = nullptr;
    g_runtime_invoke(method, nullptr, nullptr, &exc);
    if (exc) {
        return toNapiString(env, "requestWprExit exception: " + managedExceptionText(exc));
    }
    appendNativeLog("WPR exit requested from UI");
    return toNapiString(env, "exit requested");
}

// Delete an installed game by product id (product folder under AppData).
napi_value DeleteGame(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value argv[3];
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc < 3) {
        return toNapiString(env, "usage: deleteGame(assemblyPath, dataDir, productId)");
    }
    char path[1024] = {0};
    char dataDir[1024] = {0};
    char productId[256] = {0};
    size_t len = 0;
    if (napi_get_value_string_utf8(env, argv[0], path, sizeof(path), &len) != napi_ok ||
        napi_get_value_string_utf8(env, argv[1], dataDir, sizeof(dataDir), &len) != napi_ok ||
        napi_get_value_string_utf8(env, argv[2], productId, sizeof(productId), &len) != napi_ok) {
        return toNapiString(env, "deleteGame argument error");
    }
    if (path[0] == '\0' || dataDir[0] == '\0' || productId[0] == '\0') {
        return toNapiString(env, "deleteGame invalid arguments");
    }
    {
        std::lock_guard<std::mutex> lock(g_wprStateMutex);
        if (g_wprRunning) {
            return toNapiString(env, "busy");
        }
    }
    g_logPath = std::string(dataDir) + "/wpr_native.log";
    g_managedLogPath = std::string(dataDir) + "/wpr_host.log";
    setenv("WPR_DATA_DIR", dataDir, 1);
    setenv("WPR_LOG_FILE", (std::string(dataDir) + "/wpr_host.log").c_str(), 1);
    setenv("WPR_DELETE_PRODUCT_ID", productId, 1);
    std::string error;
    if (!ensureMonoInitialized(path, error)) {
        appendNativeLog("DELETE init failed: " + error);
        return toNapiString(env, "delete init failed: " + error);
    }
    void* assembly = g_assembly_open(path, nullptr);
    if (!assembly) {
        appendNativeLog("DELETE mono_assembly_open failed");
        return toNapiString(env, "delete assembly open failed");
    }
    void* image = g_get_image(assembly);
    void* klass = g_class_from_name(image, "WPR", "WprHarmonyHost");
    void* method = klass ? g_get_method(klass, "DeleteGameFromEnv", 0) : nullptr;
    if (!method) {
        appendNativeLog("DELETE DeleteGameFromEnv method not found");
        return toNapiString(env, "delete method not found");
    }
    void* exc = nullptr;
    void* result = g_runtime_invoke(method, nullptr, nullptr, &exc);
    if (exc) {
        appendNativeLog("DELETE exception: " + managedExceptionText(exc));
        return toNapiString(env, "delete exception");
    }
    if (!result) {
        return toNapiString(env, "delete returned null");
    }
    if (g_object_to_string && g_string_to_utf8) {
        void* conversionExc = nullptr;
        void* str = g_object_to_string(result, &conversionExc);
        if (str) {
            char* utf8 = g_string_to_utf8(str);
            if (utf8) {
                std::string value(utf8);
                appendNativeLog("DELETE result=" + value);
                return toNapiString(env, value);
            }
        }
    }
    return toNapiString(env, "delete result unreadable");
}

napi_value Init(napi_env env, napi_value exports) {
    installCrashHandlers();
    napi_property_descriptor desc[] = {
        {"probeRuntime", nullptr, ProbeRuntime, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runIlProbe", nullptr, RunIlProbe, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runWprProbe", nullptr, RunWprProbe, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runFna", nullptr, RunFna, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getFnaStatus", nullptr, GetFnaStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runWpr", nullptr, RunWpr, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runXap", nullptr, RunXap, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"installXap", nullptr, InstallXap, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"listGames", nullptr, ListGames, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getWprStatus", nullptr, GetWprStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runWprSelfTest", nullptr, RunWprSelfTest, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestWprExit", nullptr, RequestWprExit, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"deleteGame", nullptr, DeleteGame, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendTouch", nullptr, SendTouch, nullptr, nullptr, nullptr, napi_default, nullptr},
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
