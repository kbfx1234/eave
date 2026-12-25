import Foundation

public struct UsageTokenTotals: Equatable, Sendable {
    public let inputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    public let outputTokens: Int
    public let pricedTokens: Int
    public let unpricedTokens: Int
    public var estimatedCost: Double?

    public init(inputTokens: Int = 0, cacheReadTokens: Int = 0, cacheWriteTokens: Int = 0,
                outputTokens: Int = 0, estimatedCost: Double? = nil,
                pricedTokens: Int? = nil, unpricedTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.outputTokens = outputTokens
        self.pricedTokens = pricedTokens ?? (estimatedCost == nil ? 0 : inputTokens + cacheReadTokens + cacheWriteTokens + outputTokens)
        self.unpricedTokens = unpricedTokens
        self.estimatedCost = estimatedCost
    }

    public var promptTokens: Int { inputTokens + cacheReadTokens + cacheWriteTokens }
    public var totalTokens: Int { promptTokens + outputTokens }
    public var cacheHitRate: Double? {
        guard promptTokens > 0 else { return nil }
        return Double(cacheReadTokens) / Double(promptTokens)
    }

    mutating func add(_ other: Self) {
        let cost: Double? = (estimatedCost ?? 0) + (other.estimatedCost ?? 0)
        self = Self(
            inputTokens: inputTokens + other.inputTokens,
            cacheReadTokens: cacheReadTokens + other.cacheReadTokens,
            cacheWriteTokens: cacheWriteTokens + other.cacheWriteTokens,
            outputTokens: outputTokens + other.outputTokens,
            estimatedCost: cost.flatMap { $0 > 0 ? $0 : nil },
            pricedTokens: pricedTokens + other.pricedTokens,
            unpricedTokens: unpricedTokens + other.unpricedTokens
        )
    }
}

public struct UsageHistory: Equatable, Sendable {
    public struct Day: Equatable, Sendable, Identifiable {
        public let date: Date
        public let tokens: Int
        public var id: Date { date }

        public init(date: Date, tokens: Int) {
            self.date = date
            self.tokens = tokens
        }
    }

    public let last7d: UsageTokenTotals
    public let prev7d: UsageTokenTotals
    public let byModel: [String: UsageTokenTotals]
    public let dailyBuckets: [Day]

    public init(last7d: UsageTokenTotals = .init(), prev7d: UsageTokenTotals = .init(),
                byModel: [String: UsageTokenTotals] = [:], dailyBuckets: [Day] = []) {
        self.last7d = last7d
        self.prev7d = prev7d
        self.byModel = byModel
        self.dailyBuckets = dailyBuckets
    }

    public var hasUsage: Bool { dailyBuckets.contains { $0.tokens > 0 } || last7d.totalTokens > 0 }
}

struct UsageHistoryAccumulator {
    private let calendar: Calendar
    private let last7dStart: Date
    private let prev7dStart: Date
    private let days: [Date]
    private var last7d = UsageTokenTotals()
    private var prev7d = UsageTokenTotals()
    private var byModel: [String: UsageTokenTotals] = [:]
    private var dailyTokens: [Date: Int] = [:]
    private var modelRates: [String: UsageAPIRates.Rates?] = [:]

    init(now: Date, calendar: Calendar = .current) {
        self.calendar = calendar
        last7dStart = now.addingTimeInterval(-7 * 24 * 3600)
        prev7dStart = now.addingTimeInterval(-14 * 24 * 3600)
        let today = calendar.startOfDay(for: now)
        days = (0..<20).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    var cutoff: Date { min(days.first ?? prev7dStart, prev7dStart) }

    mutating func add(
        at timestamp: Date, model: String?, totals: UsageTokenTotals, hourCacheWrite: Int = 0,
        rates: (String) -> UsageAPIRates.Rates?
    ) {
        guard totals.totalTokens > 0 else { return }
        dailyTokens[calendar.startOfDay(for: timestamp), default: 0] += totals.totalTokens
        guard timestamp >= prev7dStart else { return }

        let id = model ?? "unknown"
        let rate: UsageAPIRates.Rates?
        if let cached = modelRates[id] {
            rate = cached
        } else {
            rate = rates(id)
            modelRates[id] = .some(rate)
        }
        var priced = totals
        if let rate {
            priced.estimatedCost = rate.estimate(input: totals.inputTokens, output: totals.outputTokens,
                                                 read: totals.cacheReadTokens, write: totals.cacheWriteTokens,
                                                 hourWrite: hourCacheWrite)
            priced = UsageTokenTotals(inputTokens: totals.inputTokens, cacheReadTokens: totals.cacheReadTokens,
                                      cacheWriteTokens: totals.cacheWriteTokens, outputTokens: totals.outputTokens,
                                      estimatedCost: priced.estimatedCost, pricedTokens: totals.totalTokens)
        } else {
            priced = UsageTokenTotals(inputTokens: totals.inputTokens, cacheReadTokens: totals.cacheReadTokens,
                                      cacheWriteTokens: totals.cacheWriteTokens, outputTokens: totals.outputTokens,
                                      estimatedCost: nil, unpricedTokens: totals.totalTokens)
        }
        if timestamp >= last7dStart {
            last7d.add(priced)
            byModel[id, default: UsageTokenTotals()].add(priced)
        } else {
            prev7d.add(priced)
        }
    }

    var snapshot: UsageHistory {
        UsageHistory(last7d: last7d, prev7d: prev7d, byModel: byModel,
                     dailyBuckets: days.map { UsageHistory.Day(date: $0, tokens: dailyTokens[$0, default: 0]) })
    }
}

enum UsageAPIRates {
    struct Rates {
        let input: Double
        let output: Double
        let cacheRead: Double
        let cacheWrite: Double
        let hourCacheWrite: Double

        init(_ input: Double, _ output: Double, cacheRead: Double? = nil,
             cacheWrite: Double? = nil, hourCacheWrite: Double? = nil) {
            self.input = input
            self.output = output
            self.cacheRead = cacheRead ?? input * 0.1
            self.cacheWrite = cacheWrite ?? input
            self.hourCacheWrite = hourCacheWrite ?? self.cacheWrite
        }

        func estimate(input: Int, output: Int, read: Int, write: Int, hourWrite: Int = 0) -> Double {
            (Double(input) * self.input + Double(output) * self.output + Double(read) * cacheRead
                + Double(write - hourWrite) * cacheWrite + Double(hourWrite) * hourCacheWrite) / 1_000_000
        }
    }

    // Standard public text-token rates in USD per million.
    // https://platform.claude.com/docs/en/about-claude/pricing
    static func claude(_ model: String?) -> Rates? {
        func rates(_ input: Double, _ output: Double, read: Double? = nil) -> Rates {
            Rates(input, output, cacheRead: read, cacheWrite: input * 1.25, hourCacheWrite: input * 2)
        }
        switch baseID(model) {
        case "claude-opus-5-5", "claude-opus-5-6":
            return rates(4, 20, read: 0.20)
        case "claude-sonnet-5-5", "claude-sonnet-5-6":
            return rates(2, 10, read: 0.10)
        case "claude-opus-4-5", "claude-opus-4-6", "claude-opus-4-7", "claude-opus-4-8", "claude-opus-5":
            return rates(5, 25)
        case "claude-opus-4", "claude-opus-4-1":
            return rates(15, 75)
        case "claude-3-7-sonnet", "claude-sonnet-3-7", "claude-sonnet-4", "claude-sonnet-4-5", "claude-sonnet-4-6":
            return rates(3, 15)
        case "claude-haiku-4-5":
            return rates(1, 5)
        case "claude-3-5-haiku":
            return rates(0.8, 4)
        case "claude-3-5-sonnet":
            return rates(3, 15)
        default:
            return nil
        }
    }

    // https://developers.openai.com/api/docs/models
    static func codex(_ model: String) -> Rates? {
        switch baseID(model) {
        case "o3":
            return Rates(2, 8)
        case "o4-mini":
            return Rates(1.1, 4.4)
        case "gpt-4.1":
            return Rates(2, 8)
        case "gpt-5", "gpt-5.1", "gpt-5-codex", "gpt-5.1-codex":
            return Rates(1.25, 10)
        case "gpt-5.1-codex-mini":
            return Rates(0.25, 2)
        case "gpt-5.1-codex-max":
            return Rates(1.25, 10)
        case "gpt-5.3-codex", "gpt-5.2-codex", "gpt-5.2":
            return Rates(1.75, 14)
        case "gpt-5.4":
            return Rates(2.5, 15)
        case "gpt-5.4-mini":
            return Rates(0.75, 4.50)
        case "gpt-5.5":
            return Rates(5, 30)
        case "gpt-5.6-sol":
            return Rates(5, 30, cacheWrite: 6.25)
        case "gpt-5.6-terra":
            return Rates(2, 12)
        case "gpt-5.6-luna":
            return Rates(0.20, 1.20)
        case "gpt-6-luna":
            return Rates(0.10, 0.50, cacheWrite: 0.125)
        default:
            return nil
        }
    }

    private static let datedSuffix = try! NSRegularExpression(pattern: "-(?:[0-9]{8}|[0-9]{4}-[0-9]{2}-[0-9]{2})$")

    private static func baseID(_ model: String?) -> String {
        guard var id = model?.lowercased() else { return "" }
        id = id.replacingOccurrences(of: "anthropic/", with: "")
        id = id.replacingOccurrences(of: "openai/", with: "")
        id = id.replacingOccurrences(of: "[1m]", with: "")
        if id.hasSuffix("-latest") {
            id.removeLast("-latest".count)
        }
        let range = NSRange(id.startIndex..<id.endIndex, in: id)
        return datedSuffix.stringByReplacingMatches(in: id, range: range, withTemplate: "")
    }
}
