#ifndef TEN_VAD_H
#define TEN_VAD_H

#include "ten_common.h"

/**
 * 端侧 VAD：能量 dB + 自适应噪声底 + 起始/挂起帧计数。
 * 它是“快速打断”的第一判决点——不依赖云端 ASR 是否有中间结果。
 */
typedef enum {
    TEN_VAD_NONE = 0,
    TEN_VAD_SPEECH_START = 1,
    TEN_VAD_SPEECH_END = 2
} ten_vad_event_t;

typedef struct {
    float threshold_db;
    float noise_floor_db;
    uint32_t start_frames;
    uint32_t hangover_frames;
    uint32_t active_run;
    uint32_t silence_run;
    bool in_speech;
    float last_db;
    float last_rms;
} ten_vad_t;

void ten_vad_init(ten_vad_t *vad, float threshold_db, uint32_t frame_ms, uint32_t start_ms, uint32_t hangover_ms);
void ten_vad_reset(ten_vad_t *vad);
ten_vad_event_t ten_vad_process(ten_vad_t *vad, const int16_t *pcm, size_t frames);

#endif // TEN_VAD_H
