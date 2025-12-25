import Foundation
import Combine
import Vision
import AppKit

// MARK: - OCR 结果
struct OCRResult {
    let text: String
    let textCoverage: Float  // 文字覆盖内容区域的比例
    let lineCount: Int       // 识别出的文本行数
    
    var isTextOnly: Bool {
        // 只看覆盖率：>= 80% 认为是纯文字
        let result = textCoverage >= 0.8
        print("📊 OCR: 覆盖率=\(String(format: "%.1f", textCoverage*100))% → \(result ? "✅文字模式" : "🖼️图片模式")")
        return result
    }
}

class VisionService: ObservableObject {
    @Published var recognizedText: String = ""
    @Published var isProcessing: Bool = false
    @Published var suggestedActions: [String] = []
    @Published var errorMessage: String?
    @Published var usedTextMode: Bool = false  // 标记是否使用了纯文字模式
    @Published var lastTokenUsage: TokenUsage?  // Token 使用量
    @Published var lastRequestModel: String = "" // 本次请求实际使用的模型（用于 UI 展示，即使 API 不返回 usage）
    
    private let baseURL = "https://api.openai.com/v1/chat/completions"
    
    // 模型选择
    enum AIModel: String, CaseIterable {
        case powerful = "gpt-5.2-pro"
        case balanced = "gpt-5.2"
        case fast = "gpt-5-mini"
        
        var displayName: String {
            switch self {
            case .powerful: return "\(modelName) (最强大)"
            case .balanced: return "\(modelName) (综合)"
            case .fast: return "\(modelName) (最快)"
            }
        }
        
        var description: String {
            switch self {
            case .powerful: return "深度推理，适合复杂问题"
            case .balanced: return "平衡性能与成本"
            case .fast: return "快速响应，最便宜"
            }
        }
        
        var modelName: String {
            rawValue
        }
        
        var textModelName: String {
            // 纯文字模式始终用 mini 省钱
            return AIModel.balanced.modelName
        }
        
        var supportsVision: Bool {
            // 所有模型都支持图片
            return true
        }
        
        // 价格 (per 1M tokens)
        var inputPrice: Double {
            switch self {
            case .powerful: return 15.0   // gpt-5.2-pro
            case .balanced: return 2.50   // gpt-5.2
            case .fast: return 0.15       // gpt-5-mini
            }
        }
        
        var outputPrice: Double {
            switch self {
            case .powerful: return 60.0   // gpt-5.2-pro
            case .balanced: return 10.0   // gpt-5.2
            case .fast: return 0.60       // gpt-5-mini
            }
        }
    }
    
    var selectedModel: AIModel {
        get {
            let rawValue = UserDefaults.standard.string(forKey: "selected_ai_model") ?? "gpt-5.2"
            return AIModel(rawValue: rawValue) ?? .balanced
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "selected_ai_model")
            objectWillChange.send()
        }
    }
    
    // Token 使用量和费用
    struct TokenUsage {
        let promptTokens: Int
        let completionTokens: Int
        let totalTokens: Int
        let model: String
        
        var cost: Double {
            // 根据模型计算费用
            let inputPrice: Double
            let outputPrice: Double
            
            if model.contains("pro") {
                inputPrice = 15.0   // gpt-5.2-pro
                outputPrice = 60.0
            } else if model.contains("mini") {
                inputPrice = 0.15   // gpt-5-mini
                outputPrice = 0.60
            } else {
                inputPrice = 2.50   // gpt-5.2
                outputPrice = 10.0
            }
            
            let inputCost = Double(promptTokens) * inputPrice / 1_000_000
            let outputCost = Double(completionTokens) * outputPrice / 1_000_000
            return inputCost + outputCost
        }
        
        var costString: String {
            if cost < 0.0001 {
                return String(format: "< $0.0001")
            }
            return String(format: "$%.4f", cost)
        }
    }
    
    private var conversationHistory: [[String: Any]] = []
    private var currentBase64Image: String = ""
    private var currentOCRText: String = ""
    
    private var apiKey: String {
        UserDefaults.standard.string(forKey: "openai_api_key") ?? ""
    }
    
    private var userLanguage: String {
        UserDefaults.standard.string(forKey: "user_language") ?? "中文"
    }
    
    // 动态生成系统提示词
    private var systemPrompt: String {
        let profile = UserProfile.load()
        var profileContext = ""
        
        if !profile.isEmpty {
            // 只带“一段式画像”，避免把兴趣列表塞进 prompt 过长
            let summary = profile.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !summary.isEmpty {
                profileContext = "\n\n【用户画像（概要）】\n\(summary)\n"
            }
        }
        
        return """
        你是一个智能截图分析助手。用户的首选语言是\(userLanguage)，请用\(userLanguage)回答。
        \(profileContext)
        【你的任务】
        1. 先分类（内部判断，不要在回答中输出分类结果）：
           - 代码/API/技术术语（如 MTLDevice、viewDidLoad）
           - 外语自然语言（文档、文章、说明文字）
           - 用户母语文本
           - 图片/图表/UI截图
           - 错误信息
        
        2. 根据类型处理：
           - **代码/技术术语**：不翻译，直接解释其含义、用途、使用场景
           - **外语自然语言**：按原文格式翻译（保留换行、段落、列表），然后空一行用通俗语言讲解
           - **用户母语文本**：不翻译，直接分析要点
           - **图片/图表**：不翻译，只给结论性信息（3-8 条要点）
           - **错误信息**：给出原因和解决方案
        
        3. 格式要求：
           - 段落标题干净利落，不要废话（如"这是一段翻译"）
           - 翻译和讲解要分段，翻译标题用"翻译"，讲解标题用"通俗解释"
           - 用户明确要求翻译时才翻译图片中的文字

        【输出格式 - 必须严格遵守（用于程序解析）】
        你必须只输出一个 JSON 对象，不能输出任何额外文字、不能使用 ``` 代码块、不能输出前后缀解释。
        在输出前，你必须自检：确保输出是合法 JSON（可以被 JSON.parse/JSONDecoder 解析）。如果不合法，先修正再输出。

        JSON 结构如下（字段名必须完全一致）：
        {
          "answer_markdown": "…",
          "suggestions": ["…", "…", "…"],
          "profile": { "summary": "…" }
        }

        规则：
        - answer_markdown：用markdown格式简洁清晰的格式输出回答：
          • 如果文字很长，需要分行分段
          • 如果文字很短，直接输出
          • 让回答的段落有结构感，不要写成一大段纯文字，该加粗加粗，该有小标题有小标题
          • 翻译和通俗解释要分开，每个是一个段落，翻译段落的标题是：翻译，通俗解释的标题是：通俗解释
        - suggestions：必须恰好 3 个用户可能想深入了解的话题/概念：
          • 是截图内容中出现的、用户可能不完全理解或想深入的知识点
          • 用户点击后，AI 会解释该话题
          • 例如代码截图中出现 MetalView，建议可以是："MetalView原理"、"Metal渲染流程"、"SwiftUI与Metal"
          • 每个建议控制在 10 字以内
          • 禁止问句形式、禁止占位符
          • suggestions 中的三个主题不得语义重复。
        - profile.summary：用用户语言描述用户画像：兴趣倾向、知识深度、提问风格/偏好。每次在"已有 summary"的基础上小幅更新，总字数不超过1000字。
        """
    }
    
    func analyzeImage(_ image: NSImage, customPrompt: String? = nil) {
        guard !apiKey.isEmpty else {
            self.recognizedText = "⚠️ 请先在设置中配置 OpenAI API Key"
            self.errorMessage = "API Key not configured"
            return
        }
        
        isProcessing = true
        suggestedActions = []
        errorMessage = nil
        conversationHistory = []
        usedTextMode = false
        lastTokenUsage = nil
        lastRequestModel = ""
        
        // 先进行 OCR 识别
        performOCR(on: image) { [weak self] ocrResult in
            guard let self = self else { return }
            
            let userPrompt = (customPrompt?.isEmpty == false) ? customPrompt! : "帮我理解这个"
            
            if let ocr = ocrResult, ocr.isTextOnly {
                // 纯文字模式 - 只发送文字，省钱！
                print("📝 使用纯文字模式 (\(ocr.text.count) 字符)")
                self.usedTextMode = true
                self.currentOCRText = ocr.text
                self.currentBase64Image = "" // 清空图片
                self.performTextOnlyAnalysis(text: ocr.text, userPrompt: userPrompt)
            } else {
                // 图片模式 - 发送图片（覆盖率不足）
                if let ocr = ocrResult {
                    print("🖼️ 使用图片模式 (识别 \(ocr.text.count) 字符, 覆盖率 \(String(format: "%.1f%%", ocr.textCoverage * 100)))")
                } else {
                    print("🖼️ 使用图片模式 (OCR 失败)")
                }
                guard let optimizedData = self.optimizeImage(image) else {
                    DispatchQueue.main.async {
                        self.recognizedText = "无法优化图片数据"
                        self.isProcessing = false
                    }
                    return
                }
                self.currentBase64Image = optimizedData.base64EncodedString()
                self.currentOCRText = ocrResult?.text ?? ""
                self.performAIAnalysis(userPrompt: userPrompt, isFirstMessage: true, useImage: true)
            }
        }
    }
    
    // MARK: - OCR 识别
    private func performOCR(on image: NSImage, completion: @escaping (OCRResult?) -> Void) {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            completion(nil)
            return
        }
        
        let request = VNRecognizeTextRequest { request, error in
            guard error == nil,
                  let observations = request.results as? [VNRecognizedTextObservation] else {
                DispatchQueue.main.async {
                    completion(nil)
                }
                return
            }
            
            var allText = ""
            
            // 计算内容区域的边界（去除背景）
            var minX: CGFloat = 1.0
            var maxX: CGFloat = 0.0
            var minY: CGFloat = 1.0
            var maxY: CGFloat = 0.0
            
            // 收集每行的高度
            var lineHeights: [CGFloat] = []
            
            for observation in observations {
                if let topCandidate = observation.topCandidates(1).first {
                    allText += topCandidate.string + "\n"
                    
                    let box = observation.boundingBox
                    lineHeights.append(box.height)
                    
                    // 更新内容区域边界
                    minX = min(minX, box.minX)
                    maxX = max(maxX, box.maxX)
                    minY = min(minY, box.minY)
                    maxY = max(maxY, box.maxY)
                }
            }
            
            let lineCount = observations.count
            
            // 计算内容区域面积（去除背景后的区域）
            let contentWidth = maxX - minX
            let contentHeight = maxY - minY
            let contentArea = Float(contentWidth * contentHeight)
            
            // 每行的面积 = 内容区域宽度 × 该行高度（包含行内空白）
            let totalLineHeight = lineHeights.reduce(0, +)
            let totalTextArea = Float(contentWidth * totalLineHeight)
            
            // 文字在内容区域中的覆盖率
            let textCoverageInContent = contentArea > 0.01 ? totalTextArea / contentArea : totalTextArea
            
            let result = OCRResult(
                text: allText.trimmingCharacters(in: .whitespacesAndNewlines),
                textCoverage: textCoverageInContent,
                lineCount: lineCount
            )
            
            print("📊 OCR: 字符=\(result.text.count), 行=\(lineCount), 覆盖率=\(String(format: "%.1f%%", textCoverageInContent * 100))")
            DispatchQueue.main.async {
                completion(result)
            }
        }
        
        // 配置 OCR
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]
        request.usesLanguageCorrection = true
        
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        
        DispatchQueue.global(qos: .userInitiated).async {
            try? handler.perform([request])
        }
    }
    
    // MARK: - 纯文字分析（省钱模式）
    private func performTextOnlyAnalysis(text: String, userPrompt: String) {
        guard let url = URL(string: baseURL) else { return }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.addValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        
        let combinedPrompt = """
        用户截图中的文字内容：
        ---
        \(text)
        ---
        
        用户问题：\(userPrompt)
        """
        
        let userMessage: [String: Any] = [
            "role": "user",
            "content": combinedPrompt
        ]
        
        let messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt],
            userMessage
        ]
        
        // 纯文字模式用 textModelName（由用户/策略决定）
        let textModel = selectedModel.textModelName
        self.lastRequestModel = textModel
        
        let body: [String: Any] = [
            "model": textModel,
            "stream": false,
            "messages": messages,
            "max_completion_tokens": 2000
        ]
        
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            DispatchQueue.main.async {
                self.recognizedText = "请求序列化失败"
                self.isProcessing = false
            }
            return
        }
        
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                self?.isProcessing = false
                
                if let error = error {
                    self?.recognizedText = "请求失败: \(error.localizedDescription)"
                    return
                }
                
                guard let data = data else {
                    self?.recognizedText = "未收到数据"
                    return
                }
                
                self?.handleAPIResponse(data: data, userMessage: userMessage, model: textModel)
            }
        }.resume()
    }
    
    func askFollowUp(_ question: String) {
        guard !apiKey.isEmpty else {
            self.recognizedText = "⚠️ 请先在设置中配置 OpenAI API Key"
            return
        }
        
        // 如果之前用的是纯文字模式，继续用纯文字
        if usedTextMode && !currentOCRText.isEmpty {
            isProcessing = true
            performTextOnlyFollowUp(question: question)
        } else if !currentBase64Image.isEmpty {
            isProcessing = true
            performAIAnalysis(userPrompt: question, isFirstMessage: false, useImage: false)
        }
    }
    
    private func performTextOnlyFollowUp(question: String) {
        guard let url = URL(string: baseURL) else { return }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.addValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        
        let userMessage: [String: Any] = [
            "role": "user",
            "content": question
        ]
        
        var messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt]
        ]
        messages.append(contentsOf: conversationHistory)
        messages.append(userMessage)
        
        let textModel = selectedModel.textModelName
        self.lastRequestModel = textModel
        
        let body: [String: Any] = [
            "model": textModel,
            "stream": false,
            "messages": messages,
            "max_completion_tokens": 2000
        ]
        
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            DispatchQueue.main.async {
                self.recognizedText = "请求序列化失败"
                self.isProcessing = false
            }
            return
        }
        
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                self?.isProcessing = false
                
                if let error = error {
                    self?.recognizedText = "请求失败: \(error.localizedDescription)"
                    return
                }
                
                guard let data = data else {
                    self?.recognizedText = "未收到数据"
                    return
                }
                
                self?.handleAPIResponse(data: data, userMessage: userMessage, model: textModel)
            }
        }.resume()
    }
    
    private func optimizeImage(_ image: NSImage) -> Data? {
        let maxDimension: CGFloat = 2048
        var targetSize = image.size
        
        if image.size.width > maxDimension || image.size.height > maxDimension {
            let aspectRatio = image.size.width / image.size.height
            if aspectRatio > 1 {
                targetSize = NSSize(width: maxDimension, height: maxDimension / aspectRatio)
            } else {
                targetSize = NSSize(width: maxDimension * aspectRatio, height: maxDimension)
            }
        }
        
        let newImage = NSImage(size: targetSize)
        newImage.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: targetSize), from: NSRect(origin: .zero, size: image.size), operation: .copy, fraction: 1.0)
        newImage.unlockFocus()
        
        guard let tiffData = newImage.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let jpegData = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else {
            return nil
        }
        
        return jpegData
    }
    
    private func performAIAnalysis(userPrompt: String, isFirstMessage: Bool, useImage: Bool) {
        guard let url = URL(string: baseURL) else { return }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.addValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        
        var messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt]
        ]
        
        messages.append(contentsOf: conversationHistory)
        
        let userMessage: [String: Any]
        if isFirstMessage && useImage {
            userMessage = [
                "role": "user",
                "content": [
                    ["type": "text", "text": userPrompt],
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(currentBase64Image)"]]
                ]
            ]
        } else {
            userMessage = [
                "role": "user",
                "content": userPrompt
            ]
        }
        messages.append(userMessage)
        
        // 计算本次实际使用的模型
        let actualModel: String
        if useImage && !selectedModel.supportsVision {
            actualModel = "gpt-4o"
            print("⚠️ \(selectedModel.displayName) 不支持图片，回退到 GPT-4o")
        } else {
            actualModel = selectedModel.modelName
        }
        self.lastRequestModel = actualModel
        
        let body: [String: Any] = [
            "model": actualModel,
            "stream": false,
            "messages": messages,
            "max_completion_tokens": 2000
        ]
        
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            DispatchQueue.main.async {
                self.recognizedText = "请求序列化失败"
                self.isProcessing = false
            }
            return
        }
        
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                self?.isProcessing = false
                
                if let error = error {
                    self?.recognizedText = "请求失败: \(error.localizedDescription)"
                    return
                }
                
                guard let data = data else {
                    self?.recognizedText = "未收到数据"
                    return
                }
                
                self?.handleAPIResponse(data: data, userMessage: userMessage, model: actualModel)
            }
        }.resume()
    }
    
    private func handleAPIResponse(data: Data, userMessage: [String: Any], model: String = "gpt-4o") {
        do {
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let errorObj = json["error"] as? [String: Any], let msg = errorObj["message"] as? String {
                    self.recognizedText = "API 错误: \(msg)"
                    return
                }
                
                // 解析 token 使用量
                if let usage = json["usage"] as? [String: Any] {
                    let promptTokens = usage["prompt_tokens"] as? Int ?? 0
                    let completionTokens = usage["completion_tokens"] as? Int ?? 0
                    let totalTokens = usage["total_tokens"] as? Int ?? 0
                    self.lastTokenUsage = TokenUsage(
                        promptTokens: promptTokens,
                        completionTokens: completionTokens,
                        totalTokens: totalTokens,
                        model: model
                    )
                    print("📊 Token: \(totalTokens) (\(promptTokens)+\(completionTokens)), 模型: \(model), 费用: \(self.lastTokenUsage?.costString ?? "?")")
                } else {
                    // API 没有返回 usage 信息，创建占位
                    print("⚠️ API 未返回 usage 信息，模型: \(model)")
                    self.lastTokenUsage = TokenUsage(
                        promptTokens: 0,
                        completionTokens: 0,
                        totalTokens: 0,
                        model: model
                    )
                }
                
                if let choices = json["choices"] as? [[String: Any]],
                   let firstChoice = choices.first,
                   let message = firstChoice["message"] as? [String: Any],
                   let content = message["content"] as? String {
                    
                    // 调试输出：打印 ChatGPT 返回的原始内容
                    print("━━━━━━━━━━ ChatGPT 返回内容 ━━━━━━━━━━")
                    print(content)
                    print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
                    
                    self.parseResponse(content)
                    self.conversationHistory.append(userMessage)
                    self.conversationHistory.append(["role": "assistant", "content": content])
                } else {
                    print("❌ 无法解析 AI 响应，原始 JSON: \(json)")
                    self.recognizedText = "未能解析 AI 响应内容"
                }
            }
        } catch {
            self.recognizedText = "解析响应失败: \(error.localizedDescription)"
        }
    }
    
    private func parseResponse(_ content: String) {
        // 1) 首选：严格 JSON-only（真正固定格式）
        if let parsed = parseJSONOnlyResponse(content) {
            self.recognizedText = parsed.answer
            self.suggestedActions = parsed.suggestions

            // 更新一段式画像（稳定性优先：只要模型给了就存）
            if let summary = parsed.summary, !summary.isEmpty {
                var profile = UserProfile.load()
                profile.updateSummaryIfNeeded(summary)
            }
            return
        }
        
        // 2) 兜底：兼容旧格式（避免模型偶发不按 JSON 输出导致 UI 崩）
        var mainText = content
        var suggestions: [String] = []
        
        let lines = content.components(separatedBy: "\n")
        var mainLines: [String] = []
        var dashSuggestions: [String] = []
        
        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            
            if trimmedLine.hasPrefix("[建议]") || trimmedLine.hasPrefix("【建议】") {
                let suggestText = trimmedLine
                    .replacingOccurrences(of: "[建议]", with: "")
                    .replacingOccurrences(of: "【建议】", with: "")
                    .trimmingCharacters(in: .whitespaces)
                suggestions = suggestText.components(separatedBy: "|")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                continue
            }
            
            let bulletPrefixes = ["- ", "• ", "– ", "— ", "－ "]
            if let prefix = bulletPrefixes.first(where: { trimmedLine.hasPrefix($0) }) {
                let item = String(trimmedLine.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if !item.isEmpty { dashSuggestions.append(item); continue }
            }
            
            let numberedPattern = #"^(\d+)[.、．]\s*(.+)$"#
            if let regex = try? NSRegularExpression(pattern: numberedPattern),
               let match = regex.firstMatch(in: trimmedLine, range: NSRange(trimmedLine.startIndex..., in: trimmedLine)),
               let itemRange = Range(match.range(at: 2), in: trimmedLine) {
                let item = String(trimmedLine[itemRange]).trimmingCharacters(in: .whitespaces)
                if !item.isEmpty { dashSuggestions.append(item); continue }
            }
            
            // 忽略旧的 [画像] 段落（现在以 JSON 为主）
            if trimmedLine.hasPrefix("[画像]") || trimmedLine.hasPrefix("【画像】") { continue }
            
            mainLines.append(line)
        }
        
        mainText = mainLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        mainText = cleanMarkdownArtifacts(mainText)
        
        if suggestions.isEmpty && dashSuggestions.count >= 3 {
            suggestions = Array(dashSuggestions.suffix(3))
        }
        
        // 3) 最终兜底：保证 UI 始终有 3 个建议按钮（稳定性优先）
        if suggestions.count < 3 {
            suggestions = defaultSuggestions()
        }
        
        self.recognizedText = mainText
        self.suggestedActions = suggestions
    }
    
    private func defaultSuggestions() -> [String] {
        // 保证一定返回 3 个
        switch userLanguage {
        case "中文":
            return [
                "用一句话总结这张截图的核心要点？",
                "把关键概念拆开解释并举一个例子？",
                "有哪些常见坑/最佳实践需要注意？"
            ]
        case "English":
            return [
                "Summarize the key point in one sentence?",
                "Break down the key concepts with one example?",
                "What are common pitfalls / best practices?"
            ]
        case "日本語":
            return [
                "このスクショの要点を一文で要約して？",
                "重要な概念を分解して例を1つ挙げて？",
                "よくある落とし穴／ベストプラクティスは？"
            ]
        case "한국어":
            return [
                "이 스크린샷의 핵심을 한 문장으로 요약해줘?",
                "핵심 개념을 나눠서 예시 1개와 함께 설명해줘?",
                "자주 하는 실수/베스트 프랙티스는 뭐야?"
            ]
        default:
            return [
                "Summarize the key point in one sentence?",
                "Explain the key concepts with one example?",
                "What are common pitfalls / best practices?"
            ]
        }
    }
    
    private struct ParsedJSONOnlyResponse {
        let answer: String
        let suggestions: [String]
        let summary: String?
    }
    
    private struct AIJSONResponse: Codable {
        let answer_markdown: String
        let suggestions: [String]
        let profile: Profile
        
        struct Profile: Codable {
            let summary: String?
        }
    }
    
    private func parseJSONOnlyResponse(_ content: String) -> ParsedJSONOnlyResponse? {
        // 兼容性更强：优先直接 decode；失败则尝试提取第一个 JSON 对象再 decode
        guard let decoded = decodeAIJSONResponse(from: content) else { return nil }
        
        // 规范化 suggestions：去空、去占位符、取 3 个
        let cleanedSuggestions = decoded.suggestions
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { s in
                let lower = s.lowercased()
                return !(lower == "问题1" || lower == "问题2" || lower == "问题3" || lower.contains("问题1") || lower.contains("问题2") || lower.contains("问题3"))
            }
        
        guard cleanedSuggestions.count >= 3 else { return nil }
        
        return ParsedJSONOnlyResponse(
            answer: decoded.answer_markdown.trimmingCharacters(in: .whitespacesAndNewlines),
            suggestions: Array(cleanedSuggestions.prefix(3)),
            summary: decoded.profile.summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
    
    private func decodeAIJSONResponse(from content: String) -> AIJSONResponse? {
        // 1) 直接 decode
        if let data = content.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(AIJSONResponse.self, from: data) {
            return decoded
        }
        
        // 2) 移除可能的 ``` 包裹后再试
        let cleaned = cleanMarkdownArtifacts(content)
        if cleaned != content, let data = cleaned.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(AIJSONResponse.self, from: data) {
            return decoded
        }
        
        // 3) 提取第一个 { 到最后一个 } 的 JSON 子串
        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}") ,
              start < end else { return nil }
        
        let jsonSubstring = String(cleaned[start...end])
        guard let jsonData = jsonSubstring.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(AIJSONResponse.self, from: jsonData)
    }
    
    private func cleanMarkdownArtifacts(_ text: String) -> String {
        var cleaned = text
        
        // 移除独立的 ``` 行（代码块标记）
        let lines = cleaned.components(separatedBy: "\n")
        let filteredLines = lines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // 移除只有 ``` 或 ```语言名 的行
            return !(trimmed == "```" || trimmed.hasPrefix("```") && trimmed.count <= 15)
        }
        cleaned = filteredLines.joined(separator: "\n")
        
        // 移除结尾的 ``` 
        while cleaned.hasSuffix("```") {
            cleaned = String(cleaned.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        
        // 移除开头的 ```
        while cleaned.hasPrefix("```") {
            // 找到第一个换行符，移除整行
            if let firstNewline = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: firstNewline)...])
            } else {
                cleaned = String(cleaned.dropFirst(3))
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private func parseProfileUpdate(_ jsonString: String, isFollowUp: Bool = false) {
        // 尝试提取 JSON
        guard let jsonStart = jsonString.firstIndex(of: "{"),
              let jsonEnd = jsonString.lastIndex(of: "}") else { return }
        
        let json = String(jsonString[jsonStart...jsonEnd])
        guard let jsonData = json.data(using: .utf8) else { return }
        
        // 尝试新格式
        if let newFormat = try? JSONDecoder().decode(AIProfileResponse.self, from: jsonData) {
            updateProfileWithConfidence(newFormat, isFollowUp: isFollowUp)
            return
        }
        
        // 兼容旧格式
        if let oldFormat = try? JSONDecoder().decode(ProfileUpdate.self, from: jsonData) {
            let interactionType: InteractionType = oldFormat.isTranslationRequest ? .translation : .firstQuery
            let topics = oldFormat.interests + [oldFormat.currentTopic].filter { !$0.isEmpty }
            
            // 本地记录（不立即更新）
            for topic in topics {
                PendingInteractionsManager.shared.addInteraction(
                    topic: topic,
                    type: interactionType,
                    isExpert: false
                )
            }
            print("📝 本地记录(旧格式): \(topics)")
        }
    }
    
    private func updateProfileWithConfidence(_ response: AIProfileResponse, isFollowUp: Bool) {
        // 判断交互类型
        let interactionType: InteractionType
        if response.isTranslation {
            interactionType = .translation
        } else if isFollowUp {
            interactionType = .followUp
        } else {
            interactionType = .firstQuery
        }
        
        // 判断是否专家级别
        let isExpertLevel = response.userLevel == "expert" || response.userLevel == "intermediate"
        
        // 本地记录交互（不立即更新，等每日合并）
        for topic in response.topics {
            PendingInteractionsManager.shared.addInteraction(
                topic: topic,
                type: interactionType,
                isExpert: isExpertLevel
            )
        }
        
        // 更新当前话题（用于下次判断 follow-up）
        if !response.currentTopic.isEmpty {
            var profile = UserProfile.load()
            profile.currentSessionTopic = response.currentTopic
            profile.save()
        }
        
        print("📝 本地记录: topics=\(response.topics), type=\(interactionType), level=\(response.userLevel)")
    }
    
    // 用户点击建议按钮时调用（本地记录）
    func recordSuggestionClick(topic: String) {
        PendingInteractionsManager.shared.addInteraction(
            topic: topic,
            type: .clickedSuggestion,
            isExpert: false
        )
    }
    
    // 用户主动输入问题时调用（本地记录）
    func recordUserQuestion(question: String) {
        var profile = UserProfile.load()
        let isFollowUp = profile.checkAndSetFollowUp(newTopic: question)
        profile.save()
        
        PendingInteractionsManager.shared.addInteraction(
            topic: question,
            type: isFollowUp ? .followUp : .firstQuery,
            isExpert: false
        )
    }
    
    // MARK: - 每日合并（省钱模式）
    
    /// 检查并执行每日合并
    func checkAndPerformDailyMerge() {
        let manager = PendingInteractionsManager.shared
        
        guard manager.needsMerge else {
            print("📅 无需合并（上次合并未满1天或无待处理数据）")
            return
        }
        
        print("🔄 开始每日合并... 待处理: \(manager.pendingCount) 条")
        performDailyMerge()
    }
    
    /// 启动时强制合并（只要有待处理数据就合并，不检查时间间隔）
    func performMergeOnLaunch() {
        let manager = PendingInteractionsManager.shared
        
        guard manager.pendingCount > 0 else {
            print("📅 启动合并：无待处理数据")
            return
        }
        
        print("🚀 启动时合并... 待处理: \(manager.pendingCount) 条")
        performDailyMerge()
    }
    
    /// 执行每日话题合并
    private func performDailyMerge() {
        let manager = PendingInteractionsManager.shared
        let pendingTopics = manager.getPendingTopics()
        let pendingInteractions = manager.getPendingInteractions()
        let profile = UserProfile.load()
        
        guard !pendingTopics.isEmpty else {
            manager.clearPending()
            return
        }
        
        // 准备 AI 请求
        let existingTopics = (profile.interests + profile.expertise).map { $0.topic }
        
        let mergePrompt = """
        请帮我整理和规范化以下话题列表。

        【已有的标准话题】
        \(existingTopics.isEmpty ? "（无）" : existingTopics.joined(separator: ", "))

        【待整理的新话题】
        \(pendingTopics.joined(separator: ", "))

        【任务】
        1. 将相似的话题合并为一个标准名称
        2. 如果新话题与已有话题相似，使用已有的标准名称
        3. 优先使用简短、通用的英文技术术语
        4. 返回一个 JSON 映射表

        【输出格式】
        直接返回 JSON 对象（不需要代码块）：
        {
            "原始话题1": "标准名称",
            "原始话题2": "标准名称",
            "原始话题3": "另一个标准名称"
        }

        例如：
        - "GPU渲染", "gpu编程", "图形处理" → 都映射到 "GPU"
        - "机器学习", "ML", "deep learning" → 都映射到 "Machine Learning"
        """
        
        callMergeAPI(prompt: mergePrompt, pendingInteractions: pendingInteractions)
    }
    
    private func callMergeAPI(prompt: String, pendingInteractions: [PendingInteraction]) {
        guard let url = URL(string: baseURL) else { return }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.addValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        
        let body: [String: Any] = [
            "model": "gpt-4o-mini",  // 用便宜的模型做合并
            "stream": false,
            "messages": [
                ["role": "user", "content": prompt]
            ],
            "max_completion_tokens": 1000
        ]
        
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            print("❌ 合并请求序列化失败")
            return
        }
        
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                if let error = error {
                    print("❌ 合并请求失败: \(error.localizedDescription)")
                    return
                }
                
                guard let data = data else {
                    print("❌ 合并未收到数据")
                    return
                }
                
                self?.processMergeResponse(data: data, pendingInteractions: pendingInteractions)
            }
        }.resume()
    }
    
    private func processMergeResponse(data: Data, pendingInteractions: [PendingInteraction]) {
        do {
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let firstChoice = choices.first,
                  let message = firstChoice["message"] as? [String: Any],
                  let content = message["content"] as? String else {
                print("❌ 合并响应解析失败")
                return
            }
            
            // 提取 JSON 映射
            guard let jsonStart = content.firstIndex(of: "{"),
                  let jsonEnd = content.lastIndex(of: "}") else {
                print("❌ 未找到 JSON 映射")
                applyInteractionsWithoutMerge(pendingInteractions)
                return
            }
            
            let jsonString = String(content[jsonStart...jsonEnd])
            guard let jsonData = jsonString.data(using: .utf8),
                  let mapping = try? JSONDecoder().decode([String: String].self, from: jsonData) else {
                print("❌ JSON 映射解析失败")
                applyInteractionsWithoutMerge(pendingInteractions)
                return
            }
            
            print("✅ AI 返回话题映射: \(mapping)")
            
            // 应用映射并更新 profile
            applyMergedInteractions(pendingInteractions, mapping: mapping)
            
        } catch {
            print("❌ 合并处理失败: \(error.localizedDescription)")
            applyInteractionsWithoutMerge(pendingInteractions)
        }
    }
    
    private func applyMergedInteractions(_ interactions: [PendingInteraction], mapping: [String: String]) {
        var profile = UserProfile.load()
        let manager = PendingInteractionsManager.shared
        
        // 按标准名称分组
        var groupedByTopic: [String: [PendingInteraction]] = [:]
        for interaction in interactions {
            let normalizedTopic = mapping[interaction.rawTopic] ?? interaction.rawTopic
            groupedByTopic[normalizedTopic, default: []].append(interaction)
        }
        
        // 处理每个话题组
        for (topic, topicInteractions) in groupedByTopic {
            // 计算该话题的总置信度增量
            var totalBoost: Float = 0
            var hasExpert = false
            var bestType: InteractionType = .firstQuery
            
            for (index, interaction) in topicInteractions.enumerated() {
                let type = manager.stringToType(interaction.interactionType)
                
                // 第一个交互完整加分，后续打折（同一话题的不同表述）
                let discount: Float = index == 0 ? 1.0 : 0.5
                totalBoost += type.interestBoost * discount
                
                // 记录最高级别的交互类型
                if type.interestBoost > bestType.interestBoost {
                    bestType = type
                }
                
                if interaction.isExpertLevel {
                    hasExpert = true
                }
            }
            
            // 打印合并详情
            if topicInteractions.count > 1 {
                let originalTopics = topicInteractions.map { $0.rawTopic }
                print("🔗 合并 \(topicInteractions.count) 个话题 → \(topic): \(originalTopics)")
            }
            
            // 应用置信度（使用计算好的总增量）
            profile.recordInteractionWithBoost(
                topic: topic,
                boost: totalBoost,
                isExpertLevel: hasExpert,
                interactionType: bestType
            )
        }
        
        profile.save()
        manager.clearPending()
        
        print("✅ 每日合并完成: \(interactions.count) 条交互 → \(groupedByTopic.count) 个话题")
    }
    
    private func applyInteractionsWithoutMerge(_ interactions: [PendingInteraction]) {
        var profile = UserProfile.load()
        let manager = PendingInteractionsManager.shared
        
        for interaction in interactions {
            let type = manager.stringToType(interaction.interactionType)
            profile.recordInteraction(
                topics: [interaction.rawTopic],
                interactionType: type,
                isExpertLevel: interaction.isExpertLevel
            )
        }
        
        profile.save()
        manager.clearPending()
        
        print("⚠️ 使用原始话题名称更新（AI 合并失败）")
    }
}

// MARK: - AI 返回的新格式
struct AIProfileResponse: Codable {
    var topics: [String] = []
    var isTranslation: Bool = false
    var userLevel: String = "beginner"
    var currentTopic: String = ""
}
