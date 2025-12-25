import Foundation
import Combine
import ScreenCaptureKit
import AppKit

class CaptureService: NSObject, ObservableObject {
    @Published var lastCapturedImage: NSImage?
    @Published var isCapturing: Bool = false  // 防止重复触发
    
    /// 捕获全屏
    func captureScreen() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { return }
            
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let configuration = SCStreamConfiguration()
            configuration.width = display.width
            configuration.height = display.height
            
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            
            DispatchQueue.main.async {
                self.lastCapturedImage = NSImage(cgImage: image, size: NSSize(width: display.width, height: display.height))
            }
        } catch {
            print("Error capturing screen: \(error)")
        }
    }
    
    /// 交互式捕获（区域截图）
    @MainActor
    func captureRegion() async -> NSImage? {
        // 防止重复触发
        guard !isCapturing else {
            print("⚠️ 截图已在进行中，忽略重复触发")
            return nil
        }
        
        isCapturing = true
        defer { isCapturing = false }
        
        // 在后台线程运行 screencapture
        let result = await Task.detached { () -> NSImage? in
            let task = Process()
            task.launchPath = "/usr/sbin/screencapture"
            
            let tempPath = NSTemporaryDirectory() + "snapsense_temp.png"
            task.arguments = ["-i", tempPath]
            
            task.launch()
            task.waitUntilExit()
            
            // 检查退出状态：screencapture 在取消时会返回非 0 状态
            if task.terminationStatus != 0 {
                return nil
            }
            
            // 读取截图文件
            if FileManager.default.fileExists(atPath: tempPath) {
                if let image = NSImage(contentsOfFile: tempPath) {
                    // 清理临时文件
                    try? FileManager.default.removeItem(atPath: tempPath)
                    return image
                }
            }
            return nil
        }.value
        
        // 只在成功截图时才更新，保留旧截图以防取消
        if let newImage = result {
            self.lastCapturedImage = newImage
        }
        return result
    }
}

