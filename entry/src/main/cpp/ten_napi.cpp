#include <cmath>
#include <cstring>
#include <string>

/** 由 jsvm_runner.cpp 提供。 */
std::string RunScriptEntry(const std::string &code, const std::string &sandboxRoot);
#include <cstdint>
#include <cstdio>

#include "napi/native_api.h"

extern "C" {
#include "ten_common.h"
#include "ten_ringbuf.h"
#include "ten_vad.h"
}

namespace {

constexpr float kSilenceDb = -60.0f;

ten_vad_t g_vad{};
bool g_vadReady = false;

void ensureVad()
{
    if (!g_vadReady) {
        // -40dB 门限，20ms 帧，120ms 起判，600ms 结束挂起
        ten_vad_init(&g_vad, -40.0f, 20, 120, 600);
        g_vadReady = true;
    }
}

/* 16bit PCM → 0..1 的视觉音量（dB 映射，接近人耳感知）。 */
float computeLevel(const int16_t *pcm, size_t frames)
{
    if (frames == 0) {
        return 0.0f;
    }
    double sum = 0.0;
    for (size_t i = 0; i < frames; i++) {
        double s = (double)pcm[i] / 32768.0;
        sum += s * s;
    }
    float rms = (float)sqrt(sum / (double)frames);
    float db = 20.0f * log10f(rms + 1e-6f);
    float norm = (db - kSilenceDb) / (-kSilenceDb);
    if (norm < 0.0f) {
        norm = 0.0f;
    } else if (norm > 1.0f) {
        norm = 1.0f;
    }
    return norm;
}

/**
 * analyze(buffer) -> { level, event, rms }
 * event: 0 无 / 1 人声开始 / 2 人声结束
 *
 * 每 20ms 一帧都在 C 里完成逐样本计算；返回对象而不是 JSON 字符串，
 * 避免每帧一次序列化 + 解析。
 */
napi_value NapiAnalyze(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);

    float level = 0.0f;
    int event = 0;
    float rmsValue = 0.0f;

    void *data = nullptr;
    size_t len = 0;
    bool ok = false;
    if (argc >= 1) {
        ok = napi_get_arraybuffer_info(env, argv[0], &data, &len) == napi_ok;
    }

    if (ok && data != nullptr && len >= 2) {
        ensureVad();
        size_t frames = len / 2;
        const int16_t *pcm = static_cast<const int16_t *>(data);
        level = computeLevel(pcm, frames);
        rmsValue = g_vad.last_rms;
        event = static_cast<int>(ten_vad_process(&g_vad, pcm, frames));
    }

    // 打包成单个 int 返回：高位是 level(0~10000)，低位是 event(0~2)。
    // 每帧一次调用、零对象分配——采集侧 50 次/秒，这里不能有垃圾产生。
    int levelInt = (int)(level * 10000.0f);
    if (levelInt < 0) {
        levelInt = 0;
    } else if (levelInt > 10000) {
        levelInt = 10000;
    }
    napi_value result;
    napi_create_int32(env, levelInt * 10 + event, &result);
    return result;
}

/**
 * level(buffer) -> number
 * 只算能量，不动 VAD 状态。播放侧（TTS 音频帧）用它算波形，
 * 不能和采集侧共用一个 VAD 实例。
 */
napi_value NapiComputeLevel(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);

    double level = 0.0;
    void *data = nullptr;
    size_t len = 0;
    bool ok = false;
    if (argc >= 1) {
        ok = napi_get_arraybuffer_info(env, argv[0], &data, &len) == napi_ok;
    }
    if (ok && data != nullptr && len >= 2) {
        level = (double)computeLevel(static_cast<const int16_t *>(data), len / 2);
    }

    napi_value result;
    napi_create_double(env, level, &result);
    return result;
}

/* ---------------- 播放缓冲 ---------------- */

ten_ringbuf_t *g_playback = nullptr;

ten_ringbuf_t *playbackBuffer()
{
    if (g_playback == nullptr) {
        // 2MB ≈ 16k/16bit/mono 约 65 秒，足够覆盖最长的单句合成
        g_playback = ten_ringbuf_create(2 * 1024 * 1024);
    }
    return g_playback;
}

/** 写入待播 PCM，纯内存操作，立即返回。 */
napi_value NapiAudioWrite(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);

    uint32_t written = 0;
    void *data = nullptr;
    size_t len = 0;
    bool ok = argc >= 1 && napi_get_arraybuffer_info(env, argv[0], &data, &len) == napi_ok;
    if (ok && data != nullptr && len > 0) {
        written = (uint32_t)ten_ringbuf_write(playbackBuffer(),
                                              static_cast<const uint8_t *>(data), len);
    }

    napi_value result;
    napi_create_uint32(env, written, &result);
    return result;
}

/**
 * 系统 writeData 回调里调用：把环形缓冲里的数据直接填进系统给的 buffer。
 * 剩余部分填静音，避免播放到上一帧的残留。
 */
napi_value NapiAudioReadInto(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);

    size_t filled = 0;
    void *data = nullptr;
    size_t len = 0;
    bool ok = argc >= 1 && napi_get_arraybuffer_info(env, argv[0], &data, &len) == napi_ok;
    if (ok && data != nullptr && len > 0) {
        uint8_t *out = static_cast<uint8_t *>(data);
        filled = ten_ringbuf_read(playbackBuffer(), out, len);
        if (filled < len) {
            memset(out + filled, 0, len - filled);
        }
    }

    napi_value result;
    napi_create_uint32(env, (uint32_t)filled, &result);
    return result;
}

napi_value NapiAudioAvailable(napi_env env, napi_callback_info info)
{
    napi_value result;
    napi_create_uint32(env, (uint32_t)ten_ringbuf_available(playbackBuffer()), &result);
    return result;
}

/** 打断：清空还没播出去的音频。 */
napi_value NapiAudioClear(napi_env env, napi_callback_info info)
{
    ten_ringbuf_clear(playbackBuffer());
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

/**
 * runScript(code) -> 执行结果；出错返回 "ERR: ..."。
 * JSVM 是并发不安全接口，必须始终在同一个 JS 线程调用。
 */
napi_value NapiRunScript(napi_env env, napi_callback_info info)
{
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);

    std::string code;
    std::string root;
    if (argc >= 1) {
        size_t length = 0;
        napi_get_value_string_utf8(env, argv[0], nullptr, 0, &length);
        if (length > 0) {
            code.resize(length + 1);
            napi_get_value_string_utf8(env, argv[0], &code[0], length + 1, &length);
            code.resize(length);
        }
    }
    if (argc >= 2) {
        size_t length = 0;
        napi_get_value_string_utf8(env, argv[1], nullptr, 0, &length);
        if (length > 0) {
            root.resize(length + 1);
            napi_get_value_string_utf8(env, argv[1], &root[0], length + 1, &length);
            root.resize(length);
        }
    }

    const std::string result = RunScriptEntry(code, root);
    napi_value out;
    napi_create_string_utf8(env, result.c_str(), result.size(), &out);
    return out;
}

napi_value NapiResetVad(napi_env env, napi_callback_info info)
{
    ten_vad_reset(&g_vad);
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor desc[] = {
        {"analyze", nullptr, NapiAnalyze, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"computeLevel", nullptr, NapiComputeLevel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"audioWrite", nullptr, NapiAudioWrite, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"audioReadInto", nullptr, NapiAudioReadInto, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"audioAvailable", nullptr, NapiAudioAvailable, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"audioClear", nullptr, NapiAudioClear, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runScript", nullptr, NapiRunScript, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"resetVad", nullptr, NapiResetVad, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}

} // namespace

static napi_module tenrtModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "tenrt",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterTenrtModule(void)
{
    napi_module_register(&tenrtModule);
}
