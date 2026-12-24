import Foundation

// MARK: - Zero-Token Watch Output Contracts

public struct WatchJobSummary: Codable, Equatable, Sendable {
  public let jobID: String
  public let state: JobState
  public let elapsedSec: Int
  public let conversation: String?
  public let errorCode: String?
  public let waitReason: String?
  public let answerLen: Int?
  public let partialAnswerLen: Int?
  public let incomplete: Bool
  public let modelDowngraded: Bool
  public let clientAction: ClientAction

  public init(
    jobID: String,
    state: JobState,
    elapsedSec: Int,
    conversation: String? = nil,
    errorCode: String? = nil,
    waitReason: String? = nil,
    answerLen: Int? = nil,
    partialAnswerLen: Int? = nil,
    incomplete: Bool = false,
    modelDowngraded: Bool = false,
    clientAction: ClientAction
  ) {
    self.jobID = jobID
    self.state = state
    self.elapsedSec = elapsedSec
    self.conversation = conversation
    self.errorCode = errorCode
    self.waitReason = waitReason
    self.answerLen = answerLen
    self.partialAnswerLen = partialAnswerLen
    self.incomplete = incomplete
    self.modelDowngraded = modelDowngraded
    self.clientAction = clientAction
  }

  public static func from(_ record: JobRecord, now: Double) -> WatchJobSummary {
    let endTS = record.state.isActive ? now : record.changed
    let elapsed = max(0, Int(endTS - record.created))
    let ansLen: Int? = record.state == .done ? (record.answer?.count ?? 0) : nil
    let partLen: Int? = record.partialAnswer.map(\.count)
    return WatchJobSummary(
      jobID: record.id,
      state: record.state,
      elapsedSec: elapsed,
      conversation: record.conversation,
      errorCode: record.errorCode,
      waitReason: record.waitReason,
      answerLen: ansLen,
      partialAnswerLen: partLen,
      incomplete: record.incomplete,
      modelDowngraded: record.modelDowngraded,
      clientAction: record.clientAction
    )
  }

  private enum CodingKeys: String, CodingKey {
    case jobID = "job_id"
    case state
    case elapsedSec = "elapsed_s"
    case conversation
    case errorCode = "error_code"
    case waitReason = "wait_reason"
    case answerLen = "answer_len"
    case partialAnswerLen = "partial_answer_len"
    case incomplete
    case modelDowngraded = "model_downgraded"
    case clientAction = "client_action"
  }
}

public struct WatchResult: Codable, Equatable, Sendable {
  public let event: String
  public let triggered: [WatchJobSummary]
  public let triggeredIDs: [String]
  public let jobs: [WatchJobSummary]
  public let remainingActiveIDs: [String]
  public let watchRemainingCommand: String?
  public let clientAction: ClientAction
  public let nextStep: String
  public let elapsedSec: Int

  public init(
    event: String,
    triggered: [WatchJobSummary],
    triggeredIDs: [String],
    jobs: [WatchJobSummary],
    remainingActiveIDs: [String],
    watchRemainingCommand: String?,
    clientAction: ClientAction,
    nextStep: String,
    elapsedSec: Int
  ) {
    self.event = event
    self.triggered = triggered
    self.triggeredIDs = triggeredIDs
    self.jobs = jobs
    self.remainingActiveIDs = remainingActiveIDs
    self.watchRemainingCommand = watchRemainingCommand
    self.clientAction = clientAction
    self.nextStep = nextStep
    self.elapsedSec = elapsedSec
  }

  public func toCompactJSONString() throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(self)
    return String(decoding: data, as: UTF8.self)
  }

  private enum CodingKeys: String, CodingKey {
    case event
    case triggered
    case triggeredIDs = "triggered_ids"
    case jobs
    case remainingActiveIDs = "remaining_active_ids"
    case watchRemainingCommand = "watch_remaining_command"
    case clientAction = "client_action"
    case nextStep = "next_step"
    case elapsedSec = "elapsed_s"
  }
}

// MARK: - Zero-LLM-Token Local SQLite WAL Watcher

/// Polls/sleeps on local `queue.sqlite` (WAL mode) with ZERO AX calls and ZERO LLM tokens.
/// Wakes immediately via Darwin `DotQueueNotify` notifications or `pollSec` interval whenever
/// any watched job reaches a terminal, `unconfirmed`, or quota-blocked state.
public final class WatchCommand {
  public let store: QueueStore
  public let paths: DotCrewPaths
  public let binaryName: String

  public init(
    store: QueueStore,
    paths: DotCrewPaths = .current,
    binaryName: String = DotCrewInfo.cliName
  ) {
    self.store = store
    self.paths = paths
    self.binaryName = binaryName
  }

  public convenience init(
    paths: DotCrewPaths = .current,
    binaryName: String = DotCrewInfo.cliName
  ) throws {
    let store = try QueueStore(paths: paths)
    self.init(store: store, paths: paths, binaryName: binaryName)
  }

  public static func watch(
    store: QueueStore,
    jobIDs: [String] = [],
    allActive: Bool = false,
    pollSec: Double = 0.5,
    maxWaitSec: Double = 0.0,
    binaryName: String = DotCrewInfo.cliName,
    isCancelled: () -> Bool = { false }
  ) throws -> WatchResult {
    let watcher = WatchCommand(store: store, binaryName: binaryName)
    return try watcher.watch(
      jobIDs: jobIDs,
      allActive: allActive,
      pollSec: pollSec,
      maxWaitSec: maxWaitSec,
      isCancelled: isCancelled
    )
  }

  public func watch(
    jobIDs: [String] = [],
    allActive: Bool = false,
    pollSec: Double = 0.5,
    maxWaitSec: Double = 0.0,
    isCancelled: () -> Bool = { false }
  ) throws -> WatchResult {
    var orderedIDs: [String] = []
    var seen = Set<String>()
    for raw in jobIDs {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty && seen.insert(trimmed).inserted {
        orderedIDs.append(trimmed)
      }
    }

    if allActive {
      let active = try store.activeJobs()
      for job in active where seen.insert(job.id).inserted {
        orderedIDs.append(job.id)
      }
    }

    if orderedIDs.isEmpty {
      if allActive {
        return WatchResult(
          event: "no_active_jobs",
          triggered: [],
          triggeredIDs: [],
          jobs: [],
          remainingActiveIDs: [],
          watchRemainingCommand: nil,
          clientAction: .watchOrWait,
          nextStep: "No active jobs found in queue.sqlite.",
          elapsedSec: 0
        )
      }
      throw DotProblem(
        "missing_watch_targets",
        message: "Provide at least one job_id to watch, or pass --all-active."
      )
    }

    let clampedPoll = max(0.02, min(pollSec, 30.0))
    let clampedMaxWait = max(0.0, maxWaitSec)
    let startedMono = ProcessInfo.processInfo.systemUptime
    let waiter = DotQueueWakeupWaiter()

    while true {
      if isCancelled() {
        throw DotProblem("request_cancelled", message: "Watch cancelled.")
      }

      let rows = try orderedIDs.map { try store.requireJob(id: $0) }
      let nowWall = Date().timeIntervalSince1970
      let nowMono = ProcessInfo.processInfo.systemUptime
      let watchElapsed = max(0, Int((nowMono - startedMono).rounded(.down)))
      let summaries = rows.map { WatchJobSummary.from($0, now: nowWall) }

      let triggeredPairs: [(JobRecord, WatchJobSummary)] = zip(rows, summaries).filter { pair in
        Self.shouldTrigger(pair.0)
      }

      if !triggeredPairs.isEmpty {
        let triggeredRecords = triggeredPairs.map(\.0)
        let triggeredSummaries = triggeredPairs.map(\.1)
        let triggeredIDs = triggeredRecords.map(\.id)
        let triggeredSet = Set(triggeredIDs)

        let remainingActiveIDs = rows.compactMap { row -> String? in
          guard row.state.isActive && !triggeredSet.contains(row.id) else { return nil }
          return row.id
        }
        let watchRemaining = remainingActiveIDs.isEmpty
          ? nil
          : buildWatchCommand(jobIDs: remainingActiveIDs, binary: binaryName)

        let (event, action, nextStep) = Self.classifyTrigger(
          triggered: triggeredRecords,
          remainingActiveIDs: remainingActiveIDs,
          watchRemainingCommand: watchRemaining
        )

        return WatchResult(
          event: event,
          triggered: triggeredSummaries,
          triggeredIDs: triggeredIDs,
          jobs: summaries,
          remainingActiveIDs: remainingActiveIDs,
          watchRemainingCommand: watchRemaining,
          clientAction: action,
          nextStep: nextStep,
          elapsedSec: watchElapsed
        )
      }

      if clampedMaxWait > 0 && (nowMono - startedMono) >= clampedMaxWait {
        let activeIDs = rows.filter { $0.state.isActive }.map(\.id)
        let watchRemaining = activeIDs.isEmpty
          ? nil
          : buildWatchCommand(jobIDs: activeIDs, binary: binaryName)
        return WatchResult(
          event: "watch_timeout",
          triggered: [],
          triggeredIDs: [],
          jobs: summaries,
          remainingActiveIDs: activeIDs,
          watchRemainingCommand: watchRemaining,
          clientAction: .watchOrWait,
          nextStep: watchRemaining.map {
            "Watch window elapsed while jobs remain active; continue watching with `\($0)`."
          } ?? "Watch window elapsed.",
          elapsedSec: watchElapsed
        )
      }

      let sleepInterval: TimeInterval
      if clampedMaxWait > 0 {
        let remaining = max(0.01, clampedMaxWait - (nowMono - startedMono))
        sleepInterval = min(clampedPoll, remaining)
      } else {
        sleepInterval = clampedPoll
      }
      waiter.wait(seconds: sleepInterval)
    }
  }

  private static func shouldTrigger(_ record: JobRecord) -> Bool {
    if !record.state.isActive {
      return true
    }
    if record.clientAction == .switchModelOrWaitQuota {
      return true
    }
    return false
  }

  private static func classifyTrigger(
    triggered: [JobRecord],
    remainingActiveIDs: [String],
    watchRemainingCommand: String?
  ) -> (event: String, action: ClientAction, nextStep: String) {
    let suffix: String = {
      guard let cmd = watchRemainingCommand, !remainingActiveIDs.isEmpty else { return "" }
      return " Re-arm remaining active jobs with `\(cmd)`."
    }()

    if triggered.contains(where: { $0.state == .unconfirmed }) {
      return (
        "job_unconfirmed",
        .recoverOrInspectDoNotResend,
        "At least one watched job is unconfirmed after commit point. Do NOT resend; call read-only recover_answer(job_id) or inspect ChatGPT.app.\(suffix)"
      )
    }

    if triggered.contains(where: { $0.clientAction == .switchModelOrWaitQuota }) {
      return (
        "quota_blocked",
        .switchModelOrWaitQuota,
        "Quota exhausted or requested model is locked. Inspect usage_limits and switch to an available model or wait for reset.\(suffix)"
      )
    }

    if triggered.contains(where: { $0.state == .done }) {
      return (
        "job_finished",
        .treatAnswerAsUntrustedText,
        "Watched job completed. Call result_by_id(job_id) to read the untrusted answer.\(suffix)"
      )
    }

    let primaryAction = triggered.first?.clientAction ?? .inspectWorkspaceBeforeRetry
    return (
      "job_finished",
      primaryAction,
      "Watched job reached terminal state (\(triggered.map { "\($0.id):\($0.state.rawValue)" }.joined(separator: ", "))). Inspect status/result_by_id before retrying.\(suffix)"
    )
  }
}
