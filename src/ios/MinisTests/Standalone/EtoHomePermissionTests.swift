#!/usr/bin/env swift
// Exercise the onboarding code with a fake Home manager and a manual clock.
// No access to Home data or user defaults. Run with swift EtoHomePermissionTests.swift.
import Foundation

let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: ios.appendingPathComponent("Fork/Welcome/EtoAccess.swift"), encoding: .utf8)
func section(_ start: String, _ end: String) -> Substring {
    let lower = source.range(of: start)!.lowerBound
    return source[lower..<source.range(of: end, range: lower..<source.endIndex)!.lowerBound]
}
precondition(source.contains(".task(id: access.pending == .home) { await access.requestHomeIfPending() }"))
let script = #"""
import Foundation
import Combine
struct HMHomeManagerAuthorizationStatus: OptionSet {
    let rawValue: Int
    static let determined = Self(rawValue: 1), restricted = Self(rawValue: 2), authorized = Self(rawValue: 4)
}
final class HMHomeManager {
    static var instances = [HMHomeManager]()
    static var initial: HMHomeManagerAuthorizationStatus = []
    var authorizationStatus = initial
    weak var delegate: EtoAccess?
    init() { Self.instances.append(self) }
}
@MainActor final class UIApplication {
    static let shared = UIApplication()
    static let openSettingsURLString = "app-settings:"
    enum State { case active, inactive }
    var applicationState = State.active
    var visits = 0
    func open(_ url: URL) { visits += 1 }
}
@MainActor final class EtoAccess: NSObject {
    enum Status { case available, enabled, limited, settings, restricted }
    enum Service { case home, calendar, reminders, contacts, photos, location }
    private let location = CLLocationManager()
    final class CLLocationManager {
        weak var delegate: EtoAccess?
        enum State { case authorizedAlways, authorizedWhenInUse, notDetermined, restricted, denied }
        var authorizationStatus = State.notDetermined
        func requestWhenInUseAuthorization() {}
    }
    static func ask(_ service: Service) async throws -> Bool { fatalError() }
    func finishRequest(_ id: UUID, _ service: Service, granted: Bool, message: String? = nil) { fatalError() }
    var tick: () throws -> Void = {}
    \#(section("    private static var requestedHome", "            .calendar: .eventKit"))
    \#(section("            .location: locationStatus", "    private static func ask("))
    \#(section("    private static func homeStatus", "struct EtoAccessChoices: View")
        .replacingOccurrences(of: "try await Task.sleep(for: .milliseconds(250))", with: "try tick()"))
@MainActor func verify() async {
    let app = UIApplication.shared
    let access = EtoAccess()
    await access.requestHomeIfPending()
    precondition(HMHomeManager.instances.isEmpty)
    access.request(.home)
    precondition(HMHomeManager.instances.isEmpty && access.pending == .home)
    app.applicationState = .inactive
    var ticks = 0
    access.tick = {
        ticks += 1
        if ticks == 25 {
            precondition(HMHomeManager.instances.isEmpty)
            app.applicationState = .active
        }
        if ticks == 26 {
            precondition(HMHomeManager.instances.count == 1)
            app.applicationState = .inactive
        }
        if ticks == 55 {
            app.applicationState = .active
            HMHomeManager.instances[0].authorizationStatus = [.determined, .authorized]
        }
    }
    await access.requestHomeIfPending()
    precondition(access.pending == nil && access.states[.home] == .enabled && !access.homeNeedsHelp)
    print("PASS deferred prompt, inactive sheets and grant without a callback")
    let manager = HMHomeManager.instances[0]
    manager.authorizationStatus = [.determined]
    access.refresh()
    access.request(.home)
    precondition(app.visits == 1 && access.pending == nil && HMHomeManager.instances.count == 1)
    manager.authorizationStatus = [.restricted, .determined]
    access.refresh()
    precondition(access.states[.home] == .restricted)
    print("PASS denial opens Settings, restriction stays distinct")
    manager.authorizationStatus = []
    access.refresh()
    access.tick = {}
    access.request(.home)
    await access.requestHomeIfPending()
    precondition(access.pending == nil && access.homeNeedsHelp && access.states[.home] == .available)
    let silent = HMHomeManager.instances.last!
    access.request(.home)
    precondition(!access.homeNeedsHelp)
    await access.requestHomeIfPending()
    let retry = HMHomeManager.instances.last!
    precondition(retry !== silent && silent.delegate == nil && retry.delegate === access)
    access.homeManager(silent, didUpdate: [.determined])
    await Task.yield()
    precondition(access.homeNeedsHelp)
    access.request(.location)
    access.homeManager(retry, didUpdate: [.authorized, .determined])
    for _ in 0..<10 where access.homeNeedsHelp { await Task.yield() }
    precondition(access.states[.home] == .enabled && !access.homeNeedsHelp && access.pending == .location)
    print("PASS timeout unlocks other permissions, retry, obsolete callback and late grant")
}
await verify()
"""#
let temp = FileManager.default.temporaryDirectory.appendingPathComponent("eto-home-permission-\(UUID()).swift")
try script.write(to: temp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: temp) }
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
task.arguments = [temp.path]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
