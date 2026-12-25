import Foundation
import Security

/// Whether the other end of the line is Understudy. It may switch the microphone on for the user's key, so nothing else may answer in its place.
/// Understudy checks this app the same way (`Peer` in mac/app/Sources/AgentCore/Voice.swift).
///
/// It keeps out every program that only claims to be Understudy. It can't keep out one of the user's own programs that is built to break in: that one
/// could sign itself with the user's key, or open the line itself and then turn into the real Understudy while another half of it keeps talking. See "Known limit" in the README.
enum Peer {
    static let understudy = "/Applications/Understudy.app"

    /// Why the program at the other end isn't let in, or nil. `privateCopy`: a test with its own folder, where only the signature counts.
    /// `starter`: it must also be the program that has started this one, and still be the one it was then.
    static func refusal(_ fd: Int32, privateCopy: Bool, starter: Bool = false) -> String? {
        var token = audit_token_t(), size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, 0 /* SOL_LOCAL */, 6 /* LOCAL_PEERTOKEN */, &token, &size) == 0, size == socklen_t(MemoryLayout<audit_token_t>.size) else { return "it can't be identified" }
        guard let team = ownTeam else { return "Talk Back has no signature of its own to compare with" }
        let id = withUnsafeBytes(of: &token) { Data($0) }, (pid, version) = id.withUnsafeBytes { ($0.load(fromByteOffset: 20, as: pid_t.self), $0.load(fromByteOffset: 28, as: Int32.self)) }
        if starter, pid != getppid() || version != starterVersion { return "it isn't the program that started this one" }
        var code: SecCode?, rule: SecRequirement?, fixed: SecStaticCode?, info: CFDictionary?, place: CFURL?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: id] as CFDictionary, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple generic and identifier \"dev.understudy.app\" and certificate leaf[subject.OU] = \"\(team)\"" as CFString, [], &rule) == errSecSuccess,
              SecCodeCheckValidity(code, [], rule) == errSecSuccess else { return "it isn't Understudy" }
        guard SecCodeCopyStaticCode(code, [], &fixed) == errSecSuccess, let fixed, SecCodeCopySigningInformation(fixed, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess, let d = info as? [CFString: Any],
              let flags = d[kSecCodeInfoFlags] as? UInt32, flags & 0x10000 != 0, !open.contains(where: { (d[kSecCodeInfoEntitlementsDict] as? [String: Any])?[$0] as? Bool == true }) else { return "other programs could change it while it runs" }
        if privateCopy { return nil }
        guard SecCodeCopyPath(fixed, [], &place) == errSecSuccess, (place as URL?)?.standardizedFileURL.path == understudy else { return "it isn't the installed one" }
        if starter, !(App.path(getpid()) ?? "").hasPrefix(understudy + "/Contents/Helpers/") { return "this copy isn't the one inside it" }
        return isPlain(pid) ? nil : "it was started in a test mode"
    }
    /// What would let other programs put their own code into it.
    private static let open = ["com.apple.security.get-task-allow", "com.apple.security.cs.allow-dyld-environment-variables", "com.apple.security.cs.disable-library-validation"]

    private static let ownTeam: String? = {
        var me: SecCode?, fixed: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &fixed) == errSecSuccess, let fixed,
              SecCodeCopySigningInformation(fixed, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [CFString: Any])?[kSecCodeInfoTeamIdentifier] as? String
    }()

    /// Which program started this one. macOS counts every program that a process turns into, and keeps the number its parent had at that moment. So one that opens the line, starts
    /// this program and then turns into the real Understudy is found out, whoever used the line last.
    private static let starterVersion: Int32? = {
        var b = [UInt8](repeating: 0, count: 56)      // struct proc_uniqidentifierinfo
        return ids(getpid(), &b) ? b.withUnsafeBytes { $0.load(fromByteOffset: 36, as: Int32.self) } : nil        // p_orig_ppidversion
    }()
    private static func ids(_ pid: pid_t, _ b: inout [UInt8]) -> Bool { proc_pidinfo(pid, 17 /* PROC_PIDUNIQIDENTIFIERINFO */, 0, &b, 56) == 56 }
    /// Whether this process is still the program it was when it started this one.
    static func isStillStarter(_ pid: pid_t) -> Bool {
        var b = [UInt8](repeating: 0, count: 56)
        return ids(pid, &b) && b.withUnsafeBytes { $0.load(fromByteOffset: 32, as: Int32.self) } == starterVersion        // p_idversion
    }

    /// Whether a program was started with nothing but its own name, and not with a folder for tests. No when that can't be read.
    private static func isPlain(_ pid: pid_t) -> Bool {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], count: Int32 = 0, size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return false }
        var b = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &b, &size, nil, 0) == 0 else { return false }
        memcpy(&count, b, 4); return count == 1 && Data(b).range(of: Data("\0UNDERSTUDY_HOME=".utf8)) == nil
    }
}
