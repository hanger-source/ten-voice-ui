/**
 * JSVM 脚本执行器。
 *
 * 鸿蒙的 JSVM-API 允许在运行期执行动态 JS 代码（eval 被禁，但 JSVM 可以）。
 * Pi Agent 用它可以现场写一段脚本完成能力之外的事。
 */
#include <cstdio>
#include <cstring>
#include <ctime>
#include <string>
#include <dirent.h>
#include <sys/stat.h>
#include <unistd.h>

#include "BasicServicesKit/ohbattery_info.h"
#include <sys/statvfs.h>
#include <ifaddrs.h>
#include <sys/utsname.h>

#include "deviceinfo.h"
#include <netinet/in.h>
#include <arpa/inet.h>

#include "ark_runtime/jsvm.h"
#include "napi/native_api.h"

namespace {

/** 递归清理用的简单 RAII。 */
struct JsVmSession {
    JSVM_VM vm = nullptr;
    JSVM_Env env = nullptr;
    JSVM_VMScope vmScope = nullptr;
    JSVM_EnvScope envScope = nullptr;
    JSVM_HandleScope handleScope = nullptr;
    bool vmOpen = false;
    bool envOpen = false;
    bool scopeOpen = false;
    bool handleOpen = false;

    ~JsVmSession()
    {
        if (handleOpen) {
            OH_JSVM_CloseHandleScope(env, handleScope);
        }
        if (scopeOpen) {
            OH_JSVM_CloseEnvScope(env, envScope);
        }
        if (envOpen) {
            OH_JSVM_DestroyEnv(env);
        }
        if (vmOpen) {
            OH_JSVM_CloseVMScope(vm, vmScope);
            OH_JSVM_DestroyVM(vm);
        }
    }
};

/** 把 JS 异常转成可读文本。 */
std::string TakeException(JSVM_Env env)
{
    JSVM_Value exception = nullptr;
    if (OH_JSVM_GetAndClearLastException(env, &exception) != JSVM_OK || exception == nullptr) {
        return "unknown error";
    }
    JSVM_Value str = nullptr;
    if (OH_JSVM_CoerceToString(env, exception, &str) != JSVM_OK || str == nullptr) {
        return "unknown error";
    }
    char buffer[1024] = {0};
    size_t copied = 0;
    OH_JSVM_GetValueStringUtf8(env, str, buffer, sizeof(buffer) - 1, &copied);
    return std::string(buffer, copied);
}

/** 应用沙箱根目录：由 ArkTS 侧在调用 runScript 前传入。 */
std::string g_sandboxRoot;

void SetSandboxRoot(const std::string &root)
{
    g_sandboxRoot = root;
}

std::string SafePath(const std::string &name)
{
    if (name.empty() || name.find('/') != std::string::npos || name.find("..") != std::string::npos) {
        return "";
    }
    return g_sandboxRoot + "/" + name;
}

std::string ReadArgString(JSVM_Env env, JSVM_Value value)
{
    if (value == nullptr) {
        return "";
    }
    char buffer[4096] = {0};
    size_t copied = 0;
    if (OH_JSVM_GetValueStringUtf8(env, value, buffer, sizeof(buffer) - 1, &copied) != JSVM_OK) {
        return "";
    }
    return std::string(buffer, copied);
}

/** native.storage()：剩余可用空间（MB）。 */
JSVM_Value NativeStorage(JSVM_Env env, JSVM_CallbackInfo info)
{
    int32_t freeMb = -1;
    if (!g_sandboxRoot.empty()) {
        struct statvfs stats;
        if (statvfs(g_sandboxRoot.c_str(), &stats) == 0) {
            freeMb = static_cast<int32_t>((static_cast<uint64_t>(stats.f_bavail) * stats.f_frsize) / (1024 * 1024));
        }
    }
    JSVM_Value out = nullptr;
    OH_JSVM_CreateInt32(env, freeMb, &out);
    return out;
}

/** native.network()：是否有非环回 IPv4 地址（粗略判断联网）。 */
JSVM_Value NativeNetwork(JSVM_Env env, JSVM_CallbackInfo info)
{
    bool connected = false;
    struct ifaddrs *addrs = nullptr;
    if (getifaddrs(&addrs) == 0) {
        for (struct ifaddrs *item = addrs; item != nullptr; item = item->ifa_next) {
            if (item->ifa_addr == nullptr || item->ifa_addr->sa_family != AF_INET) {
                continue;
            }
            struct sockaddr_in *addr = reinterpret_cast<struct sockaddr_in *>(item->ifa_addr);
            if (addr->sin_addr.s_addr != htonl(INADDR_LOOPBACK)) {
                connected = true;
                break;
            }
        }
        freeifaddrs(addrs);
    }
    JSVM_Value out = nullptr;
    OH_JSVM_GetBoolean(env, connected, &out);
    return out;
}

/** native.device()：设备类型（phone/tablet/tv/...）。 */
JSVM_Value NativeDevice(JSVM_Env env, JSVM_CallbackInfo info)
{
    const char *deviceType = OH_GetDeviceType();
    const std::string value = deviceType != nullptr ? deviceType : "unknown";
    JSVM_Value out = nullptr;
    OH_JSVM_CreateStringUtf8(env, value.c_str(), value.size(), &out);
    return out;
}

/** native.system()：系统信息，返回 "sysname release machine"。 */
JSVM_Value NativeSystem(JSVM_Env env, JSVM_CallbackInfo info)
{
    struct utsname uts;
    std::string value = "unknown";
    if (uname(&uts) == 0) {
        value = std::string(uts.sysname) + " " + uts.release + " " + uts.machine;
    }
    JSVM_Value out = nullptr;
    OH_JSVM_CreateStringUtf8(env, value.c_str(), value.size(), &out);
    return out;
}

/** native.fs.write(name, content) */
JSVM_Value NativeFsWrite(JSVM_Env env, JSVM_CallbackInfo info)
{
    size_t argc = 2;
    JSVM_Value argv[2] = {nullptr, nullptr};
    OH_JSVM_GetCbInfo(env, info, &argc, argv, nullptr, nullptr);
    const std::string name = ReadArgString(env, argc >= 1 ? argv[0] : nullptr);
    const std::string content = ReadArgString(env, argc >= 2 ? argv[1] : nullptr);
    const std::string path = SafePath(name);
    std::string result;
    if (path.empty()) {
        result = "ERR: bad name";
    } else {
        FILE *fp = fopen(path.c_str(), "wb");
        if (fp == nullptr) {
            result = "ERR: cannot open";
        } else {
            fwrite(content.data(), 1, content.size(), fp);
            fclose(fp);
            result = "ok";
        }
    }
    JSVM_Value out = nullptr;
    OH_JSVM_CreateStringUtf8(env, result.c_str(), result.size(), &out);
    return out;
}

/** native.fs.read(name) */
JSVM_Value NativeFsRead(JSVM_Env env, JSVM_CallbackInfo info)
{
    size_t argc = 1;
    JSVM_Value argv[1] = {nullptr};
    OH_JSVM_GetCbInfo(env, info, &argc, argv, nullptr, nullptr);
    const std::string name = ReadArgString(env, argc >= 1 ? argv[0] : nullptr);
    const std::string path = SafePath(name);
    std::string result;
    if (path.empty()) {
        result = "ERR: bad name";
    } else {
        FILE *fp = fopen(path.c_str(), "rb");
        if (fp == nullptr) {
            result = "ERR: not found";
        } else {
            char buffer[8192];
            size_t n = fread(buffer, 1, sizeof(buffer) - 1, fp);
            fclose(fp);
            result.assign(buffer, n);
        }
    }
    JSVM_Value out = nullptr;
    OH_JSVM_CreateStringUtf8(env, result.c_str(), result.size(), &out);
    return out;
}

/** native.fs.list() */
JSVM_Value NativeFsList(JSVM_Env env, JSVM_CallbackInfo info)
{
    std::string result;
    DIR *dir = opendir(g_sandboxRoot.c_str());
    if (dir == nullptr) {
        result = "ERR: cannot list";
    } else {
        struct dirent *entry = nullptr;
        while ((entry = readdir(dir)) != nullptr) {
            const std::string name = entry->d_name;
            if (name == "." || name == ".." || name[0] == '.') {
                continue;
            }
            if (!result.empty()) {
                result += ",";
            }
            result += name;
        }
        closedir(dir);
        if (result.empty()) {
            result = "(empty)";
        }
    }
    JSVM_Value out = nullptr;
    OH_JSVM_CreateStringUtf8(env, result.c_str(), result.size(), &out);
    return out;
}

/** native.now()：当前 Unix 秒数。C 直接实现，脚本可直接调。 */
JSVM_Value NativeNow(JSVM_Env env, JSVM_CallbackInfo info)
{
    JSVM_Value result = nullptr;
    OH_JSVM_CreateDouble(env, static_cast<double>(time(nullptr)), &result);
    return result;
}

/** native.battery()：电量百分比（C API 直读，不走 ArkTS）。 */
JSVM_Value NativeBattery(JSVM_Env env, JSVM_CallbackInfo info)
{
    int32_t capacity = OH_BatteryInfo_GetCapacity();
    JSVM_Value result = nullptr;
    OH_JSVM_CreateInt32(env, capacity, &result);
    return result;
}

/** native.charging()：是否在充电。 */
JSVM_Value NativeCharging(JSVM_Env env, JSVM_CallbackInfo info)
{
    BatteryInfo_BatteryPluggedType plugged = OH_BatteryInfo_GetPluggedType();
    JSVM_Value result = nullptr;
    OH_JSVM_GetBoolean(env, plugged != PLUGGED_TYPE_NONE, &result);
    return result;
}

/** 把 C 能力挂到全局 native 对象上。 */
void InstallNativeObject(JSVM_Env env)
{
    JSVM_PropertyDescriptor methods[1] = {};
    static JSVM_CallbackStruct callback = {NativeNow, nullptr};

    // 直接定义 native.now 到全局
    JSVM_Value global = nullptr;
    if (OH_JSVM_GetGlobal(env, &global) != JSVM_OK) {
        return;
    }
    JSVM_Value nativeObj = nullptr;
    if (OH_JSVM_CreateObject(env, &nativeObj) != JSVM_OK) {
        return;
    }
    JSVM_Value nowFn = nullptr;
    if (OH_JSVM_CreateFunction(env, "now", 3, &callback, &nowFn) == JSVM_OK) {
        OH_JSVM_SetNamedProperty(env, nativeObj, "now", nowFn);
    }

    static JSVM_CallbackStruct batteryCallback = {NativeBattery, nullptr};
    JSVM_Value batteryFn = nullptr;
    if (OH_JSVM_CreateFunction(env, "battery", 3, &batteryCallback, &batteryFn) == JSVM_OK) {
        OH_JSVM_SetNamedProperty(env, nativeObj, "battery", batteryFn);
    }

    JSVM_Value fsObj = nullptr;
    if (OH_JSVM_CreateObject(env, &fsObj) == JSVM_OK) {
        static JSVM_CallbackStruct writeCb = {NativeFsWrite, nullptr};
        JSVM_Value writeFn = nullptr;
        if (OH_JSVM_CreateFunction(env, "write", 3, &writeCb, &writeFn) == JSVM_OK) {
            OH_JSVM_SetNamedProperty(env, fsObj, "write", writeFn);
        }
        static JSVM_CallbackStruct readCb = {NativeFsRead, nullptr};
        JSVM_Value readFn = nullptr;
        if (OH_JSVM_CreateFunction(env, "read", 3, &readCb, &readFn) == JSVM_OK) {
            OH_JSVM_SetNamedProperty(env, fsObj, "read", readFn);
        }
        static JSVM_CallbackStruct listCb = {NativeFsList, nullptr};
        JSVM_Value listFn = nullptr;
        if (OH_JSVM_CreateFunction(env, "list", 3, &listCb, &listFn) == JSVM_OK) {
            OH_JSVM_SetNamedProperty(env, fsObj, "list", listFn);
        }
        OH_JSVM_SetNamedProperty(env, nativeObj, "fs", fsObj);
    }

    static JSVM_CallbackStruct chargingCallback = {NativeCharging, nullptr};
    JSVM_Value chargingFn = nullptr;
    if (OH_JSVM_CreateFunction(env, "charging", 3, &chargingCallback, &chargingFn) == JSVM_OK) {
        OH_JSVM_SetNamedProperty(env, nativeObj, "charging", chargingFn);
    }

    static JSVM_CallbackStruct storageCallback = {NativeStorage, nullptr};
    JSVM_Value storageFn = nullptr;
    if (OH_JSVM_CreateFunction(env, "storage", 3, &storageCallback, &storageFn) == JSVM_OK) {
        OH_JSVM_SetNamedProperty(env, nativeObj, "storage", storageFn);
    }

    static JSVM_CallbackStruct deviceCallback = {NativeDevice, nullptr};
    JSVM_Value deviceFn = nullptr;
    if (OH_JSVM_CreateFunction(env, "device", 3, &deviceCallback, &deviceFn) == JSVM_OK) {
        OH_JSVM_SetNamedProperty(env, nativeObj, "device", deviceFn);
    }

    static JSVM_CallbackStruct systemCallback = {NativeSystem, nullptr};
    JSVM_Value systemFn = nullptr;
    if (OH_JSVM_CreateFunction(env, "system", 3, &systemCallback, &systemFn) == JSVM_OK) {
        OH_JSVM_SetNamedProperty(env, nativeObj, "system", systemFn);
    }

    static JSVM_CallbackStruct networkCallback = {NativeNetwork, nullptr};
    JSVM_Value networkFn = nullptr;
    if (OH_JSVM_CreateFunction(env, "network", 3, &networkCallback, &networkFn) == JSVM_OK) {
        OH_JSVM_SetNamedProperty(env, nativeObj, "network", networkFn);
    }

    OH_JSVM_SetNamedProperty(env, global, "native", nativeObj);
    (void)methods;
}

std::string RunJsCode(const std::string &code)
{
    // 包成函数体：模型写的脚本习惯用 return，顶层脚本不允许 return
    const std::string wrapped = "(function(){\n" + code + "\n})()";
    JsVmSession session;

    JSVM_InitOptions initOptions;
    memset(&initOptions, 0, sizeof(initOptions));
    OH_JSVM_Init(&initOptions);

    if (OH_JSVM_CreateVM(nullptr, &session.vm) != JSVM_OK || session.vm == nullptr) {
        return "ERR: create vm failed";
    }
    session.vmOpen = true;

    if (OH_JSVM_OpenVMScope(session.vm, &session.vmScope) != JSVM_OK) {
        return "ERR: open vm scope failed";
    }

    if (OH_JSVM_CreateEnv(session.vm, 0, nullptr, &session.env) != JSVM_OK || session.env == nullptr) {
        return "ERR: create env failed";
    }
    session.envOpen = true;

    if (OH_JSVM_OpenEnvScope(session.env, &session.envScope) != JSVM_OK) {
        return "ERR: open env scope failed";
    }
    session.scopeOpen = true;

    if (OH_JSVM_OpenHandleScope(session.env, &session.handleScope) != JSVM_OK) {
        return "ERR: open handle scope failed";
    }
    session.handleOpen = true;

    InstallNativeObject(session.env);

    // CompileScript 要吃 JS 字符串值，不是 char*
    JSVM_Value sourceValue = nullptr;
    if (OH_JSVM_CreateStringUtf8(session.env, wrapped.c_str(), wrapped.size(), &sourceValue) != JSVM_OK) {
        return "ERR: create source string failed";
    }

    JSVM_Script script = nullptr;
    bool cacheRejected = false;
    JSVM_Status status = OH_JSVM_CompileScript(session.env, sourceValue, nullptr, 0, false,
                                               &cacheRejected, &script);
    if (status != JSVM_OK) {
        return "ERR: " + TakeException(session.env);
    }

    JSVM_Value result = nullptr;
    status = OH_JSVM_RunScript(session.env, script, &result);
    if (status != JSVM_OK) {
        return "ERR: " + TakeException(session.env);
    }

    JSVM_Value strResult = nullptr;
    if (OH_JSVM_CoerceToString(session.env, result, &strResult) != JSVM_OK || strResult == nullptr) {
        return "";
    }
    char buffer[8192] = {0};
    size_t copied = 0;
    OH_JSVM_GetValueStringUtf8(session.env, strResult, buffer, sizeof(buffer) - 1, &copied);
    return std::string(buffer, copied);
}

} // namespace

/**
 * runScript(code) -> 执行结果字符串
 * 出错时返回 "ERR: ..."，不抛异常（调用方是模型生成的代码，必须可恢复）。
 */
/** 供 ten_napi 调用的入口。 */
std::string RunScriptEntry(const std::string &code, const std::string &sandboxRoot)
{
    if (code.empty()) {
        return "ERR: empty script";
    }
    SetSandboxRoot(sandboxRoot);
    return RunJsCode(code);
}
