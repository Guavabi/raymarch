import AppKit
import Testing
@testable import Raymarch

@MainActor
@Suite struct RegionSelectorTests {
    @Test func regionCommandsHandleLauncherDismissal() {
        let screenshots = ScreenshotExtension(accent: { .white }, dismissLauncher: { nil })
        // Automatic dismissal queues a focus change that would cancel the new selector.
        #expect(Set(screenshots.commands.filter(\.keepsOpen).map(\.id)) == ["area", "ocr"])
    }

    // Opt in because this opens the real selection panels on every display. No image is captured.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["RAYMARCH_TEST_REGION_SELECTOR"] == "1"))
    func interruptedAndReplacedSelectionsCompleteOnce() {
        let app = NSApplication.shared
        let selector = RegionSelector()
        defer { selector.cancel() }
        var cancelled: [RegionSelector.Border] = []
        func begin(_ border: RegionSelector.Border) {
            selector.begin(border: border, color: .white) { rect in
                #expect(rect == nil)
                cancelled.append(border)
            }
        }

        begin(.solid)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: app)
        #expect(cancelled == [.solid])
        begin(.dashed)
        #expect(cancelled == [.solid])
        begin(.solid)
        #expect(cancelled == [.solid, .dashed])
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: app)
        selector.cancel()
        #expect(cancelled == [.solid, .dashed, .solid])
    }
}
