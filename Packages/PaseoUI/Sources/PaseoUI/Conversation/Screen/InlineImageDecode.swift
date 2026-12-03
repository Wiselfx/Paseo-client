#if canImport(UIKit)
import Foundation
import UIKit

/// The inline prose image decoder. `@concurrent`: the base64 decode of an up-to-8 MB daemon
/// payload and the ImageIO downsample both run off the main actor, so the frame the reader is
/// watching is never stalled. A small wrapper rather than a second decoder: the work stays
/// `ComposerImageProcessor.thumbnail`.
enum InlineImageDecode {
    @concurrent nonisolated static func thumbnail(base64: String, maxPixelSize: Double) async
        -> UIImage?
    {
        guard let data = Data(base64Encoded: base64) else { return nil }
        return ComposerImageProcessor.thumbnail(data: data, maxPixelSize: maxPixelSize)
    }
}
#endif
