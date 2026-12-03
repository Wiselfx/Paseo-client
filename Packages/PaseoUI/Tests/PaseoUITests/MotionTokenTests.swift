import SwiftUI
import Testing

@testable import PaseoUI

#if canImport(UIKit)
/// The motion, press and metric vocabulary every packet draws from. Reduce Motion must silence
/// everything except opacity (`fade`) and a short `settle`.
@Suite struct MotionTokenTests {
    @Test func momentumAndReturnToRestAreSilencedByReduceMotion() {
        #expect(Motion.momentum.resolved(reduceMotion: false) != nil)
        #expect(Motion.momentum.resolved(reduceMotion: true) == nil)
        #expect(Motion.returnToRest.resolved(reduceMotion: false) != nil)
        #expect(Motion.returnToRest.resolved(reduceMotion: true) == nil)
    }

    @Test func onlyFadeAndSettleSurviveReduceMotion() {
        #expect(Motion.fade.resolved(reduceMotion: true) != nil)
        #expect(Motion.settle.resolved(reduceMotion: true) != nil)
        for token in [Motion.feedback, .disclosure, .glide, .bubbleEnter, .swap, .header] {
            #expect(token.resolved(reduceMotion: true) == nil)
        }
    }

    @Test func disclosureIsALayoutTokenOutsideReduceMotion() {
        #expect(Motion.disclosure.resolved(reduceMotion: false) != nil)
    }

    @Test func pressAndMediaMetricsMatchTheDesignSystem() {
        #expect(Metrics.hitSize == 44)
        #expect(Metrics.cardPressScale == 0.98)
        #expect(Metrics.pressedOpacity == 0.6)
        #expect(Metrics.pressedScale == 0.92)
        #expect(Metrics.mediaWellSize == 44)
        #expect(Metrics.mapSnapshotTimeout == 20)
        #expect(SidebarMetrics.drawerMaxWidth == 360)
    }
}
#endif
