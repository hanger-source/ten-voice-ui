#ifndef TEN_COMMON_H
#define TEN_COMMON_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include <hilog/log.h>

#define TEN_LOG_TAG "tenrt"
#define TEN_DOMAIN 0xD001

#define TEN_LOGI(fmt, ...) OH_LOG_Print(LOG_APP, LOG_INFO, TEN_DOMAIN, TEN_LOG_TAG, fmt, ##__VA_ARGS__)
#define TEN_LOGW(fmt, ...) OH_LOG_Print(LOG_APP, LOG_WARN, TEN_DOMAIN, TEN_LOG_TAG, fmt, ##__VA_ARGS__)
#define TEN_LOGE(fmt, ...) OH_LOG_Print(LOG_APP, LOG_ERROR, TEN_DOMAIN, TEN_LOG_TAG, fmt, ##__VA_ARGS__)

typedef enum {
    TEN_OK = 0,
    TEN_ERR_INVALID = -1,
    TEN_ERR_NOMEM = -2,
    TEN_ERR_STATE = -3,
    TEN_ERR_FULL = -4
} ten_status_t;

#endif // TEN_COMMON_H
