import Foundation

public enum CurrencyCode: String, Codable, CaseIterable, Identifiable, Sendable {
    case usd = "USD"
    case cny = "CNY"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .usd: return "$"
        case .cny: return "¥"
        }
    }
}

public enum ModelProviderGroup: String, Codable, CaseIterable, Identifiable, Sendable {
    case anthropic = "Anthropic"
    case openai = "OpenAI"
    case google = "Google"
    case deepseek = "DeepSeek"
    case other = "其他"

    public var id: String { rawValue }

    public static func infer(from pattern: String, providerHint: String? = nil) -> ModelProviderGroup {
        let hint = (providerHint ?? "").lowercased()
        if hint.contains("anthropic") || hint.contains("claude") { return .anthropic }
        if hint.contains("openai") || hint.contains("codex") { return .openai }
        if hint.contains("google") || hint.contains("gemini") || hint.contains("vertex") { return .google }
        if hint.contains("deepseek") { return .deepseek }

        let lower = pattern.lowercased()
        if lower.contains("claude") || lower.contains("opus") || lower.contains("sonnet") || lower.contains("haiku") {
            return .anthropic
        }
        if lower.contains("gpt") || lower.contains("codex") || lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4") || lower.contains("-o3") || lower.contains("-o4") {
            return .openai
        }
        if lower.contains("gemini") || lower.contains("gemma") || lower.contains("google") || lower.contains("imagen") || lower.contains("veo") || lower.contains("palm") {
            return .google
        }
        if lower.contains("deepseek") {
            return .deepseek
        }
        return .other
    }
}

public enum PricingRateSource: String, Codable, Hashable, Sendable {
    case builtIn
    case modelsDev
    case custom

    public var badgeLabel: String {
        switch self {
        case .builtIn: return "内置"
        case .modelsDev: return "models.dev"
        case .custom: return "自定义"
        }
    }
}

/// Model pricing in USD per 1,000,000 tokens (4-tier official pricing) + optional context/output limits.
public struct ModelRate: Codable, Hashable, Sendable, Identifiable {
    public var id: String { pattern.lowercased() }
    public var pattern: String
    public var displayName: String
    public var provider: ModelProviderGroup
    public var inputPerMillion: Double
    public var cacheReadPerMillion: Double
    public var cacheWritePerMillion: Double
    public var outputPerMillion: Double
    public var source: PricingRateSource
    /// Maximum context window size in tokens (populated from built-in catalog or `models.dev` `limit.context`).
    public var contextWindowTokens: Int?
    /// Maximum output tokens per response (populated from built-in catalog or `models.dev` `limit.output`).
    public var maxOutputTokens: Int?

    public init(
        pattern: String,
        displayName: String,
        provider: ModelProviderGroup? = nil,
        inputPerMillion: Double,
        cacheReadPerMillion: Double,
        cacheWritePerMillion: Double,
        outputPerMillion: Double,
        source: PricingRateSource = .builtIn,
        contextWindowTokens: Int? = nil,
        maxOutputTokens: Int? = nil
    ) {
        self.pattern = pattern
        self.displayName = displayName
        self.provider = provider ?? ModelProviderGroup.infer(from: pattern)
        self.inputPerMillion = max(0, inputPerMillion)
        self.cacheReadPerMillion = max(0, cacheReadPerMillion)
        self.cacheWritePerMillion = max(0, cacheWritePerMillion)
        self.outputPerMillion = max(0, outputPerMillion)
        self.source = source
        self.contextWindowTokens = contextWindowTokens.flatMap { $0 > 0 ? $0 : nil }
        self.maxOutputTokens = maxOutputTokens.flatMap { $0 > 0 ? $0 : nil }
    }

    private enum CodingKeys: String, CodingKey {
        case pattern, displayName, provider
        case inputPerMillion, cacheReadPerMillion, cacheWritePerMillion, outputPerMillion
        case source, contextWindowTokens, maxOutputTokens
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let pat = try c.decode(String.self, forKey: .pattern)
        self.pattern = pat
        self.displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? pat
        self.provider = try c.decodeIfPresent(ModelProviderGroup.self, forKey: .provider)
            ?? ModelProviderGroup.infer(from: pat)
        self.inputPerMillion = max(0, try c.decodeIfPresent(Double.self, forKey: .inputPerMillion) ?? 0)
        self.cacheReadPerMillion = max(0, try c.decodeIfPresent(Double.self, forKey: .cacheReadPerMillion) ?? 0)
        self.cacheWritePerMillion = max(0, try c.decodeIfPresent(Double.self, forKey: .cacheWritePerMillion) ?? 0)
        self.outputPerMillion = max(0, try c.decodeIfPresent(Double.self, forKey: .outputPerMillion) ?? 0)
        self.source = try c.decodeIfPresent(PricingRateSource.self, forKey: .source) ?? .custom
        let rawCtx = try c.decodeIfPresent(Int.self, forKey: .contextWindowTokens)
        self.contextWindowTokens = rawCtx.flatMap { $0 > 0 ? $0 : nil }
        let rawOut = try c.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
        self.maxOutputTokens = rawOut.flatMap { $0 > 0 ? $0 : nil }
    }

    public func costUSD(for usage: TokenUsage) -> Double {
        let million = 1_000_000.0
        let inputCost = (Double(usage.inputTokens) / million) * inputPerMillion
        let cacheReadCost = (Double(usage.cacheReadTokens) / million) * cacheReadPerMillion
        let cacheWriteCost = (Double(usage.cacheWriteTokens) / million) * cacheWritePerMillion
        let outputCost = (Double(usage.outputTokens) / million) * outputPerMillion
        return inputCost + cacheReadCost + cacheWriteCost + outputCost
    }

    /// Estimated savings gained from prompt cache hits relative to paying full fresh input rates.
    public func cacheSavingsUSD(for usage: TokenUsage) -> Double {
        guard usage.cacheReadTokens > 0, inputPerMillion > cacheReadPerMillion else { return 0 }
        let million = 1_000_000.0
        return (Double(usage.cacheReadTokens) / million) * (inputPerMillion - cacheReadPerMillion)
    }
}

/// Configurable pricing table with built-in rates, optional `models.dev` synced catalog, and user overrides.
public struct PricingCatalog: Codable, Hashable, Sendable {
    private struct SortedPatternRule: Hashable, Sendable {
        let lowerPattern: String
        let rate: ModelRate
    }

    public var customRates: [String: ModelRate] {
        didSet { sortedCustomRules = Self.buildSortedRules(from: customRates, minLength: 1) }
    }
    public var currency: CurrencyCode
    public var usdToCnyRate: Double
    /// Online synced rates from `models.dev/api.json` (stored in dedicated cache file, not bloated into UserDefaults).
    public var syncedRates: [String: ModelRate] {
        didSet { sortedSyncedRules = Self.buildSortedRules(from: syncedRates, minLength: 4) }
    }
    public var lastModelsDevSyncAt: Date?

    /// Pre-sorted longest-first lookup tables updated only on mutation, avoiding per-lookup `.sorted()` allocations.
    private var sortedCustomRules: [SortedPatternRule]
    private var sortedSyncedRules: [SortedPatternRule]

    public static let defaultCatalog = PricingCatalog(
        customRates: [:],
        currency: .usd,
        usdToCnyRate: 6.70
    )

    public init(
        customRates: [String: ModelRate] = [:],
        currency: CurrencyCode = .usd,
        usdToCnyRate: Double = 6.70,
        syncedRates: [String: ModelRate] = [:],
        lastModelsDevSyncAt: Date? = nil
    ) {
        self.customRates = customRates
        self.currency = currency
        self.usdToCnyRate = usdToCnyRate
        self.syncedRates = syncedRates
        self.lastModelsDevSyncAt = lastModelsDevSyncAt
        self.sortedCustomRules = Self.buildSortedRules(from: customRates, minLength: 1)
        self.sortedSyncedRules = Self.buildSortedRules(from: syncedRates, minLength: 4)
    }

    private enum CodingKeys: String, CodingKey {
        case customRates, currency, usdToCnyRate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let custom = try c.decodeIfPresent([String: ModelRate].self, forKey: .customRates) ?? [:]
        self.customRates = custom
        self.currency = try c.decodeIfPresent(CurrencyCode.self, forKey: .currency) ?? .usd
        self.usdToCnyRate = try c.decodeIfPresent(Double.self, forKey: .usdToCnyRate) ?? 6.70
        self.syncedRates = [:]
        self.lastModelsDevSyncAt = nil
        self.sortedCustomRules = Self.buildSortedRules(from: custom, minLength: 1)
        self.sortedSyncedRules = []
    }

    public static func == (lhs: PricingCatalog, rhs: PricingCatalog) -> Bool {
        lhs.customRates == rhs.customRates
            && lhs.currency == rhs.currency
            && lhs.usdToCnyRate == rhs.usdToCnyRate
            && lhs.syncedRates == rhs.syncedRates
            && lhs.lastModelsDevSyncAt == rhs.lastModelsDevSyncAt
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(customRates)
        hasher.combine(currency)
        hasher.combine(usdToCnyRate)
        hasher.combine(syncedRates)
        hasher.combine(lastModelsDevSyncAt)
    }

    private static func buildSortedRules(from dict: [String: ModelRate], minLength: Int) -> [SortedPatternRule] {
        dict.compactMap { key, rate -> SortedPatternRule? in
            let lower = key.lowercased()
            guard lower.count >= minLength else { return nil }
            return SortedPatternRule(lowerPattern: lower, rate: rate)
        }
        .sorted { lhs, rhs in
            if lhs.lowerPattern.count != rhs.lowerPattern.count {
                return lhs.lowerPattern.count > rhs.lowerPattern.count
            }
            return lhs.lowerPattern < rhs.lowerPattern
        }
    }

    /// Concrete built-in model catalog shown in the Pricing Table (ordered specific -> general).
    public static let builtInRates: [ModelRate] = [
        // Anthropic Claude
        ModelRate(pattern: "claude-opus-5-5", displayName: "Claude Opus 5.5", provider: .anthropic, inputPerMillion: 4.0, cacheReadPerMillion: 0.2, cacheWritePerMillion: 5.0, outputPerMillion: 20.0, contextWindowTokens: 1_000_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5", provider: .anthropic, inputPerMillion: 3.0, cacheReadPerMillion: 0.15, cacheWritePerMillion: 3.75, outputPerMillion: 15.0, contextWindowTokens: 1_000_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "claude-opus-4-6", displayName: "Claude Opus 4.6", provider: .anthropic, inputPerMillion: 5.0, cacheReadPerMillion: 0.5, cacheWritePerMillion: 6.25, outputPerMillion: 25.0, contextWindowTokens: 200_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "claude-opus-4-5", displayName: "Claude Opus 4.5", provider: .anthropic, inputPerMillion: 5.0, cacheReadPerMillion: 0.5, cacheWritePerMillion: 6.25, outputPerMillion: 25.0, contextWindowTokens: 200_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "claude-opus-4", displayName: "Claude Opus 4", provider: .anthropic, inputPerMillion: 15.0, cacheReadPerMillion: 1.5, cacheWritePerMillion: 18.75, outputPerMillion: 75.0, contextWindowTokens: 200_000, maxOutputTokens: 32_000),
        ModelRate(pattern: "claude-sonnet-4-6", displayName: "Claude Sonnet 4.6", provider: .anthropic, inputPerMillion: 3.0, cacheReadPerMillion: 0.3, cacheWritePerMillion: 3.75, outputPerMillion: 15.0, contextWindowTokens: 200_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "claude-sonnet-4-5", displayName: "Claude Sonnet 4.5", provider: .anthropic, inputPerMillion: 3.0, cacheReadPerMillion: 0.3, cacheWritePerMillion: 3.75, outputPerMillion: 15.0, contextWindowTokens: 200_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "claude-sonnet-4", displayName: "Claude Sonnet 4", provider: .anthropic, inputPerMillion: 3.0, cacheReadPerMillion: 0.3, cacheWritePerMillion: 3.75, outputPerMillion: 15.0, contextWindowTokens: 200_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "claude-3-7-sonnet", displayName: "Claude 3.7 Sonnet", provider: .anthropic, inputPerMillion: 3.0, cacheReadPerMillion: 0.3, cacheWritePerMillion: 3.75, outputPerMillion: 15.0, contextWindowTokens: 200_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "claude-3-5-sonnet", displayName: "Claude 3.5 Sonnet", provider: .anthropic, inputPerMillion: 3.0, cacheReadPerMillion: 0.3, cacheWritePerMillion: 3.75, outputPerMillion: 15.0, contextWindowTokens: 200_000, maxOutputTokens: 8_192),
        ModelRate(pattern: "claude-haiku-4-5", displayName: "Claude Haiku 4.5", provider: .anthropic, inputPerMillion: 1.0, cacheReadPerMillion: 0.1, cacheWritePerMillion: 1.25, outputPerMillion: 5.0, contextWindowTokens: 200_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "claude-3-5-haiku", displayName: "Claude 3.5 Haiku", provider: .anthropic, inputPerMillion: 0.8, cacheReadPerMillion: 0.08, cacheWritePerMillion: 1.0, outputPerMillion: 4.0, contextWindowTokens: 200_000, maxOutputTokens: 8_192),

        // OpenAI / Codex
        ModelRate(pattern: "gpt-5.4", displayName: "GPT-5.4", provider: .openai, inputPerMillion: 2.5, cacheReadPerMillion: 0.25, cacheWritePerMillion: 2.5, outputPerMillion: 15.0, contextWindowTokens: 400_000, maxOutputTokens: 128_000),
        ModelRate(pattern: "gpt-5.3-codex", displayName: "GPT-5.3 Codex", provider: .openai, inputPerMillion: 1.75, cacheReadPerMillion: 0.175, cacheWritePerMillion: 1.75, outputPerMillion: 14.0, contextWindowTokens: 400_000, maxOutputTokens: 128_000),
        ModelRate(pattern: "gpt-5.2-codex", displayName: "GPT-5.2 Codex", provider: .openai, inputPerMillion: 1.75, cacheReadPerMillion: 0.175, cacheWritePerMillion: 1.75, outputPerMillion: 14.0, contextWindowTokens: 400_000, maxOutputTokens: 128_000),
        ModelRate(pattern: "gpt-5-codex", displayName: "GPT-5 Codex", provider: .openai, inputPerMillion: 1.25, cacheReadPerMillion: 0.125, cacheWritePerMillion: 1.25, outputPerMillion: 10.0, contextWindowTokens: 400_000, maxOutputTokens: 128_000),
        ModelRate(pattern: "gpt-5-mini", displayName: "GPT-5 Mini", provider: .openai, inputPerMillion: 0.25, cacheReadPerMillion: 0.025, cacheWritePerMillion: 0.25, outputPerMillion: 2.0, contextWindowTokens: 400_000, maxOutputTokens: 128_000),
        ModelRate(pattern: "gpt-5-nano", displayName: "GPT-5 Nano", provider: .openai, inputPerMillion: 0.05, cacheReadPerMillion: 0.005, cacheWritePerMillion: 0.05, outputPerMillion: 0.4, contextWindowTokens: 400_000, maxOutputTokens: 128_000),
        ModelRate(pattern: "gpt-5", displayName: "GPT-5", provider: .openai, inputPerMillion: 1.25, cacheReadPerMillion: 0.125, cacheWritePerMillion: 1.25, outputPerMillion: 10.0, contextWindowTokens: 400_000, maxOutputTokens: 128_000),
        ModelRate(pattern: "codex-mini", displayName: "Codex Mini", provider: .openai, inputPerMillion: 1.5, cacheReadPerMillion: 0.375, cacheWritePerMillion: 1.5, outputPerMillion: 6.0, contextWindowTokens: 200_000, maxOutputTokens: 100_000),
        ModelRate(pattern: "o4-mini", displayName: "o4-mini", provider: .openai, inputPerMillion: 1.1, cacheReadPerMillion: 0.275, cacheWritePerMillion: 1.1, outputPerMillion: 4.4, contextWindowTokens: 200_000, maxOutputTokens: 100_000),
        ModelRate(pattern: "o3-mini", displayName: "o3-mini", provider: .openai, inputPerMillion: 1.1, cacheReadPerMillion: 0.55, cacheWritePerMillion: 1.1, outputPerMillion: 4.4, contextWindowTokens: 200_000, maxOutputTokens: 100_000),
        ModelRate(pattern: "o3", displayName: "o3", provider: .openai, inputPerMillion: 2.0, cacheReadPerMillion: 0.5, cacheWritePerMillion: 2.0, outputPerMillion: 8.0, contextWindowTokens: 200_000, maxOutputTokens: 100_000),
        ModelRate(pattern: "gpt-4.1-mini", displayName: "GPT-4.1 Mini", provider: .openai, inputPerMillion: 0.4, cacheReadPerMillion: 0.1, cacheWritePerMillion: 0.4, outputPerMillion: 1.6, contextWindowTokens: 1_047_576, maxOutputTokens: 32_768),
        ModelRate(pattern: "gpt-4.1", displayName: "GPT-4.1", provider: .openai, inputPerMillion: 2.0, cacheReadPerMillion: 0.5, cacheWritePerMillion: 2.0, outputPerMillion: 8.0, contextWindowTokens: 1_047_576, maxOutputTokens: 32_768),
        ModelRate(pattern: "gpt-4o-mini", displayName: "GPT-4o Mini", provider: .openai, inputPerMillion: 0.15, cacheReadPerMillion: 0.075, cacheWritePerMillion: 0.15, outputPerMillion: 0.6, contextWindowTokens: 128_000, maxOutputTokens: 16_384),
        ModelRate(pattern: "gpt-4o", displayName: "GPT-4o", provider: .openai, inputPerMillion: 2.5, cacheReadPerMillion: 1.25, cacheWritePerMillion: 2.5, outputPerMillion: 10.0, contextWindowTokens: 128_000, maxOutputTokens: 16_384),

        // Google Gemini / Antigravity
        ModelRate(pattern: "gemini-4-carbon", displayName: "Gemini 4 Carbon", provider: .google, inputPerMillion: 4.0, cacheReadPerMillion: 0.2, cacheWritePerMillion: 4.0, outputPerMillion: 20.0, contextWindowTokens: 1_048_576, maxOutputTokens: 65_536),
        ModelRate(pattern: "gemini-4-argon", displayName: "Gemini 4 Argon", provider: .google, inputPerMillion: 4.0, cacheReadPerMillion: 0.2, cacheWritePerMillion: 4.0, outputPerMillion: 20.0, contextWindowTokens: 1_048_576, maxOutputTokens: 65_536),
        ModelRate(pattern: "gemini-4-neon", displayName: "Gemini 4 Neon", provider: .google, inputPerMillion: 3.0, cacheReadPerMillion: 0.15, cacheWritePerMillion: 3.0, outputPerMillion: 15.0, contextWindowTokens: 524_288, maxOutputTokens: 65_536),
        ModelRate(pattern: "gemini-4-hydrogen", displayName: "Gemini 4 Hydrogen", provider: .google, inputPerMillion: 1.5, cacheReadPerMillion: 0.075, cacheWritePerMillion: 1.5, outputPerMillion: 7.5, contextWindowTokens: 1_048_576, maxOutputTokens: 65_536),
        ModelRate(pattern: "gemini-4", displayName: "Gemini 4", provider: .google, inputPerMillion: 3.0, cacheReadPerMillion: 0.15, cacheWritePerMillion: 3.0, outputPerMillion: 15.0, contextWindowTokens: 1_048_576, maxOutputTokens: 65_536),
        ModelRate(pattern: "gemini-3.1-pro", displayName: "Gemini 3.1 Pro", provider: .google, inputPerMillion: 2.0, cacheReadPerMillion: 0.2, cacheWritePerMillion: 2.0, outputPerMillion: 12.0, contextWindowTokens: 1_048_576, maxOutputTokens: 65_536),
        ModelRate(pattern: "gemini-3-pro", displayName: "Gemini 3 Pro", provider: .google, inputPerMillion: 2.0, cacheReadPerMillion: 0.2, cacheWritePerMillion: 2.0, outputPerMillion: 12.0, contextWindowTokens: 1_048_576, maxOutputTokens: 65_536),
        ModelRate(pattern: "gemini-3-flash", displayName: "Gemini 3 Flash", provider: .google, inputPerMillion: 0.5, cacheReadPerMillion: 0.05, cacheWritePerMillion: 0.5, outputPerMillion: 3.0, contextWindowTokens: 1_048_576, maxOutputTokens: 65_536),
        ModelRate(pattern: "gemini-2.5-pro", displayName: "Gemini 2.5 Pro", provider: .google, inputPerMillion: 1.25, cacheReadPerMillion: 0.125, cacheWritePerMillion: 1.25, outputPerMillion: 10.0, contextWindowTokens: 1_048_576, maxOutputTokens: 65_536),
        ModelRate(pattern: "gemini-2.5-flash", displayName: "Gemini 2.5 Flash", provider: .google, inputPerMillion: 0.3, cacheReadPerMillion: 0.03, cacheWritePerMillion: 0.3, outputPerMillion: 2.5, contextWindowTokens: 1_048_576, maxOutputTokens: 65_536),
        ModelRate(pattern: "gemini-2.0-flash", displayName: "Gemini 2.0 Flash", provider: .google, inputPerMillion: 0.1, cacheReadPerMillion: 0.025, cacheWritePerMillion: 0.1, outputPerMillion: 0.4, contextWindowTokens: 1_048_576, maxOutputTokens: 8_192),

        // DeepSeek
        ModelRate(pattern: "deepseek-reasoner", displayName: "DeepSeek Reasoner (R1)", provider: .deepseek, inputPerMillion: 0.55, cacheReadPerMillion: 0.14, cacheWritePerMillion: 0.55, outputPerMillion: 2.19, contextWindowTokens: 128_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "deepseek-chat", displayName: "DeepSeek Chat (V3)", provider: .deepseek, inputPerMillion: 0.27, cacheReadPerMillion: 0.07, cacheWritePerMillion: 0.27, outputPerMillion: 1.10, contextWindowTokens: 128_000, maxOutputTokens: 8_192)
    ]

    /// Broad family fallbacks used only when no concrete built-in / synced / custom rule matches.
    public static let genericFamilyFallbacks: [ModelRate] = [
        ModelRate(pattern: "opus", displayName: "Claude Opus (默认族)", provider: .anthropic, inputPerMillion: 5.0, cacheReadPerMillion: 0.5, cacheWritePerMillion: 6.25, outputPerMillion: 25.0, contextWindowTokens: 200_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "sonnet", displayName: "Claude Sonnet (默认族)", provider: .anthropic, inputPerMillion: 3.0, cacheReadPerMillion: 0.3, cacheWritePerMillion: 3.75, outputPerMillion: 15.0, contextWindowTokens: 200_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "haiku", displayName: "Claude Haiku (默认族)", provider: .anthropic, inputPerMillion: 1.0, cacheReadPerMillion: 0.1, cacheWritePerMillion: 1.25, outputPerMillion: 5.0, contextWindowTokens: 200_000, maxOutputTokens: 64_000),
        ModelRate(pattern: "codex", displayName: "Codex (默认族)", provider: .openai, inputPerMillion: 1.75, cacheReadPerMillion: 0.175, cacheWritePerMillion: 1.75, outputPerMillion: 14.0, contextWindowTokens: 400_000, maxOutputTokens: 128_000),
        ModelRate(pattern: "gemini", displayName: "Gemini (默认族)", provider: .google, inputPerMillion: 1.25, cacheReadPerMillion: 0.125, cacheWritePerMillion: 1.25, outputPerMillion: 10.0, contextWindowTokens: 1_048_576, maxOutputTokens: 65_536),
        ModelRate(pattern: "deepseek", displayName: "DeepSeek (默认族)", provider: .deepseek, inputPerMillion: 0.27, cacheReadPerMillion: 0.07, cacheWritePerMillion: 0.27, outputPerMillion: 1.10, contextWindowTokens: 128_000, maxOutputTokens: 8_192)
    ]

    public static let fallbackRate = ModelRate(
        pattern: "default",
        displayName: "默认单价",
        provider: .other,
        inputPerMillion: 2.0,
        cacheReadPerMillion: 0.2,
        cacheWritePerMillion: 2.5,
        outputPerMillion: 10.0
    )

    /// Strips common reasoning-effort and tier suffixes (e.g. `-xhigh`, `-high`, `-tiered`, `-thinking`)
    /// so suffixed runtime model IDs resolve directly against synced `models.dev` base entries.
    private static func normalizedBaseModelPattern(_ lowerModel: String) -> String {
        var current = lowerModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffixes = ["-xhigh", "-high", "-medium", "-low", "-minimal", "-thinking", "-tiered"]
        var changed = true
        while changed {
            changed = false
            for suffix in suffixes {
                if current.hasSuffix(suffix), current.count > suffix.count + 2 {
                    current = String(current.dropLast(suffix.count))
                    changed = true
                    break
                }
            }
        }
        return current
    }

    /// Normalizes digit.digit version markers to digit-digit (e.g. `claude-opus-4.6` -> `claude-opus-4-6`).
    private static func hyphenateVersionDots(_ lowerModel: String) -> String {
        let chars = Array(lowerModel)
        guard chars.count >= 3 else { return lowerModel }
        var out: [Character] = []
        out.reserveCapacity(chars.count)
        for i in 0..<chars.count {
            if chars[i] == ".",
               i > 0, i + 1 < chars.count,
               chars[i - 1].isASCII && chars[i - 1].isNumber,
               chars[i + 1].isASCII && chars[i + 1].isNumber {
                out.append("-")
            } else {
                out.append(chars[i])
            }
        }
        return String(out)
    }

    private static func isPatternDelimiter(_ ch: Character) -> Bool {
        ch == "-" || ch == "_" || ch == "/" || ch == ":" || ch == "." || ch.isWhitespace
    }

    /// Matches `pattern` against `lowerModel`, normalizing dot versions for hyphenated patterns
    /// and enforcing token boundaries for very short patterns (e.g. `o3`, `o1`, `o4`) so `gemini-pro3` won't collide.
    private static func matchesPattern(_ lowerModel: String, hyphenatedModel: String, pattern: String) -> Bool {
        guard !pattern.isEmpty else { return false }
        let candidates = pattern.contains(".") ? [lowerModel] : [lowerModel, hyphenatedModel]
        if pattern.count <= 3 {
            for candidate in candidates {
                var searchStart = candidate.startIndex
                while let range = candidate.range(of: pattern, range: searchStart..<candidate.endIndex) {
                    let leftOK = range.lowerBound == candidate.startIndex
                        || isPatternDelimiter(candidate[candidate.index(before: range.lowerBound)])
                    let rightOK = range.upperBound == candidate.endIndex
                        || isPatternDelimiter(candidate[range.upperBound])
                    if leftOK && rightOK { return true }
                    searchStart = range.upperBound
                }
            }
            return false
        }
        return candidates.contains { $0.contains(pattern) }
    }

    public func rate(for model: String) -> ModelRate {
        let lower = model.lowercased()
        let hyphenated = Self.hyphenateVersionDots(lower)
        // 1. Exact custom override match
        if let exact = customRates[lower] ?? customRates[model] ?? (hyphenated != lower ? customRates[hyphenated] : nil) {
            return exact
        }
        // 2. Prefix/contains custom override match (pre-sorted longest key wins, zero per-call sorting)
        for rule in sortedCustomRules {
            if Self.matchesPattern(lower, hyphenatedModel: hyphenated, pattern: rule.lowerPattern) {
                return rule.rate
            }
        }
        // 3. Exact synced `models.dev` match (raw ID first, then hyphenated & effort/tier-stripped base ID)
        if let exactSynced = syncedRates[lower] ?? (hyphenated != lower ? syncedRates[hyphenated] : nil) {
            return exactSynced
        }
        let baseLower = Self.normalizedBaseModelPattern(lower)
        let baseHyphenated = Self.hyphenateVersionDots(baseLower)
        if let exactBaseSynced = (baseLower != lower ? syncedRates[baseLower] : nil)
            ?? (baseHyphenated != lower && baseHyphenated != baseLower ? syncedRates[baseHyphenated] : nil) {
            return exactBaseSynced
        }
        // 4. Concrete substring match across synced `models.dev` and built-in catalog:
        //    longest matching pattern wins; on equal length, live synced `models.dev` beats built-in.
        let bestSynced = sortedSyncedRules.first {
            Self.matchesPattern(lower, hyphenatedModel: hyphenated, pattern: $0.lowerPattern)
        }
        var bestBuiltIn: ModelRate? = nil
        for rate in Self.builtInRates where Self.matchesPattern(lower, hyphenatedModel: hyphenated, pattern: rate.pattern) {
            if bestBuiltIn == nil || rate.pattern.count > bestBuiltIn!.pattern.count {
                bestBuiltIn = rate
            }
        }
        if let synced = bestSynced, let builtIn = bestBuiltIn {
            return synced.lowerPattern.count >= builtIn.pattern.count ? synced.rate : builtIn
        }
        if let synced = bestSynced {
            return synced.rate
        }
        if let builtIn = bestBuiltIn {
            return builtIn
        }
        // 5. Broad family fallbacks
        for rate in Self.genericFamilyFallbacks {
            if Self.matchesPattern(lower, hyphenatedModel: hyphenated, pattern: rate.pattern) {
                return rate
            }
        }
        return Self.fallbackRate
    }

    /// Returns the user's explicit custom `contextWindowTokens` override for `model`, if any.
    public func customContextWindowOverride(for model: String) -> Int? {
        let lower = model.lowercased()
        let hyphenated = Self.hyphenateVersionDots(lower)
        if let exact = customRates[lower] ?? customRates[model] ?? (hyphenated != lower ? customRates[hyphenated] : nil) {
            if let ctx = exact.contextWindowTokens, ctx > 0 { return ctx }
            return nil
        }
        for rule in sortedCustomRules {
            if Self.matchesPattern(lower, hyphenatedModel: hyphenated, pattern: rule.lowerPattern) {
                if let ctx = rule.rate.contextWindowTokens, ctx > 0 { return ctx }
                return nil
            }
        }
        return nil
    }

    /// Resolves the best-known raw model context window limit (tokens) for a model, falling back cleanly when a custom rate omits it.
    public func contextWindowLimit(for model: String) -> Int? {
        let matched = rate(for: model)
        if let ctx = matched.contextWindowTokens, ctx > 0 {
            return ctx
        }
        let lower = model.lowercased()
        let hyphenated = Self.hyphenateVersionDots(lower)
        if let syncedCtx = (syncedRates[lower]?.contextWindowTokens ?? (hyphenated != lower ? syncedRates[hyphenated]?.contextWindowTokens : nil)), syncedCtx > 0 {
            return syncedCtx
        }
        let baseLower = Self.normalizedBaseModelPattern(lower)
        let baseHyphenated = Self.hyphenateVersionDots(baseLower)
        if let baseCtx = (baseLower != lower ? syncedRates[baseLower]?.contextWindowTokens : nil)
            ?? (baseHyphenated != lower && baseHyphenated != baseLower ? syncedRates[baseHyphenated]?.contextWindowTokens : nil),
           baseCtx > 0 {
            return baseCtx
        }
        // Mirror `rate(for:)` longest-match precedence: synced `models.dev` wins on `>=` length
        let bestSynced = sortedSyncedRules.first {
            ($0.rate.contextWindowTokens ?? 0) > 0
                && Self.matchesPattern(lower, hyphenatedModel: hyphenated, pattern: $0.lowerPattern)
        }
        var bestBuiltIn: ModelRate? = nil
        for item in Self.builtInRates where (item.contextWindowTokens ?? 0) > 0
            && Self.matchesPattern(lower, hyphenatedModel: hyphenated, pattern: item.pattern) {
            if bestBuiltIn == nil || item.pattern.count > bestBuiltIn!.pattern.count {
                bestBuiltIn = item
            }
        }
        if let synced = bestSynced, let builtIn = bestBuiltIn {
            return synced.lowerPattern.count >= builtIn.pattern.count
                ? synced.rate.contextWindowTokens
                : builtIn.contextWindowTokens
        }
        if let syncedCtx = bestSynced?.rate.contextWindowTokens {
            return syncedCtx
        }
        if let builtInCtx = bestBuiltIn?.contextWindowTokens {
            return builtInCtx
        }
        for item in Self.genericFamilyFallbacks where Self.matchesPattern(lower, hyphenatedModel: hyphenated, pattern: item.pattern) {
            if let ctx = item.contextWindowTokens, ctx > 0 { return ctx }
        }
        return nil
    }

    /// Resolves the actual operational / compaction context window limit (in tokens) for a `(model, source)` pair.
    ///
    /// Precedence:
    /// 1. User's explicit custom `contextWindowTokens` override.
    /// 2. Runtime `model_context_window` logged directly by the agent (e.g. Codex `token_count`).
    /// 3. Explicit `[1m]` model variant marker.
    /// 4. Known agent-specific operational caps (e.g. Gemini 4 Neon = 512K in Antigravity, Claude = 200K in Antigravity),
    ///    with a self-adapting guard that promotes back to the raw model window if observed tokens exceed `cap * 1.15`.
    /// 5. Standard model context window from `models.dev` / built-in catalog / family fallbacks.
    public func effectiveContextWindowLimit(
        for model: String,
        source: AgentSource?,
        runtimeLimit: Int? = nil,
        observedPeakTokens: Int = 0
    ) -> Int? {
        if let customCtx = customContextWindowOverride(for: model) {
            return customCtx
        }
        if let runtimeLimit, runtimeLimit > 0 {
            return runtimeLimit
        }

        let lower = model.lowercased()
        if lower.contains("[1m]") {
            return 1_000_000
        }

        let rawLimit = contextWindowLimit(for: model)

        if let source,
           let agentCap = Self.agentOperationalContextCap(
               lowerModel: lower,
               source: source,
               rawLimit: rawLimit
           ) {
            let overflowThreshold = Int(Double(agentCap) * 1.15)
            if observedPeakTokens > overflowThreshold, let rawLimit, rawLimit > agentCap {
                return rawLimit
            }
            return agentCap
        }

        return rawLimit
    }

    /// Known harness-enforced operational / compaction ceilings that differ from raw API / `models.dev` context specs.
    public static func agentOperationalContextCap(
        lowerModel: String,
        source: AgentSource,
        rawLimit: Int?
    ) -> Int? {
        switch source {
        case .antigravity:
            // Gemini 4 Neon operates with a 512K (524,288) context / compaction window inside Antigravity
            // even though direct Gemini API / models.dev advertises 1M (1,048,576).
            if lowerModel.contains("gemini-4-neon") || (lowerModel.contains("gemini") && lowerModel.contains("neon")) {
                return 524_288
            }
            // Legacy Claude 3.x / 4.x models inside Antigravity operate under a 200K window,
            // whereas Claude 5+ (e.g. claude-opus-5-5, claude-sonnet-5-5) runs with its native 1M window.
            let isLegacyClaude = lowerModel.contains("claude-3")
                || lowerModel.contains("claude-opus-4")
                || lowerModel.contains("claude-sonnet-4")
                || lowerModel.contains("claude-haiku-4")
                || lowerModel.contains("opus-4")
                || lowerModel.contains("sonnet-4")
                || lowerModel.contains("haiku-4")
            if isLegacyClaude {
                if let rawLimit, rawLimit > 200_000 {
                    return 200_000
                }
                return rawLimit ?? 200_000
            }
            return nil

        case .claudeCode, .codex:
            return nil
        }
    }

    /// Parses user-entered context window strings such as `"512K"`, `"524288"`, `"200k"`, `"1M"`, `"1,048,576"`.
    public static func parseContextWindowInput(_ raw: String) -> Int? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: " ", with: "")
            .lowercased()
        guard !cleaned.isEmpty else { return nil }

        let maxContextTokens = 100_000_000.0
        if cleaned.hasSuffix("m") {
            guard let val = Double(cleaned.dropLast()), val.isFinite, val > 0 else { return nil }
            if abs(val - 1.0) < 0.0001 { return 1_048_576 }
            if abs(val - 2.0) < 0.0001 { return 2_097_152 }
            let scaled = (val * 1_000_000.0).rounded()
            guard scaled.isFinite, scaled >= 1, scaled <= maxContextTokens else { return nil }
            return Int(scaled)
        }
        if cleaned.hasSuffix("k") {
            guard let val = Double(cleaned.dropLast()), val.isFinite, val > 0 else { return nil }
            let scaled = (val * 1_000.0).rounded()
            guard scaled.isFinite, scaled >= 1, scaled <= maxContextTokens else { return nil }
            let roundedK = val.rounded()
            if roundedK >= 1, roundedK <= maxContextTokens {
                switch Int(roundedK) {
                case 512 where abs(val - 512.0) < 0.0001: return 524_288
                case 256 where abs(val - 256.0) < 0.0001: return 262_144
                case 128 where abs(val - 128.0) < 0.0001: return 131_072
                case 64 where abs(val - 64.0) < 0.0001: return 65_536
                case 32 where abs(val - 32.0) < 0.0001: return 32_768
                default:
                    break
                }
            }
            return Int(scaled)
        }
        guard let intVal = Int(cleaned), intVal > 0, Double(intVal) <= maxContextTokens else { return nil }
        return intVal
    }

    /// Returns the merged catalog (Built-In + `models.dev` + Custom overrides).
    public func allCatalogEntries() -> [ModelRate] {
        var map: [String: ModelRate] = [:]
        // Start with concrete built-in models
        for item in Self.builtInRates {
            map[item.pattern.lowercased()] = item
        }
        // Overlay synced `models.dev` pricing (keeps official latest rates up to date)
        for (key, item) in syncedRates {
            let lower = key.lowercased()
            var normalized = item
            normalized.source = .modelsDev
            if normalized.contextWindowTokens == nil {
                normalized.contextWindowTokens = map[lower]?.contextWindowTokens
            }
            if normalized.maxOutputTokens == nil {
                normalized.maxOutputTokens = map[lower]?.maxOutputTokens
            }
            map[lower] = normalized
        }
        // Overlay user custom overrides (always highest precedence)
        for (key, item) in customRates {
            let lower = key.lowercased()
            var normalized = item
            normalized.source = .custom
            if normalized.contextWindowTokens == nil {
                normalized.contextWindowTokens = map[lower]?.contextWindowTokens
            }
            if normalized.maxOutputTokens == nil {
                normalized.maxOutputTokens = map[lower]?.maxOutputTokens
            }
            map[lower] = normalized
        }

        let providerRank: [ModelProviderGroup: Int] = [
            .anthropic: 0, .openai: 1, .google: 2, .deepseek: 3, .other: 4
        ]
        return map.values.sorted { lhs, rhs in
            let lP = providerRank[lhs.provider] ?? 9
            let rP = providerRank[rhs.provider] ?? 9
            if lP != rP { return lP < rP }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    public func estimateCostUSD(model: String, usage: TokenUsage) -> Double {
        rate(for: model).costUSD(for: usage)
    }

    public func estimateCacheSavingsUSD(model: String, usage: TokenUsage) -> Double {
        rate(for: model).cacheSavingsUSD(for: usage)
    }

    public func estimateCostUSD(for session: SessionSummary) -> Double {
        if session.usageEvents.isEmpty {
            return estimateCostUSD(model: session.primaryModel, usage: session.totalUsage)
        }
        var rateCache: [String: ModelRate] = [:]
        var sum = 0.0
        for event in session.usageEvents {
            let r: ModelRate
            if let cached = rateCache[event.model] {
                r = cached
            } else {
                r = rate(for: event.model)
                rateCache[event.model] = r
            }
            sum += r.costUSD(for: event.usage)
        }
        return sum
    }

    public func convertFromUSD(_ usd: Double) -> Double {
        switch currency {
        case .usd: return usd
        case .cny: return usd * usdToCnyRate
        }
    }

    public func formatCost(usd: Double, compact: Bool = false) -> String {
        let amount = convertFromUSD(usd)
        let sym = currency.symbol
        if amount == 0 { return "\(sym)0.00" }
        if amount < 0.01 { return compact ? "<\(sym)0.01" : String(format: "%@%.4f", sym, amount) }
        if amount >= 1000 && compact {
            return String(format: "%@%.1fk", sym, amount / 1000.0)
        }
        return String(format: "%@%.2f", sym, amount)
    }

    /// Formats a per-million USD rate with up to 4-decimal sub-cent precision (e.g. `$1.75`, `$14`, `$0.125`, `$0.0028`).
    public static func formatRateUSD(_ usd: Double) -> String {
        let rounded = (usd * 10_000).rounded() / 10_000
        let raw = String(format: "%.4f", rounded)
        var trimmed = raw
        while trimmed.contains(".") && (trimmed.hasSuffix("0") || trimmed.hasSuffix(".")) {
            trimmed.removeLast()
        }
        return "$\(trimmed)"
    }
}

public enum TokenFormatter {
    public static func compact(_ count: Int) -> String {
        let absVal = abs(count)
        let sign = count < 0 ? "-" : ""
        switch absVal {
        case 1_000_000_000...:
            return String(format: "%@%.2fB", sign, Double(absVal) / 1_000_000_000.0)
        case 1_000_000...:
            return String(format: "%@%.2fM", sign, Double(absVal) / 1_000_000.0)
        case 1_000...:
            return String(format: "%@%.1fK", sign, Double(absVal) / 1_000.0)
        default:
            return "\(count)"
        }
    }

    public static func exact(_ count: Int) -> String {
        count.formatted(.number)
    }

    public static func percent(_ ratio: Double) -> String {
        String(format: "%.1f%%", ratio * 100.0)
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        if total < 60 { return "\(total)s" }
        let minutes = total / 60
        let remSec = total % 60
        if minutes < 60 {
            return remSec > 0 ? "\(minutes)m \(remSec)s" : "\(minutes)m"
        }
        let hours = minutes / 60
        let remMin = minutes % 60
        return remMin > 0 ? "\(hours)h \(remMin)m" : "\(hours)h"
    }

    public static func fileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    public static func speed(_ tokensPerSecond: Double) -> String {
        if tokensPerSecond >= 1000 {
            return String(format: "%.1fK tok/s", tokensPerSecond / 1000.0)
        } else if tokensPerSecond >= 100 {
            return String(format: "%.0f tok/s", tokensPerSecond)
        }
        return String(format: "%.1f tok/s", tokensPerSecond)
    }

    public static func ratePerMinute(_ tokensPerMin: Double) -> String {
        let count = Int(max(0, tokensPerMin.rounded()))
        return "\(compact(count))/m"
    }

    /// Formats a model context window size crisply (e.g. `1_048_576` -> `"1M"`, `524_288` -> `"512K"`, `400_000` -> `"400K"`, `200_000` -> `"200K"`).
    public static func contextWindow(_ tokens: Int) -> String {
        guard tokens > 0 else { return "—" }
        switch tokens {
        case 2_097_152:
            return "2M"
        case 1_000_000...1_060_000:
            return "1M"
        case 524_288:
            return "512K"
        case 262_144:
            return "256K"
        case 131_072:
            return "128K"
        case 65_536:
            return "64K"
        case 32_768:
            return "32K"
        default:
            break
        }
        if tokens >= 1_000_000 {
            let millions = Double(tokens) / 1_000_000.0
            if abs(millions.rounded() - millions) < 0.05 {
                return "\(Int(millions.rounded()))M"
            }
            return String(format: "%.1fM", millions)
        }
        if tokens >= 1_000 {
            return "\(Int((Double(tokens) / 1_000.0).rounded()))K"
        }
        return "\(tokens)"
    }
}

// MARK: - Real-Time USD/CNY Exchange Rate Client

public struct ExchangeRateSnapshot: Codable, Hashable, Sendable {
    public var usdToCny: Double
    public var sourceName: String
    public var fetchedAt: Date

    public init(usdToCny: Double, sourceName: String, fetchedAt: Date = Date()) {
        self.usdToCny = usdToCny
        self.sourceName = sourceName
        self.fetchedAt = fetchedAt
    }
}

public enum ExchangeRateError: LocalizedError, Sendable {
    case allProvidersFailed

    public var errorDescription: String? {
        switch self {
        case .allProvidersFailed:
            return "实时汇率获取失败，已保留上次汇率"
        }
    }
}

/// Fetches real-time USD → CNY exchange rates from keyless public FX endpoints with automatic fallback & disk caching.
public actor ExchangeRateClient {
    private let cacheURL: URL

    public init(cacheURL: URL? = nil) {
        if let cacheURL {
            self.cacheURL = cacheURL
        } else {
            self.cacheURL = AppStoragePaths.cachesDirectory()
                .appendingPathComponent("exchange-rate-v1.json")
        }
    }

    public func loadCached() -> ExchangeRateSnapshot? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ExchangeRateSnapshot.self, from: data)
    }

    private func saveCache(_ snapshot: ExchangeRateSnapshot) {
        let dir = cacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    public func fetchLatestUSDToCNY() async throws -> ExchangeRateSnapshot {
        // Primary: ExchangeRate-API open endpoint (free, no key, fast global CDN)
        if let data = await fetchJSON("https://open.er-api.com/v6/latest/USD"),
           let snap = Self.parseOpenERAPIJSON(data) {
            saveCache(snap)
            return snap
        }
        // Fallback 1: Frankfurter (European Central Bank daily reference rates)
        if let data = await fetchJSON("https://api.frankfurter.dev/v1/latest?base=USD&symbols=CNY"),
           let snap = Self.parseFrankfurterJSON(data) {
            saveCache(snap)
            return snap
        }
        // Fallback 2: jsDelivr currency-api mirror
        if let data = await fetchJSON("https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.json"),
           let snap = Self.parseCurrencyAPIMirrorJSON(data) {
            saveCache(snap)
            return snap
        }
        throw ExchangeRateError.allProvidersFailed
    }

    private func fetchJSON(_ urlString: String) async -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return data
    }

    public static func parseOpenERAPIJSON(_ data: Data, now: Date = Date()) -> ExchangeRateSnapshot? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rates = obj["rates"] as? [String: Any],
              let cny = numericValue(rates["CNY"]),
              cny > 3.0 && cny < 20.0 else { return nil }
        return ExchangeRateSnapshot(usdToCny: cny, sourceName: "ER-API 实时汇率", fetchedAt: now)
    }

    public static func parseFrankfurterJSON(_ data: Data, now: Date = Date()) -> ExchangeRateSnapshot? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rates = obj["rates"] as? [String: Any],
              let cny = numericValue(rates["CNY"]),
              cny > 3.0 && cny < 20.0 else { return nil }
        return ExchangeRateSnapshot(usdToCny: cny, sourceName: "ECB 欧洲央行汇率", fetchedAt: now)
    }

    public static func parseCurrencyAPIMirrorJSON(_ data: Data, now: Date = Date()) -> ExchangeRateSnapshot? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let usd = obj["usd"] as? [String: Any],
              let cny = numericValue(usd["cny"]),
              cny > 3.0 && cny < 20.0 else { return nil }
        return ExchangeRateSnapshot(usdToCny: cny, sourceName: "实时汇率镜像", fetchedAt: now)
    }

    private static func numericValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }
}

// MARK: - Online Model Pricing Sync (`models.dev/api.json`)

public struct ModelsDevPricingSnapshot: Codable, Hashable, Sendable {
    public var rates: [String: ModelRate]
    public var syncedAt: Date
    public var sourceLabel: String

    public init(rates: [String: ModelRate], syncedAt: Date = Date(), sourceLabel: String = "models.dev") {
        self.rates = rates
        self.syncedAt = syncedAt
        self.sourceLabel = sourceLabel
    }
}

public enum ModelsDevPricingError: LocalizedError, Sendable {
    case networkFailed
    case invalidPayload

    public var errorDescription: String? {
        switch self {
        case .networkFailed:
            return "无法连接 models.dev，请检查网络后重试"
        case .invalidPayload:
            return "models.dev 返回的数据格式无法解析"
        }
    }
}

/// Fetches and caches canonical LLM pricing from the open-source `models.dev/api.json` catalog.
public actor ModelsDevPricingClient {
    private let cacheURL: URL

    /// Curated primary model providers to avoid duplicate aggregator entries (like openrouter/bedrock clones).
    private static let allowedProviderKeys: Set<String> = [
        "anthropic", "openai", "google", "deepseek", "xai", "moonshotai", "zhipuai", "mistral"
    ]

    public init(cacheURL: URL? = nil) {
        if let cacheURL {
            self.cacheURL = cacheURL
        } else {
            self.cacheURL = AppStoragePaths.appSupportDirectory()
                .appendingPathComponent("models-dev-pricing-v2.json")
        }
    }

    public func loadCached() -> ModelsDevPricingSnapshot? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ModelsDevPricingSnapshot.self, from: data)
    }

    public func clearCache() {
        try? FileManager.default.removeItem(at: cacheURL)
    }

    private func saveCache(_ snapshot: ModelsDevPricingSnapshot) {
        let dir = cacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    public func fetchLatest() async throws -> ModelsDevPricingSnapshot {
        guard let url = URL(string: "https://models.dev/api.json") else {
            throw ModelsDevPricingError.networkFailed
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw ModelsDevPricingError.networkFailed
        }
        let parsed = try Self.parseAPIJSON(data, now: Date())
        saveCache(parsed)
        return parsed
    }

    public static func parseAPIJSON(_ data: Data, now: Date = Date()) throws -> ModelsDevPricingSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ModelsDevPricingError.invalidPayload
        }

        var collected: [String: ModelRate] = [:]

        for (providerKey, providerValue) in root {
            let lowerProv = providerKey.lowercased()
            guard allowedProviderKeys.contains(lowerProv),
                  let providerDict = providerValue as? [String: Any],
                  let modelsDict = providerDict["models"] as? [String: Any] else {
                continue
            }

            let providerGroup = ModelProviderGroup.infer(from: lowerProv, providerHint: lowerProv)

            for (rawModelId, modelValue) in modelsDict {
                guard let modelObj = modelValue as? [String: Any],
                      let costObj = modelObj["cost"] as? [String: Any],
                      let inputCost = doubleVal(costObj["input"]),
                      let outputCost = doubleVal(costObj["output"]),
                      inputCost >= 0, outputCost > 0 else {
                    continue
                }

                // Skip non-text embeddings / audio / image-only models if modalities explicitly exclude text output
                let lowerId = rawModelId.lowercased()
                if lowerId.contains("embedding") || lowerId.contains("tts") || lowerId.contains("whisper") || lowerId.contains("dall-e") || lowerId.contains("imagen") || lowerId.contains("veo") {
                    continue
                }

                let cacheRead = doubleVal(costObj["cache_read"]) ?? (inputCost * 0.1)
                let defaultCacheWrite = providerGroup == .anthropic ? (inputCost * 1.25) : inputCost
                let cacheWrite = doubleVal(costObj["cache_write"]) ?? defaultCacheWrite
                let displayName = (modelObj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let limitObj = modelObj["limit"] as? [String: Any]
                let contextLimit = intVal(limitObj?["context"])
                let outputLimit = intVal(limitObj?["output"])

                let rate = ModelRate(
                    pattern: rawModelId,
                    displayName: (displayName?.isEmpty == false) ? displayName! : rawModelId,
                    provider: providerGroup,
                    inputPerMillion: inputCost,
                    cacheReadPerMillion: cacheRead,
                    cacheWritePerMillion: cacheWrite,
                    outputPerMillion: outputCost,
                    source: .modelsDev,
                    contextWindowTokens: contextLimit,
                    maxOutputTokens: outputLimit
                )
                collected[lowerId] = rate
            }
        }

        guard !collected.isEmpty else {
            throw ModelsDevPricingError.invalidPayload
        }
        return ModelsDevPricingSnapshot(rates: collected, syncedAt: now, sourceLabel: "models.dev")
    }

    private static func doubleVal(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    private static func intVal(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i > 0 ? i : nil }
        if let d = raw as? Double {
            guard d.isFinite, d > 0 else { return nil }
            let rounded = d.rounded()
            guard rounded >= 1, rounded < Double(Int.max) else { return nil }
            return Int(rounded)
        }
        if let n = raw as? NSNumber {
            let d = n.doubleValue
            guard d.isFinite, d > 0 else { return nil }
            let rounded = d.rounded()
            guard rounded >= 1, rounded < Double(Int.max) else { return nil }
            return Int(rounded)
        }
        if let s = raw as? String, let v = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return v > 0 ? v : nil
        }
        return nil
    }
}
