#if canImport(UIKit)
import SwiftUI

/// The leading lane in the commit list: a rail that joins rows, plus a marker.
///
/// Mirrors upstream `commit-graph-node.tsx`. The rail is accented for workspace commits and
/// muted for commits that sit on the base branch. The marker is filled for a pushed commit and
/// a hollow ring for a local-only one. The first and last rows trim the rail to the centre so
/// the lane starts and ends at a commit.
struct ChangesCommitGraphNode: View {
    /// `true` when the commit lives on the base branch: the lane is muted, not accented.
    let isOnBase: Bool
    /// `true` when the commit is pushed: the marker is filled, otherwise a hollow ring.
    let isOnRemote: Bool
    let isFirst: Bool
    let isLast: Bool

    private static let markerSize: CGFloat = 8
    private static let railWidth: CGFloat = 2
    /// The rail reaches past the row into its padding so consecutive rows join up.
    private static let railOverhang: CGFloat = 5

    var body: some View {
        GeometryReader { proxy in
            let midY = proxy.size.height / 2
            ZStack(alignment: .topLeading) {
                if !(isFirst && isLast) {
                    Path { path in
                        path.move(
                            to: CGPoint(
                                x: Self.markerSize / 2,
                                y: isFirst ? midY : -Self.railOverhang))
                        path.addLine(
                            to: CGPoint(
                                x: Self.markerSize / 2,
                                y: isLast ? midY : proxy.size.height + Self.railOverhang))
                    }
                    .stroke(laneColor, lineWidth: Self.railWidth)
                }
                Circle()
                    .fill(isOnRemote ? laneColor : Palette.panel)
                    .overlay {
                        Circle().strokeBorder(laneColor, lineWidth: 2)
                    }
                    .frame(width: Self.markerSize, height: Self.markerSize)
                    .position(x: Self.markerSize / 2, y: midY)
            }
        }
        .frame(width: Self.markerSize)
        .accessibilityHidden(true)
    }

    private var laneColor: Color {
        isOnBase ? Palette.tertiaryInk : Palette.accent
    }
}
#endif
