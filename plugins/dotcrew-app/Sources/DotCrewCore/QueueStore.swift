import Darwin
import Foundation
import SQLite3
import notify

// MARK: - Darwin Queue Change Notification IPC

public enum DotQueueNotify {
  public static let queueChangedName = DotCrewInfo.queueChangedNotification
  public static let activateUIName = DotCrewInfo.activateUINotification
  public static let openSettingsName = DotCrewInfo.openSettingsNotification

  public static func postQueueChanged() {
    _ = notify_post(queueChangedName)
  }

  public static func postActivateUI() {
    _ = notify_post(activateUIName)
  }

  public static func postOpenSettings() {
    _ = notify_post(openSettingsName)
  }
}

public final class DotDarwinObserver {
  private var token: Int32 = NOTIFY_TOKEN_INVALID

  public init(name: String, queue: DispatchQueue, handler: @escaping () -> Void) {
    var outToken: Int32 = NOTIFY_TOKEN_INVALID
    let status = notify_register_dispatch(name, &outToken, queue) { _ in
      handler()
    }
    if status == NOTIFY_STATUS_OK {
      token = outToken
    }
  }

  deinit {
    if token != NOTIFY_TOKEN_INVALID {
      notify_cancel(token)
      token = NOTIFY_TOKEN_INVALID
    }
  }
}

public final class DotQueueObserver {
  private var token: Int32 = NOTIFY_TOKEN_INVALID

  public init(queue: DispatchQueue, handler: @escaping () -> Void) {
    var outToken: Int32 = NOTIFY_TOKEN_INVALID
    let status = notify_register_dispatch(DotQueueNotify.queueChangedName, &outToken, queue) { _ in
      handler()
    }
    if status == NOTIFY_STATUS_OK {
      token = outToken
    }
  }

  deinit {
    if token != NOTIFY_TOKEN_INVALID {
      notify_cancel(token)
      token = NOTIFY_TOKEN_INVALID
    }
  }
}

public final class DotQueueWakeupWaiter {
  private let semaphore = DispatchSemaphore(value: 0)
  private var observer: DotQueueObserver?

  public init() {
    let q = DispatchQueue(label: "DotCrew.notify-waiter", qos: .utility)
    observer = DotQueueObserver(queue: q) { [weak self] in
      self?.semaphore.signal()
    }
  }

  public func wait(seconds: TimeInterval) {
    guard seconds > 0 else { return }
    _ = semaphore.wait(timeout: .now() + seconds)
  }

  public func signal() {
    semaphore.signal()
  }
}

// MARK: - Typed SQLite Values

private enum SQLValue {
  case null
  case text(String)
  case double(Double)
  case int64(Int64)
  case bool(Bool)
}

// MARK: - Zero-Dependency SQLite WAL Queue Store

public final class QueueStore {
  public let url: URL
  private var db: OpaquePointer?
  private let lock = NSRecursiveLock()
  private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

  public static let crashInterruptedErrorCode = "runner_interrupted_check_chatgpt"

  public init(at url: URL) throws {
    self.url = url
    let dir = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: dir,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )

    var handle: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
    guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let opened = handle else {
      let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite_open_failed"
      if let handle { sqlite3_close(handle) }
      throw DotProblem("db_open_failed", message: "Failed to open \(url.path): \(msg)")
    }
    self.db = opened
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)

    sqlite3_busy_timeout(opened, 5000)
    try execLocked("PRAGMA journal_mode=WAL;")
    try execLocked("PRAGMA busy_timeout=5000;")
    try execLocked("PRAGMA synchronous=NORMAL;")

    try execLocked(
      """
      CREATE TABLE IF NOT EXISTS jobs (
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
        target_alias TEXT,
        images_json TEXT,
        image_error TEXT
      );
      """
    )
    // Schema v2/v3/v4 idempotent migrations for existing queue.sqlite DBs.
    let existingCols = Set(
      (try queryLocked("PRAGMA table_info(jobs);")).compactMap { $0["name"] as? String }
    )
    if !existingCols.contains("fallback_used") {
      try execLocked("ALTER TABLE jobs ADD COLUMN fallback_used INTEGER NOT NULL DEFAULT 0;")
    }
    if !existingCols.contains("target_profile") {
      try execLocked("ALTER TABLE jobs ADD COLUMN target_profile TEXT;")
    }
    if !existingCols.contains("target_alias") {
      try execLocked("ALTER TABLE jobs ADD COLUMN target_alias TEXT;")
    }
    if !existingCols.contains("images_json") {
      try execLocked("ALTER TABLE jobs ADD COLUMN images_json TEXT;")
    }
    if !existingCols.contains("image_error") {
      try execLocked("ALTER TABLE jobs ADD COLUMN image_error TEXT;")
    }
    try execLocked("CREATE INDEX IF NOT EXISTS idx_jobs_state ON jobs(state);")
    try execLocked("CREATE INDEX IF NOT EXISTS idx_jobs_state_changed ON jobs(state, changed);")
    try execLocked("CREATE INDEX IF NOT EXISTS idx_jobs_created ON jobs(created);")
    try execLocked("CREATE INDEX IF NOT EXISTS idx_jobs_parent ON jobs(parent);")
    try execLocked("PRAGMA user_version = 4;")
  }

  public convenience init(paths: DotCrewPaths = .current) throws {
    try self.init(at: paths.queueSQLite)
  }

  public convenience init(inDataDir dataDir: URL) throws {
    try self.init(at: dataDir.appendingPathComponent("queue.sqlite"))
  }

  deinit {
    lock.lock()
    defer { lock.unlock() }
    if let db {
      sqlite3_close(db)
      self.db = nil
    }
  }

  // MARK: - Diagnostics

  public func currentJournalMode() throws -> String {
    try withLock {
      let rows = try queryLocked("PRAGMA journal_mode;")
      return (rows.first?["journal_mode"] as? String)?.lowercased() ?? "unknown"
    }
  }

  // MARK: - Crash-Recovery Bootstrap

  /// Crash-recovery invariant:
  /// - Any job left in `starting` or `sending` MUST transition to `unconfirmed`
  ///   with `errorCode = "runner_interrupted_check_chatgpt"` (NEVER requeue!).
  /// - Jobs in `running` remain `running`.
  @discardableResult
  public func bootstrap(now: Double = Date().timeIntervalSince1970) throws -> Int {
    let transitioned: Int = try withImmediateTransaction {
      try execLocked(
        """
        UPDATE jobs
        SET state = 'unconfirmed',
            error_code = ?,
            error_message = COALESCE(error_message, ?),
            incomplete = 1,
            wait_reason = NULL,
            changed = ?
        WHERE state IN ('starting', 'sending')
        """,
        [
          .text(Self.crashInterruptedErrorCode),
          .text("Runner was interrupted while starting or sending; inspect ChatGPT or call recover_answer instead of resending."),
          .double(now),
        ]
      )
      return Int(sqlite3_changes(db))
    }
    if transitioned > 0 {
      DotQueueNotify.postQueueChanged()
    }
    return transitioned
  }

  // MARK: - Enqueue & Idempotency

  public func enqueue(
    request: JobRequest,
    dedup: String? = nil,
    parent: String? = nil,
    id: String? = nil,
    waitReason: String? = nil,
    now: Double = Date().timeIntervalSince1970,
    targetProfile: String? = nil,
    targetAlias: String? = nil,
    generatedImages: [DotGeneratedImage]? = nil,
    imageError: String? = nil
  ) throws -> JobRecord {
    try enqueueWithStatus(
      request: request,
      dedup: dedup,
      parent: parent,
      id: id,
      waitReason: waitReason,
      now: now,
      targetProfile: targetProfile,
      targetAlias: targetAlias,
      generatedImages: generatedImages,
      imageError: imageError
    ).job
  }

  public func enqueueWithStatus(
    request: JobRequest,
    dedup: String? = nil,
    parent: String? = nil,
    id: String? = nil,
    waitReason: String? = nil,
    now: Double = Date().timeIntervalSince1970,
    targetProfile: String? = nil,
    targetAlias: String? = nil,
    generatedImages: [DotGeneratedImage]? = nil,
    imageError: String? = nil
  ) throws -> (job: JobRecord, deduplicated: Bool) {
    let canonicalRequest = try request.canonicalJSON()
    let normalizedDedup = Self.nonEmptyTrimmed(dedup)
    let effectiveParent = Self.nonEmptyTrimmed(parent) ?? Self.nonEmptyTrimmed(request.previous)
    let requestedModel = Self.nonEmptyTrimmed(request.model)
    let initialConversation = Self.nonEmptyTrimmed(request.conversation)
    let initialWaitReason = Self.nonEmptyTrimmed(waitReason)
    let normalizedProfile = Self.nonEmptyTrimmed(targetProfile)
    let normalizedAlias = Self.nonEmptyTrimmed(targetAlias)
    let encodedImages = try Self.encodeImagesJSON(generatedImages)
    let normalizedImageError = Self.nonEmptyTrimmed(imageError)
    let jobID = Self.nonEmptyTrimmed(id) ?? UUID().uuidString.lowercased()

    let result: (job: JobRecord, deduplicated: Bool) = try withImmediateTransaction {
      if let key = normalizedDedup,
        let existingRow = try queryLocked("SELECT * FROM jobs WHERE dedup = ? LIMIT 1", [.text(key)]).first
      {
        let existing = try parseJob(existingRow)
        let existingCanonical = try existing.request.canonicalJSON()
        if existingCanonical == canonicalRequest && existing.parent == effectiveParent {
          return (existing, true)
        }
        throw DotProblem(
          "request_id_conflict",
          message: "Duplicate request_id '\(key)' conflicts with an existing job having a different payload."
        )
      }

      try execLocked(
        """
        INSERT INTO jobs (
          id, created, changed, state, request_json, conversation, parent, dedup,
          answer, partial_answer, incomplete, requested_model, actual_model,
          fallback_used, model_downgraded, model_downgrade_reason, error_code, error_message,
          wait_reason, commit_point_at, target_profile, target_alias, images_json, image_error
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, 0, ?, NULL, 0, 0, NULL, NULL, NULL, ?, NULL, ?, ?, ?, ?)
        """,
        [
          .text(jobID),
          .double(now),
          .double(now),
          .text(JobState.queued.rawValue),
          .text(canonicalRequest),
          Self.sqlText(initialConversation),
          Self.sqlText(effectiveParent),
          Self.sqlText(normalizedDedup),
          Self.sqlText(requestedModel),
          Self.sqlText(initialWaitReason),
          Self.sqlText(normalizedProfile),
          Self.sqlText(normalizedAlias),
          Self.sqlText(encodedImages),
          Self.sqlText(normalizedImageError),
        ]
      )
      guard let createdRow = try queryLocked("SELECT * FROM jobs WHERE id = ? LIMIT 1", [.text(jobID)]).first else {
        throw DotProblem("db_insert_failed", message: "Failed to read newly enqueued job \(jobID)")
      }
      return (try parseJob(createdRow), false)
    }

    if !result.deduplicated {
      DotQueueNotify.postQueueChanged()
    }
    return result
  }

  // MARK: - Atomic State Transitions

  public func claimNextQueued(now: Double = Date().timeIntervalSince1970) throws -> JobRecord? {
    let claimed: JobRecord? = try withImmediateTransaction {
      guard
        let candidate = try queryLocked(
          "SELECT id FROM jobs WHERE state = 'queued' ORDER BY created ASC, rowid ASC LIMIT 1"
        ).first,
        let id = candidate["id"] as? String
      else {
        return nil
      }
      try execLocked(
        "UPDATE jobs SET state = 'starting', wait_reason = NULL, changed = ? WHERE id = ? AND state = 'queued'",
        [.double(now), .text(id)]
      )
      guard sqlite3_changes(db) == 1 else { return nil }
      return try fetchJobLocked(id: id)
    }
    if claimed != nil {
      DotQueueNotify.postQueueChanged()
    }
    return claimed
  }

  public func claimQueued(id: String, now: Double = Date().timeIntervalSince1970) throws -> JobRecord? {
    let claimed: JobRecord? = try withImmediateTransaction {
      try execLocked(
        "UPDATE jobs SET state = 'starting', wait_reason = NULL, changed = ? WHERE id = ? AND state = 'queued'",
        [.double(now), .text(id)]
      )
      guard sqlite3_changes(db) == 1 else { return nil }
      return try fetchJobLocked(id: id)
    }
    if claimed != nil {
      DotQueueNotify.postQueueChanged()
    }
    return claimed
  }

  @discardableResult
  public func markSendingCommitPoint(
    id: String,
    now: Double = Date().timeIntervalSince1970
  ) throws -> JobRecord {
    let updated: JobRecord = try withImmediateTransaction {
      let current = try requireJobLocked(id: id)
      try dotRequire(
        current.state == .starting || current.state == .queued,
        "invalid_state_transition",
        message: "Cannot enter sending commit point for job \(id) from state '\(current.state.rawValue)'."
      )
      try execLocked(
        """
        UPDATE jobs
        SET state = 'sending',
            commit_point_at = ?,
            wait_reason = NULL,
            changed = ?
        WHERE id = ? AND state IN ('queued', 'starting')
        """,
        [.double(now), .double(now), .text(id)]
      )
      try dotRequire(sqlite3_changes(db) == 1, "invalid_state_transition")
      return try requireJobLocked(id: id)
    }
    DotQueueNotify.postQueueChanged()
    return updated
  }

  @discardableResult
  public func markRunning(
    id: String,
    conversation: String? = nil,
    actualModel: String? = nil,
    fallbackUsed: Bool? = nil,
    now: Double = Date().timeIntervalSince1970
  ) throws -> JobRecord {
    let conv = Self.nonEmptyTrimmed(conversation)
    let model = Self.nonEmptyTrimmed(actualModel)
    let updated: JobRecord = try withImmediateTransaction {
      let current = try requireJobLocked(id: id)
      try dotRequire(
        current.state == .sending || current.state == .starting || current.state == .running,
        "invalid_state_transition",
        message: "Cannot mark job \(id) running from state '\(current.state.rawValue)'."
      )
      let effectiveFallback = fallbackUsed ?? current.fallbackUsed
      try execLocked(
        """
        UPDATE jobs
        SET state = 'running',
            conversation = COALESCE(?, conversation),
            actual_model = COALESCE(?, actual_model),
            fallback_used = ?,
            wait_reason = NULL,
            changed = ?
        WHERE id = ? AND state IN ('starting', 'sending', 'running')
        """,
        [
          Self.sqlText(conv),
          Self.sqlText(model),
          .bool(effectiveFallback),
          .double(now),
          .text(id),
        ]
      )
      try dotRequire(sqlite3_changes(db) == 1, "invalid_state_transition")
      return try requireJobLocked(id: id)
    }
    DotQueueNotify.postQueueChanged()
    return updated
  }

  @discardableResult
  public func updatePartialAnswer(
    id: String,
    partialAnswer: String?,
    actualModel: String? = nil,
    conversation: String? = nil,
    now: Double = Date().timeIntervalSince1970
  ) throws -> JobRecord {
    let partial = Self.nonEmptyText(partialAnswer)
    let model = Self.nonEmptyTrimmed(actualModel)
    let conv = Self.nonEmptyTrimmed(conversation)
    let updated: JobRecord = try withImmediateTransaction {
      let current = try requireJobLocked(id: id)
      try dotRequire(
        current.state == .running || current.state == .unconfirmed,
        "invalid_state_transition",
        message: "Cannot update partial answer for job \(id) in state '\(current.state.rawValue)'."
      )
      try execLocked(
        """
        UPDATE jobs
        SET partial_answer = COALESCE(?, partial_answer),
            incomplete = CASE WHEN COALESCE(?, partial_answer) IS NOT NULL THEN 1 ELSE incomplete END,
            actual_model = COALESCE(?, actual_model),
            conversation = COALESCE(?, conversation),
            changed = ?
        WHERE id = ? AND state IN ('running', 'unconfirmed')
        """,
        [
          Self.sqlText(partial),
          Self.sqlText(partial),
          Self.sqlText(model),
          Self.sqlText(conv),
          .double(now),
          .text(id),
        ]
      )
      return try requireJobLocked(id: id)
    }
    DotQueueNotify.postQueueChanged()
    return updated
  }

  @discardableResult
  public func markDone(
    id: String,
    answer: String,
    actualModel: String? = nil,
    fallbackUsed: Bool? = nil,
    modelDowngraded: Bool = false,
    downgradeReason: String? = nil,
    conversation: String? = nil,
    now: Double = Date().timeIntervalSince1970
  ) throws -> JobRecord {
    let model = Self.nonEmptyTrimmed(actualModel)
    let reason = Self.nonEmptyTrimmed(downgradeReason)
    let conv = Self.nonEmptyTrimmed(conversation)
    let errCode: String? = modelDowngraded ? "MODEL_DOWNGRADED" : nil
    let errMsg: String? = modelDowngraded ? (reason ?? "Actual model differed from requested model.") : nil

    let updated: JobRecord = try withImmediateTransaction {
      let current = try requireJobLocked(id: id)
      try dotRequire(
        current.state == .running || current.state == .sending || current.state == .starting
          || current.state == .unconfirmed,
        "invalid_state_transition",
        message: "Cannot mark job \(id) done from state '\(current.state.rawValue)'."
      )
      let effectiveFallback = fallbackUsed ?? current.fallbackUsed
      try execLocked(
        """
        UPDATE jobs
        SET state = 'done',
            answer = ?,
            partial_answer = NULL,
            incomplete = 0,
            actual_model = COALESCE(?, actual_model),
            fallback_used = ?,
            model_downgraded = ?,
            model_downgrade_reason = ?,
            conversation = COALESCE(?, conversation),
            error_code = ?,
            error_message = ?,
            wait_reason = NULL,
            changed = ?
        WHERE id = ? AND state IN ('starting', 'sending', 'running', 'unconfirmed')
        """,
        [
          .text(answer),
          Self.sqlText(model),
          .bool(effectiveFallback),
          .bool(modelDowngraded),
          Self.sqlText(reason),
          Self.sqlText(conv),
          Self.sqlText(errCode),
          Self.sqlText(errMsg),
          .double(now),
          .text(id),
        ]
      )
      try dotRequire(sqlite3_changes(db) == 1, "invalid_state_transition")
      return try requireJobLocked(id: id)
    }
    DotQueueNotify.postQueueChanged()
    return updated
  }

  @discardableResult
  public func markUnconfirmed(
    id: String,
    errorCode: String,
    errorMessage: String? = nil,
    partialAnswer: String? = nil,
    now: Double = Date().timeIntervalSince1970
  ) throws -> JobRecord {
    let partial = Self.nonEmptyText(partialAnswer)
    let msg = Self.nonEmptyTrimmed(errorMessage)
    let updated: JobRecord = try withImmediateTransaction {
      let current = try requireJobLocked(id: id)
      try dotRequire(
        current.state != .done && current.state != .canceled && current.state != .error,
        "invalid_state_transition",
        message: "Cannot mark terminal job \(id) ('\(current.state.rawValue)') as unconfirmed."
      )
      try execLocked(
        """
        UPDATE jobs
        SET state = 'unconfirmed',
            answer = NULL,
            partial_answer = COALESCE(?, partial_answer),
            incomplete = 1,
            error_code = ?,
            error_message = COALESCE(?, error_message),
            wait_reason = NULL,
            changed = ?
        WHERE id = ? AND state IN ('queued', 'starting', 'sending', 'running', 'unconfirmed')
        """,
        [
          Self.sqlText(partial),
          .text(errorCode),
          Self.sqlText(msg),
          .double(now),
          .text(id),
        ]
      )
      try dotRequire(sqlite3_changes(db) == 1, "invalid_state_transition")
      return try requireJobLocked(id: id)
    }
    DotQueueNotify.postQueueChanged()
    return updated
  }

  @discardableResult
  public func markError(
    id: String,
    errorCode: String,
    errorMessage: String? = nil,
    partialAnswer: String? = nil,
    now: Double = Date().timeIntervalSince1970
  ) throws -> JobRecord {
    let partial = Self.nonEmptyText(partialAnswer)
    let msg = Self.nonEmptyTrimmed(errorMessage)
    let updated: JobRecord = try withImmediateTransaction {
      let current = try requireJobLocked(id: id)
      try dotRequire(
        current.state.isActive,
        "invalid_state_transition",
        message: "Cannot mark job \(id) error from terminal state '\(current.state.rawValue)'."
      )
      try execLocked(
        """
        UPDATE jobs
        SET state = 'error',
            answer = NULL,
            partial_answer = COALESCE(?, partial_answer),
            incomplete = CASE WHEN COALESCE(?, partial_answer) IS NOT NULL THEN 1 ELSE incomplete END,
            error_code = ?,
            error_message = ?,
            wait_reason = NULL,
            changed = ?
        WHERE id = ? AND state IN ('queued', 'starting', 'sending', 'running')
        """,
        [
          Self.sqlText(partial),
          Self.sqlText(partial),
          .text(errorCode),
          Self.sqlText(msg),
          .double(now),
          .text(id),
        ]
      )
      try dotRequire(sqlite3_changes(db) == 1, "invalid_state_transition")
      return try requireJobLocked(id: id)
    }
    DotQueueNotify.postQueueChanged()
    return updated
  }

  @discardableResult
  public func markCanceled(
    id: String,
    partialAnswer: String? = nil,
    errorCode: String? = nil,
    errorMessage: String? = nil,
    now: Double = Date().timeIntervalSince1970
  ) throws -> JobRecord {
    let partial = Self.nonEmptyText(partialAnswer)
    let code = Self.nonEmptyTrimmed(errorCode)
    let msg = Self.nonEmptyTrimmed(errorMessage)
    let updated: JobRecord = try withImmediateTransaction {
      let current = try requireJobLocked(id: id)
      try dotRequire(
        current.state != .done,
        "invalid_state_transition",
        message: "Cannot cancel job \(id) because it is already done."
      )
      try execLocked(
        """
        UPDATE jobs
        SET state = 'canceled',
            answer = NULL,
            partial_answer = COALESCE(?, partial_answer),
            incomplete = CASE WHEN COALESCE(?, partial_answer) IS NOT NULL THEN 1 ELSE 0 END,
            error_code = COALESCE(?, error_code),
            error_message = COALESCE(?, error_message),
            wait_reason = NULL,
            changed = ?
        WHERE id = ? AND state != 'done'
        """,
        [
          Self.sqlText(partial),
          Self.sqlText(partial),
          Self.sqlText(code),
          Self.sqlText(msg),
          .double(now),
          .text(id),
        ]
      )
      try dotRequire(sqlite3_changes(db) == 1, "invalid_state_transition")
      return try requireJobLocked(id: id)
    }
    DotQueueNotify.postQueueChanged()
    return updated
  }

  /// Updates persisted generated-image metadata (`images_json` / `image_error`) for a job.
  @discardableResult
  public func updateGeneratedImages(
    jobId: String,
    images: [DotGeneratedImage]?,
    imageError: String?,
    now: Double = Date().timeIntervalSince1970
  ) throws -> JobRecord {
    let encodedImages = try Self.encodeImagesJSON(images)
    let normalizedError = Self.nonEmptyTrimmed(imageError)
    let nextImages: [DotGeneratedImage]? = (images?.isEmpty == true) ? nil : images
    let (updated, changed): (JobRecord, Bool) = try withImmediateTransaction {
      let current = try requireJobLocked(id: jobId)
      guard current.generatedImages != nextImages || current.imageError != normalizedError else {
        return (current, false)
      }
      try execLocked(
        """
        UPDATE jobs
        SET images_json = ?,
            image_error = ?,
            changed = ?
        WHERE id = ?
        """,
        [Self.sqlText(encodedImages), Self.sqlText(normalizedError), .double(now), .text(jobId)]
      )
      return (try requireJobLocked(id: jobId), true)
    }
    if changed {
      DotQueueNotify.postQueueChanged()
    }
    return updated
  }

  /// Stamps the actual target account provenance (`target_profile` / `target_alias`) onto a job.
  /// Passing `nil` (or empty/whitespace) preserves any previously recorded non-nil value.
  @discardableResult
  public func updateTargetIdentity(
    jobId: String,
    profile: String?,
    alias: String?,
    now: Double = Date().timeIntervalSince1970
  ) throws -> JobRecord {
    let normProfile = Self.nonEmptyTrimmed(profile)
    let normAlias = Self.nonEmptyTrimmed(alias)
    let (updated, changed): (JobRecord, Bool) = try withImmediateTransaction {
      let current = try requireJobLocked(id: jobId)
      let nextProfile = normProfile ?? current.targetProfile
      let nextAlias = normAlias ?? current.targetAlias
      guard nextProfile != current.targetProfile || nextAlias != current.targetAlias else {
        return (current, false)
      }
      try execLocked(
        """
        UPDATE jobs
        SET target_profile = COALESCE(?, target_profile),
            target_alias = COALESCE(?, target_alias),
            changed = ?
        WHERE id = ?
        """,
        [Self.sqlText(normProfile), Self.sqlText(normAlias), .double(now), .text(jobId)]
      )
      return (try requireJobLocked(id: jobId), true)
    }
    if changed {
      DotQueueNotify.postQueueChanged()
    }
    return updated
  }

  /// Requeues a pre-commit `starting` job back to `queued` with an optional wait reason.
  /// IRON RULE: Never requeues a job that has entered `sending`, `running`, `unconfirmed`, or recorded `commitPointAt`.
  @discardableResult
  public func requeue(
    id: String,
    waitReason: String? = nil,
    now: Double = Date().timeIntervalSince1970
  ) throws -> JobRecord {
    let reason = Self.nonEmptyTrimmed(waitReason)
    let updated: JobRecord = try withImmediateTransaction {
      let current = try requireJobLocked(id: id)
      try dotRequire(
        current.state == .starting && current.commitPointAt == nil,
        "cannot_requeue_after_commit_point",
        message: "Job \(id) cannot be requeued from state '\(current.state.rawValue)' (commit_point_at=\(current.commitPointAt != nil))."
      )
      try execLocked(
        """
        UPDATE jobs
        SET state = 'queued',
            wait_reason = ?,
            changed = ?
        WHERE id = ? AND state = 'starting' AND commit_point_at IS NULL
        """,
        [Self.sqlText(reason), .double(now), .text(id)]
      )
      try dotRequire(sqlite3_changes(db) == 1, "cannot_requeue_after_commit_point")
      return try requireJobLocked(id: id)
    }
    DotQueueNotify.postQueueChanged()
    return updated
  }

  // MARK: - Queries

  public func getJob(id: String) throws -> JobRecord? {
    try withLock {
      try fetchJobLocked(id: id)
    }
  }

  public func requireJob(id: String) throws -> JobRecord {
    try withLock {
      try requireJobLocked(id: id)
    }
  }

  public func findByDedup(_ dedup: String) throws -> JobRecord? {
    guard let key = Self.nonEmptyTrimmed(dedup) else { return nil }
    return try withLock {
      guard let row = try queryLocked("SELECT * FROM jobs WHERE dedup = ? LIMIT 1", [.text(key)]).first
      else {
        return nil
      }
      return try parseJob(row)
    }
  }

  public func listJobs(limit: Int = 50, state: JobState? = nil) throws -> [JobRecord] {
    let clamped = max(1, min(limit, 500))
    return try withLock {
      let rows: [[String: Any]]
      if let state {
        rows = try queryLocked(
          "SELECT * FROM jobs WHERE state = ? ORDER BY created DESC, rowid DESC LIMIT ?",
          [.text(state.rawValue), .int64(Int64(clamped))]
        )
      } else {
        rows = try queryLocked(
          "SELECT * FROM jobs ORDER BY created DESC, rowid DESC LIMIT ?",
          [.int64(Int64(clamped))]
        )
      }
      return try rows.map(parseJob)
    }
  }

  public func activeJobs() throws -> [JobRecord] {
    try withLock {
      let rows = try queryLocked(
        "SELECT * FROM jobs WHERE state IN ('queued','starting','sending','running') ORDER BY created ASC, rowid ASC"
      )
      return try rows.map(parseJob)
    }
  }

  public func queuedJobs() throws -> [JobRecord] {
    try withLock {
      let rows = try queryLocked(
        "SELECT * FROM jobs WHERE state = 'queued' ORDER BY created ASC, rowid ASC"
      )
      return try rows.map(parseJob)
    }
  }

  /// Returns jobs ordered chronologically by `created` for live AutoLoop cadence computation.
  /// When `sinceDays > 0`, includes jobs created or updated within the last `sinceDays` days.
  /// When `sinceDays <= 0`, returns all jobs in chronological order.
  public func cadenceJobs(
    sinceDays: Int = 30,
    now: Double = Date().timeIntervalSince1970
  ) throws -> [JobRecord] {
    try withLock {
      let rows: [[String: Any]]
      if sinceDays > 0 {
        let cutoff = now - Double(sinceDays) * 86400.0
        rows = try queryLocked(
          """
          SELECT * FROM jobs
          WHERE created >= ? OR changed >= ?
          ORDER BY created ASC, rowid ASC
          """,
          [.double(cutoff), .double(cutoff)]
        )
      } else {
        rows = try queryLocked(
          "SELECT * FROM jobs ORDER BY created ASC, rowid ASC"
        )
      }
      return try rows.map(parseJob)
    }
  }

  public func getJobs(ids: [String]) throws -> [JobRecord] {
    let clean = ids.compactMap(Self.nonEmptyTrimmed)
    guard !clean.isEmpty else { return [] }
    return try withLock {
      var byID: [String: JobRecord] = [:]
      let chunkSize = 200
      var offset = 0
      while offset < clean.count {
        let end = min(offset + chunkSize, clean.count)
        let slice = Array(clean[offset..<end])
        let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
        let rows = try queryLocked(
          "SELECT * FROM jobs WHERE id IN (\(placeholders))",
          slice.map(SQLValue.text)
        )
        for row in rows {
          let record = try parseJob(row)
          byID[record.id] = record
        }
        offset = end
      }
      return clean.compactMap { byID[$0] }
    }
  }

  // MARK: - Explicit History Cleanup

  /// Clears terminal history rows (`done`, `canceled`, `error`) and optionally `unconfirmed` rows.
  /// Always preserves active jobs (`queued`, `starting`, `sending`, `running`) and any parent jobs
  /// referenced by preserved rows.
  @discardableResult
  public func clearHistory(includeUnconfirmed: Bool = false) throws -> Int {
    let deleted: Int = try withImmediateTransaction {
      let protectedStates = includeUnconfirmed
        ? "('queued','starting','sending','running')"
        : "('queued','starting','sending','running','unconfirmed')"
      let targetStates = includeUnconfirmed
        ? "('done','canceled','error','unconfirmed')"
        : "('done','canceled','error')"

      let sql = """
        DELETE FROM jobs
        WHERE state IN \(targetStates)
          AND id NOT IN (
            SELECT parent FROM jobs
            WHERE parent IS NOT NULL AND state IN \(protectedStates)
          )
        """
      try execLocked(sql)
      return Int(sqlite3_changes(db))
    }
    if deleted > 0 {
      DotQueueNotify.postQueueChanged()
    }
    return deleted
  }

  // MARK: - Retention Pruning

  /// Prunes old `done`, `canceled`, and `error` jobs while ALWAYS protecting:
  /// - all active jobs (`queued`, `starting`, `sending`, `running`)
  /// - all `unconfirmed` jobs
  /// - any parent job referenced by an active or `unconfirmed` job
  @discardableResult
  public func prune(
    maxAgeDays: Int = 30,
    maxTerminalJobs: Int = 1000,
    now: Double = Date().timeIntervalSince1970
  ) throws -> QueuePruneReport {
    try dotRequire(maxAgeDays >= 0 && maxTerminalJobs >= 0, "invalid_retention_params")
    let cutoff: Double? = maxAgeDays > 0 ? (now - Double(maxAgeDays) * 86400.0) : nil
    let retentionEnabled = maxAgeDays > 0 || maxTerminalJobs > 0

    let (deletedCount, remainingJobs, remainingTerminal, mode): (Int, Int, Int, String) =
      try withImmediateTransaction {
        let mode =
          (try queryLocked("PRAGMA journal_mode;").first?["journal_mode"] as? String)?
          .lowercased() ?? "unknown"

        let terminalRows = try queryLocked(
          """
          SELECT id, COALESCE(changed, created, 0) AS ts
          FROM jobs
          WHERE state IN ('done', 'canceled', 'error')
          ORDER BY COALESCE(changed, created, 0) DESC, rowid DESC
          """
        )

        var toDelete: [String] = []
        if retentionEnabled {
          let protectedRows = try queryLocked(
            """
            SELECT DISTINCT parent AS id FROM jobs
            WHERE parent IS NOT NULL AND state IN ('queued','starting','sending','running','unconfirmed')
            """
          )
          let protectedIDs = Set(protectedRows.compactMap { $0["id"] as? String })

          var kept = 0
          for row in terminalRows {
            guard let id = row["id"] as? String else { continue }
            if protectedIDs.contains(id) { continue }
            let ts = Self.doubleValue(row["ts"])
            let expiredByAge = cutoff.map { ts < $0 } ?? false
            let exceededByCount = maxTerminalJobs > 0 && kept >= maxTerminalJobs
            if expiredByAge || exceededByCount {
              toDelete.append(id)
            } else {
              kept += 1
            }
          }
        }

        var deleted = 0
        if !toDelete.isEmpty {
          let chunkSize = 200
          var idx = 0
          while idx < toDelete.count {
            let end = min(idx + chunkSize, toDelete.count)
            let slice = Array(toDelete[idx..<end])
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            try execLocked(
              "DELETE FROM jobs WHERE id IN (\(placeholders)) AND state IN ('done','canceled','error')",
              slice.map(SQLValue.text)
            )
            deleted += Int(sqlite3_changes(db))
            idx = end
          }
        }

        let total = Self.intValue(try queryLocked("SELECT COUNT(*) AS c FROM jobs").first?["c"])
        let remTerm = Self.intValue(
          try queryLocked("SELECT COUNT(*) AS c FROM jobs WHERE state IN ('done','canceled','error')")
            .first?["c"]
        )
        return (deleted, total, remTerm, mode)
      }

    var checkpointed = false
    if mode == "wal" {
      checkpointed = withLock {
        (try? execLocked("PRAGMA wal_checkpoint(PASSIVE);")) != nil
      }
    }
    if deletedCount > 0 {
      DotQueueNotify.postQueueChanged()
    }
    return QueuePruneReport(
      deletedJobs: deletedCount,
      remainingJobs: remainingJobs,
      remainingTerminalJobs: remainingTerminal,
      journalMode: mode,
      walMode: mode == "wal",
      checkpointed: checkpointed
    )
  }

  // MARK: - Internal SQLite Helpers

  private func withLock<T>(_ body: () throws -> T) rethrows -> T {
    lock.lock()
    defer { lock.unlock() }
    return try body()
  }

  private func withImmediateTransaction<T>(_ body: () throws -> T) throws -> T {
    try withLock {
      try execLocked("BEGIN IMMEDIATE;")
      var committed = false
      defer {
        if !committed {
          _ = try? execLocked("ROLLBACK;")
        }
      }
      let result = try body()
      try execLocked("COMMIT;")
      committed = true
      return result
    }
  }

  private func fetchJobLocked(id: String) throws -> JobRecord? {
    guard let row = try queryLocked("SELECT * FROM jobs WHERE id = ? LIMIT 1", [.text(id)]).first
    else {
      return nil
    }
    return try parseJob(row)
  }

  private func requireJobLocked(id: String) throws -> JobRecord {
    guard let job = try fetchJobLocked(id: id) else {
      throw DotProblem("job_not_found", message: "Unknown job_id: \(id)")
    }
    return job
  }

  private func execLocked(_ sql: String, _ params: [SQLValue] = []) throws {
    _ = try queryLocked(sql, params)
  }

  private func queryLocked(_ sql: String, _ params: [SQLValue] = []) throws -> [[String: Any]] {
    guard let db else {
      throw DotProblem("db_closed", message: "QueueStore database handle is closed.")
    }
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
      let msg = String(cString: sqlite3_errmsg(db))
      throw DotProblem("db_prepare_failed", message: msg)
    }
    defer { sqlite3_finalize(stmt) }

    for (idx, value) in params.enumerated() {
      let i = Int32(idx + 1)
      let rc: Int32
      switch value {
      case .null:
        rc = sqlite3_bind_null(stmt, i)
      case .text(let s):
        rc = sqlite3_bind_text(stmt, i, s, -1, Self.transient)
      case .double(let d):
        rc = sqlite3_bind_double(stmt, i, d)
      case .int64(let n):
        rc = sqlite3_bind_int64(stmt, i, n)
      case .bool(let b):
        rc = sqlite3_bind_int64(stmt, i, b ? 1 : 0)
      }
      if rc != SQLITE_OK {
        let msg = String(cString: sqlite3_errmsg(db))
        throw DotProblem("db_bind_failed", message: msg)
      }
    }

    var rows: [[String: Any]] = []
    while true {
      let rc = sqlite3_step(stmt)
      if rc == SQLITE_ROW {
        var row: [String: Any] = [:]
        let count = sqlite3_column_count(stmt)
        for c in 0..<count {
          let name = String(cString: sqlite3_column_name(stmt, c))
          switch sqlite3_column_type(stmt, c) {
          case SQLITE_NULL:
            break
          case SQLITE_INTEGER:
            row[name] = Int64(sqlite3_column_int64(stmt, c))
          case SQLITE_FLOAT:
            row[name] = sqlite3_column_double(stmt, c)
          case SQLITE_TEXT:
            if let ptr = sqlite3_column_text(stmt, c) {
              row[name] = String(cString: ptr)
            }
          default:
            if let ptr = sqlite3_column_text(stmt, c) {
              row[name] = String(cString: ptr)
            }
          }
        }
        rows.append(row)
      } else if rc == SQLITE_DONE {
        return rows
      } else {
        let msg = String(cString: sqlite3_errmsg(db))
        throw DotProblem("db_step_failed", message: msg)
      }
    }
  }

  private func parseJob(_ row: [String: Any]) throws -> JobRecord {
    guard let id = row["id"] as? String, !id.isEmpty else {
      throw DotProblem("db_corrupt_row", message: "Job row missing id")
    }
    let stateRaw = (row["state"] as? String) ?? ""
    guard let state = JobState(rawValue: stateRaw) else {
      throw DotProblem("db_corrupt_row", message: "Unknown job state '\(stateRaw)' for job \(id)")
    }
    let requestJSON = (row["request_json"] as? String) ?? "{}"
    let request: JobRequest
    do {
      request = try JSONDecoder().decode(JobRequest.self, from: Data(requestJSON.utf8))
    } catch {
      throw DotProblem(
        "db_corrupt_request",
        message: "Failed to decode request_json for job \(id): \(error.localizedDescription)"
      )
    }

    let commitPoint: Double? = row["commit_point_at"] != nil ? Self.doubleValue(row["commit_point_at"]) : nil

    return JobRecord(
      id: id,
      created: Self.doubleValue(row["created"]),
      changed: Self.doubleValue(row["changed"]),
      state: state,
      request: request,
      conversation: row["conversation"] as? String,
      parent: row["parent"] as? String,
      dedup: row["dedup"] as? String,
      answer: row["answer"] as? String,
      partialAnswer: row["partial_answer"] as? String,
      incomplete: Self.intValue(row["incomplete"]) != 0,
      requestedModel: row["requested_model"] as? String,
      actualModel: row["actual_model"] as? String,
      fallbackUsed: Self.intValue(row["fallback_used"]) != 0,
      modelDowngraded: Self.intValue(row["model_downgraded"]) != 0,
      modelDowngradeReason: row["model_downgrade_reason"] as? String,
      errorCode: row["error_code"] as? String,
      errorMessage: row["error_message"] as? String,
      waitReason: row["wait_reason"] as? String,
      commitPointAt: commitPoint,
      targetProfile: Self.nonEmptyTrimmed(row["target_profile"] as? String),
      targetAlias: Self.nonEmptyTrimmed(row["target_alias"] as? String),
      generatedImages: Self.decodeImagesJSON(row["images_json"] as? String),
      imageError: Self.nonEmptyTrimmed(row["image_error"] as? String)
    )
  }

  private static func encodeImagesJSON(_ images: [DotGeneratedImage]?) throws -> String? {
    guard let images, !images.isEmpty else { return nil }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(images)
    return String(decoding: data, as: UTF8.self)
  }

  private static func decodeImagesJSON(_ raw: String?) -> [DotGeneratedImage]? {
    guard let text = nonEmptyTrimmed(raw),
      let decoded = try? JSONDecoder().decode([DotGeneratedImage].self, from: Data(text.utf8)),
      !decoded.isEmpty
    else {
      return nil
    }
    return decoded
  }

  private static func sqlText(_ value: String?) -> SQLValue {
    if let value { return .text(value) }
    return .null
  }

  private static func nonEmptyTrimmed(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
    else { return nil }
    return trimmed
  }

  private static func nonEmptyText(_ value: String?) -> String? {
    guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    return value
  }

  private static func intValue(_ raw: Any?) -> Int {
    if let n = raw as? Int64 { return Int(n) }
    if let n = raw as? Int { return n }
    if let d = raw as? Double { return Int(d) }
    if let s = raw as? String, let n = Int(s) { return n }
    return 0
  }

  private static func doubleValue(_ raw: Any?) -> Double {
    if let d = raw as? Double { return d }
    if let n = raw as? Int64 { return Double(n) }
    if let n = raw as? Int { return Double(n) }
    if let s = raw as? String, let d = Double(s) { return d }
    return 0
  }
}
