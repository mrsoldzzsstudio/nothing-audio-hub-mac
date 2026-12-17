import CLockFreeRingBuffer
import Foundation
import Testing

@Suite("Lock-Free SPSC Ring Buffer")
struct LockFreeRingBufferTests {

    @Test("Interleaved write, wrap-around, skip, and read preserve exact sample order")
    func wrapAroundAndOrder() throws {
        let rb = try #require(nah_ring_create(256))
        defer { nah_ring_destroy(rb) }

        #expect(nah_ring_available_read(rb) == 0)
        #expect(nah_ring_available_write(rb) == 256)

        // Write 200 stereo frames
        var chunk1 = [Float](repeating: 0, count: 200 * 2)
        for i in 0..<200 {
            chunk1[i * 2] = Float(i)
            chunk1[i * 2 + 1] = -Float(i)
        }
        let w1 = chunk1.withUnsafeBufferPointer { nah_ring_write_interleaved(rb, $0.baseAddress, 200) }
        #expect(w1 == 200)
        #expect(nah_ring_available_read(rb) == 200)

        // Read 150 frames
        var out1 = [Float](repeating: 0, count: 150 * 2)
        let r1 = out1.withUnsafeMutableBufferPointer { nah_ring_read_interleaved(rb, $0.baseAddress, 150) }
        #expect(r1 == 150)
        for i in 0..<150 {
            #expect(out1[i * 2] == Float(i))
            #expect(out1[i * 2 + 1] == -Float(i))
        }
        #expect(nah_ring_available_read(rb) == 50)

        // Write 180 more frames -> forces wrap-around across 256 boundary!
        var chunk2 = [Float](repeating: 0, count: 180 * 2)
        for i in 0..<180 {
            chunk2[i * 2] = Float(1000 + i)
            chunk2[i * 2 + 1] = -Float(1000 + i)
        }
        let w2 = chunk2.withUnsafeBufferPointer { nah_ring_write_interleaved(rb, $0.baseAddress, 180) }
        #expect(w2 == 180)
        #expect(nah_ring_available_read(rb) == 230)

        // Skip the 50 old frames, then verify all 180 wrapped frames read cleanly
        #expect(nah_ring_skip(rb, 50) == 50)
        var out2 = [Float](repeating: 0, count: 180 * 2)
        let r2 = out2.withUnsafeMutableBufferPointer { nah_ring_read_interleaved(rb, $0.baseAddress, 180) }
        #expect(r2 == 180)
        for i in 0..<180 {
            #expect(out2[i * 2] == Float(1000 + i))
            #expect(out2[i * 2 + 1] == -Float(1000 + i))
        }
        #expect(nah_ring_available_read(rb) == 0)
    }
}
