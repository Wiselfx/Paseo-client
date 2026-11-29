#if canImport(UIKit)
import Foundation
import SwiftUI
import UIKit
import PaseoStore

// MARK: - Diff key

struct DiffKey: Hashable {
    let path: String
    let signature: String
    let hideWhitespace: Bool
    let layout: DiffLayout
    /// The Code font family: the build measures its advance width, so a family change must rebuild.
    let codeFontFamily: String
}
#endif
