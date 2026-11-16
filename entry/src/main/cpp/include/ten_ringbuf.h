#ifndef TEN_RINGBUF_H
#define TEN_RINGBUF_H

#include "ten_common.h"

/**
 * 单生产者单消费者无锁环形缓冲：音频采集线程写，runloop 线程读。
 * 容量自动向上取整到 2 的幂，索引用位与代替取模。
 */
typedef struct ten_ringbuf ten_ringbuf_t;

ten_ringbuf_t *ten_ringbuf_create(size_t capacity);
void ten_ringbuf_destroy(ten_ringbuf_t *rb);
size_t ten_ringbuf_write(ten_ringbuf_t *rb, const uint8_t *data, size_t len);
size_t ten_ringbuf_read(ten_ringbuf_t *rb, uint8_t *out, size_t len);
size_t ten_ringbuf_available(ten_ringbuf_t *rb);
size_t ten_ringbuf_space(ten_ringbuf_t *rb);
void ten_ringbuf_clear(ten_ringbuf_t *rb);

#endif // TEN_RINGBUF_H
