import Foundation
import Testing
@testable import Core

@MainActor
@Suite struct PermissionResetTests {
    private let defaults = UserDefaults(suiteName: "permission-reset-\(UUID().uuidString)")!

    @Test func reopensAndAsksOnce() async {
        var cleared: [Permission] = []
        var reopened = 0
        let center = PermissionCenter(defaults: defaults, isGranted: { _ in false }, clearEntry: { cleared.append($0); return true })
        center.reopen = { reopened += 1 }
        await center.reset(.screenRecording)
        #expect(cleared == [.screenRecording])
        #expect(reopened == 1)

        let next = PermissionCenter(defaults: defaults, isGranted: { _ in false })
        #expect(next.takeRequestAfterReset() == .screenRecording)
        #expect(next.takeRequestAfterReset() == nil)
    }

    @Test func staysOpenWhenItFails() async {
        var reopened = 0
        let center = PermissionCenter(defaults: defaults, isGranted: { _ in false }, clearEntry: { _ in false })
        center.reopen = { reopened += 1 }
        await center.reset(.accessibility)
        #expect(reopened == 0)
        #expect(center.resetFailed == [.accessibility])
        #expect(center.takeRequestAfterReset() == nil)
    }
}
