import Foundation

// MARK: - Build & Target Constants

public enum DotWorkerInfo {
  public static let version = "0.1.0"
  public static let targetBundleID = "com.openai.codex"
  public static let targetAppPath = "/Applications/ChatGPT.app"
  public static let queueChangedNotification = "io.github.dot-wrapper.queue-changed"
}

// MARK: - Data Paths

public struct DotWorkerPaths: Equatable, Sendable {
  public let dataDir: URL

  public init(dataDir: URL) {
    self.dataDir = dataDir
  }

  public static func defaultDataDir(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> URL {
    if let custom = environment["DOT_WORKER_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
      !custom.isEmpty
    {
      let expanded = (custom as NSString).expandingTildeInPath
      return URL(fileURLWithPath: expanded, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/Dot Worker", isDirectory: true)
  }

  public static var current: DotWorkerPaths {
    DotWorkerPaths(dataDir: defaultDataDir())
  }

  public var queueSQLite: URL { dataDir.appendingPathComponent("queue.sqlite") }
  public var settingsJSON: URL { dataDir.appendingPathComponent("settings.json") }
  public var readyJSON: URL { dataDir.appendingPathComponent("ready.json") }
  public var usageJSON: URL { dataDir.appendingPathComponent("usage.json") }
  public var workerLock: URL { dataDir.appendingPathComponent("worker.lock") }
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

  // Static convenience accessors resolving DOT_WORKER_DATA_DIR dynamically.
  public static var dataDir: URL { defaultDataDir() }
  public static var queueSQLite: URL { current.queueSQLite }
  public static var settingsJSON: URL { current.settingsJSON }
  public static var readyJSON: URL { current.readyJSON }
  public static var usageJSON: URL { current.usageJSON }
  public static var workerLock: URL { current.workerLock }
  public static var pausedFlag: URL { current.pausedFlag }
  public static var workerLog: URL { current.workerLog }
}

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

  public init(
    exhausted: Bool = false,
    bannerText: String? = nil,
    resetAtRaw: String? = nil,
    resetAtISO: String? = nil,
    upgradeRequired: Bool = false,
    activeModel: String? = nil,
    models: [ModelEntry] = [],
    capturedAt: Double = Date().timeIntervalSince1970
  ) {
    self.exhausted = exhausted
    self.bannerText = bannerText
    self.resetAtRaw = resetAtRaw
    self.resetAtISO = resetAtISO
    self.upgradeRequired = upgradeRequired
    self.activeModel = activeModel
    self.models = models
    self.capturedAt = capturedAt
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
    let targetSlug = normalizeModelSlug(requested)
    guard !targetSlug.isEmpty else { return false }
    return models.contains { entry in
      entry.state == .locked
        && (normalizeModelSlug(entry.slug) == targetSlug
          || normalizeModelSlug(entry.name) == targetSlug)
    }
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

  public init(
    prompt: String,
    mode: DotMode = .dot,
    model: String? = nil,
    conversation: String? = nil,
    previous: String? = nil,
    project: String? = nil,
    timeoutSec: Int = 600,
    windowTitleHint: String? = nil,
    pidHint: Int32? = nil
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
  public let modelDowngraded: Bool
  public let modelDowngradeReason: String?
  public let errorCode: String?
  public let errorMessage: String?
  public let waitReason: String?
  public let commitPointAt: Double?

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
    modelDowngraded: Bool = false,
    modelDowngradeReason: String? = nil,
    errorCode: String? = nil,
    errorMessage: String? = nil,
    waitReason: String? = nil,
    commitPointAt: Double? = nil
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
    self.modelDowngraded = modelDowngraded
    self.modelDowngradeReason = modelDowngradeReason
    self.errorCode = errorCode
    self.errorMessage = errorMessage
    self.waitReason = waitReason
    self.commitPointAt = commitPointAt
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
    case modelDowngraded = "model_downgraded"
    case modelDowngradeReason = "model_downgrade_reason"
    case errorCode = "error_code"
    case errorMessage = "error_message"
    case waitReason = "wait_reason"
    case commitPointAt = "commit_point_at"
  }
}

// MARK: - Settings, Ready & Prune Reports

public struct DotWorkerSettings: Codable, Equatable, Sendable {
  public var defaultMode: DotMode
  public var defaultModel: String?
  public var defaultTimeoutSec: Int
  public var maxRunning: Int
  public var queueExpireSec: Int
  public var retentionDays: Int
  public var retentionMaxJobs: Int

  public init(
    defaultMode: DotMode = .dot,
    defaultModel: String? = nil,
    defaultTimeoutSec: Int = 600,
    maxRunning: Int = 1,
    queueExpireSec: Int = 3600,
    retentionDays: Int = 30,
    retentionMaxJobs: Int = 1000
  ) {
    self.defaultMode = defaultMode
    self.defaultModel = defaultModel
    self.defaultTimeoutSec = defaultTimeoutSec
    self.maxRunning = maxRunning
    self.queueExpireSec = queueExpireSec
    self.retentionDays = retentionDays
    self.retentionMaxJobs = retentionMaxJobs
  }

  public static let `default` = DotWorkerSettings()

  public static func load(from url: URL = DotWorkerPaths.settingsJSON) -> DotWorkerSettings {
    guard let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode(DotWorkerSettings.self, from: data)
    else {
      return .default
    }
    return decoded
  }

  public func save(to url: URL = DotWorkerPaths.settingsJSON) throws {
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
  }
}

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
    version: String = DotWorkerInfo.version,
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

public func buildWatchCommand(jobIDs: [String], binary: String = "DotWorker") -> String {
  let clean = jobIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
  if clean.isEmpty {
    return "\(binary) watch --all-active --json"
  }
  return "\(binary) watch \(clean.joined(separator: " ")) --json"
}

// MARK: - AX Driver Protocol & Snapshots

public struct DotProbeSnapshot: Codable, Equatable, Sendable {
  public let appRunning: Bool
  public let accessibilityTrusted: Bool
  public let pid: Int32?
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
  public let sentAt: Double

  public init(
    conversation: String? = nil,
    actualModel: String? = nil,
    baselineMessageCount: Int = 0,
    baselineLastText: String? = nil,
    sentAt: Double = Date().timeIntervalSince1970
  ) {
    self.conversation = conversation
    self.actualModel = actualModel
    self.baselineMessageCount = baselineMessageCount
    self.baselineLastText = baselineLastText
    self.sentAt = sentAt
  }

  private enum CodingKeys: String, CodingKey {
    case conversation
    case actualModel = "actual_model"
    case baselineMessageCount = "baseline_message_count"
    case baselineLastText = "baseline_last_text"
    case sentAt = "sent_at"
  }
}

public struct DotReplySnapshot: Codable, Equatable, Sendable {
  public let conversation: String?
  public let isGenerating: Bool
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
    capturedAt: Double = Date().timeIntervalSince1970
  ) {
    self.conversation = conversation
    self.isGenerating = isGenerating
    self.text = text
    self.sender = sender
    self.messageCount = messageCount
    self.actualModel = actualModel
    self.quota = quota
    self.errorBanner = errorBanner
    self.fingerprint =
      fingerprint
      ?? "\(isGenerating ? "1" : "0"):\(messageCount):\(text?.count ?? 0):\(text?.hashValue ?? 0)"
    self.capturedAt = capturedAt
  }

  private enum CodingKeys: String, CodingKey {
    case conversation
    case isGenerating = "is_generating"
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
    reason: String? = nil
  ) {
    self.found = found
    self.isGenerating = isGenerating
    self.conversation = conversation
    self.answer = answer
    self.partialAnswer = partialAnswer
    self.actualModel = actualModel
    self.quota = quota
    self.reason = reason
  }

  private enum CodingKeys: String, CodingKey {
    case found
    case isGenerating = "is_generating"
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
}

public extension DotAXDriving {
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
