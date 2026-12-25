import AgentCore
import AppKit

/// What a page costs while the hidden browser has it open: `Speedtest --memory "https://…,https://…"`. Clicks nothing.
@MainActor
enum Memory {
    static func peak(_ pid: pid_t) -> (now: Double, most: Double) {
        var info = rusage_info_current()
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0) } }
        return r == 0 ? (Double(info.ri_phys_footprint) / 1e6, Double(info.ri_lifetime_max_phys_footprint) / 1e6) : (0, 0)
    }

    /// Seconds of CPU a process has used.
    static func cpu(_ pid: pid_t) -> Double {
        var info = rusage_info_current(), base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0) } }
        return r == 0 ? Double(info.ri_user_time + info.ri_system_time) * Double(base.numer) / Double(base.denom) / 1e9 : 0
    }

    static func run(_ pages: [String]) async throws {
        for p in pages {
            let t = Date(), w = WebSurface(URL(string: p)!)
            try await w.settle()
            let ready = -t.timeIntervalSinceNow, first = try await w.view()
            try await Task.sleep(for: .seconds(5))
            try await w.settle()
            let v = try await w.view(), text = v.lines.joined(separator: "\n"), h = w.helpers, page = peak(h.page), gpu = peak(h.gpu), net = peak(h.network)
            print(String(format: "%@  ready %.1f s  page %.0f MB (most %.0f)  graphics %.0f  network %.0f  CPU %.1f s  | %d lines, %d controls, %d letters (at first %d)", p.padding(toLength: 48, withPad: " ", startingAt: 0), ready, page.now, page.most, gpu.now, net.now, cpu(h.page), v.lines.count, v.items.count, text.count, first.lines.joined().count))
            if options["detail"] != nil { // where the memory is
                let f = Process(), o = Pipe()
                (f.executableURL, f.arguments, f.standardOutput, f.standardError) = (URL(fileURLWithPath: "/usr/bin/footprint"), ["\(options["detail"] == "gpu" ? h.gpu : h.page)"], o, FileHandle.nullDevice)
                try f.run()
                print(String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").prefix(20).joined(separator: "\n"))
            }
            if let d = options["out"] { try? text.write(to: URL(fileURLWithPath: d).appendingPathComponent((URL(string: p)!.host() ?? "page") + ".txt"), atomically: true, encoding: .utf8) }
            if options["then"] != nil { // another site in the same window: what stays behind?
                let old = h.page
                _ = await w.go(to: URL(string: options["then"]!)!)
                try await w.settle()
                try await Task.sleep(for: .seconds(2))
                print("  then \(options["then"]!): page \(Int(peak(w.helpers.page).now)) MB\(w.helpers.page == old ? ", same process" : ", new process, the old one has \(Int(peak(old).now)) MB")")
            }
            await w.close()
        }
    }
}
