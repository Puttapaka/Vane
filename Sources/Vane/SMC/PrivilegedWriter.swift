// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Foundation

/// Invokes the bundled `vane-smc-helper` safely.
/// Automatically performs a **single one-time install** the very first time a user
/// changes fan speed on a new Mac, placing a root-owned helper at
/// `/Library/Application Support/Vane/vane-smc-helper` with a `visudo`-validated
/// scoped sudoers entry. After that single prompt, every speed/mode change runs
/// instantaneously via `sudo -n` with zero prompts and zero background daemons.
public struct PrivilegedWriter: Sendable {
    public static let installedHelperPath = "/Library/Application Support/Vane/vane-smc-helper"
    public static let sudoersPath = "/etc/sudoers.d/vane-smc-helper"

    public init() {}

    public enum WriteError: Error, LocalizedError, Sendable {
        case helperNotFound
        case authorizationCancelled
        case executionFailed(String)

        public var errorDescription: String? {
            switch self {
            case .helperNotFound:
                "SMC helper binary is missing from the app bundle."
            case .authorizationCancelled:
                "Administrator authorization was cancelled."
            case .executionFailed(let message):
                message
            }
        }
    }

    /// True when the root-owned helper and scoped sudoers rule are installed and ready.
    public var isPasswordlessInstalled: Bool {
        let fm = FileManager.default
        return fm.isExecutableFile(atPath: Self.installedHelperPath)
            && fm.fileExists(atPath: Self.sudoersPath)
    }

    public func helperURL() -> URL? {
        if FileManager.default.isExecutableFile(atPath: Self.installedHelperPath) {
            return URL(fileURLWithPath: Self.installedHelperPath)
        }
        return bundledHelperURL()
    }

    public func bundledHelperURL() -> URL? {
        if let bundleHelper = Bundle.main.executableURL?
            .deletingLastPathComponent()
            .appendingPathComponent("vane-smc-helper"),
           FileManager.default.isExecutableFile(atPath: bundleHelper.path) {
            return bundleHelper
        }
        return nil
    }

    /// One-time installation, run as root.
    ///
    /// Everything is staged inside a freshly created root-owned folder. A shared location such as /tmp would let
    /// another process swap the sudoers file between the `visudo` check and the move, and gain root.
    static func installScript(
        bundledPath: String,
        installDir: String = "/Library/Application Support/Vane",
        sudoersPath: String = Self.sudoersPath,
        owner: String = "root",
        group: String = "wheel"
    ) -> String {
        let helper = installDir + "/vane-smc-helper"
        let staged = installDir + "/sudoers.staged"
        // The rule always names the real install path; sudoers needs its space escaped.
        let rule = "%admin ALL=(root) NOPASSWD: " + installedHelperPath.replacingOccurrences(of: " ", with: "\\ ")
        let own = "-o \(shellEscape(owner)) -g \(shellEscape(group))"

        return [
            "/bin/rm -rf \(shellEscape(installDir))",
            // No -p: fail rather than accept a folder someone else created in between.
            "/bin/mkdir -m 755 \(shellEscape(installDir))",
            "/usr/sbin/chown \(shellEscape(owner + ":" + group)) \(shellEscape(installDir))",
            "/usr/bin/install \(own) -m 755 \(shellEscape(bundledPath)) \(shellEscape(helper))",
            "/usr/bin/printf '%s\\n' \(shellEscape(rule)) > \(shellEscape(staged))",
            "/usr/sbin/visudo -cf \(shellEscape(staged))",
            "/usr/bin/install \(own) -m 440 \(shellEscape(staged)) \(shellEscape(sudoersPath))",
            "/bin/rm -f \(shellEscape(staged))"
        ].joined(separator: " && ")
    }

    /// Explicitly installs the passwordless helper (without changing fan speed).
    public func installPasswordlessHelper() throws {
        guard let bundled = bundledHelperURL() else {
            throw WriteError.helperNotFound
        }
        try runWithAdminPrompt(shellCommand: Self.installScript(bundledPath: bundled.path))
    }

    /// Removes the root-owned helper and its sudoers rule cleanly.
    public func uninstallPasswordlessHelper() throws {
        let installDir = "/Library/Application Support/Vane"
        let shellSteps = [
            "rm -f \(Self.shellEscape(Self.sudoersPath))",
            "rm -f \(Self.shellEscape(Self.installedHelperPath))",
            "rmdir \(Self.shellEscape(installDir)) 2>/dev/null || true"
        ].joined(separator: "; ")
        try runWithAdminPrompt(shellCommand: shellSteps)
    }

    public func setManualRPM(fanIndex: Int, rpm: Double) throws {
        let rounded = Int(rpm.rounded())
        try runHelper(arguments: ["set", "\(fanIndex)", "\(rounded)"])
    }

    public func setAuto(fanIndex: Int) throws {
        try runHelper(arguments: ["auto", "\(fanIndex)"])
    }

    private func runHelper(arguments: [String]) throws {
        // 1. Already root
        if geteuid() == 0, let helper = helperURL() {
            try execDirect(executable: helper.path, arguments: arguments)
            return
        }

        // 2. Installed passwordless helper -> instant, silent, zero prompts!
        if isPasswordlessInstalled {
            do {
                try execDirect(
                    executable: "/usr/bin/sudo",
                    arguments: ["-n", Self.installedHelperPath] + arguments
                )
                return
            } catch let WriteError.executionFailed(message) {
                let lower = message.lowercased()
                let isAuthFailure = lower.contains("a password is required")
                    || lower.contains("not allowed to execute")
                    || lower.contains("sorry, user")
                if !isAuthFailure {
                    throw WriteError.executionFailed(message)
                }
                // Fall through to one-time install/repair below
            }
        }

        // 3. First time ever (or sudoers missing): install helper AND run this fan command
        // in ONE single administrator prompt so the user is never asked again.
        guard let bundled = bundledHelperURL() else {
            throw WriteError.helperNotFound
        }
        let escapedDst = Self.shellEscape(Self.installedHelperPath)
        let escapedArgs = arguments.map(Self.shellEscape).joined(separator: " ")
        let combined = "\(Self.installScript(bundledPath: bundled.path)) && \(escapedDst) \(escapedArgs)"
        try runWithAdminPrompt(shellCommand: combined)
    }

    private func execDirect(executable: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let errPipe = Pipe()
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let msg = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Helper failed."
            throw WriteError.executionFailed(msg)
        }
    }

    private func runWithAdminPrompt(shellCommand: String) throws {
        let scriptSource = "do shell script \"\(appleScriptEscape(shellCommand))\" with administrator privileges"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", scriptSource]
        let errPipe = Pipe()
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if message.contains("-128") || message.localizedCaseInsensitiveContains("cancel") {
                throw WriteError.authorizationCancelled
            }
            throw WriteError.executionFailed(message.isEmpty ? "Could not apply fan speed." : message)
        }
    }

    private static func shellEscape(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
