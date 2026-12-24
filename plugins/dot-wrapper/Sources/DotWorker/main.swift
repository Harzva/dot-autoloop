import AppKit
import ApplicationServices
import Darwin
import DotWorkerCore
import Foundation

// MARK: - CLI Error & Usage Helpers

private struct CLIUsageError: Error {
  let message: String
  init(_ message: String) { self.message = message }
}

private func printHelp() {
  print(
    """
    DotWorker \(DotWorkerInfo.version) — macOS ChatGPT.app (Dot / ChatGPT) Scheduler, Zero-Token Watcher, CLI & stdio MCP Server

    Usage:
      DotWorker [--data-dir PATH] <command> [options]

    Commands:
      mcp                              Run pure JSON-RPC 2.0 MCP server over stdio (zero non-JSON-RPC bytes on stdout)
      daemon [--poll SEC]              Run background scheduler daemon (acquires worker.lock, recovers interrupted sends)
      health [--window TITLE] [--pid PID]
                                       Read-only health check (SQLite WAL, ChatGPT AX probe, queue & quota state)
      doctor [--window TITLE] [--pid PID]
                                       Comprehensive read-only environment, Accessibility, ChatGPT.app & WAL diagnostics
      probe [--window TITLE] [--pid PID]
                                       Read-only live AX WebArea penetration dump & quota check (zero clicks/writes)
      submit [--mode dot|chatgpt] [--model MODEL] [--project DIR] [--timeout SEC]
             [--request-id ID] [--window TITLE] [--pid PID] [--prompt TEXT]
                                       Enqueue a prompt (reads stdin when --prompt omitted)
      followup <job_id> [--timeout SEC] [--request-id ID] [--prompt TEXT]
                                       Continue a completed ('done') job in the same conversation
      status <job_id>                  Inspect current job state & client_action (without full answer)
      result <job_id> [--wait SEC]     Read job result (verified answer or partial_answer + incomplete=true)
      watch [job_ids...] [--all-active] [--poll SEC] [--max-wait SEC] [--json]
                                       Zero-token local SQLite WAL watcher (exits immediately on state transition)
      recover <job_id> [--current-only | --allow-switch true|false]
                                       Read-only recovery of an unconfirmed or completed job (NEVER resends)
      cancel <job_id> [--force]        Cancel a queued or running job (preserves partial_answer)
      usage [--refresh] [--window TITLE] [--pid PID]
                                       Show cached or live ChatGPT quota banners & available/locked models
      history [--limit N] [--state STATE]
                                       List recent jobs and per-state statistics from queue.sqlite
      --version, -v                    Print version
      --help, -h                       Show this help
    """)
}

private func printJSON<T: Encodable>(_ value: T, pretty: Bool) throws {
  let output = try DotJSON.encodeString(value, pretty: pretty)
  print(output)
}

private func printDictJSON(_ value: [String: Any], pretty: Bool) throws {
  let output = try DotJSON.format(value, pretty: pretty)
  print(output)
}

private func readPromptFromArgOrStdin(_ promptArg: String?) -> String {
  if let promptArg { return promptArg }
  let data = FileHandle.standardInput.readDataToEndOfFile()
  return String(decoding: data, as: UTF8.self)
}

private func parseBoolFlag(_ raw: String, flag: String) throws -> Bool {
  switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
  case "true", "1", "yes": return true
  case "false", "0", "no": return false
  default:
    throw CLIUsageError("Invalid boolean for \(flag): '\(raw)' (use true or false)")
  }
}

private func nextFlagValue(_ args: [String], index: inout Int, flag: String) throws -> String {
  guard index + 1 < args.count else {
    throw CLIUsageError("Missing value for \(flag)")
  }
  index += 1
  return args[index]
}

// MARK: - Doctor Report

private func runDoctor(
  service: DotWorkerService,
  windowTitleHint: String?,
  pidHint: Int32?
) throws -> [String: Any] {
  let fm = FileManager.default
  let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
  #if arch(arm64)
    let arch = "arm64"
  #elseif arch(x86_64)
    let arch = "x86_64"
  #else
    let arch = "unknown"
  #endif

  let trusted = AXIsProcessTrusted()
  let daemonOnline = DotScheduler.isDaemonOnline(paths: service.paths)
  let apps = NSRunningApplication.runningApplications(withBundleIdentifier: DotWorkerInfo.targetBundleID)
  let journalMode = try service.store.currentJournalMode()
  let health = try service.healthCheck(windowTitleHint: windowTitleHint, pidHint: pidHint)

  var checks: [[String: Any]] = []
  func addCheck(_ id: String, _ status: String, _ detail: String) {
    checks.append(["id": id, "status": status, "detail": detail])
  }

  addCheck(
    "accessibility",
    trusted ? "ok" : "fail",
    trusted
      ? "Accessibility permission granted."
      : "Grant Accessibility permission in System Settings -> Privacy & Security -> Accessibility."
  )
  addCheck(
    "chatgpt_app",
    !apps.isEmpty ? "ok" : "warn",
    !apps.isEmpty
      ? "ChatGPT.app running (\(DotWorkerInfo.targetBundleID), pid=\(apps.first?.processIdentifier ?? 0))."
      : "ChatGPT.app (\(DotWorkerInfo.targetBundleID)) is not running."
  )
  addCheck(
    "ax_webarea",
    health.probe.webAreaReached ? "ok" : "warn",
    health.probe.webAreaReached
      ? "AXWebArea reached (\(health.probe.webAreaURL ?? "unknown-url")), mode=\(health.probe.mode?.rawValue ?? "unknown"), messages=\(health.probe.visibleMessagesCount)."
      : (health.probe.blockerReason ?? health.probe.blockerCode ?? "AXWebArea not reached.")
  )
  addCheck(
    "queue_db",
    journalMode == "wal" ? "ok" : "warn",
    "path=\(service.paths.queueSQLite.path), journal=\(journalMode), active=\(health.activeCount), unconfirmed=\(health.unconfirmedCount)."
  )
  addCheck(
    "quota",
    (health.quota.exhausted || health.quota.upgradeRequired) ? "warn" : "ok",
    (health.quota.exhausted || health.quota.upgradeRequired)
      ? "Quota wall detected: \(health.quota.bannerText ?? "exhausted") (reset=\(health.quota.resetAtRaw ?? "unknown"), available=\(health.availableModels.joined(separator: ",")), locked=\(health.lockedModels.joined(separator: ",")))."
      : "No quota wall banner detected (active_model=\(health.quota.activeModel ?? "unknown"))."
  )
  addCheck(
    "daemon",
    daemonOnline ? "ok" : "info",
    daemonOnline
      ? "Background DotWorker daemon holds worker.lock."
      : "Background DotWorker daemon not running (MCP server can run an embedded scheduler or start `DotWorker daemon`)."
  )

  let healthObj = try DotJSON.encodeObject(health)
  return [
    "version": DotWorkerInfo.version,
    "macos_version": osVersion,
    "arch": arch,
    "target_bundle_id": DotWorkerInfo.targetBundleID,
    "target_app_path": DotWorkerInfo.targetAppPath,
    "target_app_exists": fm.fileExists(atPath: DotWorkerInfo.targetAppPath),
    "accessibility_trusted": trusted,
    "chatgpt_running": !apps.isEmpty,
    "chatgpt_pids": apps.map { Int($0.processIdentifier) },
    "data_dir": service.paths.dataDir.path,
    "queue_sqlite": service.paths.queueSQLite.path,
    "journal_mode": journalMode,
    "wal_mode": journalMode == "wal",
    "daemon_online": daemonOnline,
    "health": healthObj,
    "checks": checks,
  ]
}

// MARK: - Daemon Runner

private final class DaemonShutdownFlag {
  static let semaphore = DispatchSemaphore(value: 0)
}

private func runDaemon(service: DotWorkerService, pollSec: Double) throws -> Int32 {
  guard service.scheduler.acquireDaemonLock() else {
    throw DotProblem(
      "daemon_already_running",
      message: "Another DotWorker daemon already holds \(service.paths.workerLock.path)."
    )
  }
  defer { service.scheduler.releaseDaemonLock() }

  let recovered = try service.scheduler.bootstrap()
  let daemonScheduler = DotScheduler(
    store: service.store,
    driver: service.driver,
    paths: service.paths,
    settings: service.settings,
    probeWhenIdle: true
  )

  signal(SIGINT, SIG_IGN)
  signal(SIGTERM, SIG_IGN)

  let sigQueue = DispatchQueue(label: "DotWorker.signals")
  let sigintSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: sigQueue)
  let sigtermSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: sigQueue)
  sigintSrc.setEventHandler { DaemonShutdownFlag.semaphore.signal() }
  sigtermSrc.setEventHandler { DaemonShutdownFlag.semaphore.signal() }
  sigintSrc.resume()
  sigtermSrc.resume()

  let startupInfo: [String: Any] = [
    "event": "daemon_started",
    "version": DotWorkerInfo.version,
    "pid": Int(ProcessInfo.processInfo.processIdentifier),
    "data_dir": service.paths.dataDir.path,
    "poll_sec": pollSec,
    "interrupted_marked_unconfirmed": recovered,
  ]
  if let line = try? DotJSON.format(startupInfo, pretty: false) {
    fputs("\(line)\n", stderr)
    fflush(stderr)
  }

  daemonScheduler.start(pollIntervalSec: pollSec)
  DaemonShutdownFlag.semaphore.wait()
  daemonScheduler.stop()
  sigintSrc.cancel()
  sigtermSrc.cancel()
  return 0
}

// MARK: - Main CLI Dispatch

private func runCLI(_ rawArgs: [String]) throws -> Int32 {
  var dataDirOverride: String?
  var filteredArgs: [String] = []
  var idx = 0
  while idx < rawArgs.count {
    let arg = rawArgs[idx]
    if arg == "--data-dir" {
      dataDirOverride = try nextFlagValue(rawArgs, index: &idx, flag: arg)
    } else if arg.hasPrefix("--data-dir=") {
      dataDirOverride = String(arg.dropFirst("--data-dir=".count))
    } else {
      filteredArgs.append(arg)
    }
    idx += 1
  }

  guard let cmd = filteredArgs.first else {
    printHelp()
    return 0
  }

  switch cmd {
  case "--help", "-h", "help":
    printHelp()
    return 0
  case "--version", "-v", "version":
    print(DotWorkerInfo.version)
    return 0
  default:
    break
  }

  let paths: DotWorkerPaths
  if let dataDirOverride, !dataDirOverride.isEmpty {
    let expanded = (dataDirOverride as NSString).expandingTildeInPath
    paths = DotWorkerPaths(dataDir: URL(fileURLWithPath: expanded, isDirectory: true))
  } else {
    paths = .current
  }

  let rest = Array(filteredArgs.dropFirst())
  let binaryName = URL(fileURLWithPath: CommandLine.arguments.first ?? "DotWorker").lastPathComponent

  // `watch` MUST stay pure zero-token SQLite WAL (never instantiates or calls DotAXEngine).
  if cmd == "watch" {
    var jobIDs: [String] = []
    var allActive = false
    var pollSec = 0.5
    var maxWaitSec = 0.0
    var pretty = false
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--all-active":
        allActive = true
      case "--poll":
        guard let v = Double(try nextFlagValue(rest, index: &i, flag: a)), v > 0 else {
          throw CLIUsageError("Invalid --poll value")
        }
        pollSec = v
      case "--max-wait":
        guard let v = Double(try nextFlagValue(rest, index: &i, flag: a)), v >= 0 else {
          throw CLIUsageError("Invalid --max-wait value")
        }
        maxWaitSec = v
      case "--json":
        pretty = false
      case "--pretty":
        pretty = true
      default:
        if a.hasPrefix("--") {
          throw CLIUsageError("Unknown option for watch: \(a)")
        }
        jobIDs.append(a)
      }
      i += 1
    }
    let watcher = try WatchCommand(paths: paths, binaryName: binaryName)
    let result = try watcher.watch(
      jobIDs: jobIDs,
      allActive: allActive,
      pollSec: pollSec,
      maxWaitSec: maxWaitSec
    )
    try printJSON(result, pretty: pretty)
    return 0
  }

  let driver = DotAXEngine()
  let service = try DotWorkerService(driver: driver, paths: paths, binaryName: binaryName)

  switch cmd {
  case "mcp":
    // Strictly zero non-JSON-RPC bytes on stdout.
    var embeddedStarted = false
    let disableEmbedded =
      ProcessInfo.processInfo.environment["DOT_WORKER_NO_EMBEDDED_SCHEDULER"] == "1"
    if !disableEmbedded && service.scheduler.acquireDaemonLock() {
      _ = try? service.scheduler.bootstrap()
      service.scheduler.start(pollIntervalSec: 1.0)
      embeddedStarted = true
    }
    defer {
      if embeddedStarted {
        service.scheduler.stop()
        service.scheduler.releaseDaemonLock()
      }
    }
    let server = DotMCPServer(service: service)
    server.run()
    return 0

  case "daemon":
    var pollSec = 1.0
    var i = 0
    while i < rest.count {
      let a = rest[i]
      if a == "--poll" {
        guard let v = Double(try nextFlagValue(rest, index: &i, flag: a)), v > 0 else {
          throw CLIUsageError("Invalid --poll value")
        }
        pollSec = v
      } else {
        throw CLIUsageError("Unknown option for daemon: \(a)")
      }
      i += 1
    }
    return try runDaemon(service: service, pollSec: pollSec)

  case "health":
    var windowHint: String?
    var pidHint: Int32?
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--window": windowHint = try nextFlagValue(rest, index: &i, flag: a)
      case "--pid":
        guard let v = Int32(try nextFlagValue(rest, index: &i, flag: a)) else {
          throw CLIUsageError("Invalid --pid value")
        }
        pidHint = v
      case "--json", "--compact": pretty = false
      default: throw CLIUsageError("Unknown option for health: \(a)")
      }
      i += 1
    }
    try printJSON(try service.healthCheck(windowTitleHint: windowHint, pidHint: pidHint), pretty: pretty)
    return 0

  case "doctor":
    var windowHint: String?
    var pidHint: Int32?
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--window": windowHint = try nextFlagValue(rest, index: &i, flag: a)
      case "--pid":
        guard let v = Int32(try nextFlagValue(rest, index: &i, flag: a)) else {
          throw CLIUsageError("Invalid --pid value")
        }
        pidHint = v
      case "--json", "--compact": pretty = false
      default: throw CLIUsageError("Unknown option for doctor: \(a)")
      }
      i += 1
    }
    try printDictJSON(
      try runDoctor(service: service, windowTitleHint: windowHint, pidHint: pidHint),
      pretty: pretty
    )
    return 0

  case "probe":
    var windowHint: String?
    var pidHint: Int32?
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--window": windowHint = try nextFlagValue(rest, index: &i, flag: a)
      case "--pid":
        guard let v = Int32(try nextFlagValue(rest, index: &i, flag: a)) else {
          throw CLIUsageError("Invalid --pid value")
        }
        pidHint = v
      case "--json", "--compact": pretty = false
      default: throw CLIUsageError("Unknown option for probe: \(a)")
      }
      i += 1
    }
    try printJSON(try service.probe(windowTitleHint: windowHint, pidHint: pidHint), pretty: pretty)
    return 0

  case "submit":
    var promptArg: String?
    var mode = DotMode.dot
    var model: String?
    var project: String?
    var timeoutSec: Int?
    var requestID: String?
    var windowHint: String?
    var pidHint: Int32?
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--prompt": promptArg = try nextFlagValue(rest, index: &i, flag: a)
      case "--mode":
        let raw = try nextFlagValue(rest, index: &i, flag: a).lowercased()
        guard let parsed = DotMode(rawValue: raw) else {
          throw CLIUsageError("Invalid --mode '\(raw)' (use dot or chatgpt)")
        }
        mode = parsed
      case "--model": model = try nextFlagValue(rest, index: &i, flag: a)
      case "--project": project = try nextFlagValue(rest, index: &i, flag: a)
      case "--timeout", "--timeout-sec":
        guard let v = Int(try nextFlagValue(rest, index: &i, flag: a)) else {
          throw CLIUsageError("Invalid --timeout value")
        }
        timeoutSec = v
      case "--request-id": requestID = try nextFlagValue(rest, index: &i, flag: a)
      case "--window": windowHint = try nextFlagValue(rest, index: &i, flag: a)
      case "--pid":
        guard let v = Int32(try nextFlagValue(rest, index: &i, flag: a)) else {
          throw CLIUsageError("Invalid --pid value")
        }
        pidHint = v
      case "--json", "--compact": pretty = false
      default:
        throw CLIUsageError("Unknown option for submit: \(a)")
      }
      i += 1
    }
    let promptText = readPromptFromArgOrStdin(promptArg)
    let res = try service.submit(
      prompt: promptText,
      mode: mode,
      model: model,
      project: project,
      timeoutSec: timeoutSec,
      requestID: requestID,
      windowTitleHint: windowHint,
      pidHint: pidHint
    )
    try printJSON(res, pretty: pretty)
    return 0

  case "followup":
    var jobID: String?
    var promptArg: String?
    var timeoutSec: Int?
    var requestID: String?
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--prompt": promptArg = try nextFlagValue(rest, index: &i, flag: a)
      case "--timeout", "--timeout-sec":
        guard let v = Int(try nextFlagValue(rest, index: &i, flag: a)) else {
          throw CLIUsageError("Invalid --timeout value")
        }
        timeoutSec = v
      case "--request-id": requestID = try nextFlagValue(rest, index: &i, flag: a)
      case "--json", "--compact": pretty = false
      default:
        if a.hasPrefix("--") {
          throw CLIUsageError("Unknown option for followup: \(a)")
        }
        if jobID == nil {
          jobID = a
        } else {
          throw CLIUsageError("Unexpected argument for followup: \(a)")
        }
      }
      i += 1
    }
    guard let jobID else {
      throw CLIUsageError("Usage: DotWorker followup <job_id> [--timeout SEC] [--request-id ID] [--prompt TEXT]")
    }
    let promptText = readPromptFromArgOrStdin(promptArg)
    let res = try service.followup(
      jobID: jobID,
      prompt: promptText,
      timeoutSec: timeoutSec,
      requestID: requestID
    )
    try printJSON(res, pretty: pretty)
    return 0

  case "status":
    var jobID: String?
    var pretty = true
    for a in rest {
      if a == "--json" || a == "--compact" {
        pretty = false
      } else if a.hasPrefix("--") {
        throw CLIUsageError("Unknown option for status: \(a)")
      } else if jobID == nil {
        jobID = a
      } else {
        throw CLIUsageError("Unexpected argument for status: \(a)")
      }
    }
    guard let jobID else {
      throw CLIUsageError("Usage: DotWorker status <job_id>")
    }
    try printJSON(try service.status(jobID: jobID), pretty: pretty)
    return 0

  case "result":
    var jobID: String?
    var waitSec = 0
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--wait":
        guard let v = Int(try nextFlagValue(rest, index: &i, flag: a)) else {
          throw CLIUsageError("Invalid --wait value")
        }
        waitSec = v
      case "--json", "--compact":
        pretty = false
      default:
        if a.hasPrefix("--") {
          throw CLIUsageError("Unknown option for result: \(a)")
        }
        if jobID == nil {
          jobID = a
        } else {
          throw CLIUsageError("Unexpected argument for result: \(a)")
        }
      }
      i += 1
    }
    guard let jobID else {
      throw CLIUsageError("Usage: DotWorker result <job_id> [--wait SEC]")
    }
    try printJSON(try service.resultByID(jobID: jobID, waitSeconds: waitSec), pretty: pretty)
    return 0

  case "recover":
    var jobID: String?
    var allowSwitch = true
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--current-only":
        allowSwitch = false
      case "--allow-switch":
        allowSwitch = try parseBoolFlag(try nextFlagValue(rest, index: &i, flag: a), flag: a)
      case "--json", "--compact":
        pretty = false
      default:
        if a.hasPrefix("--") {
          throw CLIUsageError("Unknown option for recover: \(a)")
        }
        if jobID == nil {
          jobID = a
        } else {
          throw CLIUsageError("Unexpected argument for recover: \(a)")
        }
      }
      i += 1
    }
    guard let jobID else {
      throw CLIUsageError("Usage: DotWorker recover <job_id> [--current-only | --allow-switch true|false]")
    }
    try printJSON(try service.recoverAnswer(jobID: jobID, allowSwitch: allowSwitch), pretty: pretty)
    return 0

  case "cancel":
    var jobID: String?
    var force = false
    var pretty = true
    for a in rest {
      switch a {
      case "--force":
        force = true
      case "--json", "--compact":
        pretty = false
      default:
        if a.hasPrefix("--") {
          throw CLIUsageError("Unknown option for cancel: \(a)")
        }
        if jobID == nil {
          jobID = a
        } else {
          throw CLIUsageError("Unexpected argument for cancel: \(a)")
        }
      }
    }
    guard let jobID else {
      throw CLIUsageError("Usage: DotWorker cancel <job_id> [--force]")
    }
    try printJSON(try service.cancelJob(jobID: jobID, force: force), pretty: pretty)
    return 0

  case "usage":
    var refresh = false
    var windowHint: String?
    var pidHint: Int32?
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--refresh": refresh = true
      case "--window": windowHint = try nextFlagValue(rest, index: &i, flag: a)
      case "--pid":
        guard let v = Int32(try nextFlagValue(rest, index: &i, flag: a)) else {
          throw CLIUsageError("Invalid --pid value")
        }
        pidHint = v
      case "--json", "--compact": pretty = false
      default: throw CLIUsageError("Unknown option for usage: \(a)")
      }
      i += 1
    }
    try printJSON(
      try service.usageLimits(refresh: refresh, windowTitleHint: windowHint, pidHint: pidHint),
      pretty: pretty
    )
    return 0

  case "history":
    var limit = 20
    var stateFilter: JobState?
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--limit":
        guard let v = Int(try nextFlagValue(rest, index: &i, flag: a)), v >= 1 else {
          throw CLIUsageError("Invalid --limit value")
        }
        limit = v
      case "--state":
        let raw = try nextFlagValue(rest, index: &i, flag: a).lowercased()
        guard let parsed = JobState(rawValue: raw) else {
          throw CLIUsageError(
            "Invalid --state '\(raw)'. Choose one of: \(JobState.allCases.map(\.rawValue).joined(separator: ", "))."
          )
        }
        stateFilter = parsed
      case "--json", "--compact": pretty = false
      default: throw CLIUsageError("Unknown option for history: \(a)")
      }
      i += 1
    }
    try printJSON(try service.listJobs(limit: limit, state: stateFilter), pretty: pretty)
    return 0

  default:
    throw CLIUsageError("Unknown command '\(cmd)'. Run `DotWorker --help` for usage.")
  }
}

// MARK: - Process Entrypoint

umask(0o077)
do {
  let exitCode = try runCLI(Array(CommandLine.arguments.dropFirst()))
  exit(exitCode)
} catch let e as CLIUsageError {
  fputs("Usage error: \(e.message)\n", stderr)
  exit(2)
} catch let e as DotProblem {
  let errObj: [String: Any] = [
    "error_code": e.code,
    "error_message": e.message,
  ]
  if let formatted = try? DotJSON.format(errObj, pretty: false) {
    fputs("\(formatted)\n", stderr)
  } else {
    fputs("Error: \(e.description)\n", stderr)
  }
  exit(1)
} catch {
  fputs("Error: \(error.localizedDescription)\n", stderr)
  exit(1)
}
