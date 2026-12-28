import AppKit
import Darwin

// 仅隔离构建会编译这段定义。正常创建 NSPanel、TextKit 和图层，跳过排序与抢焦点。
// 可见测试及正式应用直接继承 AppKit.NSPanel，隔离数据不用于推断实际显示成本。
#if ISOLATED
class NSPanel: AppKit.NSPanel {
    override func orderFrontRegardless() {}
    override func makeKey() {}
    override func makeKeyAndOrderFront(_ sender: Any?) {}
}
#endif

@MainActor
enum Resources {
    private static func ports() -> Int {
        var names: mach_port_name_array_t?
        var types: mach_port_type_array_t?
        var nameCount: mach_msg_type_number_t = 0
        var typeCount: mach_msg_type_number_t = 0
        let task = mach_task_self_
        guard mach_port_names(task, &names, &nameCount, &types, &typeCount) == KERN_SUCCESS,
              let names, let types else { Measurement.fail("无法读取 Mach 端口") }
        vm_deallocate(task, vm_address_t(UInt(bitPattern: names)), vm_size_t(nameCount) * UInt(MemoryLayout<mach_port_name_t>.stride))
        vm_deallocate(task, vm_address_t(UInt(bitPattern: types)), vm_size_t(typeCount) * UInt(MemoryLayout<mach_port_type_t>.stride))
        return Int(nameCount)
    }

    private static func descriptors() -> Int {
        let capacity = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, nil, 0)
        guard capacity > 0 else { Measurement.fail("无法读取文件描述符") }
        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: Int(capacity)) { buffer in
            let bytes = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, buffer.baseAddress, capacity)
            guard bytes > 0 else { Measurement.fail("文件描述符采样失败") }
            return Int(bytes) / MemoryLayout<proc_fdinfo>.stride
        }
    }

    static func header() {
        print("phase,\(Measurement.header),heap,allocations,windows,panels,layers,paths,animations,fd,threads,ports")
    }

    // 此处只计窗口模型树中正在使用的图层和路径，整个进程的在堆对象另由 heap 核对。
    @discardableResult
    static func snapshot(_ phase: String) -> Int {
        autoreleasepool {
            let memory = Measurement.memory()
            var heap = malloc_statistics_t()
            malloc_zone_statistics(nil, &heap)
            var info = proc_taskinfo()
            guard proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.stride)) > 0
            else { Measurement.fail("无法读取线程数") }
            let windows = NSApp.windows
            var layers = 0
            var paths = Set<ObjectIdentifier>()
            var animations = 0
            func visit(_ layer: CALayer) {
                layers += 1
                if let path = (layer as? CAShapeLayer)?.path { paths.insert(ObjectIdentifier(path)) }
                animations += layer.animationKeys()?.count ?? 0
                layer.sublayers?.forEach(visit)
            }
            for window in windows {
                if let root = window.contentView?.layer { visit(root) }
            }
            let panels = windows.filter { $0 is Panel }.count
            let objects = "\(heap.size_in_use),\(heap.blocks_in_use),\(windows.count),\(panels),\(layers),\(paths.count),\(animations)"
            print("\(phase),\(Measurement.fields(memory)),\(objects),\(descriptors()),\(info.pti_threadnum),\(ports())")
            fflush(nil)
            return animations
        }
    }
}

// 只保留弱引用。系统输入上下文可能在后续几个事件循环中才释放编辑器。
@MainActor
final class Lifetime {
    weak var session: Session?
    weak var canvas: Canvas?
    weak var window: Panel?
    weak var editor: InlineEditor?
    weak var toolbar: Toolbar?
    weak var monitor: AnyObject?
    weak var group: CALayer?
    weak var path: CGPath?

    func track(_ session: Session, on canvas: Canvas, expectsInk: Bool) {
        self.session = session
        self.canvas = canvas
        window = canvas.window as? Panel
        // 仅在验收入口查看自己的私有存储，避免在发行代码里增加测试属性。
        let state = Mirror(reflecting: session)
        toolbar = state.descendant("toolbar") as? Toolbar
        monitor = state.descendant("monitor", "some") as AnyObject?
        guard window != nil, toolbar != nil, monitor != nil else {
            Measurement.fail("没有取得面板、工具条或监听器的有效弱引用")
        }
        // 两个文字场景都从空画布开始，不能为了检查路径而预先画一笔。
        if !expectsInk {
            guard session.strokes.isEmpty else { Measurement.fail("进入文字场景前已有笔迹") }
            return
        }
        group = canvas.layer?.sublayers?.first(where: { $0.sublayers?.first is CAShapeLayer })
        path = (group?.sublayers?.first as? CAShapeLayer)?.path
        guard path != nil else { Measurement.fail("没有取得路径的有效弱引用") }
    }

    func check() {
        let list: [(String, AnyObject?)] = [("Session", session), ("Canvas", canvas), ("Panel", window),
            ("InlineEditor", editor), ("Toolbar", toolbar), ("事件监听器", monitor), ("CALayer", group), ("CGPath", path)]
        let retained = list.compactMap { $0.1 == nil ? nil : $0.0 }
        if !retained.isEmpty { Measurement.fail("仍保留 \(retained.joined(separator: "、"))") }
    }
}
