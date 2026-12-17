#include "CLockFreeRingBuffer.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct NahStereoRingBuffer {
    uint32_t capacity;
    uint32_t mask;
    _Atomic uint64_t write_pos;
    _Atomic uint64_t read_pos;
    float *samples; // interleaved stereo: capacity * 2 floats
};

static uint32_t next_power_of_two(uint32_t v) {
    if (v < 256) return 256;
    v--;
    v |= v >> 1;
    v |= v >> 2;
    v |= v >> 4;
    v |= v >> 8;
    v |= v >> 16;
    v++;
    return v;
}

NahStereoRingBuffer *nah_ring_create(uint32_t capacity_frames) {
    uint32_t cap = next_power_of_two(capacity_frames);
    NahStereoRingBuffer *rb = (NahStereoRingBuffer *)calloc(1, sizeof(NahStereoRingBuffer));
    if (!rb) return NULL;
    rb->samples = (float *)calloc((size_t)cap * 2, sizeof(float));
    if (!rb->samples) {
        free(rb);
        return NULL;
    }
    rb->capacity = cap;
    rb->mask = cap - 1;
    atomic_init(&rb->write_pos, 0);
    atomic_init(&rb->read_pos, 0);
    return rb;
}

void nah_ring_destroy(NahStereoRingBuffer *rb) {
    if (!rb) return;
    free(rb->samples);
    free(rb);
}

void nah_ring_reset(NahStereoRingBuffer *rb) {
    if (!rb) return;
    atomic_store_explicit(&rb->read_pos, 0, memory_order_release);
    atomic_store_explicit(&rb->write_pos, 0, memory_order_release);
}

uint32_t nah_ring_available_read(const NahStereoRingBuffer *rb) {
    if (!rb) return 0;
    uint64_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    uint64_t r = atomic_load_explicit(&rb->read_pos, memory_order_acquire);
    uint64_t avail = (w >= r) ? (w - r) : 0;
    return (avail > rb->capacity) ? rb->capacity : (uint32_t)avail;
}

uint32_t nah_ring_available_write(const NahStereoRingBuffer *rb) {
    if (!rb) return 0;
    uint32_t used = nah_ring_available_read(rb);
    return (used >= rb->capacity) ? 0 : (rb->capacity - used);
}

uint32_t nah_ring_write_interleaved(NahStereoRingBuffer *rb, const float *src, uint32_t frame_count) {
    if (!rb || !src || frame_count == 0) return 0;
    uint64_t w = atomic_load_explicit(&rb->write_pos, memory_order_relaxed);
    uint64_t r = atomic_load_explicit(&rb->read_pos, memory_order_acquire);
    uint64_t free_frames = (uint64_t)rb->capacity - (w - r);
    uint32_t to_write = (frame_count < free_frames) ? frame_count : (uint32_t)free_frames;
    if (to_write == 0) return 0;

    uint32_t start = (uint32_t)(w & rb->mask);
    uint32_t first = rb->capacity - start;
    if (first > to_write) first = to_write;
    uint32_t second = to_write - first;

    memcpy(rb->samples + ((size_t)start * 2), src, (size_t)first * 2 * sizeof(float));
    if (second > 0) {
        memcpy(rb->samples, src + ((size_t)first * 2), (size_t)second * 2 * sizeof(float));
    }

    atomic_store_explicit(&rb->write_pos, w + to_write, memory_order_release);
    return to_write;
}

uint32_t nah_ring_write_planar(NahStereoRingBuffer *rb, const float *src_l, const float *src_r, uint32_t frame_count) {
    if (!rb || !src_l || !src_r || frame_count == 0) return 0;
    uint64_t w = atomic_load_explicit(&rb->write_pos, memory_order_relaxed);
    uint64_t r = atomic_load_explicit(&rb->read_pos, memory_order_acquire);
    uint64_t free_frames = (uint64_t)rb->capacity - (w - r);
    uint32_t to_write = (frame_count < free_frames) ? frame_count : (uint32_t)free_frames;
    if (to_write == 0) return 0;

    for (uint32_t i = 0; i < to_write; i++) {
        uint32_t idx = (uint32_t)((w + i) & rb->mask) * 2;
        rb->samples[idx] = src_l[i];
        rb->samples[idx + 1] = src_r[i];
    }

    atomic_store_explicit(&rb->write_pos, w + to_write, memory_order_release);
    return to_write;
}

uint32_t nah_ring_read_interleaved(NahStereoRingBuffer *rb, float *dst, uint32_t frame_count) {
    if (!rb || !dst || frame_count == 0) return 0;
    uint64_t r = atomic_load_explicit(&rb->read_pos, memory_order_relaxed);
    uint64_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    uint64_t avail = (w >= r) ? (w - r) : 0;
    uint32_t to_read = (frame_count < avail) ? frame_count : (uint32_t)avail;
    if (to_read == 0) return 0;

    uint32_t start = (uint32_t)(r & rb->mask);
    uint32_t first = rb->capacity - start;
    if (first > to_read) first = to_read;
    uint32_t second = to_read - first;

    memcpy(dst, rb->samples + ((size_t)start * 2), (size_t)first * 2 * sizeof(float));
    if (second > 0) {
        memcpy(dst + ((size_t)first * 2), rb->samples, (size_t)second * 2 * sizeof(float));
    }

    atomic_store_explicit(&rb->read_pos, r + to_read, memory_order_release);
    return to_read;
}

uint32_t nah_ring_read_planar(NahStereoRingBuffer *rb, float *dst_l, float *dst_r, uint32_t frame_count) {
    if (!rb || !dst_l || !dst_r || frame_count == 0) return 0;
    uint64_t r = atomic_load_explicit(&rb->read_pos, memory_order_relaxed);
    uint64_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    uint64_t avail = (w >= r) ? (w - r) : 0;
    uint32_t to_read = (frame_count < avail) ? frame_count : (uint32_t)avail;
    if (to_read == 0) return 0;

    for (uint32_t i = 0; i < to_read; i++) {
        uint32_t idx = (uint32_t)((r + i) & rb->mask) * 2;
        dst_l[i] = rb->samples[idx];
        dst_r[i] = rb->samples[idx + 1];
    }

    atomic_store_explicit(&rb->read_pos, r + to_read, memory_order_release);
    return to_read;
}

uint32_t nah_ring_skip(NahStereoRingBuffer *rb, uint32_t frame_count) {
    if (!rb || frame_count == 0) return 0;
    uint64_t r = atomic_load_explicit(&rb->read_pos, memory_order_relaxed);
    uint64_t w = atomic_load_explicit(&rb->write_pos, memory_order_acquire);
    uint64_t avail = (w >= r) ? (w - r) : 0;
    uint32_t to_skip = (frame_count < avail) ? frame_count : (uint32_t)avail;
    atomic_store_explicit(&rb->read_pos, r + to_skip, memory_order_release);
    return to_skip;
}
