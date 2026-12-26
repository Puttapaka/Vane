// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Darwin
import Foundation

/// An app and how much processor time it is using. As in Activity Monitor, 100% is one core.
public struct BusyApp: Identifiable, Sendable, Equatable {
    /// Where the app is.
    public let id: String
    public let name: String
    public let percent: Double

    public init(id: String, name: String, percent: Double) {
        self.id = id
        self.name = name
        self.percent = percent
    }
}

/// Finds the apps using the most processor time, by comparing each process with the last look.
/// macOS only lets Vane see processes that belong to this user, so system services are not included.
final class BusyApps: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.vane.apps", qos: .utility)
    private var last: [pid_t: UInt64] = [:]
    private var lastLook: UInt64 = 0

    func look(_ report: @escaping @Sendable ([BusyApp]) -> Void) {
        queue.async { report(self.measure()) }
    }

    /// Empty the first time, when there is nothing to compare with.
    func measure() -> [BusyApp] {
        let now = mach_absolute_time()
        let elapsed = Double(now - lastLook)
        var times: [pid_t: UInt64] = [:]
        var busy: [String: Double] = [:]
        for pid in Self.processes() {
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            // Both this and `mach_absolute_time` count in the same ticks, so no conversion is needed.
            let time = info.pti_total_user + info.pti_total_system
            times[pid] = time
            guard lastLook > 0, let before = last[pid], time > before else { continue }
            let percent = Double(time - before) / elapsed * 100
            guard percent >= 1, let path = Self.path(of: pid) else { continue }
            busy[Self.app(at: path), default: 0] += percent
        }
        last = times
        lastLook = now
        return busy
            .map { BusyApp(id: $0.key, name: Self.name(of: $0.key), percent: $0.value) }
            .filter { $0.percent >= 3 }
            .sorted { $0.percent > $1.percent }
    }

    private static func processes() -> [pid_t] {
        let room = Int(proc_listallpids(nil, 0)) + 32
        var pids = [pid_t](repeating: 0, count: max(32, room))
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        return pids.prefix(max(0, Int(found))).filter { $0 > 0 }
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    /// Helpers live inside the app they work for, so the outermost bundle is the app the user knows.
    static func app(at path: String) -> String {
        guard let end = path.range(of: ".app/") else { return path }
        return String(path[..<end.lowerBound]) + ".app"
    }

    static func name(of path: String) -> String {
        let last = (path as NSString).lastPathComponent
        return last.hasSuffix(".app") ? String(last.dropLast(4)) : last
    }
}
