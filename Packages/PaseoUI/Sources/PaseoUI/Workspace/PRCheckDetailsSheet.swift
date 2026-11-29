#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// One check's drill-down: the host-fetched output, annotations, failed job log tails and (on
/// GitLab) the pipeline tree. Fetches once when presented.
///
/// Upstream surfaces this payload through the forge check-details RPC
/// (`packages/app/src/git/pull-request-panel/pane.tsx`, `use-pipeline.ts`); the web pane only
/// renders it as chat context and a GitLab job tree, so this sheet is the native reading of the
/// same response.
struct PRCheckDetailsSheet: View {
    let check: CheckoutPrCheck
    let status: CheckoutPrStatus
    let checkout: CheckoutStore

    @State private var details: CheckoutCheckDetails?
    @State private var errorText: String?
    @State private var isLoading = true

    /// The check's own conclusion once loaded; the rollup's status until then.
    private var displayStatus: String {
        details?.conclusion ?? details?.status ?? check.status
    }

    /// The detail's own links win; the rollup's check URL is the fallback.
    private var linkURL: URL? {
        let candidates: [String?] = [details?.detailsUrl, details?.url, check.url]
        for raw in candidates {
            if let raw, !raw.isEmpty, let url = URL(string: raw) { return url }
        }
        return nil
    }

    var body: some View {
        SheetScaffold("Check details", detents: .mediumLarge) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    PRCheckDetailsHeader(
                        check: check, displayStatus: displayStatus, linkURL: linkURL)
                    if isLoading {
                        HStack(spacing: Space.sm) {
                            InlineProgress()
                            Text("Loading logs…")
                                .font(.paseo(.footnote))
                                .foregroundStyle(Palette.secondaryInk)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else if let errorText {
                        InlineBanner(.failure, title: errorText)
                    } else if let details {
                        PRCheckDetailsBody(details: details)
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            details = try await checkout.loadCheckDetails(for: check, in: status)
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }
}
#endif
