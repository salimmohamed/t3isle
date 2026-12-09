import XCTest
@testable import T3IsleCore

@MainActor
final class SingleInstallTests: XCTestCase {
    @MainActor
    private final class Rig {
        var installs = 0
        var removed: [Int] = []
        var installSucceeds = true
        lazy var single = SingleInstall<Int>(
            install: { [unowned self] in
                installs += 1
                return installSucceeds ? installs : nil
            },
            remove: { [unowned self] handle in removed.append(handle) }
        )
    }

    func testTwoStartsInstallOnce() {
        let rig = Rig()
        rig.single.start(isOn: true)
        rig.single.start(isOn: true)
        XCTAssertEqual(rig.installs, 1)
        XCTAssertEqual(rig.removed, [])
        XCTAssertTrue(rig.single.isInstalled)
    }

    func testStartWithTheSettingOffRemovesTheInstalledTapAndInstallsNothing() {
        let rig = Rig()
        rig.single.start(isOn: true)
        rig.single.start(isOn: false)
        XCTAssertEqual(rig.installs, 1)
        XCTAssertEqual(rig.removed, [1])
        XCTAssertFalse(rig.single.isInstalled)
    }

    func testStartWithTheSettingOffAndNothingInstalledDoesNothing() {
        let rig = Rig()
        rig.single.start(isOn: false)
        XCTAssertEqual(rig.installs, 0)
        XCTAssertEqual(rig.removed, [])
    }

    func testStopWithNothingInstalledRemovesNothing() {
        let rig = Rig()
        rig.single.stop()
        XCTAssertEqual(rig.removed, [])
    }

    func testStopRemovesTheInstalledTapOnce() {
        let rig = Rig()
        rig.single.start(isOn: true)
        rig.single.stop()
        rig.single.stop()
        XCTAssertEqual(rig.removed, [1])
    }

    func testStartAfterStopInstallsAgain() {
        let rig = Rig()
        rig.single.start(isOn: true)
        rig.single.stop()
        rig.single.start(isOn: true)
        XCTAssertEqual(rig.installs, 2)
        XCTAssertEqual(rig.removed, [1])
        XCTAssertTrue(rig.single.isInstalled)
    }

    func testAFailedInstallRetriesOnTheNextStart() {
        let rig = Rig()
        rig.installSucceeds = false
        rig.single.start(isOn: true)
        XCTAssertFalse(rig.single.isInstalled)

        rig.single.stop()
        XCTAssertEqual(rig.removed, [])

        rig.installSucceeds = true
        rig.single.start(isOn: true)
        XCTAssertEqual(rig.installs, 2)
        XCTAssertTrue(rig.single.isInstalled)
    }

    func testReinstallWithTheSettingOnRemovesTheOldTapOnceAndInstallsANewOneOnce() {
        let rig = Rig()
        rig.single.start(isOn: true)
        rig.single.reinstall(isOn: true)
        XCTAssertEqual(rig.removed, [1])
        XCTAssertEqual(rig.installs, 2)
        XCTAssertTrue(rig.single.isInstalled)

        rig.single.stop()
        XCTAssertEqual(rig.removed, [1, 2])
    }

    func testReinstallWithTheSettingOffRemovesTheOldTapAndInstallsNothing() {
        let rig = Rig()
        rig.single.start(isOn: true)
        rig.single.reinstall(isOn: false)
        XCTAssertEqual(rig.removed, [1])
        XCTAssertEqual(rig.installs, 1)
        XCTAssertFalse(rig.single.isInstalled)
    }

    func testReinstallWithNothingInstalledDoesNothing() {
        let rig = Rig()
        rig.single.reinstall(isOn: true)
        XCTAssertEqual(rig.installs, 0)
        XCTAssertEqual(rig.removed, [])
        XCTAssertFalse(rig.single.isInstalled)
    }

    func testAFailedReinstallRetriesOnTheNextStart() {
        let rig = Rig()
        rig.single.start(isOn: true)
        rig.installSucceeds = false
        rig.single.reinstall(isOn: true)
        XCTAssertEqual(rig.removed, [1])
        XCTAssertEqual(rig.installs, 2)
        XCTAssertFalse(rig.single.isInstalled)

        rig.installSucceeds = true
        rig.single.start(isOn: true)
        XCTAssertEqual(rig.installs, 3)
        XCTAssertEqual(rig.removed, [1])
        XCTAssertTrue(rig.single.isInstalled)
    }
}
