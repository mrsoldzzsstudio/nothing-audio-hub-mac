#ifndef CLOCK_FREE_RING_BUFFER_H
#define CLOCK_FREE_RING_BUFFER_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NahStereoRingBuffer NahStereoRingBuffer;

/// Creates a lock-free SPSC stereo Float32 ring buffer with power-of-two frame capacity.
NahStereoRingBuffer *nah_ring_create(uint32_t capacity_frames);
void nah_ring_destroy(NahStereoRingBuffer *rb);
void nah_ring_reset(NahStereoRingBuffer *rb);

/// Returns approximate available frames to read (acquire semantics).
uint32_t nah_ring_available_read(const NahStereoRingBuffer *rb);

/// Returns approximate available space to write in frames.
uint32_t nah_ring_available_write(const NahStereoRingBuffer *rb);

/// Writes up to `frame_count` interleaved stereo frames (2 floats per frame).
/// Returns actual frames written.
uint32_t nah_ring_write_interleaved(NahStereoRingBuffer *rb, const float *src, uint32_t frame_count);

/// Writes up to `frame_count` planar stereo frames.
/// Returns actual frames written.
uint32_t nah_ring_write_planar(NahStereoRingBuffer *rb, const float *src_l, const float *src_r, uint32_t frame_count);

/// Reads up to `frame_count` interleaved stereo frames.
/// Returns actual frames read.
uint32_t nah_ring_read_interleaved(NahStereoRingBuffer *rb, float *dst, uint32_t frame_count);

/// Reads up to `frame_count` planar stereo frames.
/// Returns actual frames read.
uint32_t nah_ring_read_planar(NahStereoRingBuffer *rb, float *dst_l, float *dst_r, uint32_t frame_count);

/// Discards `frame_count` oldest frames from the consumer side (for latency watermark recovery).
uint32_t nah_ring_skip(NahStereoRingBuffer *rb, uint32_t frame_count);

#ifdef __cplusplus
}
#endif

#endif
