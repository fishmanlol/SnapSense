import Foundation
import Combine
import AppKit
import Carbon

class ShortcutManager: ObservableObject {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var hotKeyRef: EventHotKeyRef?
    private var onTriggerCallback: (() -> Void)?
    
    // 单例，用于 Carbon 回调
    static var shared: ShortcutManager?
    
    func startMonitoring(onTrigger: @escaping () -> Void) {
        self.onTriggerCallback = onTrigger
        ShortcutManager.shared = self
        
        // 方法1：使用 Carbon HotKey API（更可靠，不需要辅助功能权限）
        registerCarbonHotKey()
        
        // 方法2：作为备用，也注册 NSEvent 监听器
        registerNSEventMonitors(onTrigger: onTrigger)
    }
    
    private func registerCarbonHotKey() {
        // Shift + Cmd + Z
        // keyCode 6 = 'Z'
        // cmdKey = 256 (0x100), shiftKey = 512 (0x200)
        let modifiers: UInt32 = UInt32(cmdKey | shiftKey)
        let keyCode: UInt32 = 6 // 'Z'
        
        var hotKeyID = EventHotKeyID()
        hotKeyID.signature = OSType(0x534E5350) // "SNSP" as identifier
        hotKeyID.id = 1
        
        // 安装事件处理器
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        
        InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, event, _) -> OSStatus in
                ShortcutManager.shared?.handleHotKey()
                return noErr
            },
            1,
            &eventType,
            nil,
            nil
        )
        
        // 注册热键
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        
        if status != noErr {
            print("Failed to register Carbon hot key: \(status)")
        } else {
            print("Carbon hot key registered successfully (Shift+Cmd+Z)")
        }
    }
    
    private func handleHotKey() {
        DispatchQueue.main.async { [weak self] in
            self?.onTriggerCallback?()
        }
    }
    
    private func registerNSEventMonitors(onTrigger: @escaping () -> Void) {
        // 全局监听器（需要辅助功能权限）
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.contains([.command, .shift]) && event.keyCode == 6 {
                DispatchQueue.main.async {
                    onTrigger()
                }
            }
        }
        
        // 本地监听器（App 在前台时）
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.contains([.command, .shift]) && event.keyCode == 6 {
                onTrigger()
                return nil
            }
            return event
        }
    }
    
    /// 检查并请求辅助功能权限
    static func checkAccessibilityPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
    
    deinit {
        if let hotKeyRef = hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let globalMonitor = globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        if let localMonitor = localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
    }
}

