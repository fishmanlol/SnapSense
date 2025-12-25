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
        self.level = .normal  // 允许被其他窗口覆盖
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isOpaque = false
        self.isMovableByWindowBackground = true  // 允许拖动整个窗口
        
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

// 聊天气泡视图
struct ChatBubbleView: View {
    let message: ChatMessage
    
    private var timeString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: message.timestamp)
    }
    
    var body: some View {
        if message.isDivider {
            // 分隔线：表示新的截图分析
            HStack(spacing: 12) {
                Rectangle()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(height: 1)
                Text("新截图 · \(timeString)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Rectangle()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(height: 1)
            }
            .padding(.vertical, 8)
        } else {
            HStack {
                if message.isUser {
                    Spacer(minLength: 50)
                }
                
                VStack(alignment: message.isUser ? .trailing : .leading, spacing: 8) {
                    // 如果有截图，显示截图
                    if let image = message.image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 280, maxHeight: 180)
                            .cornerRadius(12)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                            )
                    }
                    
                    // 只有内容不为空时才显示文字气泡
                    if !message.content.isEmpty {
                        if message.isUser {
                            Text(message.content)
                                .font(.body)
                                .padding(12)
                                .background(Color.accentColor.opacity(0.2))
                                .foregroundColor(.primary)
                                .cornerRadius(16)
                        } else {
                            Markdown(message.content)
                                .textSelection(.enabled)
                                .markdownTheme(.docC)
                                .padding(12)
                                .background(Color(.windowBackgroundColor).opacity(0.5))
                                .cornerRadius(16)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: message.isUser ? .trailing : .leading)
                
                if !message.isUser {
                    Spacer(minLength: 50)
                }
            }
        }
    }
}

struct FloatingResultView: View {
    @ObservedObject var visionService: VisionService
    @ObservedObject var captureService: CaptureService
    var onClose: () -> Void
    
    @State private var userQuestion: String = ""
    @FocusState private var isInputFocused: Bool
    
    // 用户一旦手动滚动离开底部，就停止自动滚动；用户滚回到底部再恢复
    // 改为：每次 stream 开始自动 pin 到底部；一旦用户向上滚动，直到下次 stream 才恢复自动 pin
    @State private var userPinnedScroll: Bool = false
    @State private var scrollViewHeight: CGFloat = 0
    
    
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
            
            // 2. 顶部截图预览已移除：截图会出现在聊天历史里
            
            Divider()
                .padding(.horizontal, 12)
            
            // 3. 聊天历史 + AI 分析结果
            ScrollViewReader { scrollProxy in
                GeometryReader { scrollGeo in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            // 显示聊天历史
                            ForEach(visionService.chatMessages) { message in
                                ChatBubbleView(message: message)
                            }
                        
                            // 1) suggestions：占位留空间但隐藏；只在生成完成后显示内容
                            let showSuggestions = !visionService.suggestedActions.isEmpty && !visionService.isProcessing
                            VStack(alignment: .leading, spacing: 8) {
                                Text("💡 深入了解")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .opacity(showSuggestions ? 1.0 : 0.0)
                                
                                FlowLayout(spacing: 10) {
                                    if showSuggestions {
                                        ForEach(visionService.suggestedActions, id: \.self) { action in
                                            Button(action: {
                                                visionService.recordSuggestionClick(topic: action)
                                                visionService.askFollowUp(action)
                                            }) {
                                                Text(action)
                                                    .font(.caption)
                                                    .lineLimit(1)
                                                    .truncationMode(.tail)
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 8)
                                                    .frame(maxWidth: 260, alignment: .leading)
                                                    .fixedSize(horizontal: true, vertical: false)
                                                    .background(Color.accentColor.opacity(0.15))
                                                    .foregroundColor(.accentColor)
                                                    .cornerRadius(10)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    } else {
                                        // 占位 chip：只用于占位高度，不可见
                                        ForEach(["_", "_", "_"], id: \.self) { _ in
                                            Text("placeholder")
                                                .font(.caption)
                                                .lineLimit(1)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .frame(maxWidth: 260, alignment: .leading)
                                                .fixedSize(horizontal: true, vertical: false)
                                                .opacity(0.0)
                                        }
                                    }
                                }
                            }
                            .frame(height: 78, alignment: .topLeading) // 始终占位
                            .transaction { txn in txn.animation = nil }
                            .padding(.top, 8)
                        
                            // 用于滚动到底部的锚点（同时用于判断用户是否在底部）
                            Color.clear
                                .frame(height: 1)
                                .id("bottom")
                                .background(
                                    GeometryReader { bottomGeo in
                                        Color.clear.preference(
                                            key: BottomSentinelYPreferenceKey.self,
                                            value: bottomGeo.frame(in: .named("scrollArea")).minY
                                        )
                                    }
                                )
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .coordinateSpace(name: "scrollArea")
                    .frame(maxWidth: .infinity)
                    .onAppear { scrollViewHeight = scrollGeo.size.height }
                    .onChange(of: scrollGeo.size.height) { scrollViewHeight = scrollGeo.size.height }
                    .onPreferenceChange(BottomSentinelYPreferenceKey.self) { bottomMinY in
                        // bottomMinY <= scrollViewHeight 说明底部在可视范围内（接近底部）
                        let atBottom = bottomMinY <= (scrollViewHeight + 16)
                        // 仅在“stream 进行中”时检测用户是否向上滚动；
                        // 一旦用户离开底部，就锁定（直到下一次 stream 才解锁）
                        if visionService.isProcessing && !userPinnedScroll && !atBottom {
                            userPinnedScroll = true
                        }
                    }
                    .onChange(of: visionService.isProcessing) { isProcessing in
                        // 每次 stream 开始：解锁并立即 pin 到底部
                        if isProcessing {
                            userPinnedScroll = false
                            DispatchQueue.main.async {
                                scrollProxy.scrollTo("bottom", anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: visionService.chatMessages.count) {
                        // 只有用户未手动滚动离开底部时才自动滚动
                        guard visionService.isProcessing, !userPinnedScroll else { return }
                        scrollProxy.scrollTo("bottom", anchor: .bottom)
                    }
                    .onChange(of: visionService.recognizedText) {
                        // 流式输出期间频繁更新：仅在未 pinned 时跟随到底部
                        guard visionService.isProcessing, !userPinnedScroll else { return }
                        scrollProxy.scrollTo("bottom", anchor: .bottom)
                    }
                    // suggestions 区域已固定高度占位，不需要再因为 suggestions 变化而 scrollTo
                }
            }
            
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
        // proposal.width 可能为 nil；用一个合理的默认值，避免宽度=0 导致全部换行/尺寸异常
        let availableWidth = proposal.width ?? 360
        let result = FlowResult(in: availableWidth, subviews: subviews, spacing: spacing)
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
                
                // 记录最大行宽（去掉最后一个 spacing）
                self.size.width = max(self.size.width, max(0, x - spacing))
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

// ScrollView 底部探针的位置（用于判断用户是否滚离底部，从而禁用自动滚动）
private struct BottomSentinelYPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

