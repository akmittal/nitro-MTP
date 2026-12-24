import Testing
@testable import NitroMTPCore

@Suite("MTPError")
struct MTPErrorTests {
    @Test("All cases expose non-empty localized error descriptions")
    func descriptions() {
        let cases: [MTPError] = [
            .deviceDisconnected,
            .interfaceClaimed(byProcess: "PTPCamera"),
            .interfaceClaimed(byProcess: nil),
            .timeout,
            .pipeStalled,
            .usbError(code: -536870212),
            .unexpectedResponse(code: 0x2002),
            .malformedPacket(reason: "truncated header"),
            .invalidContainerLength(4),
            .deviceLocked,
            .accessDenied,
            .storageFull,
            .objectNotFound,
            .sessionNotOpen,
            .cancelled,
            .verificationFailed(expected: 1024, actual: 512),
            .localIOError("Permission denied")
        ]

        for error in cases {
            #expect(error.errorDescription != nil)
            #expect(!(error.errorDescription?.isEmpty ?? true))
        }

        #expect(MTPError.interfaceClaimed(byProcess: "PTPCamera").errorDescription?.contains("PTPCamera") == true)
        #expect(MTPError.verificationFailed(expected: 100, actual: 50).errorDescription?.contains("100") == true)
        #expect(MTPError.deviceLocked.recoverySuggestion?.contains("File Transfer") == true)
    }
}
