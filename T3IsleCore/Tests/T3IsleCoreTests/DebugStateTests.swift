import XCTest
@testable import T3IsleCore

final class DebugStateTests: XCTestCase {
    private let monitor = DebugState.HeadphonesMonitor(bluetooth: .denied, status: .listening)
    private let pomodoro = DebugState.Pomodoro(enabled: false, phase: .idle, running: false, lengths: .standard)
    private let clipboard = DebugState.Clipboard(enabled: false, watching: false, items: 0)
    private let prompter = DebugState.Prompter(enabled: false, characters: 0, playing: false, speed: 20, offset: 0, length: 0)

    private func state() throws -> DebugState {
        let t3 = try JSONDecoder().decode(DebugState.T3.self, from: Fixture.data("debug-state-question.json"))
        return DebugState(notch: .closed, tab: .t3, tabBarShown: true, settingsOpen: false, closedActivity: .t3, headphones: nil,
                          notchViewModels: 1, headphonesMonitor: monitor, hudAccessibility: .unchecked,
                          accessibilityOverride: nil, hudReplacement: false, pomodoro: pomodoro,
                          clipboardHistory: clipboard, prompter: prompter, textEntry: nil, t3: t3)
    }

    func testEncodingIsByteStableAndRoundTrips() throws {
        let first = try DebugState.encoded(try state())
        let second = try DebugState.encoded(try state())
        XCTAssertEqual(first, second)
        XCTAssertEqual(try JSONDecoder().decode(DebugState.self, from: first), try state())
    }

    func testEveryKeyIsPresentEvenWhenEmpty() throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: DebugState.encoded(try state())) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["notch", "tab", "tabBarShown", "settingsOpen", "closedActivity", "headphones", "notchViewModels",
                                          "headphonesMonitor", "hudAccessibility", "accessibilityOverride", "hudReplacement", "pomodoro",
                                          "clipboardHistory", "prompter", "textEntry", "t3"])
        XCTAssertTrue(object["headphones"] is NSNull)
        XCTAssertTrue(object["textEntry"] is NSNull)
        XCTAssertTrue(object["accessibilityOverride"] is NSNull)
        XCTAssertEqual(object["closedActivity"] as? String, "t3")
        XCTAssertEqual(object["pomodoro"] as? NSDictionary, ["enabled": false, "phase": "idle", "running": false,
                                                            "focusMinutes": 25, "breakMinutes": 5])
        XCTAssertEqual(object["clipboardHistory"] as? NSDictionary, ["enabled": false, "watching": false, "items": 0])
        XCTAssertEqual(object["prompter"] as? NSDictionary,
                       ["enabled": false, "characters": 0, "playing": false, "speed": 20, "offset": 0, "length": 0])
        let t3 = try XCTUnwrap(object["t3"] as? [String: Any])
        XCTAssertEqual(Set(t3.keys), ["enabled", "source", "replay", "connection", "presence", "threads", "prompts", "agents",
                                      "banner", "providers"])
        XCTAssertTrue(t3["banner"] is NSNull)
    }

    func testALocalThreadLeavesOutTheEnvironmentAndMachineKeys() throws {
        let local = T3Thread(id: "local", title: "Local", project: "t3isle", provider: "codex", mood: .idle, since: nil,
                             updatedAt: Date(timeIntervalSince1970: 0))
        let t3 = DebugState.T3(enabled: true, source: .replay, replay: nil, connection: .live, presence: .none, threads: [local],
                               prompts: [], cards: [], banner: nil, providers: [])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: DebugState.encoded(t3)) as? [String: Any])
        let threads = try XCTUnwrap(object["threads"] as? [[String: Any]])
        XCTAssertEqual(threads.map { Set($0.keys) }, [["id", "title", "project", "mood", "snoozed"]])
    }

    func testAppFieldsUseFlatNames() throws {
        let headphones = HeadphonesConnect(address: "debug", name: "AirPods Pro", kind: .airpodsPro)
        let state = DebugState(notch: .open, tab: .shelf, tabBarShown: false, settingsOpen: true, closedActivity: .headphones(headphones),
                               headphones: headphones, notchViewModels: 2,
                               headphonesMonitor: DebugState.HeadphonesMonitor(bluetooth: .notDetermined, status: .watching),
                               hudAccessibility: .unreachable, accessibilityOverride: .unreachable, hudReplacement: true,
                               pomodoro: DebugState.Pomodoro(enabled: true, phase: .rest, running: true,
                                                             lengths: PomodoroLengths(focusMinutes: 50, breakMinutes: 10)),
                               clipboardHistory: DebugState.Clipboard(enabled: true, watching: true, items: 3),
                               prompter: DebugState.Prompter(enabled: true, characters: 42, playing: true, speed: 30,
                                                             offset: 120, length: 400),
                               textEntry: DebugState.TextEntry(kind: .answer, characters: 16),
                               t3: try state().t3)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: DebugState.encoded(state)) as? [String: Any])
        XCTAssertEqual(object["notch"] as? String, "open")
        XCTAssertEqual(object["tab"] as? String, "shelf")
        XCTAssertEqual(object["tabBarShown"] as? Bool, false)
        XCTAssertEqual(object["settingsOpen"] as? Bool, true)
        XCTAssertEqual(object["closedActivity"] as? String, "headphones")
        XCTAssertEqual(object["headphones"] as? [String: String], ["name": "AirPods Pro", "kind": "airpodsPro"])
        XCTAssertEqual(object["notchViewModels"] as? Int, 2)
        XCTAssertEqual(object["headphonesMonitor"] as? [String: String], ["bluetooth": "not-determined", "status": "watching"])
        XCTAssertEqual(object["hudAccessibility"] as? String, "unreachable")
        XCTAssertEqual(object["accessibilityOverride"] as? String, "unreachable")
        XCTAssertEqual(object["hudReplacement"] as? Bool, true)
        XCTAssertEqual(object["pomodoro"] as? NSDictionary, ["enabled": true, "phase": "break", "running": true,
                                                            "focusMinutes": 50, "breakMinutes": 10])
        XCTAssertEqual(object["clipboardHistory"] as? NSDictionary, ["enabled": true, "watching": true, "items": 3])
        XCTAssertEqual(object["prompter"] as? NSDictionary,
                       ["enabled": true, "characters": 42, "playing": true, "speed": 30, "offset": 120, "length": 400])
        XCTAssertEqual(object["textEntry"] as? NSDictionary,
                       ["kind": "answer", "characters": 16, "sending": false, "failure": NSNull()])
        XCTAssertEqual(DebugState.Activity(.pomodoro).rawValue, "pomodoro")
    }
}

final class DebugEventLogTests: XCTestCase {
    func testEncodesOneEventPerLine() throws {
        let time = try XCTUnwrap(WireDate.parse("2026-11-16T10:00:00.123Z"))
        let event = DebugEvent(time: time, name: "command.ran",
                               attributes: ["input": "t3isle-debug://replay/question?n=4", "command": "replay question"])
        XCTAssertEqual(event.line, #"{"time":"2026-11-16T10:00:00.123Z","event":"command.ran","#
                       + #""attributes":{"command":"replay question","input":"t3isle-debug://replay/question?n=4"}}"#)
        XCTAssertEqual(DebugEvent(time: time, name: "notch.opened").line,
                       #"{"time":"2026-11-16T10:00:00.123Z","event":"notch.opened","attributes":{}}"#)
    }

    func testEscapesValuesIntoValidJSON() throws {
        let message = "Usage: \"replay\"\nnext line"
        let line = DebugEvent(time: Scenario.anchor, name: "command.failed", attributes: ["message": message]).line
        XCTAssertFalse(line.contains("\n"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        XCTAssertEqual((object["attributes"] as? [String: String])?["message"], message)
    }

    func testAppendsAndRotatesALargeLogOnOpen() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("debug-event-log-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folders = StateFolders.isolated(in: root)
        try folders.createLogs()
        let old = Data(String(repeating: "x", count: 64).utf8)
        try old.write(to: folders.eventLog)

        let rotating = DebugEventLog(folders: folders, rotateAtBytes: 32)
        rotating.record("first", at: Date(timeIntervalSince1970: 0))
        rotating.flush()
        XCTAssertEqual(try Data(contentsOf: folders.rotatedEventLog), old)

        let appending = DebugEventLog(folders: folders, rotateAtBytes: 5_000_000)
        appending.record("second", ["n": "2"], at: Date(timeIntervalSince1970: 0))
        appending.flush()
        let lines = try String(contentsOf: folders.eventLog, encoding: .utf8).split(separator: "\n")
        let events = try lines.map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])["event"] as? String }
        XCTAssertEqual(events, ["first", "second"])
    }

    func testALateWriteFromAnEarlierProcessKeepsTheNewProcessLine() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("debug-event-log-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folders = StateFolders.isolated(in: root)

        let quitting = DebugEventLog(folders: folders)
        quitting.flush()
        let launched = DebugEventLog(folders: folders)
        launched.record("app.launched", at: Date(timeIntervalSince1970: 0))
        launched.flush()
        quitting.record("app.terminating", at: Date(timeIntervalSince1970: 0))
        quitting.flush()

        let lines = try String(contentsOf: folders.eventLog, encoding: .utf8).split(separator: "\n")
        let events = try lines.map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])["event"] as? String }
        XCTAssertEqual(events, ["app.launched", "app.terminating"])
    }
}
