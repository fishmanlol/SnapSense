// Copyright © 2025 Snap, Inc. All rights reserved.

import SwiftUI
import AppKit

// MARK: - API Key Status
enum ApiKeyStatus {
    case unknown
    case empty
    case invalid
    case valid
    
    var color: Color {
        switch self {
        case .unknown: return .gray
        case .empty: return .orange
        case .invalid: return .red
        case .valid: return .green
        }
    }
    
    var text: String {
        switch self {
        case .unknown: return "Not checked"
        case .empty: return "Please enter your API Key"
        case .invalid: return "Invalid format (should start with sk-)"
        case .valid: return "API Key configured ✓"
        }
    }
}

struct SettingsView: View {
    @AppStorage("openai_api_key") private var apiKey: String = ""
    @AppStorage("user_language") private var userLanguage: String = "中文"
    @AppStorage("user_profile_json") private var userProfileJson: String = ""
    @AppStorage("shortcut_key") private var shortcutKey: String = "Z"
    @AppStorage("shortcut_modifiers") private var shortcutModifiers: Int = 0x180000 // Cmd + Shift
    @AppStorage("selected_ai_model") private var selectedModelRaw: String = "gpt-5.2"
    
    @State private var isRecordingShortcut = false
    @State private var showApiKey = false
    @State private var apiKeyStatus: ApiKeyStatus = .unknown
    @FocusState private var isApiKeyFocused: Bool
    @State private var summaryDraft: String = ""
    
    private let languages = ["中文", "English", "日本語", "한국어", "Español", "Français", "Deutsch"]
    
    var userProfile: UserProfile {
        UserProfile.load()
    }
    
    var selectedModel: VisionService.AIModel {
        VisionService.AIModel(rawValue: selectedModelRaw) ?? .balanced
    }
    
    var modelPriceInfo: String {
        let model = selectedModel
        return "$\(model.inputPrice)/1M in, $\(model.outputPrice)/1M out"
    }

    var body: some View {
        TabView {
            // MARK: - General Tab
            generalTab
                .tabItem {
                    Label("General", systemImage: "gear")
                }
            
            // MARK: - Profile Tab
            profileTab
                .tabItem {
                    Label("My Profile", systemImage: "person.circle")
                }
        }
        .frame(width: 480, height: 450)
        .onAppear {
            updateApiKeyStatus()
            summaryDraft = UserProfile.load().summary
        }
    }
    
    // MARK: - General Tab
    private var generalTab: some View {
        Form {
            Section {
                // API Key 输入区域
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        // 输入框
                        Group {
                            if showApiKey {
                                TextField("sk-proj-xxx...", text: $apiKey)
                                    .focused($isApiKeyFocused)
                            } else {
                                SecureField("sk-proj-xxx...", text: $apiKey)
                                    .focused($isApiKeyFocused)
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: apiKey) {
                            updateApiKeyStatus()
                        }
                        .onSubmit {
                            isApiKeyFocused = false
                        }
                        
                        // 显示/隐藏按钮
                        Button(action: { showApiKey.toggle() }) {
                            Image(systemName: showApiKey ? "eye.slash" : "eye")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(showApiKey ? "Hide API Key" : "Show API Key")
                        
                        // 粘贴按钮
                        Button(action: pasteFromClipboard) {
                            Image(systemName: "doc.on.clipboard")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Paste from clipboard")
                    }
                    
                    // 状态指示
                    HStack(spacing: 6) {
                        Circle()
                            .fill(apiKeyStatus.color)
                            .frame(width: 8, height: 8)
                        Text(apiKeyStatus.text)
                            .font(.caption)
                            .foregroundColor(.secondary)
                        
                        Spacer()
                        
                        Link("Get API Key →", destination: URL(string: "https://platform.openai.com/api-keys")!)
                            .font(.caption)
                    }
                }
            } header: {
                Text("API Configuration")
            }
            
            Section {
                Picker("Response Language", selection: $userLanguage) {
                    ForEach(languages, id: \.self) { lang in
                        Text(lang).tag(lang)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Language")
            }
            
            Section {
                Picker("AI Model", selection: $selectedModelRaw) {
                    ForEach(VisionService.AIModel.allCases, id: \.rawValue) { model in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.displayName)
                            Text(model.description)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .tag(model.rawValue)
                    }
                }
                .pickerStyle(.radioGroup)
                
                // 价格对比
                HStack {
                    Text("价格参考")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(modelPriceInfo)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            } header: {
                Text("Model Selection")
            } footer: {
                Text("💡 纯文字截图始终使用 gpt-5-mini 以节省费用")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Section {
                HStack {
                    Text("Capture & Analyze")
                    Spacer()
                    ShortcutRecorderView(
                        key: $shortcutKey,
                        modifiers: $shortcutModifiers,
                        isRecording: $isRecordingShortcut
                    )
                }
                
                if isRecordingShortcut {
                    Text("Press your desired shortcut...")
                        .font(.caption)
                        .foregroundColor(.accentColor)
                } else {
                    Text("Click to change shortcut")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            } header: {
                Text("Shortcuts")
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
    }
    
    // MARK: - Helper Methods
    private func updateApiKeyStatus() {
        if apiKey.isEmpty {
            apiKeyStatus = .empty
        } else if apiKey.hasPrefix("sk-") {
            apiKeyStatus = .valid
        } else {
            apiKeyStatus = .invalid
        }
    }
    
    private func pasteFromClipboard() {
        if let string = NSPasteboard.general.string(forType: .string) {
            apiKey = string.trimmingCharacters(in: .whitespacesAndNewlines)
            updateApiKeyStatus()
        }
    }
    
    // MARK: - Profile Tab
    private var profileTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                Image(systemName: "brain.head.profile")
                    .font(.largeTitle)
                    .foregroundColor(.accentColor)
                
                VStack(alignment: .leading) {
                    Text("Your AI Profile")
                        .font(.headline)
                    Text("SnapSense learns from your interactions")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.bottom, 8)
            
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 编辑区：用户补充 summary（<= 300 字）
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Edit Summary", systemImage: "pencil")
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundColor(.secondary)
                        
                        TextEditor(text: $summaryDraft)
                            .font(.system(.body, design: .rounded))
                            .frame(minHeight: 120)
                            .padding(8)
                            .background(Color.secondary.opacity(0.06))
                            .cornerRadius(10)
                            .onChange(of: summaryDraft) {
                                if summaryDraft.count > 300 {
                                    summaryDraft = String(summaryDraft.prefix(300))
                                }
                            }
                        
                        HStack {
                            Text("\(summaryDraft.count)/300")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            
                            Spacer()
                            
                            Button("Merge into Summary") {
                                var profile = UserProfile.load()
                                profile.mergeUserSummaryInput(summaryDraft)
                                // 刷新 draft 为最新 summary
                                summaryDraft = profile.summary
                                userProfileJson = UserDefaults.standard.string(forKey: "user_profile_json") ?? userProfileJson
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding()
                    .background(Color.secondary.opacity(0.04))
                    .cornerRadius(12)
                    
                    // 展示区：当前 summary
                    if !userProfile.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ProfileSummarySection(summary: userProfile.summary)
                    } else {
                        Text("No profile summary yet. You can type one above, or let SnapSense build it gradually from your queries.")
                            .font(.callout)
                            .foregroundColor(.secondary)
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.secondary.opacity(0.06))
                            .cornerRadius(12)
                    }
                    
                    // 统计信息
                    HStack {
                        StatItem(value: "\(userProfile.totalInteractions)", label: "Interactions")
                        Divider().frame(height: 30)
                        StatItem(value: "\(min(userProfile.summary.count, 300))/300", label: "Summary")
                    }
                    .padding()
                    .background(Color.secondary.opacity(0.08))
                    .cornerRadius(10)
                }
            }
            
            Spacer()
            
            // Reset button
            if !userProfile.isEmpty {
                Button(role: .destructive) {
                    UserProfile.reset()
                    userProfileJson = ""
                } label: {
                    Label("Reset Profile", systemImage: "trash")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
    }
    
    private var emptyProfileView: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 40))
                .foregroundColor(.secondary)
            
            Text("No profile yet")
                .font(.headline)
                .foregroundColor(.secondary)
            
            Text("Start using SnapSense and it will learn your preferences automatically!")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Profile Summary View
struct ProfileSummarySection: View {
    let summary: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Profile Summary", systemImage: "quote.bubble")
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
            
            Text(summary)
                .font(.system(.body, design: .rounded))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineSpacing(4)
        }
        .padding()
        .background(Color.secondary.opacity(0.04))
        .cornerRadius(12)
    }
}

// MARK: - Stat Item View
struct StatItem: View {
    let value: String
    let label: String
    
    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title2)
                .fontWeight(.bold)
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Profile Section With Score View
// 兴趣展示（用星星）
struct InterestsSectionWithStars: View {
    let scores: [TopicScore]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Your Interests", systemImage: "star.fill")
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
            
            VStack(alignment: .leading, spacing: 8) {
                ForEach(scores.prefix(10)) { score in
                    HStack {
                        Text(score.topic)
                            .font(.system(.body, design: .rounded))
                            .lineLimit(1)
                        
                        Spacer()
                        
                        // 星星评分
                        Text(score.starRating)
                            .font(.caption)
                        
                        // 分数
                        Text("\(score.score)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .frame(width: 25, alignment: .trailing)
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                    .background(Color.secondary.opacity(0.06))
                    .cornerRadius(6)
                }
            }
        }
        .padding()
        .background(Color.secondary.opacity(0.04))
        .cornerRadius(12)
    }
}

struct ProfileSectionWithScore: View {
    let title: String
    let icon: String
    let scores: [TopicScore]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
            
            VStack(alignment: .leading, spacing: 6) {
                ForEach(scores.prefix(8)) { score in
                    HStack {
                        Text(score.topic)
                            .font(.caption)
                            .lineLimit(1)
                        
                        Spacer()
                        
                        // 置信度条
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.secondary.opacity(0.2))
                                    .frame(height: 6)
                                
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(confidenceColor(score.decayedConfidence))
                                    .frame(width: geo.size.width * CGFloat(score.decayedConfidence), height: 6)
                    }
                }
                        .frame(width: 60, height: 6)
                        
                        Text("\(score.confidencePercent)%")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .frame(width: 32, alignment: .trailing)
                    }
                }
            }
        }
        .padding()
        .background(Color.secondary.opacity(0.08))
        .cornerRadius(10)
    }
    
    private func confidenceColor(_ confidence: Float) -> Color {
        if confidence >= 0.6 { return .green }
        if confidence >= 0.3 { return .orange }
        return .gray
    }
}

// MARK: - Profile Section View
struct ProfileSection: View {
    let title: String
    let icon: String
    let items: [String]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
            
            FlowLayoutTags(tags: items)
            }
        .padding()
        .background(Color.secondary.opacity(0.08))
        .cornerRadius(10)
    }
}

// MARK: - Flow Layout for Tags
struct FlowLayoutTags: View {
    let tags: [String]
    
    var body: some View {
        // Simple horizontal scroll for now
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tags, id: \.self) { tag in
                    Text(tag)
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.15))
                        .foregroundColor(.accentColor)
                        .cornerRadius(12)
                }
            }
        }
    }
}

// MARK: - Topic Score (带置信度的话题)
struct TopicScore: Codable, Identifiable {
    var id: String { topic }
    var topic: String
    var confidence: Float       // 0.0 - 1.0 置信度
    var queryCount: Int         // 被问到的次数
    var followUpCount: Int      // follow-up 问题次数
    var lastSeenTimestamp: Double  // 最后一次相关的时间戳
    
    var lastSeen: Date {
        Date(timeIntervalSince1970: lastSeenTimestamp)
    }
    
    // 显示用的分数（0-100）
    var score: Int {
        Int(decayedConfidence * 100)
    }
    
    // 显示用的置信度百分比
    var confidencePercent: Int {
        Int(confidence * 100)
    }
    
    // 计算衰减后的置信度（7天不问降低 20%）
    var decayedConfidence: Float {
        let daysSinceLastSeen = Date().timeIntervalSince(lastSeen) / 86400
        let decayFactor = max(0.5, 1.0 - (daysSinceLastSeen / 35.0)) // 35天后衰减到50%
        return confidence * Float(decayFactor)
    }
    
    // 星星显示（满分5星，1星=20分，半星=10分）
    var starRating: String {
        let s = score
        let fullStars = s / 20           // 满星数量
        let hasHalfStar = (s % 20) >= 10 // 是否有半星
        
        var stars = String(repeating: "⭐️", count: min(fullStars, 5))
        if fullStars < 5 && hasHalfStar {
            stars += "✨" // 用闪光表示半星
        }
        return stars.isEmpty ? "☆" : stars
    }
}

// MARK: - Pending Interaction (待处理的交互记录)
struct PendingInteraction: Codable {
    var rawTopic: String           // 原始话题（未规范化）
    var interactionType: String    // 交互类型
    var timestamp: Double
    var isExpertLevel: Bool
}

// MARK: - Pending Interactions Manager (本地交互记录管理)
class PendingInteractionsManager {
    static let shared = PendingInteractionsManager()
    
    private let pendingKey = "pending_interactions"
    private let lastMergeKey = "last_merge_timestamp"
    
    // 添加待处理交互（本地记录，不调用 AI）
    func addInteraction(topic: String, type: InteractionType, isExpert: Bool = false) {
        var pending = loadPending()
        pending.append(PendingInteraction(
            rawTopic: topic,
            interactionType: typeToString(type),
            timestamp: Date().timeIntervalSince1970,
            isExpertLevel: isExpert
        ))
        savePending(pending)
        print("📝 本地记录交互: \(topic) (\(typeToString(type)))")
    }
    
    // 获取待处理数量
    var pendingCount: Int {
        loadPending().count
    }
    
    // 检查是否需要合并（每天一次）
    var needsMerge: Bool {
        let lastMerge = UserDefaults.standard.double(forKey: lastMergeKey)
        let daysSinceLastMerge = (Date().timeIntervalSince1970 - lastMerge) / 86400
        return daysSinceLastMerge >= 1.0 && pendingCount > 0
    }
    
    // 获取所有待处理的原始话题（用于发送给 AI 合并）
    func getPendingTopics() -> [String] {
        let pending = loadPending()
        return Array(Set(pending.map { $0.rawTopic })) // 去重
    }
    
    // 获取待处理交互详情
    func getPendingInteractions() -> [PendingInteraction] {
        loadPending()
    }
    
    // 清空待处理并更新最后合并时间
    func clearPending() {
        UserDefaults.standard.removeObject(forKey: pendingKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastMergeKey)
        print("✅ 待处理交互已清空")
    }
    
    // 强制立即合并（用于测试或手动触发）
    func forceMergeNow() {
        UserDefaults.standard.set(0, forKey: lastMergeKey)
    }
    
    private func loadPending() -> [PendingInteraction] {
        guard let data = UserDefaults.standard.data(forKey: pendingKey),
              let pending = try? JSONDecoder().decode([PendingInteraction].self, from: data) else {
            return []
        }
        return pending
    }
    
    private func savePending(_ pending: [PendingInteraction]) {
        if let data = try? JSONEncoder().encode(pending) {
            UserDefaults.standard.set(data, forKey: pendingKey)
        }
    }
    
    private func typeToString(_ type: InteractionType) -> String {
        switch type {
        case .translation: return "translation"
        case .firstQuery: return "firstQuery"
        case .followUp: return "followUp"
        case .clickedSuggestion: return "clickedSuggestion"
        case .deepDive: return "deepDive"
        }
    }
    
    func stringToType(_ str: String) -> InteractionType {
        switch str {
        case "translation": return .translation
        case "followUp": return .followUp
        case "clickedSuggestion": return .clickedSuggestion
        case "deepDive": return .deepDive
        default: return .firstQuery
                    }
                }
            }

// MARK: - 交互类型（不同权重）
enum InteractionType {
    case translation        // 翻译请求 - 低权重
    case firstQuery         // 首次提问 - 基础权重
    case followUp           // 追问 - 高权重
    case clickedSuggestion  // 点击建议 - 中等权重
    case deepDive           // 深入探讨 - 最高权重
    
    var interestBoost: Float {
        switch self {
        case .translation: return 0.02       // 可能只是看不懂语言
        case .firstQuery: return 0.08        // 基础兴趣
        case .followUp: return 0.15          // 真正感兴趣
        case .clickedSuggestion: return 0.12 // 主动点击
        case .deepDive: return 0.20          // 深入讨论
        }
    }
    
    var expertiseBoost: Float {
        switch self {
        case .translation: return 0.0        // 翻译不增加专业度
        case .firstQuery: return 0.03        // 可能是新手
        case .followUp: return 0.05          // 有一定了解
        case .clickedSuggestion: return 0.04
        case .deepDive: return 0.08          // 可能是专家
        }
    }
}

// MARK: - User Profile Model
struct UserProfile: Codable {
    var interests: [TopicScore] = []      // 带置信度的兴趣
    var summary: String = ""              // 一段式用户画像描述（由 AI 逐步完善）
    var preferredStyle: [String] = []     // 偏好的回答风格
    var totalInteractions: Int = 0        // 总交互次数
    var currentSessionTopic: String = ""  // 当前会话主题（用于判断 follow-up）
    
    // 兼容旧数据
    var expertise: [TopicScore] {
        get { [] }
        set { /* 忽略 */ }
    }
    
    var isEmpty: Bool {
        summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    
    // 获取高置信度的兴趣（用于显示和 prompt）
    var topInterests: [String] {
        interests
            .filter { $0.decayedConfidence >= 0.15 }
            .sorted { $0.decayedConfidence > $1.decayedConfidence }
            .prefix(5)
            .map { "\($0.topic) \($0.starRating)" }
    }

    mutating func updateSummaryIfNeeded(_ newSummary: String) {
        let trimmed = newSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // 防止过长（避免 prompt 膨胀）：<= 300 字
        summary = String(trimmed.prefix(300))
        save()
    }

    mutating func mergeUserSummaryInput(_ userText: String) {
        let input = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }

        let current = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let merged: String
        if current.isEmpty {
            merged = input
        } else if current.contains(input) {
            merged = current
        } else {
            // 用户输入优先放前面，保证“用户补充”不会被截断丢失
            merged = "\(input)；\(current)"
        }

        summary = String(merged.prefix(300))
        save()
    }
    
    // 用于 UI 显示的兴趣列表
    var displayInterests: [String] {
        interests
            .filter { $0.decayedConfidence >= 0.1 }
            .sorted { $0.decayedConfidence > $1.decayedConfidence }
            .prefix(10)
            .map { $0.topic }
    }
    
    var displayExpertise: [String] {
        expertise
            .filter { $0.decayedConfidence >= 0.15 }
            .sorted { $0.decayedConfidence > $1.decayedConfidence }
            .prefix(5)
            .map { $0.topic }
    }
    
    static func load() -> UserProfile {
        guard let json = UserDefaults.standard.string(forKey: "user_profile_json"),
              let data = json.data(using: .utf8),
              let profile = try? JSONDecoder().decode(UserProfile.self, from: data) else {
            return UserProfile()
        }
        return profile
    }
    
    func save() {
        if let data = try? JSONEncoder().encode(self),
           let json = String(data: data, encoding: .utf8) {
            UserDefaults.standard.set(json, forKey: "user_profile_json")
        }
    }
    
    static func reset() {
        UserDefaults.standard.removeObject(forKey: "user_profile_json")
    }
    
    // MARK: - 智能更新方法（只更新兴趣）
    mutating func recordInteraction(
        topics: [String],
        interactionType: InteractionType,
        isExpertLevel: Bool = false
    ) {
        let now = Date().timeIntervalSince1970
        
        for topic in topics {
            let normalizedTopic = topic.trimmingCharacters(in: .whitespaces)
            guard !normalizedTopic.isEmpty else { continue }
            
            // 更新兴趣分数
            var boost = interactionType.interestBoost
            if isExpertLevel { boost *= 1.2 }  // 专业问题加成
            
            interests = Self.updateScoreInArray(
                interests,
                topic: normalizedTopic,
                boost: boost,
                timestamp: now,
                isFollowUp: interactionType == .followUp || interactionType == .clickedSuggestion
            )
        }
        
        totalInteractions += 1
        save()
        
        print("⭐️ 兴趣更新: \(topics) | 类型: \(interactionType) | 总交互: \(totalInteractions)")
    }
    
    /// 使用自定义 boost 值更新（用于每日合并）
    mutating func recordInteractionWithBoost(
        topic: String,
        boost: Float,
        isExpertLevel: Bool,
        interactionType: InteractionType
    ) {
        let now = Date().timeIntervalSince1970
        let normalizedTopic = topic.trimmingCharacters(in: .whitespaces)
        guard !normalizedTopic.isEmpty else { return }
        
        // 更新兴趣
        var actualBoost = boost
        if isExpertLevel { actualBoost *= 1.2 }
        
        interests = Self.updateScoreInArray(
            interests,
            topic: normalizedTopic,
            boost: actualBoost,
            timestamp: now,
            isFollowUp: interactionType == .followUp || interactionType == .clickedSuggestion
        )
        
        totalInteractions += 1
    }
    
    /// 静态方法更新分数数组（避免 self 重叠访问）
    private static func updateScoreInArray(
        _ scores: [TopicScore],
        topic: String,
        boost: Float,
        timestamp: Double,
        isFollowUp: Bool
    ) -> [TopicScore] {
        var scores = scores
        let normalizedTopic = topic.trimmingCharacters(in: .whitespaces)
        guard !normalizedTopic.isEmpty else { return scores }
        
        // 查找完全匹配的话题（大小写不敏感）
        if let index = scores.firstIndex(where: { $0.topic.lowercased() == normalizedTopic.lowercased() }) {
            var score = scores[index]
            let oldConfidence = score.confidence
            
            // 连续 follow-up 有加成
            let followUpBonus: Float = isFollowUp ? 0.05 : 0
            
            // 短时间内多次询问有加成（1小时内）
            let timeSinceLast = timestamp - score.lastSeenTimestamp
            let frequencyBonus: Float = timeSinceLast < 3600 ? 0.03 : 0
            
            score.confidence = min(1.0, score.confidence + boost + followUpBonus + frequencyBonus)
            score.queryCount += 1
            if isFollowUp { score.followUpCount += 1 }
            score.lastSeenTimestamp = timestamp
            
            scores[index] = score
            
            print("📈 话题置信度更新: \(score.topic) \(Int(oldConfidence*100))% → \(score.confidencePercent)% (+\(Int(boost*100))%)")
        } else {
            // 新话题
            let newScore = TopicScore(
                topic: normalizedTopic,
                confidence: boost,
                queryCount: 1,
                followUpCount: isFollowUp ? 1 : 0,
                lastSeenTimestamp: timestamp
            )
            scores.append(newScore)
            
            print("🆕 新话题添加: \(normalizedTopic) \(Int(boost*100))%")
            
            // 限制最多保留 30 个话题
            if scores.count > 30 {
                scores.sort { $0.decayedConfidence > $1.decayedConfidence }
                scores = Array(scores.prefix(25))
            }
        }
        
        return scores
    }
    
    // 判断当前提问是否是 follow-up
    mutating func checkAndSetFollowUp(newTopic: String) -> Bool {
        let isFollowUp = !currentSessionTopic.isEmpty && 
            (currentSessionTopic.lowercased().contains(newTopic.lowercased()) ||
             newTopic.lowercased().contains(currentSessionTopic.lowercased()))
        currentSessionTopic = newTopic
        return isFollowUp
    }
    
    // 开始新会话（重置当前话题）
    mutating func startNewSession() {
        currentSessionTopic = ""
        save()
    }
}

// AI 返回的用户画像更新
struct ProfileUpdate: Codable {
    var interests: [String] = []
    var expertise: [String] = []
    var preferredStyle: [String] = []
    var currentTopic: String = ""
    var isTranslationRequest: Bool = false  // AI 判断是否只是翻译请求
    var userLevelGuess: String = ""         // AI 猜测用户水平: "beginner", "intermediate", "expert"
}

// MARK: - Shortcut Recorder View
struct ShortcutRecorderView: View {
    @Binding var key: String
    @Binding var modifiers: Int
    @Binding var isRecording: Bool
    
    var body: some View {
        Button(action: {
            isRecording.toggle()
        }) {
            HStack(spacing: 4) {
                if isRecording {
                    Text("Recording...")
                        .foregroundColor(.accentColor)
                } else {
                    Text(shortcutDisplayString)
                        .font(.system(.body, design: .monospaced))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isRecording ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.15))
            .cornerRadius(6)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isRecording ? Color.accentColor : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .background(
            ShortcutKeyListener(
                isListening: $isRecording,
                onKeyPress: { newKey, newModifiers in
                    key = newKey
                    modifiers = newModifiers
                    isRecording = false
                    // 通知 AppDelegate 重新注册快捷键
                    NotificationCenter.default.post(name: .shortcutChanged, object: nil)
                }
            )
        )
    }
    
    private var shortcutDisplayString: String {
        var parts: [String] = []
        let mods = NSEvent.ModifierFlags(rawValue: UInt(modifiers))
        
        if mods.contains(.control) { parts.append("⌃") }
        if mods.contains(.option) { parts.append("⌥") }
        if mods.contains(.shift) { parts.append("⇧") }
        if mods.contains(.command) { parts.append("⌘") }
        
        parts.append(key)
        return parts.joined(separator: " ")
    }
}

// MARK: - Shortcut Key Listener
struct ShortcutKeyListener: NSViewRepresentable {
    @Binding var isListening: Bool
    var onKeyPress: (String, Int) -> Void
    
    func makeNSView(context: Context) -> NSView {
        let view = ShortcutListenerView()
        view.onKeyPress = onKeyPress
        return view
    }
    
    func updateNSView(_ nsView: NSView, context: Context) {
        if let view = nsView as? ShortcutListenerView {
            view.isListening = isListening
            if isListening {
                view.window?.makeFirstResponder(view)
            }
        }
    }
}

class ShortcutListenerView: NSView {
    var isListening = false
    var onKeyPress: ((String, Int) -> Void)?
    
    override var acceptsFirstResponder: Bool { true }
    
    override func keyDown(with event: NSEvent) {
        guard isListening else {
            super.keyDown(with: event)
            return
        }
        
        // 忽略单独的修饰键
        let validKeyCodes: Set<UInt16> = Set(0...50) // 主要字母数字键
        guard validKeyCodes.contains(event.keyCode) else { return }
        
        // 必须有至少一个修饰键
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard mods.contains(.command) || mods.contains(.control) || mods.contains(.option) else {
            return
        }
        
        let keyString = event.charactersIgnoringModifiers?.uppercased() ?? ""
        let modifiersInt = Int(mods.rawValue)
        
        onKeyPress?(keyString, modifiersInt)
            }
        }

// MARK: - Notification Extension
extension Notification.Name {
    static let shortcutChanged = Notification.Name("shortcutChanged")
}

#Preview {
    SettingsView()
}
