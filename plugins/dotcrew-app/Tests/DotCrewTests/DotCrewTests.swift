import CoreGraphics
import Foundation
import ImageIO
import SQLite3
import UniformTypeIdentifiers
import XCTest
@testable import DotCrewCore

// MARK: - Deterministic Thread-Safe Mock AX Driver

private final class MockDotAXDriver: DotAXDriving {
  private let lock = NSLock()

  var probeHandler: ((String?, Int32?) throws -> DotProbeSnapshot)?
  var quotaHandler: ((String?, Int32?) throws -> QuotaSnapshot)?
  var sendHandler: ((JobRequest, () throws -> Void) throws -> DotSendResult)?
  var replyHandler: ((String?, String?, Int32?) throws -> DotReplySnapshot)?
  var recoverHandler: ((String?, String, Bool, String?, Int32?) throws -> DotRecoveryResult)?
  var stopHandler: ((String?, String?, Int32?) throws -> DotReplySnapshot)?
  var wakeHandler: ((String?, Int32?) throws -> Bool)?

  private var _probeCalls = 0
  private var _quotaCalls = 0
  private var _sendCalls = 0
  private var _replyCalls = 0
  private var _recoverCalls = 0
  private var _stopCalls = 0
  private var _wakeCalls = 0
  private var _sentRequests: [JobRequest] = []
  private var _lastRecoverAllowSwitch: Bool?

  var probeCalls: Int { lock.withLock { _probeCalls } }
  var quotaCalls: Int { lock.withLock { _quotaCalls } }
  var sendCalls: Int { lock.withLock { _sendCalls } }
  var replyCalls: Int { lock.withLock { _replyCalls } }
  var recoverCalls: Int { lock.withLock { _recoverCalls } }
  var stopCalls: Int { lock.withLock { _stopCalls } }
  var wakeCalls: Int { lock.withLock { _wakeCalls } }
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

  func wakeOrUnminimizeTarget(windowTitleHint: String?, pidHint: Int32?) throws -> Bool {
    lock.withLock { _wakeCalls += 1 }
    if let handler = wakeHandler {
      return try handler(windowTitleHint, pidHint)
    }
    return true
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

final class DotCrewTests: XCTestCase {
  private var tempDirs: [URL] = []

  override func tearDown() {
    let fm = FileManager.default
    for dir in tempDirs {
      try? fm.removeItem(at: dir)
    }
    tempDirs.removeAll()
    super.tearDown()
  }

  private func makeTempDir(name: String = UUID().uuidString) throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("dotcrew-tests-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    tempDirs.append(dir)
    return dir
  }

  private func makeTempPaths(name: String = UUID().uuidString) throws -> DotCrewPaths {
    DotCrewPaths(dataDir: try makeTempDir(name: name))
  }

  private func repoRootURL() -> URL {
    // Tests/DotCrewTests/DotCrewTests.swift -> plugins/dotcrew-app -> plugins -> repo root
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  private func evidenceReportURL() -> URL {
    repoRootURL().appendingPathComponent("evidence/report.json")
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
    let service = DotCrewService(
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

    let service = DotCrewService(store: store, driver: driver, paths: paths)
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

    let upgrade = QuotaDetector.parseQuotaBanner("升级订阅以继续", referenceDate: refDate, timeZone: tz)
    XCTAssertTrue(upgrade.upgradeRequired)
    XCTAssertTrue(upgrade.exhausted)
    XCTAssertEqual(upgrade.bannerText, "升级订阅以继续")

    let cnBanner = "你的使用额度已用尽，将于 12月27日 8:12 恢复。"
    let cnParsed = QuotaDetector.parseQuotaBanner(cnBanner, referenceDate: refDate, timeZone: tz)
    XCTAssertTrue(cnParsed.exhausted)
    XCTAssertFalse(cnParsed.upgradeRequired)
    XCTAssertEqual(cnParsed.bannerText, cnBanner)
    XCTAssertEqual(cnParsed.resetAtRaw, "12月27日 8:12")
    XCTAssertEqual(cnParsed.resetAtISO, "2026-12-27T08:12:00+08:00")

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

    let exactMatch = QuotaDetector.detectModelDowngrade(
      requested: "GPT-6.2 Sol",
      actual: "gpt-6.2-sol"
    )
    XCTAssertFalse(exactMatch.downgraded)
    XCTAssertNil(exactMatch.errorCode)

    let autoMatch = QuotaDetector.detectModelDowngrade(
      requested: "auto",
      actual: "GPT-6.2 Sol"
    )
    XCTAssertFalse(autoMatch.downgraded)
    XCTAssertNil(autoMatch.errorCode)
  }

  // MARK: - 4. Scheduler Policy Tests

  func testSchedulerQuotaExhaustedAndLockedModelFailFastBeforeSend() throws {
    let paths = try makeTempPaths(name: "quota-failfast")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()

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

    let service = DotCrewService(store: store, driver: driver, paths: paths)
    let exhaustedRes = try service.submit(prompt: "Run deep analysis", model: "GPT-6.2 Sol")
    XCTAssertEqual(exhaustedRes.state, .error)
    XCTAssertEqual(exhaustedRes.errorCode, "quota_exhausted")
    XCTAssertEqual(exhaustedRes.clientAction, .switchModelOrWaitQuota)
    XCTAssertEqual(exhaustedRes.resetAtRaw, "12月27日 8:12")
    XCTAssertEqual(exhaustedRes.availableModels, ["GPT-6.2 Sol"])
    XCTAssertEqual(exhaustedRes.lockedModels, ["GPT-6.3 Astra"])
    XCTAssertEqual(driver.sendCalls, 0, "Pre-send quota fail-fast must NEVER invoke sendPrompt")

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
    let service = DotCrewService(
      store: store,
      driver: driver,
      paths: paths,
      clock: { fakeNow }
    )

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

    fakeNow = 7003
    try service.scheduler.pollRunningJobs()
    let midState = try service.status(jobID: timeoutJob.jobID)
    XCTAssertEqual(midState.state, .running)
    XCTAssertNil(midState.answer)
    XCTAssertEqual(midState.partialAnswer, "Partial streamed text before timeout...")
    XCTAssertTrue(midState.incomplete)

    fakeNow = 7012
    try service.scheduler.pollRunningJobs()

    let timedOutResult = try service.resultByID(jobID: timeoutJob.jobID, waitSeconds: 0)
    XCTAssertEqual(timedOutResult.state, .error)
    XCTAssertEqual(timedOutResult.errorCode, "timeout")
    XCTAssertNil(timedOutResult.answer, "Incomplete timeout must NEVER populate verified answer")
    XCTAssertEqual(timedOutResult.partialAnswer, "Partial streamed text captured on stop")
    XCTAssertTrue(timedOutResult.incomplete)
    XCTAssertEqual(driver.stopCalls, 1)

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

    let service = DotCrewService(store: store, driver: driver, paths: paths)
    let parentSub = try service.submit(
      prompt: "Initial architecture review",
      mode: .chatgpt,
      model: "GPT-6.3 Astra",
      project: "/tmp/demo-project",
      timeoutSec: 120
    )

    XCTAssertThrowsError(try service.followup(jobID: parentSub.jobID, prompt: "Too early")) { err in
      XCTAssertEqual((err as? DotProblem)?.code, "followup_requires_done_job")
    }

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

    _ = try store.claimQueued(id: jobA.id, now: 9002)
    _ = try store.markSendingCommitPoint(id: jobA.id, now: 9003)
    _ = try store.markRunning(id: jobA.id, conversation: "conv-a", now: 9004)

    _ = try store.claimQueued(id: jobB.id, now: 9005)
    _ = try store.markSendingCommitPoint(id: jobB.id, now: 9006)
    _ = try store.markRunning(id: jobB.id, conversation: "conv-b", now: 9007)

    let dbURL = paths.queueSQLite
    let jobAID = jobA.id
    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.12) {
      if let bgStore = try? QueueStore(at: dbURL) {
        _ = try? bgStore.markDone(id: jobAID, answer: "Job A finished!", now: 9010)
      }
    }

    let t0 = ProcessInfo.processInfo.systemUptime
    let watcher = WatchCommand(store: store, paths: paths)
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
    XCTAssertEqual(resDone.watchRemainingCommand, "dotcrew watch \(jobB.id) --json")
    XCTAssertEqual(resDone.clientAction, .treatAnswerAsUntrustedText)

    let compactDoneJSON = try resDone.toCompactJSONString()
    XCTAssertFalse(compactDoneJSON.contains("\n"), "Compact watch JSON must be single-line")
    let parsedDone = try parseJSONObject(compactDoneJSON)
    XCTAssertEqual(parsedDone["event"] as? String, "job_finished")
    XCTAssertEqual(parsedDone["remaining_active_ids"] as? [String], [jobB.id])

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

  // MARK: - 6. MCPServer Core 9 Tools + SEP-1865 MCP App Protocol Tests

  func testMCPServerInitializeToolsListAndCoreTools() throws {
    let paths = try makeTempPaths(name: "mcp-server")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let service = DotCrewService(store: store, driver: driver, paths: paths)
    let server = DotCrewMCPServer(service: service)

    // 1. initialize -> DotCrew v0.2.4 with tools + resources capabilities
    let initLine = try XCTUnwrap(
      server.handleLine(
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"test"}}}"#
      )
    )
    let initObj = try parseJSONObject(initLine)
    let initResult = try XCTUnwrap(initObj["result"] as? [String: Any])
    XCTAssertEqual(initResult["protocolVersion"] as? String, "2025-11-25")
    let serverInfo = try XCTUnwrap(initResult["serverInfo"] as? [String: Any])
    XCTAssertEqual(serverInfo["name"] as? String, "dotcrew")
    XCTAssertEqual(serverInfo["version"] as? String, "0.2.4")
    let capabilities = try XCTUnwrap(initResult["capabilities"] as? [String: Any])
    XCTAssertNotNil(capabilities["tools"])
    XCTAssertNotNil(capabilities["resources"])

    // 2. notifications/initialized -> MUST return nil (zero bytes on stdout)
    XCTAssertNil(
      server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}"#)
    )

    // 3. ping
    let pingLine = try XCTUnwrap(
      server.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#)
    )
    XCTAssertNotNil(try parseJSONObject(pingLine)["result"])

    // 4. tools/list -> ALL 14 tools present with inputSchema + SEP-1865 _meta
    let listLine = try XCTUnwrap(
      server.handleLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#)
    )
    let listResult = try XCTUnwrap((try parseJSONObject(listLine))["result"] as? [String: Any])
    let tools = try XCTUnwrap(listResult["tools"] as? [[String: Any]])
    let toolNames = Set(tools.compactMap { $0["name"] as? String })
    let expectedTools: Set<String> = [
      "open_dotcrew_panel",
      "cadence_audit",
      "health_check",
      "submit",
      "followup",
      "chatgpt_chat",
      "generate_image",
      "status",
      "result_by_id",
      "recover_answer",
      "cancel_job",
      "usage_limits",
      "list_jobs",
      "dotcrew_ui_action",
    ]
    XCTAssertEqual(toolNames, expectedTools)
    for tool in tools {
      XCTAssertNotNil(tool["inputSchema"], "Tool \(tool["name"] ?? "?") missing inputSchema")
    }

    // Verify open_dotcrew_panel entrypoint metadata (aux_pane + global)
    let openPanelTool = try XCTUnwrap(tools.first { ($0["name"] as? String) == "open_dotcrew_panel" })
    let openMeta = try XCTUnwrap(openPanelTool["_meta"] as? [String: Any])
    let openUIMeta = try XCTUnwrap(openMeta["ui"] as? [String: Any])
    XCTAssertEqual(openUIMeta["resourceUri"] as? String, MCPAppUI.panelURI)
    let agyUI = try XCTUnwrap(openMeta["com.google.antigravity/ui"] as? [String: Any])
    let entrypoints = try XCTUnwrap(agyUI["entrypoints"] as? [[String: Any]])
    let entryTypes = Set(entrypoints.compactMap { $0["type"] as? String })
    XCTAssertTrue(entryTypes.contains("aux_pane"))
    XCTAssertTrue(entryTypes.contains("global"))
    let auxPane = try XCTUnwrap(entrypoints.first { ($0["type"] as? String) == "aux_pane" })
    XCTAssertEqual(auxPane["hideFloatingComposer"] as? Bool, true)

    // Verify dotcrew_ui_action is app-only visibility
    let uiActionTool = try XCTUnwrap(tools.first { ($0["name"] as? String) == "dotcrew_ui_action" })
    let uiActionMeta = try XCTUnwrap(uiActionTool["_meta"] as? [String: Any])
    let uiActionUI = try XCTUnwrap(uiActionMeta["ui"] as? [String: Any])
    XCTAssertEqual(uiActionUI["visibility"] as? [String], ["app"])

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

    // Tool 2: usage_limits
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
    XCTAssertTrue((submit.structured["watch_command"] as? String)?.hasPrefix("dotcrew watch ") == true)

    // Tool 4: status
    let status = try callTool(14, name: "status", arguments: ["job_id": jobID])
    XCTAssertFalse(status.isError)
    XCTAssertEqual(status.structured["job_id"] as? String, jobID)
    XCTAssertEqual(status.structured["state"] as? String, "queued")
    XCTAssertNil(status.structured["answer"])

    service.scheduler.dotQuietWindowSec = 0
    service.scheduler.dotAckGraceSec = 0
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

    // Tool 8: recover_answer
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

    driver.sendHandler = { _, _ in
      throw DotProblem("user_interacting", message: "User typing in ChatGPT")
    }

    let service = DotCrewService(store: store, driver: driver, paths: paths)
    service.scheduler.dotQuietWindowSec = 0
    service.scheduler.dotAckGraceSec = 0
    let sub = try service.submit(prompt: "Wait for user idle", requestID: "pre-commit-1")
    let afterDispatch = try service.scheduler.dispatchJob(id: sub.jobID)

    XCTAssertEqual(afterDispatch.state, .queued, "Pre-commit recoverable blocker must requeue, not lock unconfirmed")
    XCTAssertNil(afterDispatch.commitPointAt)
    XCTAssertEqual(afterDispatch.waitReason, "user_interacting")
    XCTAssertEqual(afterDispatch.clientAction, .askUserBeforeClearBlocker)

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
    XCTAssertTrue(
      shouldRestoreStolenFocus(
        hadPreviousApp: true,
        targetBecameFrontmostOrAbove: true,
        secondsSinceMouseInput: 5.0,
        commandKeyHeld: false,
        operationElapsed: 0.4
      )
    )
    XCTAssertFalse(
      shouldRestoreStolenFocus(
        hadPreviousApp: true,
        targetBecameFrontmostOrAbove: true,
        secondsSinceMouseInput: 0.2,
        commandKeyHeld: false,
        operationElapsed: 0.5
      )
    )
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
    let service = DotCrewService(store: store, driver: driver, paths: paths)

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

    driver.probeHandler = { _, _ in
      throw DotProblem("ax_tree_not_materialized", message: "AX tree empty")
    }
    let axHealth = try service.healthCheck(pidHint: 79004)
    XCTAssertFalse(axHealth.ok)
    XCTAssertEqual(axHealth.blockerCode, "ax_tree_not_materialized")
    XCTAssertTrue(axHealth.probe.appRunning)
    XCTAssertTrue(axHealth.probe.accessibilityTrusted)

    driver.probeHandler = { _, _ in
      throw DotProblem("chatgpt_not_running", message: "Not running")
    }
    let notRunning = try service.healthCheck()
    XCTAssertFalse(notRunning.probe.appRunning)
    XCTAssertTrue(notRunning.probe.accessibilityTrusted)

    driver.probeHandler = { _, _ in
      throw DotProblem("accessibility_required", message: "Grant Accessibility")
    }
    let noAX = try service.healthCheck()
    XCTAssertFalse(noAX.probe.appRunning)
    XCTAssertFalse(noAX.probe.accessibilityTrusted)
  }

  // MARK: - 7. Wave 2: DotCrewPaths Legacy Migration & Settings Backwards Compatibility

  func testDotCrewPathsEnvPrecedenceAndLegacyDotWorkerMigration() throws {
    let fakeHome = try makeTempDir(name: "fake-home")
    let fm = FileManager.default

    // Env precedence: DOTCREW_DATA_DIR > DOT_WORKER_DATA_DIR > ~/Library/Application Support/DotCrew
    let defaultDir = DotCrewPaths.defaultDataDir(environment: [:], homeDirectory: fakeHome)
    XCTAssertEqual(
      defaultDir.path,
      fakeHome.appendingPathComponent("Library/Application Support/DotCrew").path
    )
    let legacyEnvDir = DotCrewPaths.defaultDataDir(
      environment: ["DOT_WORKER_DATA_DIR": "/tmp/legacy-env-dir"],
      homeDirectory: fakeHome
    )
    XCTAssertEqual(legacyEnvDir.path, "/tmp/legacy-env-dir")

    let primaryEnvDir = DotCrewPaths.defaultDataDir(
      environment: [
        "DOTCREW_DATA_DIR": "/tmp/primary-env-dir",
        "DOT_WORKER_DATA_DIR": "/tmp/legacy-env-dir",
      ],
      homeDirectory: fakeHome
    )
    XCTAssertEqual(primaryEnvDir.path, "/tmp/primary-env-dir")

    // Populate legacy ~/Library/Application Support/Dot Worker with a marker queue file
    let legacyDir = DotCrewPaths.legacyDataDir(homeDirectory: fakeHome)
    try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
    let markerData = Data("legacy-queue-marker".utf8)
    try markerData.write(to: legacyDir.appendingPathComponent("marker.txt"))

    // Skipped when custom env dir is explicitly set
    let skipped = DotCrewPaths.migrateLegacyStorageIfNeeded(
      environment: ["DOTCREW_DATA_DIR": "/tmp/custom"],
      homeDirectory: fakeHome,
      fileManager: fm
    )
    XCTAssertFalse(skipped)
    XCTAssertTrue(fm.fileExists(atPath: legacyDir.path))
    XCTAssertFalse(fm.fileExists(atPath: defaultDir.path))

    // Performs one-time migration when env unset and target absent
    let migrated = DotCrewPaths.migrateLegacyStorageIfNeeded(
      environment: [:],
      homeDirectory: fakeHome,
      fileManager: fm
    )
    XCTAssertTrue(migrated)
    XCTAssertFalse(fm.fileExists(atPath: legacyDir.path))
    XCTAssertTrue(fm.fileExists(atPath: defaultDir.appendingPathComponent("marker.txt").path))

    // Second migration call is a no-op
    let migratedAgain = DotCrewPaths.migrateLegacyStorageIfNeeded(
      environment: [:],
      homeDirectory: fakeHome,
      fileManager: fm
    )
    XCTAssertFalse(migratedAgain)

    // v0.1 settings JSON (without report_path/plan_paths) decodes cleanly
    let v1JSON = """
      {
        "default_mode": "chatgpt",
        "default_model": "GPT-6.2 Sol",
        "default_timeout_sec": 300,
        "max_running": 1,
        "queue_expire_sec": 3600,
        "retention_days": 14,
        "retention_max_jobs": 250
      }
      """
    let decodedV1 = try JSONDecoder().decode(DotCrewSettings.self, from: Data(v1JSON.utf8))
    XCTAssertEqual(decodedV1.defaultMode, .chatgpt)
    XCTAssertNil(decodedV1.reportPath)
    XCTAssertEqual(decodedV1.planPaths, [])

    // v0.2 settings with reportPath & planPaths round-trips cleanly
    let v2Settings = DotCrewSettings(
      defaultMode: .dot,
      reportPath: "evidence/report.json",
      planPaths: ["examples/plan.json"]
    )
    let settingsFile = defaultDir.appendingPathComponent("settings.json")
    try v2Settings.save(to: settingsFile)
    let reloaded = DotCrewSettings.load(from: settingsFile)
    XCTAssertEqual(reloaded.reportPath, "evidence/report.json")
    XCTAssertEqual(reloaded.planPaths, ["examples/plan.json"])
  }

  // MARK: - 8. Wave 2: CadenceAuditEngine Real evidence/report.json Exact Math

  func testCadenceAuditEngineExactMathOnRealEvidenceReport() throws {
    let reportURL = evidenceReportURL()
    XCTAssertTrue(
      FileManager.default.fileExists(atPath: reportURL.path),
      "Real evidence/report.json must exist at \(reportURL.path)"
    )

    let tz = TimeZone(identifier: "Asia/Shanghai")!
    let report = CadenceAuditEngine.audit(
      store: nil,
      reportPath: reportURL.path,
      requestedSource: .reportJSON,
      daysWindow: 30,
      timeZone: tz
    )

    XCTAssertEqual(report.source, .reportJSON)
    XCTAssertEqual(report.requestedSource, .reportJSON)
    XCTAssertFalse(report.timeline.isEmpty)
    XCTAssertFalse(report.axisTicks.isEmpty)

    // Verify Panel B: AAAI exact real math
    let aaai = try XCTUnwrap(
      report.clockMatrices.first(where: { $0.projectID == "aaai" }),
      "AAAI clock matrix missing"
    )
    XCTAssertEqual(aaai.totalRounds, 100)
    XCTAssertEqual(aaai.spanLabel, "199h 59m")
    XCTAssertEqual(aaai.medianIntervalMinutes, 120.0)
    XCTAssertEqual(aaai.nightRounds, 32)
    XCTAssertEqual(aaai.dayRounds, 68)
    XCTAssertEqual(aaai.nightRounds + aaai.dayRounds, 100)
    XCTAssertEqual(aaai.expectedFullDayRounds, 12)
    XCTAssertEqual(aaai.consecutiveFullDays, 7)
    XCTAssertEqual(aaai.postFirstDayRounds, 92)
    XCTAssertTrue(aaai.zeroMissAfterFirstDay)

    // Verify 12/10 4h gap annotation in AAAI clock matrix
    let dec10 = try XCTUnwrap(aaai.days.first { $0.label == "12/10" })
    XCTAssertTrue(
      dec10.gaps.contains(where: { $0.label == "4h" && abs($0.gapMinutes - 240.0) < 0.5 }),
      "Expected 4h (240m) gap on 12/10 in AAAI matrix, got: \(dec10.gaps)"
    )

    // Verify Panel B: Spider exact real math
    let spider = try XCTUnwrap(
      report.clockMatrices.first(where: { $0.projectID == "spider" }),
      "Spider clock matrix missing"
    )
    XCTAssertEqual(spider.totalRounds, 48)
    XCTAssertEqual(spider.spanLabel, "36h 28m")
    XCTAssertEqual(spider.nightRounds, 17)
    XCTAssertEqual(spider.dayRounds, 31)
    XCTAssertEqual(spider.nightRounds + spider.dayRounds, 48)
    let spiderMedian = try XCTUnwrap(spider.medianIntervalMinutes)
    XCTAssertEqual(spiderMedian, 32.6, accuracy: 0.15)

    // Verify Panel C: Booktabs rhythm comparison rows
    let aaaiRow = try XCTUnwrap(report.rhythmRows.first { $0.id == "aaai" })
    XCTAssertTrue(aaaiRow.outputLabel.contains("110"))
    XCTAssertTrue(aaaiRow.medianIntervalLabel.contains("120"))

    let spiderRow = try XCTUnwrap(report.rhythmRows.first { $0.id == "spider" })
    XCTAssertTrue(spiderRow.outputLabel.contains("+1587"))
    XCTAssertTrue(spiderRow.spanLabel.contains("36h 28m"))
    XCTAssertTrue(spiderRow.medianIntervalLabel.contains("32.6"))

    // Verify Panel A timeline contains core report projects with normalized fractions in [0, 1]
    let timelineIDs = Set(report.timeline.map(\.id))
    XCTAssertTrue(timelineIDs.contains("aaai"))
    XCTAssertTrue(timelineIDs.contains("spider"))
    XCTAssertTrue(timelineIDs.contains("audio"))
    XCTAssertTrue(timelineIDs.contains("botstudio"))
    for item in report.timeline {
      XCTAssertGreaterThanOrEqual(item.startFraction, 0.0)
      XCTAssertLessThanOrEqual(item.endFraction, 1.0)
      XCTAssertGreaterThanOrEqual(item.endFraction, item.startFraction)
    }
  }

  // MARK: - 9. Wave 2: Live SQLite Cadence Merge, Empty Honesty & Plan Parsing

  func testCadenceAuditEngineLiveSQLiteMergeAndEmptyHonesty() throws {
    let paths = try makeTempPaths(name: "cadence-live-merge")
    let store = try QueueStore(paths: paths)
    let tz = TimeZone(identifier: "Asia/Shanghai")!
    let (nowDate, _) = makeShanghaiDate(year: 2026, month: 12, day: 24, hour: 12, minute: 0)

    // Empty store + no report -> honest `.empty` source (never fabricates live data)
    let emptyAudit = CadenceAuditEngine.audit(
      store: store,
      reportPath: nil,
      requestedSource: .combined,
      autoDiscoverReport: false,
      timeZone: tz,
      now: nowDate
    )
    XCTAssertEqual(emptyAudit.source, .empty)
    XCTAssertEqual(emptyAudit.liveJobCount, 0)
    XCTAssertTrue(emptyAudit.timeline.isEmpty)

    // Insert 4 live jobs: 2 night (01:30, 05:15) and 2 day (09:00, 11:30) on 2026-12-24
    let timestamps: [(Int, Int, String)] = [
      (1, 30, "proj-alpha"),
      (5, 15, "proj-alpha"),
      (9, 0, "proj-alpha"),
      (11, 30, "proj-beta"),
    ]
    for (idx, entry) in timestamps.enumerated() {
      let (d, _) = makeShanghaiDate(
        year: 2026,
        month: 12,
        day: 24,
        hour: entry.0,
        minute: entry.1
      )
      let ts = d.timeIntervalSince1970
      let job = try store.enqueue(
        request: JobRequest(prompt: "Live cadence turn \(idx)", project: entry.2),
        now: ts
      )
      _ = try store.claimQueued(id: job.id, now: ts + 1)
      _ = try store.markSendingCommitPoint(id: job.id, now: ts + 2)
      _ = try store.markDone(id: job.id, answer: "ok-\(idx)", now: ts + 20)
    }

    // Verify QueueStore.cadenceJobs returns chronological order
    let cadenceJobs = try store.cadenceJobs(sinceDays: 30, now: nowDate.timeIntervalSince1970)
    XCTAssertEqual(cadenceJobs.count, 4)
    for i in 0..<(cadenceJobs.count - 1) {
      XCTAssertLessThanOrEqual(cadenceJobs[i].created, cadenceJobs[i + 1].created)
    }

    // Live-only audit
    let liveAudit = CadenceAuditEngine.audit(
      store: store,
      reportPath: nil,
      requestedSource: .live,
      daysWindow: 30,
      autoDiscoverReport: false,
      timeZone: tz,
      now: nowDate
    )
    XCTAssertEqual(liveAudit.source, .live)
    XCTAssertEqual(liveAudit.liveJobCount, 4)
    let liveMatrix = try XCTUnwrap(
      liveAudit.clockMatrices.first(where: { $0.projectID == "dotcrew_queue" })
    )
    XCTAssertEqual(liveMatrix.totalRounds, 4)
    XCTAssertEqual(liveMatrix.nightRounds, 2)
    XCTAssertEqual(liveMatrix.dayRounds, 2)

    // Combined audit merges real report.json + live SQLite queue
    let combined = CadenceAuditEngine.audit(
      store: store,
      reportPath: evidenceReportURL().path,
      requestedSource: .combined,
      daysWindow: 30,
      timeZone: tz,
      now: nowDate
    )
    XCTAssertEqual(combined.source, .combined)
    XCTAssertEqual(combined.liveJobCount, 4)
    XCTAssertNotNil(combined.clockMatrices.first(where: { $0.projectID == "aaai" }))
    XCTAssertNotNil(combined.clockMatrices.first(where: { $0.projectID == "spider" }))
    let combinedQueue = try XCTUnwrap(
      combined.clockMatrices.first(where: { $0.projectID == "dotcrew_queue" })
    )
    XCTAssertEqual(combinedQueue.totalRounds, 4)

    // Verify dotloop plan.json parsing
    let planURL = repoRootURL().appendingPathComponent("examples/plan.json")
    if FileManager.default.fileExists(atPath: planURL.path) {
      let parsedPlan = try XCTUnwrap(CadenceAuditEngine.parsePlanFile(at: planURL))
      XCTAssertGreaterThan(parsedPlan.total, 0)
    }
  }

  // MARK: - 10. Wave 2: SEP-1865 MCP App Resources, open_dotcrew_panel, cadence_audit & dotcrew_ui_action

  func testSEP1865ResourcesPanelCadenceAuditAndUIActionTools() throws {
    let paths = try makeTempPaths(name: "sep1865-mcp-app")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let settings = DotCrewSettings(reportPath: evidenceReportURL().path)
    let service = DotCrewService(store: store, driver: driver, paths: paths, settings: settings)
    let server = DotCrewMCPServer(service: service)

    // 1. resources/list advertises both ui://dotcrew/panel.html and ui://dotcrew/card.html
    let resListLine = try XCTUnwrap(
      server.handleLine(#"{"jsonrpc":"2.0","id":101,"method":"resources/list"}"#)
    )
    let resListResult = try XCTUnwrap(
      (try parseJSONObject(resListLine))["result"] as? [String: Any]
    )
    let resources = try XCTUnwrap(resListResult["resources"] as? [[String: Any]])
    XCTAssertEqual(resources.count, 2)
    let panelRes = try XCTUnwrap(resources.first { ($0["uri"] as? String) == "ui://dotcrew/panel.html" })
    XCTAssertEqual(panelRes["mimeType"] as? String, "text/html;profile=mcp-app")
    let cardRes = try XCTUnwrap(resources.first { ($0["uri"] as? String) == "ui://dotcrew/card.html" })
    XCTAssertEqual(cardRes["mimeType"] as? String, "text/html;profile=mcp-app")

    // 2. resources/read returns self-contained HTML with SEP-1865 bridge and zero external scripts
    let resReadLine = try XCTUnwrap(
      server.handleLine(
        #"{"jsonrpc":"2.0","id":102,"method":"resources/read","params":{"uri":"ui://dotcrew/panel.html"}}"#
      )
    )
    let resReadResult = try XCTUnwrap(
      (try parseJSONObject(resReadLine))["result"] as? [String: Any]
    )
    let contents = try XCTUnwrap(resReadResult["contents"] as? [[String: Any]])
    XCTAssertEqual(contents.count, 1)
    XCTAssertEqual(contents[0]["uri"] as? String, "ui://dotcrew/panel.html")
    XCTAssertEqual(contents[0]["mimeType"] as? String, "text/html;profile=mcp-app")
    let html = try XCTUnwrap(contents[0]["text"] as? String)
    XCTAssertTrue(html.contains("AUTOLOOP"))
    XCTAssertTrue(html.contains("ui/initialize"))
    XCTAssertTrue(html.contains("dotcrew_ui_action"))
    XCTAssertFalse(html.contains("<script src=\"http"), "MCP App HTML must have zero external scripts")
    XCTAssertFalse(html.contains("href=\"http"), "MCP App HTML must have zero external stylesheets")

    // Unknown resource URI -> JSON-RPC -32002
    let resMissingLine = try XCTUnwrap(
      server.handleLine(
        #"{"jsonrpc":"2.0","id":103,"method":"resources/read","params":{"uri":"ui://dotcrew/nope.html"}}"#
      )
    )
    let resMissingErr = try XCTUnwrap(
      (try parseJSONObject(resMissingLine))["error"] as? [String: Any]
    )
    XCTAssertEqual(resMissingErr["code"] as? Int, -32002)

    func callTool(_ id: Int, name: String, arguments: [String: Any]) throws -> (
      structured: [String: Any], isError: Bool
    ) {
      let req: [String: Any] = [
        "jsonrpc": "2.0",
        "id": id,
        "method": "tools/call",
        "params": ["name": name, "arguments": arguments],
      ]
      let line = try XCTUnwrap(server.handleLine(try DotJSON.format(req, pretty: false)))
      let obj = try parseJSONObject(line)
      let result = try XCTUnwrap(obj["result"] as? [String: Any])
      let structured = try XCTUnwrap(result["structuredContent"] as? [String: Any])
      let isError = (result["isError"] as? Bool) ?? false
      return (structured, isError)
    }

    // 3. open_dotcrew_panel with empty {} arguments returns full DotCrewDashboardPayload
    let openPanel = try callTool(104, name: "open_dotcrew_panel", arguments: [:])
    XCTAssertFalse(openPanel.isError)
    XCTAssertEqual(openPanel.structured["version"] as? String, "0.2.4")
    XCTAssertNotNil(openPanel.structured["health"] as? [String: Any])
    XCTAssertNotNil(openPanel.structured["usage"] as? [String: Any])
    let panelCadence = try XCTUnwrap(openPanel.structured["cadence"] as? [String: Any])
    let panelMatrices = try XCTUnwrap(panelCadence["clock_matrices"] as? [[String: Any]])
    XCTAssertNotNil(panelMatrices.first(where: { ($0["project_id"] as? String) == "aaai" }))
    XCTAssertNotNil(panelMatrices.first(where: { ($0["project_id"] as? String) == "spider" }))

    // 4. cadence_audit tool returns exact real report.json metrics
    let cadenceCall = try callTool(
      105,
      name: "cadence_audit",
      arguments: [
        "report_path": evidenceReportURL().path,
        "source": "report_json",
      ]
    )
    XCTAssertFalse(cadenceCall.isError)
    XCTAssertEqual(cadenceCall.structured["source"] as? String, "report_json")
    let matrices = try XCTUnwrap(cadenceCall.structured["clock_matrices"] as? [[String: Any]])
    let aaaiDict = try XCTUnwrap(matrices.first(where: { ($0["project_id"] as? String) == "aaai" }))
    let spiderDict = try XCTUnwrap(
      matrices.first(where: { ($0["project_id"] as? String) == "spider" })
    )
    XCTAssertEqual(aaaiDict["total_rounds"] as? Int, 100)
    XCTAssertEqual(aaaiDict["night_rounds"] as? Int, 32)
    XCTAssertEqual(aaaiDict["day_rounds"] as? Int, 68)
    XCTAssertEqual(spiderDict["total_rounds"] as? Int, 48)

    // 5. dotcrew_ui_action: refresh, switch_source, select_project
    let refreshAction = try callTool(106, name: "dotcrew_ui_action", arguments: ["action": "refresh"])
    XCTAssertFalse(refreshAction.isError)
    XCTAssertEqual(refreshAction.structured["ok"] as? Bool, true)
    XCTAssertNotNil(refreshAction.structured["dashboard"] as? [String: Any])

    let switchSource = try callTool(
      107,
      name: "dotcrew_ui_action",
      arguments: ["action": "switch_source", "source": "live"]
    )
    XCTAssertFalse(switchSource.isError)
    let switchedDash = try XCTUnwrap(switchSource.structured["dashboard"] as? [String: Any])
    let switchedCadence = try XCTUnwrap(switchedDash["cadence"] as? [String: Any])
    XCTAssertEqual(switchedCadence["requested_source"] as? String, "live")

    let selectProj = try callTool(
      108,
      name: "dotcrew_ui_action",
      arguments: ["action": "select_project", "project_id": "spider"]
    )
    XCTAssertFalse(selectProj.isError)
    let selectedDash = try XCTUnwrap(selectProj.structured["dashboard"] as? [String: Any])
    XCTAssertEqual(selectedDash["selected_project"] as? String, "spider")

    // 6. dotcrew_ui_action: recover_job (strictly read-only, 0 extra sends)
    driver.sendHandler = { _, onCommitPoint in
      try onCommitPoint()
      throw DotProblem("post_send_unconfirmed", message: "Lost AX after commit")
    }
    let unconfJob = try service.submit(prompt: "UI recover test", requestID: "ui-act-unconf-1")
    _ = try service.scheduler.dispatchJob(id: unconfJob.jobID)
    let sendsBefore = driver.sendCalls

    let uiRecover = try callTool(
      109,
      name: "dotcrew_ui_action",
      arguments: ["action": "recover_job", "job_id": unconfJob.jobID]
    )
    XCTAssertFalse(uiRecover.isError)
    XCTAssertEqual(driver.sendCalls, sendsBefore, "UI recover_job must NEVER resend")
    XCTAssertEqual(try store.requireJob(id: unconfJob.jobID).state, .done)

    // 7. dotcrew_ui_action: cancel_job refuses without confirm=true and succeeds with confirm=true
    let queuedJob = try service.submit(prompt: "UI cancel test", requestID: "ui-act-cancel-1")
    let cancelNoConfirm = try callTool(
      110,
      name: "dotcrew_ui_action",
      arguments: ["action": "cancel_job", "job_id": queuedJob.jobID]
    )
    XCTAssertTrue(cancelNoConfirm.isError)
    XCTAssertEqual(cancelNoConfirm.structured["error_code"] as? String, "confirm_required")
    XCTAssertEqual(try store.requireJob(id: queuedJob.jobID).state, .queued)

    let cancelConfirmed = try callTool(
      111,
      name: "dotcrew_ui_action",
      arguments: ["action": "cancel_job", "job_id": queuedJob.jobID, "confirm": true]
    )
    XCTAssertFalse(cancelConfirmed.isError)
    XCTAssertEqual(try store.requireJob(id: queuedJob.jobID).state, .canceled)

    // 8. Standalone HTML injection helper renders safely with window.__DOTCREW_INITIAL_DATA__
    let payload = try service.dashboardPayload(reportPath: evidenceReportURL().path)
    let standaloneHTML = try MCPAppUI.renderStandaloneHTML(payload: payload)
    XCTAssertTrue(standaloneHTML.contains("window.__DOTCREW_STANDALONE__ = true;"))
    XCTAssertTrue(standaloneHTML.contains("window.__DOTCREW_INITIAL_DATA__ ="))
    XCTAssertTrue(standaloneHTML.contains("id=\"sol-pill\""))
  }

  // MARK: - 11. v0.2.1: GPT-6.2 Sol (Instant) Free Fast-Lane, Opt-In Fallback & Cadence Stats

  func testFreeSolInstantFastLanePassThroughAndStrictOptInFallback() throws {
    let paths = try makeTempPaths(name: "sol-instant-fast-lane")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()

    // Soft quota exhaustion: Astra & Terra are locked (🔒), GPT-6.2 Sol is unlocked (✓), composer visible.
    let softExhaustedQuota = QuotaSnapshot(
      exhausted: true,
      bannerText: "你的使用额度已用尽，将于 12月27日 8:12 恢复。",
      resetAtRaw: "12月27日 8:12",
      resetAtISO: "2026-12-27T08:12:00+08:00",
      upgradeRequired: false,
      activeModel: "Instant",
      models: [
        ModelEntry(name: "GPT-6.2 Sol", slug: "gpt-6.2-sol", state: .available, isActive: true),
        ModelEntry(name: "GPT-6.3 Astra", slug: "gpt-6.3-astra", state: .locked, isActive: false),
        ModelEntry(name: "GPT-6.1 Terra", slug: "gpt-6.1-terra", state: .locked, isActive: false),
      ],
      capturedAt: 7000
    )
    driver.defaultQuota = softExhaustedQuota
    driver.replyHandler = { conv, _, _ in
      DotReplySnapshot(
        conversation: conv ?? "sol-conv-1",
        isGenerating: false,
        text: "OK",
        sender: "ChatGPT",
        messageCount: 2,
        actualModel: "Instant",
        quota: softExhaustedQuota
      )
    }

    var observedSentModels: [String?] = []
    driver.sendHandler = { req, onCommitPoint in
      observedSentModels.append(req.model)
      try onCommitPoint()
      return DotSendResult(conversation: "sol-conv-1", actualModel: "Instant")
    }

    let service = DotCrewService(store: store, driver: driver, paths: paths)

    // 1. Explicit GPT-6.2 Sol passes through cleanly even when Astra/Terra quota is exhausted.
    let solSubmit = try service.submit(
      prompt: "Quick smoke reply",
      mode: .chatgpt,
      model: "gpt-6.2-sol",
      requestID: "sol-direct-1"
    )
    XCTAssertEqual(solSubmit.state, .queued)
    XCTAssertFalse(solSubmit.fallbackUsed)
    _ = try service.scheduler.dispatchJob(id: solSubmit.jobID)
    try service.scheduler.pollRunningJobs()
    let solDone = try service.resultByID(jobID: solSubmit.jobID)
    XCTAssertEqual(solDone.state, .done)
    XCTAssertEqual(solDone.answer, "OK")
    XCTAssertEqual(solDone.actualModel, "Instant")
    XCTAssertFalse(solDone.fallbackUsed)
    XCTAssertFalse(solDone.modelDowngraded, "GPT-6.2 Sol <-> Instant pill must NOT false-trigger MODEL_DOWNGRADED")

    // 2. Requesting locked GPT-6.3 Astra WITHOUT allow_free_fallback MUST still fail fast (0 extra sends).
    let sendsBeforeLocked = driver.sendCalls
    let lockedFail = try service.submit(
      prompt: "Needs Astra",
      mode: .chatgpt,
      model: "gpt-6.3-astra",
      requestID: "astra-locked-fail-1"
    )
    XCTAssertEqual(lockedFail.state, .error)
    XCTAssertEqual(lockedFail.errorCode, "model_locked")
    XCTAssertEqual(lockedFail.clientAction, .switchModelOrWaitQuota)
    XCTAssertEqual(lockedFail.availableModels, ["GPT-6.2 Sol"])
    XCTAssertEqual(driver.sendCalls, sendsBeforeLocked)

    // 3. Requesting locked GPT-6.3 Astra WITH explicit allow_free_fallback=true routes cleanly to GPT-6.2 Sol.
    let fallbackSub = try service.submit(
      prompt: "Okay to use Sol if Astra locked",
      mode: .chatgpt,
      model: "gpt-6.3-astra",
      requestID: "astra-fallback-sol-1",
      allowFreeFallback: true
    )
    XCTAssertEqual(fallbackSub.state, .queued)
    XCTAssertTrue(fallbackSub.fallbackUsed)
    _ = try service.scheduler.dispatchJob(id: fallbackSub.jobID)
    try service.scheduler.pollRunningJobs()
    let fallbackDone = try service.resultByID(jobID: fallbackSub.jobID)
    XCTAssertEqual(fallbackDone.state, .done)
    XCTAssertEqual(fallbackDone.answer, "OK")
    XCTAssertTrue(fallbackDone.fallbackUsed)
    XCTAssertEqual(fallbackDone.requestedModel, "gpt-6.3-astra")
    XCTAssertEqual(fallbackDone.actualModel, "Instant")
    XCTAssertFalse(fallbackDone.modelDowngraded, "Explicit opt-in fallback must record fallback_used without raising MODEL_DOWNGRADED")
    XCTAssertEqual(observedSentModels.last ?? nil, "GPT-6.2 Sol")

    // 4. Hard paywall (upgradeRequired == true) ALWAYS blocks even for gpt-6.2-sol and allowFreeFallback=true.
    driver.defaultQuota = QuotaSnapshot(
      exhausted: true,
      bannerText: "升级订阅以继续",
      upgradeRequired: true,
      activeModel: nil,
      models: [
        ModelEntry(name: "GPT-6.2 Sol", slug: "gpt-6.2-sol", state: .available, isActive: false)
      ],
      capturedAt: 7100
    )
    let hardBlocked = try service.submit(
      prompt: "Blocked by upgrade wall",
      mode: .chatgpt,
      model: "gpt-6.2-sol",
      requestID: "hard-paywall-1",
      allowFreeFallback: true
    )
    XCTAssertEqual(hardBlocked.state, .error)
    XCTAssertEqual(hardBlocked.errorCode, "quota_exhausted")

    // 5. Downgrade detector still strictly flags silent Astra -> Instant downgrade.
    let silentDown = QuotaDetector.detectModelDowngrade(requested: "gpt-6.3-astra", actual: "Instant")
    XCTAssertTrue(silentDown.downgraded)
    XCTAssertEqual(silentDown.errorCode, "MODEL_DOWNGRADED")
    let solEquiv = QuotaDetector.detectModelDowngrade(requested: "gpt-6.2-sol", actual: "Instant")
    XCTAssertFalse(solEquiv.downgraded)

    // 5b. Real Codex/Dot mode banner wording ("你的使用额度已用完，将于 12月27日 8:12 重置") parses accurately.
    let tzCN = TimeZone(identifier: "Asia/Shanghai")!
    let (refDate, _) = makeShanghaiDate(year: 2026, month: 12, day: 24, hour: 15, minute: 40)
    let codexBanner = QuotaDetector.parseQuotaBanner(
      "你的使用额度已用完，将于 12月27日 8:12 重置",
      referenceDate: refDate,
      timeZone: tzCN
    )
    XCTAssertTrue(codexBanner.exhausted)
    XCTAssertFalse(codexBanner.upgradeRequired)
    XCTAssertEqual(codexBanner.resetAtRaw, "12月27日 8:12")
    XCTAssertEqual(codexBanner.resetAtISO, "2026-12-27T08:12:00+08:00")

    // 6. CadenceAuditEngine tracks solInstantRounds & emits Panel C `sol_instant_lane` row.
    let tz = TimeZone(identifier: "Asia/Shanghai")!
    let report = CadenceAuditEngine.audit(
      store: store,
      reportPath: nil,
      requestedSource: .live,
      daysWindow: 30,
      autoDiscoverReport: false,
      timeZone: tz
    )
    XCTAssertEqual(report.solInstantRounds, 2)
    let solRow = try XCTUnwrap(report.rhythmRows.first(where: { $0.id == "sol_instant_lane" }))
    XCTAssertEqual(solRow.rhythmLabel, "Sol 免费快道")
    XCTAssertEqual(solRow.projectName, "GPT-6.2 Sol Instant")
    XCTAssertEqual(solRow.roundsLabel, "2 轮")
    XCTAssertTrue(solRow.punctualityNote.contains("降级回落 1 轮"))

    // 7. MCP submit schema exposes `allow_free_fallback` and honors it over JSON-RPC.
    driver.defaultQuota = softExhaustedQuota
    let server = DotCrewMCPServer(service: service)
    let listLine = try XCTUnwrap(
      server.handleLine(#"{"jsonrpc":"2.0","id":201,"method":"tools/list"}"#)
    )
    let listObj = try parseJSONObject(listLine)
    let listRes = try XCTUnwrap(listObj["result"] as? [String: Any])
    let tools = try XCTUnwrap(listRes["tools"] as? [[String: Any]])
    let submitTool = try XCTUnwrap(tools.first(where: { ($0["name"] as? String) == "submit" }))
    let submitSchema = try XCTUnwrap(submitTool["inputSchema"] as? [String: Any])
    let submitProps = try XCTUnwrap(submitSchema["properties"] as? [String: Any])
    XCTAssertNotNil(submitProps["allow_free_fallback"])

    let mcpSubmitReq: [String: Any] = [
      "jsonrpc": "2.0",
      "id": 202,
      "method": "tools/call",
      "params": [
        "name": "submit",
        "arguments": [
          "prompt": "MCP free fallback test",
          "mode": "chatgpt",
          "model": "gpt-6.3-astra",
          "allow_free_fallback": true,
          "request_id": "mcp-sol-fallback-1",
        ],
      ],
    ]
    let mcpSubLine = try XCTUnwrap(server.handleLine(try DotJSON.format(mcpSubmitReq, pretty: false)))
    let mcpSubObj = try parseJSONObject(mcpSubLine)
    let mcpSubRes = try XCTUnwrap(mcpSubObj["result"] as? [String: Any])
    let mcpSubStruct = try XCTUnwrap(mcpSubRes["structuredContent"] as? [String: Any])
    XCTAssertEqual(mcpSubStruct["state"] as? String, "queued")
    XCTAssertEqual(mcpSubStruct["fallback_used"] as? Bool, true)
  }

  func testRecoverablePreCommitBlockerRespectsBackoffWithoutSpinning() throws {
    let paths = try makeTempPaths(name: "precommit-backoff-no-spin")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    var nowTS: Double = 9000.0
    var sendAttempts = 0

    driver.sendHandler = { _, _ in
      sendAttempts += 1
      throw DotProblem("accessibility_required", message: "Grant Accessibility")
    }

    let scheduler = DotCrewScheduler(
      store: store,
      driver: driver,
      paths: paths,
      clock: { nowTS }
    )
    let service = DotCrewService(
      store: store,
      driver: driver,
      paths: paths,
      scheduler: scheduler,
      clock: { nowTS }
    )

    let job = try service.submit(prompt: "Blocked pre-commit", requestID: "backoff-1")
    XCTAssertEqual(job.state, .queued)

    // Tick 1 attempts dispatch once, hits accessibility_required, requeues with 5s backoff.
    _ = scheduler.tick()
    XCTAssertEqual(sendAttempts, 1)
    XCTAssertEqual(try store.requireJob(id: job.jobID).state, .queued)
    XCTAssertEqual(try store.requireJob(id: job.jobID).waitReason, "accessibility_required")

    // Repeated rapid ticks within the 5s cooldown MUST NOT re-attempt sendPrompt (prevents CPU spin).
    for step in 1...10 {
      nowTS = 9000.0 + Double(step) * 0.4
      _ = scheduler.tick()
    }
    XCTAssertEqual(sendAttempts, 1, "Backed-off job must not spin during cooldown window")

    // Once cooldown expires (>= 5.0s), next tick retries cleanly.
    nowTS = 9006.0
    _ = scheduler.tick()
    XCTAssertEqual(sendAttempts, 2)
  }

  // MARK: - 12. v0.2.2: Dual-Mode (AutoLoop & Subagent) Contract, MCP Tools & Standalone HTML

  func testDotCrewViewModeSerializationAndBackwardsCompatiblePayloadDecode() throws {
    let paths = try makeTempPaths(name: "v022-view-mode-codable")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let service = DotCrewService(store: store, driver: driver, paths: paths)

    XCTAssertEqual(DotCrewInfo.version, "0.2.4")
    XCTAssertEqual(DotCrewViewMode.autoloop.rawValue, "autoloop")
    XCTAssertEqual(DotCrewViewMode.subagent.rawValue, "subagent")
    XCTAssertEqual(Set(DotCrewViewMode.allCases), [.autoloop, .subagent])

    // Default payload uses .autoloop
    let defaultPayload = try service.dashboardPayload(
      reportPath: evidenceReportURL().path,
      source: .reportJSON
    )
    XCTAssertEqual(defaultPayload.version, "0.2.4")
    XCTAssertEqual(defaultPayload.viewMode, .autoloop)

    // Explicit .subagent round-trips with snake_case "view_mode": "subagent"
    let subagentPayload = try service.dashboardPayload(
      reportPath: evidenceReportURL().path,
      source: .reportJSON,
      viewMode: .subagent
    )
    XCTAssertEqual(subagentPayload.viewMode, .subagent)

    let encodedData = try JSONEncoder().encode(subagentPayload)
    let encodedObj = try XCTUnwrap(
      JSONSerialization.jsonObject(with: encodedData) as? [String: Any]
    )
    XCTAssertEqual(encodedObj["view_mode"] as? String, "subagent")

    let decodedSubagent = try JSONDecoder().decode(DotCrewDashboardPayload.self, from: encodedData)
    XCTAssertEqual(decodedSubagent.viewMode, .subagent)
    XCTAssertEqual(decodedSubagent.version, "0.2.4")

    // Backwards-compatible decode: legacy JSON missing "view_mode" defaults to .autoloop
    var legacyObj = encodedObj
    legacyObj.removeValue(forKey: "view_mode")
    let legacyData = try JSONSerialization.data(withJSONObject: legacyObj)
    let decodedLegacy = try JSONDecoder().decode(DotCrewDashboardPayload.self, from: legacyData)
    XCTAssertEqual(decodedLegacy.viewMode, .autoloop)
  }

  func testMCPDualModeOpenPanelSwitchViewModeAndStandaloneHTML() throws {
    let paths = try makeTempPaths(name: "v022-mcp-dual-mode")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let settings = DotCrewSettings(reportPath: evidenceReportURL().path)
    let service = DotCrewService(store: store, driver: driver, paths: paths, settings: settings)
    let server = DotCrewMCPServer(service: service)

    func callTool(_ id: Int, name: String, arguments: [String: Any]) throws -> (
      structured: [String: Any], isError: Bool
    ) {
      let req: [String: Any] = [
        "jsonrpc": "2.0",
        "id": id,
        "method": "tools/call",
        "params": ["name": name, "arguments": arguments],
      ]
      let line = try XCTUnwrap(server.handleLine(try DotJSON.format(req, pretty: false)))
      let obj = try parseJSONObject(line)
      let result = try XCTUnwrap(obj["result"] as? [String: Any])
      let structured = try XCTUnwrap(result["structuredContent"] as? [String: Any])
      let isError = (result["isError"] as? Bool) ?? false
      return (structured, isError)
    }

    // 1. Verify tools/list exposes view_mode & switch_view_mode schema contracts
    let listLine = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":200,"method":"tools/list"}"#))
    let listResult = try XCTUnwrap((try parseJSONObject(listLine))["result"] as? [String: Any])
    let tools = try XCTUnwrap(listResult["tools"] as? [[String: Any]])

    let openTool = try XCTUnwrap(tools.first { ($0["name"] as? String) == "open_dotcrew_panel" })
    let openProps = try XCTUnwrap(
      (openTool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
    )
    let openViewModeEnum = try XCTUnwrap((openProps["view_mode"] as? [String: Any])?["enum"] as? [String])
    XCTAssertEqual(openViewModeEnum, ["autoloop", "subagent"])

    let uiActionTool = try XCTUnwrap(tools.first { ($0["name"] as? String) == "dotcrew_ui_action" })
    let uiActionProps = try XCTUnwrap(
      (uiActionTool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
    )
    let actionEnum = try XCTUnwrap((uiActionProps["action"] as? [String: Any])?["enum"] as? [String])
    XCTAssertTrue(actionEnum.contains("switch_view_mode"))
    let actionViewModeEnum = try XCTUnwrap(
      (uiActionProps["view_mode"] as? [String: Any])?["enum"] as? [String]
    )
    XCTAssertEqual(actionViewModeEnum, ["autoloop", "subagent"])

    // 2. open_dotcrew_panel({}) defaults to autoloop
    let openDefault = try callTool(201, name: "open_dotcrew_panel", arguments: [:])
    XCTAssertFalse(openDefault.isError)
    XCTAssertEqual(openDefault.structured["version"] as? String, "0.2.4")
    XCTAssertEqual(openDefault.structured["view_mode"] as? String, "autoloop")

    // 3. open_dotcrew_panel(view_mode: "subagent") returns subagent mode
    let openSubagent = try callTool(
      202,
      name: "open_dotcrew_panel",
      arguments: ["view_mode": "subagent"]
    )
    XCTAssertFalse(openSubagent.isError)
    XCTAssertEqual(openSubagent.structured["view_mode"] as? String, "subagent")

    // 4. dotcrew_ui_action(action: "switch_view_mode", view_mode: "subagent")
    let switchSub = try callTool(
      203,
      name: "dotcrew_ui_action",
      arguments: ["action": "switch_view_mode", "view_mode": "subagent"]
    )
    XCTAssertFalse(switchSub.isError)
    XCTAssertEqual(switchSub.structured["ok"] as? Bool, true)
    XCTAssertEqual(switchSub.structured["action"] as? String, "switch_view_mode")
    XCTAssertEqual(switchSub.structured["view_mode"] as? String, "subagent")
    let subDash = try XCTUnwrap(switchSub.structured["dashboard"] as? [String: Any])
    XCTAssertEqual(subDash["view_mode"] as? String, "subagent")

    // 5. Switch back to autoloop + propagate view_mode on refresh
    let switchAuto = try callTool(
      204,
      name: "dotcrew_ui_action",
      arguments: ["action": "switch_view_mode", "view_mode": "autoloop"]
    )
    XCTAssertFalse(switchAuto.isError)
    XCTAssertEqual(switchAuto.structured["view_mode"] as? String, "autoloop")

    let refreshSub = try callTool(
      205,
      name: "dotcrew_ui_action",
      arguments: ["action": "refresh", "view_mode": "subagent"]
    )
    XCTAssertFalse(refreshSub.isError)
    let refreshDash = try XCTUnwrap(refreshSub.structured["dashboard"] as? [String: Any])
    XCTAssertEqual(refreshDash["view_mode"] as? String, "subagent")

    // 6. Invalid view_mode rejected cleanly
    let invalidSwitch = try callTool(
      206,
      name: "dotcrew_ui_action",
      arguments: ["action": "switch_view_mode", "view_mode": "invalid_mode"]
    )
    XCTAssertTrue(invalidSwitch.isError)
    XCTAssertEqual(invalidSwitch.structured["error_code"] as? String, "invalid_view_mode")

    // 7. Standalone HTML contains #view-mode-select, #sec-subagent-overview, and window.__DOTCREW_SET_VIEW_MODE__
    let subPayload = try service.dashboardPayload(
      reportPath: evidenceReportURL().path,
      source: .combined,
      viewMode: .subagent
    )
    let html = try MCPAppUI.renderStandaloneHTML(payload: subPayload)
    XCTAssertTrue(html.contains("id=\"view-mode-select\""), "Missing #view-mode-select dropdown")
    XCTAssertTrue(html.contains("id=\"sec-subagent-overview\""), "Missing #sec-subagent-overview")
    XCTAssertTrue(
      html.contains("window.__DOTCREW_SET_VIEW_MODE__"),
      "Missing window.__DOTCREW_SET_VIEW_MODE__ bridge hook"
    )
    XCTAssertTrue(html.contains("\"view_mode\":\"subagent\""))
    XCTAssertTrue(html.contains("0.2.4"))
  }

  func testWebConsoleServerLiveEndpointsNativeHostAndCSRFGuard() throws {
    let paths = try makeTempPaths(name: "v022-web-console")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let settings = DotCrewSettings(reportPath: evidenceReportURL().path)
    let service = DotCrewService(store: store, driver: driver, paths: paths, settings: settings)

    // 1. Verify nativeHost flag injects deduplication marker for macOS WKWebView
    let payload = try service.dashboardPayload(
      reportPath: evidenceReportURL().path,
      source: .combined,
      viewMode: .autoloop
    )
    let nativeHTML = try MCPAppUI.renderStandaloneHTML(
      version: DotCrewInfo.version,
      payload: payload,
      webAPI: false,
      nativeHost: true
    )
    XCTAssertTrue(nativeHTML.contains("window.__DOTCREW_NATIVE_HOST__ = true;"))
    XCTAssertTrue(nativeHTML.contains("window.__DOTCREW_WEB_API__ = false;"))
    XCTAssertTrue(nativeHTML.contains("body.native-host .mode-switcher"))

    // 2. Start loopback DotCrewWebServer on an ephemeral port (`port: 0`)
    let webServer = DotCrewWebServer(
      service: service,
      port: 0,
      defaultReportPath: evidenceReportURL().path
    )
    let port = try webServer.start()
    defer { webServer.stop() }
    XCTAssertGreaterThan(port, 0)

    func request(
      method: String,
      path: String,
      body: Data? = nil,
      headers: [String: String] = [:]
    ) throws -> (status: Int, headers: [String: String], body: Data) {
      let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)\(path)"))
      var req = URLRequest(url: url, timeoutInterval: 5.0)
      req.httpMethod = method
      req.httpBody = body
      for (k, v) in headers {
        req.setValue(v, forHTTPHeaderField: k)
      }
      final class ResultBox: @unchecked Sendable {
        var response: HTTPURLResponse?
        var data: Data = Data()
        var error: Error?
      }
      let box = ResultBox()
      let sem = DispatchSemaphore(value: 0)
      let config = URLSessionConfiguration.ephemeral
      let session = URLSession(configuration: config)
      defer { session.invalidateAndCancel() }
      session.dataTask(with: req) { data, resp, err in
        box.data = data ?? Data()
        box.response = resp as? HTTPURLResponse
        box.error = err
        sem.signal()
      }.resume()
      XCTAssertEqual(sem.wait(timeout: .now() + 6.0), .success, "Timed out on \(method) \(path)")
      if let err = box.error { throw err }
      let http = try XCTUnwrap(box.response)
      var lowerHeaders: [String: String] = [:]
      for (k, v) in http.allHeaderFields {
        lowerHeaders[String(describing: k).lowercased()] = String(describing: v)
      }
      return (http.statusCode, lowerHeaders, box.data)
    }

    // GET /
    let rootRes = try request(method: "GET", path: "/")
    XCTAssertEqual(rootRes.status, 200)
    let rootHTML = String(decoding: rootRes.body, as: UTF8.self)
    XCTAssertTrue(rootHTML.contains("window.__DOTCREW_WEB_API__ = true;"))
    XCTAssertTrue(rootHTML.contains("window.__DOTCREW_NATIVE_HOST__ = false;"))
    XCTAssertTrue(rootHTML.contains("id=\"view-mode-select\""))
    XCTAssertTrue((rootRes.headers["content-security-policy"] ?? "").contains("connect-src 'self'"))

    // GET /?mode=subagent
    let subRes = try request(method: "GET", path: "/?mode=subagent")
    XCTAssertEqual(subRes.status, 200)
    let subHTML = String(decoding: subRes.body, as: UTF8.self)
    XCTAssertTrue(subHTML.contains("\"view_mode\":\"subagent\""))

    // GET /api/health
    let healthRes = try request(method: "GET", path: "/api/health")
    XCTAssertEqual(healthRes.status, 200)
    let healthObj = try XCTUnwrap(
      JSONSerialization.jsonObject(with: healthRes.body) as? [String: Any]
    )
    XCTAssertEqual(healthObj["ok"] as? Bool, true)
    XCTAssertEqual(healthObj["version"] as? String, "0.2.4")
    XCTAssertEqual(healthObj["port"] as? Int, Int(port))

    // GET /api/dashboard?view_mode=subagent
    let dashRes = try request(method: "GET", path: "/api/dashboard?view_mode=subagent")
    XCTAssertEqual(dashRes.status, 200)
    let dashObj = try XCTUnwrap(
      JSONSerialization.jsonObject(with: dashRes.body) as? [String: Any]
    )
    XCTAssertEqual(dashObj["view_mode"] as? String, "subagent")

    // POST /api/action (valid same-origin loopback)
    let actionBody = Data(#"{"action":"switch_view_mode","view_mode":"subagent"}"#.utf8)
    let actionRes = try request(
      method: "POST",
      path: "/api/action",
      body: actionBody,
      headers: [
        "Content-Type": "application/json",
        "Origin": "http://127.0.0.1:\(port)",
      ]
    )
    XCTAssertEqual(actionRes.status, 200)
    let actionObj = try XCTUnwrap(
      JSONSerialization.jsonObject(with: actionRes.body) as? [String: Any]
    )
    XCTAssertEqual(actionObj["ok"] as? Bool, true)
    XCTAssertEqual(actionObj["view_mode"] as? String, "subagent")

    // POST /api/action (cross-site Origin rejected with 403)
    let csrfRes = try request(
      method: "POST",
      path: "/api/action",
      body: actionBody,
      headers: [
        "Content-Type": "application/json",
        "Origin": "https://evil.example",
      ]
    )
    XCTAssertEqual(csrfRes.status, 403)
    let csrfObj = try XCTUnwrap(
      JSONSerialization.jsonObject(with: csrfRes.body) as? [String: Any]
    )
    XCTAssertEqual(csrfObj["error_code"] as? String, "forbidden_origin")
  }

  func testClearHistoryPreservesActiveJobsRequiresConfirmAndWorksViaWebAction() throws {
    let paths = try makeTempPaths(name: "v022-clear-history")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let service = DotCrewService(store: store, driver: driver, paths: paths)

    // Seed 1 done, 1 error, 1 unconfirmed, and 1 queued (active)
    let doneJob = try store.enqueue(
      request: JobRequest(prompt: "done job", mode: .chatgpt),
      dedup: nil
    )
    _ = try store.claimNextQueued()
    _ = try store.markDone(id: doneJob.id, answer: "ok")

    let errJob = try store.enqueue(
      request: JobRequest(prompt: "err job", mode: .dot),
      dedup: nil
    )
    _ = try store.markError(id: errJob.id, errorCode: "quota_exhausted", errorMessage: "limit")

    let unconfJob = try store.enqueue(
      request: JobRequest(prompt: "unconf job", mode: .dot),
      dedup: nil
    )
    _ = try store.markUnconfirmed(id: unconfJob.id, errorCode: "interrupted")

    let activeJob = try store.enqueue(
      request: JobRequest(prompt: "active job", mode: .chatgpt),
      dedup: nil
    )

    // 1. Without confirm=true -> rejected
    XCTAssertThrowsError(
      try service.handleUIAction(action: "clear_history", params: [:])
    ) { err in
      XCTAssertEqual((err as? DotProblem)?.code, "confirm_required")
    }

    // 2. Clear terminal only (`include_unconfirmed: false`) -> removes done + error (2), preserves active + unconfirmed
    let res1 = try service.handleUIAction(
      action: "clear_history",
      params: ["confirm": true, "include_unconfirmed": false]
    )
    XCTAssertEqual(res1["ok"] as? Bool, true)
    XCTAssertEqual(res1["deleted_count"] as? Int, 2)
    let remaining1 = try store.listJobs(limit: 20, state: nil)
    XCTAssertEqual(Set(remaining1.map(\.id)), Set([activeJob.id, unconfJob.id]))

    // 3. Clear including unconfirmed (`include_unconfirmed: true`) -> removes unconfirmed (1), still preserves active!
    let res2 = try service.handleUIAction(
      action: "clear_history",
      params: ["confirm": true, "include_unconfirmed": true]
    )
    XCTAssertEqual(res2["deleted_count"] as? Int, 1)
    let remaining2 = try store.listJobs(limit: 20, state: nil)
    XCTAssertEqual(remaining2.map(\.id), [activeJob.id])
  }

  // MARK: - 13. v0.2.3: Silky Smooth Wake Action, Accessibility Schema & Calm Standby HTML

  func testWakeChatGPTActionRequestAccessibilitySchemaAndCalmStandbyHTML() throws {
    let paths = try makeTempPaths(name: "v023-silky-smooth")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let settings = DotCrewSettings(reportPath: evidenceReportURL().path)
    let service = DotCrewService(store: store, driver: driver, paths: paths, settings: settings)
    let server = DotCrewMCPServer(service: service)

    XCTAssertEqual(DotCrewInfo.version, "0.2.4")
    XCTAssertEqual(DotCrewInfo.launchAgentLabel, "io.github.harzva.dotcrew.web")

    // 1. Verify tools/list advertises wake_chatgpt, request_accessibility, and open_settings
    let listLine = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":301,"method":"tools/list"}"#))
    let listResult = try XCTUnwrap((try parseJSONObject(listLine))["result"] as? [String: Any])
    let tools = try XCTUnwrap(listResult["tools"] as? [[String: Any]])
    let uiActionTool = try XCTUnwrap(tools.first { ($0["name"] as? String) == "dotcrew_ui_action" })
    let uiProps = try XCTUnwrap(
      (uiActionTool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
    )
    let actionEnum = try XCTUnwrap((uiProps["action"] as? [String: Any])?["enum"] as? [String])
    XCTAssertTrue(actionEnum.contains("wake_chatgpt"))
    XCTAssertTrue(actionEnum.contains("request_accessibility"))
    XCTAssertTrue(actionEnum.contains("clear_history"))
    let openSettingsProp = try XCTUnwrap(uiProps["open_settings"] as? [String: Any])
    XCTAssertEqual(openSettingsProp["type"] as? String, "boolean")
    XCTAssertEqual(openSettingsProp["default"] as? Bool, true)

    // 2. Direct service.wakeChatGPT() delegates to driver.wakeOrUnminimizeTarget
    var capturedHint: String?
    var capturedPID: Int32?
    driver.wakeHandler = { titleHint, pidHint in
      capturedHint = titleHint
      capturedPID = pidHint
      return true
    }
    let directWoke = try service.wakeChatGPT(windowTitleHint: "dot", pidHint: 79004)
    XCTAssertTrue(directWoke)
    XCTAssertEqual(driver.wakeCalls, 1)
    XCTAssertEqual(capturedHint, "dot")
    XCTAssertEqual(capturedPID, 79004)

    // 3. MCP dotcrew_ui_action(action: "wake_chatgpt") invokes driver and returns dashboard
    let wakeReq: [String: Any] = [
      "jsonrpc": "2.0",
      "id": 302,
      "method": "tools/call",
      "params": [
        "name": "dotcrew_ui_action",
        "arguments": [
          "action": "wake_chatgpt",
          "view_mode": "subagent",
        ],
      ],
    ]
    let wakeRespLine = try XCTUnwrap(server.handleLine(try DotJSON.format(wakeReq, pretty: false)))
    let wakeResp = try parseJSONObject(wakeRespLine)
    let wakeResult = try XCTUnwrap(wakeResp["result"] as? [String: Any])
    XCTAssertEqual(wakeResult["isError"] as? Bool, false)
    let wakeStruct = try XCTUnwrap(wakeResult["structuredContent"] as? [String: Any])
    XCTAssertEqual(wakeStruct["ok"] as? Bool, true)
    XCTAssertEqual(wakeStruct["action"] as? String, "wake_chatgpt")
    XCTAssertEqual(wakeStruct["woke"] as? Bool, true)
    XCTAssertEqual(wakeStruct["view_mode"] as? String, "subagent")
    XCTAssertNotNil(wakeStruct["dashboard"] as? [String: Any])
    XCTAssertEqual(driver.wakeCalls, 2)

    // 4. Calm standby HTML assertions on minimized ChatGPT.app state
    driver.probeHandler = { _, _ in
      throw DotProblem("chatgpt_window_minimized", message: "ChatGPT.app window is minimized")
    }
    let standbyPayload = try service.dashboardPayload(
      reportPath: evidenceReportURL().path,
      source: .combined,
      viewMode: .subagent
    )
    XCTAssertEqual(standbyPayload.health.blockerCode, "chatgpt_window_minimized")
    let standbyHTML = try MCPAppUI.renderStandaloneHTML(
      version: DotCrewInfo.version,
      payload: standbyPayload
    )
    XCTAssertTrue(standbyHTML.contains("0.2.4"))
    XCTAssertTrue(standbyHTML.contains("立即唤醒"))
    XCTAssertTrue(standbyHTML.contains("一键清理历史"))
    XCTAssertTrue(standbyHTML.contains("待机 · 有任务自动唤醒"))
    XCTAssertFalse(
      standbyHTML.contains("AXWebArea 未就绪"),
      "Calm consumer UI must never display raw AXWebArea technical jargon"
    )
    XCTAssertFalse(
      standbyHTML.contains("AXWebArea 已穿透"),
      "Calm consumer UI must never display raw AXWebArea technical jargon"
    )
  }

  func testCrossModeFreeSolDefersDotPaywallAndUIViewSwitchReusesProbeCache() throws {
    let paths = try makeTempPaths(name: "v023-cross-mode-sol-cache")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    var nowVal: Double = 1_700_000_000
    let service = DotCrewService(
      store: store,
      driver: driver,
      paths: paths,
      settings: DotCrewSettings(reportPath: evidenceReportURL().path),
      clock: { nowVal }
    )

    // 1. Simulate paywalled Dot tab (upgradeRequired=true, activeModel=nil) while driver.sendPrompt
    //    succeeds after switching to ChatGPT free Sol Instant lane.
    driver.quotaHandler = { _, _ in
      QuotaSnapshot(
        exhausted: true,
        bannerText: "升级订阅以继续",
        upgradeRequired: true,
        activeModel: nil,
        capturedAt: nowVal,
        sourceMode: .dot
      )
    }
    var sendInvokedWithMode: DotMode?
    driver.sendHandler = { req, onCommit in
      sendInvokedWithMode = req.mode
      try onCommit()
      return DotSendResult(
        conversation: "chatgpt-sol",
        actualModel: "Instant",
        baselineMessageCount: 1,
        baselineLastText: nil
      )
    }

    let solResp = try service.submit(
      prompt: "test cross-mode sol",
      mode: .chatgpt,
      model: "gpt-6.2-sol"
    )
    _ = try service.scheduler.dispatchJob(id: solResp.jobID)
    let afterDispatch = try store.requireJob(id: solResp.jobID)
    XCTAssertEqual(sendInvokedWithMode, .chatgpt)
    XCTAssertEqual(afterDispatch.state, .running)

    // 2. Verify UI view switches reuse the 3s probe cache while explicit refresh forces a live probe.
    var probeCalls = 0
    driver.probeHandler = { _, _ in
      probeCalls += 1
      return DotProbeSnapshot(
        appRunning: true,
        accessibilityTrusted: true,
        webAreaReached: true,
        mode: .chatgpt,
        canDrive: true,
        capturedAt: nowVal
      )
    }
    _ = try service.handleUIAction(action: "refresh", params: ["view_mode": "autoloop"])
    XCTAssertEqual(probeCalls, 1)

    nowVal += 0.5
    _ = try service.handleUIAction(action: "switch_view_mode", params: ["view_mode": "subagent"])
    XCTAssertEqual(probeCalls, 1, "switch_view_mode within 3s should reuse cached probe for instant UI")

    _ = try service.handleUIAction(action: "refresh", params: ["view_mode": "subagent"])
    XCTAssertEqual(probeCalls, 2, "Explicit refresh must always execute a live probe")
  }

  func testMultiInstanceProfileExtractionMatchingAndPinSettingsPersistence() throws {
    // 1. --user-data-dir= inline syntax
    let inlineInfo = DotAXEngine.extractProfileInfo(from: [
      "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT",
      "--user-data-dir=/tmp/profiles/prof-alpha",
    ])
    XCTAssertEqual(inlineInfo.profileID, "prof-alpha")
    XCTAssertEqual(inlineInfo.userDataDir, "/tmp/profiles/prof-alpha")

    // 2. --user-data-dir two-token syntax
    let splitInfo = DotAXEngine.extractProfileInfo(from: [
      "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT",
      "--user-data-dir",
      "/tmp/profiles/prof-beta/",
    ])
    XCTAssertEqual(splitInfo.profileID, "prof-beta")
    XCTAssertEqual(splitInfo.userDataDir, "/tmp/profiles/prof-beta")

    // 3. Default un-flagged instance
    let defaultInfo = DotAXEngine.extractProfileInfo(from: [
      "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT"
    ])
    XCTAssertEqual(defaultInfo.profileID, "default")
    XCTAssertNil(defaultInfo.userDataDir)

    // 4. Case-insensitive profile matching
    XCTAssertTrue(
      DotAXEngine.matchesTargetProfile(
        "PROF-ALPHA", profileID: inlineInfo.profileID, userDataDir: inlineInfo.userDataDir))
    XCTAssertTrue(
      DotAXEngine.matchesTargetProfile(
        "profiles/prof-alpha", profileID: inlineInfo.profileID, userDataDir: inlineInfo.userDataDir))
    XCTAssertFalse(
      DotAXEngine.matchesTargetProfile(
        "prof-beta", profileID: inlineInfo.profileID, userDataDir: inlineInfo.userDataDir))

    // 5. Settings persistence & environment precedence
    let paths = try makeTempPaths(name: "multi-instance-pin-settings")
    var settings = DotCrewSettings.default
    settings.targetProfile = "prof-alpha"
    settings.targetProfileAlias = "work-slot"
    settings.targetUserDataDir = "/tmp/profiles/prof-alpha"
    try settings.save(to: paths.settingsJSON)

    let reloaded = DotCrewSettings.load(from: paths.settingsJSON)
    XCTAssertEqual(reloaded.targetProfile, "prof-alpha")
    XCTAssertEqual(reloaded.targetProfileAlias, "work-slot")
    XCTAssertEqual(reloaded.targetUserDataDir, "/tmp/profiles/prof-alpha")

    let engineFromSettings = DotAXEngine(
      settingsURL: paths.settingsJSON,
      environmentOverride: [:]
    )
    let savedPin = engineFromSettings.effectivePinConfig()
    XCTAssertEqual(savedPin.profile, "prof-alpha")
    XCTAssertEqual(savedPin.alias, "work-slot")
    XCTAssertEqual(savedPin.userDataDir, "/tmp/profiles/prof-alpha")

    let engineEnvOverride = DotAXEngine(
      settingsURL: paths.settingsJSON,
      environmentOverride: [
        "DOTCREW_TARGET_PROFILE": "prof-beta",
        "DOTCREW_TARGET_ALIAS": "alt-slot",
      ]
    )
    let envPin = engineEnvOverride.effectivePinConfig()
    XCTAssertEqual(envPin.profile, "prof-beta")
    XCTAssertEqual(envPin.alias, "alt-slot")
    XCTAssertNil(envPin.userDataDir)
  }

  // MARK: - 14. v0.2.4: Closed-Loop Dot Multi-Bubble, AX Helpers, Dual MCP App Resources & GET /card

  func testDotAXEngineTypingIndicatorBubbleMergeModelFilterAndCodeNewlines() {
    // 1. Typing indicator detection (ZH/EN progressive cues vs false-positive model labels/long text)
    XCTAssertTrue(DotAXEngine.detectTypingIndicator(in: ["正在输入…"]))
    XCTAssertTrue(DotAXEngine.detectTypingIndicator(in: ["Dot is typing"]))
    XCTAssertTrue(DotAXEngine.detectTypingIndicator(in: ["typing..."]))
    XCTAssertTrue(DotAXEngine.detectTypingIndicator(in: ["正在思考"]))
    XCTAssertTrue(DotAXEngine.detectTypingIndicator(in: ["thinking…"]))
    XCTAssertTrue(DotAXEngine.detectTypingIndicator(in: ["正在回复"]))
    XCTAssertFalse(DotAXEngine.detectTypingIndicator(in: ["Thinking"]), "Model name 'Thinking' must not trigger typing")
    XCTAssertFalse(DotAXEngine.detectTypingIndicator(in: ["GPT-6.2 Sol", "发送"]))
    let longProse = String(repeating: "这是一段正文说明，讨论正在输入状态的设计细节。", count: 8)
    XCTAssertFalse(DotAXEngine.detectTypingIndicator(in: [longProse]), "Long prose >120 chars must not trigger typing")

    // 2. Dot multi-bubble merging (deduping duplicates, ignoring blanks, preserving order)
    let merged = DotAXEngine.mergeDotAssistantBubbles([
      "  收到，我先核对。 ",
      "收到，我先核对。",
      "   ",
      "核对完成：全部 3 项通过。",
    ])
    XCTAssertEqual(merged.bubbleCount, 2)
    XCTAssertEqual(merged.text, "收到，我先核对。\n\n核对完成：全部 3 项通过。")

    let emptyMerged = DotAXEngine.mergeDotAssistantBubbles(["", "  \n "])
    XCTAssertEqual(emptyMerged.bubbleCount, 0)
    XCTAssertNil(emptyMerged.text)

    // 3. Dot active_model task-card button filtering
    XCTAssertFalse(
      DotAXEngine.isModelPickerButtonLabel("Spider · Astra 6.2 AutoLoop", mode: .dot),
      "Task card button containing AutoLoop/middle-dot must not pollute active_model"
    )
    XCTAssertFalse(
      DotAXEngine.isModelPickerButtonLabel("PaperFigure • 2线待核", mode: .dot)
    )
    XCTAssertFalse(
      DotAXEngine.isModelPickerButtonLabel("标记为已完成", mode: .dot)
    )
    XCTAssertTrue(
      DotAXEngine.isModelPickerButtonLabel("GPT-6.2 Sol", mode: .chatgpt)
    )

    // 4. ChatGPT code-block newline & single-line // comment boundary preservation
    let explicitNewlines = DotAXEngine.joinAXCodeLines([
      "// compute sum", "\n", "let total = 1 + 2", "\n", "print(total)",
    ])
    XCTAssertEqual(explicitNewlines, "// compute sum\nlet total = 1 + 2\nprint(total)")

    let strippedNewlineComment = DotAXEngine.joinAXCodeLines([
      "// initialize counter", "let count = 0", "count += 1",
    ])
    XCTAssertTrue(
      strippedNewlineComment.contains("// initialize counter\nlet count = 0"),
      "Single-line // comment must never swallow subsequent code line: got \(strippedNewlineComment)"
    )

    let urlCode = DotAXEngine.joinAXCodeLines([
      "let endpoint = \"https://example.com/api\"",
    ])
    XCTAssertEqual(urlCode, "let endpoint = \"https://example.com/api\"")

    // 5. Latest user-bubble delivery failure detection (ZH/EN cues vs normal/nil text)
    let expectedFailure = "Message delivery failed (未送达 / 消息发送失败)"
    XCTAssertEqual(DotAXEngine.detectDeliveryFailure(latestUserText: "请核对一下\n未送达"), expectedFailure)
    XCTAssertEqual(DotAXEngine.detectDeliveryFailure(latestUserText: "消息发送失败"), expectedFailure)
    XCTAssertEqual(DotAXEngine.detectDeliveryFailure(latestUserText: "Your message was Not Delivered"), expectedFailure)
    XCTAssertEqual(DotAXEngine.detectDeliveryFailure(latestUserText: "Failed to send"), expectedFailure)
    XCTAssertEqual(DotAXEngine.detectDeliveryFailure(latestUserText: "Message failed to send — retry"), expectedFailure)
    XCTAssertNil(DotAXEngine.detectDeliveryFailure(latestUserText: "正常发送的提问内容"))
    XCTAssertNil(DotAXEngine.detectDeliveryFailure(latestUserText: "   "))
    XCTAssertNil(DotAXEngine.detectDeliveryFailure(latestUserText: nil))
  }

  func testSchedulerDotMultiBubbleQuietWindowAckGraceAndLateRecoveryRefresh() throws {
    let paths = try makeTempPaths(name: "v024-dot-multibubble")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    var fakeNow: Double = 1000.0

    let scheduler = DotCrewScheduler(
      store: store,
      driver: driver,
      paths: paths,
      dotQuietWindowSec: 5.0,
      dotAckGraceSec: 15.0,
      clock: { fakeNow }
    )
    let service = DotCrewService(
      store: store,
      driver: driver,
      paths: paths,
      scheduler: scheduler,
      clock: { fakeNow }
    )

    // Verify ack bubble heuristic directly
    XCTAssertTrue(DotCrewScheduler.looksLikeDotAckBubble("收到，我先核对一下。", bubbleCount: 1))
    XCTAssertTrue(DotCrewScheduler.looksLikeDotAckBubble("Got it, checking now.", bubbleCount: 1))
    XCTAssertFalse(
      DotCrewScheduler.looksLikeDotAckBubble(
        "核对完成：全部 12 项验收门禁均已通过，详见下方三份报告与完整摘要数据。".padding(
          toLength: 140, withPad: "。", startingAt: 0
        ),
        bubbleCount: 1
      )
    )

    var liveReply = DotReplySnapshot(
      conversation: "conv-dot-multi",
      isGenerating: false,
      text: "收到，我先核对一下。",
      sender: "dot",
      messageCount: 2,
      actualModel: nil,
      typingIndicatorActive: false,
      bubbleCount: 1
    )
    driver.replyHandler = { _, _, _ in liveReply }

    let sub = try service.submit(prompt: "核对全部门禁并给出报告", mode: .dot, timeoutSec: 120)
    _ = try scheduler.dispatchJob(id: sub.jobID)
    XCTAssertEqual(driver.sendCalls, 1)

    // Poll 1 (t=1002): short ack bubble arrives -> MUST stay running with live partialAnswer
    fakeNow = 1002.0
    try scheduler.pollRunningJobs()
    let p1 = try store.requireJob(id: sub.jobID)
    XCTAssertEqual(p1.state, .running, "Short Dot ack bubble must NOT prematurely mark done")
    XCTAssertEqual(p1.partialAnswer, "收到，我先核对一下。")
    XCTAssertTrue(p1.incomplete)

    // Poll 2 (t=1009, 7s elapsed > dotQuietWindowSec 5s, < dotAckGraceSec 15s): still held by ack grace!
    fakeNow = 1009.0
    try scheduler.pollRunningJobs()
    XCTAssertEqual(try store.requireJob(id: sub.jobID).state, .running)

    // Poll 3 (t=1011): Dot typing indicator turns on -> resets quiet timer, surfaces telemetry
    fakeNow = 1011.0
    liveReply = DotReplySnapshot(
      conversation: "conv-dot-multi",
      isGenerating: true,
      text: "收到，我先核对一下。",
      sender: "dot",
      messageCount: 2,
      typingIndicatorActive: true,
      bubbleCount: 1
    )
    try scheduler.pollRunningJobs()
    XCTAssertEqual(try store.requireJob(id: sub.jobID).state, .running)
    let statusWhileTyping = try service.handleUIAction(
      action: "job_status",
      params: ["job_id": sub.jobID]
    )
    let typingJob = try XCTUnwrap(statusWhileTyping["job"] as? [String: Any])
    XCTAssertEqual(typingJob["typing_indicator_active"] as? Bool, true)
    XCTAssertEqual(typingJob["bubble_count"] as? Int, 1)

    // Poll 4 (t=1014): Second final report bubble lands -> quiet timer starts at t=1014
    fakeNow = 1014.0
    let mergedTwoBubbles = "收到，我先核对一下。\n\n核对完成：全部 3 项指标通过，详细清单如下。"
    liveReply = DotReplySnapshot(
      conversation: "conv-dot-multi",
      isGenerating: false,
      text: mergedTwoBubbles,
      sender: "dot",
      messageCount: 3,
      typingIndicatorActive: false,
      bubbleCount: 2
    )
    try scheduler.pollRunningJobs()
    let p4 = try store.requireJob(id: sub.jobID)
    XCTAssertEqual(p4.state, .running, "Quiet window should wait before settling final Dot reply")
    XCTAssertEqual(p4.partialAnswer, mergedTwoBubbles)

    // Poll 5 (t=1017, 3s < 5s quiet window): still running
    fakeNow = 1017.0
    try scheduler.pollRunningJobs()
    XCTAssertEqual(try store.requireJob(id: sub.jobID).state, .running)

    // Poll 6 (t=1020, 6s >= 5s quiet window): settles cleanly to .done with full merged 2-bubble answer
    fakeNow = 1020.0
    try scheduler.pollRunningJobs()
    let settled = try store.requireJob(id: sub.jobID)
    XCTAssertEqual(settled.state, .done)
    XCTAssertEqual(settled.answer, mergedTwoBubbles)
    XCTAssertFalse(settled.incomplete)

    // Late 3rd bubble arrives after .done -> read-only recoverAnswer monotonically updates answer without sending
    let mergedThreeBubbles = mergedTwoBubbles + "\n\n补充：已同步归档摘要并确认零遗留告警。"
    driver.recoverHandler = { _, _, _, _, _ in
      DotRecoveryResult(
        found: true,
        isGenerating: false,
        conversation: "conv-dot-multi",
        answer: mergedThreeBubbles,
        partialAnswer: nil,
        actualModel: nil,
        quota: nil,
        reason: "recovered_verified_reply",
        typingIndicatorActive: false,
        bubbleCount: 3
      )
    }
    fakeNow = 1030.0
    let refreshed = try service.recoverAnswer(jobID: sub.jobID, allowSwitch: false)
    XCTAssertEqual(driver.sendCalls, 1, "recoverAnswer on done Dot job must NEVER resend")
    XCTAssertEqual(refreshed.state, .done)
    XCTAssertTrue(refreshed.recovered)
    XCTAssertEqual(refreshed.answer, mergedThreeBubbles)
    XCTAssertEqual(refreshed.bubbleCount, 3)
    XCTAssertEqual(try store.requireJob(id: sub.jobID).answer, mergedThreeBubbles)
  }

  func testMCPDualResourcesInlineCardMetaJobStatusAndWebConsoleCardRoute() throws {
    let paths = try makeTempPaths(name: "v024-dual-resources-web-card")
    var settings = DotCrewSettings(reportPath: evidenceReportURL().path)
    settings.targetProfile = "prof-alpha"
    settings.targetProfileAlias = "work-slot"
    try settings.save(to: paths.settingsJSON)

    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let service = DotCrewService(store: store, driver: driver, paths: paths, settings: settings)
    let server = DotCrewMCPServer(service: service)

    // 1. resources/list advertises BOTH panel.html and card.html (with scrollable: false)
    let resListLine = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":401,"method":"resources/list"}"#))
    let resList = try XCTUnwrap(
      ((try parseJSONObject(resListLine))["result"] as? [String: Any])?["resources"] as? [[String: Any]]
    )
    XCTAssertEqual(resList.count, 2)
    let cardDef = try XCTUnwrap(resList.first { ($0["uri"] as? String) == MCPAppUI.cardURI })
    XCTAssertEqual(cardDef["mimeType"] as? String, "text/html;profile=mcp-app")
    let cardMeta = try XCTUnwrap(cardDef["_meta"] as? [String: Any])
    let cardAgyMeta = try XCTUnwrap(cardMeta["com.google.antigravity/ui"] as? [String: Any])
    XCTAssertEqual(cardAgyMeta["scrollable"] as? Bool, false)

    // 2. resources/read(ui://dotcrew/card.html) serves self-contained CSP-safe inline card
    let cardReadLine = try XCTUnwrap(
      server.handleLine(
        #"{"jsonrpc":"2.0","id":402,"method":"resources/read","params":{"uri":"ui://dotcrew/card.html"}}"#
      )
    )
    let cardContents = try XCTUnwrap(
      ((try parseJSONObject(cardReadLine))["result"] as? [String: Any])?["contents"] as? [[String: Any]]
    )
    XCTAssertEqual(cardContents.count, 1)
    XCTAssertEqual(cardContents[0]["uri"] as? String, "ui://dotcrew/card.html")
    XCTAssertEqual(cardContents[0]["mimeType"] as? String, "text/html;profile=mcp-app")
    let cardReadMeta = try XCTUnwrap(cardContents[0]["_meta"] as? [String: Any])
    let cardReadAgy = try XCTUnwrap(cardReadMeta["com.google.antigravity/ui"] as? [String: Any])
    XCTAssertEqual(cardReadAgy["scrollable"] as? Bool, false)
    let cardHTML = try XCTUnwrap(cardContents[0]["text"] as? String)
    XCTAssertTrue(cardHTML.contains("ui/initialize"))
    XCTAssertTrue(cardHTML.contains("job_status"))
    XCTAssertTrue(cardHTML.contains("open_dotcrew_panel"))
    XCTAssertFalse(cardHTML.contains("<script src=\"http"))
    XCTAssertFalse(cardHTML.contains("href=\"http"))

    // 3. tools/list: ONLY submit and followup bind ui://dotcrew/card.html; read-only/query/cancel tools carry no _meta.ui; panel tools point to panel.html
    let toolsLine = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":403,"method":"tools/list"}"#))
    let tools = try XCTUnwrap(
      ((try parseJSONObject(toolsLine))["result"] as? [String: Any])?["tools"] as? [[String: Any]]
    )
    let toolsByName = Dictionary(uniqueKeysWithValues: tools.compactMap { t -> (String, [String: Any])? in
      guard let name = t["name"] as? String else { return nil }
      return (name, t)
    })
    for name in ["submit", "followup", "generate_image", "chatgpt_chat"] {
      let tool = try XCTUnwrap(toolsByName[name], "Missing tool \(name)")
      let uiMeta = try XCTUnwrap((tool["_meta"] as? [String: Any])?["ui"] as? [String: Any])
      XCTAssertEqual(uiMeta["resourceUri"] as? String, "ui://dotcrew/card.html", "Tool \(name) must bind inline card")
    }
    let headlessTools = [
      "health_check", "usage_limits", "list_jobs", "status",
      "result_by_id", "recover_answer", "cancel_job",
    ]
    for name in headlessTools {
      let tool = try XCTUnwrap(toolsByName[name], "Missing tool \(name)")
      let uiMeta = (tool["_meta"] as? [String: Any])?["ui"]
      XCTAssertNil(uiMeta, "Tool \(name) must NOT carry _meta.ui")
    }
    for panelName in ["open_dotcrew_panel", "cadence_audit"] {
      let tool = try XCTUnwrap(toolsByName[panelName])
      let uiMeta = try XCTUnwrap((tool["_meta"] as? [String: Any])?["ui"] as? [String: Any])
      XCTAssertEqual(uiMeta["resourceUri"] as? String, "ui://dotcrew/panel.html")
    }
    XCTAssertTrue(DotCrewMCPServer.serverInstructions.contains("Do NOT proactively call health_check"))
    XCTAssertTrue(DotCrewMCPServer.serverInstructions.contains("Only submit, followup, generate_image, and chatgpt_chat bind ui://dotcrew/card.html"))
    let uiActionProps = try XCTUnwrap(
      (toolsByName["dotcrew_ui_action"]?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
    )
    let actionEnum = try XCTUnwrap((uiActionProps["action"] as? [String: Any])?["enum"] as? [String])
    XCTAssertTrue(actionEnum.contains("job_status"))

    // 4. dotcrew_ui_action(action: "job_status") returns lightweight single-job + pinned profile metadata
    let subJob = try service.submit(prompt: "Live card status probe", mode: .dot)
    let jobStatusReq: [String: Any] = [
      "jsonrpc": "2.0",
      "id": 404,
      "method": "tools/call",
      "params": [
        "name": "dotcrew_ui_action",
        "arguments": ["action": "job_status", "job_id": subJob.jobID, "include_answer": true],
      ],
    ]
    let jobStatusLine = try XCTUnwrap(server.handleLine(try DotJSON.format(jobStatusReq, pretty: false)))
    let jobStatusRes = try XCTUnwrap((try parseJSONObject(jobStatusLine))["result"] as? [String: Any])
    XCTAssertEqual(jobStatusRes["isError"] as? Bool, false)
    let jsStruct = try XCTUnwrap(jobStatusRes["structuredContent"] as? [String: Any])
    XCTAssertEqual(jsStruct["ok"] as? Bool, true)
    XCTAssertEqual(jsStruct["action"] as? String, "job_status")
    XCTAssertEqual(jsStruct["is_active"] as? Bool, true)
    XCTAssertEqual(jsStruct["target_profile"] as? String, "prof-alpha")
    XCTAssertEqual(jsStruct["target_alias"] as? String, "work-slot")
    let jobPayload = try XCTUnwrap(jsStruct["job"] as? [String: Any])
    XCTAssertEqual(jobPayload["job_id"] as? String, subJob.jobID)
    XCTAssertEqual(jobPayload["target_profile"] as? String, "prof-alpha")
    XCTAssertEqual(jobPayload["target_alias"] as? String, "work-slot")

    // 5. DotCrewWebServer GET /card and GET /api/job loopback endpoints
    let webServer = DotCrewWebServer(
      service: service,
      port: 0,
      defaultReportPath: evidenceReportURL().path
    )
    let port = try webServer.start()
    defer { webServer.stop() }

    func getHTTP(_ path: String) throws -> (status: Int, body: Data) {
      let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)\(path)"))
      var req = URLRequest(url: url, timeoutInterval: 5.0)
      req.httpMethod = "GET"
      final class Box: @unchecked Sendable {
        var status = 0
        var data = Data()
        var err: Error?
      }
      let box = Box()
      let sem = DispatchSemaphore(value: 0)
      let session = URLSession(configuration: .ephemeral)
      defer { session.invalidateAndCancel() }
      session.dataTask(with: req) { data, resp, err in
        box.data = data ?? Data()
        box.status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        box.err = err
        sem.signal()
      }.resume()
      XCTAssertEqual(sem.wait(timeout: .now() + 6.0), .success)
      if let err = box.err { throw err }
      return (box.status, box.data)
    }

    let cardDefault = try getHTTP("/card")
    XCTAssertEqual(cardDefault.status, 200)
    let cardDefaultHTML = String(decoding: cardDefault.body, as: UTF8.self)
    XCTAssertTrue(cardDefaultHTML.contains("window.__DOTCREW_WEB_API__ = true;"))
    XCTAssertTrue(cardDefaultHTML.contains(subJob.jobID))

    let cardByID = try getHTTP("/card?job_id=\(subJob.jobID)")
    XCTAssertEqual(cardByID.status, 200)
    let cardMissing = try getHTTP("/card?job_id=nonexistent-id")
    XCTAssertEqual(cardMissing.status, 404)

    let apiJob = try getHTTP("/api/job?job_id=\(subJob.jobID)")
    XCTAssertEqual(apiJob.status, 200)
    let apiJobObj = try XCTUnwrap(JSONSerialization.jsonObject(with: apiJob.body) as? [String: Any])
    XCTAssertEqual(apiJobObj["ok"] as? Bool, true)
    XCTAssertEqual(apiJobObj["action"] as? String, "job_status")

    let apiMissingParam = try getHTTP("/api/job")
    XCTAssertEqual(apiMissingParam.status, 400)
    let apiUnknown = try getHTTP("/api/job?job_id=nonexistent-id")
    XCTAssertEqual(apiUnknown.status, 404)
  }

  // MARK: - 16. Round 3: Attachments Validator, MCP Schema & Fail-Fast Enqueue Guard

  func testDotAttachmentValidatorRulesAndDeduplication() throws {
    let dir = try makeTempDir(name: "attachments-validator")

    let pngURL = dir.appendingPathComponent("diagram.png")
    let jpgURL = dir.appendingPathComponent("photo.JPG")
    let pdfURL = dir.appendingPathComponent("spec.pdf")
    let txtURL = dir.appendingPathComponent("notes.txt")
    let emptyURL = dir.appendingPathComponent("empty.png")
    let symlinkURL = dir.appendingPathComponent("link.png")
    let subdirURL = dir.appendingPathComponent("folder.png")

    try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: pngURL)
    try Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]).write(to: jpgURL)
    try Data("%PDF-1.7\n".utf8).write(to: pdfURL)
    try Data("hello".utf8).write(to: txtURL)
    try Data().write(to: emptyURL)
    try FileManager.default.createDirectory(at: subdirURL, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: pngURL)

    // Empty / nil -> empty result
    XCTAssertEqual(try DotAttachmentValidator.validate(nil), [])
    XCTAssertEqual(try DotAttachmentValidator.validate([]), [])

    // Valid png/jpg/pdf + deduplication preserving order
    let dupVariant = dir.appendingPathComponent("sub/../diagram.png").path
    let validated = try DotAttachmentValidator.validate([
      pngURL.path,
      jpgURL.path,
      dupVariant,
      pdfURL.path,
    ])
    XCTAssertEqual(validated.count, 3)
    XCTAssertEqual(validated.map(\.filename), ["diagram.png", "photo.JPG", "spec.pdf"])
    XCTAssertEqual(validated.map(\.ext), ["png", "jpg", "pdf"])
    XCTAssertEqual(validated.map(\.mimeType), ["image/png", "image/jpeg", "application/pdf"])
    XCTAssertEqual(validated.map(\.isImage), [true, true, false])
    XCTAssertTrue(validated.allSatisfy { $0.sizeBytes > 0 })

    func expectInvalid(_ paths: [String], _ label: String) {
      XCTAssertThrowsError(try DotAttachmentValidator.validate(paths), label) { error in
        XCTAssertEqual((error as? DotProblem)?.code, "invalid_attachment", label)
      }
    }

    // > maxAttachments (5)
    let sixFiles = (0..<6).map { i -> String in
      let u = dir.appendingPathComponent("img\(i).png")
      try? Data([0x89, 0x50, 0x4E, 0x47]).write(to: u)
      return u.path
    }
    expectInvalid(sixFiles, "More than 5 attachments must be rejected")

    // Bad extension, symlink, missing, empty, directory, relative path, tilde missing
    expectInvalid([txtURL.path], "Disallowed extension .txt must be rejected")
    expectInvalid([symlinkURL.path], "Symlink attachment must be rejected")
    expectInvalid([dir.appendingPathComponent("missing.png").path], "Missing file must be rejected")
    expectInvalid([emptyURL.path], "0-byte file must be rejected")
    expectInvalid([subdirURL.path], "Directory must be rejected")
    expectInvalid(["relative/diagram.png"], "Relative path must be rejected")
    expectInvalid(["~/nonexistent_dotcrew_test_attachment_xyz.png"], "Missing ~/ file must be rejected")

    // Sensitive filenames & paths
    for name in [".env", "credentials.png", "id_rsa.png", "my_secret.pdf", "api_token.jpg", "cookies.png", "prod.sqlite.png", "client.pem"] {
      let sensitiveURL = dir.appendingPathComponent(name)
      try Data([0x89, 0x50, 0x4E, 0x47]).write(to: sensitiveURL)
      expectInvalid([sensitiveURL.path], "Sensitive file \(name) must be rejected")
    }

    // Extensionless file gives clear "no file extension" message (not "extension '.'")
    let noExtURL = dir.appendingPathComponent("hosts")
    try Data("127.0.0.1 localhost\n".utf8).write(to: noExtURL)
    XCTAssertThrowsError(try DotAttachmentValidator.validate([noExtURL.path])) { error in
      let problem = error as? DotProblem
      XCTAssertEqual(problem?.code, "invalid_attachment")
      let msg = problem?.message ?? ""
      XCTAssertTrue(msg.contains("no file extension"), "Unexpected message: \(msg)")
      XCTAssertFalse(msg.contains("extension '.'"), "Should not emit empty-dot wording: \(msg)")
    }
  }

  func testMCPServerAttachmentsSchemaAndSchedulerFailFast() throws {
    let paths = try makeTempPaths(name: "mcp-attachments")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let service = DotCrewService(store: store, driver: driver, paths: paths)
    let server = DotCrewMCPServer(service: service)

    let attachDir = try makeTempDir(name: "mcp-attach-files")
    let validPNG = attachDir.appendingPathComponent("arch.png")
    try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: validPNG)

    // 1. tools/list schema exposes optional attachments (maxItems: 5) on submit & followup only
    let toolsLine = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":501,"method":"tools/list"}"#))
    let tools = try XCTUnwrap(
      ((try parseJSONObject(toolsLine))["result"] as? [String: Any])?["tools"] as? [[String: Any]]
    )
    let byName = Dictionary(uniqueKeysWithValues: tools.compactMap { t -> (String, [String: Any])? in
      guard let n = t["name"] as? String else { return nil }
      return (n, t)
    })
    for name in ["submit", "followup"] {
      let tool = try XCTUnwrap(byName[name])
      let uiMeta = try XCTUnwrap((tool["_meta"] as? [String: Any])?["ui"] as? [String: Any])
      XCTAssertEqual(uiMeta["resourceUri"] as? String, "ui://dotcrew/card.html")
      let props = try XCTUnwrap((tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
      let attachSchema = try XCTUnwrap(props["attachments"] as? [String: Any])
      XCTAssertEqual(attachSchema["type"] as? String, "array")
      XCTAssertEqual(attachSchema["maxItems"] as? Int, 5)
      XCTAssertEqual((attachSchema["items"] as? [String: Any])?["type"] as? String, "string")
    }
    for name in ["health_check", "usage_limits", "list_jobs", "status", "result_by_id", "recover_answer", "cancel_job"] {
      XCTAssertNil((byName[name]?["_meta"] as? [String: Any])?["ui"])
    }
    XCTAssertTrue(DotCrewMCPServer.serverInstructions.contains("Do NOT proactively call health_check"))

    // 2. Non-string array element fails with invalid_params and never touches queue or driver
    let badTypeReq: [String: Any] = [
      "jsonrpc": "2.0",
      "id": 502,
      "method": "tools/call",
      "params": [
        "name": "submit",
        "arguments": ["prompt": "Analyze image", "attachments": [123]],
      ],
    ]
    let badTypeLine = try XCTUnwrap(server.handleLine(try DotJSON.format(badTypeReq, pretty: false)))
    let badTypeRes = try XCTUnwrap((try parseJSONObject(badTypeLine))["result"] as? [String: Any])
    XCTAssertEqual(badTypeRes["isError"] as? Bool, true)
    XCTAssertEqual((badTypeRes["structuredContent"] as? [String: Any])?["error_code"] as? String, "invalid_params")
    XCTAssertEqual(try store.listJobs(limit: 10).count, 0)
    XCTAssertEqual(driver.sendCalls, 0)

    // 3. Invalid attachment path fails fast with invalid_attachment without enqueueing or calling ChatGPT.app
    let missingPath = attachDir.appendingPathComponent("does-not-exist.png").path
    let failReq: [String: Any] = [
      "jsonrpc": "2.0",
      "id": 503,
      "method": "tools/call",
      "params": [
        "name": "submit",
        "arguments": ["prompt": "Analyze image", "attachments": [missingPath]],
      ],
    ]
    let failLine = try XCTUnwrap(server.handleLine(try DotJSON.format(failReq, pretty: false)))
    let failRes = try XCTUnwrap((try parseJSONObject(failLine))["result"] as? [String: Any])
    XCTAssertEqual(failRes["isError"] as? Bool, true)
    XCTAssertEqual((failRes["structuredContent"] as? [String: Any])?["error_code"] as? String, "invalid_attachment")
    XCTAssertEqual(try store.listJobs(limit: 10).count, 0)
    XCTAssertEqual(driver.sendCalls, 0)

    // 4. Valid attachment enqueues and persists canonical path in QueueStore
    let okReq: [String: Any] = [
      "jsonrpc": "2.0",
      "id": 504,
      "method": "tools/call",
      "params": [
        "name": "submit",
        "arguments": ["prompt": "Analyze arch diagram", "attachments": [validPNG.path]],
      ],
    ]
    let okLine = try XCTUnwrap(server.handleLine(try DotJSON.format(okReq, pretty: false)))
    let okRes = try XCTUnwrap((try parseJSONObject(okLine))["result"] as? [String: Any])
    XCTAssertEqual(okRes["isError"] as? Bool, false)
    let jobID = try XCTUnwrap((okRes["structuredContent"] as? [String: Any])?["job_id"] as? String)
    let stored = try store.requireJob(id: jobID)
    XCTAssertEqual(stored.attachmentCount, 1)
    XCTAssertEqual(stored.attachmentFilenames, ["arch.png"])
    XCTAssertEqual(driver.sendCalls, 0, "Submit only enqueues; AX send happens in scheduler")
  }

  // MARK: - 17. Round 4: Per-Job Account Provenance Migration, Isolation & Followup Inheritance

  func testQueueStoreLegacyMigrationAddsNullAccountProvenanceColumns() throws {
    let paths = try makeTempPaths(name: "legacy-v2-migration")
    try FileManager.default.createDirectory(
      at: paths.dataDir,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )

    // Create a pre-v3 SQLite table WITHOUT target_profile / target_alias columns.
    var db: OpaquePointer?
    XCTAssertEqual(sqlite3_open_v2(paths.queueSQLite.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
    let legacySQL = """
      CREATE TABLE jobs (
        id TEXT PRIMARY KEY,
        created REAL NOT NULL,
        changed REAL NOT NULL,
        state TEXT NOT NULL,
        request_json TEXT NOT NULL,
        conversation TEXT,
        parent TEXT,
        dedup TEXT UNIQUE,
        answer TEXT,
        partial_answer TEXT,
        incomplete INTEGER NOT NULL DEFAULT 0,
        requested_model TEXT,
        actual_model TEXT,
        fallback_used INTEGER NOT NULL DEFAULT 0,
        model_downgraded INTEGER NOT NULL DEFAULT 0,
        model_downgrade_reason TEXT,
        error_code TEXT,
        error_message TEXT,
        wait_reason TEXT,
        commit_point_at REAL
      );
      INSERT INTO jobs (id, created, changed, state, request_json, answer, incomplete, fallback_used, model_downgraded)
      VALUES ('legacy-job-001', 1700000000, 1700000005, 'done', '{"prompt":"old task","mode":"dot","timeout_sec":120}', 'old answer', 0, 0, 0);
      PRAGMA user_version = 2;
      """
    XCTAssertEqual(sqlite3_exec(db, legacySQL, nil, nil, nil), SQLITE_OK)
    sqlite3_close(db)

    // Open with QueueStore -> idempotent v3 migration runs.
    let store = try QueueStore(paths: paths)
    let legacyJob = try store.requireJob(id: "legacy-job-001")
    XCTAssertEqual(legacyJob.state, .done)
    XCTAssertEqual(legacyJob.answer, "old answer")
    XCTAssertNil(legacyJob.targetProfile, "Legacy row must NOT fabricate target_profile")
    XCTAssertNil(legacyJob.targetAlias, "Legacy row must NOT fabricate target_alias")

    // updateTargetIdentity stamps nil fields once and never overwrites non-nil values with nil/blank.
    let stamped = try store.updateTargetIdentity(
      jobId: "legacy-job-001",
      profile: "prof-alpha",
      alias: "alpha"
    )
    XCTAssertEqual(stamped.targetProfile, "prof-alpha")
    XCTAssertEqual(stamped.targetAlias, "alpha")

    let preserved = try store.updateTargetIdentity(
      jobId: "legacy-job-001",
      profile: nil,
      alias: "   "
    )
    XCTAssertEqual(preserved.targetProfile, "prof-alpha")
    XCTAssertEqual(preserved.targetAlias, "alpha")
  }

  func testPerJobAccountProvenanceIsolationAndFollowupInheritance() throws {
    let paths = try makeTempPaths(name: "provenance-isolation")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()

    // Insert a legacy terminal row with no provenance.
    let legacyReq = JobRequest(prompt: "Legacy unlabeled task", mode: .dot, timeoutSec: 120)
    let legacyQueued = try store.enqueue(request: legacyReq, now: 1000)
    _ = try store.claimQueued(id: legacyQueued.id, now: 1001)
    _ = try store.markDone(id: legacyQueued.id, answer: "legacy done", now: 1002)

    // Pin global account to "otis".
    var settings = DotCrewSettings.default
    settings.targetProfile = "prof-otis"
    settings.targetProfileAlias = "otis"
    try settings.save(to: paths.settingsJSON)

    let service = DotCrewService(store: store, driver: driver, paths: paths, settings: settings)

    let jobA = try service.submit(prompt: "Job under otis", mode: .chatgpt)
    XCTAssertEqual(jobA.targetProfile, "prof-otis")
    XCTAssertEqual(jobA.targetAlias, "otis")
    let jobARecord = try store.requireJob(id: jobA.jobID)
    XCTAssertEqual(jobARecord.targetProfile, "prof-otis")
    XCTAssertEqual(jobARecord.targetAlias, "otis")

    // Complete job A so we can test followup inheritance after switching pin.
    let dispatchedA = try service.scheduler.dispatchJob(id: jobA.jobID)
    XCTAssertEqual(dispatchedA.state, .running)
    XCTAssertEqual(dispatchedA.targetProfile, "prof-otis")
    XCTAssertEqual(dispatchedA.targetAlias, "otis")
    _ = try store.markDone(id: jobA.jobID, answer: "done under otis")

    // Switch global pin on disk to "work".
    settings.targetProfile = "prof-work"
    settings.targetProfileAlias = "work"
    try settings.save(to: paths.settingsJSON)

    let jobB = try service.submit(prompt: "Job under work", mode: .dot)
    XCTAssertEqual(jobB.targetProfile, "prof-work")
    XCTAssertEqual(jobB.targetAlias, "work")

    // Verify zero cross-account leakage across status, resultByID, job_status UI action, and dashboardPayload.
    let statusA = try service.status(jobID: jobA.jobID)
    XCTAssertEqual(statusA.targetProfile, "prof-otis")
    XCTAssertEqual(statusA.targetAlias, "otis")

    let resultA = try service.resultByID(jobID: jobA.jobID)
    XCTAssertEqual(resultA.targetProfile, "prof-otis")
    XCTAssertEqual(resultA.targetAlias, "otis")

    let uiStatusA = try service.handleUIAction(action: "job_status", params: ["job_id": jobA.jobID])
    XCTAssertEqual(uiStatusA["target_profile"] as? String, "prof-otis")
    XCTAssertEqual(uiStatusA["target_alias"] as? String, "otis")

    // Terminal legacy job MUST stay nil/nil even though global pin is now "work".
    let statusLegacy = try service.status(jobID: legacyQueued.id)
    XCTAssertNil(statusLegacy.targetProfile)
    XCTAssertNil(statusLegacy.targetAlias)
    let uiLegacy = try service.handleUIAction(action: "job_status", params: ["job_id": legacyQueued.id])
    XCTAssertNil(uiLegacy["target_profile"] as? String)
    XCTAssertNil(uiLegacy["target_alias"] as? String)

    let dashboard = try service.dashboardPayload(days: 30, source: .live)
    let recentByID = Dictionary(uniqueKeysWithValues: dashboard.recentJobs.map { ($0.id, $0) })
    XCTAssertEqual(recentByID[jobA.jobID]?.targetProfile, "prof-otis")
    XCTAssertEqual(recentByID[jobA.jobID]?.targetAlias, "otis")
    XCTAssertEqual(recentByID[jobB.jobID]?.targetProfile, "prof-work")
    XCTAssertEqual(recentByID[jobB.jobID]?.targetAlias, "work")
    XCTAssertNil(recentByID[legacyQueued.id]?.targetProfile)
    XCTAssertNil(recentByID[legacyQueued.id]?.targetAlias)

    // Followup on job A while global pin is "work" MUST inherit job A's "otis" provenance.
    let followupA = try service.followup(jobID: jobA.jobID, prompt: "Followup on otis")
    XCTAssertEqual(followupA.targetProfile, "prof-otis")
    XCTAssertEqual(followupA.targetAlias, "otis")
    let followupARecord = try store.requireJob(id: followupA.jobID)
    XCTAssertEqual(followupARecord.targetProfile, "prof-otis")
    XCTAssertEqual(followupARecord.targetAlias, "otis")
  }

  // MARK: - 18. Round 5: Inline Card Bot Studio Live Progress Contract

  func testInlineCardBotStudioLiveProgressContract() {
    let html = MCPAppUI.renderInlineCardHTML()
    XCTAssertTrue(html.contains(".progress-ring"))
    XCTAssertTrue(html.contains(".header-progress"))
    XCTAssertTrue(html.contains(".stepper"))
    XCTAssertTrue(html.contains(".dot-matrix"))
    XCTAssertTrue(html.contains("prefers-reduced-motion"))
    XCTAssertTrue(html.contains("forced-colors: active"))
    XCTAssertTrue(html.contains("POLL_INTERVAL_MS = 1200"))
    XCTAssertFalse(html.localizedCaseInsensitiveContains("linear-gradient"))
    XCTAssertFalse(html.localizedCaseInsensitiveContains("radial-gradient"))
    XCTAssertFalse(html.localizedCaseInsensitiveContains("conic-gradient"))
  }

  // MARK: - 19. Round 6: Inline Card 4-Skin Persistence & MCP resources/read Injection

  func testCardSkinNormalizationPersistenceAndMCPReadResourceInjection() throws {
    // 1. Normalization contract
    XCTAssertEqual(DotCrewSettings.normalizeCardSkin("studio"), "studio")
    XCTAssertEqual(DotCrewSettings.normalizeCardSkin(" KIMI "), "kimi")
    XCTAssertEqual(DotCrewSettings.normalizeCardSkin("Rail"), "rail")
    XCTAssertEqual(DotCrewSettings.normalizeCardSkin("TERMINAL"), "terminal")
    XCTAssertEqual(DotCrewSettings.normalizeCardSkin("unknown-skin"), "studio")
    XCTAssertEqual(DotCrewSettings.normalizeCardSkin("   "), "studio")
    XCTAssertEqual(DotCrewSettings.normalizeCardSkin(nil), "studio")

    // 2. Persist set_card_skin without clobbering target_profile / target_alias
    let paths = try makeTempPaths(name: "card-skin-persistence")
    var settings = DotCrewSettings.default
    settings.targetProfile = "prof-otis"
    settings.targetProfileAlias = "otis"
    try settings.save(to: paths.settingsJSON)

    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let service = DotCrewService(store: store, driver: driver, paths: paths, settings: settings)
    let server = DotCrewMCPServer(service: service)

    let setRes = try service.handleUIAction(action: "set_card_skin", params: ["skin": "rail"])
    XCTAssertEqual(setRes["ok"] as? Bool, true)
    XCTAssertEqual(setRes["card_skin"] as? String, "rail")
    XCTAssertEqual(service.currentCardSkin(), "rail")

    let reloaded = DotCrewSettings.load(from: paths.settingsJSON)
    XCTAssertEqual(reloaded.cardSkin, "rail")
    XCTAssertEqual(reloaded.targetProfile, "prof-otis")
    XCTAssertEqual(reloaded.targetProfileAlias, "otis")

    // 3. job_status carries persisted card_skin
    let job = try service.submit(prompt: "Skin sync probe", mode: .dot)
    let jsRes = try service.handleUIAction(action: "job_status", params: ["job_id": job.jobID])
    XCTAssertEqual(jsRes["card_skin"] as? String, "rail")

    // 4. tools/list exposes set_card_skin and skin enum
    let toolsLine = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":601,"method":"tools/list"}"#))
    let tools = try XCTUnwrap(
      ((try parseJSONObject(toolsLine))["result"] as? [String: Any])?["tools"] as? [[String: Any]]
    )
    let uiAction = try XCTUnwrap(tools.first { ($0["name"] as? String) == "dotcrew_ui_action" })
    let props = try XCTUnwrap((uiAction["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
    let actionEnum = try XCTUnwrap((props["action"] as? [String: Any])?["enum"] as? [String])
    XCTAssertTrue(actionEnum.contains("set_card_skin"))
    let skinEnum = try XCTUnwrap((props["skin"] as? [String: Any])?["enum"] as? [String])
    XCTAssertEqual(skinEnum, ["studio", "kimi", "rail", "terminal"])

    // 5. MCP resources/read injects persisted skin with zero gradients and all 4 skins present
    let readLine = try XCTUnwrap(
      server.handleLine(
        #"{"jsonrpc":"2.0","id":602,"method":"resources/read","params":{"uri":"ui://dotcrew/card.html"}}"#
      )
    )
    let contents = try XCTUnwrap(
      ((try parseJSONObject(readLine))["result"] as? [String: Any])?["contents"] as? [[String: Any]]
    )
    let html = try XCTUnwrap(contents.first?["text"] as? String)
    XCTAssertTrue(html.contains(#"data-skin="rail""#))
    XCTAssertTrue(html.contains(#"INITIAL_SKIN = "rail""#))
    for skin in ["studio", "kimi", "rail", "terminal"] {
      XCTAssertTrue(html.contains(skin), "card.html missing skin \(skin)")
    }
    XCTAssertFalse(html.localizedCaseInsensitiveContains("linear-gradient"))
    XCTAssertFalse(html.localizedCaseInsensitiveContains("radial-gradient"))
    XCTAssertFalse(html.localizedCaseInsensitiveContains("conic-gradient"))
  }

  // MARK: - 20. Round 7: Cool-Slate Observatory Alignment & Web Console /card Skin Sync

  func testRound7CoolSlatePanelAndWebConsoleCardSkinSync() throws {
    // 1. panel.html uses Bot Studio cool-slate dark surfaces and zero gradients / warm brown hexes
    let panelHTML = MCPAppUI.renderStandaloneHTML()
    XCTAssertTrue(panelHTML.contains("#0e1117"))
    XCTAssertTrue(panelHTML.contains("#151920"))
    XCTAssertFalse(panelHTML.localizedCaseInsensitiveContains("#141312"))
    XCTAssertFalse(panelHTML.localizedCaseInsensitiveContains("#efece6"))
    XCTAssertFalse(panelHTML.localizedCaseInsensitiveContains("linear-gradient"))
    XCTAssertFalse(panelHTML.localizedCaseInsensitiveContains("radial-gradient"))
    XCTAssertFalse(panelHTML.localizedCaseInsensitiveContains("conic-gradient"))

    // 2. card.html web mode wires /api/action set_card_skin persistence
    let webCardHTML = MCPAppUI.renderInlineCardHTML(webAPI: true)
    XCTAssertTrue(webCardHTML.contains("/api/action"))
    XCTAssertTrue(webCardHTML.contains("set_card_skin"))

    // 3. DotCrewWebServer POST /api/action set_card_skin persists & GET /card injects skin
    let paths = try makeTempPaths(name: "web-card-skin-sync")
    var settings = DotCrewSettings.default
    settings.targetProfile = "prof-otis"
    settings.targetProfileAlias = "otis"
    try settings.save(to: paths.settingsJSON)

    let store = try QueueStore(paths: paths)
    let service = DotCrewService(store: store, driver: MockDotAXDriver(), paths: paths, settings: settings)
    let webServer = DotCrewWebServer(
      service: service,
      port: 0,
      defaultReportPath: evidenceReportURL().path
    )
    let port = try webServer.start()
    defer { webServer.stop() }

    func sendHTTP(_ method: String, _ path: String, body: Data? = nil) throws -> (status: Int, body: Data) {
      let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)\(path)"))
      var req = URLRequest(url: url, timeoutInterval: 5.0)
      req.httpMethod = method
      if let body {
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      }
      final class Box: @unchecked Sendable {
        var status = 0
        var data = Data()
        var err: Error?
      }
      let box = Box()
      let sem = DispatchSemaphore(value: 0)
      let session = URLSession(configuration: .ephemeral)
      defer { session.invalidateAndCancel() }
      session.dataTask(with: req) { data, resp, err in
        box.data = data ?? Data()
        box.status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        box.err = err
        sem.signal()
      }.resume()
      XCTAssertEqual(sem.wait(timeout: .now() + 6.0), .success)
      if let err = box.err { throw err }
      return (box.status, box.data)
    }

    let payload = try JSONSerialization.data(withJSONObject: ["action": "set_card_skin", "skin": "rail"])
    let postRes = try sendHTTP("POST", "/api/action", body: payload)
    XCTAssertEqual(postRes.status, 200)
    let postJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: postRes.body) as? [String: Any])
    XCTAssertEqual(postJSON["ok"] as? Bool, true)
    XCTAssertEqual(postJSON["card_skin"] as? String, "rail")

    let reloaded = DotCrewSettings.load(from: paths.settingsJSON)
    XCTAssertEqual(reloaded.cardSkin, "rail")
    XCTAssertEqual(reloaded.targetProfile, "prof-otis")

    let persistedCard = try sendHTTP("GET", "/card")
    XCTAssertEqual(persistedCard.status, 200)
    let persistedHTML = String(decoding: persistedCard.body, as: UTF8.self)
    XCTAssertTrue(persistedHTML.contains(#"data-skin="rail""#))

    let overrideCard = try sendHTTP("GET", "/card?skin=terminal")
    XCTAssertEqual(overrideCard.status, 200)
    let overrideHTML = String(decoding: overrideCard.body, as: UTF8.self)
    XCTAssertTrue(overrideHTML.contains(#"data-skin="terminal""#))
  }

  // MARK: - 21. Round 8: generate_image, QueueStore v4, Validators, AX Helpers, result_by_id image_mode & /api/image

  func testQueueStoreV4ImageMigrationAndGeneratedImagesRoundTrip() throws {
    let paths = try makeTempPaths(name: "legacy-v3-image-migration")
    try FileManager.default.createDirectory(
      at: paths.dataDir,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )

    // Create a pre-v4 SQLite jobs table WITHOUT images_json / image_error.
    var db: OpaquePointer?
    XCTAssertEqual(sqlite3_open_v2(paths.queueSQLite.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
    let legacySQL = """
      CREATE TABLE jobs (
        id TEXT PRIMARY KEY,
        created REAL NOT NULL,
        changed REAL NOT NULL,
        state TEXT NOT NULL,
        request_json TEXT NOT NULL,
        conversation TEXT,
        parent TEXT,
        dedup TEXT UNIQUE,
        answer TEXT,
        partial_answer TEXT,
        incomplete INTEGER NOT NULL DEFAULT 0,
        requested_model TEXT,
        actual_model TEXT,
        fallback_used INTEGER NOT NULL DEFAULT 0,
        model_downgraded INTEGER NOT NULL DEFAULT 0,
        model_downgrade_reason TEXT,
        error_code TEXT,
        error_message TEXT,
        wait_reason TEXT,
        commit_point_at REAL,
        target_profile TEXT,
        target_alias TEXT
      );
      INSERT INTO jobs (id, created, changed, state, request_json, answer, incomplete, fallback_used, model_downgraded)
      VALUES ('legacy-v3-job', 1700000000, 1700000005, 'done', '{"prompt":"old","mode":"chatgpt","timeout_sec":120}', 'ok', 0, 0, 0);
      PRAGMA user_version = 3;
      """
    XCTAssertEqual(sqlite3_exec(db, legacySQL, nil, nil, nil), SQLITE_OK)
    sqlite3_close(db)

    let store = try QueueStore(paths: paths)
    let legacy = try store.requireJob(id: "legacy-v3-job")
    XCTAssertNil(legacy.generatedImages)
    XCTAssertNil(legacy.imageError)

    let sample = DotGeneratedImage(
      path: "/tmp/example/image-1.png",
      filename: "image-1.png",
      mimeType: "image/png",
      width: 1024,
      height: 768,
      sizeBytes: 42000,
      sha256: String(repeating: "a", count: 64),
      captureSource: "download",
      copiedTo: "/tmp/out/dotcrew-abc-1.png"
    )
    let updated = try store.updateGeneratedImages(
      jobId: "legacy-v3-job",
      images: [sample],
      imageError: nil
    )
    XCTAssertEqual(updated.generatedImages, [sample])
    XCTAssertNil(updated.imageError)

    let reloaded = try QueueStore(paths: paths).requireJob(id: "legacy-v3-job")
    XCTAssertEqual(reloaded.generatedImages, [sample])
    XCTAssertNil(reloaded.imageError)

    let withErr = try store.updateGeneratedImages(
      jobId: "legacy-v3-job",
      images: nil,
      imageError: "no_generated_image_found"
    )
    XCTAssertNil(withErr.generatedImages)
    XCTAssertEqual(withErr.imageError, "no_generated_image_found")
  }

  func testDotImageContractValidatorAndAXImageHelpers() throws {
    let dir = try makeTempDir(name: "image-validator")
    let outDir = dir.appendingPathComponent("output", isDirectory: true)
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let symlinkOut = dir.appendingPathComponent("link-out")
    try FileManager.default.createSymbolicLink(at: symlinkOut, withDestinationURL: outDir)
    let fileInstead = dir.appendingPathComponent("not-a-dir.png")
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: fileInstead)

    // Aspect ratio validation
    XCTAssertNil(try DotImageContractValidator.validateAspectRatio(nil))
    XCTAssertEqual(try DotImageContractValidator.validateAspectRatio("16:9"), "16:9")
    XCTAssertEqual(try DotImageContractValidator.validateAspectRatio(" 1:1 "), "1:1")
    XCTAssertEqual(try DotImageContractValidator.validateAspectRatio("3:4"), "3:4")
    for bad in ["0:9", "16:0", "bad", "1234:1", "16/9"] {
      XCTAssertThrowsError(try DotImageContractValidator.validateAspectRatio(bad), bad) { err in
        XCTAssertEqual((err as? DotProblem)?.code, "invalid_aspect_ratio")
      }
    }

    // Output dir validation
    XCTAssertNil(try DotImageContractValidator.validateOutputDir(nil))
    let resolvedOut = try DotImageContractValidator.validateOutputDir(outDir.path)
    XCTAssertNotNil(resolvedOut)
    for badDir in [
      dir.appendingPathComponent("missing").path,
      symlinkOut.path,
      fileInstead.path,
      "/etc",
      "/Users/example/.ssh",
    ] {
      XCTAssertThrowsError(try DotImageContractValidator.validateOutputDir(badDir), badDir) { err in
        XCTAssertEqual((err as? DotProblem)?.code, "invalid_output_dir")
      }
    }

    // Pure AX image helpers
    XCTAssertTrue(DotAXEngine.isImageGeneratingText("Creating image..."))
    XCTAssertTrue(DotAXEngine.isImageGeneratingText("正在生成图片"))
    XCTAssertTrue(DotAXEngine.isImageGeneratingText("图片生成中"))
    XCTAssertFalse(DotAXEngine.isImageGeneratingText("Here is a concise summary of Swift concurrency."))

    XCTAssertTrue(DotAXEngine.isDownloadImageButtonLabel("Download image"))
    XCTAssertTrue(DotAXEngine.isDownloadImageButtonLabel("下载图片"))
    XCTAssertFalse(DotAXEngine.isDownloadImageButtonLabel("Download desktop app"))
    XCTAssertFalse(DotAXEngine.isDownloadImageButtonLabel("Export PDF"))

    XCTAssertTrue(DotAXEngine.isGeneratedImageCandidate(width: 512, height: 512))
    XCTAssertTrue(DotAXEngine.isGeneratedImageCandidate(width: 128, height: 128))
    XCTAssertFalse(DotAXEngine.isGeneratedImageCandidate(width: 48, height: 48))

    // imageGenerationPrompt appends aspect ratio and never leaks outputDir
    let sent = DotAXEngine.imageGenerationPrompt(basePrompt: "Draw a minimal cat", aspectRatio: "16:9")
    XCTAssertTrue(sent.contains("Draw a minimal cat"))
    XCTAssertTrue(sent.contains("16:9"))
    XCTAssertFalse(sent.contains(outDir.path))
  }

  func testMCPGenerateImageSchemaResultByIDImageModesAndWebImageRoute() throws {
    let paths = try makeTempPaths(name: "mcp-generate-image")
    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let service = DotCrewService(store: store, driver: driver, paths: paths)
    let server = DotCrewMCPServer(service: service)

    // 1. tools/list contract: 14 total (13 model + 1 app-only); only 4 dispatch tools bind card.html
    let toolsLine = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":701,"method":"tools/list"}"#))
    let tools = try XCTUnwrap(
      ((try parseJSONObject(toolsLine))["result"] as? [String: Any])?["tools"] as? [[String: Any]]
    )
    XCTAssertEqual(tools.count, 14)
    let byName = Dictionary(uniqueKeysWithValues: tools.compactMap { t -> (String, [String: Any])? in
      guard let n = t["name"] as? String else { return nil }
      return (n, t)
    })
    for name in ["submit", "followup", "generate_image", "chatgpt_chat"] {
      let uiMeta = try XCTUnwrap((byName[name]?["_meta"] as? [String: Any])?["ui"] as? [String: Any])
      XCTAssertEqual(uiMeta["resourceUri"] as? String, "ui://dotcrew/card.html")
    }
    for name in ["health_check", "usage_limits", "list_jobs", "status", "result_by_id", "recover_answer", "cancel_job"] {
      XCTAssertNil((byName[name]?["_meta"] as? [String: Any])?["ui"])
    }
    let genProps = try XCTUnwrap((byName["generate_image"]?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
    XCTAssertEqual((genProps["mode"] as? [String: Any])?["default"] as? String, "chatgpt")
    XCTAssertNotNil(genProps["aspect_ratio"])
    XCTAssertNotNil(genProps["output_dir"])
    XCTAssertNotNil(genProps["attachments"])
    let resProps = try XCTUnwrap((byName["result_by_id"]?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
    XCTAssertEqual((resProps["image_mode"] as? [String: Any])?["enum"] as? [String], ["file", "preview", "inline", "none"])

    // 2. generate_image fail-fast on bad aspect_ratio / output_dir (0 DB rows)
    for (reqID, args, expectedCode) in [
      (702, ["prompt": "cat", "aspect_ratio": "bad"] as [String: Any], "invalid_aspect_ratio"),
      (703, ["prompt": "cat", "output_dir": "/nonexistent_dotcrew_out_xyz"], "invalid_output_dir"),
    ] {
      let req: [String: Any] = ["jsonrpc": "2.0", "id": reqID, "method": "tools/call", "params": ["name": "generate_image", "arguments": args]]
      let line = try XCTUnwrap(server.handleLine(try DotJSON.format(req, pretty: false)))
      let result = try XCTUnwrap((try parseJSONObject(line))["result"] as? [String: Any])
      XCTAssertEqual(result["isError"] as? Bool, true)
      XCTAssertEqual((result["structuredContent"] as? [String: Any])?["error_code"] as? String, expectedCode)
    }
    XCTAssertEqual(try store.listJobs(limit: 10).count, 0)

    // 3. Create a real 1200x800 PNG inside paths.dataDir/images/<jobID>/image-1.png
    let job = try service.generateImage(prompt: "Minimalist studio icon", mode: .chatgpt, aspectRatio: "3:2")
    let jobDir = paths.dataDir.appendingPathComponent("images/\(job.jobID)", isDirectory: true)
    try FileManager.default.createDirectory(at: jobDir, withIntermediateDirectories: true)
    let pngURL = jobDir.appendingPathComponent("image-1.png")

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = try XCTUnwrap(CGContext(
      data: nil,
      width: 1200,
      height: 800,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    ctx.setFillColor(red: 0.25, green: 0.41, blue: 0.85, alpha: 1.0)
    ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
    let cgImage = try XCTUnwrap(ctx.makeImage())
    let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(pngURL as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, cgImage, nil)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    let pngData = try Data(contentsOf: pngURL)

    _ = try store.claimQueued(id: job.jobID)
    _ = try store.markDone(id: job.jobID, answer: "Generated image ready")
    let genImg = DotGeneratedImage(
      path: pngURL.path,
      filename: "image-1.png",
      mimeType: "image/png",
      width: 1200,
      height: 800,
      sizeBytes: Int64(pngData.count),
      sha256: String(repeating: "b", count: 64),
      captureSource: "window_crop",
      copiedTo: nil
    )
    _ = try store.updateGeneratedImages(jobId: job.jobID, images: [genImg], imageError: nil)

    func decodeImageDims(_ b64: String) throws -> (Int, Int) {
      let data = try XCTUnwrap(Data(base64Encoded: b64))
      let src = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
      let img = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
      return (img.width, img.height)
    }
    func callResult(_ id: Int, mode: String) throws -> ([String: Any], [[String: Any]]) {
      let req: [String: Any] = [
        "jsonrpc": "2.0",
        "id": id,
        "method": "tools/call",
        "params": ["name": "result_by_id", "arguments": ["job_id": job.jobID, "image_mode": mode]],
      ]
      let line = try XCTUnwrap(server.handleLine(try DotJSON.format(req, pretty: false)))
      let res = try XCTUnwrap((try parseJSONObject(line))["result"] as? [String: Any])
      let structured = try XCTUnwrap(res["structuredContent"] as? [String: Any])
      let content = try XCTUnwrap(res["content"] as? [[String: Any]])
      return (structured, content)
    }

    // file mode
    let (fileStruct, fileContent) = try callResult(704, mode: "file")
    XCTAssertEqual(fileContent.count, 1)
    XCTAssertEqual((fileStruct["images"] as? [[String: Any]])?.count, 1)

    // preview mode (<=768px)
    let (_, prevContent) = try callResult(705, mode: "preview")
    XCTAssertEqual(prevContent.count, 2)
    XCTAssertEqual(prevContent[1]["type"] as? String, "image")
    XCTAssertEqual(prevContent[1]["mimeType"] as? String, "image/png")
    let prevDims = try decodeImageDims(try XCTUnwrap(prevContent[1]["data"] as? String))
    XCTAssertLessThanOrEqual(max(prevDims.0, prevDims.1), 768)

    // inline mode (full 1200x800)
    let (_, inlContent) = try callResult(706, mode: "inline")
    XCTAssertEqual(inlContent.count, 2)
    let inlDims = try decodeImageDims(try XCTUnwrap(inlContent[1]["data"] as? String))
    XCTAssertEqual(inlDims.0, 1200)
    XCTAssertEqual(inlDims.1, 800)

    // none mode
    let (noneStruct, noneContent) = try callResult(707, mode: "none")
    XCTAssertEqual(noneContent.count, 1)
    XCTAssertNil(noneStruct["images"])

    // 4. WebConsole GET /api/image security & serving
    let webServer = DotCrewWebServer(
      service: service,
      port: 0,
      defaultReportPath: evidenceReportURL().path
    )
    let port = try webServer.start()
    defer { webServer.stop() }

    func getHTTP(_ path: String) throws -> (status: Int, contentType: String?, body: Data) {
      let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)\(path)"))
      var req = URLRequest(url: url, timeoutInterval: 5.0)
      req.httpMethod = "GET"
      final class Box: @unchecked Sendable {
        var status = 0
        var contentType: String?
        var data = Data()
        var err: Error?
      }
      let box = Box()
      let sem = DispatchSemaphore(value: 0)
      let session = URLSession(configuration: .ephemeral)
      defer { session.invalidateAndCancel() }
      session.dataTask(with: req) { data, resp, err in
        box.data = data ?? Data()
        let http = resp as? HTTPURLResponse
        box.status = http?.statusCode ?? 0
        box.contentType = http?.value(forHTTPHeaderField: "Content-Type")
        box.err = err
        sem.signal()
      }.resume()
      XCTAssertEqual(sem.wait(timeout: .now() + 6.0), .success)
      if let err = box.err { throw err }
      return (box.status, box.contentType, box.data)
    }

    let okImg = try getHTTP("/api/image?job_id=\(job.jobID)&index=0")
    XCTAssertEqual(okImg.status, 200)
    XCTAssertEqual(okImg.contentType, "image/png")
    XCTAssertEqual(okImg.body, pngData)

    XCTAssertEqual(try getHTTP("/api/image?job_id=\(job.jobID)&index=5").status, 404)
    XCTAssertEqual(try getHTTP("/api/image?job_id=nonexistent-job&index=0").status, 404)
    XCTAssertEqual(try getHTTP("/api/image?job_id=\(job.jobID)&index=-1").status, 400)
  }

  // MARK: - 22. Round 9: DOTCREW_SUBAGENT=1 Anti-Recursion Guard

  func testAntiRecursionGuardBlocksDispatchWhenDotCrewSubagentEnvSet() throws {
    for truthy in ["1", "true", "TRUE", " yes ", "on"] {
      XCTAssertTrue(DotCrewService.isRecursionGuardActive(environment: ["DOTCREW_SUBAGENT": truthy]))
    }
    for falsy in ["", "0", "false", "no", "off"] {
      XCTAssertFalse(DotCrewService.isRecursionGuardActive(environment: ["DOTCREW_SUBAGENT": falsy]))
    }
    XCTAssertFalse(DotCrewService.isRecursionGuardActive(environment: [:]))

    // 1. Blocked environments cause submit / followup / generateImage to fail fast before DB/AX
    for val in ["1", "true", "yes", "on"] {
      let paths = try makeTempPaths(name: "recursion-blocked-\(val)")
      let store = try QueueStore(paths: paths)
      let driver = MockDotAXDriver()
      let service = DotCrewService(
        store: store,
        driver: driver,
        paths: paths,
        environment: ["DOTCREW_SUBAGENT": val]
      )
      XCTAssertThrowsError(try service.submit(prompt: "recurse")) { err in
        XCTAssertEqual((err as? DotProblem)?.code, "recursion_blocked")
      }
      XCTAssertThrowsError(try service.followup(jobID: "parent-1", prompt: "recurse")) { err in
        XCTAssertEqual((err as? DotProblem)?.code, "recursion_blocked")
      }
      XCTAssertThrowsError(try service.generateImage(prompt: "recurse")) { err in
        XCTAssertEqual((err as? DotProblem)?.code, "recursion_blocked")
      }
      XCTAssertEqual(try store.listJobs(limit: 10).count, 0)
      XCTAssertEqual(driver.sendCalls, 0)

      // Read-only query tools remain unaffected
      XCTAssertEqual(try service.listJobs(limit: 10).totalReturned, 0)
      XCTAssertNoThrow(try service.healthCheck())
    }

    // 2. Unset / "0" / "false" allow normal enqueueing
    for env in [[:], ["DOTCREW_SUBAGENT": "0"], ["DOTCREW_SUBAGENT": "false"]] {
      let paths = try makeTempPaths(name: "recursion-allowed")
      let store = try QueueStore(paths: paths)
      let driver = MockDotAXDriver()
      let service = DotCrewService(store: store, driver: driver, paths: paths, environment: env)
      let job = try service.submit(prompt: "Normal task", mode: .chatgpt)
      XCTAssertEqual(job.state, .queued)
      XCTAssertEqual(try store.listJobs(limit: 10).count, 1)
    }
  }

  // MARK: - 23. Track B: DotDevSpaceBridge, chatgpt_chat & Native Dot Isolation

  func testTrackBDevSpaceBridgeChatGPTChatAndDotNativeIsolation() throws {
    // 1. JSONC parsing (preserves https://), trailing commas, longest-root & boundary check
    let jsonc = """
      {
        // comment with https://example.com
        /* block
           comment */
        "url": "https://example.com/a//b",
        "workspaces": {
          "allowedRoots": [
            "/Volumes/Workspace",
            "/Volumes/Workspace/Builds",
          ],
        },
      }
      """
    XCTAssertTrue(DotDevSpaceBridge.stripJSONC(jsonc).contains("https://example.com/a//b"))
    let roots = DotDevSpaceBridge.parseAllowedRoots(fromJSONC: jsonc)
    XCTAssertEqual(roots, ["/Volumes/Workspace", "/Volumes/Workspace/Builds"])

    let deep = DotDevSpaceBridge.matchingRoot(for: "/Volumes/Workspace/Builds/proj", allowedRoots: roots)
    XCTAssertEqual(deep?.root, "/Volumes/Workspace/Builds")
    XCTAssertNil(DotDevSpaceBridge.matchingRoot(for: "/Volumes/Workspace2/proj", allowedRoots: ["/Volumes/Workspace"]))

    // 2. chatgpt_chat with DevSpace-covered project vs uncovered vs native Dot
    let paths = try makeTempPaths(name: "trackb-devspace")
    let rootDir = paths.dataDir.appendingPathComponent("ws-root", isDirectory: true)
    let projDir = rootDir.appendingPathComponent("demo-repo", isDirectory: true)
    let outsideDir = paths.dataDir.appendingPathComponent("outside", isDirectory: true)
    try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)

    let dsCfg = paths.dataDir.appendingPathComponent("devspace.jsonc")
    try """
      { "workspaces": { "allowedRoots": ["\(rootDir.path)",], }, }
      """.write(to: dsCfg, atomically: true, encoding: .utf8)

    let store = try QueueStore(paths: paths)
    let driver = MockDotAXDriver()
    let service = DotCrewService(
      store: store,
      driver: driver,
      paths: paths,
      environment: ["DEVSPACE_CONFIG_PATH": dsCfg.path]
    )

    let chatJob = try service.chatgptChat(prompt: "Inspect repo", project: projDir.path)
    XCTAssertEqual(chatJob.mode, .chatgpt)
    XCTAssertEqual(chatJob.requestedModel, "gpt-6.2-sol")
    XCTAssertEqual(chatJob.routeLane, "chatgpt_devspace")
    XCTAssertNotNil(chatJob.devspaceProject)
    XCTAssertNotNil(chatJob.devspaceRoot)
    let storedChat = try store.requireJob(id: chatJob.jobID)
    XCTAssertTrue(storedChat.request.prompt.contains("open_workspace"))
    XCTAssertTrue(storedChat.request.prompt.contains("DOTCREW_SUBAGENT=1"))

    // Outside DevSpace -> fail-fast devspace_project_not_allowed
    XCTAssertThrowsError(
      try service.chatgptChat(prompt: "Outside", project: outsideDir.path)
    ) { err in
      XCTAssertEqual((err as? DotProblem)?.code, "devspace_project_not_allowed")
    }

    // Native mode=.dot with project stays 100% native (NO DevSpace injection)
    let dotJob = try service.submit(prompt: "Dot native read", mode: .dot, project: projDir.path)
    XCTAssertNil(dotJob.routeLane)
    XCTAssertNil(dotJob.devspaceProject)
    let storedDot = try store.requireJob(id: dotJob.jobID)
    XCTAssertFalse(storedDot.request.prompt.contains("open_workspace"))

    // Explicit useDevSpace: true on mode=.dot -> invalid_devspace_mode
    XCTAssertThrowsError(
      try service.submit(prompt: "Bad", mode: .dot, project: projDir.path, useDevSpace: true)
    ) { err in
      XCTAssertEqual((err as? DotProblem)?.code, "invalid_devspace_mode")
    }

    // DOTCREW_SUBAGENT=1 blocks chatgpt_chat
    let guarded = DotCrewService(
      store: store,
      driver: driver,
      paths: paths,
      environment: ["DEVSPACE_CONFIG_PATH": dsCfg.path, "DOTCREW_SUBAGENT": "1"]
    )
    XCTAssertThrowsError(try guarded.chatgptChat(prompt: "Recurse")) { err in
      XCTAssertEqual((err as? DotProblem)?.code, "recursion_blocked")
    }

    // healthCheck exposes read-only devspace metadata
    let health = try service.healthCheck()
    XCTAssertEqual(health.devspace?.enabled, true)
    XCTAssertEqual(health.devspace?.allowedRootsCount, 1)

    // MCP tools/list exposes chatgpt_chat (card-bound) and submit.use_devspace
    let server = DotCrewMCPServer(service: service)
    let toolsLine = try XCTUnwrap(server.handleLine(#"{"jsonrpc":"2.0","id":801,"method":"tools/list"}"#))
    let tools = try XCTUnwrap(((try parseJSONObject(toolsLine))["result"] as? [String: Any])?["tools"] as? [[String: Any]])
    let byName = Dictionary(uniqueKeysWithValues: tools.compactMap { t -> (String, [String: Any])? in
      guard let n = t["name"] as? String else { return nil }
      return (n, t)
    })
    let subProps = try XCTUnwrap((byName["submit"]?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
    XCTAssertNotNil(subProps["use_devspace"])
    let cardHTML = MCPAppUI.renderInlineCardHTML()
    XCTAssertTrue(cardHTML.contains("ChatGPT · DevSpace"))
    XCTAssertFalse(cardHTML.localizedCaseInsensitiveContains("linear-gradient"))
  }
}
