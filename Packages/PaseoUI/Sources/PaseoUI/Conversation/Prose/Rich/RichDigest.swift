#if canImport(UIKit)
import Foundation

/// A stable content digest for the rich cards. `String.hashValue` is seeded per process, so a
/// cache key built from it never matches after a relaunch: diagrams and web cards lose their
/// reserved box and leave dead rows in the persisted aspect table. FNV-1a over the UTF-8 bytes
/// is cheap, deterministic and good enough here — a collision only reserves one wrong box that
/// the settle corrects.
enum RichDigest {
    /// The 64-bit FNV-1a of `string`, as lowercase hex.
    static func hexadecimal(_ string: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
#endif
