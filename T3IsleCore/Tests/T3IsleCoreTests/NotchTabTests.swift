import XCTest
@testable import T3IsleCore

final class NotchTabTests: XCTestCase {
    func testChosenTabOpensWhateverTabWasLastShown() {
        for current in NotchTab.allCases {
            XCTAssertEqual(OpeningTab.home.tab(current: current, t3Ready: true, shelfFirst: false, barShown: true), .home)
            XCTAssertEqual(OpeningTab.t3.tab(current: current, t3Ready: true, shelfFirst: false, barShown: true), .t3)
            XCTAssertEqual(OpeningTab.shelf.tab(current: current, t3Ready: true, shelfFirst: false, barShown: true), .shelf)
        }
    }

    func testLastUsedTabKeepsTheCurrentTab() {
        for current in NotchTab.allCases {
            XCTAssertEqual(OpeningTab.last.tab(current: current, t3Ready: true, shelfFirst: false, barShown: true), current)
        }
    }

    func testT3FallsBackToHomeWithoutThreads() {
        XCTAssertEqual(OpeningTab.t3.tab(current: .shelf, t3Ready: false, shelfFirst: false, barShown: true), .home)
        XCTAssertEqual(OpeningTab.last.tab(current: .t3, t3Ready: false, shelfFirst: false, barShown: true), .home)
    }

    func testShelfItemsOpenTheShelfWhateverTheChoice() {
        for choice in OpeningTab.allCases {
            XCTAssertEqual(choice.tab(current: .home, t3Ready: true, shelfFirst: true, barShown: true), .shelf)
        }
    }

    func testHiddenTabBarAlwaysOpensHome() {
        for choice in OpeningTab.allCases {
            for current in NotchTab.allCases {
                XCTAssertEqual(choice.tab(current: current, t3Ready: false, shelfFirst: false, barShown: false), .home)
                XCTAssertEqual(choice.tab(current: current, t3Ready: true, shelfFirst: true, barShown: false), .home)
            }
        }
    }

    func testTabBarHidesOnlyWithoutT3AndWithoutShelfTabs() {
        XCTAssertFalse(NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: true, alwaysShowTabs: false,
                                         clipboardHistory: false, clipboardEmpty: true, prompter: false))
        XCTAssertFalse(NotchTab.barShown(t3Enabled: false, shelfEnabled: false, shelfEmpty: false, alwaysShowTabs: true,
                                         clipboardHistory: false, clipboardEmpty: true, prompter: false))
        XCTAssertTrue(NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: false, alwaysShowTabs: false,
                                        clipboardHistory: false, clipboardEmpty: true, prompter: false))
        XCTAssertTrue(NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: true, alwaysShowTabs: true,
                                        clipboardHistory: false, clipboardEmpty: true, prompter: false))
        XCTAssertTrue(NotchTab.barShown(t3Enabled: true, shelfEnabled: false, shelfEmpty: true, alwaysShowTabs: false,
                                        clipboardHistory: false, clipboardEmpty: true, prompter: false))
    }

    func testClipboardHistoryWithItemsKeepsTheBarShownOnAnEmptyShelf() {
        XCTAssertTrue(NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: true, alwaysShowTabs: false,
                                        clipboardHistory: true, clipboardEmpty: false, prompter: false))
        XCTAssertFalse(NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: true, alwaysShowTabs: false,
                                         clipboardHistory: true, clipboardEmpty: true, prompter: false))
        XCTAssertFalse(NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: true, alwaysShowTabs: false,
                                         clipboardHistory: false, clipboardEmpty: false, prompter: false))
        XCTAssertFalse(NotchTab.barShown(t3Enabled: false, shelfEnabled: false, shelfEmpty: true, alwaysShowTabs: false,
                                         clipboardHistory: true, clipboardEmpty: false, prompter: false))
    }

    func testOpenNotchLeavesAnyTabForHomeWhenTheBarHides() {
        for tab in NotchTab.allCases {
            XCTAssertEqual(tab.whileOpen(barShown: false, t3Enabled: true, prompter: true), .home)
            XCTAssertEqual(tab.whileOpen(barShown: true, t3Enabled: true, prompter: true), tab)
        }
    }

    func testRemovingTheLastShelfItemHidesTheBarAndLeavesShelf() {
        let before = NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: false, alwaysShowTabs: false,
                                       clipboardHistory: false, clipboardEmpty: true, prompter: false)
        let after = NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: true, alwaysShowTabs: false,
                                      clipboardHistory: false, clipboardEmpty: true, prompter: false)
        XCTAssertEqual(NotchTab.shelf.whileOpen(barShown: before, t3Enabled: false, prompter: false), .shelf)
        XCTAssertEqual(NotchTab.shelf.whileOpen(barShown: after, t3Enabled: false, prompter: false), .home)
    }

    func testTurningT3OffWithShelfItemsLeavesTheT3TabForHome() {
        let barShown = NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: false, alwaysShowTabs: false,
                                         clipboardHistory: false, clipboardEmpty: true, prompter: false)
        XCTAssertTrue(barShown)
        XCTAssertEqual(NotchTab.t3.whileOpen(barShown: barShown, t3Enabled: false, prompter: false), .home)
        XCTAssertEqual(NotchTab.shelf.whileOpen(barShown: barShown, t3Enabled: false, prompter: false), .shelf)
        XCTAssertEqual(NotchTab.home.whileOpen(barShown: barShown, t3Enabled: false, prompter: false), .home)
    }

    func testTurningAlwaysShowTabsOffOnAnEmptiedShelfLeavesForHome() {
        let before = NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: true, alwaysShowTabs: true,
                                       clipboardHistory: false, clipboardEmpty: true, prompter: false)
        let after = NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: true, alwaysShowTabs: false,
                                      clipboardHistory: false, clipboardEmpty: true, prompter: false)
        XCTAssertEqual(NotchTab.shelf.whileOpen(barShown: before, t3Enabled: false, prompter: false), .shelf)
        XCTAssertEqual(NotchTab.shelf.whileOpen(barShown: after, t3Enabled: false, prompter: false), .home)
    }

    func testTurningAlwaysShowTabsOffKeepsTheT3TabWhileT3IsOn() {
        let barShown = NotchTab.barShown(t3Enabled: true, shelfEnabled: true, shelfEmpty: true, alwaysShowTabs: false,
                                         clipboardHistory: false, clipboardEmpty: true, prompter: false)
        XCTAssertEqual(NotchTab.t3.whileOpen(barShown: barShown, t3Enabled: true, prompter: false), .t3)
    }

    func testPrompterShowsTheTabBarOnItsOwn() {
        XCTAssertTrue(NotchTab.barShown(t3Enabled: false, shelfEnabled: false, shelfEmpty: true, alwaysShowTabs: false,
                                        clipboardHistory: false, clipboardEmpty: true, prompter: true))
    }

    func testTurningThePrompterOffLeavesItsTabForHome() {
        XCTAssertEqual(NotchTab.prompter.whileOpen(barShown: true, t3Enabled: true, prompter: false), .home)
        XCTAssertEqual(NotchTab.prompter.whileOpen(barShown: true, t3Enabled: false, prompter: true), .prompter)
        XCTAssertEqual(NotchTab.t3.whileOpen(barShown: true, t3Enabled: true, prompter: false), .t3)
    }

    func testOnlyAnOpenDisplayResolvesTheTabWhileAnyDisplayIsOpen() {
        XCTAssertTrue(NotchTab.resolvedOnDisplay(notchOpen: true, otherNotchOpen: true))
        XCTAssertFalse(NotchTab.resolvedOnDisplay(notchOpen: false, otherNotchOpen: true))
    }

    func testEveryClosedDisplayResolvesTheTabWhenNoneIsOpen() {
        XCTAssertTrue(NotchTab.resolvedOnDisplay(notchOpen: false, otherNotchOpen: false))
    }

    func testEmptyShelfWithoutTabBarOpensHomeInsteadOfShelf() {
        let barShown = NotchTab.barShown(t3Enabled: false, shelfEnabled: true, shelfEmpty: true, alwaysShowTabs: false,
                                         clipboardHistory: false, clipboardEmpty: true, prompter: false)
        XCTAssertEqual(OpeningTab.shelf.tab(current: .shelf, t3Ready: false, shelfFirst: false, barShown: barShown), .home)
        XCTAssertEqual(OpeningTab.last.tab(current: .shelf, t3Ready: false, shelfFirst: false, barShown: barShown), .home)
    }
}
