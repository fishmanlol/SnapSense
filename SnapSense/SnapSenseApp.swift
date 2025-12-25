// Copyright © 2025 Snap, Inc. All rights reserved.

import SwiftUI
#if os(macOS)
import AppKit
#endif

// MARK: - 全局服务
class AppServices {
    static let shared = AppServices()
    
    let captureService = CaptureService()
    let visionService = VisionService()
    var floatingPanel: FloatingPanel?
    var settingsWindow: NSWindow?
    
    func triggerCapture() {
        Task { @MainActor in
            print("触发截图...")
            
            guard let image = await captureService.captureRegion() else {
                print("截图取消或失败")
                return
            }
            
            print("截图成功，显示悬浮窗...")
            showFloatingWindow()
            
            // 使用存储的设置
            visionService.analyzeImage(image, customPrompt: nil)
        }
    }
    
    @MainActor
    func showFloatingWindow() {
        floatingPanel?.orderOut(nil)
        
        let view = FloatingResultView(visionService: visionService, captureService: captureService) { [weak self] in
            self?.dismissFloatingWindow()
        }
        let hostingView = NSHostingView(rootView: view)
        
        let newPanel = FloatingPanel(contentView: hostingView)
        
        // 设置 ESC 关闭回调
        newPanel.onDismiss = { [weak self] in
            self?.floatingPanel = nil
        }
        
        floatingPanel = newPanel
        newPanel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    @MainActor
    func dismissFloatingWindow() {
        floatingPanel?.orderOut(nil)
        floatingPanel = nil
    }
    
    @MainActor
    func showSettings() {
        if settingsWindow == nil {
            let settingsView = SettingsView()
            let hostingController = NSHostingController(rootView: settingsView)
            
            let window = SettingsWindow(contentViewController: hostingController)
            window.title = "SnapSense Settings"
            window.styleMask = [.titled, .closable]
            window.center()
            settingsWindow = window
        }
        
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Settings Window (支持 ESC 关闭)
class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        close()
    }
    
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // ESC key
            close()
        } else {
            super.keyDown(with: event)
        }
    }
}

@main
struct SnapSenseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // 菜单栏
        MenuBarExtra("SnapSense", systemImage: "sparkle.magnifyingglass") {
            Button("📸 Capture & Analyze") {
                AppServices.shared.triggerCapture()
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            
            Divider()
            
            Button("⚙️ Settings...") {
                Task { @MainActor in
                    AppServices.shared.showSettings()
                }
            }
            .keyboardShortcut(",", modifiers: .command)
            
            Divider()
            
            Button("Quit SnapSense") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .menuBarExtraStyle(.menu)
    }
}

// MARK: - AppDelegate
class AppDelegate: NSObject, NSApplicationDelegate {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var shortcutObserver: Any?
    private var dailyMergeTimer: Timer?
    
    // 从设置读取快捷键
    private var shortcutKey: String {
        UserDefaults.standard.string(forKey: "shortcut_key") ?? "Z"
    }
    
    private var shortcutModifiers: NSEvent.ModifierFlags {
        let raw = UserDefaults.standard.integer(forKey: "shortcut_modifiers")
        return raw == 0 ? [.command, .shift] : NSEvent.ModifierFlags(rawValue: UInt(raw))
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        print("App 启动，注册快捷键...")
        registerShortcuts()
        
        // 监听快捷键变化
        shortcutObserver = NotificationCenter.default.addObserver(
            forName: .shortcutChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reregisterShortcuts()
        }
        
        // 检查辅助功能权限
        let trusted = AXIsProcessTrustedWithOptions(
            [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        )
        print("辅助功能权限: \(trusted ? "已授权" : "未授权")")
        
        // 检查 API Key
        let apiKey = UserDefaults.standard.string(forKey: "openai_api_key") ?? ""
        if apiKey.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                Task { @MainActor in
                    AppServices.shared.showSettings()
                }
            }
        } else {
            // 启动时强制合并（只要有待处理数据就合并）
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                AppServices.shared.visionService.performMergeOnLaunch()
            }
        }
        
        // 设置定时器：每小时检查一次是否需要每日合并
        setupDailyMergeTimer()
    }
    
    private func setupDailyMergeTimer() {
        // 每小时检查一次（3600秒）
        dailyMergeTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            let apiKey = UserDefaults.standard.string(forKey: "openai_api_key") ?? ""
            if !apiKey.isEmpty {
                print("⏰ 定时检查每日合并...")
                AppServices.shared.visionService.checkAndPerformDailyMerge()
            }
        }
        // 让 Timer 在 common 模式下运行
        if let timer = dailyMergeTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
        print("⏰ 每日合并定时器已启动（每小时检查一次）")
    }
    
    private func reregisterShortcuts() {
        // 移除旧的监听器
        if let monitor = globalMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
        }
        // 重新注册
        registerShortcuts()
        print("快捷键已更新: \(shortcutDisplayString)")
    }
    
    private func registerShortcuts() {
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKeyEvent(event)
        }
        
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if self?.handleKeyEvent(event) == true {
                return nil
            }
            return event
        }
        
        print("快捷键监听器已注册: \(shortcutDisplayString)")
    }
    
    private var shortcutDisplayString: String {
        var parts: [String] = []
        if shortcutModifiers.contains(.control) { parts.append("⌃") }
        if shortcutModifiers.contains(.option) { parts.append("⌥") }
        if shortcutModifiers.contains(.shift) { parts.append("⇧") }
        if shortcutModifiers.contains(.command) { parts.append("⌘") }
        parts.append(shortcutKey)
        return parts.joined()
    }
    
    @discardableResult
    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        let currentFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let pressedKey = event.charactersIgnoringModifiers?.uppercased() ?? ""
        
        // 检查修饰键和主键是否匹配
        let modifiersMatch = currentFlags.contains(shortcutModifiers)
        let keyMatches = pressedKey == shortcutKey
        
        if modifiersMatch && keyMatches {
            print("快捷键触发: \(shortcutDisplayString)")
            DispatchQueue.main.async {
                AppServices.shared.triggerCapture()
            }
            return true
        }
        return false
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
    
    deinit {
        if let monitor = globalMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let observer = shortcutObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
