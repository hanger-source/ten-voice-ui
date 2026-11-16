#include "ten_vad.h"

#include <math.h>
#include <string.h>

void ten_vad_init(ten_vad_t *vad, float threshold_db, uint32_t frame_ms, uint32_t start_ms, uint32_t hangover_ms)
{
    if (vad == NULL) {
        return;
    }
    memset(vad, 0, sizeof(ten_vad_t));
    vad->threshold_db = threshold_db;
    vad->noise_floor_db = -62.0f;

    uint32_t frame = frame_ms == 0 ? 20 : frame_ms;
    uint32_t start_frames = (start_ms + frame - 1) / frame;
    uint32_t hangover_frames = (hangover_ms + frame - 1) / frame;
    vad->start_frames = start_frames == 0 ? 1 : start_frames;
    vad->hangover_frames = hangover_frames == 0 ? 1 : hangover_frames;
}

void ten_vad_reset(ten_vad_t *vad)
{
    if (vad == NULL) {
        return;
    }
    vad->active_run = 0;
    vad->silence_run = 0;
    vad->in_speech = false;
    vad->last_db = 0.0f;
    vad->last_rms = 0.0f;
}

ten_vad_event_t ten_vad_process(ten_vad_t *vad, const int16_t *pcm, size_t frames)
{
    if (vad == NULL || pcm == NULL || frames == 0) {
        return TEN_VAD_NONE;
    }

    double sum = 0.0;
    for (size_t i = 0; i < frames; i++) {
        double s = (double)pcm[i];
        sum += s * s;
    }
    float rms = (float)sqrt(sum / (double)frames);
    float db = 20.0f * log10f(rms + 1e-6f);
    vad->last_rms = rms;
    vad->last_db = db;

    // 噪声底只在非语音段跟随，避免把说话人自己抬成噪声
    if (!vad->in_speech) {
        vad->noise_floor_db = vad->noise_floor_db * 0.98f + db * 0.02f;
    }

    float trigger = vad->noise_floor_db + 8.0f;
    if (trigger < vad->threshold_db) {
        trigger = vad->threshold_db;
    }
    bool above = db > trigger;

    if (!vad->in_speech) {
        if (above) {
            vad->active_run++;
            if (vad->active_run >= vad->start_frames) {
                vad->in_speech = true;
                vad->active_run = 0;
                vad->silence_run = 0;
                return TEN_VAD_SPEECH_START;
            }
        } else {
            vad->active_run = 0;
        }
        return TEN_VAD_NONE;
    }

    if (above) {
        vad->silence_run = 0;
        return TEN_VAD_NONE;
    }

    vad->silence_run++;
    if (vad->silence_run >= vad->hangover_frames) {
        vad->in_speech = false;
        vad->silence_run = 0;
        vad->active_run = 0;
        return TEN_VAD_SPEECH_END;
    }
    return TEN_VAD_NONE;
}
