cmake_minimum_required(VERSION 3.4.1)
project(tenrt)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

include_directories(${NATIVERENDER_ROOT_PATH}
                    ${NATIVERENDER_ROOT_PATH}/include)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)

# 承重的两件事：
# 1) 采集帧的能量与端点判决（VAD）
# 2) TTS 音频的播放缓冲（环形缓冲，系统 writeData 回调驱动）
# runloop / resampler 属于自造轮子，系统能力已覆盖，不保留。
add_library(tenrt SHARED
        ten_vad.c
        ten_ringbuf.c
        ten_napi.cpp
        jsvm_runner.cpp)

target_link_libraries(tenrt PUBLIC libace_napi.z.so libhilog_ndk.z.so libjsvm.so libohbattery_info.so libdeviceinfo_ndk.z.so)
