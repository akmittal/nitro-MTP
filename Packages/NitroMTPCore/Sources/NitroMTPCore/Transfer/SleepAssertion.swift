import Foundation
import IOKit.pwr_mgt
import os

/// Abstraction over macOS idle-sleep prevention so `TransferQueueEngine` can be tested deterministically.
public protocol SleepAssertionManaging: Sendable {
    var isActive: Bool { get }
    func acquire(reason: String)
    func release()
}

/// Manages an `IOPMAssertion` preventing macOS idle sleep while transfers are active.
public final class SleepAssertion: SleepAssertionManaging, @unchecked Sendable {
    private struct State {
        var assertionID: IOPMAssertionID = 0
        var active = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public var isActive: Bool {
        state.withLock { $0.active }
    }

    public init() {}

    deinit {
        release()
    }

    public func acquire(reason: String) {
        state.withLock { s in
            guard !s.active else { return }
            var assertionID: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason as CFString,
                &assertionID
            )
            if result == kIOReturnSuccess {
                s.assertionID = assertionID
                s.active = true
            }
        }
    }

    public func release() {
        state.withLock { s in
            guard s.active else { return }
            IOPMAssertionRelease(s.assertionID)
            s.assertionID = 0
            s.active = false
        }
    }
}
