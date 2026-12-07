import Foundation
import Testing
@testable import MyTimeUI

@Suite struct InstanceLockTests {
    @Test func theFirstCopyGetsTheLockAndASecondIsToldWhoHasIt() throws {
        let scratch = try ScratchFolder()
        guard case .acquired(let first) = try InstanceLock.acquire(in: scratch.url, pid: 4242) else {
            Issue.record("the first copy should get the lock")
            return
        }
        // flock belongs to the open file, so a second open in this same process stands in for a second copy.
        guard case .heldElsewhere(let pid) = try InstanceLock.acquire(in: scratch.url, pid: 777) else {
            Issue.record("a second copy should be refused")
            return
        }
        #expect(pid == 4242)
        withExtendedLifetime(first) {}
    }

    @Test func releasingTheLockLetsTheNextCopyIn() throws {
        let scratch = try ScratchFolder()
        var first: InstanceLock?
        if case .acquired(let lock) = try InstanceLock.acquire(in: scratch.url) { first = lock }
        #expect(first != nil)
        first = nil
        guard case .acquired(let second) = try InstanceLock.acquire(in: scratch.url, pid: 99) else {
            Issue.record("the lock should be free once released")
            return
        }
        withExtendedLifetime(second) {}
    }

    @Test func eachDataDirectoryHasItsOwnLock() throws {
        let scratch = try ScratchFolder()
        let real = try scratch.folder("MyTime")
        let profile = try scratch.folder("MyTime-dev")
        guard case .acquired(let a) = try InstanceLock.acquire(in: real),
              case .acquired(let b) = try InstanceLock.acquire(in: profile) else {
            Issue.record("a profile should run beside the real data")
            return
        }
        withExtendedLifetime((a, b)) {}
    }

    @Test func aMissingDirectoryIsAnError() throws {
        let scratch = try ScratchFolder()
        #expect(throws: InstanceLock.Failure.self) {
            try InstanceLock.acquire(in: scratch.url.appendingPathComponent("absent", isDirectory: true))
        }
    }
}
