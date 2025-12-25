import SwiftUI
import AppKit
import MarkdownUI

class FloatingPanel: NSPanel {
    var onDismiss: (() -> Void)?
    static let panelWidth: CGFloat = 420
    static let minHeight: CGFloat = 400
    
    // 计算最大可用高度（不超过 dock 和菜单栏）
    static var maxAvailableHeight: CGFloat {
        guard let screen = NSScreen.main else { return 700 }
        let padding: CGFloat = 20
        return screen.visibleFrame.height - padding * 2
    }
    
    init(contentView hostingView: NSHostingView<some View>) {
        let panelWidth = FloatingPanel.panelWidth
        let panelHeight = min(FloatingPanel.maxAvailableHeight, 800) // 初始高度，最大800
        
        // 计算屏幕右上角位置
        var frameRect = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        if let screen = NSScreen.main {
            let padding: CGFloat = 20
            frameRect.origin.x = screen.visibleFrame.maxX - panelWidth - padding
            frameRect.origin.y = screen.visibleFrame.maxY - panelHeight - padding
        }
        
        super.init(
            contentRect: frameRect,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        
        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isOpaque = false
        
        // 设置最小/最大尺寸
        self.minSize = NSSize(width: panelWidth, height: FloatingPanel.minHeight)
        self.maxSize = NSSize(width: panelWidth, height: FloatingPanel.maxAvailableHeight)
        
        // 设置 contentView
        hostingView.frame = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        self.contentView = hostingView
    }
    
    override var canBecomeKey: Bool {
        return true
    }
    
    // ESC 键关闭面板
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // ESC key
            onDismiss?()
            orderOut(nil)
        } else {
            super.keyDown(with: event)
        }
    }
    
    // 允许取消操作
    override func cancelOperation(_ sender: Any?) {
        onDismiss?()
        orderOut(nil)
    }
}

struct FloatingResultView: View {
    @ObservedObject var visionService: VisionService
    @ObservedObject var captureService: CaptureService
    var onClose: () -> Void
    
    @State private var userQuestion: String = ""
    @FocusState private var isInputFocused: Bool
    
    
    // 模式标签
    @ViewBuilder
    private var modeLabel: some View {
        if visionService.usedTextMode {
            Label("Text", systemImage: "doc.text")
                .font(.caption2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.green.opacity(0.2))
                .foregroundColor(.green)
                .cornerRadius(4)
        } else {
            Label("Image", systemImage: "photo")
                .font(.caption2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.blue.opacity(0.2))
                .foregroundColor(.blue)
                .cornerRadius(4)
        }
    }
    
    // Token 信息文本
    private var tokenInfoText: some View {
        Text(tokenInfoString)
            .font(.caption2)
            .foregroundColor(.secondary)
            .lineLimit(1)
    }
    
    private var tokenInfoString: String {
        let model = visionService.lastTokenUsage?.model ?? visionService.lastRequestModel
        let modelName = model.isEmpty ? "--" : model
        
        if let usage = visionService.lastTokenUsage, usage.totalTokens > 0 {
            return "\(modelName) · \(usage.totalTokens) tokens · \(usage.costString)"
        } else {
            return "\(modelName) · --"
        }
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部：模式 + 模型 + Token（一行）+ 右上角关闭按钮
            HStack(spacing: 6) {
                modeLabel
                Text("·").foregroundColor(.secondary).font(.caption2)
                tokenInfoText
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)
            
            // 2. 截图预览（可折叠）
            if let image = captureService.lastCapturedImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 120)
                    .frame(maxWidth: .infinity)
                    .cornerRadius(8)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
            
            Divider()
                .padding(.horizontal, 12)
            
            // 3. AI 分析结果
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 流式输出：有内容就显示，即使还在处理中
                    if visionService.recognizedText.isEmpty && visionService.isProcessing {
                        HStack(spacing: 10) {
                            ProgressView()
                                .scaleEffect(0.8)
                            Text("思考中...")
                                .font(.body)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 30)
                    } else if !visionService.recognizedText.isEmpty {
                        // 使用 MarkdownUI 渲染（支持完整 Markdown：标题、列表、代码块等）
                        Markdown(visionService.recognizedText)
                            .textSelection(.enabled)
                            .markdownTheme(.docC)  // 使用 Apple Doc 风格主题
                            .frame(maxWidth: .infinity, alignment: .leading)
                        
                        // 如果还在处理中，显示打字指示器
                        if visionService.isProcessing {
                            HStack(spacing: 4) {
                                Text("●")
                                    .font(.caption)
                                    .foregroundColor(.accentColor)
                                    .opacity(0.8)
                            }
                            .padding(.top, 4)
                        }
                        
                        // 4. 建议按钮
                        if !visionService.suggestedActions.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("💡 深入了解")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(visionService.suggestedActions, id: \.self) { action in
                                        Button(action: {
                                            visionService.recordSuggestionClick(topic: action)
                                            visionService.askFollowUp(action)
                                        }) {
                                            Text(action)
                                                .font(.caption)
                                                .lineLimit(2)
                                                .truncationMode(.tail)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .background(Color.accentColor.opacity(0.15))
                                                .foregroundColor(.accentColor)
                                                .cornerRadius(10)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(visionService.isProcessing)
                                    }
                                }
                            }
                            .padding(.top, 8)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity)
            
            Divider()
                .padding(.horizontal, 12)
            
            // 5. 输入框
            HStack(spacing: 8) {
                TextField("继续提问...", text: $userQuestion)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.06))
                    .cornerRadius(18)
                    .focused($isInputFocused)
                    .onSubmit {
                        sendQuestion()
                    }
                
                Button(action: sendQuestion) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundColor(userQuestion.isEmpty ? .secondary : .accentColor)
                }
                .buttonStyle(.plain)
                .disabled(userQuestion.isEmpty || visionService.isProcessing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .frame(width: FloatingPanel.panelWidth)
        .frame(minHeight: FloatingPanel.minHeight, maxHeight: FloatingPanel.maxAvailableHeight)
        .background(VisualEffectView(material: .hudWindow, blendingMode: .behindWindow))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.15), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 20, x: 0, y: 10)
    }
    
    private func sendQuestion() {
        guard !userQuestion.isEmpty else { return }
        let question = userQuestion
        userQuestion = ""
        visionService.askFollowUp(question)
    }
}

// 流式布局（让按钮自动换行）
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = FlowResult(in: proposal.width ?? 0, subviews: subviews, spacing: spacing)
        return result.size
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = FlowResult(in: bounds.width, subviews: subviews, spacing: spacing)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + result.positions[index].x,
                                      y: bounds.minY + result.positions[index].y),
                         proposal: .unspecified)
        }
    }
    
    struct FlowResult {
        var size: CGSize = .zero
        var positions: [CGPoint] = []
        
        init(in width: CGFloat, subviews: Subviews, spacing: CGFloat) {
            var x: CGFloat = 0
            var y: CGFloat = 0
            var rowHeight: CGFloat = 0
            
            for subview in subviews {
                let size = subview.sizeThatFits(.unspecified)
                
                if x + size.width > width && x > 0 {
                    x = 0
                    y += rowHeight + spacing
                    rowHeight = 0
                }
                
                positions.append(CGPoint(x: x, y: y))
                rowHeight = max(rowHeight, size.height)
                x += size.width + spacing
                
                self.size.width = max(self.size.width, x)
            }
            
            self.size.height = y + rowHeight
        }
    }
}

// 自定义圆角功能已移除（未使用且导致 Swift 6 并发问题）

struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }
    
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

