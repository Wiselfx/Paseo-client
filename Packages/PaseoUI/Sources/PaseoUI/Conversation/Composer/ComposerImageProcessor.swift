#if canImport(UIKit)
import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PaseoStore

// MARK: - Image downscaling

enum ComposerImageProcessor {
    /// Upstream's phone-side picker ceiling (`MAX_PICKED_IMAGE_EDGE`): the daemon clamp's 2000 px
    /// edge. The 0.17.4 host has no clamp of its own, so a larger screenshot would reach agent
    /// history unclamped and make later provider calls fail.
    static let maxPixel: CGFloat = 2000
    static let jpegQuality: CGFloat = 0.85
    /// The provider's inline-image byte ceiling (4.5 MiB). A noisy 2000 px image can still exceed
    /// it at 0.85, so the encoder steps the quality down rather than poison the session.
    static let maxEncodedBytes = 4_718_592
    /// Quality steps tried in order until the encoded JPEG fits `maxEncodedBytes`.
    static let fallbackQualities: [CGFloat] = [jpegQuality, 0.7, 0.55]

    /// Decodes, scales to fit `maxPixel` on the long edge (never upscaling), re-encodes as JPEG
    /// within `maxEncodedBytes`. Returns nil when the data doesn't decode or no quality fits.
    ///
    /// `@concurrent`: the work runs off the caller's actor, stated once here instead of at every
    /// call site. The decode goes through ImageIO (`ImageDownsampler`), which never materializes the
    /// full bitmap: a 48 MP photo would cost about 190 MB through `UIImage(data:)` and `draw(in:)`,
    /// and the picker allows ten at once.
    @concurrent nonisolated static func downscaledJPEG(
        data: Data
    ) async -> (data: Data, image: UIImage)? {
        guard let scaled = ImageDownsampler.image(data: data, maxPixelSize: Double(maxPixel)),
            let jpeg = encodedJPEG(scaled, maxBytes: maxEncodedBytes)
        else { return nil }
        return (jpeg, scaled)
    }

    /// The first quality whose JPEG fits `maxBytes`, or nil when none does. The default 0.85 is
    /// tried first, so an ordinary image is byte-identical to before the ceiling.
    nonisolated static func encodedJPEG(_ image: UIImage, maxBytes: Int) -> Data? {
        for quality in fallbackQualities {
            guard let data = image.jpegData(compressionQuality: quality) else { continue }
            if data.count <= maxBytes { return data }
        }
        return nil
    }

    /// A camera frame as full-quality JPEG bytes. `@concurrent`: a 12 to 48 MP frame takes tens to
    /// hundreds of milliseconds to encode, which the main actor must not pay while the camera
    /// sheet dismisses. The bytes then go through the same `downscaledJPEG` pass as a picked photo.
    @concurrent nonisolated static func jpegData(of image: UIImage) async -> Data? {
        image.jpegData(compressionQuality: 1.0)
    }

    /// Decode + downscale with ImageIO, without a full `UIImage` pass: `ImageDownsampler` reads
    /// the header, creates one thumbnail at `maxPixelSize` and never materializes the full
    /// bitmap. Safe off main (audit B N7). One implementation for the app (H5 round 2).
    nonisolated static func thumbnail(data: Data, maxPixelSize: Double) -> UIImage? {
        ImageDownsampler.image(data: data, maxPixelSize: maxPixelSize)
    }

    /// Byte count for display.
    static func byteCountText(_ bytes: Int) -> String {
        PaseoFormat.bytes(bytes)
    }
}
#endif
