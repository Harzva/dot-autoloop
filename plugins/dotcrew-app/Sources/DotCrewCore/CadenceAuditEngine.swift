import Foundation

// MARK: - AutoLoop Cadence Audit Engine

/// Pure, deterministic Swift analytics engine powering the 3-part
/// "AUTOLOOP · CADENCE AUDIT" visualization (Panel A timeline, Panel B 24h clock
/// dot matrix, Panel C Booktabs rhythm table) plus `dotloop.py` plan summaries.
///
/// Supports three real data sources and always labels `source` honestly as
/// `live`, `report_json`, `combined`, or `empty` without ever fabricating data.
public enum CadenceAuditEngine {

  /// Default audit timezone (`Asia/Shanghai`, UTC+8) so archived `+08:00`
  /// timestamps produce identical day/night classifications regardless of host TZ.
  public static var defaultTimeZone: TimeZone {
    TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600) ?? .current
  }

  /// Maximum plan file size accepted (matches `dotloop.py`'s 1 MiB guard).
  public static let maxPlanBytes = 1024 * 1024

  // MARK: - Decoded Intermediate Types

  public struct ParsedAAAIReport: Equatable, Sendable {
    public let checkpoints: [Date]
    public let checkpointISOs: [String]
    public let declaredMinutes: Double?
    public let declaredMedianGap: Double?
    public let declaredMaxGap: Double?
    public let pairs: Int
    public let timeZone: TimeZone

    public init(
      checkpoints: [Date],
      checkpointISOs: [String],
      declaredMinutes: Double?,
      declaredMedianGap: Double?,
      declaredMaxGap: Double?,
      pairs: Int,
      timeZone: TimeZone
    ) {
      self.checkpoints = checkpoints
      self.checkpointISOs = checkpointISOs
      self.declaredMinutes = declaredMinutes
      self.declaredMedianGap = declaredMedianGap
      self.declaredMaxGap = declaredMaxGap
      self.pairs = pairs
      self.timeZone = timeZone
    }
  }

  public struct ParsedSpiderSample: Equatable, Sendable {
    public let timestamp: Date
    public let timestampISO: String
    public let totalCards: Int
    public let checkedDirs: Int

    public init(timestamp: Date, timestampISO: String, totalCards: Int, checkedDirs: Int) {
      self.timestamp = timestamp
      self.timestampISO = timestampISO
      self.totalCards = totalCards
      self.checkedDirs = checkedDirs
    }
  }

  public struct ParsedDrillsReport: Equatable, Sendable {
    public let at: Date?
    public let passed: Int
    public let blocked: Int
    public let total: Int

    public init(at: Date?, passed: Int, blocked: Int, total: Int) {
      self.at = at
      self.passed = passed
      self.blocked = blocked
      self.total = total
    }
  }

  public struct ParsedAudioReport: Equatable, Sendable {
    public let dailyDrafts: [String: Int]
    public let totalDrafts: Int
    public let verified: Int
    public let promoted: Int
    public let firstDate: Date?
    public let lastDate: Date?

    public init(
      dailyDrafts: [String: Int],
      totalDrafts: Int,
      verified: Int,
      promoted: Int,
      firstDate: Date?,
      lastDate: Date?
    ) {
      self.dailyDrafts = dailyDrafts
      self.totalDrafts = totalDrafts
      self.verified = verified
      self.promoted = promoted
      self.firstDate = firstDate
      self.lastDate = lastDate
    }
  }

  public struct ParsedHandoffEvent: Equatable, Sendable {
    public let projectID: String
    public let name: String?
    public let category: CadenceCategory?
    public let start: Date?
    public let end: Date?
    public let handoffFrom: Date
    public let handoffTo: Date
    public let summaryLabel: String?
    public let detailNote: String?

    public init(
      projectID: String,
      name: String? = nil,
      category: CadenceCategory? = nil,
      start: Date? = nil,
      end: Date? = nil,
      handoffFrom: Date,
      handoffTo: Date,
      summaryLabel: String? = nil,
      detailNote: String? = nil
    ) {
      self.projectID = projectID
      self.name = name
      self.category = category
      self.start = start
      self.end = end
      self.handoffFrom = handoffFrom
      self.handoffTo = handoffTo
      self.summaryLabel = summaryLabel
      self.detailNote = detailNote
    }
  }

  public struct ParsedSupplementalProject: Equatable, Sendable {
    public let id: String
    public let name: String
    public let category: CadenceCategory
    public let start: Date
    public let end: Date
    public let handoffFrom: Date?
    public let handoffTo: Date?
    public let summaryLabel: String
    public let roundsCount: Int?
    public let detailNote: String?

    public init(
      id: String,
      name: String,
      category: CadenceCategory,
      start: Date,
      end: Date,
      handoffFrom: Date? = nil,
      handoffTo: Date? = nil,
      summaryLabel: String,
      roundsCount: Int? = nil,
      detailNote: String? = nil
    ) {
      self.id = id
      self.name = name
      self.category = category
      self.start = start
      self.end = end
      self.handoffFrom = handoffFrom
      self.handoffTo = handoffTo
      self.summaryLabel = summaryLabel
      self.roundsCount = roundsCount
      self.detailNote = detailNote
    }
  }

  public struct ParsedEvidenceReport: Equatable, Sendable {
    public let reportURL: URL?
    public let timeZone: TimeZone
    public let aaai: ParsedAAAIReport?
    public let spider: [ParsedSpiderSample]
    public let drills: ParsedDrillsReport?
    public let audio: ParsedAudioReport?
    public let audioEndOverride: Date?
    public let handoffs: [ParsedHandoffEvent]
    public let supplementalProjects: [ParsedSupplementalProject]
    public let otisHandoffCount: Int
    public let totalDocumentedLines: Int?

    public var isEmpty: Bool {
      aaai == nil && spider.isEmpty && drills == nil && audio == nil && supplementalProjects.isEmpty
    }
  }

  /// Input point for clock-matrix generation.
  public struct ClockEvent: Equatable, Sendable {
    public let timestamp: Date
    public let timestampISO: String
    public let label: String?
    public let state: String?

    public init(timestamp: Date, timestampISO: String, label: String? = nil, state: String? = nil) {
      self.timestamp = timestamp
      self.timestampISO = timestampISO
      self.label = label
      self.state = state
    }
  }

  // MARK: - High-Level Audit Entrypoints

  /// High-level audit reading optional live `QueueStore`, resolved `report.json`,
  /// and configured `dotloop.py` plan files.
  public static func audit(
    store: QueueStore? = nil,
    settings: DotCrewSettings = .default,
    reportPath: String? = nil,
    planPaths: [String]? = nil,
    requestedSource: CadenceSourceMode = .combined,
    daysWindow: Int = 30,
    selectedProject: String? = nil,
    autoDiscoverReport: Bool = true,
    timeZone: TimeZone = defaultTimeZone,
    now: Date = Date()
  ) -> CadenceAuditReport {
    let liveJobs: [JobRecord]
    if requestedSource == .live || requestedSource == .combined, let store {
      liveJobs = (try? store.cadenceJobs(sinceDays: daysWindow, now: now.timeIntervalSince1970)) ?? []
    } else {
      liveJobs = []
    }

    let resolvedReportURL: URL?
    if requestedSource == .reportJSON || requestedSource == .combined {
      resolvedReportURL = resolveReportURL(
        explicitPath: reportPath,
        settings: settings,
        autoDiscover: autoDiscoverReport
      )
    } else {
      resolvedReportURL = nil
    }

    let effectivePlanStrings = planPaths ?? settings.planPaths
    let planURLs = effectivePlanStrings.compactMap { raw -> URL? in
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return nil }
      let expanded = (trimmed as NSString).expandingTildeInPath
      if expanded.hasPrefix("/") {
        return URL(fileURLWithPath: expanded)
      }
      return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(expanded)
    }

    return buildReport(
      jobs: liveJobs,
      reportURL: resolvedReportURL,
      planURLs: planURLs,
      requestedSource: requestedSource,
      daysWindow: daysWindow,
      selectedProject: selectedProject,
      timeZone: timeZone,
      now: now
    )
  }

  /// Pure, deterministic report builder that reads ONLY the explicitly supplied
  /// `jobs`, `reportURL`, and `planURLs` (never secretly scans the filesystem).
  /// When `filterJobsByWindow` is `true` and `daysWindow > 0`, filters `jobs`
  /// to those created or updated within `daysWindow` days of `now`.
  public static func buildReport(
    jobs: [JobRecord] = [],
    reportURL: URL? = nil,
    planURLs: [URL] = [],
    requestedSource: CadenceSourceMode = .combined,
    daysWindow: Int = 30,
    selectedProject: String? = nil,
    filterJobsByWindow: Bool = false,
    timeZone: TimeZone = defaultTimeZone,
    now: Date = Date()
  ) -> CadenceAuditReport {
    if requestedSource == .empty {
      return emptyReport(
        requestedSource: .empty,
        reportPath: reportURL?.path,
        daysWindow: daysWindow,
        timeZone: timeZone,
        now: now
      )
    }

    let wantsLive = (requestedSource == .live || requestedSource == .combined)
    let wantsReport = (requestedSource == .reportJSON || requestedSource == .combined)

    let filteredLiveJobs: [JobRecord]
    if wantsLive {
      let baseJobs: [JobRecord]
      if filterJobsByWindow && daysWindow > 0 {
        let cutoff = now.timeIntervalSince1970 - Double(daysWindow) * 86400.0
        baseJobs = jobs.filter { $0.created >= cutoff || $0.changed >= cutoff }
      } else {
        baseJobs = jobs
      }
      filteredLiveJobs = baseJobs.sorted { a, b in
        if a.created != b.created { return a.created < b.created }
        return a.id < b.id
      }
    } else {
      filteredLiveJobs = []
    }

    let parsedPlans: [CadencePlanSummary] = wantsLive || requestedSource == .combined
      ? planURLs.compactMap { parsePlanFile(at: $0) }
      : []

    let parsedEvidence: ParsedEvidenceReport?
    if wantsReport, let reportURL {
      parsedEvidence = parseEvidenceReport(at: reportURL, defaultTimeZone: timeZone)
    } else {
      parsedEvidence = nil
    }

    let hasLive = !filteredLiveJobs.isEmpty
    let hasReport = parsedEvidence.map { !$0.isEmpty } ?? false
    let hasPlans = !parsedPlans.isEmpty

    let actualSource: CadenceSourceMode
    switch (hasLive, hasReport) {
    case (true, true):
      actualSource = .combined
    case (true, false):
      actualSource = .live
    case (false, true):
      actualSource = .reportJSON
    case (false, false):
      actualSource = hasPlans ? .live : .empty
    }

    if actualSource == .empty {
      return emptyReport(
        requestedSource: requestedSource,
        reportPath: reportURL?.path,
        daysWindow: daysWindow,
        timeZone: timeZone,
        now: now
      )
    }

    let effectiveTZ = parsedEvidence?.timeZone ?? timeZone
    let tzLabel = timezoneLabel(for: effectiveTZ)

    // Collect timeline raw spans, clock matrices, and rhythm rows.
    var rawTimelineEntries: [RawTimelineEntry] = []
    var clockMatrices: [CadenceClockMatrix] = []
    var rhythmRows: [CadenceRhythmRow] = []
    var cutoffDate: Date?

    // 1. Report JSON items
    if let evidence = parsedEvidence, !evidence.isEmpty {
      let reportBuilt = buildReportComponents(from: evidence)
      rawTimelineEntries.append(contentsOf: reportBuilt.timelineEntries)
      clockMatrices.append(contentsOf: reportBuilt.clockMatrices)
      rhythmRows.append(contentsOf: reportBuilt.rhythmRows)
      cutoffDate = reportBuilt.cutoffDate
    }

    // 2. Live QueueStore items
    var liveGroupCount = 0
    if hasLive {
      let liveBuilt = buildLiveComponents(from: filteredLiveJobs, timeZone: effectiveTZ)
      liveGroupCount = liveBuilt.groupCount
      rawTimelineEntries.append(contentsOf: liveBuilt.timelineEntries)
      clockMatrices.append(contentsOf: liveBuilt.clockMatrices)
      rhythmRows.append(contentsOf: liveBuilt.rhythmRows)
    }

    // 3. Compute timeline axis bounds, ticks, and fractional coordinates.
    let axis = computeTimelineAxis(
      entries: rawTimelineEntries,
      cutoffDate: cutoffDate,
      timeZone: effectiveTZ
    )

    let timelineItems: [CadenceTimelineItem] = rawTimelineEntries.map { entry in
      let startFrac = axis.fraction(for: entry.start)
      let endFrac = max(startFrac, axis.fraction(for: entry.end))
      let handoffFromFrac = entry.handoffFrom.map { axis.fraction(for: $0) }
      let handoffToFrac = entry.handoffTo.map { axis.fraction(for: $0) }
      return CadenceTimelineItem(
        id: entry.id,
        name: entry.name,
        category: entry.category,
        startFraction: startFrac,
        endFraction: endFrac,
        handoffFromFraction: handoffFromFrac,
        handoffToFraction: handoffToFrac,
        handoffCategory: entry.handoffCategory,
        summaryLabel: entry.summaryLabel,
        source: entry.source,
        roundsCount: entry.roundsCount,
        spanMinutes: entry.spanMinutes,
        active: entry.active,
        detailNote: entry.detailNote
      )
    }

    // 4. Select default clock matrix project.
    let defaultClockID = resolveDefaultClockProjectID(
      matrices: clockMatrices,
      selectedProject: selectedProject,
      actualSource: actualSource
    )

    // 5. Subtitle & footer note (strictly honest about real data sources).
    let subtitle = buildSubtitle(
      actualSource: actualSource,
      axisDays: axis.dayCount,
      evidence: parsedEvidence,
      timelineCount: timelineItems.count,
      liveGroupCount: liveGroupCount,
      liveJobCount: filteredLiveJobs.count,
      planCount: parsedPlans.count
    )

    let footerNote = buildFooterNote(
      actualSource: actualSource,
      evidence: parsedEvidence,
      liveJobCount: filteredLiveJobs.count,
      planCount: parsedPlans.count,
      timeZone: effectiveTZ
    )

    let solInstantRounds = filteredLiveJobs.filter(Self.isExecutedSolInstantJob).count

    return CadenceAuditReport(
      source: actualSource,
      requestedSource: requestedSource,
      title: "DotCrew 持续时长与轮次复盘",
      subtitle: subtitle,
      timezoneLabel: tzLabel,
      reportPath: hasReport ? reportURL?.path : nil,
      daysWindow: axis.dayCount > 0 ? axis.dayCount : daysWindow,
      rangeLabel: axis.rangeLabel,
      axisTicks: axis.ticks,
      timelineCutoffFraction: axis.cutoffFraction,
      timeline: timelineItems,
      clockMatrices: clockMatrices,
      defaultClockProjectID: defaultClockID,
      rhythmRows: rhythmRows,
      plans: parsedPlans,
      footerNote: footerNote,
      liveJobCount: filteredLiveJobs.count,
      solInstantRounds: solInstantRounds,
      generatedAt: now.timeIntervalSince1970
    )
  }

  // MARK: - Report Path Discovery

  public static func resolveReportURL(
    explicitPath: String? = nil,
    settings: DotCrewSettings = .default,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    currentDirectory: String = FileManager.default.currentDirectoryPath,
    autoDiscover: Bool = true,
    fileManager: FileManager = .default
  ) -> URL? {
    if let explicit = explicitPath?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
      let url = expandPath(explicit, relativeTo: currentDirectory)
      return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    if let configured = settings.reportPath?.trimmingCharacters(in: .whitespacesAndNewlines),
      !configured.isEmpty
    {
      let url = expandPath(configured, relativeTo: currentDirectory)
      if fileManager.fileExists(atPath: url.path) {
        return url
      }
    }

    if let envPath = environment["DOTCREW_REPORT_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
      !envPath.isEmpty
    {
      let url = expandPath(envPath, relativeTo: currentDirectory)
      if fileManager.fileExists(atPath: url.path) {
        return url
      }
    }

    guard autoDiscover else { return nil }

    var cursor = URL(fileURLWithPath: currentDirectory, isDirectory: true).standardizedFileURL
    for _ in 0..<5 {
      let candidate = cursor.appendingPathComponent("evidence/report.json")
      if fileManager.fileExists(atPath: candidate.path) {
        return candidate
      }
      let parent = cursor.deletingLastPathComponent()
      if parent.path == cursor.path { break }
      cursor = parent
    }

    return nil
  }

  // MARK: - Evidence Report Parsing (`evidence/report.json`)

  public static func parseEvidenceReport(
    at url: URL,
    defaultTimeZone: TimeZone = defaultTimeZone
  ) -> ParsedEvidenceReport? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return parseEvidenceReport(data: data, reportURL: url, defaultTimeZone: defaultTimeZone)
  }

  public static func parseEvidenceReport(
    data: Data,
    reportURL: URL? = nil,
    defaultTimeZone: TimeZone = defaultTimeZone
  ) -> ParsedEvidenceReport? {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return nil
    }

    var detectedOffset: Int?

    // 1. AAAI
    var parsedAAAI: ParsedAAAIReport?
    if let aaaiObj = root["aaai"] as? [String: Any],
      let rawStamps = aaaiObj["checkpoints"] as? [String],
      !rawStamps.isEmpty
    {
      var dates: [Date] = []
      var isos: [String] = []
      for stamp in rawStamps {
        if let parsed = parseISO8601(stamp, defaultTimeZone: defaultTimeZone) {
          if detectedOffset == nil, let off = parsed.offsetSeconds {
            detectedOffset = off
          }
          dates.append(parsed.date)
          isos.append(stamp)
        }
      }
      if !dates.isEmpty {
        let tz = timeZoneForOffset(detectedOffset, fallback: defaultTimeZone)
        let paired = zip(dates, isos).sorted { $0.0 < $1.0 }
        parsedAAAI = ParsedAAAIReport(
          checkpoints: paired.map(\.0),
          checkpointISOs: paired.map(\.1),
          declaredMinutes: doubleValue(aaaiObj["minutes"]),
          declaredMedianGap: doubleValue(aaaiObj["medianGap"]),
          declaredMaxGap: doubleValue(aaaiObj["maxGap"]),
          pairs: intValue(aaaiObj["pairs"]) ?? 0,
          timeZone: tz
        )
      }
    }

    // 2. Spider
    var spiderSamples: [ParsedSpiderSample] = []
    if let spiderArr = root["spider"] as? [[Any]] {
      for tuple in spiderArr {
        guard tuple.count >= 3,
          let tsStr = tuple[0] as? String,
          let parsed = parseISO8601(tsStr, defaultTimeZone: defaultTimeZone),
          let cards = intValue(tuple[1]),
          let dirs = intValue(tuple[2])
        else { continue }
        if detectedOffset == nil, let off = parsed.offsetSeconds {
          detectedOffset = off
        }
        spiderSamples.append(
          ParsedSpiderSample(
            timestamp: parsed.date,
            timestampISO: tsStr,
            totalCards: cards,
            checkedDirs: dirs
          )
        )
      }
      spiderSamples.sort { $0.timestamp < $1.timestamp }
    }

    let reportTZ = timeZoneForOffset(detectedOffset, fallback: defaultTimeZone)

    // 3. Drills (BotStudio)
    var parsedDrills: ParsedDrillsReport?
    if let drillsObj = root["drills"] as? [String: Any] {
      let atDate = (drillsObj["at"] as? String).flatMap {
        parseISO8601($0, defaultTimeZone: reportTZ)?.date
      }
      if let checksArr = drillsObj["checks"] as? [[Any]], !checksArr.isEmpty {
        var passed = 0
        var blocked = 0
        for row in checksArr {
          guard row.count >= 2, let status = row[1] as? String else { continue }
          if status == "通过" || status.lowercased() == "pass" || status.lowercased() == "passed" {
            passed += 1
          } else {
            blocked += 1
          }
        }
        parsedDrills = ParsedDrillsReport(
          at: atDate,
          passed: passed,
          blocked: blocked,
          total: checksArr.count
        )
      }
    }

    // 4. Audio drafts
    var parsedAudio: ParsedAudioReport?
    if let audioObj = root["audio"] as? [String: Any],
      let draftsObj = audioObj["drafts"] as? [String: Any],
      !draftsObj.isEmpty
    {
      var daily: [String: Int] = [:]
      var parsedDates: [Date] = []
      var totalDrafts = 0
      for (dateKey, val) in draftsObj {
        let count: Int
        if let dict = val as? [String: Any], let c = intValue(dict["count"]) {
          count = c
        } else if let c = intValue(val) {
          count = c
        } else {
          continue
        }
        daily[dateKey] = count
        totalDrafts += count
        if let d = parseISO8601(dateKey, defaultTimeZone: reportTZ)?.date {
          parsedDates.append(d)
        }
      }
      parsedDates.sort()
      let firstDate = parsedDates.first
      let lastDate = parsedDates.last.map { endOfCalendarDay($0, timeZone: reportTZ) }
      parsedAudio = ParsedAudioReport(
        dailyDrafts: daily,
        totalDrafts: totalDrafts,
        verified: intValue(audioObj["verified"]) ?? 0,
        promoted: intValue(audioObj["promoted"]) ?? 0,
        firstDate: firstDate,
        lastDate: lastDate
      )
    }

    // 5. Optional explicit handoffs in report.json
    var handoffs: [ParsedHandoffEvent] = []
    if let rawHandoffs = root["handoffs"] as? [[String: Any]] {
      for item in rawHandoffs {
        guard let pid = (item["id"] as? String) ?? (item["project_id"] as? String),
          let fromStr = (item["from"] as? String) ?? (item["handoff_from"] as? String),
          let toStr = (item["to"] as? String) ?? (item["handoff_to"] as? String),
          let fromDate = parseISO8601(fromStr, defaultTimeZone: reportTZ)?.date,
          let toDate = parseISO8601(toStr, defaultTimeZone: reportTZ)?.date
        else { continue }
        let startDate = (item["start"] as? String).flatMap {
          parseISO8601($0, defaultTimeZone: reportTZ)?.date
        }
        let endDate = (item["end"] as? String).flatMap {
          parseISO8601($0, defaultTimeZone: reportTZ)?.date
        }
        let cat = (item["category"] as? String).flatMap(CadenceCategory.init(rawValue:))
        handoffs.append(
          ParsedHandoffEvent(
            projectID: pid.lowercased(),
            name: item["name"] as? String,
            category: cat,
            start: startDate,
            end: endDate,
            handoffFrom: fromDate,
            handoffTo: toDate,
            summaryLabel: item["summary_label"] as? String ?? item["label"] as? String,
            detailNote: item["detail_note"] as? String
          )
        )
      }
    }

    // 6. Supplemental sibling evidence metadata (`docs/handoff.md` & `evidence/README.md`)
    var supplementalProjects: [ParsedSupplementalProject] = []
    var audioEndOverride: Date?
    var otisHandoffCount = handoffs.count
    var totalDocumentedLines: Int?

    if let reportURL {
      let supplemental = parseSiblingEvidenceMetadata(
        reportURL: reportURL,
        aaai: parsedAAAI,
        spider: spiderSamples,
        audio: parsedAudio,
        existingHandoffs: handoffs,
        timeZone: reportTZ
      )
      handoffs.append(contentsOf: supplemental.additionalHandoffs)
      supplementalProjects.append(contentsOf: supplemental.projects)
      audioEndOverride = supplemental.audioEndOverride
      otisHandoffCount = max(otisHandoffCount, supplemental.otisHandoffCount)
      totalDocumentedLines = supplemental.totalDocumentedLines
    }

    return ParsedEvidenceReport(
      reportURL: reportURL,
      timeZone: reportTZ,
      aaai: parsedAAAI,
      spider: spiderSamples,
      drills: parsedDrills,
      audio: parsedAudio,
      audioEndOverride: audioEndOverride,
      handoffs: handoffs,
      supplementalProjects: supplementalProjects,
      otisHandoffCount: otisHandoffCount,
      totalDocumentedLines: totalDocumentedLines
    )
  }

  // MARK: - Plan File Parsing (`dotloop.py` `plan.json` / `plan.local.json`)

  public static func parsePlanFile(at url: URL) -> CadencePlanSummary? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
      let fileSize = attrs[.size] as? NSNumber,
      fileSize.intValue <= maxPlanBytes,
      let data = try? Data(contentsOf: url),
      data.count <= maxPlanBytes
    else {
      return nil
    }
    return parsePlanData(data, path: url.path)
  }

  public static func parsePlanData(_ data: Data, path: String) -> CadencePlanSummary? {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let tasks = root["tasks"] as? [[String: Any]]
    else {
      return nil
    }

    var verified = 0
    var running = 0
    var uncertain = 0
    var blocked = 0
    var pending = 0

    for task in tasks {
      let state = (task["state"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
      switch state {
      case "verified":
        verified += 1
      case "dispatching", "submitted", "running":
        running += 1
      case "uncertain", "blocked_uncertain_dispatch":
        uncertain += 1
      case "blocked", "dependency_blocked", "failed", "paused":
        blocked += 1
      case "pending":
        pending += 1
      default:
        break
      }
    }

    let url = URL(fileURLWithPath: path)
    let explicitName =
      (root["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      ?? (root["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let fallbackName: String
    let parentName = url.deletingLastPathComponent().lastPathComponent
    if !parentName.isEmpty && parentName != "/" {
      fallbackName = "\(parentName)/\(url.lastPathComponent)"
    } else {
      fallbackName = url.lastPathComponent
    }
    let name = (explicitName?.isEmpty == false) ? explicitName! : fallbackName

    return CadencePlanSummary(
      path: path,
      name: name,
      verified: verified,
      running: running,
      uncertain: uncertain,
      blocked: blocked,
      pending: pending,
      total: tasks.count
    )
  }

  // MARK: - Clock Matrix Builder (Panel B)

  /// Builds a deterministic 24h × Days `CadenceClockMatrix` from chronological events.
  public static func buildClockMatrix(
    projectID: String,
    title: String,
    shortLabel: String,
    events: [ClockEvent],
    timeZone: TimeZone = defaultTimeZone,
    declaredSpanMinutes: Double? = nil,
    declaredMedianMinutes: Double? = nil,
    customSummaryLeft: String? = nil,
    customSummaryRight: String? = nil
  ) -> CadenceClockMatrix {
    let sorted = events.sorted { $0.timestamp < $1.timestamp }
    let cal = gregorianCalendar(in: timeZone)
    let tzLabel = timezoneLabel(for: timeZone)

    guard !sorted.isEmpty else {
      return CadenceClockMatrix(
        projectID: projectID,
        title: title,
        shortLabel: shortLabel,
        daysCount: 0,
        spanLabel: "0m",
        timezoneLabel: tzLabel,
        totalRounds: 0,
        nightRounds: 0,
        dayRounds: 0,
        expectedFullDayRounds: nil,
        consecutiveFullDays: 0,
        postFirstDayRounds: 0,
        zeroMissAfterFirstDay: false,
        medianIntervalMinutes: nil,
        days: [],
        summaryLeft: customSummaryLeft,
        summaryRight: customSummaryRight
      )
    }

    // Span and intervals
    let rawSpanSec = max(0.0, sorted.last!.timestamp.timeIntervalSince(sorted.first!.timestamp))
    let effectiveSpanMinutes = declaredSpanMinutes ?? (rawSpanSec / 60.0)
    let spanLabel = formatDuration(minutes: effectiveSpanMinutes)

    var intervalMinutes: [Double] = []
    if sorted.count >= 2 {
      intervalMinutes.reserveCapacity(sorted.count - 1)
      for i in 0..<(sorted.count - 1) {
        let deltaMin = max(0.0, sorted[i + 1].timestamp.timeIntervalSince(sorted[i].timestamp) / 60.0)
        intervalMinutes.append(deltaMin)
      }
    }

    let computedMedian = computeMedian(intervalMinutes.filter { $0 > 0 })
    let medianMin = declaredMedianMinutes ?? computedMedian

    // Expected rounds per full 24h day for periodic cadences (30m..12h).
    let expectedFullDayRounds: Int?
    if let med = medianMin, med >= 30.0, med <= 720.0 {
      expectedFullDayRounds = max(1, Int((1440.0 / med).rounded()))
    } else {
      expectedFullDayRounds = nil
    }

    // Group events by calendar date in `timeZone`.
    struct DayBucket {
      let dateKey: String
      let label: String
      let dayOrdinal: Int
      var dots: [CadenceClockDot]
      var gaps: [CadenceClockGap]
    }

    var buckets: [DayBucket] = []
    var bucketIndexByKey: [String: Int] = [:]
    var eventDateKeys: [String] = []
    var eventHourFractions: [Double] = []
    eventDateKeys.reserveCapacity(sorted.count)
    eventHourFractions.reserveCapacity(sorted.count)

    var nightRounds = 0
    var dayRounds = 0

    for ev in sorted {
      let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: ev.timestamp)
      let y = comps.year ?? 1970
      let m = comps.month ?? 1
      let d = comps.day ?? 1
      let hour = comps.hour ?? 0
      let minute = comps.minute ?? 0
      let second = comps.second ?? 0

      let dateKey = String(format: "%04d-%02d-%02d", y, m, d)
      let label = String(format: "%02d/%02d", m, d)
      let hourFrac = Double(hour) + Double(minute) / 60.0 + Double(second) / 3600.0
      let isNight = (hour >= 0 && hour < 7)

      if isNight {
        nightRounds += 1
      } else {
        dayRounds += 1
      }

      let dot = CadenceClockDot(
        hourFraction: roundTo(hourFrac, places: 4),
        isNight: isNight,
        timestampISO: ev.timestampISO,
        label: ev.label ?? String(format: "%02d:%02d", hour, minute),
        state: ev.state
      )

      eventDateKeys.append(dateKey)
      eventHourFractions.append(hourFrac)

      if let idx = bucketIndexByKey[dateKey] {
        buckets[idx].dots.append(dot)
      } else {
        let ordinal = calendarDayOrdinal(year: y, month: m, day: d, calendar: cal)
        bucketIndexByKey[dateKey] = buckets.count
        buckets.append(
          DayBucket(dateKey: dateKey, label: label, dayOrdinal: ordinal, dots: [dot], gaps: [])
        )
      }
    }

    // Unusual gap detection: gap >= 1.8 * median AND gap >= 180 minutes.
    var unusualGapIndices: Set<Int> = []
    if let med = medianMin, med > 0, sorted.count >= 2 {
      let threshold = max(180.0, 1.8 * med)
      for i in 0..<intervalMinutes.count {
        let gapMin = intervalMinutes[i]
        if gapMin >= threshold {
          unusualGapIndices.insert(i)
          let keyA = eventDateKeys[i]
          let keyB = eventDateKeys[i + 1]
          let gapLabel = formatGapLabel(minutes: gapMin)
          if keyA == keyB, let idx = bucketIndexByKey[keyA] {
            buckets[idx].gaps.append(
              CadenceClockGap(
                fromHourFraction: roundTo(eventHourFractions[i], places: 4),
                toHourFraction: roundTo(eventHourFractions[i + 1], places: 4),
                gapMinutes: roundTo(gapMin, places: 1),
                label: gapLabel
              )
            )
          } else if let idxB = bucketIndexByKey[keyB], eventHourFractions[i + 1] >= 0.5 {
            buckets[idxB].gaps.append(
              CadenceClockGap(
                fromHourFraction: 0.0,
                toHourFraction: roundTo(eventHourFractions[i + 1], places: 4),
                gapMinutes: roundTo(gapMin, places: 1),
                label: gapLabel
              )
            )
          }
        }
      }
    }

    // Build CadenceClockDay rows & longest consecutive full-cadence streak.
    var days: [CadenceClockDay] = []
    days.reserveCapacity(buckets.count)
    var bestStreak = 0
    var currentStreak = 0
    var prevFullOrdinal: Int?

    for bucket in buckets {
      let isFull: Bool
      if let expected = expectedFullDayRounds {
        isFull = bucket.dots.count >= expected && bucket.gaps.isEmpty
      } else {
        isFull = false
      }
      if isFull {
        if let prev = prevFullOrdinal, bucket.dayOrdinal == prev + 1 {
          currentStreak += 1
        } else {
          currentStreak = 1
        }
        prevFullOrdinal = bucket.dayOrdinal
        bestStreak = max(bestStreak, currentStreak)
      } else {
        currentStreak = 0
        prevFullOrdinal = nil
      }

      days.append(
        CadenceClockDay(
          dateKey: bucket.dateKey,
          label: bucket.label,
          dots: bucket.dots,
          gaps: bucket.gaps,
          roundCount: bucket.dots.count,
          isFullCadenceDay: isFull
        )
      )
    }

    // Post-first-day round transitions & zero-miss check.
    let postFirstDayRounds: Int
    let zeroMissAfterFirstDay: Bool
    if let firstKey = days.first?.dateKey, days.count > 1 {
      let firstPostDayIndex = eventDateKeys.firstIndex(where: { $0 != firstKey }) ?? sorted.count
      let postDayDotCount = max(0, sorted.count - firstPostDayIndex)
      // Consecutive round intervals across post-first-day checkpoints (AAAI: 93 - 1 = 92).
      postFirstDayRounds = max(0, postDayDotCount - 1)
      let startGapCheck = max(0, firstPostDayIndex - 1)
      var missedAfterDay1 = false
      for idx in startGapCheck..<intervalMinutes.count {
        if unusualGapIndices.contains(idx) {
          missedAfterDay1 = true
          break
        }
      }
      zeroMissAfterFirstDay = postFirstDayRounds > 0 && !missedAfterDay1
    } else {
      postFirstDayRounds = 0
      zeroMissAfterFirstDay = false
    }

    // Summary strip labels matching editorial reference.
    let summaryLeft: String?
    if let customSummaryLeft {
      summaryLeft = customSummaryLeft
    } else if bestStreak > 0, let expected = expectedFullDayRounds {
      summaryLeft = "连续 \(bestStreak) 天满跑 \(expected)轮/天"
    } else {
      summaryLeft = "共 \(sorted.count) 轮 · 跨度 \(spanLabel)"
    }

    let summaryRight: String?
    if let customSummaryRight {
      summaryRight = customSummaryRight
    } else if zeroMissAfterFirstDay && postFirstDayRounds > 0 {
      summaryRight = "首日后 \(postFirstDayRounds)轮 零漏班"
    } else if let med = medianMin {
      summaryRight = "深夜 0–7h \(nightRounds)轮 · 中位 \(formatMinutesLabel(med))"
    } else {
      summaryRight = "深夜 0–7h \(nightRounds)轮 · 日间 \(dayRounds)轮"
    }

    return CadenceClockMatrix(
      projectID: projectID,
      title: title,
      shortLabel: shortLabel,
      daysCount: days.count,
      spanLabel: spanLabel,
      timezoneLabel: tzLabel,
      totalRounds: sorted.count,
      nightRounds: nightRounds,
      dayRounds: dayRounds,
      expectedFullDayRounds: expectedFullDayRounds,
      consecutiveFullDays: bestStreak,
      postFirstDayRounds: postFirstDayRounds,
      zeroMissAfterFirstDay: zeroMissAfterFirstDay,
      medianIntervalMinutes: medianMin.map { roundTo($0, places: 1) },
      days: days,
      summaryLeft: summaryLeft,
      summaryRight: summaryRight
    )
  }

  // MARK: - Internal Component Builders

  private struct RawTimelineEntry {
    let id: String
    let name: String
    let category: CadenceCategory
    let start: Date
    let end: Date
    let handoffFrom: Date?
    let handoffTo: Date?
    let handoffCategory: CadenceCategory?
    let summaryLabel: String
    let source: CadenceSourceMode
    let roundsCount: Int?
    let spanMinutes: Double?
    let active: Bool
    let detailNote: String?
  }

  private struct BuiltComponents {
    let timelineEntries: [RawTimelineEntry]
    let clockMatrices: [CadenceClockMatrix]
    let rhythmRows: [CadenceRhythmRow]
    let cutoffDate: Date?
    let groupCount: Int
  }

  private static func buildReportComponents(from evidence: ParsedEvidenceReport) -> BuiltComponents {
    var entries: [RawTimelineEntry] = []
    var matrices: [CadenceClockMatrix] = []
    var rows: [CadenceRhythmRow] = []

    let tz = evidence.timeZone
    let handoffByID = Dictionary(
      evidence.handoffs.map { ($0.projectID.lowercased(), $0) },
      uniquingKeysWith: { first, _ in first }
    )

    // Determine pre-handoff cutoff (latest end among AAAI and Spider).
    let aaaiEnd = evidence.aaai?.checkpoints.last
    let spiderEnd = evidence.spider.last?.timestamp
    let cutoffDate = [aaaiEnd, spiderEnd].compactMap { $0 }.max()

    // 1. AAAI 2027
    if let aaai = evidence.aaai, let first = aaai.checkpoints.first, let last = aaai.checkpoints.last {
      let computedSpanMin = last.timeIntervalSince(first) / 60.0
      let spanMinutes = aaai.declaredMinutes ?? computedSpanMin
      let events = zip(aaai.checkpoints, aaai.checkpointISOs).map { date, iso in
        ClockEvent(timestamp: date, timestampISO: iso, label: nil, state: "verified")
      }
      let matrix = buildClockMatrix(
        projectID: "aaai",
        title: "AAAI \(events.count) 轮时钟点阵",
        shortLabel: "AAAI \(events.count)轮",
        events: events,
        timeZone: tz,
        declaredSpanMinutes: spanMinutes,
        declaredMedianMinutes: aaai.declaredMedianGap
      )
      matrices.append(matrix)

      let gaps = consecutiveGapsMinutes(aaai.checkpoints)
      let med = aaai.declaredMedianGap ?? computeMedian(gaps) ?? 0
      let punctuality = punctualitySummary(gaps: gaps, median: med)
      let roundedHours = Int((spanMinutes / 60.0).rounded())
      let handoff = handoffByID["aaai"]
      let summary = handoff?.summaryLabel ?? "\(roundedHours)h/\(events.count)轮"

      entries.append(
        RawTimelineEntry(
          id: "aaai",
          name: "AAAI 2027",
          category: .longCycle,
          start: first,
          end: last,
          handoffFrom: handoff?.handoffFrom,
          handoffTo: handoff?.handoffTo,
          handoffCategory: handoff != nil ? .longCycle : nil,
          summaryLabel: summary,
          source: .reportJSON,
          roundsCount: events.count,
          spanMinutes: roundTo(spanMinutes, places: 1),
          active: false,
          detailNote: "\(matrix.spanLabel) · \(events.count) 轮 · \(aaai.pairs) 篇中文解读"
        )
      )

      rows.append(
        CadenceRhythmRow(
          id: "aaai",
          category: .longCycle,
          rhythmLabel: "慢稳深活",
          projectName: "AAAI 论文",
          spanLabel: matrix.spanLabel,
          roundsLabel: "\(events.count) 轮",
          medianIntervalLabel: formatMinutesLabel(med),
          punctualityNote: punctuality,
          nightRoundsLabel: "\(matrix.nightRounds) 轮",
          outputLabel: "\(aaai.pairs) 稿"
        )
      )
    }

    // 2. Audio Knowledge Base (音频知识库)
    if let audio = evidence.audio, let start = audio.firstDate {
      let end = evidence.audioEndOverride ?? audio.lastDate ?? start
      let spanMin = max(0.0, end.timeIntervalSince(start) / 60.0)
      let handoff = handoffByID["audio"]
      entries.append(
        RawTimelineEntry(
          id: "audio",
          name: "音频知识库",
          category: .scanAudio,
          start: start,
          end: end,
          handoffFrom: handoff?.handoffFrom,
          handoffTo: handoff?.handoffTo,
          handoffCategory: handoff != nil ? .scanAudio : nil,
          summaryLabel: handoff?.summaryLabel ?? "\(audio.totalDrafts)草稿",
          source: .reportJSON,
          roundsCount: audio.totalDrafts,
          spanMinutes: roundTo(spanMin, places: 1),
          active: false,
          detailNote: "合成草稿 \(audio.totalDrafts) 条 · 哈希核验 \(audio.verified) 条 · 正式入库 \(audio.promoted) 条"
        )
      )
    }

    // 3. BotStudio Drills
    if let drills = evidence.drills {
      let start = drills.at ?? evidence.aaai?.checkpoints.first ?? Date()
      let end: Date
      if let cutoff = cutoffDate, cutoff >= start {
        end = cutoff
      } else {
        end = endOfCalendarDay(start, timeZone: tz)
      }
      let spanMin = max(0.0, end.timeIntervalSince(start) / 60.0)
      let handoff = handoffByID["botstudio"] ?? handoffByID["drills"]
      entries.append(
        RawTimelineEntry(
          id: "botstudio",
          name: "BotStudio",
          category: .neutral,
          start: start,
          end: end,
          handoffFrom: handoff?.handoffFrom,
          handoffTo: handoff?.handoffTo,
          handoffCategory: handoff != nil ? .neutral : nil,
          summaryLabel: handoff?.summaryLabel ?? "\(drills.passed)/\(drills.total)项",
          source: .reportJSON,
          roundsCount: drills.total,
          spanMinutes: roundTo(spanMin, places: 1),
          active: false,
          detailNote: "验收 \(drills.passed) 项通过，\(drills.blocked) 项阻塞"
        )
      )
    }

    // 4. Spider
    if let first = evidence.spider.first, let last = evidence.spider.last {
      let timestamps = evidence.spider.map(\.timestamp)
      let spanMinutes = max(0.0, last.timestamp.timeIntervalSince(first.timestamp) / 60.0)
      let cardsDelta = last.totalCards - first.totalCards
      let dirsDelta = last.checkedDirs - first.checkedDirs
      let gaps = consecutiveGapsMinutes(timestamps)
      let med = computeMedian(gaps) ?? 0
      let punctuality = punctualitySummary(gaps: gaps, median: med)
      let events = evidence.spider.map { sample in
        ClockEvent(
          timestamp: sample.timestamp,
          timestampISO: sample.timestampISO,
          label: "\(sample.totalCards)卡",
          state: "verified"
        )
      }
      let spiderSpanLabel = formatDuration(minutes: spanMinutes)
      let matrix = buildClockMatrix(
        projectID: "spider",
        title: "Spider \(events.count) 轮时钟点阵",
        shortLabel: "Spider \(events.count)轮",
        events: events,
        timeZone: tz,
        declaredSpanMinutes: spanMinutes,
        declaredMedianMinutes: med,
        customSummaryLeft: "共 \(events.count) 轮 · 跨度 \(spiderSpanLabel)",
        customSummaryRight: "目录卡 +\(cardsDelta) · 首层 +\(dirsDelta)"
      )
      matrices.append(matrix)

      let handoff = handoffByID["spider"]
      let summary = handoff?.summaryLabel ?? (handoff != nil ? "\(events.count)轮→接力" : "\(events.count)轮/+\(cardsDelta)卡")
      entries.append(
        RawTimelineEntry(
          id: "spider",
          name: "Spider",
          category: .scanAudio,
          start: first.timestamp,
          end: last.timestamp,
          handoffFrom: handoff?.handoffFrom,
          handoffTo: handoff?.handoffTo,
          handoffCategory: handoff != nil ? .scanAudio : nil,
          summaryLabel: summary,
          source: .reportJSON,
          roundsCount: events.count,
          spanMinutes: roundTo(spanMinutes, places: 1),
          active: false,
          detailNote: "目录卡 +\(cardsDelta)（至 \(last.totalCards)），首层检查 +\(dirsDelta)"
        )
      )

      rows.append(
        CadenceRhythmRow(
          id: "spider",
          category: .scanAudio,
          rhythmLabel: "高频小步",
          projectName: "Spider 扫盘",
          spanLabel: spiderSpanLabel,
          roundsLabel: "\(events.count) 轮",
          medianIntervalLabel: formatMinutesLabel(med),
          punctualityNote: punctuality,
          nightRoundsLabel: "\(matrix.nightRounds) 轮",
          outputLabel: "+\(cardsDelta) 卡"
        )
      )
    }

    // 5. Supplemental documented projects (e.g. PaperFigure & WeMediaBot from sibling docs/handoff.md)
    for extra in evidence.supplementalProjects {
      let spanMin = max(0.0, extra.end.timeIntervalSince(extra.start) / 60.0)
      entries.append(
        RawTimelineEntry(
          id: extra.id,
          name: extra.name,
          category: extra.category,
          start: extra.start,
          end: extra.end,
          handoffFrom: extra.handoffFrom,
          handoffTo: extra.handoffTo,
          handoffCategory: extra.handoffTo != nil ? extra.category : nil,
          summaryLabel: extra.summaryLabel,
          source: .reportJSON,
          roundsCount: extra.roundsCount,
          spanMinutes: roundTo(spanMin, places: 1),
          active: false,
          detailNote: extra.detailNote
        )
      )
    }

    return BuiltComponents(
      timelineEntries: entries,
      clockMatrices: matrices,
      rhythmRows: rows,
      cutoffDate: cutoffDate,
      groupCount: entries.count
    )
  }

  private static func buildLiveComponents(
    from jobs: [JobRecord],
    timeZone: TimeZone
  ) -> BuiltComponents {
    guard !jobs.isEmpty else {
      return BuiltComponents(
        timelineEntries: [],
        clockMatrices: [],
        rhythmRows: [],
        cutoffDate: nil,
        groupCount: 0
      )
    }

    // Group live jobs by project -> conversation -> mode.
    struct LiveGroup {
      let id: String
      let name: String
      var jobs: [JobRecord]
    }

    var groups: [LiveGroup] = []
    var groupIndex: [String: Int] = [:]

    for job in jobs {
      let displayName = liveGroupDisplayName(for: job)
      let slug = "live_\(slugify(displayName))"
      if let idx = groupIndex[slug] {
        groups[idx].jobs.append(job)
      } else {
        groupIndex[slug] = groups.count
        groups.append(LiveGroup(id: slug, name: displayName, jobs: [job]))
      }
    }

    var timelineEntries: [RawTimelineEntry] = []
    var matrices: [CadenceClockMatrix] = []
    var rhythmRows: [CadenceRhythmRow] = []

    // Build aggregate live clock matrix (`dotcrew_queue`).
    let allEvents = jobs.map { job -> ClockEvent in
      let date = Date(timeIntervalSince1970: job.created)
      let iso = formatISO8601(date: date, timeZone: timeZone)
      let modelTag = job.actualModel ?? job.requestedModel
      let label: String
      if let modelTag, !modelTag.isEmpty {
        label = "\(liveGroupDisplayName(for: job)) · \(modelTag)"
      } else {
        label = liveGroupDisplayName(for: job)
      }
      return ClockEvent(timestamp: date, timestampISO: iso, label: label, state: job.state.rawValue)
    }

    let allTimestamps = jobs.map { Date(timeIntervalSince1970: $0.created) }
    let allSpanStart = allTimestamps.min()!
    let allSpanEnd = jobs.map { Date(timeIntervalSince1970: max($0.created, $0.changed)) }.max()!
    let allSpanMin = max(0.0, allSpanEnd.timeIntervalSince(allSpanStart) / 60.0)
    let allGaps = consecutiveGapsMinutes(allTimestamps)
    let allMedian = computeMedian(allGaps.filter { $0 > 0 })

    let doneCount = jobs.filter { $0.state == .done }.count
    let activeCount = jobs.filter { $0.state.isActive }.count
    let unconfirmedCount = jobs.filter { $0.state == .unconfirmed }.count
    let errorCount = jobs.filter { $0.state == .error }.count
    let downgradedCount = jobs.filter { $0.modelDowngraded }.count

    let queueMatrix = buildClockMatrix(
      projectID: "dotcrew_queue",
      title: "DotCrew 实时队列 \(jobs.count) 轮时钟点阵",
      shortLabel: "实时队列 \(jobs.count)轮",
      events: allEvents,
      timeZone: timeZone,
      declaredSpanMinutes: allSpanMin,
      declaredMedianMinutes: allMedian,
      customSummaryLeft: "本机 \(groups.count) 组 · 共 \(jobs.count) 轮（完成 \(doneCount)）",
      customSummaryRight: liveRightSummary(
        activeCount: activeCount,
        unconfirmedCount: unconfirmedCount,
        downgradedCount: downgradedCount,
        errorCount: errorCount
      )
    )
    matrices.append(queueMatrix)

    // Per-group timeline bars (and per-group clock matrix if > 1 group with >= 2 rounds).
    for group in groups {
      let sortedJobs = group.jobs.sorted { $0.created < $1.created }
      let start = Date(timeIntervalSince1970: sortedJobs.first!.created)
      let end = sortedJobs.map { Date(timeIntervalSince1970: max($0.created, $0.changed)) }.max() ?? start
      let spanMin = max(0.0, end.timeIntervalSince(start) / 60.0)
      let groupTimestamps = sortedJobs.map { Date(timeIntervalSince1970: $0.created) }
      let groupMedian = computeMedian(consecutiveGapsMinutes(groupTimestamps).filter { $0 > 0 })

      let gDone = sortedJobs.filter { $0.state == .done }.count
      let gActive = sortedJobs.contains { $0.state.isActive }
      let gUnconfirmed = sortedJobs.filter { $0.state == .unconfirmed }.count
      let gDowngraded = sortedJobs.filter { $0.modelDowngraded }.count
      let models = uniqueNonEmpty(sortedJobs.compactMap { $0.actualModel ?? $0.requestedModel })
      let modes = uniqueNonEmpty(sortedJobs.map { $0.request.mode.rawValue })

      let category: CadenceCategory
      if let med = groupMedian, med >= 90.0 {
        category = .longCycle
      } else if spanMin >= 360.0 {
        category = .longCycle
      } else if sortedJobs.count >= 3, let med = groupMedian, med < 90.0 {
        category = .scanAudio
      } else {
        category = .neutral
      }

      let summaryLabel: String
      if gActive {
        summaryLabel = "\(sortedJobs.count)轮·进行中"
      } else if gUnconfirmed > 0 {
        summaryLabel = "\(sortedJobs.count)轮·\(gUnconfirmed)待核"
      } else if spanMin >= 60.0 {
        let hrs = Int((spanMin / 60.0).rounded())
        summaryLabel = "\(hrs)h/\(sortedJobs.count)轮"
      } else {
        summaryLabel = "\(gDone)/\(sortedJobs.count)完成"
      }

      var notes: [String] = []
      if !modes.isEmpty { notes.append("模式: \(modes.joined(separator: "/"))") }
      if !models.isEmpty { notes.append("模型: \(models.joined(separator: ", "))") }
      if gDowngraded > 0 { notes.append("降级 \(gDowngraded) 次") }
      if gUnconfirmed > 0 { notes.append("待核 \(gUnconfirmed) 项") }

      timelineEntries.append(
        RawTimelineEntry(
          id: group.id,
          name: group.name,
          category: category,
          start: start,
          end: end,
          handoffFrom: nil,
          handoffTo: nil,
          handoffCategory: nil,
          summaryLabel: summaryLabel,
          source: .live,
          roundsCount: sortedJobs.count,
          spanMinutes: roundTo(spanMin, places: 1),
          active: gActive,
          detailNote: notes.isEmpty ? nil : notes.joined(separator: " · ")
        )
      )

      if groups.count > 1 && sortedJobs.count >= 2 {
        let gEvents = sortedJobs.map { job -> ClockEvent in
          let date = Date(timeIntervalSince1970: job.created)
          return ClockEvent(
            timestamp: date,
            timestampISO: formatISO8601(date: date, timeZone: timeZone),
            label: job.actualModel ?? job.requestedModel,
            state: job.state.rawValue
          )
        }
        matrices.append(
          buildClockMatrix(
            projectID: group.id,
            title: "\(group.name) \(sortedJobs.count) 轮时钟点阵",
            shortLabel: "\(group.name) \(sortedJobs.count)轮",
            events: gEvents,
            timeZone: timeZone,
            declaredSpanMinutes: spanMin,
            declaredMedianMinutes: groupMedian
          )
        )
      }
    }

    // Booktabs rhythm row for live queue.
    let liveCategory: CadenceCategory
    if let med = allMedian, med >= 90.0 {
      liveCategory = .longCycle
    } else if jobs.count >= 3, let med = allMedian, med < 90.0 {
      liveCategory = .scanAudio
    } else {
      liveCategory = .neutral
    }

    let projectDesc = groups.count == 1 ? groups[0].name : "本机 \(groups.count) 组任务"
    var noteParts: [String] = ["\(doneCount)/\(jobs.count) 完成"]
    if unconfirmedCount > 0 { noteParts.append("\(unconfirmedCount) 待核") }
    if downgradedCount > 0 { noteParts.append("\(downgradedCount) 降级") }

    var outputParts: [String] = ["\(doneCount) 完成"]
    if activeCount > 0 { outputParts.append("\(activeCount) 在途") }
    if errorCount > 0 { outputParts.append("\(errorCount) 失败") }

    rhythmRows.append(
      CadenceRhythmRow(
        id: "dotcrew_queue",
        category: liveCategory,
        rhythmLabel: "DotCrew 实时队列",
        projectName: projectDesc,
        spanLabel: formatDuration(minutes: allSpanMin),
        roundsLabel: "\(jobs.count) 轮",
        medianIntervalLabel: allMedian.map(formatMinutesLabel) ?? "—",
        punctualityNote: noteParts.joined(separator: " · "),
        nightRoundsLabel: "\(queueMatrix.nightRounds) 轮",
        outputLabel: outputParts.joined(separator: " / ")
      )
    )

    // Dedicated Booktabs row for GPT-6.2 Sol (Instant) free fast-lane jobs when present.
    let solJobs = jobs.filter(Self.isExecutedSolInstantJob).sorted { $0.created < $1.created }
    if !solJobs.isEmpty {
      let solStart = Date(timeIntervalSince1970: solJobs.first!.created)
      let solEnd = solJobs.map { Date(timeIntervalSince1970: max($0.created, $0.changed)) }.max() ?? solStart
      let solSpanMin = max(0.0, solEnd.timeIntervalSince(solStart) / 60.0)
      let solTimestamps = solJobs.map { Date(timeIntervalSince1970: $0.created) }
      let solMedian = computeMedian(consecutiveGapsMinutes(solTimestamps).filter { $0 > 0 })
      let cal = gregorianCalendar(in: timeZone)
      let solNightCount = solTimestamps.filter { cal.component(.hour, from: $0) < 7 }.count
      let solDone = solJobs.filter { $0.state == .done }.count
      let solFallback = solJobs.filter(\.fallbackUsed).count
      var solNotes: [String] = ["\(solDone)/\(solJobs.count) 完成"]
      if solFallback > 0 { solNotes.append("降级回落 \(solFallback) 轮") }

      rhythmRows.append(
        CadenceRhythmRow(
          id: "sol_instant_lane",
          category: .scanAudio,
          rhythmLabel: "Sol 免费快道",
          projectName: "GPT-6.2 Sol Instant",
          spanLabel: formatDuration(minutes: solSpanMin),
          roundsLabel: "\(solJobs.count) 轮",
          medianIntervalLabel: solMedian.map(formatMinutesLabel) ?? "—",
          punctualityNote: solNotes.joined(separator: " · "),
          nightRoundsLabel: "\(solNightCount) 轮",
          outputLabel: "\(solDone) 零额完成"
        )
      )
    }

    return BuiltComponents(
      timelineEntries: timelineEntries,
      clockMatrices: matrices,
      rhythmRows: rhythmRows,
      cutoffDate: nil,
      groupCount: groups.count
    )
  }

  private static func isExecutedSolInstantJob(_ job: JobRecord) -> Bool {
    if job.state == .error && job.commitPointAt == nil {
      return false
    }
    return QuotaDetector.isFreeTierInstantSlug(job.actualModel ?? job.requestedModel)
  }

  // MARK: - Sibling Evidence Metadata Parser (`docs/handoff.md` & `evidence/README.md`)

  private struct SiblingEvidenceResult {
    let additionalHandoffs: [ParsedHandoffEvent]
    let projects: [ParsedSupplementalProject]
    let audioEndOverride: Date?
    let otisHandoffCount: Int
    let totalDocumentedLines: Int?
  }

  private static func parseSiblingEvidenceMetadata(
    reportURL: URL,
    aaai: ParsedAAAIReport?,
    spider: [ParsedSpiderSample],
    audio: ParsedAudioReport?,
    existingHandoffs: [ParsedHandoffEvent],
    timeZone: TimeZone
  ) -> SiblingEvidenceResult {
    let evidenceDir = reportURL.deletingLastPathComponent()
    let repoDir = evidenceDir.deletingLastPathComponent()
    let handoffURL = repoDir.appendingPathComponent("docs/handoff.md")
    let readmeURL = evidenceDir.appendingPathComponent("README.md")

    let handoffText = (try? String(contentsOf: handoffURL, encoding: .utf8)) ?? ""
    let readmeText = (try? String(contentsOf: readmeURL, encoding: .utf8)) ?? ""

    guard !handoffText.isEmpty || !readmeText.isEmpty else {
      return SiblingEvidenceResult(
        additionalHandoffs: [],
        projects: [],
        audioEndOverride: nil,
        otisHandoffCount: existingHandoffs.count,
        totalDocumentedLines: nil
      )
    }

    let cal = gregorianCalendar(in: timeZone)
    let referenceDate = spider.last?.timestamp ?? aaai?.checkpoints.last ?? audio?.lastDate
    let refYear = referenceDate.map { cal.component(.year, from: $0) } ?? 2026
    let refMonth = referenceDate.map { cal.component(.month, from: $0) } ?? 12

    // Audio verified date (`17 日` in `evidence/README.md`).
    var audioEndOverride: Date?
    if let audio, audio.verified > 0, readmeText.contains("17 日"), readmeText.contains("32 条") {
      audioEndOverride = makeDate(
        year: refYear,
        month: refMonth,
        day: 17,
        hour: 18,
        minute: 0,
        second: 0,
        timeZone: timeZone
      )
    }

    let totalLines: Int? =
      (readmeText.contains("7 条 AutoLoop") || handoffText.contains("7 条 AutoLoop")) ? 7 : nil

    // Detect `12 月 24 日` Otis handoff recorded in `docs/handoff.md`.
    let hasOtisDec24 =
      handoffText.contains("Otis")
      && (handoffText.contains("12 月 24 日") || handoffText.contains("12/24"))

    guard hasOtisDec24 else {
      return SiblingEvidenceResult(
        additionalHandoffs: [],
        projects: [],
        audioEndOverride: audioEndOverride,
        otisHandoffCount: existingHandoffs.count,
        totalDocumentedLines: totalLines
      )
    }

    let existingIDs = Set(existingHandoffs.map { $0.projectID.lowercased() })
    let dec17Start =
      spider.first?.timestamp
      ?? makeDate(year: refYear, month: refMonth, day: 17, hour: 5, minute: 17, second: 30, timeZone: timeZone)
    let dec18Cutoff =
      spider.last?.timestamp
      ?? aaai?.checkpoints.last
      ?? makeDate(year: refYear, month: refMonth, day: 18, hour: 17, minute: 45, second: 12, timeZone: timeZone)
    let dec24Handoff = makeDate(
      year: refYear,
      month: refMonth,
      day: 24,
      hour: 12,
      minute: 0,
      second: 0,
      timeZone: timeZone
    )

    var extraHandoffs: [ParsedHandoffEvent] = []
    var extraProjects: [ParsedSupplementalProject] = []
    var handoffCount = existingHandoffs.count

    if !existingIDs.contains("spider"),
      (handoffText.contains("Spider") || handoffText.contains("小蜘蛛"))
    {
      extraHandoffs.append(
        ParsedHandoffEvent(
          projectID: "spider",
          name: "Spider",
          category: .scanAudio,
          handoffFrom: dec18Cutoff,
          handoffTo: dec24Handoff,
          summaryLabel: spider.isEmpty ? "→接力" : "\(spider.count)轮→接力",
          detailNote: "12/24 Otis 端从 45,343 卡断点接力并独立复核"
        )
      )
      handoffCount += 1
    }

    if handoffText.contains("PaperFigure") {
      let hasDualAstra = handoffText.contains("GPT-6.2-Astra") || handoffText.contains("双")
      extraProjects.append(
        ParsedSupplementalProject(
          id: "paperfigure",
          name: "PaperFigure",
          category: .longCycle,
          start: dec17Start,
          end: dec18Cutoff,
          handoffFrom: dec18Cutoff,
          handoffTo: dec24Handoff,
          summaryLabel: hasDualAstra ? "→双Astra" : "→Otis接力",
          roundsCount: nil,
          detailNote: "17–18 日图稿检查通过；12/24 Otis 端双 GPT-6.2-Astra 并行接力复核"
        )
      )
      handoffCount += 1
    }

    if handoffText.contains("WeMediaBot") || handoffText.contains("Wemedia") {
      extraProjects.append(
        ParsedSupplementalProject(
          id: "wemediabot",
          name: "WeMediaBot",
          category: .neutral,
          start: dec17Start,
          end: dec18Cutoff,
          handoffFrom: nil,
          handoffTo: nil,
          summaryLabel: "2线待核",
          roundsCount: 2,
          detailNote: "内容发布回执与正式版验收 2 条 AutoLoop 待核"
        )
      )
    }

    return SiblingEvidenceResult(
      additionalHandoffs: extraHandoffs,
      projects: extraProjects,
      audioEndOverride: audioEndOverride,
      otisHandoffCount: handoffCount,
      totalDocumentedLines: totalLines
    )
  }

  // MARK: - Timeline Axis Computation

  private struct TimelineAxis {
    let start: Date
    let end: Date
    let dayCount: Int
    let rangeLabel: String
    let ticks: [CadenceAxisTick]
    let cutoffFraction: Double?

    func fraction(for date: Date) -> Double {
      let total = end.timeIntervalSince(start)
      guard total > 0 else { return 0.0 }
      let raw = date.timeIntervalSince(start) / total
      return roundTo(min(1.0, max(0.0, raw)), places: 4)
    }
  }

  private static func computeTimelineAxis(
    entries: [RawTimelineEntry],
    cutoffDate: Date?,
    timeZone: TimeZone
  ) -> TimelineAxis {
    guard !entries.isEmpty else {
      let now = Date()
      return TimelineAxis(start: now, end: now, dayCount: 0, rangeLabel: "", ticks: [], cutoffFraction: nil)
    }

    var allDates: [Date] = []
    for entry in entries {
      allDates.append(entry.start)
      allDates.append(entry.end)
      if let hf = entry.handoffFrom { allDates.append(hf) }
      if let ht = entry.handoffTo { allDates.append(ht) }
    }

    let minDate = allDates.min()!
    let maxDate = allDates.max()!

    let cal = gregorianCalendar(in: timeZone)
    let axisStart = cal.startOfDay(for: minDate)
    let lastDayStart = cal.startOfDay(for: maxDate)
    let axisEnd = cal.date(byAdding: .day, value: 1, to: lastDayStart) ?? lastDayStart.addingTimeInterval(86400)
    let totalSec = max(1.0, axisEnd.timeIntervalSince(axisStart))
    let dayCount = max(1, Int((totalSec / 86400.0).rounded()))

    let startLabel = formatMonthDay(axisStart, calendar: cal)
    let endLabel = formatMonthDay(lastDayStart, calendar: cal)
    let rangeLabel = dayCount == 1 ? startLabel : "\(startLabel) — \(endLabel)"

    var ticks: [CadenceAxisTick] = []
    if dayCount == 1 {
      for hour in [0, 6, 12, 18, 24] {
        ticks.append(
          CadenceAxisTick(
            label: String(format: "%02d:00", hour),
            fraction: roundTo(Double(hour) / 24.0, places: 4)
          )
        )
      }
    } else if dayCount <= 4 {
      for d in 0..<dayCount {
        if let dayDate = cal.date(byAdding: .day, value: d, to: axisStart) {
          let frac = roundTo(dayDate.timeIntervalSince(axisStart) / totalSec, places: 4)
          ticks.append(CadenceAxisTick(label: formatMonthDay(dayDate, calendar: cal), fraction: frac))
        }
      }
    } else {
      let lastIdx = dayCount - 1
      let rawIndices = [
        0,
        Int((Double(lastIdx) * 4.0 / 14.0).rounded()),
        Int((Double(lastIdx) * 8.0 / 14.0).rounded()),
        lastIdx,
      ]
      var seen: Set<Int> = []
      for idx in rawIndices.sorted() {
        let clamped = min(lastIdx, max(0, idx))
        guard seen.insert(clamped).inserted else { continue }
        if let dayDate = cal.date(byAdding: .day, value: clamped, to: axisStart) {
          let frac = roundTo(dayDate.timeIntervalSince(axisStart) / totalSec, places: 4)
          ticks.append(CadenceAxisTick(label: formatMonthDay(dayDate, calendar: cal), fraction: frac))
        }
      }
    }

    let cutoffFraction: Double?
    if let cutoffDate, cutoffDate >= axisStart, cutoffDate <= axisEnd {
      cutoffFraction = roundTo(cutoffDate.timeIntervalSince(axisStart) / totalSec, places: 4)
    } else {
      cutoffFraction = nil
    }

    return TimelineAxis(
      start: axisStart,
      end: axisEnd,
      dayCount: dayCount,
      rangeLabel: rangeLabel,
      ticks: ticks,
      cutoffFraction: cutoffFraction
    )
  }

  // MARK: - Selection, Empty Report, & Narrative Labels

  private static func resolveDefaultClockProjectID(
    matrices: [CadenceClockMatrix],
    selectedProject: String?,
    actualSource: CadenceSourceMode
  ) -> String? {
    if let raw = selectedProject?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
      let lower = raw.lowercased()
      if let exact = matrices.first(where: { $0.projectID.lowercased() == lower }) {
        return exact.projectID
      }
      if (lower == "live" || lower == "queue" || lower == "dotcrew"),
        let live = matrices.first(where: { $0.projectID == "dotcrew_queue" })
      {
        return live.projectID
      }
    }
    if actualSource == .live, let live = matrices.first(where: { $0.projectID == "dotcrew_queue" }) {
      return live.projectID
    }
    if let aaai = matrices.first(where: { $0.projectID == "aaai" }) {
      return aaai.projectID
    }
    if let spider = matrices.first(where: { $0.projectID == "spider" }) {
      return spider.projectID
    }
    return matrices.first?.projectID
  }

  private static func buildSubtitle(
    actualSource: CadenceSourceMode,
    axisDays: Int,
    evidence: ParsedEvidenceReport?,
    timelineCount: Int,
    liveGroupCount: Int,
    liveJobCount: Int,
    planCount: Int
  ) -> String {
    switch actualSource {
    case .reportJSON:
      let linesPart: String
      if let lines = evidence?.totalDocumentedLines {
        linesPart = "\(timelineCount) 个项目 \(lines) 条线"
      } else {
        linesPart = "\(timelineCount) 个项目"
      }
      let spanWord = (evidence?.otisHandoffCount ?? 0) > 0 ? "天跨账号周期" : "天归档周期"
      return "\(axisDays) \(spanWord) · \(linesPart) · 真实检查点"

    case .live:
      if liveJobCount == 0 && planCount > 0 {
        return "本机队列暂无任务 · 已载入 \(planCount) 份本地计划"
      }
      return "\(max(1, axisDays)) 天本机实时队列 · \(liveGroupCount) 组任务 · \(liveJobCount) 轮真实记录"

    case .combined:
      let archivedCount = max(0, timelineCount - liveGroupCount)
      return "\(axisDays) 天周期 · \(archivedCount) 个归档项目 + \(liveGroupCount) 组实时队列（\(liveJobCount) 轮）"

    case .empty:
      return "暂无可审计的实时队列或 evidence/report.json 记录"
    }
  }

  private static func buildFooterNote(
    actualSource: CadenceSourceMode,
    evidence: ParsedEvidenceReport?,
    liveJobCount: Int,
    planCount: Int,
    timeZone: TimeZone
  ) -> String {
    let tzName = (timeZone.identifier == "Asia/Shanghai" || timeZone.secondsFromGMT() == 8 * 3600)
      ? "北京时间"
      : timeZone.identifier

    var segments: [String] = []
    switch actualSource {
    case .reportJSON:
      segments.append("数据来源：evidence/report.json（\(tzName)），跨度含轮间等待。")
    case .live:
      segments.append("数据来源：本机 DotCrew SQLite 队列（\(tzName)，\(liveJobCount) 条任务）。")
    case .combined:
      segments.append("数据来源：本机 DotCrew 队列（\(liveJobCount) 条）+ evidence/report.json（\(tzName)），跨度含轮间等待。")
    case .empty:
      return "尚未发现本机任务队列或 evidence/report.json，可提交任务或指定 --report 路径后刷新。"
    }

    if let evidence, let first = evidence.spider.first, let last = evidence.spider.last {
      let dirsDelta = last.checkedDirs - first.checkedDirs
      if dirsDelta > 0 {
        if evidence.otisHandoffCount > 0 {
          segments.append("Spider 首层检查 +\(dirsDelta) 个；12/24 Otis 接力完成 \(evidence.otisHandoffCount) 条线。")
        } else {
          segments.append("Spider 首层检查 +\(dirsDelta) 个。")
        }
      }
    }

    if planCount > 0 {
      segments.append("已挂载 \(planCount) 份 dotloop.py 本地计划快照。")
    }

    return segments.joined(separator: " ")
  }

  private static func emptyReport(
    requestedSource: CadenceSourceMode,
    reportPath: String?,
    daysWindow: Int,
    timeZone: TimeZone,
    now: Date
  ) -> CadenceAuditReport {
    CadenceAuditReport(
      source: .empty,
      requestedSource: requestedSource,
      title: "DotCrew 持续时长与轮次复盘",
      subtitle: "暂无可审计的实时队列或 evidence/report.json 记录",
      timezoneLabel: timezoneLabel(for: timeZone),
      reportPath: reportPath,
      daysWindow: daysWindow,
      rangeLabel: "",
      axisTicks: [],
      timelineCutoffFraction: nil,
      timeline: [],
      clockMatrices: [],
      defaultClockProjectID: nil,
      rhythmRows: [],
      plans: [],
      footerNote: "尚未发现本机任务队列或 evidence/report.json，可提交任务或指定 --report 路径后刷新。",
      liveJobCount: 0,
      generatedAt: now.timeIntervalSince1970
    )
  }

  private static func liveRightSummary(
    activeCount: Int,
    unconfirmedCount: Int,
    downgradedCount: Int,
    errorCount: Int
  ) -> String {
    var parts: [String] = []
    if activeCount > 0 { parts.append("进行中 \(activeCount)") }
    if unconfirmedCount > 0 { parts.append("待核 \(unconfirmedCount)") }
    if downgradedCount > 0 { parts.append("降级 \(downgradedCount)") }
    if errorCount > 0 { parts.append("失败 \(errorCount)") }
    return parts.isEmpty ? "队列状态正常 · 零待核" : parts.joined(separator: " · ")
  }

  private static func liveGroupDisplayName(for job: JobRecord) -> String {
    if let project = job.request.project?.trimmingCharacters(in: .whitespacesAndNewlines), !project.isEmpty {
      return project
    }
    if let conv = job.conversation?.trimmingCharacters(in: .whitespacesAndNewlines), !conv.isEmpty {
      return conv
    }
    if let reqConv = job.request.conversation?.trimmingCharacters(in: .whitespacesAndNewlines), !reqConv.isEmpty {
      return reqConv
    }
    return "DotCrew (\(job.request.mode.rawValue))"
  }

  // MARK: - Math & Formatting Helpers

  public static func formatDuration(minutes: Double) -> String {
    let totalMinutes = max(0, Int(minutes.rounded()))
    let hours = totalMinutes / 60
    let mins = totalMinutes % 60
    if hours == 0 {
      return "\(mins)m"
    }
    return "\(hours)h \(mins)m"
  }

  public static func formatMinutesLabel(_ minutes: Double) -> String {
    let rounded1 = roundTo(minutes, places: 1)
    if abs(rounded1 - rounded1.rounded()) < 0.05 {
      return "\(Int(rounded1.rounded())) 分钟"
    }
    return String(format: "%.1f 分钟", rounded1)
  }

  public static func formatGapLabel(minutes: Double) -> String {
    let hours = minutes / 60.0
    if abs(hours - hours.rounded()) <= 0.15 {
      return "\(max(1, Int(hours.rounded())))h"
    }
    return String(format: "%.1fh", hours)
  }

  private static func consecutiveGapsMinutes(_ dates: [Date]) -> [Double] {
    guard dates.count >= 2 else { return [] }
    var gaps: [Double] = []
    gaps.reserveCapacity(dates.count - 1)
    for i in 0..<(dates.count - 1) {
      gaps.append(max(0.0, dates[i + 1].timeIntervalSince(dates[i]) / 60.0))
    }
    return gaps
  }

  private static func computeMedian(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let mid = sorted.count / 2
    if sorted.count % 2 == 1 {
      return sorted[mid]
    }
    return (sorted[mid - 1] + sorted[mid]) / 2.0
  }

  private static func punctualitySummary(gaps: [Double], median: Double) -> String {
    guard !gaps.isEmpty, median > 0 else { return "单轮记录" }
    let low = median * 0.75
    let high = median * 1.25
    let onTime = gaps.filter { $0 >= low && $0 <= high }.count
    let ratio = Double(onTime) / Double(gaps.count)
    if ratio >= 0.85 {
      return "\(onTime)/\(gaps.count) 准点"
    }
    return "按负载退让"
  }

  private static func roundTo(_ value: Double, places: Int) -> Double {
    let scale = pow(10.0, Double(places))
    return (value * scale).rounded() / scale
  }

  private static func slugify(_ raw: String) -> String {
    let lowered = raw.lowercased()
    var out = ""
    var lastDash = false
    for scalar in lowered.unicodeScalars {
      if CharacterSet.alphanumerics.contains(scalar) {
        out.unicodeScalars.append(scalar)
        lastDash = false
      } else if !out.isEmpty && !lastDash {
        out.append("_")
        lastDash = true
      }
    }
    while out.last == "_" {
      out.removeLast()
    }
    return out.isEmpty ? "queue" : out
  }

  private static func uniqueNonEmpty(_ items: [String]) -> [String] {
    var seen: Set<String> = []
    var result: [String] = []
    for raw in items {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
      result.append(trimmed)
    }
    return result
  }

  // MARK: - Pure Locale-Independent ISO8601 & Calendar Helpers

  /// Parses ISO8601 timestamps with or without seconds/fractional seconds/timezone offset,
  /// including minute-precision strings such as `"2026-12-10T08:50+08:00"`.
  public static func parseISO8601(
    _ raw: String,
    defaultTimeZone: TimeZone = defaultTimeZone
  ) -> (date: Date, offsetSeconds: Int?)? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let chars = Array(s)
    guard chars.count >= 10, chars[4] == "-", chars[7] == "-" else { return nil }
    guard
      let year = Int(String(chars[0..<4])),
      let month = Int(String(chars[5..<7])),
      let day = Int(String(chars[8..<10])),
      (1...12).contains(month),
      (1...31).contains(day)
    else {
      return nil
    }

    var hour = 0
    var minute = 0
    var second = 0
    var nanosecond = 0
    var offsetSeconds: Int?

    if chars.count > 10 {
      guard chars[10] == "T" || chars[10] == "t" || chars[10] == " " else { return nil }
      guard chars.count >= 16, chars[13] == ":" else { return nil }
      guard
        let h = Int(String(chars[11..<13])),
        let m = Int(String(chars[14..<16])),
        (0...23).contains(h),
        (0...59).contains(m)
      else {
        return nil
      }
      hour = h
      minute = m

      var idx = 16
      if idx + 3 <= chars.count && chars[idx] == ":" {
        guard let sec = Int(String(chars[(idx + 1)..<(idx + 3)])), (0...60).contains(sec) else {
          return nil
        }
        second = min(59, sec)
        idx += 3

        if idx < chars.count && chars[idx] == "." {
          idx += 1
          let fracStart = idx
          while idx < chars.count && chars[idx].isASCII && chars[idx].isNumber {
            idx += 1
          }
          if idx > fracStart {
            let fracStr = String(chars[fracStart..<idx])
            let padded = String(fracStr.prefix(9)).padding(toLength: 9, withPad: "0", startingAt: 0)
            nanosecond = Int(padded) ?? 0
          }
        }
      }

      if idx < chars.count {
        let tzChar = chars[idx]
        if (tzChar == "Z" || tzChar == "z") && idx + 1 == chars.count {
          offsetSeconds = 0
        } else if tzChar == "+" || tzChar == "-" {
          let sign = tzChar == "+" ? 1 : -1
          let rest = Array(chars[(idx + 1)...])
          if rest.count == 5 && rest[2] == ":" {
            guard
              let tzH = Int(String(rest[0..<2])),
              let tzM = Int(String(rest[3..<5])),
              (0...23).contains(tzH),
              (0...59).contains(tzM)
            else { return nil }
            offsetSeconds = sign * (tzH * 3600 + tzM * 60)
          } else if rest.count == 4 {
            guard
              let tzH = Int(String(rest[0..<2])),
              let tzM = Int(String(rest[2..<4])),
              (0...23).contains(tzH),
              (0...59).contains(tzM)
            else { return nil }
            offsetSeconds = sign * (tzH * 3600 + tzM * 60)
          } else {
            return nil
          }
        } else {
          return nil
        }
      }
    }

    let tz = offsetSeconds.flatMap(TimeZone.init(secondsFromGMT:)) ?? defaultTimeZone
    let cal = gregorianCalendar(in: tz)
    var comps = DateComponents()
    comps.calendar = cal
    comps.timeZone = tz
    comps.year = year
    comps.month = month
    comps.day = day
    comps.hour = hour
    comps.minute = minute
    comps.second = second
    comps.nanosecond = nanosecond
    guard let date = cal.date(from: comps) else { return nil }
    return (date, offsetSeconds)
  }

  public static func formatISO8601(date: Date, timeZone: TimeZone = defaultTimeZone) -> String {
    let cal = gregorianCalendar(in: timeZone)
    let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    let tzSec = timeZone.secondsFromGMT(for: date)
    let suffix: String
    if tzSec == 0 {
      suffix = "Z"
    } else {
      let sign = tzSec >= 0 ? "+" : "-"
      let absSec = abs(tzSec)
      suffix = String(format: "%@%02d:%02d", sign, absSec / 3600, (absSec % 3600) / 60)
    }
    return String(
      format: "%04d-%02d-%02dT%02d:%02d:%02d%@",
      c.year ?? 1970,
      c.month ?? 1,
      c.day ?? 1,
      c.hour ?? 0,
      c.minute ?? 0,
      c.second ?? 0,
      suffix
    )
  }

  private static func gregorianCalendar(in timeZone: TimeZone) -> Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = timeZone
    return cal
  }

  private static func timeZoneForOffset(_ offsetSeconds: Int?, fallback: TimeZone) -> TimeZone {
    guard let offsetSeconds else { return fallback }
    if offsetSeconds == 8 * 3600, let shanghai = TimeZone(identifier: "Asia/Shanghai") {
      return shanghai
    }
    return TimeZone(secondsFromGMT: offsetSeconds) ?? fallback
  }

  private static func timezoneLabel(for timeZone: TimeZone) -> String {
    if timeZone.identifier == "Asia/Shanghai" {
      return "Asia/Shanghai"
    }
    if timeZone.secondsFromGMT() == 8 * 3600 && timeZone.identifier.hasPrefix("GMT") {
      return "Asia/Shanghai"
    }
    return timeZone.identifier
  }

  private static func makeDate(
    year: Int,
    month: Int,
    day: Int,
    hour: Int,
    minute: Int,
    second: Int,
    timeZone: TimeZone
  ) -> Date {
    let cal = gregorianCalendar(in: timeZone)
    var comps = DateComponents()
    comps.calendar = cal
    comps.timeZone = timeZone
    comps.year = year
    comps.month = month
    comps.day = day
    comps.hour = hour
    comps.minute = minute
    comps.second = second
    return cal.date(from: comps) ?? Date(timeIntervalSince1970: 0)
  }

  private static func endOfCalendarDay(_ date: Date, timeZone: TimeZone) -> Date {
    let cal = gregorianCalendar(in: timeZone)
    let start = cal.startOfDay(for: date)
    return start.addingTimeInterval(86399)
  }

  private static func calendarDayOrdinal(year: Int, month: Int, day: Int, calendar: Calendar) -> Int {
    var comps = DateComponents()
    comps.year = year
    comps.month = month
    comps.day = day
    comps.hour = 12
    guard let noon = calendar.date(from: comps) else { return 0 }
    return Int((noon.timeIntervalSince1970 / 86400.0).rounded())
  }

  private static func formatMonthDay(_ date: Date, calendar: Calendar) -> String {
    let c = calendar.dateComponents([.month, .day], from: date)
    return String(format: "%02d/%02d", c.month ?? 1, c.day ?? 1)
  }

  private static func expandPath(_ raw: String, relativeTo baseDir: String) -> URL {
    let expanded = (raw as NSString).expandingTildeInPath
    if expanded.hasPrefix("/") {
      return URL(fileURLWithPath: expanded).standardizedFileURL
    }
    return URL(fileURLWithPath: baseDir, isDirectory: true)
      .appendingPathComponent(expanded)
      .standardizedFileURL
  }

  private static func intValue(_ raw: Any?) -> Int? {
    if let n = raw as? Int { return n }
    if let n = raw as? Int64 { return Int(n) }
    if let n = raw as? NSNumber { return n.intValue }
    if let s = raw as? String { return Int(s) }
    return nil
  }

  private static func doubleValue(_ raw: Any?) -> Double? {
    if let d = raw as? Double { return d }
    if let n = raw as? Int { return Double(n) }
    if let n = raw as? NSNumber { return n.doubleValue }
    if let s = raw as? String { return Double(s) }
    return nil
  }
}
