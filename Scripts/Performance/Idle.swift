import AppKit

// 只取同一用户进程的 task name，无需调试权限，不往被测程序注入代码。
@main
struct Idle {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count >= 3, let pid = pid_t(arguments[1]), pid > 0 else {
            Measurement.fail("需要进程号与采样时间")
        }
        var task: mach_port_name_t = 0
        let status = task_name_for_pid(mach_task_self_, pid, &task)
        guard status == KERN_SUCCESS else { Measurement.fail("task_name_for_pid 返回 \(status)") }
        defer { mach_port_deallocate(mach_task_self_, task) }

        // 首次执行新签名包时，系统校验可能让已有 PID 的映像停留数秒。
        // 等到系统确认应用启动完毕再计待机区间。内核峰值仍覆盖整个进程生命周期。
        let launched = ProcessInfo.processInfo.systemUptime
        while NSRunningApplication(processIdentifier: pid)?.isFinishedLaunching != true {
            guard kill(pid, 0) == 0, ProcessInfo.processInfo.systemUptime - launched < 120 else {
                Measurement.fail("PID \(pid) 未完成 AppKit 启动，不能计入待机均值")
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        let start = ProcessInfo.processInfo.systemUptime
        let ready = start - launched
        let initial = Measurement.usage(pid)
        let image = UUID(uuid: initial.ri_uuid)
        print("seconds,elapsed,\(Measurement.header),cpuTicks,wallTicks,readyWait,imageUUID")
        for argument in arguments.dropFirst(2) {
            guard let target = Double(argument), target.isFinite, target >= 0 else {
                Measurement.fail("无效采样时间")
            }
            let delay = target - (ProcessInfo.processInfo.systemUptime - start)
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            let info = Measurement.memory(task)
            let usage = Measurement.usage(pid)
            guard usage.ri_proc_start_abstime == initial.ri_proc_start_abstime, UUID(uuid: usage.ri_uuid) == image
            else { Measurement.fail("被测进程已更换，不合并不同版本的样本") }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let ticks = usage.ri_user_time + usage.ri_system_time
            print("\(target),\(elapsed),\(Measurement.fields(info)),\(ticks),\(mach_absolute_time()),\(ready),\(image.uuidString)")
            fflush(nil)
        }
    }
}
