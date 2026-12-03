#if canImport(UIKit)
import LinkPresentation
import MapKit
import PaseoStore
import SwiftUI
import UIKit
import WebKit

// MARK: - Map card (M17)

/// Snapshot cache, keyed by coordinate. Snapshots are single-pass renders; re-snapshot
/// on every scroll would flicker, so the card never refetches what it already drew. An
/// `NSCache` evicts one entry at a time instead of emptying the table at the cap.
@MainActor
enum RichMapSnapshotCache {
    private static let table: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 32
        return cache
    }()

    static func image(for reference: MapReference) -> UIImage? {
        guard let key = key(for: reference) else { return nil }
        return table.object(forKey: key as NSString)
    }

    static func store(_ image: UIImage, for reference: MapReference) {
        guard let key = key(for: reference) else { return }
        table.setObject(image, forKey: key as NSString)
    }

    private static func key(for reference: MapReference) -> String? {
        guard let lat = reference.latitude, let lng = reference.longitude else { return nil }
        return "\(lat),\(lng)"
    }
}
#endif
