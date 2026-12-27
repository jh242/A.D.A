import Foundation

/// Standard IEEE 802.3 CRC-32 (`0xEDB88320`, reflected), matching
/// `crc32()` in `src/storage/file_storage.c` of G1 firmware v1.66.
enum G1CRC32 {
    private static let table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                if (c & 1) != 0 {
                    c = (c >> 1) ^ 0xEDB8_8320
                } else {
                    c >>= 1
                }
            }
            return c
        }
    }()

    /// Computes CRC-32 over `data`, continuing from `initial` (default `0`).
    static func checksum(_ data: Data, initial: UInt32 = 0) -> UInt32 {
        var crc = ~initial
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = table[idx] ^ (crc >> 8)
        }
        return ~crc
    }
}
