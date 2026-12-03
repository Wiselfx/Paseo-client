import XCTest

/// Process-launch numbers that a package test cannot see: the package harness hosts a view in an
/// already-running xctest process, so dyld, AppModel and the first UIKit frame are outside it.
/// These tests launch the real app with XCUITest.
///
/// Three views of the same event: Apple's `XCTApplicationLaunchMetric` (values in xcresult), a
/// clock around the `launch()` call (printed; includes the automation handshake), and launch to
/// the first interactive screen (printed). All run offline: CI has no daemon and the app shows its
/// welcome screen. Run with `app-launch-perf.yml`; XCTest prints the clock values, and the workflow
/// also extracts the structured metrics and keeps the xcresult.
@MainActor
final class PerfLaunchTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        // A fresh install-state is not guaranteed, but CI's simulator has no saved host. Do not
        // pass PASEO_TEST_HOST: this measures the offline shell, not a connection.
    }

    /// Apple's process-launch metric: five launches, each from a terminated state.
    func test01ProcessLaunchMetric() throws {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTApplicationLaunchMetric()], options: options) {
            app.launch()
        }
    }

    /// The `launch()` call itself, timed with a clock. It includes XCUITest's automation-session
    /// handshake and its wait for the app to idle, so it is an upper bound on process launch; it is
    /// useful because XCTest always prints it, while the launch metric's values live in xcresult.
    func test00ProcessLaunchCall() throws {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTClockMetric()], options: options) {
            app.launch()
        }
    }

    /// Launch to the first screen the user can act on. The welcome screen is expected offline; a
    /// composer is accepted when the simulator already has a saved host.
    func test02LaunchToFirstInteractive() throws {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTClockMetric()], options: options) {
            app.launch()
            let welcome = app.staticTexts["Welcome to Paseo"]
            let composer = app.textViews["composer.draft"]
            let field = app.textFields["composer.draft"]
            let appeared =
                welcome.waitForExistence(timeout: 20)
                || composer.waitForExistence(timeout: 5)
                || field.waitForExistence(timeout: 5)
            XCTAssertTrue(appeared, "neither the welcome screen nor the composer appeared")
        }
    }
}
