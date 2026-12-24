import Foundation

// MARK: - Quota & Model Downgrade Detection Results

public struct QuotaBannerParseResult: Codable, Equatable, Sendable {
  public let exhausted: Bool
  public let upgradeRequired: Bool
  public let bannerText: String?
  public let resetAtRaw: String?
  public let resetAtISO: String?

  public init(
    exhausted: Bool = false,
    upgradeRequired: Bool = false,
    bannerText: String? = nil,
    resetAtRaw: String? = nil,
    resetAtISO: String? = nil
  ) {
    self.exhausted = exhausted
    self.upgradeRequired = upgradeRequired
    self.bannerText = bannerText
    self.resetAtRaw = resetAtRaw
    self.resetAtISO = resetAtISO
  }

  private enum CodingKeys: String, CodingKey {
    case exhausted
    case upgradeRequired = "upgrade_required"
    case bannerText = "banner_text"
    case resetAtRaw = "reset_at_raw"
    case resetAtISO = "reset_at_iso"
  }
}

public struct ModelMenuItemInput: Codable, Equatable, Sendable {
  public let title: String
  public let description: String
  public let enabled: Bool
  public let selected: Bool
  public let value: String

  public init(
    title: String,
    description: String = "",
    enabled: Bool = true,
    selected: Bool = false,
    value: String = ""
  ) {
    self.title = title
    self.description = description
    self.enabled = enabled
    self.selected = selected
    self.value = value
  }
}

// MARK: - QuotaDetector (Pure, Deterministic, Zero-UI-Dependency)

public enum QuotaDetector {
  public static let modelDowngradedErrorCode = "MODEL_DOWNGRADED"

  // MARK: - Signal Dictionaries

  private static let upgradePatterns: [String] = [
    "升级订阅以继续",
    "升級訂閱以繼續",
    "升级以继续",
    "升級以繼續",
    "升级套餐以继续",
    "升级到 plus",
    "升级到 pro",
    "upgrade to continue",
    "upgrade your plan",
    "upgrade plan to continue",
    "subscribe to continue",
    "upgrade to plus",
    "upgrade to pro",
  ]

  private static let exhaustedPatterns: [String] = [
    "你的使用额度已用尽",
    "您的使用额度已用尽",
    "你的使用額度已用盡",
    "你的使用额度已用完",
    "您的使用额度已用完",
    "你的使用額度已用完",
    "使用额度已用尽",
    "使用額度已用盡",
    "使用额度已用完",
    "使用額度已用完",
    "额度已用尽",
    "額度已用盡",
    "额度已用完",
    "額度已用完",
    "已达到使用上限",
    "已達到使用上限",
    "已达使用上限",
    "达到消息上限",
    "超出使用限制",
    "已达到配额上限",
    "免费额度已用完",
    "使用限制将在",
    "you've reached your usage limit",
    "you’ve reached your usage limit",
    "you have reached your usage limit",
    "reached your usage limit",
    "reached the usage limit",
    "reached our limit",
    "usage limit reached",
    "usage limit",
    "you've hit the free plan limit",
    "you’ve hit the free plan limit",
    "hit the free plan limit",
    "hit your usage limit",
    "message cap",
    "quota exceeded",
    "quota exhausted",
    "out of messages",
    "responses will use another model until",
    "limit resets",
    "your limit resets",
  ]

  private static let lockedKeywords: [String] = [
    "🔒",
    "🔐",
    "已锁定",
    "已鎖定",
    "锁定",
    "鎖定",
    "locked",
    "unavailable",
    "不可用",
    "额度已用尽",
    "额度不足",
    "limit reached",
    "quota reached",
    "usage limit",
    "requires plus",
    "requires pro",
    "upgrade required",
    "需要升级",
  ]

  private static let activeKeywords: [String] = [
    "✓",
    "✔",
    "☑",
  ]

  private static let menuNoiseEntries: Set<String> = [
    "升级订阅以继续",
    "upgrade to continue",
    "upgrade",
    "升级",
    "more models",
    "更多模型",
    "legacy models",
    "旧版模型",
    "模型",
    "models",
    "choose model",
    "选择模型",
  ]

  private static let monthMap: [String: Int] = [
    "jan": 1, "january": 1,
    "feb": 2, "february": 2,
    "mar": 3, "march": 3,
    "apr": 4, "april": 4,
    "may": 5,
    "jun": 6, "june": 6,
    "jul": 7, "july": 7,
    "aug": 8, "august": 8,
    "sep": 9, "sept": 9, "september": 9,
    "oct": 10, "october": 10,
    "nov": 11, "november": 11,
    "dec": 12, "december": 12,
  ]

  // MARK: - Regexes

  private static let cnDateTimeRegex = try! NSRegularExpression(
    pattern: #"(?:(\d{4})\s*年\s*)?(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]\s*(上午|下午|凌晨|晚上)?\s*(\d{1,2})\s*[:：]\s*(\d{2})"#,
    options: []
  )

  private static let cnRelativeDayTimeRegex = try! NSRegularExpression(
    pattern: #"(今天|明天|后天|後天|今晚)\s*(上午|下午|凌晨|晚上)?\s*(\d{1,2})\s*[:：]\s*(\d{2})"#,
    options: []
  )

  private static let cnTimeResetRegex = try! NSRegularExpression(
    pattern: #"(?:将于|將在|将在|于|於)\s*(上午|下午|凌晨|晚上)?\s*(\d{1,2})\s*[:：]\s*(\d{2})\s*(?:恢复|恢復|重置)"#,
    options: []
  )

  private static let cnDurationRegex = try! NSRegularExpression(
    pattern: #"(?:(\d+)\s*(?:小时|小時))?\s*(?:(\d+)\s*(?:分钟|分鐘))?\s*(?:后|後)\s*(?:恢复|恢復|重置|重试|重試)"#,
    options: []
  )

  private static let isoTimestampRegex = try! NSRegularExpression(
    pattern: #"\b(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2})?(?:Z|[+-]\d{2}:\d{2}))\b"#,
    options: []
  )

  private static let enMonthDayTimeRegex = try! NSRegularExpression(
    pattern: #"\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s*(\d{4}))?(?:\s*(?:,|at|@)?\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm)?)?\b"#,
    options: [.caseInsensitive]
  )

  private static let enResetClockRegex = try! NSRegularExpression(
    pattern: #"(?:resets?|resetting|available|try again|until|after)\s+(?:(today|tomorrow)\s+)?(?:at\s+|after\s+|on\s+)?(\d{1,2}):(\d{2})\s*(am|pm)?\b"#,
    options: [.caseInsensitive]
  )

  private static let enDurationRegex = try! NSRegularExpression(
    pattern: #"(?:resets?|try again|available|wait)\s+in\s+(?:(\d+)\s*(?:hours?|hrs?|h))?(?:\s*(?:and|,)?\s*(\d+)\s*(?:minutes?|mins?|m))?"#,
    options: [.caseInsensitive]
  )

  // MARK: - Public Banner APIs

  public static func looksLikeQuotaBanner(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    let lower = trimmed.lowercased()
    if upgradePatterns.contains(where: { lower.contains($0) }) {
      return true
    }
    if exhaustedPatterns.contains(where: { lower.contains($0) }) {
      return true
    }
    return false
  }

  public static func parseQuotaBanner(
    _ text: String,
    referenceDate: Date = Date(),
    timeZone: TimeZone = .current
  ) -> QuotaBannerParseResult {
    parseQuotaBanner(texts: [text], referenceDate: referenceDate, timeZone: timeZone)
  }

  public static func parseQuotaBanner(
    texts: [String],
    referenceDate: Date = Date(),
    timeZone: TimeZone = .current
  ) -> QuotaBannerParseResult {
    var upgradeRequired = false
    var exhausted = false
    var matchedBanners: [String] = []
    var resetRaw: String?
    var resetISO: String?

    for raw in texts {
      let cleaned = normalizeWhitespace(raw)
      guard !cleaned.isEmpty else { continue }
      let lower = cleaned.lowercased()

      let isUpgrade = upgradePatterns.contains { lower.contains($0) }
      let isExhausted = exhaustedPatterns.contains { lower.contains($0) }

      if isUpgrade {
        upgradeRequired = true
        exhausted = true
      }
      if isExhausted {
        exhausted = true
      }

      if isUpgrade || isExhausted {
        if !matchedBanners.contains(cleaned) {
          matchedBanners.append(cleaned)
        }
        if resetRaw == nil {
          let extracted = extractResetTime(from: cleaned, referenceDate: referenceDate, timeZone: timeZone)
          if extracted.raw != nil {
            resetRaw = extracted.raw
            resetISO = extracted.iso
          }
        }
      }
    }

    // If reset time wasn't inside the matched banner fragment itself, check adjacent short fragments
    // that explicitly mention recovery/reset (e.g. split across sibling AXStaticText nodes).
    if exhausted && resetRaw == nil {
      for raw in texts {
        let cleaned = normalizeWhitespace(raw)
        let lower = cleaned.lowercased()
        guard lower.contains("恢复") || lower.contains("恢復") || lower.contains("重置")
          || lower.contains("reset") || lower.contains("until") || lower.contains("try again")
        else { continue }
        let extracted = extractResetTime(from: cleaned, referenceDate: referenceDate, timeZone: timeZone)
        if extracted.raw != nil {
          resetRaw = extracted.raw
          resetISO = extracted.iso
          if !matchedBanners.contains(cleaned) {
            matchedBanners.append(cleaned)
          }
          break
        }
      }
    }

    let bannerText: String? = matchedBanners.isEmpty ? nil : matchedBanners.joined(separator: " | ")
    return QuotaBannerParseResult(
      exhausted: exhausted,
      upgradeRequired: upgradeRequired,
      bannerText: bannerText,
      resetAtRaw: resetRaw,
      resetAtISO: resetISO
    )
  }

  // MARK: - Public Model Menu Parsing

  public static func parseModelMenuEntries(_ lines: [String]) -> [ModelEntry] {
    let inputs = lines.map { ModelMenuItemInput(title: $0) }
    return parseModelMenuItems(inputs)
  }

  public static func parseModelMenuItems(_ items: [ModelMenuItemInput]) -> [ModelEntry] {
    var entries: [ModelEntry] = []
    var seenSlugs: Set<String> = []

    for item in items {
      guard let parsed = parseSingleModelMenuItem(item) else { continue }
      if seenSlugs.insert(parsed.slug).inserted {
        entries.append(parsed)
      } else if let idx = entries.firstIndex(where: { $0.slug == parsed.slug }) {
        // Merge stronger signals (e.g. locked or active) if duplicate entry appeared.
        let existing = entries[idx]
        let mergedState: ModelLockState =
          (existing.state == .locked || parsed.state == .locked)
          ? .locked
          : (existing.state == .available || parsed.state == .available ? .available : .unknown)
        let mergedActive = (mergedState != .locked) && (existing.isActive || parsed.isActive)
        entries[idx] = ModelEntry(
          name: existing.name,
          slug: existing.slug,
          state: mergedState,
          isActive: mergedActive
        )
      }
    }

    return entries
  }

  public static func buildQuotaSnapshot(
    texts: [String],
    menuItems: [ModelMenuItemInput] = [],
    activeModelHint: String? = nil,
    sourceMode: DotMode? = nil,
    capturedAt: Double = Date().timeIntervalSince1970,
    referenceDate: Date = Date(),
    timeZone: TimeZone = .current
  ) -> QuotaSnapshot {
    let banner = parseQuotaBanner(texts: texts, referenceDate: referenceDate, timeZone: timeZone)

    var models = parseModelMenuItems(menuItems)
    if models.isEmpty {
      // Fall back to parsing explicit model-badge lines (containing ✓ or 🔒) from texts.
      let candidateLines = texts.filter { line in
        line.contains("✓") || line.contains("✔") || line.contains("🔒") || line.contains("🔐")
      }
      if !candidateLines.isEmpty {
        models = parseModelMenuEntries(candidateLines)
      }
    }

    let allLocked = !models.isEmpty && models.allSatisfy { $0.state == .locked }
    let exhausted = banner.exhausted || banner.upgradeRequired || allLocked

    let resolvedActive: String? = {
      if let activeEntry = models.first(where: { $0.isActive }) {
        return activeEntry.name
      }
      if let hint = activeModelHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
        return cleanModelDisplayName(hint)
      }
      return nil
    }()

    return QuotaSnapshot(
      exhausted: exhausted,
      bannerText: banner.bannerText,
      resetAtRaw: banner.resetAtRaw,
      resetAtISO: banner.resetAtISO,
      upgradeRequired: banner.upgradeRequired,
      activeModel: resolvedActive,
      models: models,
      capturedAt: capturedAt,
      sourceMode: sourceMode
    )
  }

  // MARK: - Model Canonicalization & Downgrade Detection

  public static func canonicalModelSlug(_ raw: String?) -> String {
    guard let raw else { return "" }
    let cleaned = cleanModelDisplayName(raw)
    var slug = normalizeModelSlug(cleaned)
    guard !slug.isEmpty else { return "" }

    // Normalize common compact forms without hyphens (e.g. "gpt6.3-astra" -> "gpt-6.3-astra").
    if slug.hasPrefix("gpt") && !slug.hasPrefix("gpt-") {
      let rest = slug.dropFirst(3)
      if let first = rest.first, first.isNumber {
        slug = "gpt-\(rest)"
      }
    }
    if slug.hasPrefix("chatgpt-") {
      slug = String(slug.dropFirst("chatgpt-".count))
    }

    // Reorder reversed variant-first aliases like "astra-6.2" / "astra6.2" -> "gpt-6.2-astra".
    let reversedAliasMap: [(prefix: String, family: String)] = [
      ("astra-", "astra"),
      ("astra", "astra"),
      ("sol-", "sol"),
      ("sol", "sol"),
      ("terra-", "terra"),
      ("terra", "terra"),
    ]
    for item in reversedAliasMap where slug.hasPrefix(item.prefix) {
      let tail = String(slug.dropFirst(item.prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
      if let first = tail.first, first.isNumber {
        slug = "gpt-\(tail)-\(item.family)"
        break
      }
    }

    // Common Gemini/ChatGPT aliases.
    switch slug {
    case "4-carbon", "gemini-4-carbon", "gemini-carbon":
      return "carbon"
    case "4-neon", "gemini-4-neon", "gemini-neon":
      return "neon"
    case "4-hydrogen", "gemini-4-hydrogen", "gemini-hydrogen":
      return "hydrogen"
    case "6.2-sol", "6.2-sol-instant", "sol-6.2", "sol-instant", "gpt-6.2-sol-instant",
      "gpt-6.2-instant":
      return "gpt-6.2-sol"
    case "auto", "default", "automatic":
      return "auto"
    default:
      return slug
    }
  }

  /// Identifies ChatGPT's unlocked free-tier fast-lane model (`GPT-6.2 Sol` / `Instant`).
  public static func isFreeTierInstantSlug(_ raw: String?) -> Bool {
    let slug = canonicalModelSlug(raw)
    guard !slug.isEmpty else { return false }
    switch slug {
    case "gpt-6.2-sol", "sol", "instant":
      return true
    default:
      return false
    }
  }

  public static func detectModelDowngrade(
    requested: String?,
    actual: String?
  ) -> (downgraded: Bool, reason: String?, errorCode: String?) {
    guard let reqRaw = requested?.trimmingCharacters(in: .whitespacesAndNewlines), !reqRaw.isEmpty,
      let actRaw = actual?.trimmingCharacters(in: .whitespacesAndNewlines), !actRaw.isEmpty
    else {
      return (false, nil, nil)
    }

    let reqSlug = canonicalModelSlug(reqRaw)
    let actSlug = canonicalModelSlug(actRaw)

    if reqSlug.isEmpty || actSlug.isEmpty || reqSlug == "auto" {
      return (false, nil, nil)
    }

    if reqSlug == actSlug {
      return (false, nil, nil)
    }

    // ChatGPT's composer pill displays "Instant" when GPT-6.2 Sol is active.
    // Explicitly requesting GPT-6.2 Sol / Sol / Instant and observing Instant / GPT-6.2 Sol
    // is NOT a downgrade — whereas requesting GPT-6.3 Astra / GPT-6.1 Terra and getting
    // Instant MUST still be flagged as MODEL_DOWNGRADED.
    if isFreeTierInstantSlug(reqSlug) && isFreeTierInstantSlug(actSlug) {
      return (false, nil, nil)
    }

    // Allow an unversioned family shorthand (no digits) such as "sol" or "astra"
    // to match a versioned concrete model of that exact family (e.g. "gpt-6.2-sol"),
    // while strictly flagging any mismatch in version number or family name.
    let reqHasDigits = reqSlug.contains(where: \.isNumber)
    let actHasDigits = actSlug.contains(where: \.isNumber)
    if !reqHasDigits && actHasDigits {
      let actTokens = Set(actSlug.split(separator: "-").map(String.init))
      if actTokens.contains(reqSlug) {
        return (false, nil, nil)
      }
    }
    if reqHasDigits && !actHasDigits {
      // e.g. requested "gpt-6.3-astra" but got unversioned "instant" -> downgrade!
      // Only match if actual is the exact family suffix AND requested isn't a different family.
      let reqTokens = reqSlug.split(separator: "-").map(String.init)
      if reqTokens.last == actSlug && reqTokens.count >= 2 && !["instant", "mini", "nano", "fast"].contains(actSlug) {
        return (false, nil, nil)
      }
    }

    let reason =
      "Requested model '\(cleanModelDisplayName(reqRaw))' (\(reqSlug)) downgraded/switched to '\(cleanModelDisplayName(actRaw))' (\(actSlug))"
    return (true, reason, modelDowngradedErrorCode)
  }

  // MARK: - Internal Parsing Helpers

  private static func parseSingleModelMenuItem(_ item: ModelMenuItemInput) -> ModelEntry? {
    let rawTitle = normalizeWhitespace(item.title)
    let rawDesc = normalizeWhitespace(item.description)
    let rawValue = normalizeWhitespace(item.value)
    let primary = !rawTitle.isEmpty ? rawTitle : (!rawDesc.isEmpty ? rawDesc : rawValue)
    guard !primary.isEmpty else { return nil }

    let combined = [rawTitle, rawDesc, rawValue].filter { !$0.isEmpty }.joined(separator: " ")
    let combinedLower = combined.lowercased()

    // Extract first line if multi-line menu item ("GPT-6.2 Sol ✓\nFast everyday model").
    let firstLine =
      item.title
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .first(where: { !$0.isEmpty }) ?? primary

    let isLocked =
      !item.enabled
      || lockedKeywords.contains { combinedLower.contains($0) }

    let hasCheckmark =
      activeKeywords.contains { combined.contains($0) }
      || item.selected
      || combinedLower.contains("(active)")
      || combinedLower.contains("(current)")
      || combinedLower.contains("(selected)")
      || combined.contains("已选择")
      || combined.contains("当前使用")

    let displayName = cleanModelDisplayName(firstLine)
    guard !displayName.isEmpty else { return nil }
    let displayLower = displayName.lowercased()
    if menuNoiseEntries.contains(displayLower) || looksLikeQuotaBanner(displayName) {
      return nil
    }

    let slug = canonicalModelSlug(displayName)
    guard !slug.isEmpty else { return nil }

    let state: ModelLockState = isLocked ? .locked : .available
    let isActive = !isLocked && hasCheckmark
    return ModelEntry(name: displayName, slug: slug, state: state, isActive: isActive)
  }

  public static func cleanModelDisplayName(_ raw: String) -> String {
    var s = raw
    // Take first line only if subtitle follows newline.
    if let firstLine = s.components(separatedBy: .newlines).first {
      s = firstLine
    }
    for token in ["✓", "✔", "☑", "🔒", "🔐", "🔓", "•", "·"] {
      s = s.replacingOccurrences(of: token, with: " ")
    }
    // Strip trailing status annotations in parentheses.
    let statusSuffixes = [
      "(locked)", "(unavailable)", "(active)", "(current)", "(selected)",
      "（已锁定）", "(已锁定)", "（锁定）", "(锁定)", "（不可用）", "(不可用)",
      "（当前）", "(当前)", "（已选择）", "(已选择)",
    ]
    var trimmed = normalizeWhitespace(s)
    var changed = true
    while changed {
      changed = false
      let lower = trimmed.lowercased()
      for suffix in statusSuffixes where lower.hasSuffix(suffix) {
        trimmed = normalizeWhitespace(String(trimmed.dropLast(suffix.count)))
        changed = true
      }
    }
    // Strip leading "当前模型：" / "Model:" prefixes.
    for prefix in ["当前模型：", "当前模型:", "模型：", "模型:", "model:", "current model:"] {
      if trimmed.lowercased().hasPrefix(prefix) {
        trimmed = normalizeWhitespace(String(trimmed.dropFirst(prefix.count)))
      }
    }
    return trimmed
  }

  private static func normalizeWhitespace(_ raw: String) -> String {
    raw
      .components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  // MARK: - Reset Time Extraction

  private static func extractResetTime(
    from text: String,
    referenceDate: Date,
    timeZone: TimeZone
  ) -> (raw: String?, iso: String?) {
    let nsRange = NSRange(text.startIndex..., in: text)

    // 0. Direct ISO timestamp
    if let match = isoTimestampRegex.firstMatch(in: text, options: [], range: nsRange),
      let r = Range(match.range(at: 1), in: text)
    {
      let raw = String(text[r])
      return (raw, raw)
    }

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let refComponents = calendar.dateComponents([.year, .month, .day], from: referenceDate)

    // 1. Chinese explicit month/day + time: e.g. "12月27日 8:12" or "2026年12月27日 08:12"
    if let match = cnDateTimeRegex.firstMatch(in: text, options: [], range: nsRange),
      let fullRange = Range(match.range, in: text),
      let monthStr = capture(match, 2, in: text),
      let dayStr = capture(match, 3, in: text),
      let hourStr = capture(match, 5, in: text),
      let minStr = capture(match, 6, in: text),
      let month = Int(monthStr),
      let day = Int(dayStr),
      var hour = Int(hourStr),
      let minute = Int(minStr)
    {
      let raw = normalizeWhitespace(String(text[fullRange]))
      let period = capture(match, 4, in: text)
      hour = applyChineseMeridiem(hour: hour, period: period)
      let explicitYear = capture(match, 1, in: text).flatMap(Int.init)
      let iso = formatBestEffortISO(
        year: explicitYear,
        month: month,
        day: day,
        hour: hour,
        minute: minute,
        referenceDate: referenceDate,
        calendar: calendar,
        timeZone: timeZone
      )
      return (raw, iso)
    }

    // 2. Chinese relative day + time: e.g. "明天 8:12" / "今天下午 3:30"
    if let match = cnRelativeDayTimeRegex.firstMatch(in: text, options: [], range: nsRange),
      let fullRange = Range(match.range, in: text),
      let dayWord = capture(match, 1, in: text),
      let hourStr = capture(match, 3, in: text),
      let minStr = capture(match, 4, in: text),
      var hour = Int(hourStr),
      let minute = Int(minStr)
    {
      let raw = normalizeWhitespace(String(text[fullRange]))
      let period = capture(match, 2, in: text) ?? (dayWord == "今晚" ? "晚上" : nil)
      hour = applyChineseMeridiem(hour: hour, period: period)
      let offsetDays: Int = {
        switch dayWord {
        case "明天": return 1
        case "后天", "後天": return 2
        default: return 0
        }
      }()
      let baseDate = calendar.date(byAdding: .day, value: offsetDays, to: referenceDate) ?? referenceDate
      let comps = calendar.dateComponents([.year, .month, .day], from: baseDate)
      let iso = formatExactISO(
        year: comps.year ?? refComponents.year ?? 2026,
        month: comps.month ?? 1,
        day: comps.day ?? 1,
        hour: hour,
        minute: minute,
        calendar: calendar,
        timeZone: timeZone
      )
      return (raw, iso)
    }

    // 3. Chinese time-only before 恢复/重置: e.g. "将于 8:12 恢复"
    if let match = cnTimeResetRegex.firstMatch(in: text, options: [], range: nsRange),
      let fullRange = Range(match.range, in: text),
      let hourStr = capture(match, 2, in: text),
      let minStr = capture(match, 3, in: text),
      var hour = Int(hourStr),
      let minute = Int(minStr)
    {
      let raw = normalizeWhitespace(String(text[fullRange]))
      hour = applyChineseMeridiem(hour: hour, period: capture(match, 1, in: text))
      let iso = formatNextClockISO(
        hour: hour,
        minute: minute,
        dayOffset: nil,
        referenceDate: referenceDate,
        calendar: calendar,
        timeZone: timeZone
      )
      return (raw, iso)
    }

    // 4. English Month Day [Year] [at] HH[:MM] [AM/PM]: e.g. "Dec 27 at 8:12 AM"
    if let match = enMonthDayTimeRegex.firstMatch(in: text, options: [], range: nsRange),
      let fullRange = Range(match.range, in: text),
      let monthToken = capture(match, 1, in: text)?.lowercased(),
      let month = monthMap[monthToken],
      let dayStr = capture(match, 2, in: text),
      let day = Int(dayStr)
    {
      let raw = normalizeWhitespace(String(text[fullRange]))
      let explicitYear = capture(match, 3, in: text).flatMap(Int.init)
      var hour = capture(match, 4, in: text).flatMap(Int.init) ?? 0
      let minute = capture(match, 5, in: text).flatMap(Int.init) ?? 0
      let meridiem = capture(match, 6, in: text)?.lowercased()
      hour = applyEnglishMeridiem(hour: hour, meridiem: meridiem)
      let iso = formatBestEffortISO(
        year: explicitYear,
        month: month,
        day: day,
        hour: hour,
        minute: minute,
        referenceDate: referenceDate,
        calendar: calendar,
        timeZone: timeZone
      )
      return (raw, iso)
    }

    // 5. English clock reset: e.g. "resets at 8:12 PM" / "try again after 14:30" / "resets tomorrow at 9:00 AM"
    if let match = enResetClockRegex.firstMatch(in: text, options: [], range: nsRange),
      let fullRange = Range(match.range, in: text),
      let hourStr = capture(match, 2, in: text),
      let minStr = capture(match, 3, in: text),
      var hour = Int(hourStr),
      let minute = Int(minStr)
    {
      let raw = normalizeWhitespace(String(text[fullRange]))
      let relDay = capture(match, 1, in: text)?.lowercased()
      let meridiem = capture(match, 4, in: text)?.lowercased()
      hour = applyEnglishMeridiem(hour: hour, meridiem: meridiem)
      let offset: Int? = relDay == "tomorrow" ? 1 : (relDay == "today" ? 0 : nil)
      let iso = formatNextClockISO(
        hour: hour,
        minute: minute,
        dayOffset: offset,
        referenceDate: referenceDate,
        calendar: calendar,
        timeZone: timeZone
      )
      return (raw, iso)
    }

    // 6. Chinese duration: e.g. "2小时30分钟后恢复"
    if let match = cnDurationRegex.firstMatch(in: text, options: [], range: nsRange),
      let fullRange = Range(match.range, in: text)
    {
      let hours = capture(match, 1, in: text).flatMap(Int.init) ?? 0
      let mins = capture(match, 2, in: text).flatMap(Int.init) ?? 0
      if hours > 0 || mins > 0 {
        let raw = normalizeWhitespace(String(text[fullRange]))
        let target = referenceDate.addingTimeInterval(TimeInterval(hours * 3600 + mins * 60))
        return (raw, formatISO(target, timeZone: timeZone))
      }
    }

    // 7. English duration: e.g. "resets in 2 hours 30 minutes" / "try again in 45 minutes"
    if let match = enDurationRegex.firstMatch(in: text, options: [], range: nsRange),
      let fullRange = Range(match.range, in: text)
    {
      let hours = capture(match, 1, in: text).flatMap(Int.init) ?? 0
      let mins = capture(match, 2, in: text).flatMap(Int.init) ?? 0
      if hours > 0 || mins > 0 {
        let raw = normalizeWhitespace(String(text[fullRange]))
        let target = referenceDate.addingTimeInterval(TimeInterval(hours * 3600 + mins * 60))
        return (raw, formatISO(target, timeZone: timeZone))
      }
    }

    return (nil, nil)
  }

  private static func capture(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> String? {
    guard index < match.numberOfRanges else { return nil }
    let r = match.range(at: index)
    guard r.location != NSNotFound, let swiftRange = Range(r, in: text) else { return nil }
    return String(text[swiftRange])
  }

  private static func applyChineseMeridiem(hour: Int, period: String?) -> Int {
    guard let period else { return hour }
    switch period {
    case "下午", "晚上":
      return hour < 12 ? hour + 12 : hour
    case "凌晨":
      return hour == 12 ? 0 : hour
    default:
      return hour
    }
  }

  private static func applyEnglishMeridiem(hour: Int, meridiem: String?) -> Int {
    guard let meridiem else { return hour }
    if meridiem == "pm" && hour < 12 {
      return hour + 12
    }
    if meridiem == "am" && hour == 12 {
      return 0
    }
    return hour
  }

  private static func formatBestEffortISO(
    year explicitYear: Int?,
    month: Int,
    day: Int,
    hour: Int,
    minute: Int,
    referenceDate: Date,
    calendar: Calendar,
    timeZone: TimeZone
  ) -> String? {
    let refYear = calendar.component(.year, from: referenceDate)
    var candidateYear = explicitYear ?? refYear
    var comps = DateComponents()
    comps.timeZone = timeZone
    comps.year = candidateYear
    comps.month = month
    comps.day = day
    comps.hour = hour
    comps.minute = minute
    comps.second = 0

    guard var date = calendar.date(from: comps) else { return nil }
    // If year was omitted and the parsed date is more than 180 days before referenceDate
    // (e.g. December banner referring to January), roll forward into next year.
    if explicitYear == nil && date.timeIntervalSince(referenceDate) < -180 * 86400 {
      candidateYear += 1
      comps.year = candidateYear
      if let nextYearDate = calendar.date(from: comps) {
        date = nextYearDate
      }
    }
    return formatISO(date, timeZone: timeZone)
  }

  private static func formatExactISO(
    year: Int,
    month: Int,
    day: Int,
    hour: Int,
    minute: Int,
    calendar: Calendar,
    timeZone: TimeZone
  ) -> String? {
    var comps = DateComponents()
    comps.timeZone = timeZone
    comps.year = year
    comps.month = month
    comps.day = day
    comps.hour = hour
    comps.minute = minute
    comps.second = 0
    guard let date = calendar.date(from: comps) else { return nil }
    return formatISO(date, timeZone: timeZone)
  }

  private static func formatNextClockISO(
    hour: Int,
    minute: Int,
    dayOffset: Int?,
    referenceDate: Date,
    calendar: Calendar,
    timeZone: TimeZone
  ) -> String? {
    let base = dayOffset.flatMap { calendar.date(byAdding: .day, value: $0, to: referenceDate) } ?? referenceDate
    var comps = calendar.dateComponents([.year, .month, .day], from: base)
    comps.timeZone = timeZone
    comps.hour = hour
    comps.minute = minute
    comps.second = 0
    guard var date = calendar.date(from: comps) else { return nil }
    if dayOffset == nil && date < referenceDate {
      if let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) {
        date = tomorrow
      }
    }
    return formatISO(date, timeZone: timeZone)
  }

  private static func formatISO(_ date: Date, timeZone: TimeZone) -> String {
    let fmt = ISO8601DateFormatter()
    fmt.timeZone = timeZone
    fmt.formatOptions = [.withInternetDateTime]
    return fmt.string(from: date)
  }
}
