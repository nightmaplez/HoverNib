import AppKit
import Carbon.HIToolbox

// 只在即将展示可见浮层时读取输入距今的秒数，不监听或保存用户按键。
struct DesktopSafety {
    let started: TimeInterval

    func allowsPresentation(now: TimeInterval, inputAge: TimeInterval, available: Bool) -> Bool {
        // 覆盖整个测试区间，包括两轮之间探针收不到本地事件的空档。
        available && inputAge > max(10, now - started)
    }

    @MainActor
    func check() {
        let kinds: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .mouseMoved, .scrollWheel,
                                    .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                    .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                                    .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        let available = !IsSecureEventInputEnabled()
            && NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.loginwindow"
            && CGDisplayIsAsleep(CGMainDisplayID()) == 0
        let age = kinds.reduce(Double.infinity) {
            min($0, CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $1))
        }
        guard allowsPresentation(now: ProcessInfo.processInfo.systemUptime, inputAge: age, available: available)
        else { Measurement.fail("桌面锁定、正在安全输入或检测到用户操作，停止显示测试浮层") }
    }
}
