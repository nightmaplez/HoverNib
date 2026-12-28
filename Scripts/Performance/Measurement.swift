import Darwin

// 诊断程序共用。rss、footprint、峰值、文件页和压缩页保留内核的原始字节口径。
enum Measurement {
    static func fail(_ message: String) -> Never {
        print("测量中止，" + message)
        fflush(nil)
        exit(1)
    }

    static func memory(_ task: task_name_t = mach_task_self_) -> task_vm_info {
        var info = task_vm_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(task, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { fail("task_info 返回 \(result)") }
        return info
    }

    static func usage(_ pid: pid_t) -> rusage_info_v4 {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard status == 0 else { fail("无法读取 PID \(pid) 的 CPU 时间") }
        return info
    }

    static func cpuTicks() -> UInt64 {
        let info = usage(getpid())
        return info.ri_user_time + info.ri_system_time
    }

    static let header = "rss,peakRSS,footprint,peakFootprint,internal,external,compressed,device,graphics"

    static func fields(_ info: task_vm_info) -> String {
        let resident = "\(info.resident_size),\(info.resident_size_peak),\(info.phys_footprint),\(info.ledger_phys_footprint_peak)"
        return "\(resident),\(info.internal),\(info.external),\(info.compressed),\(info.device),\(info.ledger_tag_graphics_footprint)"
    }
}
