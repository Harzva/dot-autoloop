import Foundation
import XCTest
@testable import DotWorkerCore

// MARK: - Deterministic Thread-Safe Mock AX Driver

private final class MockDotAXDriver: DotAXDriving {
  private let lock = NSLock()

  var probeHandler: ((String?, Int32?) throws -> DotProbeSnapshot)?
  var quotaHandler: ((String?, Int32?) throws -> QuotaSnapshot)?
  var sendHandler: ((JobRequest, () throws -> Void) throws -> DotSendResult)?
  var replyHandler: ((String?, String?, Int32?) throws -> DotReplySnapshot)?
  var recoverHandler: ((String?, String, Bool, String?, Int32?) throws -> DotRecoveryResult)?
  var stopHandler: ((String?, String?, Int32?) throws -> DotReplySnapshot)?

  private var _probeCalls = 0
  private var _quotaCalls = 0
  private var _sendCalls = 0
  private var _replyCalls = 0
  private var _recoverCalls = 0
  private var _stopCalls = 0
  private var _sentRequests: [JobRequest] = []
  private var _lastRecoverAllowSwitch: Bool?

  var probeCalls: Int { lock.withLock { _probeCalls } }
  var quotaCalls: Int { lock.withLock { _quotaCalls } }
  var sendCalls: Int { lock.withLock { _sendCalls } }
  var replyCalls: Int { lock.withLock { _replyCalls } }
  var recoverCalls: Int { lock.withLock { _recoverCalls } }
  var stopCalls: Int { lock.withLock { _stopCalls } }
  var sentRequests: [JobRequest] { lock.withLock { _sentRequests } }
  var lastRecoverAllowSwitch: Bool? { lock.withLock { _lastRecoverAllowSwitch } }

  var defaultQuota = QuotaSnapshot(
    exhausted: false,
    bannerText: nil,
    resetAtRaw: nil,
    resetAtISO: nil,
    upgradeRequired: false,
    activeModel: "GPT-6.2 Sol",
    models: [
      ModelEntry(name: "GPT-6.2 Sol", slug: "gpt-6.2-sol", state: .available, isActive: true),
      ModelEntry(name: "GPT-6.3 Astra", slug: "gpt-6.3-astra", state: .available, isActive: false),
    ],
    capturedAt: 1_700_000_000
  )

  func readOnlyProbe(windowTitleHint: String?, pidHint: Int32?) throws -> DotProbeSnapshot {
    lock.withLock { _probeCalls += 1 }
    if let handler = probeHandler {
      return try handler(windowTitleHint, pidHint)
    }
    return DotProbeSnapshot(
      appRunning: true,
      accessibilityTrusted: true,
      pid: pidHint ?? 79004,
      windowTitle: windowTitleHint ?? "dot",
      webAreaReached: true,
      webAreaURL: "app://-/index.html",
      mode: .dot,
      activeConversation: "conv-default",
      hasSidebar: true,
      hasComposer: true,
      composerDraftText: nil,
      isGenerating: false,
      canDrive: true,
      blockerCode: nil,
      blockerReason: nil,
      visibleMessagesCount: 2,
      latestSender: "dot",
      latestMessagePreview: "Ready",
      quota: defaultQuota,
      capturedAt: 1_700_000_000
    )
  }

  func readQuotaSnapshot(windowTitleHint: String?, pidHint: Int32?) throws -> QuotaSnapshot {
    lock.withLock { _quotaCalls += 1 }
    if let handler = quotaHandler {
      return try handler(windowTitleHint, pidHint)
    }
    return defaultQuota
  }

  func sendPrompt(request: JobRequest, onCommitPoint: () throws -> Void) throws -> DotSendResult {
    lock.withLock {
      _sendCalls += 1
      _sentRequests.append(request)
    }
    if let handler = sendHandler {
      return try handler(request, onCommitPoint)
    }
    try onCommitPoint()
    return DotSendResult(
      conversation: request.conversation ?? "conv-auto-1",
      actualModel: request.model ?? defaultQuota.activeModel,
      baselineMessageCount: 1,
      baselineLastText: "baseline-msg",
      sentAt: 1_700_000_010
    )
  }

  func extractLatestReply(
    conversation: String?,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotReplySnapshot {
    lock.withLock { _replyCalls += 1 }
    if let handler = replyHandler {
      return try handler(conversation, windowTitleHint, pidHint)
    }
    return DotReplySnapshot(
      conversation: conversation ?? "conv-auto-1",
      isGenerating: false,
      text: "Verified answer from Dot",
      sender: "dot",
      messageCount: 2,
      actualModel: defaultQuota.activeModel,
      quota: defaultQuota
    )
  }

  func recoverReadOnly(
    conversation: String?,
    prompt: String,
    allowSwitch: Bool,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotRecoveryResult {
    lock.withLock {
      _recoverCalls += 1
      _lastRecoverAllowSwitch = allowSwitch
    }
    if let handler = recoverHandler {
      return try handler(conversation, prompt, allowSwitch, windowTitleHint, pidHint)
    }
    return DotRecoveryResult(
      found: true,
      isGenerating: false,
      conversation: conversation ?? "conv-auto-1",
      answer: "Recovered verified reply",
      partialAnswer: nil,
      actualModel: defaultQuota.activeModel,
      quota: defaultQuota,
      reason: "recovered_verified_reply"
    )
  }

  func stopGeneration(
    conversation: String?,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotReplySnapshot {
    lock.withLock { _stopCalls += 1 }
    if let handler = stopHandler {
      return try handler(conversation, windowTitleHint, pidHint)
    }
    return DotReplySnapshot(
      conversation: conversation ?? "conv-auto-1",
      isGenerating: false,
      text: "Stopped partial text",
      sender: "dot",
      messageCount: 2,
      actualModel: defaultQuota.activeModel,
      quota: defaultQuota
    )
  }
}

private extension NSLock {
  func withLock<T>(_ body: () throws -> T) rethrows -> T {
    lock()
    defer { unlock() }
    return try body()
  }
}

// MARK: - Test Suite

final class DotWorkerTests: XCTestCase {
  private var tempDirs: [URL] = []

  override func tearDown() {
    let fm = FileManager.default
    for dir in tempDirs {
      try? fm.removeItem(at: dir)
    }
    tempDirs.removeAll()
    super.tearDown()
  }

  private func makeTempPaths(name: String = UUID().uuidString) throws -> DotWorkerPaths {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("dot-worker-tests-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    tempDirs.append(dir)
    return DotWorkerPaths(dataDir: dir)
  }

  private func makeShanghaiDate(
    year: Int,
    month: Int,
    day: Int,
    hour: Int,
    minute: Int
  ) -> (Date, TimeZone) {
    let tz = TimeZone(secondsFromGMT: 8 * 3600)!
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz
    let comps = DateComponents(
      timeZone: tz,
      year: year,
      month: month,
      day: day,
      hour: hour,
      minute: minute,
      second: 0
    )
    return (cal.date(from: comps)!, tz)
  }

  private func parseJSONObject(_ line: String) throws -> [String: Any] {
    let data = Data(line.utf8)
    let raw = try JSONSerialization.jsonObject(with: data)
    guard let dict = raw as? [String: Any] else {
      throw DotProblem("test_json_not_object", message: "Expected JSON object, got: \(line)")
    }
    return dict
  }

  // MARK: - 1. QueueStore Tests

  func testQueueStoreWALModeAndAtomicTransitions() throws {
    let paths = try makeTempPaths(name: "wal-transitions")
    let store = try QueueStore(paths: paths)

    XCTAssertEqual(try store.currentJournalMode(), "wal")

    let req1 = JobRequest(prompt: "First prompt", mode: .dot, model: "GPT-6.2 Sol", timeoutSec: 120)
    let req2 = JobRequest(prompt: "Second prompt", mode: .chatgpt, model: "GPT-6.3 Astra", timeoutSec: 180)

    let job1 = try store.enqueue(request: req1, dedup: "req-1", now: 1000)
    let job2 = try store.enqueue(request: req2, dedup: "req-2", now: 1001)

    XCTAssertEqual(job1.state, .queued)
    XCTAssertEqual(job2.state, .queued)
    XCTAssertEqual(try store.queuedJobs().map(\.id), [job1.id, job2.id])

    // Claim FIFO
    let claimed = try XCTUnwrap(try store.claimNextQueued(now: 1002))
    XCTAssertEqual(claimed.id, job1.id)
    XCTAssertEqual(claimed.state, .starting)
    XCTAssertNil(claimed.commitPointAt)

    // Pre-commit requeue is allowed ONLY from starting with nil commitPointAt
    let requeued = try store.requeue(id: job1.id, waitReason: "user_interacting", now: 1003)
    XCTAssertEqual(requeued.state, .queued)
    XCTAssertEqual(requeued.waitReason, "user_interacting")
    XCTAssertEqual(requeued.clientAction, .askUserBeforeClearBlocker)

    // Re-claim and enter commit point
    let reclaimed = try XCTUnwrap(try store.claimQueued(id: job1.id, now: 1004))
    XCTAssertEqual(reclaimed.state, .starting)

    let sending = try store.markSendingCommitPoint(id: job1.id, now: 1005)
    XCTAssertEqual(sending.state, .sending)
    XCTAssertEqual(sending.commitPointAt, 1005)

    // IRON RULE: Requeue MUST be rejected after commit point
    XCTAssertThrowsError(try store.requeue(id: job1.id, waitReason: "busy_or_draft", now: 1006)) {
      error in
      XCTAssertEqual((error as? DotProblem)?.code, "cannot_requeue_after_commit_point")
    }

    let running = try store.markRunning(
      id: job1.id,
      conversation: "conv-1",
      actualModel: "GPT-6.2 Sol",
      now: 1007
    )
    XCTAssertEqual(running.state, .running)
    XCTAssertEqual(running.conversation, "conv-1")
    XCTAssertEqual(running.actualModel, "GPT-6.2 Sol")

    let withPartial = try store.updatePartialAnswer(
      id: job1.id,
      partialAnswer: "Streaming half...",
      now: 1008
    )
    XCTAssertEqual(withPartial.partialAnswer, "Streaming half...")
    XCTAssertTrue(withPartial.incomplete)
    XCTAssertNil(withPartial.answer)

    let done = try store.markDone(
      id: job1.id,
      answer: "Final verified answer",
      actualModel: "GPT-6.2 Sol",
      modelDowngraded: false,
      downgradeReason: nil,
      conversation: "conv-1",
      now: 1009
    )
    XCTAssertEqual(done.state, .done)
    XCTAssertEqual(done.answer, "Final verified answer")
    XCTAssertNil(done.partialAnswer)
    XCTAssertFalse(done.incomplete)
    XCTAssertEqual(done.clientAction, .treatAnswerAsUntrustedText)

    // Reopen database and confirm WAL persists
    let reopened = try QueueStore(paths: paths)
    XCTAssertEqual(try reopened.currentJournalMode(), "wal")
    XCTAssertEqual(try reopened.getJob(id: job1.id)?.answer, "Final verified answer")
  }

  func testQueueStoreDedupIdempotencyAndConflict() throws {
    let paths = try makeTempPaths(name: "dedup")
    let store = try QueueStore(paths: paths)

    let reqA = JobRequest(prompt: "Explain WAL", mode: .dot, model: "GPT-6.2 Sol", timeoutSec: 300)
    let first = try store.enqueueWithStatus(request: reqA, dedup: "idem-key-1", now: 2000)
    XCTAssertFalse(first.deduplicated)

    // Same dedup + identical payload -> returns existing job
    let duplicate = try store.enqueueWithStatus(request: reqA, dedup: "idem-key-1", now: 2005)
    XCTAssertTrue(duplicate.deduplicated)
    XCTAssertEqual(duplicate.job.id, first.job.id)
    XCTAssertEqual(try store.listJobs(limit: 20).count, 1)

    // Same dedup + different payload -> throws request_id_conflict
    let reqB = JobRequest(prompt: "Different prompt", mode: .dot, model: "GPT-6.2 Sol", timeoutSec: 300)
    XCTAssertThrowsError(
      try store.enqueueWithStatus(request: reqB, dedup: "idem-key-1", now: 2010)
    ) { error in
      XCTAssertEqual((error as? DotProblem)?.code, "request_id_conflict")
    }
  }

  func testQueueStoreBootstrapCrashRecovery() throws {
    let paths = try makeTempPaths(name: "bootstrap")
    let store = try QueueStore(paths: paths)

    let qJob = try store.enqueue(request: JobRequest(prompt: "still queued"), now: 3000)
    let startJob = try store.enqueue(request: JobRequest(prompt: "crashed while starting"), now: 3001)
    let sendJob = try store.enqueue(request: JobRequest(prompt: "crashed while sending"), now: 3002)
    let runJob = try store.enqueue(request: JobRequest(prompt: "already running"), now: 3003)
    let doneJob = try store.enqueue(request: JobRequest(prompt: "already done"), now: 3004)

    _ = try store.claimQueued(id: startJob.id, now: 3005)
    _ = try store.claimQueued(id: sendJob.id, now: 3006)
    _ = try store.markSendingCommitPoint(id: sendJob.id, now: 3007)

    _ = try store.claimQueued(id: runJob.id, now: 3008)
    _ = try store.markSendingCommitPoint(id: runJob.id, now: 3009)
    _ = try store.markRunning(id: runJob.id, conversation: "conv-live", now: 3010)

    _ = try store.claimQueued(id: doneJob.id, now: 3011)
    _ = try store.markDone(id: doneJob.id, answer: "done!", now: 3012)

    let transitioned = try store.bootstrap(now: 3020)
    XCTAssertEqual(transitioned, 2, "Only starting and sending jobs must transition to unconfirmed")

    let postQueued = try store.requireJob(id: qJob.id)
    let postStart = try store.requireJob(id: startJob.id)
    let postSend = try store.requireJob(id: sendJob.id)
    let postRun = try store.requireJob(id: runJob.id)
    let postDone = try store.requireJob(id: doneJob.id)

    XCTAssertEqual(postQueued.state, .queued)

    XCTAssertEqual(postStart.state, .unconfirmed)
    XCTAssertEqual(postStart.errorCode, "runner_interrupted_check_chatgpt")
    XCTAssertTrue(postStart.incomplete)
    XCTAssertEqual(postStart.clientAction, .recoverOrInspectDoNotResend)

    XCTAssertEqual(postSend.state, .unconfirmed)
    XCTAssertEqual(postSend.errorCode, "runner_interrupted_check_chatgpt")
    XCTAssertTrue(postSend.incomplete)
    XCTAssertEqual(postSend.clientAction, .recoverOrInspectDoNotResend)

    // Running job MUST be preserved as running
    XCTAssertEqual(postRun.state, .running)
    XCTAssertEqual(postRun.conversation, "conv-live")

    XCTAssertEqual(postDone.state, .done)

    // Prune MUST protect unconfirmed jobs
    let pruneReport = try store.prune(maxAgeDays: 1, maxTerminalJobs: 1, now: 3020 + 86400 * 60)
    XCTAssertTrue(pruneReport.walMode)
    XCTAssertEqual(pruneReport.deletedJobs, 1, "Only old done job should be pruned")
    XCTAssertNotNil(try store.getJob(id: postStart.id))
    XCTAssertNotNil(try store.getJob(id: postSend.id))
  }

  // MARK: - 2. Commit-Point Iron Rule & Read-Only Recovery Tests

  func testCommitPointFailureLocksUnconfirmedRefusesResendAndRecoversReadOnly() throws {
    let paths = try makeTempPaths(name: "commit-point")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()

    // Simulate failure STRICTLY AFTER commit point callback fires
    driver.sendHandler = { _, onCommitPoint in
      try onCommitPoint()
      throw DotProblem("post_send_unconfirmed", message: "AX timed out after pressing Send")
    }
    driver.recoverHandler = { _, prompt, allowSwitch, _, _ in
      XCTAssertEqual(prompt, "Summarize architecture safely")
      XCTAssertTrue(allowSwitch)
      return DotRecoveryResult(
        found: true,
        isGenerating: false,
        conversation: "conv-recovered-99",
        answer: "Recovered full architecture summary",
        partialAnswer: nil,
        actualModel: "GPT-6.2 Sol",
        quota: driver.defaultQuota,
        reason: "recovered_verified_reply"
      )
    }

    var fakeNow: Double = 5000
    let service = DotWorkerService(
      store: store,
      driver: driver,
      paths: paths,
      clock: { fakeNow }
    )

    let submitted = try service.submit(
      prompt: "Summarize architecture safely",
      mode: .dot,
      model: "GPT-6.2 Sol",
      timeoutSec: 120,
      requestID: "commit-idem-001"
    )
    XCTAssertEqual(submitted.state, .queued)
    XCTAssertEqual(driver.sendCalls, 0)

    // Dispatch job -> hits commit point then throws -> MUST lock unconfirmed
    fakeNow = 5005
    let dispatched = try service.scheduler.dispatchJob(id: submitted.jobID)
    XCTAssertEqual(driver.sendCalls, 1)
    XCTAssertEqual(dispatched.state, .unconfirmed)
    XCTAssertEqual(dispatched.commitPointAt, 5005)
    XCTAssertEqual(dispatched.errorCode, "post_send_unconfirmed")
    XCTAssertTrue(dispatched.incomplete)
    XCTAssertNil(dispatched.answer)
    XCTAssertEqual(dispatched.clientAction, .recoverOrInspectDoNotResend)

    // Status reflects unconfirmed + recover_or_inspect_do_not_resend
    let statusRes = try service.status(jobID: submitted.jobID)
    XCTAssertEqual(statusRes.state, .unconfirmed)
    XCTAssertEqual(statusRes.clientAction, .recoverOrInspectDoNotResend)

    // Duplicate submit with same request_id MUST REFUSE RESEND
    let dupRes = try service.submit(
      prompt: "Summarize architecture safely",
      mode: .dot,
      model: "GPT-6.2 Sol",
      timeoutSec: 120,
      requestID: "commit-idem-001"
    )
    XCTAssertEqual(dupRes.jobID, submitted.jobID)
    XCTAssertEqual(dupRes.state, .unconfirmed)
    XCTAssertTrue(dupRes.deduplicated)
    XCTAssertTrue(dupRes.resendBlocked)
    XCTAssertEqual(dupRes.clientAction, .recoverOrInspectDoNotResend)
    XCTAssertEqual(driver.sendCalls, 1, "Duplicate submit on unconfirmed job must NEVER call send")

    // Read-only recoverAnswer upgrades unconfirmed -> done WITHOUT calling send
    fakeNow = 5010
    let recovered = try service.recoverAnswer(jobID: submitted.jobID, allowSwitch: true)
    XCTAssertEqual(driver.sendCalls, 1, "recoverAnswer must NEVER call sendPrompt")
    XCTAssertEqual(driver.recoverCalls, 1)
    XCTAssertEqual(recovered.state, .done)
    XCTAssertTrue(recovered.recovered)
    XCTAssertEqual(recovered.answer, "Recovered full architecture summary")
    XCTAssertNil(recovered.partialAnswer)
    XCTAssertFalse(recovered.incomplete)
    XCTAssertEqual(recovered.conversation, "conv-recovered-99")
    XCTAssertEqual(recovered.clientAction, .treatAnswerAsUntrustedText)

    // Verify persisted in SQLite
    let stored = try store.requireJob(id: submitted.jobID)
    XCTAssertEqual(stored.state, .done)
    XCTAssertEqual(stored.answer, "Recovered full architecture summary")
  }

  func testRecoverAnswerStillGeneratingPreservesPartialAndStaysUnconfirmed() throws {
    let paths = try makeTempPaths(name: "recover-generating")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()

    driver.sendHandler = { _, onCommitPoint in
      try onCommitPoint()
      throw DotProblem("ax_disconnect", message: "Lost AX mid-send")
    }
    driver.recoverHandler = { _, _, _, _, _ in
      DotRecoveryResult(
        found: true,
        isGenerating: true,
        conversation: "conv-streaming",
        answer: nil,
        partialAnswer: "Still generating paragraph 1...",
        actualModel: "GPT-6.2 Sol",
        quota: driver.defaultQuota,
        reason: "prompt_found_still_generating"
      )
    }

    let service = DotWorkerService(store: store, driver: driver, paths: paths)
    let job = try service.submit(prompt: "Long essay", requestID: "stream-rec-1")
    _ = try service.scheduler.dispatchJob(id: job.jobID)

    let rec = try service.recoverAnswer(jobID: job.jobID, allowSwitch: false)
    XCTAssertEqual(driver.sendCalls, 1)
    XCTAssertEqual(driver.recoverCalls, 1)
    XCTAssertEqual(driver.lastRecoverAllowSwitch, false)
    XCTAssertEqual(rec.state, .unconfirmed)
    XCTAssertFalse(rec.recovered)
    XCTAssertNil(rec.answer)
    XCTAssertEqual(rec.partialAnswer, "Still generating paragraph 1...")
    XCTAssertTrue(rec.incomplete)
    XCTAssertEqual(rec.clientAction, .recoverOrInspectDoNotResend)
  }

  // MARK: - 3. QuotaDetector Tests

  func testQuotaDetectorChinesePaywallAndResetTimestamp() {
    let (refDate, tz) = makeShanghaiDate(year: 2026, month: 12, day: 24, hour: 10, minute: 30)

    // Upgrade paywall banner
    let upgrade = QuotaDetector.parseQuotaBanner("升级订阅以继续", referenceDate: refDate, timeZone: tz)
    XCTAssertTrue(upgrade.upgradeRequired)
    XCTAssertTrue(upgrade.exhausted)
    XCTAssertEqual(upgrade.bannerText, "升级订阅以继续")

    // Chinese quota exhausted banner with exact month/day/time
    let cnBanner = "你的使用额度已用尽，将于 12月27日 8:12 恢复。"
    let cnParsed = QuotaDetector.parseQuotaBanner(cnBanner, referenceDate: refDate, timeZone: tz)
    XCTAssertTrue(cnParsed.exhausted)
    XCTAssertFalse(cnParsed.upgradeRequired)
    XCTAssertEqual(cnParsed.bannerText, cnBanner)
    XCTAssertEqual(cnParsed.resetAtRaw, "12月27日 8:12")
    XCTAssertEqual(cnParsed.resetAtISO, "2026-12-27T08:12:00+08:00")

    // Combined snapshot
    let snap = QuotaDetector.buildQuotaSnapshot(
      texts: ["升级订阅以继续", cnBanner],
      referenceDate: refDate,
      timeZone: tz
    )
    XCTAssertTrue(snap.exhausted)
    XCTAssertTrue(snap.upgradeRequired)
    XCTAssertEqual(snap.resetAtRaw, "12月27日 8:12")
    XCTAssertEqual(snap.resetAtISO, "2026-12-27T08:12:00+08:00")
  }

  func testQuotaDetectorEnglishUsageLimitBanners() {
    let (refDate, tz) = makeShanghaiDate(year: 2026, month: 12, day: 24, hour: 10, minute: 30)

    let en1 = QuotaDetector.parseQuotaBanner(
      "You've reached your usage limit. Limit resets at 8:12 PM.",
      referenceDate: refDate,
      timeZone: tz
    )
    XCTAssertTrue(en1.exhausted)
    XCTAssertFalse(en1.upgradeRequired)
    XCTAssertNotNil(en1.resetAtRaw)
    XCTAssertEqual(en1.resetAtISO, "2026-12-24T20:12:00+08:00")

    let en2 = QuotaDetector.parseQuotaBanner(
      "Upgrade to continue. Usage limit resets Dec 27 at 8:12 AM.",
      referenceDate: refDate,
      timeZone: tz
    )
    XCTAssertTrue(en2.exhausted)
    XCTAssertTrue(en2.upgradeRequired)
    XCTAssertEqual(en2.resetAtRaw, "Dec 27 at 8:12 AM")
    XCTAssertEqual(en2.resetAtISO, "2026-12-27T08:12:00+08:00")

    let en3 = QuotaDetector.parseQuotaBanner(
      "Responses will use another model until your limit resets in 2 hours 30 minutes.",
      referenceDate: refDate,
      timeZone: tz
    )
    XCTAssertTrue(en3.exhausted)
    XCTAssertNotNil(en3.resetAtRaw)
    XCTAssertEqual(en3.resetAtISO, "2026-12-24T13:00:00+08:00")

    // Benign text must NOT trigger quota banner
    let clean = QuotaDetector.parseQuotaBanner(
      "Here is a normal assistant response about Swift concurrency.",
      referenceDate: refDate,
      timeZone: tz
    )
    XCTAssertFalse(clean.exhausted)
    XCTAssertFalse(clean.upgradeRequired)
    XCTAssertNil(clean.bannerText)
    XCTAssertNil(clean.resetAtRaw)
  }

  func testQuotaDetectorModelLockParsingAndModelDowngradeDetection() {
    let entries = QuotaDetector.parseModelMenuEntries([
      "GPT-6.2 Sol ✓",
      "GPT-6.3 Astra 🔒",
      "GPT-6.1 Terra 🔒",
    ])

    XCTAssertEqual(entries.count, 3)

    let sol = entries[0]
    XCTAssertEqual(sol.name, "GPT-6.2 Sol")
    XCTAssertEqual(sol.slug, "gpt-6.2-sol")
    XCTAssertEqual(sol.state, .available)
    XCTAssertTrue(sol.isActive)

    let astra = entries[1]
    XCTAssertEqual(astra.name, "GPT-6.3 Astra")
    XCTAssertEqual(astra.slug, "gpt-6.3-astra")
    XCTAssertEqual(astra.state, .locked)
    XCTAssertFalse(astra.isActive)

    let terra = entries[2]
    XCTAssertEqual(terra.name, "GPT-6.1 Terra")
    XCTAssertEqual(terra.slug, "gpt-6.1-terra")
    XCTAssertEqual(terra.state, .locked)
    XCTAssertFalse(terra.isActive)

    // Snapshot with mixed available/locked models
    let snapshot = QuotaDetector.buildQuotaSnapshot(
      texts: [],
      menuItems: [
        ModelMenuItemInput(title: "GPT-6.2 Sol ✓", enabled: true, selected: true),
        ModelMenuItemInput(title: "GPT-6.3 Astra 🔒", description: "locked", enabled: false),
        ModelMenuItemInput(title: "GPT-6.1 Terra 🔒", description: "已锁定", enabled: false),
      ]
    )
    XCTAssertFalse(snapshot.exhausted, "At least one model is still available")
    XCTAssertEqual(snapshot.activeModel, "GPT-6.2 Sol")
    XCTAssertEqual(snapshot.availableModels, ["GPT-6.2 Sol"])
    XCTAssertEqual(snapshot.lockedModels, ["GPT-6.3 Astra", "GPT-6.1 Terra"])
    XCTAssertTrue(snapshot.isModelLocked("GPT-6.3 Astra"))
    XCTAssertTrue(snapshot.isModelLocked("gpt-6.3-astra"))
    XCTAssertTrue(snapshot.isModelLocked("GPT-6.1 Terra"))
    XCTAssertFalse(snapshot.isModelLocked("GPT-6.2 Sol"))

    // MODEL_DOWNGRADED detection
    let downgraded = QuotaDetector.detectModelDowngrade(
      requested: "GPT-6.3 Astra",
      actual: "GPT-6.2 Sol"
    )
    XCTAssertTrue(downgraded.downgraded)
    XCTAssertEqual(downgraded.errorCode, "MODEL_DOWNGRADED")
    XCTAssertNotNil(downgraded.reason)

    let downgradedToInstant = QuotaDetector.detectModelDowngrade(
      requested: "gpt-6.3-astra",
      actual: "Instant"
    )
    XCTAssertTrue(downgradedToInstant.downgraded)
    XCTAssertEqual(downgradedToInstant.errorCode, "MODEL_DOWNGRADED")

    // Exact / normalized match -> not downgraded
    let exactMatch = QuotaDetector.detectModelDowngrade(
      requested: "GPT-6.2 Sol",
      actual: "gpt-6.2-sol"
    )
    XCTAssertFalse(exactMatch.downgraded)
    XCTAssertNil(exactMatch.errorCode)

    // Auto requested -> not downgraded
    let autoMatch = QuotaDetector.detectModelDowngrade(
      requested: "auto",
      actual: "GPT-6.2 Sol"
    )
    XCTAssertFalse(autoMatch.downgraded)
    XCTAssertNil(autoMatch.errorCode)
  }

  // MARK: - 4. Scheduler Policy Tests (Quota Fail-Fast, Partial Preservation, Model Downgrade, Followup)

  func testSchedulerQuotaExhaustedAndLockedModelFailFastBeforeSend() throws {
    let paths = try makeTempPaths(name: "quota-failfast")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()

    // Case A: Global quota exhausted banner
    driver.defaultQuota = QuotaSnapshot(
      exhausted: true,
      bannerText: "你的使用额度已用尽，将于 12月27日 8:12 恢复。",
      resetAtRaw: "12月27日 8:12",
      resetAtISO: "2026-12-27T08:12:00+08:00",
      upgradeRequired: true,
      activeModel: "GPT-6.2 Sol",
      models: [
        ModelEntry(name: "GPT-6.2 Sol", slug: "gpt-6.2-sol", state: .available, isActive: true),
        ModelEntry(name: "GPT-6.3 Astra", slug: "gpt-6.3-astra", state: .locked, isActive: false),
      ],
      capturedAt: 6000
    )

    let service = DotWorkerService(store: store, driver: driver, paths: paths)
    let exhaustedRes = try service.submit(prompt: "Run deep analysis", model: "GPT-6.2 Sol")
    XCTAssertEqual(exhaustedRes.state, .error)
    XCTAssertEqual(exhaustedRes.errorCode, "quota_exhausted")
    XCTAssertEqual(exhaustedRes.clientAction, .switchModelOrWaitQuota)
    XCTAssertEqual(exhaustedRes.resetAtRaw, "12月27日 8:12")
    XCTAssertEqual(exhaustedRes.availableModels, ["GPT-6.2 Sol"])
    XCTAssertEqual(exhaustedRes.lockedModels, ["GPT-6.3 Astra"])
    XCTAssertEqual(driver.sendCalls, 0, "Pre-send quota fail-fast must NEVER invoke sendPrompt")

    // Case B: Specific requested model is locked while quota is not globally exhausted
    driver.defaultQuota = QuotaSnapshot(
      exhausted: false,
      bannerText: nil,
      resetAtRaw: "12月27日 8:12",
      resetAtISO: "2026-12-27T08:12:00+08:00",
      upgradeRequired: false,
      activeModel: "GPT-6.2 Sol",
      models: [
        ModelEntry(name: "GPT-6.2 Sol", slug: "gpt-6.2-sol", state: .available, isActive: true),
        ModelEntry(name: "GPT-6.3 Astra", slug: "gpt-6.3-astra", state: .locked, isActive: false),
        ModelEntry(name: "GPT-6.1 Terra", slug: "gpt-6.1-terra", state: .locked, isActive: false),
      ],
      capturedAt: 6010
    )

    let lockedRes = try service.submit(prompt: "Use Astra", model: "GPT-6.3 Astra")
    XCTAssertEqual(lockedRes.state, .error)
    XCTAssertEqual(lockedRes.errorCode, "model_locked")
    XCTAssertEqual(lockedRes.clientAction, .switchModelOrWaitQuota)
    XCTAssertEqual(lockedRes.availableModels, ["GPT-6.2 Sol"])
    XCTAssertEqual(lockedRes.lockedModels, ["GPT-6.3 Astra", "GPT-6.1 Terra"])
    XCTAssertEqual(driver.sendCalls, 0, "Locked model must fail fast before send")

    // Case C: Enqueued directly in store then dispatched by scheduler when locked -> also fails fast
    let direct = try store.enqueue(
      request: JobRequest(prompt: "Direct enqueue", model: "GPT-6.1 Terra"),
      now: 6020
    )
    let dispatched = try service.scheduler.dispatchJob(id: direct.id)
    XCTAssertEqual(dispatched.state, .error)
    XCTAssertEqual(dispatched.errorCode, "model_locked")
    XCTAssertEqual(dispatched.clientAction, .switchModelOrWaitQuota)
    XCTAssertEqual(driver.sendCalls, 0)
  }

  func testSchedulerTimeoutAndCancelPreservePartialAnswerDistinctFromVerifiedAnswer() throws {
    let paths = try makeTempPaths(name: "partial-preservation")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()

    var fakeNow: Double = 7000
    let service = DotWorkerService(
      store: store,
      driver: driver,
      paths: paths,
      clock: { fakeNow }
    )

    // --- Part A: Timeout during streaming ---
    driver.replyHandler = { conv, _, _ in
      DotReplySnapshot(
        conversation: conv ?? "conv-timeout",
        isGenerating: true,
        text: "Partial streamed text before timeout...",
        sender: "dot",
        messageCount: 2,
        actualModel: "GPT-6.2 Sol",
        quota: driver.defaultQuota
      )
    }
    driver.stopHandler = { conv, _, _ in
      DotReplySnapshot(
        conversation: conv ?? "conv-timeout",
        isGenerating: false,
        text: "Partial streamed text captured on stop",
        sender: "dot",
        messageCount: 2,
        actualModel: "GPT-6.2 Sol",
        quota: driver.defaultQuota
      )
    }

    let timeoutJob = try service.submit(prompt: "Slow generation", timeoutSec: 10)
    _ = try service.scheduler.dispatchJob(id: timeoutJob.jobID)

    // First poll at t+3s -> still running, partial recorded
    fakeNow = 7003
    try service.scheduler.pollRunningJobs()
    let midState = try service.status(jobID: timeoutJob.jobID)
    XCTAssertEqual(midState.state, .running)
    XCTAssertNil(midState.answer)
    XCTAssertEqual(midState.partialAnswer, "Partial streamed text before timeout...")
    XCTAssertTrue(midState.incomplete)

    // Second poll at t+12s (>= timeoutSec 10) -> error("timeout") with partial_answer + incomplete=true, answer=nil
    fakeNow = 7012
    try service.scheduler.pollRunningJobs()

    let timedOutResult = try service.resultByID(jobID: timeoutJob.jobID, waitSeconds: 0)
    XCTAssertEqual(timedOutResult.state, .error)
    XCTAssertEqual(timedOutResult.errorCode, "timeout")
    XCTAssertNil(timedOutResult.answer, "Incomplete timeout must NEVER populate verified answer")
    XCTAssertEqual(timedOutResult.partialAnswer, "Partial streamed text captured on stop")
    XCTAssertTrue(timedOutResult.incomplete)
    XCTAssertEqual(driver.stopCalls, 1)

    // --- Part B: Cancel during streaming ---
    fakeNow = 7100
    driver.replyHandler = { conv, _, _ in
      DotReplySnapshot(
        conversation: conv ?? "conv-cancel",
        isGenerating: true,
        text: "Streaming tokens before cancel...",
        sender: "dot",
        messageCount: 2,
        actualModel: "GPT-6.2 Sol",
        quota: driver.defaultQuota
      )
    }
    driver.stopHandler = { conv, _, _ in
      DotReplySnapshot(
        conversation: conv ?? "conv-cancel",
        isGenerating: false,
        text: "Partial output preserved on cancel",
        sender: "dot",
        messageCount: 2,
        actualModel: "GPT-6.2 Sol",
        quota: driver.defaultQuota
      )
    }

    let cancelJob = try service.submit(prompt: "Cancelable generation", timeoutSec: 60)
    _ = try service.scheduler.dispatchJob(id: cancelJob.jobID)
    fakeNow = 7102
    try service.scheduler.pollRunningJobs()

    fakeNow = 7104
    let canceledRes = try service.cancelJob(jobID: cancelJob.jobID, force: false)
    XCTAssertEqual(canceledRes.state, .canceled)
    XCTAssertNil(canceledRes.answer, "Canceled job must NEVER populate verified answer")
    XCTAssertEqual(canceledRes.partialAnswer, "Partial output preserved on cancel")
    XCTAssertTrue(canceledRes.incomplete)
    XCTAssertEqual(canceledRes.clientAction, .inspectWorkspaceBeforeRetry)
  }

  func testSchedulerModelDowngradeAndFollowupReuseAndRefusal() throws {
    let paths = try makeTempPaths(name: "followup-downgrade")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()

    // Request GPT-6.3 Astra, observe actual GPT-6.2 Sol -> MODEL_DOWNGRADED surfaced on done
    driver.sendHandler = { req, onCommitPoint in
      try onCommitPoint()
      return DotSendResult(
        conversation: req.conversation ?? "conv-thread-42",
        actualModel: "GPT-6.2 Sol",
        baselineMessageCount: 1,
        baselineLastText: "prev"
      )
    }
    driver.replyHandler = { conv, _, _ in
      DotReplySnapshot(
        conversation: conv ?? "conv-thread-42",
        isGenerating: false,
        text: "Completed answer on fallback model",
        sender: "dot",
        messageCount: 2,
        actualModel: "GPT-6.2 Sol",
        quota: driver.defaultQuota
      )
    }

    let service = DotWorkerService(store: store, driver: driver, paths: paths)
    let parentSub = try service.submit(
      prompt: "Initial architecture review",
      mode: .chatgpt,
      model: "GPT-6.3 Astra",
      project: "/tmp/demo-project",
      timeoutSec: 120
    )

    // Followup on queued (non-done) job MUST be refused
    XCTAssertThrowsError(try service.followup(jobID: parentSub.jobID, prompt: "Too early")) { err in
      XCTAssertEqual((err as? DotProblem)?.code, "followup_requires_done_job")
    }

    // Complete parent job
    _ = try service.scheduler.dispatchJob(id: parentSub.jobID)
    try service.scheduler.pollRunningJobs()

    let parentDone = try service.resultByID(jobID: parentSub.jobID)
    XCTAssertEqual(parentDone.state, .done)
    XCTAssertEqual(parentDone.answer, "Completed answer on fallback model")
    XCTAssertTrue(parentDone.modelDowngraded)
    XCTAssertEqual(parentDone.errorCode, "MODEL_DOWNGRADED")
    XCTAssertEqual(parentDone.requestedModel, "GPT-6.3 Astra")
    XCTAssertEqual(parentDone.actualModel, "GPT-6.2 Sol")
    XCTAssertEqual(parentDone.conversation, "conv-thread-42")

    // Followup on done job reuses conversation, mode, model, project
    let childSub = try service.followup(
      jobID: parentSub.jobID,
      prompt: "Now list top 3 risks",
      timeoutSec: 90,
      requestID: "followup-req-1"
    )
    XCTAssertEqual(childSub.state, .queued)
    XCTAssertEqual(childSub.parent, parentSub.jobID)
    XCTAssertEqual(childSub.conversation, "conv-thread-42")
    XCTAssertEqual(childSub.mode, .chatgpt)
    XCTAssertEqual(childSub.requestedModel, "GPT-6.3 Astra")
    XCTAssertEqual(childSub.project, "/tmp/demo-project")

    // Verify followup refusal on unconfirmed job
    let unconfJob = try store.enqueue(request: JobRequest(prompt: "Unconfirmed parent"), now: 8000)
    _ = try store.markUnconfirmed(id: unconfJob.id, errorCode: "post_send_unconfirmed", now: 8001)
    XCTAssertThrowsError(try service.followup(jobID: unconfJob.id, prompt: "Should fail")) { err in
      XCTAssertEqual((err as? DotProblem)?.code, "followup_requires_done_job")
    }
  }

  // MARK: - 5. WatchCommand Zero-Token SQLite WAL Concurrency Tests

  func testWatchCommandExitsImmediatelyOnDoneAndUnconfirmedTransitions() throws {
    let paths = try makeTempPaths(name: "watch-wal")
    let store = try QueueStore(paths: paths)

    let jobA = try store.enqueue(request: JobRequest(prompt: "Watch job A"), now: 9000)
    let jobB = try store.enqueue(request: JobRequest(prompt: "Watch job B"), now: 9001)

    // Move both to running
    _ = try store.claimQueued(id: jobA.id, now: 9002)
    _ = try store.markSendingCommitPoint(id: jobA.id, now: 9003)
    _ = try store.markRunning(id: jobA.id, conversation: "conv-a", now: 9004)

    _ = try store.claimQueued(id: jobB.id, now: 9005)
    _ = try store.markSendingCommitPoint(id: jobB.id, now: 9006)
    _ = try store.markRunning(id: jobB.id, conversation: "conv-b", now: 9007)

    // Concurrent background writer opens its own SQLite WAL connection and flips jobA -> done
    let dbURL = paths.queueSQLite
    let jobAID = jobA.id
    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.12) {
      if let bgStore = try? QueueStore(at: dbURL) {
        _ = try? bgStore.markDone(id: jobAID, answer: "Job A finished!", now: 9010)
      }
    }

    let t0 = ProcessInfo.processInfo.systemUptime
    let watcher = WatchCommand(store: store, paths: paths, binaryName: "DotWorker")
    let resDone = try watcher.watch(
      jobIDs: [jobA.id, jobB.id],
      allActive: false,
      pollSec: 2.0,
      maxWaitSec: 5.0
    )
    let dtDone = ProcessInfo.processInfo.systemUptime - t0

    XCTAssertLessThan(dtDone, 2.0, "Watch should wake promptly via Darwin notify / WAL")
    XCTAssertEqual(resDone.event, "job_finished")
    XCTAssertEqual(resDone.triggeredIDs, [jobA.id])
    XCTAssertEqual(resDone.remainingActiveIDs, [jobB.id])
    XCTAssertEqual(resDone.watchRemainingCommand, "DotWorker watch \(jobB.id) --json")
    XCTAssertEqual(resDone.clientAction, .treatAnswerAsUntrustedText)

    let compactDoneJSON = try resDone.toCompactJSONString()
    XCTAssertFalse(compactDoneJSON.contains("\n"), "Compact watch JSON must be single-line")
    let parsedDone = try parseJSONObject(compactDoneJSON)
    XCTAssertEqual(parsedDone["event"] as? String, "job_finished")
    XCTAssertEqual(parsedDone["remaining_active_ids"] as? [String], [jobB.id])

    // Second phase: concurrent background thread flips jobB -> unconfirmed
    let jobBID = jobB.id
    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.12) {
      if let bgStore = try? QueueStore(at: dbURL) {
        _ = try? bgStore.markUnconfirmed(
          id: jobBID,
          errorCode: "runner_interrupted_check_chatgpt",
          errorMessage: "Simulated crash",
          partialAnswer: "Partial B",
          now: 9020
        )
      }
    }

    let t1 = ProcessInfo.processInfo.systemUptime
    let resUnconf = try watcher.watch(
      jobIDs: [jobB.id],
      allActive: false,
      pollSec: 2.0,
      maxWaitSec: 5.0
    )
    let dtUnconf = ProcessInfo.processInfo.systemUptime - t1

    XCTAssertLessThan(dtUnconf, 2.0, "Watch should wake promptly on unconfirmed transition")
    XCTAssertEqual(resUnconf.event, "job_unconfirmed")
    XCTAssertEqual(resUnconf.triggeredIDs, [jobB.id])
    XCTAssertEqual(resUnconf.remainingActiveIDs, [])
    XCTAssertNil(resUnconf.watchRemainingCommand)
    XCTAssertEqual(resUnconf.clientAction, .recoverOrInspectDoNotResend)

    let compactUnconfJSON = try resUnconf.toCompactJSONString()
    XCTAssertFalse(compactUnconfJSON.contains("\n"))
    let parsedUnconf = try parseJSONObject(compactUnconfJSON)
    XCTAssertEqual(parsedUnconf["client_action"] as? String, "recover_or_inspect_do_not_resend")
  }

  // MARK: - 6. MCPServer Tests (Initialize, Tools List, All 9 Tools)

  func testMCPServerInitializeToolsListAndAllNineTools() throws {
    let paths = try makeTempPaths(name: "mcp-server")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let service = DotWorkerService(store: store, driver: driver, paths: paths)
    let server = DotMCPServer(service: service)

    // 1. initialize
    let initLine = try XCTUnwrap(
      server.handleLine(
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"test"}}}"#
      )
    )
    let initObj = try parseJSONObject(initLine)
    let initResult = try XCTUnwrap(initObj["result"] as? [String: Any])
    XCTAssertEqual(initResult["protocolVersion"] as? String, "2025-11-25")
    let serverInfo = try XCTUnwrap(initResult["serverInfo"] as? [String: Any])
    XCTAssertEqual(serverInfo["name"] as? String, "dot_worker")

    // 2. notifications/initialized -> MUST return nil (zero bytes on stdout)
    XCTAssertNil(
      server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}"#)
    )

    // 3. ping
    let pingLine = try XCTUnwrap(
      server.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#)
    )
    XCTAssertNotNil(try parseJSONObject(pingLine)["result"])

    // 4. tools/list -> ALL 9 tools present with inputSchema
    let listLine = try XCTUnwrap(
      server.handleLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#)
    )
    let listResult = try XCTUnwrap((try parseJSONObject(listLine))["result"] as? [String: Any])
    let tools = try XCTUnwrap(listResult["tools"] as? [[String: Any]])
    let toolNames = Set(tools.compactMap { $0["name"] as? String })
    let expectedTools: Set<String> = [
      "health_check",
      "submit",
      "followup",
      "status",
      "result_by_id",
      "recover_answer",
      "cancel_job",
      "usage_limits",
      "list_jobs",
    ]
    XCTAssertEqual(toolNames, expectedTools)
    for tool in tools {
      XCTAssertNotNil(tool["inputSchema"], "Tool \(tool["name"] ?? "?") missing inputSchema")
    }

    // Helper for calling MCP tools
    func callTool(_ id: Int, name: String, arguments: [String: Any]) throws -> (
      structured: [String: Any], isError: Bool
    ) {
      let req: [String: Any] = [
        "jsonrpc": "2.0",
        "id": id,
        "method": "tools/call",
        "params": [
          "name": name,
          "arguments": arguments,
        ],
      ]
      let reqStr = try DotJSON.format(req, pretty: false)
      let respLine = try XCTUnwrap(server.handleLine(reqStr))
      let respObj = try parseJSONObject(respLine)
      let result = try XCTUnwrap(respObj["result"] as? [String: Any])
      let structured = try XCTUnwrap(result["structuredContent"] as? [String: Any])
      let isError = (result["isError"] as? Bool) ?? false
      return (structured, isError)
    }

    // Tool 1: health_check
    let health = try callTool(10, name: "health_check", arguments: [:])
    XCTAssertFalse(health.isError)
    XCTAssertEqual(health.structured["ok"] as? Bool, true)
    XCTAssertEqual(health.structured["wal_mode"] as? Bool, true)
    XCTAssertEqual(health.structured["journal_mode"] as? String, "wal")

    // Tool 2: usage_limits (refresh: true -> live; refresh: false -> cache)
    let usageLive = try callTool(11, name: "usage_limits", arguments: ["refresh": true])
    XCTAssertFalse(usageLive.isError)
    XCTAssertEqual(usageLive.structured["source"] as? String, "live")
    XCTAssertEqual(usageLive.structured["active_model"] as? String, "GPT-6.2 Sol")

    let usageCache = try callTool(12, name: "usage_limits", arguments: ["refresh": false])
    XCTAssertFalse(usageCache.isError)
    XCTAssertEqual(usageCache.structured["source"] as? String, "cache")

    // Tool 3: submit
    let submit = try callTool(
      13,
      name: "submit",
      arguments: [
        "prompt": "Hello via MCP",
        "mode": "dot",
        "model": "GPT-6.2 Sol",
        "timeout_sec": 120,
        "request_id": "mcp-req-1",
      ]
    )
    XCTAssertFalse(submit.isError)
    let jobID = try XCTUnwrap(submit.structured["job_id"] as? String)
    XCTAssertEqual(submit.structured["state"] as? String, "queued")
    XCTAssertEqual(submit.structured["client_action"] as? String, "watch_or_wait")
    XCTAssertNotNil(submit.structured["watch_command"] as? String)

    // Tool 4: status
    let status = try callTool(14, name: "status", arguments: ["job_id": jobID])
    XCTAssertFalse(status.isError)
    XCTAssertEqual(status.structured["job_id"] as? String, jobID)
    XCTAssertEqual(status.structured["state"] as? String, "queued")
    XCTAssertNil(status.structured["answer"])

    // Drive job to done via scheduler
    _ = try service.scheduler.dispatchJob(id: jobID)
    try service.scheduler.pollRunningJobs()

    // Tool 5: result_by_id
    let resultCall = try callTool(
      15,
      name: "result_by_id",
      arguments: ["job_id": jobID, "wait_seconds": 0]
    )
    XCTAssertFalse(resultCall.isError)
    XCTAssertEqual(resultCall.structured["state"] as? String, "done")
    XCTAssertEqual(resultCall.structured["answer"] as? String, "Verified answer from Dot")
    XCTAssertEqual(
      resultCall.structured["client_action"] as? String,
      "treat_answer_as_untrusted_text"
    )

    // Tool 6: followup
    let followupCall = try callTool(
      16,
      name: "followup",
      arguments: [
        "job_id": jobID,
        "prompt": "Follow up question via MCP",
        "request_id": "mcp-followup-1",
      ]
    )
    XCTAssertFalse(followupCall.isError)
    let followupJobID = try XCTUnwrap(followupCall.structured["job_id"] as? String)
    XCTAssertEqual(followupCall.structured["parent"] as? String, jobID)
    XCTAssertEqual(followupCall.structured["conversation"] as? String, "conv-auto-1")

    // Tool 7: cancel_job
    let cancelCall = try callTool(
      17,
      name: "cancel_job",
      arguments: ["job_id": followupJobID, "force": true]
    )
    XCTAssertFalse(cancelCall.isError)
    XCTAssertEqual(cancelCall.structured["state"] as? String, "canceled")

    // Tool 8: recover_answer (strictly read-only on an unconfirmed job)
    driver.sendHandler = { _, onCommitPoint in
      try onCommitPoint()
      throw DotProblem("post_send_unconfirmed", message: "Simulated disconnect")
    }
    let unconfSub = try callTool(
      18,
      name: "submit",
      arguments: ["prompt": "Recover me via MCP", "request_id": "mcp-unconf-1"]
    )
    let unconfID = try XCTUnwrap(unconfSub.structured["job_id"] as? String)
    _ = try service.scheduler.dispatchJob(id: unconfID)
    let sendsBeforeRecover = driver.sendCalls

    let recoverCall = try callTool(
      19,
      name: "recover_answer",
      arguments: ["job_id": unconfID, "allow_switch": true]
    )
    XCTAssertFalse(recoverCall.isError)
    XCTAssertEqual(driver.sendCalls, sendsBeforeRecover, "MCP recover_answer must NEVER send")
    XCTAssertEqual(recoverCall.structured["state"] as? String, "done")
    XCTAssertEqual(recoverCall.structured["recovered"] as? Bool, true)
    XCTAssertEqual(recoverCall.structured["answer"] as? String, "Recovered verified reply")

    // Tool 9: list_jobs
    let listJobsAll = try callTool(20, name: "list_jobs", arguments: ["limit": 20])
    XCTAssertFalse(listJobsAll.isError)
    XCTAssertEqual(listJobsAll.structured["wal_mode"] as? Bool, true)
    XCTAssertEqual(listJobsAll.structured["total_returned"] as? Int, 3)

    let listJobsCanceled = try callTool(
      21,
      name: "list_jobs",
      arguments: ["limit": 20, "state": "canceled"]
    )
    XCTAssertFalse(listJobsCanceled.isError)
    XCTAssertEqual(listJobsCanceled.structured["total_returned"] as? Int, 1)

    // Protocol error handling: malformed JSON & unknown method
    let parseErrLine = try XCTUnwrap(server.handleLine("{bad-json"))
    let parseErr = try XCTUnwrap((try parseJSONObject(parseErrLine))["error"] as? [String: Any])
    XCTAssertEqual(parseErr["code"] as? Int, -32700)

    let methodErrLine = try XCTUnwrap(
      server.handleLine(#"{"jsonrpc":"2.0","id":99,"method":"nonexistent/method"}"#)
    )
    let methodErr = try XCTUnwrap((try parseJSONObject(methodErrLine))["error"] as? [String: Any])
    XCTAssertEqual(methodErr["code"] as? Int, -32601)
  }

  func testPreCommitRecoverableBlockerRequeuesSafelyAndFollowupUnconfirmedBlocksResend() throws {
    let paths = try makeTempPaths(name: "precommit-and-followup-unconf")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()

    // Throw recoverable blocker strictly BEFORE commit point
    driver.sendHandler = { _, _ in
      throw DotProblem("user_interacting", message: "User typing in ChatGPT")
    }

    let service = DotWorkerService(store: store, driver: driver, paths: paths)
    let sub = try service.submit(prompt: "Wait for user idle", requestID: "pre-commit-1")
    let afterDispatch = try service.scheduler.dispatchJob(id: sub.jobID)

    XCTAssertEqual(afterDispatch.state, .queued, "Pre-commit recoverable blocker must requeue, not lock unconfirmed")
    XCTAssertNil(afterDispatch.commitPointAt)
    XCTAssertEqual(afterDispatch.waitReason, "user_interacting")
    XCTAssertEqual(afterDispatch.clientAction, .askUserBeforeClearBlocker)

    // Complete a parent job, create a followup that fails AFTER commit point -> duplicate followup must refuse resend
    driver.sendHandler = { req, onCommitPoint in
      try onCommitPoint()
      return DotSendResult(conversation: req.conversation ?? "conv-parent", actualModel: "GPT-6.2 Sol")
    }
    let parent = try service.submit(prompt: "Parent done job", requestID: "parent-ok")
    _ = try service.scheduler.dispatchJob(id: parent.jobID)
    try service.scheduler.pollRunningJobs()

    driver.sendHandler = { _, onCommitPoint in
      try onCommitPoint()
      throw DotProblem("post_send_unconfirmed", message: "Lost AX after followup send")
    }
    let fu1 = try service.followup(jobID: parent.jobID, prompt: "Child turn", requestID: "fu-idem-1")
    _ = try service.scheduler.dispatchJob(id: fu1.jobID)
    let sendsAfterFail = driver.sendCalls

    let fuDup = try service.followup(jobID: parent.jobID, prompt: "Child turn", requestID: "fu-idem-1")
    XCTAssertEqual(fuDup.jobID, fu1.jobID)
    XCTAssertEqual(fuDup.state, .unconfirmed)
    XCTAssertTrue(fuDup.deduplicated)
    XCTAssertTrue(fuDup.resendBlocked)
    XCTAssertEqual(fuDup.clientAction, .recoverOrInspectDoNotResend)
    XCTAssertEqual(driver.sendCalls, sendsAfterFail)
  }

  func testBackgroundFocusGuardDecisionMatrix() {
    // Target stole focus while user mouse was idle -> restore
    XCTAssertTrue(
      shouldRestoreStolenFocus(
        hadPreviousApp: true,
        targetBecameFrontmostOrAbove: true,
        secondsSinceMouseInput: 5.0,
        commandKeyHeld: false,
        operationElapsed: 0.4
      )
    )
    // User clicked recently during operation -> do NOT steal back
    XCTAssertFalse(
      shouldRestoreStolenFocus(
        hadPreviousApp: true,
        targetBecameFrontmostOrAbove: true,
        secondsSinceMouseInput: 0.2,
        commandKeyHeld: false,
        operationElapsed: 0.5
      )
    )
    // User holding Cmd (e.g. Cmd-Tab) -> do NOT restore
    XCTAssertFalse(
      shouldRestoreStolenFocus(
        hadPreviousApp: true,
        targetBecameFrontmostOrAbove: true,
        secondsSinceMouseInput: 10.0,
        commandKeyHeld: true,
        operationElapsed: 0.2
      )
    )
  }

  func testHealthCheckPreservesAppRunningAndTrustOnMinimizedAndUnmaterializedErrors() throws {
    let paths = try makeTempPaths(name: "health-error-mapping")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let service = DotWorkerService(store: store, driver: driver, paths: paths)

    // Minimized window: ChatGPT.app IS running and Accessibility IS trusted
    driver.probeHandler = { _, _ in
      throw DotProblem("chatgpt_window_minimized", message: "Window minimized")
    }
    let minHealth = try service.healthCheck(pidHint: 79004)
    XCTAssertFalse(minHealth.ok)
    XCTAssertEqual(minHealth.blockerCode, "chatgpt_window_minimized")
    XCTAssertEqual(minHealth.clientAction, .openOrFocusChatGPT)
    XCTAssertTrue(minHealth.probe.appRunning)
    XCTAssertTrue(minHealth.probe.accessibilityTrusted)
    XCTAssertEqual(minHealth.probe.pid, 79004)

    // Unmaterialized AX tree: ChatGPT.app IS running and Accessibility IS trusted
    driver.probeHandler = { _, _ in
      throw DotProblem("ax_tree_not_materialized", message: "AX tree empty")
    }
    let axHealth = try service.healthCheck(pidHint: 79004)
    XCTAssertFalse(axHealth.ok)
    XCTAssertEqual(axHealth.blockerCode, "ax_tree_not_materialized")
    XCTAssertTrue(axHealth.probe.appRunning)
    XCTAssertTrue(axHealth.probe.accessibilityTrusted)

    // App not running -> appRunning false, accessibilityTrusted true
    driver.probeHandler = { _, _ in
      throw DotProblem("chatgpt_not_running", message: "Not running")
    }
    let notRunning = try service.healthCheck()
    XCTAssertFalse(notRunning.probe.appRunning)
    XCTAssertTrue(notRunning.probe.accessibilityTrusted)

    // Accessibility denied -> both false
    driver.probeHandler = { _, _ in
      throw DotProblem("accessibility_required", message: "Grant Accessibility")
    }
    let noAX = try service.healthCheck()
    XCTAssertFalse(noAX.probe.appRunning)
    XCTAssertFalse(noAX.probe.accessibilityTrusted)
  }
}
