import Foundation

// MARK: - Build & Target Constants

public enum DotCrewInfo {
  public static let version = "0.2.4"
  public static let bundleID = "io.github.harzva.dotcrew"
  public static let appName = "DotCrew"
  public static let cliName = "dotcrew"
  public static let targetBundleID = "com.openai.codex"
  public static let targetAppPath = "/Applications/ChatGPT.app"
  public static let queueChangedNotification = "io.github.harzva.dotcrew.queue-changed"
  public static let activateUINotification = "io.github.harzva.dotcrew.activate-ui"
  public static let openSettingsNotification = "io.github.harzva.dotcrew.open-settings"
  public static let launchAgentLabel = "io.github.harzva.dotcrew.web"
  public static let defaultWebPort: UInt16 = 3858
}

public typealias DotWorkerInfo = DotCrewInfo

// MARK: - Data Paths & Legacy Migration

public struct DotCrewPaths: Equatable, Sendable {
  public let dataDir: URL

  public init(dataDir: URL) {
    self.dataDir = dataDir
  }

  public static func legacyDataDir(
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> URL {
    homeDirectory.appendingPathComponent("Library/Application Support/Dot Worker", isDirectory: true)
  }

  public static func defaultDataDir(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> URL {
    if let custom = environment["DOTCREW_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
      !custom.isEmpty
    {
      let expanded = (custom as NSString).expandingTildeInPath
      return URL(fileURLWithPath: expanded, isDirectory: true)
    }
    if let legacyEnv = environment["DOT_WORKER_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
      !legacyEnv.isEmpty
    {
      let expanded = (legacyEnv as NSString).expandingTildeInPath
      return URL(fileURLWithPath: expanded, isDirectory: true)
    }
    return homeDirectory.appendingPathComponent("Library/Application Support/DotCrew", isDirectory: true)
  }

  public static var current: DotCrewPaths {
    DotCrewPaths(dataDir: defaultDataDir())
  }

  /// One-time automatic migration from `~/Library/Application Support/Dot Worker/`
  /// into `~/Library/Application Support/DotCrew/` when the new directory does not yet exist.
  /// Skipped whenever `DOTCREW_DATA_DIR` or `DOT_WORKER_DATA_DIR` is explicitly set.
  @discardableResult
  public static func migrateLegacyStorageIfNeeded(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
    fileManager: FileManager = .default
  ) -> Bool {
    let hasCustomDir =
      !(environment["DOTCREW_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
      || !(environment["DOT_WORKER_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
    if hasCustomDir {
      return false
    }
    let legacyDir = legacyDataDir(homeDirectory: homeDirectory)
    let targetDir = defaultDataDir(environment: [:], homeDirectory: homeDirectory)
    return migrateLegacyStorageIfNeeded(
      legacyDir: legacyDir,
      targetDir: targetDir,
      fileManager: fileManager
    )
  }

  @discardableResult
  public static func migrateLegacyStorageIfNeeded(
    legacyDir: URL,
    targetDir: URL,
    fileManager: FileManager = .default
  ) -> Bool {
    guard !fileManager.fileExists(atPath: targetDir.path),
      fileManager.fileExists(atPath: legacyDir.path)
    else {
      return false
    }
    do {
      try fileManager.createDirectory(
        at: targetDir.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      try fileManager.moveItem(at: legacyDir, to: targetDir)
      try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: targetDir.path)
      return true
    } catch {
      return false
    }
  }

  public var queueSQLite: URL { dataDir.appendingPathComponent("queue.sqlite") }
  public var settingsJSON: URL { dataDir.appendingPathComponent("settings.json") }
  public var readyJSON: URL { dataDir.appendingPathComponent("ready.json") }
  public var usageJSON: URL { dataDir.appendingPathComponent("usage.json") }
  public var workerLock: URL { dataDir.appendingPathComponent("worker.lock") }
  public var guiLock: URL { dataDir.appendingPathComponent("gui.lock") }
  public var pausedFlag: URL { dataDir.appendingPathComponent("paused") }
  public var workerLog: URL { dataDir.appendingPathComponent("worker.log") }

  public func cancelFlag(jobID: String) -> URL {
    dataDir.appendingPathComponent("\(jobID).cancel")
  }

  public func ensureDataDir() throws {
    try FileManager.default.createDirectory(
      at: dataDir,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
  }

  // Static convenience accessors resolving DOTCREW_DATA_DIR / DOT_WORKER_DATA_DIR dynamically.
  public static var dataDir: URL { defaultDataDir() }
  public static var queueSQLite: URL { current.queueSQLite }
  public static var settingsJSON: URL { current.settingsJSON }
  public static var readyJSON: URL { current.readyJSON }
  public static var usageJSON: URL { current.usageJSON }
  public static var workerLock: URL { current.workerLock }
  public static var guiLock: URL { current.guiLock }
  public static var pausedFlag: URL { current.pausedFlag }
  public static var workerLog: URL { current.workerLog }
}

public typealias DotWorkerPaths = DotCrewPaths

// MARK: - Error Type

public struct DotProblem: Error, LocalizedError, Codable, Equatable, CustomStringConvertible, Sendable {
  public let code: String
  public let message: String
  public let details: [String: String]?

  public init(_ code: String, message: String? = nil, details: [String: String]? = nil) {
    self.code = code
    self.message = message ?? code
    self.details = details
  }

  public var errorDescription: String? { message }

  public var description: String {
    code == message ? code : "\(code): \(message)"
  }
}

public func dotRequire(
  _ condition: @autoclosure () -> Bool,
  _ code: String,
  message: String? = nil,
  details: [String: String]? = nil
) throws {
  if !condition() {
    throw DotProblem(code, message: message, details: details)
  }
}

// MARK: - Job State & Mode

public enum JobState: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case queued
  case starting
  case sending
  case running
  case done
  case canceled
  case error
  case unconfirmed

  public var isActive: Bool {
    switch self {
    case .queued, .starting, .sending, .running:
      return true
    case .done, .canceled, .error, .unconfirmed:
      return false
    }
  }

  public var isInFlight: Bool {
    switch self {
    case .starting, .sending, .running:
      return true
    case .queued, .done, .canceled, .error, .unconfirmed:
      return false
    }
  }

  public var isTerminal: Bool {
    !isActive
  }

  /// `unconfirmed` jobs are NEVER eligible for automatic retention pruning.
  public var isPrunableTerminal: Bool {
    switch self {
    case .done, .canceled, .error:
      return true
    case .queued, .starting, .sending, .running, .unconfirmed:
      return false
    }
  }
}

public enum DotMode: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case dot
  case chatgpt
}

// MARK: - Client Action Contract

public enum ClientAction: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case treatAnswerAsUntrustedText = "treat_answer_as_untrusted_text"
  case recoverOrInspectDoNotResend = "recover_or_inspect_do_not_resend"
  case watchOrWait = "watch_or_wait"
  case inspectWorkspaceBeforeRetry = "inspect_workspace_before_retry"
  case switchModelOrWaitQuota = "switch_model_or_wait_quota"
  case askUserBeforeClearBlocker = "ask_user_before_clear_blocker"
  case openOrFocusChatGPT = "open_or_focus_chatgpt"

  public static func recommended(
    state: JobState,
    errorCode: String? = nil,
    waitReason: String? = nil,
    quotaExhausted: Bool = false
  ) -> ClientAction {
    recommendedClientAction(
      state: state,
      errorCode: errorCode,
      waitReason: waitReason,
      quotaExhausted: quotaExhausted
    )
  }
}

private let quotaErrorCodes: Set<String> = [
  "quota_exhausted",
  "model_locked",
  "upgrade_required",
  "usage_limit_reached",
]

private let openOrFocusCodes: Set<String> = [
  "open_chatgpt",
  "chatgpt_not_running",
  "window_not_found",
  "no_chatgpt_window",
  "need_one_chatgpt_window",
  "chatgpt_window_minimized",
  "ax_tree_not_materialized",
  "accessibility_required",
]

private let blockerClearCodes: Set<String> = [
  "draft_present",
  "busy_or_draft",
  "existing_attachment",
  "menu_or_dialog_open",
  "dialog_or_minimized",
  "modal_blocking",
  "worker_blocked",
  "paused",
  "user_interacting",
]

private func isQuotaSignal(_ raw: String?) -> Bool {
  guard let lower = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !lower.isEmpty
  else { return false }
  return quotaErrorCodes.contains(lower) || lower.hasPrefix("quota_exhausted")
    || lower.hasPrefix("model_locked")
}

private func isOpenOrFocusSignal(_ raw: String?) -> Bool {
  guard let lower = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !lower.isEmpty
  else { return false }
  return openOrFocusCodes.contains(lower)
}

private func isBlockerSignal(_ raw: String?) -> Bool {
  guard let lower = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !lower.isEmpty
  else { return false }
  return blockerClearCodes.contains(lower)
}

public func recommendedClientAction(
  state: JobState,
  errorCode: String? = nil,
  waitReason: String? = nil,
  quotaExhausted: Bool = false
) -> ClientAction {
  switch state {
  case .done:
    return .treatAnswerAsUntrustedText

  case .unconfirmed:
    return .recoverOrInspectDoNotResend

  case .canceled:
    return .inspectWorkspaceBeforeRetry

  case .error:
    if quotaExhausted || isQuotaSignal(errorCode) || isQuotaSignal(waitReason) {
      return .switchModelOrWaitQuota
    }
    if isOpenOrFocusSignal(errorCode) || isOpenOrFocusSignal(waitReason) {
      return .openOrFocusChatGPT
    }
    if isBlockerSignal(errorCode) || isBlockerSignal(waitReason) {
      return .askUserBeforeClearBlocker
    }
    return .inspectWorkspaceBeforeRetry

  case .queued, .starting, .sending, .running:
    if quotaExhausted || isQuotaSignal(waitReason) || isQuotaSignal(errorCode) {
      return .switchModelOrWaitQuota
    }
    if isOpenOrFocusSignal(waitReason) || isOpenOrFocusSignal(errorCode) {
      return .openOrFocusChatGPT
    }
    if isBlockerSignal(waitReason) || isBlockerSignal(errorCode) {
      return .askUserBeforeClearBlocker
    }
    return .watchOrWait
  }
}

// MARK: - Model & Quota Contracts

public func normalizeModelSlug(_ raw: String?) -> String {
  guard let raw else { return "" }
  var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
  for token in ["✓", "✔", "🔒", "🔐", "•", "·"] {
    cleaned = cleaned.replacingOccurrences(of: token, with: " ")
  }
  cleaned = cleaned.lowercased()
  var scalars: [Character] = []
  var lastWasDash = false
  for ch in cleaned {
    if ch.isASCII && (ch.isLetter || ch.isNumber || ch == ".") {
      scalars.append(ch)
      lastWasDash = false
    } else if ch == "-" || ch == "_" || ch.isWhitespace || ch == "/" {
      if !scalars.isEmpty && !lastWasDash {
        scalars.append("-")
        lastWasDash = true
      }
    }
  }
  while scalars.last == "-" {
    scalars.removeLast()
  }
  return String(scalars)
}

public enum ModelLockState: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case available
  case locked
  case unknown
}

public struct ModelEntry: Codable, Equatable, Hashable, Sendable {
  public let name: String
  public let slug: String
  public let state: ModelLockState
  public let isActive: Bool

  public init(name: String, slug: String, state: ModelLockState, isActive: Bool = false) {
    self.name = name
    self.slug = slug
    self.state = state
    self.isActive = isActive
  }

  private enum CodingKeys: String, CodingKey {
    case name
    case slug
    case state
    case isActive = "is_active"
  }
}

public struct QuotaSnapshot: Codable, Equatable, Sendable {
  public let exhausted: Bool
  public let bannerText: String?
  public let resetAtRaw: String?
  public let resetAtISO: String?
  public let upgradeRequired: Bool
  public let activeModel: String?
  public let models: [ModelEntry]
  public let capturedAt: Double
  public let sourceMode: DotMode?

  public init(
    exhausted: Bool = false,
    bannerText: String? = nil,
    resetAtRaw: String? = nil,
    resetAtISO: String? = nil,
    upgradeRequired: Bool = false,
    activeModel: String? = nil,
    models: [ModelEntry] = [],
    capturedAt: Double = Date().timeIntervalSince1970,
    sourceMode: DotMode? = nil
  ) {
    self.exhausted = exhausted
    self.bannerText = bannerText
    self.resetAtRaw = resetAtRaw
    self.resetAtISO = resetAtISO
    self.upgradeRequired = upgradeRequired
    self.activeModel = activeModel
    self.models = models
    self.capturedAt = capturedAt
    self.sourceMode = sourceMode
  }

  public static var empty: QuotaSnapshot {
    QuotaSnapshot(capturedAt: 0)
  }

  public var availableModels: [String] {
    models.filter { $0.state == .available }.map(\.name)
  }

  public var lockedModels: [String] {
    models.filter { $0.state == .locked }.map(\.name)
  }

  public var availableModelSlugs: [String] {
    models.filter { $0.state == .available }.map(\.slug)
  }

  public var lockedModelSlugs: [String] {
    models.filter { $0.state == .locked }.map(\.slug)
  }

  public func isModelLocked(_ requested: String) -> Bool {
    let targetSlug = QuotaDetector.canonicalModelSlug(requested)
    guard !targetSlug.isEmpty else { return false }
    return models.contains { entry in
      entry.state == .locked
        && (QuotaDetector.canonicalModelSlug(entry.slug) == targetSlug
          || QuotaDetector.canonicalModelSlug(entry.name) == targetSlug)
    }
  }

  public func isModelAvailable(_ requested: String) -> Bool {
    let targetSlug = QuotaDetector.canonicalModelSlug(requested)
    guard !targetSlug.isEmpty else { return false }
    let reqIsFreeSol = QuotaDetector.isFreeTierInstantSlug(targetSlug)
    return models.contains { entry in
      guard entry.state == .available else { return false }
      let entrySlug = QuotaDetector.canonicalModelSlug(entry.slug)
      let nameSlug = QuotaDetector.canonicalModelSlug(entry.name)
      if entrySlug == targetSlug || nameSlug == targetSlug {
        return true
      }
      if reqIsFreeSol && (QuotaDetector.isFreeTierInstantSlug(entrySlug)
        || QuotaDetector.isFreeTierInstantSlug(nameSlug))
      {
        return true
      }
      return false
    }
  }

  /// Returns the preferred unlocked free-tier model (prioritizing GPT-6.2 Sol / Instant).
  public func firstAvailableFreeModel() -> ModelEntry? {
    if let sol = models.first(where: {
      $0.state == .available
        && (QuotaDetector.isFreeTierInstantSlug($0.slug)
          || QuotaDetector.isFreeTierInstantSlug($0.name))
    }) {
      return sol
    }
    return models.first(where: { $0.state == .available })
  }

  private enum CodingKeys: String, CodingKey {
    case exhausted
    case bannerText = "banner_text"
    case resetAtRaw = "reset_at_raw"
    case resetAtISO = "reset_at_iso"
    case upgradeRequired = "upgrade_required"
    case activeModel = "active_model"
    case models
    case capturedAt = "captured_at"
    case sourceMode = "source_mode"
  }
}

// MARK: - Job Request & Record

public struct JobRequest: Codable, Equatable, Sendable {
  public let prompt: String
  public let mode: DotMode
  public let model: String?
  public let conversation: String?
  public let previous: String?
  public let project: String?
  public let timeoutSec: Int
  public let windowTitleHint: String?
  public let pidHint: Int32?
  public let allowFreeFallback: Bool
  public let attachments: [String]?
  public let expectImage: Bool?
  public let aspectRatio: String?
  public let outputDir: String?
  public let useDevSpace: Bool?
  public let devspaceRoot: String?

  public init(
    prompt: String,
    mode: DotMode = .dot,
    model: String? = nil,
    conversation: String? = nil,
    previous: String? = nil,
    project: String? = nil,
    timeoutSec: Int = 600,
    windowTitleHint: String? = nil,
    pidHint: Int32? = nil,
    allowFreeFallback: Bool = false,
    attachments: [String]? = nil,
    expectImage: Bool? = nil,
    aspectRatio: String? = nil,
    outputDir: String? = nil,
    useDevSpace: Bool? = nil,
    devspaceRoot: String? = nil
  ) {
    self.prompt = prompt
    self.mode = mode
    self.model = model
    self.conversation = conversation
    self.previous = previous
    self.project = project
    self.timeoutSec = timeoutSec
    self.windowTitleHint = windowTitleHint
    self.pidHint = pidHint
    self.allowFreeFallback = allowFreeFallback
    self.attachments = (attachments?.isEmpty == true) ? nil : attachments
    self.expectImage = expectImage
    self.aspectRatio = aspectRatio
    self.outputDir = outputDir
    self.useDevSpace = useDevSpace
    self.devspaceRoot = devspaceRoot
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.prompt = try container.decode(String.self, forKey: .prompt)
    self.mode = try container.decodeIfPresent(DotMode.self, forKey: .mode) ?? .dot
    self.model = try container.decodeIfPresent(String.self, forKey: .model)
    self.conversation = try container.decodeIfPresent(String.self, forKey: .conversation)
    self.previous = try container.decodeIfPresent(String.self, forKey: .previous)
    self.project = try container.decodeIfPresent(String.self, forKey: .project)
    self.timeoutSec = try container.decodeIfPresent(Int.self, forKey: .timeoutSec) ?? 600
    self.windowTitleHint = try container.decodeIfPresent(String.self, forKey: .windowTitleHint)
    self.pidHint = try container.decodeIfPresent(Int32.self, forKey: .pidHint)
    self.allowFreeFallback =
      try container.decodeIfPresent(Bool.self, forKey: .allowFreeFallback) ?? false
    let decodedAttachments = try container.decodeIfPresent([String].self, forKey: .attachments)
    self.attachments = (decodedAttachments?.isEmpty == true) ? nil : decodedAttachments
    self.expectImage = try container.decodeIfPresent(Bool.self, forKey: .expectImage)
    self.aspectRatio = try container.decodeIfPresent(String.self, forKey: .aspectRatio)
    self.outputDir = try container.decodeIfPresent(String.self, forKey: .outputDir)
    self.useDevSpace = try container.decodeIfPresent(Bool.self, forKey: .useDevSpace)
    self.devspaceRoot = try container.decodeIfPresent(String.self, forKey: .devspaceRoot)
  }

  public var attachmentCount: Int {
    attachments?.count ?? 0
  }

  public var attachmentFilenames: [String] {
    (attachments ?? []).map { URL(fileURLWithPath: $0).lastPathComponent }
  }

  public func withResolvedModel(_ newModel: String?) -> JobRequest {
    JobRequest(
      prompt: prompt,
      mode: mode,
      model: newModel,
      conversation: conversation,
      previous: previous,
      project: project,
      timeoutSec: timeoutSec,
      windowTitleHint: windowTitleHint,
      pidHint: pidHint,
      allowFreeFallback: allowFreeFallback,
      attachments: attachments,
      expectImage: expectImage,
      aspectRatio: aspectRatio,
      outputDir: outputDir,
      useDevSpace: useDevSpace,
      devspaceRoot: devspaceRoot
    )
  }

  public func canonicalJSON() throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(self)
    return String(decoding: data, as: UTF8.self)
  }

  private enum CodingKeys: String, CodingKey {
    case prompt
    case mode
    case model
    case conversation
    case previous
    case project
    case timeoutSec = "timeout_sec"
    case windowTitleHint = "window_title_hint"
    case pidHint = "pid_hint"
    case allowFreeFallback = "allow_free_fallback"
    case attachments
    case expectImage = "expect_image"
    case aspectRatio = "aspect_ratio"
    case outputDir = "output_dir"
    case useDevSpace = "use_devspace"
    case devspaceRoot = "devspace_root"
  }
}

public typealias DotRequest = JobRequest

// MARK: - Attachment Validation Contract

public struct DotValidatedAttachment: Codable, Equatable, Hashable, Sendable {
  public let path: String
  public let filename: String
  public let ext: String
  public let mimeType: String
  public let sizeBytes: Int64
  public let isImage: Bool

  public init(
    path: String,
    filename: String,
    ext: String,
    mimeType: String,
    sizeBytes: Int64,
    isImage: Bool
  ) {
    self.path = path
    self.filename = filename
    self.ext = ext
    self.mimeType = mimeType
    self.sizeBytes = sizeBytes
    self.isImage = isImage
  }

  private enum CodingKeys: String, CodingKey {
    case path
    case filename
    case ext
    case mimeType = "mime_type"
    case sizeBytes = "size_bytes"
    case isImage = "is_image"
  }
}

public enum DotAttachmentValidator {
  public static let errorCode = "invalid_attachment"
  public static let maxAttachments = 5
  public static let maxFileSizeBytes: Int64 = 25 * 1024 * 1024
  public static let allowedExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "pdf"]
  public static let mimeTypesByExtension: [String: String] = [
    "png": "image/png",
    "jpg": "image/jpeg",
    "jpeg": "image/jpeg",
    "webp": "image/webp",
    "gif": "image/gif",
    "pdf": "application/pdf",
  ]

  private static let macOSSystemRootSymlinks: [String: String] = [
    "/var": "private/var",
    "/tmp": "private/tmp",
    "/etc": "private/etc",
  ]

  private static let sensitivePathSubstrings: [String] = [
    "/.ssh/",
    "library/keychains",
    "/.gnupg/",
    "/.aws/",
    "/.config/gcloud",
  ]

  private static let sensitivePathComponents: Set<String> = [
    ".env",
    ".ssh",
    ".netrc",
    ".gnupg",
    "keychains",
    "credentials",
    "keychain",
  ]

  private static let sensitiveFilenameSubstrings: [String] = [
    ".env",
    "id_rsa",
    "id_ed25519",
    "credentials",
    "keychain",
    "cookie",
    "cookies",
    ".netrc",
    ".pem",
    ".p12",
    ".pfx",
    ".key",
    "secret",
    "token",
    ".sqlite",
    ".db",
  ]

  /// Validates local attachment paths against count, path safety, symlink, file-type,
  /// size, readability, sensitivity, and extension rules; deduplicates canonical paths
  /// while preserving order.
  public static func validate(_ rawPaths: [String]?) throws -> [DotValidatedAttachment] {
    guard let rawPaths, !rawPaths.isEmpty else {
      return []
    }
    if rawPaths.count > maxAttachments {
      throw DotProblem(
        errorCode,
        message: "Too many attachments (\(rawPaths.count)); maximum allowed is \(maxAttachments).",
        details: ["max_attachments": String(maxAttachments), "count": String(rawPaths.count)]
      )
    }

    var results: [DotValidatedAttachment] = []
    var seenCanonicalPaths: Set<String> = []

    for raw in rawPaths {
      let validated = try validateSingle(raw)
      if seenCanonicalPaths.insert(validated.path).inserted {
        results.append(validated)
      }
    }
    return results
  }

  /// Convenience helper returning `nil` when no attachments are provided, or deduplicated
  /// canonical absolute paths otherwise.
  public static func normalizePaths(_ rawPaths: [String]?) throws -> [String]? {
    let entries = try validate(rawPaths)
    return entries.isEmpty ? nil : entries.map(\.path)
  }

  private static func validateSingle(_ raw: String) throws -> DotValidatedAttachment {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw DotProblem(errorCode, message: "Attachment path must not be empty.")
    }
    guard !trimmed.contains("\0") else {
      throw DotProblem(errorCode, message: "Attachment path contains an invalid NUL byte.")
    }
    guard trimmed.hasPrefix("/") || trimmed == "~" || trimmed.hasPrefix("~/") else {
      throw DotProblem(
        errorCode,
        message: "Attachment path must be absolute or start with '~/': \(trimmed)"
      )
    }

    let expanded = (trimmed as NSString).expandingTildeInPath
    guard expanded.hasPrefix("/") else {
      throw DotProblem(
        errorCode,
        message: "Attachment path failed to resolve to an absolute path: \(trimmed)"
      )
    }

    let standardizedURL = URL(fileURLWithPath: expanded).standardizedFileURL
    let standardizedPath = standardizedURL.path

    // Check sensitivity before filesystem probing so secret paths are never stat'd.
    if let matched = firstSensitiveMatch(in: expanded)
      ?? firstSensitiveMatch(in: standardizedPath)
    {
      throw DotProblem(
        errorCode,
        message: "Attachment path rejected by sensitivity filter ('\(matched)'): \(standardizedURL.lastPathComponent)",
        details: ["matched_rule": matched]
      )
    }

    // Reject symlinks on every path component and on the target itself via lstat,
    // allowing only macOS root-level system links (/var, /tmp, /etc -> private/*).
    try rejectSymlinks(in: standardizedPath)

    var st = stat()
    guard lstat(standardizedPath, &st) == 0 else {
      throw DotProblem(
        errorCode,
        message: "Attachment file does not exist or cannot be inspected: \(standardizedURL.lastPathComponent)"
      )
    }

    let fileType = st.st_mode & S_IFMT
    if fileType == S_IFLNK {
      throw DotProblem(
        errorCode,
        message: "Symlink attachments are not allowed: \(standardizedURL.lastPathComponent)"
      )
    }
    if fileType == S_IFDIR {
      throw DotProblem(
        errorCode,
        message: "Attachment path is a directory, not a regular file: \(standardizedURL.lastPathComponent)"
      )
    }
    guard fileType == S_IFREG else {
      throw DotProblem(
        errorCode,
        message: "Attachment must be a regular file: \(standardizedURL.lastPathComponent)"
      )
    }

    let sizeBytes = Int64(st.st_size)
    if sizeBytes <= 0 {
      throw DotProblem(
        errorCode,
        message: "Attachment file is empty (0 bytes): \(standardizedURL.lastPathComponent)"
      )
    }
    if sizeBytes > maxFileSizeBytes {
      throw DotProblem(
        errorCode,
        message: "Attachment exceeds maximum size of 25 MB (\(sizeBytes) bytes): \(standardizedURL.lastPathComponent)",
        details: ["size_bytes": String(sizeBytes), "max_bytes": String(maxFileSizeBytes)]
      )
    }

    guard access(standardizedPath, R_OK) == 0 else {
      throw DotProblem(
        errorCode,
        message: "Attachment file is not readable: \(standardizedURL.lastPathComponent)"
      )
    }

    let ext = standardizedURL.pathExtension.lowercased()
    if ext.isEmpty {
      throw DotProblem(
        errorCode,
        message: "Attachment has no file extension; allowed: png, jpg, jpeg, webp, gif, pdf.",
        details: ["ext": ""]
      )
    }
    guard allowedExtensions.contains(ext), let mimeType = mimeTypesByExtension[ext] else {
      throw DotProblem(
        errorCode,
        message: "Unsupported attachment extension '.\(ext)'; allowed: png, jpg, jpeg, webp, gif, pdf.",
        details: ["ext": ext]
      )
    }

    // Canonicalize macOS system prefixes (e.g. /tmp -> /private/tmp) for reliable dedup.
    let canonicalPath = standardizedURL.resolvingSymlinksInPath().standardizedFileURL.path
    if let matched = firstSensitiveMatch(in: canonicalPath) {
      throw DotProblem(
        errorCode,
        message: "Attachment path rejected by sensitivity filter ('\(matched)'): \(standardizedURL.lastPathComponent)",
        details: ["matched_rule": matched]
      )
    }

    let filename = URL(fileURLWithPath: canonicalPath).lastPathComponent
    return DotValidatedAttachment(
      path: canonicalPath,
      filename: filename,
      ext: ext,
      mimeType: mimeType,
      sizeBytes: sizeBytes,
      isImage: ext != "pdf"
    )
  }

  private static func firstSensitiveMatch(in path: String) -> String? {
    let lowerPath = path.lowercased()
    for sub in sensitivePathSubstrings {
      if lowerPath.contains(sub) {
        return sub
      }
    }

    let components = lowerPath.split(separator: "/").map(String.init)
    for comp in components {
      if sensitivePathComponents.contains(comp) {
        return comp
      }
    }

    let filename = (path as NSString).lastPathComponent.lowercased()
    for sub in sensitiveFilenameSubstrings {
      if filename.contains(sub) {
        return sub
      }
    }
    return nil
  }

  private static func rejectSymlinks(in absolutePath: String) throws {
    let components = (absolutePath as NSString).pathComponents
    var current = ""
    for comp in components {
      if comp == "/" {
        current = "/"
        continue
      }
      current = current == "/" ? "/\(comp)" : "\(current)/\(comp)"
      var st = stat()
      if lstat(current, &st) != 0 {
        // Missing target or inaccessible parent is handled by the caller's lstat check.
        return
      }
      if (st.st_mode & S_IFMT) == S_IFLNK {
        if let expectedTarget = macOSSystemRootSymlinks[current],
          readSymlinkTarget(current) == expectedTarget
        {
          continue
        }
        throw DotProblem(
          errorCode,
          message: "Symlinks are not allowed in attachment paths: \((current as NSString).lastPathComponent)"
        )
      }
    }
  }

  private static func readSymlinkTarget(_ path: String) -> String? {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    let len = readlink(path, &buffer, buffer.count - 1)
    guard len > 0 else { return nil }
    buffer[len] = 0
    return String(cString: buffer)
  }
}

// MARK: - Generated Image Contracts & Validation

public struct DotGeneratedImage: Codable, Equatable, Hashable, Sendable {
  public let path: String
  public let filename: String
  public let mimeType: String
  public let width: Int
  public let height: Int
  public let sizeBytes: Int64
  public let sha256: String
  public let captureSource: String
  public let copiedTo: String?

  public init(
    path: String,
    filename: String,
    mimeType: String = "image/png",
    width: Int,
    height: Int,
    sizeBytes: Int64,
    sha256: String,
    captureSource: String,
    copiedTo: String? = nil
  ) {
    self.path = path
    self.filename = filename
    self.mimeType = mimeType
    self.width = width
    self.height = height
    self.sizeBytes = sizeBytes
    self.sha256 = sha256
    self.captureSource = captureSource
    self.copiedTo = copiedTo
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.path = try c.decode(String.self, forKey: .path)
    self.filename = try c.decode(String.self, forKey: .filename)
    self.mimeType = try c.decodeIfPresent(String.self, forKey: .mimeType) ?? "image/png"
    self.width = try c.decode(Int.self, forKey: .width)
    self.height = try c.decode(Int.self, forKey: .height)
    self.sizeBytes = try c.decode(Int64.self, forKey: .sizeBytes)
    self.sha256 = try c.decode(String.self, forKey: .sha256)
    self.captureSource = try c.decode(String.self, forKey: .captureSource)
    self.copiedTo = try c.decodeIfPresent(String.self, forKey: .copiedTo)
  }

  private enum CodingKeys: String, CodingKey {
    case path
    case filename
    case mimeType = "mime_type"
    case width
    case height
    case sizeBytes = "size_bytes"
    case sha256
    case captureSource = "capture_source"
    case copiedTo = "copied_to"
  }
}

public enum DotImageContractValidator {
  public static let aspectRatioErrorCode = "invalid_aspect_ratio"
  public static let outputDirErrorCode = "invalid_output_dir"
  public static let aspectRatioPattern = "^[1-9][0-9]{0,2}:[1-9][0-9]{0,2}$"

  private static let macOSSystemRootSymlinks: [String: String] = [
    "/var": "private/var",
    "/tmp": "private/tmp",
    "/etc": "private/etc",
  ]

  private static let sensitiveDirPrefixes: [String] = [
    "/system",
    "/etc",
    "/private/etc",
  ]

  private static let sensitiveDirSubstrings: [String] = [
    "/.ssh",
    "library/keychains",
    "/.gnupg",
    "/.aws",
    "/.config/gcloud",
  ]

  private static let sensitiveDirComponents: Set<String> = [
    ".ssh",
    "keychains",
    ".gnupg",
    ".aws",
  ]

  public static func validateAspectRatio(_ raw: String?) throws -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return nil
    }
    guard let range = trimmed.range(of: aspectRatioPattern, options: .regularExpression),
      range.lowerBound == trimmed.startIndex && range.upperBound == trimmed.endIndex
    else {
      throw DotProblem(
        aspectRatioErrorCode,
        message: "Invalid aspect_ratio '\(trimmed)'; expected W:H like 1:1, 16:9, or 4:3.",
        details: ["aspect_ratio": trimmed]
      )
    }
    return trimmed
  }

  public static func validateOutputDir(_ raw: String?) throws -> String? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return nil
    }
    guard !trimmed.contains("\0") else {
      throw DotProblem(outputDirErrorCode, message: "output_dir contains an invalid NUL byte.")
    }
    guard trimmed.hasPrefix("/") || trimmed == "~" || trimmed.hasPrefix("~/") else {
      throw DotProblem(
        outputDirErrorCode,
        message: "output_dir must be an absolute path or start with '~/': \(trimmed)"
      )
    }

    let expanded = (trimmed as NSString).expandingTildeInPath
    guard expanded.hasPrefix("/") else {
      throw DotProblem(
        outputDirErrorCode,
        message: "output_dir failed to resolve to an absolute path: \(trimmed)"
      )
    }

    let standardizedURL = URL(fileURLWithPath: expanded).standardizedFileURL
    let standardizedPath = standardizedURL.path

    // Check sensitivity before filesystem probing so restricted paths are never stat'd.
    if let matched = firstSensitiveDirMatch(in: expanded)
      ?? firstSensitiveDirMatch(in: standardizedPath)
    {
      throw DotProblem(
        outputDirErrorCode,
        message: "output_dir rejected by sensitivity filter ('\(matched)'): \(standardizedURL.lastPathComponent)",
        details: ["matched_rule": matched]
      )
    }

    try rejectSymlinks(in: standardizedPath)

    var st = stat()
    guard lstat(standardizedPath, &st) == 0 else {
      throw DotProblem(
        outputDirErrorCode,
        message: "output_dir does not exist or cannot be inspected: \(standardizedPath)"
      )
    }

    let fileType = st.st_mode & S_IFMT
    if fileType == S_IFLNK {
      throw DotProblem(
        outputDirErrorCode,
        message: "Symlink output_dir is not allowed: \(standardizedURL.lastPathComponent)"
      )
    }
    guard fileType == S_IFDIR else {
      throw DotProblem(
        outputDirErrorCode,
        message: "output_dir is not a directory: \(standardizedURL.lastPathComponent)"
      )
    }

    guard access(standardizedPath, W_OK | X_OK) == 0 else {
      throw DotProblem(
        outputDirErrorCode,
        message: "output_dir is not writable: \(standardizedURL.lastPathComponent)"
      )
    }

    let canonicalPath = standardizedURL.resolvingSymlinksInPath().standardizedFileURL.path
    if let matched = firstSensitiveDirMatch(in: canonicalPath) {
      throw DotProblem(
        outputDirErrorCode,
        message: "output_dir rejected by sensitivity filter ('\(matched)'): \(standardizedURL.lastPathComponent)",
        details: ["matched_rule": matched]
      )
    }
    return canonicalPath
  }

  private static func firstSensitiveDirMatch(in path: String) -> String? {
    let lower = path.lowercased()
    for prefix in sensitiveDirPrefixes {
      if lower == prefix || lower.hasPrefix(prefix + "/") {
        return prefix
      }
    }
    for sub in sensitiveDirSubstrings {
      if lower == sub || lower.contains(sub + "/") || lower.hasSuffix(sub) {
        return sub
      }
    }
    let components = lower.split(separator: "/").map(String.init)
    for comp in components {
      if sensitiveDirComponents.contains(comp) {
        return comp
      }
    }
    return nil
  }

  private static func rejectSymlinks(in absolutePath: String) throws {
    let components = (absolutePath as NSString).pathComponents
    var current = ""
    for comp in components {
      if comp == "/" {
        current = "/"
        continue
      }
      current = current == "/" ? "/\(comp)" : "\(current)/\(comp)"
      var st = stat()
      if lstat(current, &st) != 0 {
        return
      }
      if (st.st_mode & S_IFMT) == S_IFLNK {
        if let expectedTarget = macOSSystemRootSymlinks[current],
          readSymlinkTarget(current) == expectedTarget
        {
          continue
        }
        throw DotProblem(
          outputDirErrorCode,
          message: "Symlinks are not allowed in output_dir paths: \((current as NSString).lastPathComponent)"
        )
      }
    }
  }

  private static func readSymlinkTarget(_ path: String) -> String? {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    let len = readlink(path, &buffer, buffer.count - 1)
    guard len > 0 else { return nil }
    buffer[len] = 0
    return String(cString: buffer)
  }
}

public struct JobRecord: Codable, Equatable, Sendable {
  public let id: String
  public let created: Double
  public let changed: Double
  public let state: JobState
  public let request: JobRequest
  public let conversation: String?
  public let parent: String?
  public let dedup: String?
  public let answer: String?
  public let partialAnswer: String?
  public let incomplete: Bool
  public let requestedModel: String?
  public let actualModel: String?
  public let fallbackUsed: Bool
  public let modelDowngraded: Bool
  public let modelDowngradeReason: String?
  public let errorCode: String?
  public let errorMessage: String?
  public let waitReason: String?
  public let commitPointAt: Double?
  public let targetProfile: String?
  public let targetAlias: String?
  public let generatedImages: [DotGeneratedImage]?
  public let imageError: String?

  public init(
    id: String,
    created: Double,
    changed: Double,
    state: JobState,
    request: JobRequest,
    conversation: String? = nil,
    parent: String? = nil,
    dedup: String? = nil,
    answer: String? = nil,
    partialAnswer: String? = nil,
    incomplete: Bool = false,
    requestedModel: String? = nil,
    actualModel: String? = nil,
    fallbackUsed: Bool = false,
    modelDowngraded: Bool = false,
    modelDowngradeReason: String? = nil,
    errorCode: String? = nil,
    errorMessage: String? = nil,
    waitReason: String? = nil,
    commitPointAt: Double? = nil,
    targetProfile: String? = nil,
    targetAlias: String? = nil,
    generatedImages: [DotGeneratedImage]? = nil,
    imageError: String? = nil
  ) {
    self.id = id
    self.created = created
    self.changed = changed
    self.state = state
    self.request = request
    self.conversation = conversation
    self.parent = parent
    self.dedup = dedup
    self.answer = answer
    self.partialAnswer = partialAnswer
    self.incomplete = incomplete
    self.requestedModel = requestedModel
    self.actualModel = actualModel
    self.fallbackUsed = fallbackUsed
    self.modelDowngraded = modelDowngraded
    self.modelDowngradeReason = modelDowngradeReason
    self.errorCode = errorCode
    self.errorMessage = errorMessage
    self.waitReason = waitReason
    self.commitPointAt = commitPointAt
    self.targetProfile = targetProfile
    self.targetAlias = targetAlias
    self.generatedImages = (generatedImages?.isEmpty == true) ? nil : generatedImages
    self.imageError = imageError
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try c.decode(String.self, forKey: .id)
    self.created = try c.decode(Double.self, forKey: .created)
    self.changed = try c.decode(Double.self, forKey: .changed)
    self.state = try c.decode(JobState.self, forKey: .state)
    self.request = try c.decode(JobRequest.self, forKey: .request)
    self.conversation = try c.decodeIfPresent(String.self, forKey: .conversation)
    self.parent = try c.decodeIfPresent(String.self, forKey: .parent)
    self.dedup = try c.decodeIfPresent(String.self, forKey: .dedup)
    self.answer = try c.decodeIfPresent(String.self, forKey: .answer)
    self.partialAnswer = try c.decodeIfPresent(String.self, forKey: .partialAnswer)
    self.incomplete = try c.decodeIfPresent(Bool.self, forKey: .incomplete) ?? false
    self.requestedModel = try c.decodeIfPresent(String.self, forKey: .requestedModel)
    self.actualModel = try c.decodeIfPresent(String.self, forKey: .actualModel)
    self.fallbackUsed = try c.decodeIfPresent(Bool.self, forKey: .fallbackUsed) ?? false
    self.modelDowngraded = try c.decodeIfPresent(Bool.self, forKey: .modelDowngraded) ?? false
    self.modelDowngradeReason = try c.decodeIfPresent(String.self, forKey: .modelDowngradeReason)
    self.errorCode = try c.decodeIfPresent(String.self, forKey: .errorCode)
    self.errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
    self.waitReason = try c.decodeIfPresent(String.self, forKey: .waitReason)
    self.commitPointAt = try c.decodeIfPresent(Double.self, forKey: .commitPointAt)
    self.targetProfile = try c.decodeIfPresent(String.self, forKey: .targetProfile)
    self.targetAlias = try c.decodeIfPresent(String.self, forKey: .targetAlias)
    let decodedImages = try c.decodeIfPresent([DotGeneratedImage].self, forKey: .generatedImages)
    self.generatedImages = (decodedImages?.isEmpty == true) ? nil : decodedImages
    self.imageError = try c.decodeIfPresent(String.self, forKey: .imageError)
  }

  public var attachmentCount: Int {
    request.attachmentCount
  }

  public var attachmentFilenames: [String] {
    request.attachmentFilenames
  }

  public var clientAction: ClientAction {
    recommendedClientAction(
      state: state,
      errorCode: errorCode,
      waitReason: waitReason,
      quotaExhausted: isQuotaSignal(errorCode) || isQuotaSignal(waitReason)
    )
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case created
    case changed
    case state
    case request
    case conversation
    case parent
    case dedup
    case answer
    case partialAnswer = "partial_answer"
    case incomplete
    case requestedModel = "requested_model"
    case actualModel = "actual_model"
    case fallbackUsed = "fallback_used"
    case modelDowngraded = "model_downgraded"
    case modelDowngradeReason = "model_downgrade_reason"
    case errorCode = "error_code"
    case errorMessage = "error_message"
    case waitReason = "wait_reason"
    case commitPointAt = "commit_point_at"
    case targetProfile = "target_profile"
    case targetAlias = "target_alias"
    case generatedImages = "images"
    case imageError = "image_error"
  }
}

// MARK: - Settings, Ready & Prune Reports

public struct DotCrewSettings: Codable, Equatable, Sendable {
  public static let defaultCardSkin = "studio"
  public static let validCardSkins: [String] = ["studio", "kimi", "rail", "terminal"]
  private static let validCardSkinSet: Set<String> = Set(validCardSkins)

  public static func normalizeCardSkin(_ raw: String?) -> String {
    guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
      validCardSkinSet.contains(normalized)
    else {
      return defaultCardSkin
    }
    return normalized
  }

  public var defaultMode: DotMode
  public var defaultModel: String?
  public var defaultTimeoutSec: Int
  public var maxRunning: Int
  public var queueExpireSec: Int
  public var retentionDays: Int
  public var retentionMaxJobs: Int
  public var reportPath: String?
  public var planPaths: [String]
  public var targetProfile: String?
  public var targetProfileAlias: String?
  public var targetUserDataDir: String?
  public var cardSkin: String?

  public init(
    defaultMode: DotMode = .dot,
    defaultModel: String? = nil,
    defaultTimeoutSec: Int = 600,
    maxRunning: Int = 1,
    queueExpireSec: Int = 3600,
    retentionDays: Int = 30,
    retentionMaxJobs: Int = 1000,
    reportPath: String? = nil,
    planPaths: [String] = [],
    targetProfile: String? = nil,
    targetProfileAlias: String? = nil,
    targetUserDataDir: String? = nil,
    cardSkin: String? = nil
  ) {
    self.defaultMode = defaultMode
    self.defaultModel = defaultModel
    self.defaultTimeoutSec = defaultTimeoutSec
    self.maxRunning = maxRunning
    self.queueExpireSec = queueExpireSec
    self.retentionDays = retentionDays
    self.retentionMaxJobs = retentionMaxJobs
    self.reportPath = reportPath
    self.planPaths = planPaths
    self.targetProfile = targetProfile
    self.targetProfileAlias = targetProfileAlias
    self.targetUserDataDir = targetUserDataDir
    self.cardSkin = cardSkin
  }

  public static let `default` = DotCrewSettings()

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.defaultMode = try container.decodeIfPresent(DotMode.self, forKey: .defaultMode) ?? .dot
    self.defaultModel = try container.decodeIfPresent(String.self, forKey: .defaultModel)
    self.defaultTimeoutSec = try container.decodeIfPresent(Int.self, forKey: .defaultTimeoutSec) ?? 600
    self.maxRunning = try container.decodeIfPresent(Int.self, forKey: .maxRunning) ?? 1
    self.queueExpireSec = try container.decodeIfPresent(Int.self, forKey: .queueExpireSec) ?? 3600
    self.retentionDays = try container.decodeIfPresent(Int.self, forKey: .retentionDays) ?? 30
    self.retentionMaxJobs = try container.decodeIfPresent(Int.self, forKey: .retentionMaxJobs) ?? 1000
    self.reportPath = try container.decodeIfPresent(String.self, forKey: .reportPath)
    self.planPaths = try container.decodeIfPresent([String].self, forKey: .planPaths) ?? []
    self.targetProfile = try container.decodeIfPresent(String.self, forKey: .targetProfile)
    self.targetProfileAlias = try container.decodeIfPresent(String.self, forKey: .targetProfileAlias)
    self.targetUserDataDir = try container.decodeIfPresent(String.self, forKey: .targetUserDataDir)
    self.cardSkin = try container.decodeIfPresent(String.self, forKey: .cardSkin)
  }

  public static func load(from url: URL = DotCrewPaths.settingsJSON) -> DotCrewSettings {
    guard let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode(DotCrewSettings.self, from: data)
    else {
      return .default
    }
    return decoded
  }

  public func save(to url: URL = DotCrewPaths.settingsJSON) throws {
    let fm = FileManager.default
    try fm.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    var data = try encoder.encode(self)
    data.append(0x0A)
    try data.write(to: url, options: .atomic)
    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  private enum CodingKeys: String, CodingKey {
    case defaultMode = "default_mode"
    case defaultModel = "default_model"
    case defaultTimeoutSec = "default_timeout_sec"
    case maxRunning = "max_running"
    case queueExpireSec = "queue_expire_sec"
    case retentionDays = "retention_days"
    case retentionMaxJobs = "retention_max_jobs"
    case reportPath = "report_path"
    case planPaths = "plan_paths"
    case targetProfile = "target_profile"
    case targetProfileAlias = "target_profile_alias"
    case targetUserDataDir = "target_user_data_dir"
    case cardSkin = "card_skin"
  }
}

public typealias DotWorkerSettings = DotCrewSettings

public struct WorkerReadySnapshot: Codable, Equatable, Sendable {
  public let state: String
  public let pid: Int32
  public let version: String
  public let running: Int
  public let queued: Int
  public let mode: DotMode?
  public let activeModel: String?
  public let quota: QuotaSnapshot?
  public let blockerCode: String?
  public let blockerReason: String?
  public let updatedAt: Double

  public init(
    state: String,
    pid: Int32 = ProcessInfo.processInfo.processIdentifier,
    version: String = DotCrewInfo.version,
    running: Int = 0,
    queued: Int = 0,
    mode: DotMode? = nil,
    activeModel: String? = nil,
    quota: QuotaSnapshot? = nil,
    blockerCode: String? = nil,
    blockerReason: String? = nil,
    updatedAt: Double = Date().timeIntervalSince1970
  ) {
    self.state = state
    self.pid = pid
    self.version = version
    self.running = running
    self.queued = queued
    self.mode = mode
    self.activeModel = activeModel
    self.quota = quota
    self.blockerCode = blockerCode
    self.blockerReason = blockerReason
    self.updatedAt = updatedAt
  }

  private enum CodingKeys: String, CodingKey {
    case state
    case pid
    case version
    case running
    case queued
    case mode
    case activeModel = "active_model"
    case quota
    case blockerCode = "blocker_code"
    case blockerReason = "blocker_reason"
    case updatedAt = "updated_at"
  }
}

public struct QueuePruneReport: Codable, Equatable, Sendable {
  public let deletedJobs: Int
  public let remainingJobs: Int
  public let remainingTerminalJobs: Int
  public let journalMode: String
  public let walMode: Bool
  public let checkpointed: Bool

  public init(
    deletedJobs: Int,
    remainingJobs: Int,
    remainingTerminalJobs: Int,
    journalMode: String,
    walMode: Bool,
    checkpointed: Bool
  ) {
    self.deletedJobs = deletedJobs
    self.remainingJobs = remainingJobs
    self.remainingTerminalJobs = remainingTerminalJobs
    self.journalMode = journalMode
    self.walMode = walMode
    self.checkpointed = checkpointed
  }

  private enum CodingKeys: String, CodingKey {
    case deletedJobs = "deleted_jobs"
    case remainingJobs = "remaining_jobs"
    case remainingTerminalJobs = "remaining_terminal_jobs"
    case journalMode = "journal_mode"
    case walMode = "wal_mode"
    case checkpointed
  }
}

// MARK: - Watch Command Builder

public func buildWatchCommand(jobIDs: [String], binary: String = DotCrewInfo.cliName) -> String {
  let clean = jobIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
  if clean.isEmpty {
    return "\(binary) watch --all-active --json"
  }
  return "\(binary) watch \(clean.joined(separator: " ")) --json"
}

// MARK: - AutoLoop Cadence Audit Contracts

public enum CadenceSourceMode: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case combined = "combined"
  case live = "live"
  case reportJSON = "report_json"
  case empty = "empty"
}

public enum CadenceCategory: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case longCycle = "long_cycle"
  case scanAudio = "scan_audio"
  case neutral = "neutral"
}

public struct CadenceAxisTick: Codable, Equatable, Hashable, Sendable {
  public let label: String
  public let fraction: Double

  public init(label: String, fraction: Double) {
    self.label = label
    self.fraction = fraction
  }
}

public struct CadenceTimelineItem: Codable, Equatable, Sendable {
  public let id: String
  public let name: String
  public let category: CadenceCategory
  public let startFraction: Double
  public let endFraction: Double
  public let handoffFromFraction: Double?
  public let handoffToFraction: Double?
  public let handoffCategory: CadenceCategory?
  public let summaryLabel: String
  public let source: CadenceSourceMode
  public let roundsCount: Int?
  public let spanMinutes: Double?
  public let active: Bool
  public let detailNote: String?

  public init(
    id: String,
    name: String,
    category: CadenceCategory,
    startFraction: Double,
    endFraction: Double,
    handoffFromFraction: Double? = nil,
    handoffToFraction: Double? = nil,
    handoffCategory: CadenceCategory? = nil,
    summaryLabel: String,
    source: CadenceSourceMode = .reportJSON,
    roundsCount: Int? = nil,
    spanMinutes: Double? = nil,
    active: Bool = false,
    detailNote: String? = nil
  ) {
    self.id = id
    self.name = name
    self.category = category
    self.startFraction = startFraction
    self.endFraction = endFraction
    self.handoffFromFraction = handoffFromFraction
    self.handoffToFraction = handoffToFraction
    self.handoffCategory = handoffCategory
    self.summaryLabel = summaryLabel
    self.source = source
    self.roundsCount = roundsCount
    self.spanMinutes = spanMinutes
    self.active = active
    self.detailNote = detailNote
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case name
    case category
    case startFraction = "start_fraction"
    case endFraction = "end_fraction"
    case handoffFromFraction = "handoff_from_fraction"
    case handoffToFraction = "handoff_to_fraction"
    case handoffCategory = "handoff_category"
    case summaryLabel = "summary_label"
    case source
    case roundsCount = "rounds_count"
    case spanMinutes = "span_minutes"
    case active
    case detailNote = "detail_note"
  }
}

public struct CadenceClockDot: Codable, Equatable, Sendable {
  public let hourFraction: Double
  public let isNight: Bool
  public let timestampISO: String
  public let label: String?
  public let state: String?

  public init(
    hourFraction: Double,
    isNight: Bool,
    timestampISO: String,
    label: String? = nil,
    state: String? = nil
  ) {
    self.hourFraction = hourFraction
    self.isNight = isNight
    self.timestampISO = timestampISO
    self.label = label
    self.state = state
  }

  private enum CodingKeys: String, CodingKey {
    case hourFraction = "hour_fraction"
    case isNight = "is_night"
    case timestampISO = "timestamp_iso"
    case label
    case state
  }
}

public struct CadenceClockGap: Codable, Equatable, Sendable {
  public let fromHourFraction: Double
  public let toHourFraction: Double
  public let gapMinutes: Double
  public let label: String

  public init(
    fromHourFraction: Double,
    toHourFraction: Double,
    gapMinutes: Double,
    label: String
  ) {
    self.fromHourFraction = fromHourFraction
    self.toHourFraction = toHourFraction
    self.gapMinutes = gapMinutes
    self.label = label
  }

  private enum CodingKeys: String, CodingKey {
    case fromHourFraction = "from_hour_fraction"
    case toHourFraction = "to_hour_fraction"
    case gapMinutes = "gap_minutes"
    case label
  }
}

public struct CadenceClockDay: Codable, Equatable, Sendable {
  public let dateKey: String
  public let label: String
  public let dots: [CadenceClockDot]
  public let gaps: [CadenceClockGap]
  public let roundCount: Int
  public let isFullCadenceDay: Bool

  public init(
    dateKey: String,
    label: String,
    dots: [CadenceClockDot],
    gaps: [CadenceClockGap] = [],
    roundCount: Int? = nil,
    isFullCadenceDay: Bool = false
  ) {
    self.dateKey = dateKey
    self.label = label
    self.dots = dots
    self.gaps = gaps
    self.roundCount = roundCount ?? dots.count
    self.isFullCadenceDay = isFullCadenceDay
  }

  private enum CodingKeys: String, CodingKey {
    case dateKey = "date_key"
    case label
    case dots
    case gaps
    case roundCount = "round_count"
    case isFullCadenceDay = "is_full_cadence_day"
  }
}

public struct CadenceClockMatrix: Codable, Equatable, Sendable {
  public let projectID: String
  public let title: String
  public let shortLabel: String
  public let daysCount: Int
  public let spanLabel: String
  public let timezoneLabel: String
  public let totalRounds: Int
  public let nightRounds: Int
  public let dayRounds: Int
  public let expectedFullDayRounds: Int?
  public let consecutiveFullDays: Int
  public let postFirstDayRounds: Int
  public let zeroMissAfterFirstDay: Bool
  public let medianIntervalMinutes: Double?
  public let days: [CadenceClockDay]
  public let summaryLeft: String?
  public let summaryRight: String?

  public init(
    projectID: String,
    title: String,
    shortLabel: String,
    daysCount: Int? = nil,
    spanLabel: String,
    timezoneLabel: String = "Asia/Shanghai",
    totalRounds: Int,
    nightRounds: Int,
    dayRounds: Int,
    expectedFullDayRounds: Int? = nil,
    consecutiveFullDays: Int = 0,
    postFirstDayRounds: Int = 0,
    zeroMissAfterFirstDay: Bool = false,
    medianIntervalMinutes: Double? = nil,
    days: [CadenceClockDay],
    summaryLeft: String? = nil,
    summaryRight: String? = nil
  ) {
    self.projectID = projectID
    self.title = title
    self.shortLabel = shortLabel
    self.daysCount = daysCount ?? days.count
    self.spanLabel = spanLabel
    self.timezoneLabel = timezoneLabel
    self.totalRounds = totalRounds
    self.nightRounds = nightRounds
    self.dayRounds = dayRounds
    self.expectedFullDayRounds = expectedFullDayRounds
    self.consecutiveFullDays = consecutiveFullDays
    self.postFirstDayRounds = postFirstDayRounds
    self.zeroMissAfterFirstDay = zeroMissAfterFirstDay
    self.medianIntervalMinutes = medianIntervalMinutes
    self.days = days
    self.summaryLeft = summaryLeft
    self.summaryRight = summaryRight
  }

  private enum CodingKeys: String, CodingKey {
    case projectID = "project_id"
    case title
    case shortLabel = "short_label"
    case daysCount = "days_count"
    case spanLabel = "span_label"
    case timezoneLabel = "timezone_label"
    case totalRounds = "total_rounds"
    case nightRounds = "night_rounds"
    case dayRounds = "day_rounds"
    case expectedFullDayRounds = "expected_full_day_rounds"
    case consecutiveFullDays = "consecutive_full_days"
    case postFirstDayRounds = "post_first_day_rounds"
    case zeroMissAfterFirstDay = "zero_miss_after_first_day"
    case medianIntervalMinutes = "median_interval_minutes"
    case days
    case summaryLeft = "summary_left"
    case summaryRight = "summary_right"
  }
}

public struct CadenceRhythmRow: Codable, Equatable, Sendable {
  public let id: String
  public let category: CadenceCategory
  public let rhythmLabel: String
  public let projectName: String
  public let spanLabel: String
  public let roundsLabel: String
  public let medianIntervalLabel: String
  public let punctualityNote: String
  public let nightRoundsLabel: String
  public let outputLabel: String

  public init(
    id: String,
    category: CadenceCategory,
    rhythmLabel: String,
    projectName: String,
    spanLabel: String,
    roundsLabel: String,
    medianIntervalLabel: String,
    punctualityNote: String,
    nightRoundsLabel: String,
    outputLabel: String
  ) {
    self.id = id
    self.category = category
    self.rhythmLabel = rhythmLabel
    self.projectName = projectName
    self.spanLabel = spanLabel
    self.roundsLabel = roundsLabel
    self.medianIntervalLabel = medianIntervalLabel
    self.punctualityNote = punctualityNote
    self.nightRoundsLabel = nightRoundsLabel
    self.outputLabel = outputLabel
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case category
    case rhythmLabel = "rhythm_label"
    case projectName = "project_name"
    case spanLabel = "span_label"
    case roundsLabel = "rounds_label"
    case medianIntervalLabel = "median_interval_label"
    case punctualityNote = "punctuality_note"
    case nightRoundsLabel = "night_rounds_label"
    case outputLabel = "output_label"
  }
}

public struct CadencePlanSummary: Codable, Equatable, Sendable {
  public let path: String
  public let name: String
  public let verified: Int
  public let running: Int
  public let uncertain: Int
  public let blocked: Int
  public let pending: Int
  public let total: Int

  public init(
    path: String,
    name: String,
    verified: Int = 0,
    running: Int = 0,
    uncertain: Int = 0,
    blocked: Int = 0,
    pending: Int = 0,
    total: Int? = nil
  ) {
    self.path = path
    self.name = name
    self.verified = verified
    self.running = running
    self.uncertain = uncertain
    self.blocked = blocked
    self.pending = pending
    self.total = total ?? (verified + running + uncertain + blocked + pending)
  }
}

public struct CadenceAuditReport: Codable, Equatable, Sendable {
  public let source: CadenceSourceMode
  public let requestedSource: CadenceSourceMode
  public let title: String
  public let subtitle: String
  public let timezoneLabel: String
  public let reportPath: String?
  public let daysWindow: Int
  public let rangeLabel: String
  public let axisTicks: [CadenceAxisTick]
  public let timelineCutoffFraction: Double?
  public let timeline: [CadenceTimelineItem]
  public let clockMatrices: [CadenceClockMatrix]
  public let defaultClockProjectID: String?
  public let rhythmRows: [CadenceRhythmRow]
  public let plans: [CadencePlanSummary]
  public let footerNote: String
  public let liveJobCount: Int
  public let solInstantRounds: Int
  public let generatedAt: Double

  public init(
    source: CadenceSourceMode,
    requestedSource: CadenceSourceMode = .combined,
    title: String = "DotCrew 持续时长与轮次复盘",
    subtitle: String = "",
    timezoneLabel: String = "Asia/Shanghai",
    reportPath: String? = nil,
    daysWindow: Int = 15,
    rangeLabel: String = "",
    axisTicks: [CadenceAxisTick] = [],
    timelineCutoffFraction: Double? = nil,
    timeline: [CadenceTimelineItem] = [],
    clockMatrices: [CadenceClockMatrix] = [],
    defaultClockProjectID: String? = nil,
    rhythmRows: [CadenceRhythmRow] = [],
    plans: [CadencePlanSummary] = [],
    footerNote: String = "",
    liveJobCount: Int = 0,
    solInstantRounds: Int = 0,
    generatedAt: Double = Date().timeIntervalSince1970
  ) {
    self.source = source
    self.requestedSource = requestedSource
    self.title = title
    self.subtitle = subtitle
    self.timezoneLabel = timezoneLabel
    self.reportPath = reportPath
    self.daysWindow = daysWindow
    self.rangeLabel = rangeLabel
    self.axisTicks = axisTicks
    self.timelineCutoffFraction = timelineCutoffFraction
    self.timeline = timeline
    self.clockMatrices = clockMatrices
    self.defaultClockProjectID = defaultClockProjectID ?? clockMatrices.first?.projectID
    self.rhythmRows = rhythmRows
    self.plans = plans
    self.footerNote = footerNote
    self.liveJobCount = liveJobCount
    self.solInstantRounds = solInstantRounds
    self.generatedAt = generatedAt
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.source = try c.decode(CadenceSourceMode.self, forKey: .source)
    self.requestedSource = try c.decodeIfPresent(CadenceSourceMode.self, forKey: .requestedSource) ?? .combined
    self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? "DotCrew 持续时长与轮次复盘"
    self.subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
    self.timezoneLabel = try c.decodeIfPresent(String.self, forKey: .timezoneLabel) ?? "Asia/Shanghai"
    self.reportPath = try c.decodeIfPresent(String.self, forKey: .reportPath)
    self.daysWindow = try c.decodeIfPresent(Int.self, forKey: .daysWindow) ?? 15
    self.rangeLabel = try c.decodeIfPresent(String.self, forKey: .rangeLabel) ?? ""
    self.axisTicks = try c.decodeIfPresent([CadenceAxisTick].self, forKey: .axisTicks) ?? []
    self.timelineCutoffFraction = try c.decodeIfPresent(Double.self, forKey: .timelineCutoffFraction)
    self.timeline = try c.decodeIfPresent([CadenceTimelineItem].self, forKey: .timeline) ?? []
    self.clockMatrices = try c.decodeIfPresent([CadenceClockMatrix].self, forKey: .clockMatrices) ?? []
    self.defaultClockProjectID =
      try c.decodeIfPresent(String.self, forKey: .defaultClockProjectID)
      ?? self.clockMatrices.first?.projectID
    self.rhythmRows = try c.decodeIfPresent([CadenceRhythmRow].self, forKey: .rhythmRows) ?? []
    self.plans = try c.decodeIfPresent([CadencePlanSummary].self, forKey: .plans) ?? []
    self.footerNote = try c.decodeIfPresent(String.self, forKey: .footerNote) ?? ""
    self.liveJobCount = try c.decodeIfPresent(Int.self, forKey: .liveJobCount) ?? 0
    self.solInstantRounds = try c.decodeIfPresent(Int.self, forKey: .solInstantRounds) ?? 0
    self.generatedAt = try c.decodeIfPresent(Double.self, forKey: .generatedAt) ?? 0
  }

  private enum CodingKeys: String, CodingKey {
    case source
    case requestedSource = "requested_source"
    case title
    case subtitle
    case timezoneLabel = "timezone_label"
    case reportPath = "report_path"
    case daysWindow = "days_window"
    case rangeLabel = "range_label"
    case axisTicks = "axis_ticks"
    case timelineCutoffFraction = "timeline_cutoff_fraction"
    case timeline
    case clockMatrices = "clock_matrices"
    case defaultClockProjectID = "default_clock_project_id"
    case rhythmRows = "rhythm_rows"
    case plans
    case footerNote = "footer_note"
    case liveJobCount = "live_job_count"
    case solInstantRounds = "sol_instant_rounds"
    case generatedAt = "generated_at"
  }
}

public struct DotCrewHealthSummary: Codable, Equatable, Sendable {
  public let status: String
  public let appRunning: Bool
  public let accessibilityTrusted: Bool
  public let pid: Int32?
  public let windowTitle: String?
  public let webAreaReached: Bool
  public let mode: DotMode?
  public let activeModel: String?
  public let canDrive: Bool
  public let blockerCode: String?
  public let blockerReason: String?
  public let runningCount: Int
  public let queuedCount: Int
  public let unconfirmedCount: Int
  public let paused: Bool
  public let clientAction: ClientAction
  public let quota: QuotaSnapshot
  public let probe: DotProbeSnapshot?
  public let capturedAt: Double

  public init(
    status: String,
    appRunning: Bool = false,
    accessibilityTrusted: Bool = false,
    pid: Int32? = nil,
    windowTitle: String? = nil,
    webAreaReached: Bool = false,
    mode: DotMode? = nil,
    activeModel: String? = nil,
    canDrive: Bool = false,
    blockerCode: String? = nil,
    blockerReason: String? = nil,
    runningCount: Int = 0,
    queuedCount: Int = 0,
    unconfirmedCount: Int = 0,
    paused: Bool = false,
    clientAction: ClientAction = .watchOrWait,
    quota: QuotaSnapshot = .empty,
    probe: DotProbeSnapshot? = nil,
    capturedAt: Double = Date().timeIntervalSince1970
  ) {
    self.status = status
    self.appRunning = appRunning
    self.accessibilityTrusted = accessibilityTrusted
    self.pid = pid
    self.windowTitle = windowTitle
    self.webAreaReached = webAreaReached
    self.mode = mode
    self.activeModel = activeModel
    self.canDrive = canDrive
    self.blockerCode = blockerCode
    self.blockerReason = blockerReason
    self.runningCount = runningCount
    self.queuedCount = queuedCount
    self.unconfirmedCount = unconfirmedCount
    self.paused = paused
    self.clientAction = clientAction
    self.quota = quota
    self.probe = probe
    self.capturedAt = capturedAt
  }

  private enum CodingKeys: String, CodingKey {
    case status
    case appRunning = "app_running"
    case accessibilityTrusted = "accessibility_trusted"
    case pid
    case windowTitle = "window_title"
    case webAreaReached = "web_area_reached"
    case mode
    case activeModel = "active_model"
    case canDrive = "can_drive"
    case blockerCode = "blocker_code"
    case blockerReason = "blocker_reason"
    case runningCount = "running_count"
    case queuedCount = "queued_count"
    case unconfirmedCount = "unconfirmed_count"
    case paused
    case clientAction = "client_action"
    case quota
    case probe
    case capturedAt = "captured_at"
  }
}

public enum DotCrewViewMode: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case autoloop
  case subagent
}

public struct DotCrewDashboardPayload: Codable, Equatable, Sendable {
  public let version: String
  public let viewMode: DotCrewViewMode
  public let health: DotCrewHealthSummary
  public let usage: QuotaSnapshot
  public let cadence: CadenceAuditReport
  public let recentJobs: [JobRecord]
  public let selectedProject: String?
  public let generatedAt: Double

  public init(
    version: String = DotCrewInfo.version,
    viewMode: DotCrewViewMode = .autoloop,
    health: DotCrewHealthSummary,
    usage: QuotaSnapshot,
    cadence: CadenceAuditReport,
    recentJobs: [JobRecord] = [],
    selectedProject: String? = nil,
    generatedAt: Double = Date().timeIntervalSince1970
  ) {
    self.version = version
    self.viewMode = viewMode
    self.health = health
    self.usage = usage
    self.cadence = cadence
    self.recentJobs = recentJobs
    self.selectedProject = selectedProject ?? cadence.defaultClockProjectID
    self.generatedAt = generatedAt
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.version = try container.decode(String.self, forKey: .version)
    self.viewMode =
      try container.decodeIfPresent(DotCrewViewMode.self, forKey: .viewMode) ?? .autoloop
    self.health = try container.decode(DotCrewHealthSummary.self, forKey: .health)
    self.usage = try container.decode(QuotaSnapshot.self, forKey: .usage)
    self.cadence = try container.decode(CadenceAuditReport.self, forKey: .cadence)
    self.recentJobs = try container.decodeIfPresent([JobRecord].self, forKey: .recentJobs) ?? []
    self.selectedProject =
      try container.decodeIfPresent(String.self, forKey: .selectedProject)
      ?? self.cadence.defaultClockProjectID
    self.generatedAt = try container.decode(Double.self, forKey: .generatedAt)
  }

  private enum CodingKeys: String, CodingKey {
    case version
    case viewMode = "view_mode"
    case health
    case usage
    case cadence
    case recentJobs = "recent_jobs"
    case selectedProject = "selected_project"
    case generatedAt = "generated_at"
  }
}

// MARK: - AX Driver Protocol & Snapshots

public struct DotTargetInstance: Codable, Equatable, Sendable {
  public let pid: Int32
  public let profileId: String
  public let userDataDir: String?
  public let windowTitle: String?
  public let minimized: Bool
  public let isPinned: Bool

  public init(
    pid: Int32,
    profileId: String,
    userDataDir: String? = nil,
    windowTitle: String? = nil,
    minimized: Bool = false,
    isPinned: Bool = false
  ) {
    self.pid = pid
    self.profileId = profileId
    self.userDataDir = userDataDir
    self.windowTitle = windowTitle
    self.minimized = minimized
    self.isPinned = isPinned
  }

  private enum CodingKeys: String, CodingKey {
    case pid
    case profileId = "profile_id"
    case userDataDir = "user_data_dir"
    case windowTitle = "window_title"
    case minimized
    case isPinned = "is_pinned"
  }
}

public struct DotProbeSnapshot: Codable, Equatable, Sendable {
  public let appRunning: Bool
  public let accessibilityTrusted: Bool
  public let pid: Int32?
  public let profileId: String?
  public let profileAlias: String?
  public let windowTitle: String?
  public let webAreaReached: Bool
  public let webAreaURL: String?
  public let mode: DotMode?
  public let activeConversation: String?
  public let hasSidebar: Bool
  public let hasComposer: Bool
  public let composerDraftText: String?
  public let isGenerating: Bool
  public let canDrive: Bool
  public let blockerCode: String?
  public let blockerReason: String?
  public let visibleMessagesCount: Int
  public let latestSender: String?
  public let latestMessagePreview: String?
  public let quota: QuotaSnapshot
  public let capturedAt: Double

  public init(
    appRunning: Bool,
    accessibilityTrusted: Bool,
    pid: Int32? = nil,
    profileId: String? = nil,
    profileAlias: String? = nil,
    windowTitle: String? = nil,
    webAreaReached: Bool = false,
    webAreaURL: String? = nil,
    mode: DotMode? = nil,
    activeConversation: String? = nil,
    hasSidebar: Bool = false,
    hasComposer: Bool = false,
    composerDraftText: String? = nil,
    isGenerating: Bool = false,
    canDrive: Bool = false,
    blockerCode: String? = nil,
    blockerReason: String? = nil,
    visibleMessagesCount: Int = 0,
    latestSender: String? = nil,
    latestMessagePreview: String? = nil,
    quota: QuotaSnapshot = .empty,
    capturedAt: Double = Date().timeIntervalSince1970
  ) {
    self.appRunning = appRunning
    self.accessibilityTrusted = accessibilityTrusted
    self.pid = pid
    self.profileId = profileId
    self.profileAlias = profileAlias
    self.windowTitle = windowTitle
    self.webAreaReached = webAreaReached
    self.webAreaURL = webAreaURL
    self.mode = mode
    self.activeConversation = activeConversation
    self.hasSidebar = hasSidebar
    self.hasComposer = hasComposer
    self.composerDraftText = composerDraftText
    self.isGenerating = isGenerating
    self.canDrive = canDrive
    self.blockerCode = blockerCode
    self.blockerReason = blockerReason
    self.visibleMessagesCount = visibleMessagesCount
    self.latestSender = latestSender
    self.latestMessagePreview = latestMessagePreview
    self.quota = quota
    self.capturedAt = capturedAt
  }

  private enum CodingKeys: String, CodingKey {
    case appRunning = "app_running"
    case accessibilityTrusted = "accessibility_trusted"
    case pid
    case profileId = "profile_id"
    case profileAlias = "profile_alias"
    case windowTitle = "window_title"
    case webAreaReached = "web_area_reached"
    case webAreaURL = "web_area_url"
    case mode
    case activeConversation = "active_conversation"
    case hasSidebar = "has_sidebar"
    case hasComposer = "has_composer"
    case composerDraftText = "composer_draft_text"
    case isGenerating = "is_generating"
    case canDrive = "can_drive"
    case blockerCode = "blocker_code"
    case blockerReason = "blocker_reason"
    case visibleMessagesCount = "visible_messages_count"
    case latestSender = "latest_sender"
    case latestMessagePreview = "latest_message_preview"
    case quota
    case capturedAt = "captured_at"
  }
}

public struct DotSendResult: Codable, Equatable, Sendable {
  public let conversation: String?
  public let actualModel: String?
  public let baselineMessageCount: Int
  public let baselineLastText: String?
  public let baselineImageCount: Int
  public let sentAt: Double

  public init(
    conversation: String? = nil,
    actualModel: String? = nil,
    baselineMessageCount: Int = 0,
    baselineLastText: String? = nil,
    baselineImageCount: Int = 0,
    sentAt: Double = Date().timeIntervalSince1970
  ) {
    self.conversation = conversation
    self.actualModel = actualModel
    self.baselineMessageCount = baselineMessageCount
    self.baselineLastText = baselineLastText
    self.baselineImageCount = baselineImageCount
    self.sentAt = sentAt
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.conversation = try c.decodeIfPresent(String.self, forKey: .conversation)
    self.actualModel = try c.decodeIfPresent(String.self, forKey: .actualModel)
    self.baselineMessageCount = try c.decodeIfPresent(Int.self, forKey: .baselineMessageCount) ?? 0
    self.baselineLastText = try c.decodeIfPresent(String.self, forKey: .baselineLastText)
    self.baselineImageCount = try c.decodeIfPresent(Int.self, forKey: .baselineImageCount) ?? 0
    self.sentAt = try c.decodeIfPresent(Double.self, forKey: .sentAt) ?? Date().timeIntervalSince1970
  }

  private enum CodingKeys: String, CodingKey {
    case conversation
    case actualModel = "actual_model"
    case baselineMessageCount = "baseline_message_count"
    case baselineLastText = "baseline_last_text"
    case baselineImageCount = "baseline_image_count"
    case sentAt = "sent_at"
  }
}

public struct DotReplySnapshot: Codable, Equatable, Sendable {
  public let conversation: String?
  public let isGenerating: Bool
  public let typingIndicatorActive: Bool
  public let bubbleCount: Int
  public let text: String?
  public let sender: String?
  public let messageCount: Int
  public let actualModel: String?
  public let quota: QuotaSnapshot?
  public let errorBanner: String?
  public let fingerprint: String
  public let capturedAt: Double

  public init(
    conversation: String? = nil,
    isGenerating: Bool = false,
    text: String? = nil,
    sender: String? = nil,
    messageCount: Int = 0,
    actualModel: String? = nil,
    quota: QuotaSnapshot? = nil,
    errorBanner: String? = nil,
    fingerprint: String? = nil,
    capturedAt: Double = Date().timeIntervalSince1970,
    typingIndicatorActive: Bool = false,
    bubbleCount: Int = 0
  ) {
    self.conversation = conversation
    self.isGenerating = isGenerating
    self.typingIndicatorActive = typingIndicatorActive
    self.bubbleCount = bubbleCount
    self.text = text
    self.sender = sender
    self.messageCount = messageCount
    self.actualModel = actualModel
    self.quota = quota
    self.errorBanner = errorBanner
    self.fingerprint =
      fingerprint
      ?? "\(isGenerating ? "1" : "0"):\(typingIndicatorActive ? "1" : "0"):\(bubbleCount):\(messageCount):\(text?.count ?? 0):\(text?.hashValue ?? 0)"
    self.capturedAt = capturedAt
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.conversation = try container.decodeIfPresent(String.self, forKey: .conversation)
    self.isGenerating = try container.decodeIfPresent(Bool.self, forKey: .isGenerating) ?? false
    self.typingIndicatorActive =
      try container.decodeIfPresent(Bool.self, forKey: .typingIndicatorActive) ?? false
    self.bubbleCount = try container.decodeIfPresent(Int.self, forKey: .bubbleCount) ?? 0
    self.text = try container.decodeIfPresent(String.self, forKey: .text)
    self.sender = try container.decodeIfPresent(String.self, forKey: .sender)
    self.messageCount = try container.decodeIfPresent(Int.self, forKey: .messageCount) ?? 0
    self.actualModel = try container.decodeIfPresent(String.self, forKey: .actualModel)
    self.quota = try container.decodeIfPresent(QuotaSnapshot.self, forKey: .quota)
    self.errorBanner = try container.decodeIfPresent(String.self, forKey: .errorBanner)
    self.fingerprint =
      try container.decodeIfPresent(String.self, forKey: .fingerprint)
      ?? "\(isGenerating ? "1" : "0"):\(typingIndicatorActive ? "1" : "0"):\(bubbleCount):\(messageCount):\(text?.count ?? 0):\(text?.hashValue ?? 0)"
    self.capturedAt =
      try container.decodeIfPresent(Double.self, forKey: .capturedAt)
      ?? Date().timeIntervalSince1970
  }

  private enum CodingKeys: String, CodingKey {
    case conversation
    case isGenerating = "is_generating"
    case typingIndicatorActive = "typing_indicator_active"
    case bubbleCount = "bubble_count"
    case text
    case sender
    case messageCount = "message_count"
    case actualModel = "actual_model"
    case quota
    case errorBanner = "error_banner"
    case fingerprint
    case capturedAt = "captured_at"
  }
}

public struct DotRecoveryResult: Codable, Equatable, Sendable {
  public let found: Bool
  public let isGenerating: Bool
  public let typingIndicatorActive: Bool
  public let bubbleCount: Int
  public let conversation: String?
  public let answer: String?
  public let partialAnswer: String?
  public let actualModel: String?
  public let quota: QuotaSnapshot?
  public let reason: String?

  public init(
    found: Bool,
    isGenerating: Bool = false,
    conversation: String? = nil,
    answer: String? = nil,
    partialAnswer: String? = nil,
    actualModel: String? = nil,
    quota: QuotaSnapshot? = nil,
    reason: String? = nil,
    typingIndicatorActive: Bool = false,
    bubbleCount: Int = 0
  ) {
    self.found = found
    self.isGenerating = isGenerating
    self.typingIndicatorActive = typingIndicatorActive
    self.bubbleCount = bubbleCount
    self.conversation = conversation
    self.answer = answer
    self.partialAnswer = partialAnswer
    self.actualModel = actualModel
    self.quota = quota
    self.reason = reason
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.found = try container.decode(Bool.self, forKey: .found)
    self.isGenerating = try container.decodeIfPresent(Bool.self, forKey: .isGenerating) ?? false
    self.typingIndicatorActive =
      try container.decodeIfPresent(Bool.self, forKey: .typingIndicatorActive) ?? false
    self.bubbleCount = try container.decodeIfPresent(Int.self, forKey: .bubbleCount) ?? 0
    self.conversation = try container.decodeIfPresent(String.self, forKey: .conversation)
    self.answer = try container.decodeIfPresent(String.self, forKey: .answer)
    self.partialAnswer = try container.decodeIfPresent(String.self, forKey: .partialAnswer)
    self.actualModel = try container.decodeIfPresent(String.self, forKey: .actualModel)
    self.quota = try container.decodeIfPresent(QuotaSnapshot.self, forKey: .quota)
    self.reason = try container.decodeIfPresent(String.self, forKey: .reason)
  }

  private enum CodingKeys: String, CodingKey {
    case found
    case isGenerating = "is_generating"
    case typingIndicatorActive = "typing_indicator_active"
    case bubbleCount = "bubble_count"
    case conversation
    case answer
    case partialAnswer = "partial_answer"
    case actualModel = "actual_model"
    case quota
    case reason
  }
}

/// Dependency-injectable Accessibility driver contract for macOS ChatGPT.app (`com.openai.codex`).
/// Production builds use `DotAXEngine`; unit tests inject deterministic mocks.
public protocol DotAXDriving {
  /// Pure read-only AX probe inspecting app/window/WebArea/composer/quota state without clicking or typing.
  func readOnlyProbe(windowTitleHint: String?, pidHint: Int32?) throws -> DotProbeSnapshot

  /// Read-only quota banner & model menu lock snapshot.
  func readQuotaSnapshot(windowTitleHint: String?, pidHint: Int32?) throws -> QuotaSnapshot

  /// Sends a prompt to ChatGPT.app.
  /// CRITICAL CONTRACT: `onCommitPoint()` MUST be invoked strictly BEFORE pressing Send (`AXPress`).
  /// Any error thrown after `onCommitPoint()` has returned MUST be treated as `unconfirmed`.
  func sendPrompt(request: JobRequest, onCommitPoint: () throws -> Void) throws -> DotSendResult

  /// Read-only extraction of the latest assistant reply and generation status.
  func extractLatestReply(
    conversation: String?,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotReplySnapshot

  /// Strictly read-only recovery of an `unconfirmed` or interrupted job. MUST NEVER press Send.
  func recoverReadOnly(
    conversation: String?,
    prompt: String,
    allowSwitch: Bool,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotRecoveryResult

  /// Stops an active generation if running and returns the latest extracted reply snapshot (for partial preservation).
  func stopGeneration(
    conversation: String?,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotReplySnapshot

  /// Silently wakes, launches, or unminimizes ChatGPT.app while restoring prior user focus.
  /// Returns `true` if ChatGPT.app became reachable/woken, `false` otherwise.
  func wakeOrUnminimizeTarget(windowTitleHint: String?, pidHint: Int32?) throws -> Bool
}

public extension DotAXDriving {
  func wakeOrUnminimizeTarget(windowTitleHint: String?, pidHint: Int32?) throws -> Bool {
    false
  }

  func wakeOrUnminimizeTarget() throws -> Bool {
    try wakeOrUnminimizeTarget(windowTitleHint: nil, pidHint: nil)
  }

  func readOnlyProbe() throws -> DotProbeSnapshot {
    try readOnlyProbe(windowTitleHint: nil, pidHint: nil)
  }

  func readQuotaSnapshot() throws -> QuotaSnapshot {
    try readQuotaSnapshot(windowTitleHint: nil, pidHint: nil)
  }

  func extractLatestReply(conversation: String? = nil) throws -> DotReplySnapshot {
    try extractLatestReply(conversation: conversation, windowTitleHint: nil, pidHint: nil)
  }

  func recoverReadOnly(
    conversation: String?,
    prompt: String,
    allowSwitch: Bool = false
  ) throws -> DotRecoveryResult {
    try recoverReadOnly(
      conversation: conversation,
      prompt: prompt,
      allowSwitch: allowSwitch,
      windowTitleHint: nil,
      pidHint: nil
    )
  }

  func stopGeneration(conversation: String? = nil) throws -> DotReplySnapshot {
    try stopGeneration(conversation: conversation, windowTitleHint: nil, pidHint: nil)
  }
}
