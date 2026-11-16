#include "ten_ringbuf.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct ten_ringbuf {
    uint8_t *data;
    size_t cap;
    size_t mask;
    _Atomic size_t head; // 写位置
    _Atomic size_t tail; // 读位置
};

ten_ringbuf_t *ten_ringbuf_create(size_t capacity)
{
    size_t cap = 1;
    while (cap < capacity) {
        cap <<= 1;
    }

    ten_ringbuf_t *rb = (ten_ringbuf_t *)calloc(1, sizeof(ten_ringbuf_t));
    if (rb == NULL) {
        return NULL;
    }
    rb->data = (uint8_t *)calloc(cap, 1);
    if (rb->data == NULL) {
        free(rb);
        return NULL;
    }
    rb->cap = cap;
    rb->mask = cap - 1;
    atomic_init(&rb->head, 0);
    atomic_init(&rb->tail, 0);
    return rb;
}

void ten_ringbuf_destroy(ten_ringbuf_t *rb)
{
    if (rb == NULL) {
        return;
    }
    free(rb->data);
    free(rb);
}

size_t ten_ringbuf_write(ten_ringbuf_t *rb, const uint8_t *data, size_t len)
{
    if (rb == NULL || data == NULL || len == 0) {
        return 0;
    }
    size_t head = atomic_load_explicit(&rb->head, memory_order_relaxed);
    size_t tail = atomic_load_explicit(&rb->tail, memory_order_acquire);
    size_t used = head - tail;
    size_t space = rb->cap - used;
    size_t n = len < space ? len : space;
    if (n == 0) {
        return 0;
    }

    size_t idx = head & rb->mask;
    size_t first = rb->cap - idx;
    if (first > n) {
        first = n;
    }
    memcpy(rb->data + idx, data, first);
    if (n > first) {
        memcpy(rb->data, data + first, n - first);
    }

    atomic_store_explicit(&rb->head, head + n, memory_order_release);
    return n;
}

size_t ten_ringbuf_read(ten_ringbuf_t *rb, uint8_t *out, size_t len)
{
    if (rb == NULL || out == NULL || len == 0) {
        return 0;
    }
    size_t tail = atomic_load_explicit(&rb->tail, memory_order_relaxed);
    size_t head = atomic_load_explicit(&rb->head, memory_order_acquire);
    size_t used = head - tail;
    size_t n = len < used ? len : used;
    if (n == 0) {
        return 0;
    }

    size_t idx = tail & rb->mask;
    size_t first = rb->cap - idx;
    if (first > n) {
        first = n;
    }
    memcpy(out, rb->data + idx, first);
    if (n > first) {
        memcpy(out + first, rb->data, n - first);
    }

    atomic_store_explicit(&rb->tail, tail + n, memory_order_release);
    return n;
}

size_t ten_ringbuf_available(ten_ringbuf_t *rb)
{
    if (rb == NULL) {
        return 0;
    }
    size_t head = atomic_load_explicit(&rb->head, memory_order_acquire);
    size_t tail = atomic_load_explicit(&rb->tail, memory_order_acquire);
    return head - tail;
}

size_t ten_ringbuf_space(ten_ringbuf_t *rb)
{
    if (rb == NULL) {
        return 0;
    }
    return rb->cap - ten_ringbuf_available(rb);
}

void ten_ringbuf_clear(ten_ringbuf_t *rb)
{
    if (rb == NULL) {
        return;
    }
    size_t head = atomic_load_explicit(&rb->head, memory_order_acquire);
    atomic_store_explicit(&rb->tail, head, memory_order_release);
}
