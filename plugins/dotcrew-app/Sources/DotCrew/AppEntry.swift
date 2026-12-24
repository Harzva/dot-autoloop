import AppKit
import ApplicationServices
import Darwin
import DotCrewCore
import Foundation

// MARK: - CLI Usage Error

private struct CLIUsageError: Error {
  let message: String
  init(_ message: String) { self.message = message }
}

// MARK: - Client MCP Integration, CLI Install & Skill Sync

enum DotCrewClientIntegration {
  static let defaultInstalledExecutablePath = "/Applications/DotCrew.app/Contents/MacOS/DotCrew"
  static let codexStartMarker = "# >>> dotcrew-mcp >>>"
  static let codexEndMarker = "# <<< dotcrew-mcp <<<"

  static func effectiveHomeDirectory(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> URL {
    if let raw = environment["HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
      return URL(fileURLWithPath: raw, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser
  }

  static func resolvedExecutablePath() -> String {
    let fm = FileManager.default
    if Bundle.main.bundleURL.pathExtension == "app",
      let bundleExe = Bundle.main.executableURL?.path,
      fm.isExecutableFile(atPath: bundleExe)
    {
      return bundleExe
    }
    if let arg0 = CommandLine.arguments.first, !arg0.isEmpty {
      let current = URL(fileURLWithPath: arg0).resolvingSymlinksInPath().path
      if fm.isExecutableFile(atPath: current) {
        return current
      }
    }
    if fm.isExecutableFile(atPath: defaultInstalledExecutablePath) {
      return defaultInstalledExecutablePath
    }
    return defaultInstalledExecutablePath
  }

  static func bundledSkillURL() -> URL? {
    let fm = FileManager.default
    if let url = Bundle.main.url(forResource: "SKILL", withExtension: "md"),
      fm.fileExists(atPath: url.path)
    {
      return url
    }
    let exeDir = URL(fileURLWithPath: resolvedExecutablePath()).deletingLastPathComponent()
    let candidates: [URL] = [
      exeDir.appendingPathComponent("../Resources/SKILL.md").standardizedFileURL,
      exeDir.appendingPathComponent("SKILL.md").standardizedFileURL,
      URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("SKILL.md"),
      URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("plugins/dotcrew-app/SKILL.md"),
    ]
    for candidate in candidates where fm.fileExists(atPath: candidate.path) {
      return candidate
    }
    return nil
  }

  static func installCLISymlink(targetDir: URL? = nil) throws -> (linkPath: String, targetPath: String) {
    let fm = FileManager.default
    let dir =
      targetDir
      ?? effectiveHomeDirectory().appendingPathComponent(".local/bin", isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let link = dir.appendingPathComponent(DotCrewInfo.cliName)
    let exePath = resolvedExecutablePath()
    if fm.fileExists(atPath: link.path) || (try? fm.attributesOfItem(atPath: link.path)) != nil {
      try fm.removeItem(at: link)
    }
    try fm.createSymbolicLink(atPath: link.path, withDestinationPath: exePath)
    return (link.path, exePath)
  }

  static func syncSharedSkill(customTargets: [String] = []) throws -> [String] {
    guard let src = bundledSkillURL() else {
      throw DotProblem(
        "skill_not_found",
        message: "Bundled SKILL.md not found inside DotCrew.app or current project directory."
      )
    }
    let fm = FileManager.default
    let home = effectiveHomeDirectory()
    let content = try Data(contentsOf: src)
    var synced: [String] = []
    var seen: Set<String> = []

    if !customTargets.isEmpty {
      for raw in customTargets {
        let expanded = (raw as NSString).expandingTildeInPath
        let root = URL(fileURLWithPath: expanded, isDirectory: true)
        let destDir = root.appendingPathComponent(DotCrewInfo.cliName, isDirectory: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        let destFile = destDir.appendingPathComponent("SKILL.md")
        try content.write(to: destFile, options: .atomic)
        if seen.insert(destFile.path).inserted {
          synced.append(destFile.path)
        }
      }
      return synced
    }

    let targets = [
      home.appendingPathComponent(".gemini/config/skills"),
      home.appendingPathComponent(".codex/skills"),
      home.appendingPathComponent(".claude/skills"),
      home.appendingPathComponent(".cursor/skills"),
      home.appendingPathComponent(".windsurf/skills"),
      home.appendingPathComponent(".opencode/skills"),
      home.appendingPathComponent(".openclaw/skills"),
      home.appendingPathComponent(".agents/skills"),
      home.appendingPathComponent(".pi/agent/skills"),
    ]
    for root in targets {
      let parent = root.deletingLastPathComponent()
      var isDir: ObjCBool = false
      guard fm.fileExists(atPath: parent.path, isDirectory: &isDir), isDir.boolValue else {
        continue
      }
      let destDir = root.appendingPathComponent(DotCrewInfo.cliName, isDirectory: true)
      try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
      let destFile = destDir.appendingPathComponent("SKILL.md")
      try content.write(to: destFile, options: .atomic)
      if seen.insert(destFile.path).inserted {
        synced.append(destFile.path)
      }
    }
    return synced
  }

  // MARK: - Atomic Safe Config Management (`0600` backup + lock + read-back)

  private static func withConnectLock<T>(in dataDir: URL, _ body: () throws -> T) throws -> T {
    let fm = FileManager.default
    try fm.createDirectory(
      at: dataDir,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
    let lockPath = dataDir.appendingPathComponent("connect.lock").path
    let fd = Darwin.open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard fd >= 0 else {
      throw DotProblem("connect_lock_failed", message: "Unable to open connect lock file.")
    }
    defer {
      flock(fd, LOCK_UN)
      close(fd)
    }
    let deadline = ProcessInfo.processInfo.systemUptime + 5.0
    while flock(fd, LOCK_EX | LOCK_NB) != 0 {
      if ProcessInfo.processInfo.systemUptime >= deadline {
        throw DotProblem("connect_lock_timeout", message: "Another connect operation is in progress.")
      }
      Thread.sleep(forTimeInterval: 0.05)
    }
    return try body()
  }

  private static func backupFile0600(_ url: URL) throws -> String? {
    let fm = FileManager.default
    guard fm.fileExists(atPath: url.path) else { return nil }
    let ms = Int64(Date().timeIntervalSince1970 * 1000.0)
    var candidate = URL(fileURLWithPath: "\(url.path).bak.\(ms)")
    var suffix = 1
    while fm.fileExists(atPath: candidate.path) {
      candidate = URL(fileURLWithPath: "\(url.path).bak.\(ms)-\(suffix)")
      suffix += 1
    }
    let data = try Data(contentsOf: url)
    try data.write(to: candidate, options: .atomic)
    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: candidate.path)
    return candidate.path
  }

  private static func loadOrEmptyJSONObject(_ url: URL) throws -> [String: Any] {
    let fm = FileManager.default
    guard fm.fileExists(atPath: url.path) else { return [:] }
    let data = try Data(contentsOf: url)
    guard !data.isEmpty else { return [:] }
    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw DotProblem("invalid_config_json", message: "Config file \(url.path) is not a JSON object.")
    }
    return obj
  }

  private static func atomicWriteJSON(_ dict: [String: Any], to url: URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var data = try JSONSerialization.data(
      withJSONObject: dict,
      options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    )
    data.append(0x0A)
    try data.write(to: url, options: .atomic)
    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  private static func canonicalJSONBytes(_ value: Any) -> Data? {
    try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
  }

  private static func writeJSONServerEntry(
    clientName: String,
    cfgURL: URL,
    sectionKey: String,
    serverKey: String,
    entry: [String: Any],
    remove: Bool,
    dataDir: URL
  ) throws -> [String: Any] {
    try withConnectLock(in: dataDir) {
      var doc = try loadOrEmptyJSONObject(cfgURL)
      var section = (doc[sectionKey] as? [String: Any]) ?? [:]
      let backup = try backupFile0600(cfgURL)

      if remove {
        let existed = section.removeValue(forKey: serverKey) != nil
        doc[sectionKey] = section
        if existed {
          try atomicWriteJSON(doc, to: cfgURL)
          let readBack = try loadOrEmptyJSONObject(cfgURL)
          let rbSection = (readBack[sectionKey] as? [String: Any]) ?? [:]
          guard rbSection[serverKey] == nil else {
            throw DotProblem(
              "config_verify_failed",
              message: "Read-back verification failed after removing \(serverKey)."
            )
          }
        }
        return [
          "client": clientName,
          "config_path": cfgURL.path,
          "removed": existed,
          "verified": true,
          "backup_path": backup ?? NSNull(),
        ]
      }

      section[serverKey] = entry
      doc[sectionKey] = section
      try atomicWriteJSON(doc, to: cfgURL)

      let readBack = try loadOrEmptyJSONObject(cfgURL)
      guard let rbSection = readBack[sectionKey] as? [String: Any],
        let rbEntry = rbSection[serverKey],
        canonicalJSONBytes(rbEntry) == canonicalJSONBytes(entry)
      else {
        throw DotProblem(
          "config_verify_failed",
          message: "Read-back verification failed for \(cfgURL.path)."
        )
      }

      return [
        "client": clientName,
        "config_path": cfgURL.path,
        "written": true,
        "verified": true,
        "backup_path": backup ?? NSNull(),
      ]
    }
  }

  private static func extractManagedTOMLBlock(from text: String) -> String? {
    guard let startRange = text.range(of: codexStartMarker),
      let endRange = text.range(of: codexEndMarker, range: startRange.upperBound..<text.endIndex)
    else { return nil }
    return String(text[startRange.lowerBound..<endRange.upperBound])
  }

  private static func stripManagedTOMLBlock(from text: String) -> String {
    guard let startRange = text.range(of: codexStartMarker),
      let endRange = text.range(of: codexEndMarker, range: startRange.upperBound..<text.endIndex)
    else { return text }
    var out = text
    let removalEnd =
      (endRange.upperBound < out.endIndex && out[endRange.upperBound] == "\n")
      ? out.index(after: endRange.upperBound)
      : endRange.upperBound
    out.removeSubrange(startRange.lowerBound..<removalEnd)
    return out
  }

  static func copyableConfigText(
    for rawClient: String,
    executablePath: String = resolvedExecutablePath()
  ) -> String {
    let client = rawClient.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch client {
    case "agy", "antigravity":
      let snippet: [String: Any] = [
        "mcpServers": [
          "dotcrew": [
            "command": executablePath,
            "args": ["mcp"],
          ]
        ]
      ]
      return (try? DotJSON.format(snippet, pretty: true)) ?? ""
    case "cursor":
      let snippet: [String: Any] = [
        "mcpServers": [
          "dotcrew": [
            "command": executablePath,
            "args": ["mcp"],
          ]
        ]
      ]
      return (try? DotJSON.format(snippet, pretty: true)) ?? ""
    case "claude", "claude-code":
      return "claude mcp add --transport stdio dotcrew -- \"\(executablePath)\" mcp"
    case "codex":
      let escapedExe = executablePath
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
      return """
        \(codexStartMarker)
        [mcp_servers.dotcrew]
        command = "\(escapedExe)"
        args = ["mcp"]
        \(codexEndMarker)
        """
    default:
      return ""
    }
  }

  static func connect(
    client rawClient: String,
    write: Bool = false,
    remove: Bool = false,
    executablePath: String = resolvedExecutablePath(),
    homeDir: URL = effectiveHomeDirectory(),
    dataDir: URL = DotCrewPaths.current.dataDir
  ) throws -> [String: Any] {
    let client = rawClient.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !write || !remove else {
      throw CLIUsageError("Choose either --write or --remove, not both.")
    }

    switch client {
    case "status":
      let fm = FileManager.default
      let agyURL = homeDir.appendingPathComponent(".gemini/config/mcp_config.json")
      let cursorURL = homeDir.appendingPathComponent(".cursor/mcp.json")
      let claudeURL = homeDir.appendingPathComponent(".claude.json")
      let codexURL = homeDir.appendingPathComponent(".codex/config.toml")

      func jsonConfigured(_ url: URL) -> Bool {
        guard let doc = try? loadOrEmptyJSONObject(url),
          let servers = doc["mcpServers"] as? [String: Any]
        else { return false }
        return servers["dotcrew"] != nil
      }

      let codexText = (try? String(contentsOf: codexURL, encoding: .utf8)) ?? ""
      let codexConfigured =
        extractManagedTOMLBlock(from: codexText) != nil
        || codexText.contains("[mcp_servers.dotcrew]")

      return [
        "executable": executablePath,
        "clients": [
          ["client": "agy", "config_path": agyURL.path, "exists": fm.fileExists(atPath: agyURL.path), "configured": jsonConfigured(agyURL)],
          ["client": "codex", "config_path": codexURL.path, "exists": fm.fileExists(atPath: codexURL.path), "configured": codexConfigured],
          ["client": "claude", "config_path": claudeURL.path, "exists": fm.fileExists(atPath: claudeURL.path), "configured": jsonConfigured(claudeURL)],
          ["client": "cursor", "config_path": cursorURL.path, "exists": fm.fileExists(atPath: cursorURL.path), "configured": jsonConfigured(cursorURL)],
        ],
      ]

    case "agy", "antigravity":
      let cfgURL = homeDir.appendingPathComponent(".gemini/config/mcp_config.json")
      let entry: [String: Any] = ["command": executablePath, "args": ["mcp"]]
      if !write && !remove {
        return [
          "client": "agy",
          "config_path": cfgURL.path,
          "cli_command": "agy mcp add dotcrew \"\(executablePath)\" mcp",
          "snippet": ["mcpServers": ["dotcrew": entry]],
          "written": false,
        ]
      }
      return try writeJSONServerEntry(
        clientName: "agy",
        cfgURL: cfgURL,
        sectionKey: "mcpServers",
        serverKey: "dotcrew",
        entry: entry,
        remove: remove,
        dataDir: dataDir
      )

    case "cursor":
      let cfgURL = homeDir.appendingPathComponent(".cursor/mcp.json")
      let entry: [String: Any] = ["command": executablePath, "args": ["mcp"]]
      if !write && !remove {
        return [
          "client": "cursor",
          "config_path": cfgURL.path,
          "snippet": ["mcpServers": ["dotcrew": entry]],
          "written": false,
        ]
      }
      return try writeJSONServerEntry(
        clientName: "cursor",
        cfgURL: cfgURL,
        sectionKey: "mcpServers",
        serverKey: "dotcrew",
        entry: entry,
        remove: remove,
        dataDir: dataDir
      )

    case "claude", "claude-code":
      let cfgURL = homeDir.appendingPathComponent(".claude.json")
      let entry: [String: Any] = ["type": "stdio", "command": executablePath, "args": ["mcp"]]
      let cliCmd = "claude mcp add --transport stdio dotcrew -- \"\(executablePath)\" mcp"
      if !write && !remove {
        return [
          "client": "claude",
          "config_path": cfgURL.path,
          "cli_command": cliCmd,
          "snippet": ["mcpServers": ["dotcrew": entry]],
          "written": false,
        ]
      }
      return try writeJSONServerEntry(
        clientName: "claude",
        cfgURL: cfgURL,
        sectionKey: "mcpServers",
        serverKey: "dotcrew",
        entry: entry,
        remove: remove,
        dataDir: dataDir
      )

    case "codex":
      let cfgURL = homeDir.appendingPathComponent(".codex/config.toml")
      let block = copyableConfigText(for: "codex", executablePath: executablePath)
      let cliCmd = "codex mcp add dotcrew -- \"\(executablePath)\" mcp"
      if !write && !remove {
        return [
          "client": "codex",
          "config_path": cfgURL.path,
          "cli_command": cliCmd,
          "toml_block": block,
          "written": false,
        ]
      }
      return try withConnectLock(in: dataDir) {
        let fm = FileManager.default
        let existing = (try? String(contentsOf: cfgURL, encoding: .utf8)) ?? ""
        let backup = try backupFile0600(cfgURL)
        let stripped = stripManagedTOMLBlock(from: existing)

        if remove {
          let changed = stripped != existing
          if changed {
            try Data(stripped.utf8).write(to: cfgURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cfgURL.path)
            let readBack = (try? String(contentsOf: cfgURL, encoding: .utf8)) ?? ""
            guard extractManagedTOMLBlock(from: readBack) == nil else {
              throw DotProblem(
                "config_verify_failed",
                message: "Read-back verification failed after removing Codex block."
              )
            }
          }
          return [
            "client": "codex",
            "config_path": cfgURL.path,
            "removed": changed,
            "verified": true,
            "backup_path": backup ?? NSNull(),
          ]
        }

        try fm.createDirectory(at: cfgURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var updated = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        if !updated.isEmpty { updated += "\n\n" }
        updated += block + "\n"
        try Data(updated.utf8).write(to: cfgURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cfgURL.path)

        let readBack = (try? String(contentsOf: cfgURL, encoding: .utf8)) ?? ""
        guard extractManagedTOMLBlock(from: readBack) == block else {
          throw DotProblem(
            "config_verify_failed",
            message: "Read-back verification failed for \(cfgURL.path)."
          )
        }

        return [
          "client": "codex",
          "config_path": cfgURL.path,
          "written": true,
          "verified": true,
          "backup_path": backup ?? NSNull(),
        ]
      }

    default:
      throw CLIUsageError(
        "Unknown client '\(rawClient)'. Choose one of: agy, codex, claude, cursor, status."
      )
    }
  }
}

// MARK: - LaunchAgent Autostart Manager (`io.github.harzva.dotcrew.web`)

enum DotCrewLaunchAgent {
  static var label: String { DotCrewInfo.launchAgentLabel }

  static func plistURL(
    homeDir: URL = DotCrewClientIntegration.effectiveHomeDirectory()
  ) -> URL {
    homeDir
      .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
      .appendingPathComponent("\(label).plist")
  }

  static func defaultLogPath(
    homeDir: URL = DotCrewClientIntegration.effectiveHomeDirectory()
  ) -> String {
    DotCrewPaths.defaultDataDir(environment: [:], homeDirectory: homeDir)
      .appendingPathComponent("web-launchd.log").path
  }

  private static func escapeXML(_ value: String) -> String {
    value
      .replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
      .replacingOccurrences(of: "\"", with: "&quot;")
      .replacingOccurrences(of: "'", with: "&apos;")
  }

  static func renderPlistXML(
    executablePath: String = DotCrewClientIntegration.resolvedExecutablePath(),
    port: UInt16 = DotCrewInfo.defaultWebPort,
    reportPath: String? = nil,
    logPath: String? = nil
  ) -> String {
    let resolvedLog =
      (logPath?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
      ?? defaultLogPath()
    var programArgs: [String] = [
      executablePath,
      "web",
      "--port",
      "\(port)",
    ]
    if let rp = reportPath?.trimmingCharacters(in: .whitespacesAndNewlines), !rp.isEmpty {
      programArgs.append(contentsOf: ["--report", rp])
    }
    let argsXML = programArgs.map { "    <string>\(escapeXML($0))</string>" }.joined(separator: "\n")
    return """
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key>
        <string>\(escapeXML(label))</string>
        <key>ProgramArguments</key>
        <array>
      \(argsXML)
        </array>
        <key>RunAtLoad</key>
        <true/>
        <key>KeepAlive</key>
        <true/>
        <key>ProcessType</key>
        <string>Interactive</string>
        <key>StandardOutPath</key>
        <string>\(escapeXML(resolvedLog))</string>
        <key>StandardErrorPath</key>
        <string>\(escapeXML(resolvedLog))</string>
      </dict>
      </plist>
      """
  }

  private static func guiDomain() -> String {
    "gui/\(getuid())"
  }

  @discardableResult
  private static func runLaunchctl(_ arguments: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    proc.arguments = arguments
    let outPipe = Pipe()
    let errPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = errPipe
    do {
      try proc.run()
      proc.waitUntilExit()
      let out = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      let err = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      return (proc.terminationStatus, out, err)
    } catch {
      return (127, "", error.localizedDescription)
    }
  }

  private static func isRealUserLaunchAgentPlist(_ url: URL) -> Bool {
    let realPlist = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/LaunchAgents/\(label).plist")
      .standardizedFileURL.path
    return url.standardizedFileURL.path == realPlist
  }

  private static func isLoadedInLaunchd() -> Bool {
    runLaunchctl(["print", "\(guiDomain())/\(label)"]).exitCode == 0
  }

  private static func readConfiguredPort(from plist: URL) -> UInt16 {
    guard let data = try? Data(contentsOf: plist),
      let obj = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
      let args = obj["ProgramArguments"] as? [String]
    else {
      return DotCrewInfo.defaultWebPort
    }
    if let idx = args.firstIndex(of: "--port"), idx + 1 < args.count,
      let parsed = UInt16(args[idx + 1]), parsed > 0
    {
      return parsed
    }
    return DotCrewInfo.defaultWebPort
  }

  static func status(
    homeDir: URL = DotCrewClientIntegration.effectiveHomeDirectory(),
    plistPath: URL? = nil
  ) -> [String: Any] {
    let plist = plistPath ?? plistURL(homeDir: homeDir)
    let installed = FileManager.default.fileExists(atPath: plist.path)
    let port = installed ? readConfiguredPort(from: plist) : DotCrewInfo.defaultWebPort
    let loaded = isRealUserLaunchAgentPlist(plist) ? isLoadedInLaunchd() : false
    return [
      "installed": installed,
      "loaded": loaded,
      "label": label,
      "plist_path": plist.path,
      "port": Int(port),
      "url": "http://127.0.0.1:\(port)/",
    ]
  }

  @discardableResult
  static func enable(
    executablePath: String = DotCrewClientIntegration.resolvedExecutablePath(),
    port: UInt16 = DotCrewInfo.defaultWebPort,
    reportPath: String? = nil,
    homeDir: URL = DotCrewClientIntegration.effectiveHomeDirectory(),
    plistPath: URL? = nil
  ) throws -> [String: Any] {
    let fm = FileManager.default
    let plist = plistPath ?? plistURL(homeDir: homeDir)
    let logPath = defaultLogPath(homeDir: homeDir)
    try fm.createDirectory(
      at: plist.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try fm.createDirectory(
      at: URL(fileURLWithPath: logPath).deletingLastPathComponent(),
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )

    let xml = renderPlistXML(
      executablePath: executablePath,
      port: port,
      reportPath: reportPath,
      logPath: logPath
    )
    var bytes = Data(xml.utf8)
    bytes.append(0x0A)
    try bytes.write(to: plist, options: .atomic)
    try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: plist.path)

    let target = "\(guiDomain())/\(label)"
    _ = runLaunchctl(["bootout", target])
    let boot = runLaunchctl(["bootstrap", guiDomain(), plist.path])
    if boot.exitCode != 0 {
      let detail = boot.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
      throw DotProblem(
        "launchctl_bootstrap_failed",
        message: "Failed to bootstrap LaunchAgent \(label): \(detail.isEmpty ? "exit \(boot.exitCode)" : detail)"
      )
    }

    let loaded = isLoadedInLaunchd()
    return [
      "enabled": true,
      "installed": true,
      "loaded": loaded,
      "label": label,
      "plist_path": plist.path,
      "port": Int(port),
      "url": "http://127.0.0.1:\(port)/",
    ]
  }

  @discardableResult
  static func disable(
    homeDir: URL = DotCrewClientIntegration.effectiveHomeDirectory(),
    plistPath: URL? = nil
  ) throws -> [String: Any] {
    let fm = FileManager.default
    let plist = plistPath ?? plistURL(homeDir: homeDir)
    let target = "\(guiDomain())/\(label)"
    _ = runLaunchctl(["bootout", target])
    if fm.fileExists(atPath: plist.path) {
      try fm.removeItem(at: plist)
    }
    let loaded = isRealUserLaunchAgentPlist(plist) ? isLoadedInLaunchd() : false
    return [
      "enabled": false,
      "installed": false,
      "loaded": loaded,
      "label": label,
      "plist_path": plist.path,
    ]
  }
}

// MARK: - Lightweight Release Self-Check (`--check`)

private struct SelfCheckMockDriver: DotAXDriving {
  func readOnlyProbe(windowTitleHint: String?, pidHint: Int32?) throws -> DotProbeSnapshot {
    DotProbeSnapshot(
      appRunning: true,
      accessibilityTrusted: true,
      pid: 1,
      windowTitle: "DotCrew Smoke",
      webAreaReached: true,
      webAreaURL: "app://-/index.html",
      mode: .dot,
      hasSidebar: true,
      hasComposer: true,
      canDrive: true
    )
  }

  func readQuotaSnapshot(windowTitleHint: String?, pidHint: Int32?) throws -> QuotaSnapshot {
    QuotaSnapshot(activeModel: "gpt-5.4")
  }

  func sendPrompt(request: JobRequest, onCommitPoint: () throws -> Void) throws -> DotSendResult {
    try onCommitPoint()
    return DotSendResult(conversation: "smoke-conv", actualModel: "gpt-5.4")
  }

  func extractLatestReply(
    conversation: String?,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotReplySnapshot {
    DotReplySnapshot(conversation: conversation, isGenerating: false, text: "ok", messageCount: 1)
  }

  func recoverReadOnly(
    conversation: String?,
    prompt: String,
    allowSwitch: Bool,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotRecoveryResult {
    DotRecoveryResult(found: false, reason: "smoke")
  }

  func stopGeneration(
    conversation: String?,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotReplySnapshot {
    DotReplySnapshot(conversation: conversation, isGenerating: false)
  }
}

private func runLightweightSelfCheck() throws -> String {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent(
    "dotcrew-self-check-\(UUID().uuidString)",
    isDirectory: true
  )
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: root) }

  // 1. Legacy migration check
  let legacyDir = root.appendingPathComponent("Dot Worker", isDirectory: true)
  let targetDir = root.appendingPathComponent("DotCrew", isDirectory: true)
  try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
  try Data("ok".utf8).write(to: legacyDir.appendingPathComponent("marker.txt"))
  let migrated = DotCrewPaths.migrateLegacyStorageIfNeeded(legacyDir: legacyDir, targetDir: targetDir)
  try dotRequire(
    migrated && fm.fileExists(atPath: targetDir.appendingPathComponent("marker.txt").path),
    "self_check_legacy_migration_failed"
  )

  // 2. Settings + WAL QueueStore check
  let paths = DotCrewPaths(dataDir: targetDir)
  var settings = DotCrewSettings.default
  settings.reportPath = root.appendingPathComponent("sample-report.json").path
  try settings.save(to: paths.settingsJSON)
  let reloaded = DotCrewSettings.load(from: paths.settingsJSON)
  try dotRequire(reloaded.reportPath == settings.reportPath, "self_check_settings_roundtrip_failed")

  let store = try QueueStore(paths: paths)
  let journalMode = try store.currentJournalMode()
  try dotRequire(journalMode == "wal", "self_check_wal_required", message: "Got journal_mode=\(journalMode)")

  // 3. CadenceAuditEngine check (synthetic sample report.json)
  let sampleReportJSON = """
    {
      "aaai": {
        "minutes": 240,
        "medianGap": 120,
        "pairs": 2,
        "checkpoints": [
          "2026-12-10T02:00:00+08:00",
          "2026-12-10T08:00:00+08:00",
          "2026-12-10T10:00:00+08:00"
        ]
      }
    }
    """
  let sampleReportURL = root.appendingPathComponent("sample-report.json")
  try Data(sampleReportJSON.utf8).write(to: sampleReportURL)

  let audit = CadenceAuditEngine.audit(
    store: store,
    settings: reloaded,
    reportPath: sampleReportURL.path,
    requestedSource: .reportJSON,
    daysWindow: 15,
    autoDiscoverReport: false
  )
  try dotRequire(
    audit.source == .reportJSON
      && audit.clockMatrices.first(where: { $0.projectID == "aaai" })?.totalRounds == 3
      && audit.clockMatrices.first(where: { $0.projectID == "aaai" })?.nightRounds == 1,
    "self_check_cadence_engine_failed"
  )

  // 4. MCPServer tools (>=11) + SEP-1865 resource (`ui://dotcrew/panel.html`)
  let service = DotCrewService(
    store: store,
    driver: SelfCheckMockDriver(),
    paths: paths,
    settings: reloaded,
    binaryName: DotCrewInfo.cliName
  )
  let server = DotCrewMCPServer(service: service)

  let initResp = server.handleRequest(id: 1, method: "initialize", params: [:])
  let initResult = initResp["result"] as? [String: Any]
  let serverInfo = initResult?["serverInfo"] as? [String: Any]
  try dotRequire(serverInfo?["name"] as? String == "dotcrew", "self_check_mcp_server_info_failed")

  let toolsResp = server.handleRequest(id: 2, method: "tools/list", params: [:])
  let tools = (toolsResp["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
  let toolNames = Set(tools.compactMap { $0["name"] as? String })
  try dotRequire(
    tools.count >= 12
      && toolNames.contains("open_dotcrew_panel")
      && toolNames.contains("cadence_audit")
      && toolNames.contains("dotcrew_ui_action")
      && toolNames.contains("health_check")
      && toolNames.contains("submit")
      && toolNames.contains("recover_answer"),
    "self_check_mcp_tools_failed",
    message: "Expected >=12 MCP tools, got \(tools.count)"
  )

  let resListResp = server.handleRequest(id: 3, method: "resources/list", params: [:])
  let resources = (resListResp["result"] as? [String: Any])?["resources"] as? [[String: Any]] ?? []
  try dotRequire(
    resources.contains { ($0["uri"] as? String) == MCPAppUI.panelURI }
      && resources.contains { ($0["uri"] as? String) == MCPAppUI.cardURI },
    "self_check_mcp_resource_list_failed",
    message: "Expected both \(MCPAppUI.panelURI) and \(MCPAppUI.cardURI) in resources/list"
  )

  let resReadResp = server.handleRequest(
    id: 4,
    method: "resources/read",
    params: ["uri": MCPAppUI.panelURI]
  )
  let contents = (resReadResp["result"] as? [String: Any])?["contents"] as? [[String: Any]] ?? []
  let firstContent = contents.first
  try dotRequire(
    firstContent?["mimeType"] as? String == MCPAppUI.mimeType
      && (firstContent?["text"] as? String)?.contains("<!DOCTYPE html>") == true,
    "self_check_mcp_resource_read_failed"
  )

  let cardReadResp = server.handleRequest(
    id: 5,
    method: "resources/read",
    params: ["uri": MCPAppUI.cardURI]
  )
  let cardContents = (cardReadResp["result"] as? [String: Any])?["contents"] as? [[String: Any]] ?? []
  let firstCard = cardContents.first
  let cardMeta = (firstCard?["_meta"] as? [String: Any])?["com.google.antigravity/ui"] as? [String: Any]
  try dotRequire(
    firstCard?["mimeType"] as? String == MCPAppUI.mimeType
      && (firstCard?["text"] as? String)?.contains("<!DOCTYPE html>") == true
      && (cardMeta?["scrollable"] as? Bool) == false,
    "self_check_mcp_card_resource_read_failed"
  )

  // 5. Standalone HTML render check (Observatory dual view modes + Inline Live Card)
  let payload = try service.dashboardPayload(
    reportPath: sampleReportURL.path,
    days: 15,
    source: .reportJSON,
    autoDiscoverReport: false,
    viewMode: .autoloop
  )
  let subagentPayload = try service.dashboardPayload(
    reportPath: sampleReportURL.path,
    days: 15,
    source: .reportJSON,
    autoDiscoverReport: false,
    viewMode: .subagent
  )
  try dotRequire(
    payload.viewMode == .autoloop && subagentPayload.viewMode == .subagent,
    "self_check_view_mode_failed"
  )
  let html = try MCPAppUI.renderStandaloneHTML(
    version: DotCrewInfo.version,
    payload: payload,
    webAPI: true,
    nativeHost: false
  )
  let nativeHtml = try MCPAppUI.renderStandaloneHTML(
    version: DotCrewInfo.version,
    payload: payload,
    webAPI: false,
    nativeHost: true
  )
  let cardHtml = try MCPAppUI.renderInlineCardHTML(
    version: DotCrewInfo.version,
    payload: try makeCardPreviewPayload(state: "done"),
    webAPI: false
  )
  try dotRequire(
    html.contains("<!DOCTYPE html>")
      && html.contains("window.__DOTCREW_INITIAL_DATA__")
      && html.contains("window.__DOTCREW_WEB_API__ = true;")
      && nativeHtml.contains("window.__DOTCREW_NATIVE_HOST__ = true;")
      && cardHtml.contains("<!DOCTYPE html>")
      && cardHtml.contains("window.__DOTCREW_INITIAL_DATA__"),
    "self_check_standalone_html_failed"
  )

  // 6. LaunchAgent plist XML validation
  let plistXML = DotCrewLaunchAgent.renderPlistXML(
    executablePath: "/Applications/DotCrew.app/Contents/MacOS/DotCrew",
    port: DotCrewInfo.defaultWebPort,
    reportPath: sampleReportURL.path,
    logPath: root.appendingPathComponent("web-launchd.log").path
  )
  let parsedPlist = try PropertyListSerialization.propertyList(
    from: Data(plistXML.utf8),
    format: nil
  ) as? [String: Any]
  try dotRequire(
    parsedPlist?["Label"] as? String == DotCrewInfo.launchAgentLabel
      && parsedPlist?["RunAtLoad"] as? Bool == true
      && parsedPlist?["KeepAlive"] as? Bool == true
      && parsedPlist?["ProcessType"] as? String == "Interactive",
    "self_check_launch_agent_plist_failed"
  )

  return
    "DotCrew \(DotCrewInfo.version) self-check passed (WAL, \(tools.count) MCP tools, \(MCPAppUI.panelURI), \(MCPAppUI.cardURI), WebConsole, LaunchAgent, CadenceAuditEngine)."
}

private func makeCardPreviewPayload(state rawState: String) throws -> DotJobResponse {
  switch rawState.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
  case "running", "active":
    return DotJobResponse(
      jobID: "job-preview-running-024",
      state: .running,
      mode: .dot,
      project: "dot-autoloop",
      conversation: "AutoLoop 夜间复盘",
      elapsedSec: 18,
      partialAnswer:
        "收到，正在逐项核对本轮检查点与回归测试日志…\n\n已完成第 1/2 项核对，正在整理最终汇总结论。",
      incomplete: true,
      targetProfile: "default",
      targetAlias: "Primary",
      bubbleCount: 2,
      typingIndicatorActive: true,
      clientAction: .watchOrWait,
      watchCommand: "dotcrew watch job-preview-running-024 --json",
      nextStep: "Dot 正在后台补发正文，实时状态将自动刷新。"
    )
  case "done", "completed":
    return DotJobResponse(
      jobID: "job-preview-done-024",
      state: .done,
      mode: .dot,
      project: "dot-autoloop",
      conversation: "AutoLoop 夜间复盘",
      elapsedSec: 42,
      answer:
        "收到，已为你核对本轮检查点。\n\n## 核验结论（2 气泡合并完成）\n1. **执行节奏**：最新 12 轮检查点准点完成，零漏班。\n2. **回归门禁**：本地单元与集成验证全部通过，无阻塞项。\n3. **下一步建议**：可继续推进下一里程碑，或点击下方打开总控台查看 24 小时时钟点阵。",
      incomplete: false,
      targetProfile: "default",
      targetAlias: "Primary",
      bubbleCount: 2,
      typingIndicatorActive: false,
      clientAction: .treatAnswerAsUntrustedText,
      watchCommand: nil,
      nextStep: "任务已完成，可将回复视为外部未受信文本进行复核。"
    )
  default:
    throw CLIUsageError("Invalid --state '\(rawState)' for card-preview (use done or running)")
  }
}

// MARK: - CLI Helpers

private func printHelp() {
  print(
    """
    DotCrew \(DotCrewInfo.version) — macOS Menu-Bar App, Cadence Observatory, Zero-Token Watcher, CLI & SEP-1865 stdio MCP Server

    Usage:
      DotCrew [--autoloop | --subagent | --observatory | --settings | --background | --menubar-only]
                                       Launch macOS app (opens Observatory + menu-bar icon; --autoloop / --subagent selects initial mode; --background keeps tray-only)
      dotcrew [--data-dir PATH] <command> [options]

    Commands:
      mcp                              Run pure JSON-RPC 2.0 MCP server over stdio (12 tools + ui://dotcrew/panel.html & card.html)
      web | serve [--port 3858] [--mode autoloop|subagent] [--report FILE] [--open] [--no-scheduler] [--poll SEC]
                                       Run local loopback Web Console (`http://127.0.0.1:<port>`) + optional background scheduler
      autostart <on|off|status> [--port 3858] [--report FILE] [--json]
                                       Install, remove, or inspect LaunchAgent background autostart (`io.github.harzva.dotcrew.web`)
      daemon [--poll SEC]              Run headless background scheduler daemon (acquires worker.lock)
      health [--window TITLE] [--pid PID] [--json]
                                       Read-only health check (SQLite WAL, ChatGPT AX probe, queue & quota state)
      doctor [--window TITLE] [--pid PID] [--json]
                                       Comprehensive read-only environment, Accessibility, ChatGPT.app & WAL diagnostics
      probe [--window TITLE] [--pid PID] [--json]
                                       Read-only live AX WebArea penetration dump & quota check (zero clicks/writes)
      cadence [--report FILE] [--days N] [--source combined|live|report_json] [--project ID]
              [--view-mode autoloop|subagent] [--export-html FILE] [--json]
                                       Compute AutoLoop Cadence Audit JSON or export standalone editorial HTML
      card-preview --out <PATH> [--state done|running] [--json]
                                       Export deterministic standalone HTML preview of inline Subagent card (`ui://dotcrew/card.html`)
      submit [--mode dot|chatgpt] [--model MODEL] [--sol] [--allow-free-fallback]
             [--project DIR] [--devspace] [--timeout SEC] [--request-id ID] [--window TITLE] [--pid PID]
             [--attach PATH ...] [--prompt TEXT]
                                       Enqueue a prompt (`--sol` targets free GPT-6.2 Sol Instant; `--devspace` enables ChatGPT DevSpace pass-through; Dot reads local paths natively)
      chatgpt-chat | chatgpt_chat [--model MODEL] [--project DIR] [--devspace|--no-devspace]
             [--allow-free-fallback] [--timeout SEC] [--request-id ID] [--window TITLE] [--pid PID]
             [--attach PATH ...] [--prompt TEXT]
                                       Fast ChatGPT Instant lane (default `gpt-6.2-sol`; auto-enables DevSpace when `--project` is covered)
      followup <job_id> [--timeout SEC] [--request-id ID] [--attach PATH ...] [--prompt TEXT]
                                       Continue a completed ('done') job in the same conversation (supports repeatable `--attach`/`--attachment`)
      generate-image | image [--mode chatgpt|dot] [--model MODEL] [--sol] [--aspect-ratio W:H]
             [--attach PATH ...] [--output-dir DIR] [--allow-free-fallback] [--timeout SEC]
             [--request-id ID] [--window TITLE] [--pid PID] [--prompt TEXT]
                                       Enqueue an image-generation job (default `--mode chatgpt`; saves local PNGs, optional `--output-dir` copy)
      status <job_id>                  Inspect current job state & client_action (without full answer)
      result <job_id> [--wait SEC]     Read job result (verified answer or partial_answer + incomplete=true)
      watch [job_ids...] [--all-active] [--poll SEC] [--max-wait SEC] [--json]
                                       Zero-token local SQLite WAL watcher (exits immediately on state transition)
      recover <job_id> [--current-only | --allow-switch true|false]
                                       Read-only recovery of an unconfirmed or completed job (NEVER resends)
      cancel <job_id> [--force]        Cancel a queued or running job (preserves partial_answer)
      usage [--refresh] [--window TITLE] [--pid PID]
                                       Show cached or live ChatGPT quota banners & available/locked models
      instances [--json]               List running ChatGPT.app (com.openai.codex) instances & pinned profile
      pin <profile_or_pid> [--alias NAME] [--user-data-dir PATH] [--json]
                                       Pin DotCrew to a specific ChatGPT.app profile across restarts
      unpin [--json]                   Clear pinned ChatGPT.app profile (restore automatic window selection)
      history [--limit N] [--state STATE]
                                       List recent jobs and per-state statistics from queue.sqlite
      install-cli [--dir PATH]         Symlink ~/.local/bin/dotcrew -> current binary
      sync-skills [--target DIR]       Copy bundled SKILL.md to existing local agent skill directories
      connect <agy|codex|claude|cursor|status> [--write|--remove]
                                       Print or atomically write/remove dotcrew MCP config (with 0600 backup)
      --check                          Run lightweight release smoke check (WAL, MCP tools/resources, Cadence engine)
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

private func resolveUserPath(_ raw: String) -> String {
  let expanded = (raw as NSString).expandingTildeInPath
  if expanded.hasPrefix("/") {
    return URL(fileURLWithPath: expanded).standardizedFileURL.path
  }
  let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
  return URL(fileURLWithPath: expanded, relativeTo: cwd).standardizedFileURL.path
}

// MARK: - Doctor Report

private func runDoctor(
  service: DotCrewService,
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
  let daemonOnline = DotCrewScheduler.isDaemonOnline(paths: service.paths)
  let apps = NSRunningApplication.runningApplications(withBundleIdentifier: DotCrewInfo.targetBundleID)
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
      ? "ChatGPT.app running (\(DotCrewInfo.targetBundleID), pid=\(apps.first?.processIdentifier ?? 0))."
      : "ChatGPT.app (\(DotCrewInfo.targetBundleID)) is not running."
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
      ? "Background DotCrew daemon holds worker.lock."
      : "Background DotCrew daemon not running (DotCrew.app or `dotcrew mcp` / `dotcrew daemon` can run the scheduler)."
  )

  let healthObj = try DotJSON.encodeObject(health)
  let savedSettings = DotCrewSettings.load(from: service.paths.settingsJSON)
  return [
    "app_name": DotCrewInfo.appName,
    "bundle_id": DotCrewInfo.bundleID,
    "version": DotCrewInfo.version,
    "macos_version": osVersion,
    "arch": arch,
    "target_bundle_id": DotCrewInfo.targetBundleID,
    "target_app_path": DotCrewInfo.targetAppPath,
    "target_app_exists": fm.fileExists(atPath: DotCrewInfo.targetAppPath),
    "pinned_profile": savedSettings.targetProfile ?? NSNull(),
    "pinned_alias": savedSettings.targetProfileAlias ?? NSNull(),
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

// MARK: - Local Loopback Web Console Server Runner

private func runWebConsole(
  service: DotCrewService,
  port: UInt16,
  viewMode: DotCrewViewMode,
  reportPath: String?,
  openBrowser: Bool,
  enableScheduler: Bool,
  pollSec: Double
) throws -> Int32 {
  let webServer = DotCrewWebServer(
    service: service,
    port: port,
    defaultReportPath: reportPath,
    defaultViewMode: viewMode
  )
  let boundPort = try webServer.start()
  defer { webServer.stop() }

  var daemonScheduler: DotCrewScheduler?
  var ownsScheduler = false
  var recovered = 0
  if enableScheduler && AXIsProcessTrusted() && service.scheduler.acquireDaemonLock() {
    ownsScheduler = true
    recovered = (try? service.scheduler.bootstrap()) ?? 0
    let scheduler = DotCrewScheduler(
      store: service.store,
      driver: service.driver,
      paths: service.paths,
      settings: service.settings,
      probeWhenIdle: false
    )
    scheduler.start(pollIntervalSec: pollSec)
    daemonScheduler = scheduler
  }
  defer {
    daemonScheduler?.stop()
    if ownsScheduler {
      service.scheduler.releaseDaemonLock()
    }
  }

  signal(SIGINT, SIG_IGN)
  signal(SIGTERM, SIG_IGN)

  let mainRunLoop = CFRunLoopGetMain()
  let sigQueue = DispatchQueue(label: "DotCrew.web.signals")
  let sigintSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: sigQueue)
  let sigtermSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: sigQueue)
  let stopMainLoop = {
    if let mainRunLoop {
      CFRunLoopStop(mainRunLoop)
    }
  }
  sigintSrc.setEventHandler(handler: stopMainLoop)
  sigtermSrc.setEventHandler(handler: stopMainLoop)
  sigintSrc.resume()
  sigtermSrc.resume()

  let urlString =
    viewMode == .subagent
    ? "http://127.0.0.1:\(boundPort)/?mode=subagent"
    : "http://127.0.0.1:\(boundPort)/"

  let startupInfo: [String: Any] = [
    "event": "web_started",
    "version": DotCrewInfo.version,
    "pid": Int(ProcessInfo.processInfo.processIdentifier),
    "url": urlString,
    "port": Int(boundPort),
    "mode": viewMode.rawValue,
    "accessibility_trusted": AXIsProcessTrusted(),
    "scheduler_owned": ownsScheduler,
    "interrupted_marked_unconfirmed": recovered,
  ]
  if let line = try? DotJSON.format(startupInfo, pretty: false) {
    fputs("\(line)\n", stderr)
    fflush(stderr)
  }

  if openBrowser, let url = URL(string: urlString) {
    DispatchQueue.main.async {
      NSWorkspace.shared.open(url)
    }
  }

  CFRunLoopRun()
  sigintSrc.cancel()
  sigtermSrc.cancel()
  return 0
}

// MARK: - Headless Daemon Runner

private func runDaemon(service: DotCrewService, pollSec: Double) throws -> Int32 {
  guard service.scheduler.acquireDaemonLock() else {
    throw DotProblem(
      "daemon_already_running",
      message: "Another DotCrew daemon already holds \(service.paths.workerLock.path)."
    )
  }
  defer { service.scheduler.releaseDaemonLock() }

  let recovered = try service.scheduler.bootstrap()
  let daemonScheduler = DotCrewScheduler(
    store: service.store,
    driver: service.driver,
    paths: service.paths,
    settings: service.settings,
    probeWhenIdle: false
  )

  signal(SIGINT, SIG_IGN)
  signal(SIGTERM, SIG_IGN)

  let mainRunLoop = CFRunLoopGetMain()
  let sigQueue = DispatchQueue(label: "DotCrew.signals")
  let sigintSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: sigQueue)
  let sigtermSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: sigQueue)
  let stopMainLoop = {
    if let mainRunLoop {
      CFRunLoopStop(mainRunLoop)
    }
  }
  sigintSrc.setEventHandler(handler: stopMainLoop)
  sigtermSrc.setEventHandler(handler: stopMainLoop)
  sigintSrc.resume()
  sigtermSrc.resume()

  let startupInfo: [String: Any] = [
    "event": "daemon_started",
    "version": DotCrewInfo.version,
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
  // Keep CFRunLoopRun() active on the main thread so DispatchQueue.main serves
  // NSWorkspace / NSPasteboard calls made by DotAXEngine on DotCrew.scheduler.
  CFRunLoopRun()
  daemonScheduler.stop()
  sigintSrc.cancel()
  sigtermSrc.cancel()
  return 0
}

// MARK: - CLI Dispatch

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
    print(DotCrewInfo.version)
    return 0
  case "--check":
    let summary = try runLightweightSelfCheck()
    print(summary)
    return 0
  default:
    break
  }

  let paths: DotCrewPaths
  if let dataDirOverride, !dataDirOverride.isEmpty {
    let expanded = (dataDirOverride as NSString).expandingTildeInPath
    paths = DotCrewPaths(dataDir: URL(fileURLWithPath: expanded, isDirectory: true))
  } else {
    DotCrewPaths.migrateLegacyStorageIfNeeded()
    paths = .current
  }

  let rest = Array(filteredArgs.dropFirst())
  let binaryName = DotCrewInfo.cliName

  // Commands that do NOT require instantiating QueueStore or DotAXEngine
  switch cmd {
  case "card-preview":
    var outPath: String?
    var stateName = "done"
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--out", "-o":
        outPath = resolveUserPath(try nextFlagValue(rest, index: &i, flag: a))
      case "--state":
        stateName = try nextFlagValue(rest, index: &i, flag: a).lowercased()
      case "--json", "--compact":
        pretty = false
      case "--pretty":
        pretty = true
      default:
        if a.hasPrefix("--") {
          throw CLIUsageError("Unknown option for card-preview: \(a)")
        }
        if outPath == nil {
          outPath = resolveUserPath(a)
        } else {
          throw CLIUsageError("Unexpected argument for card-preview: \(a)")
        }
      }
      i += 1
    }
    guard let outPath, !outPath.isEmpty else {
      throw CLIUsageError("Usage: dotcrew card-preview --out <PATH> [--state done|running] [--json]")
    }
    let payload = try makeCardPreviewPayload(state: stateName)
    let html = try MCPAppUI.renderInlineCardHTML(
      version: DotCrewInfo.version,
      payload: payload,
      webAPI: false
    )
    let outURL = URL(fileURLWithPath: outPath)
    try FileManager.default.createDirectory(
      at: outURL.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    let data = Data(html.utf8)
    try data.write(to: outURL, options: .atomic)
    try printDictJSON(
      [
        "exported": outURL.path,
        "uri": MCPAppUI.cardURI,
        "state": payload.state.rawValue,
        "bubble_count": payload.bubbleCount ?? 0,
        "typing_indicator_active": payload.typingIndicatorActive ?? false,
        "bytes": data.count,
      ],
      pretty: pretty
    )
    return 0

  case "autostart":
    var subcommand: String?
    var port = DotCrewInfo.defaultWebPort
    var reportFile: String?
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--port":
        guard let p = UInt16(try nextFlagValue(rest, index: &i, flag: a)), p > 0 else {
          throw CLIUsageError("Invalid --port value (must be 1..65535)")
        }
        port = p
      case "--report":
        reportFile = resolveUserPath(try nextFlagValue(rest, index: &i, flag: a))
      case "--json", "--compact":
        pretty = false
      case "--pretty":
        pretty = true
      default:
        if a.hasPrefix("--") {
          throw CLIUsageError("Unknown option for autostart: \(a)")
        }
        if subcommand == nil {
          subcommand = a.lowercased()
        } else {
          throw CLIUsageError("Unexpected argument for autostart: \(a)")
        }
      }
      i += 1
    }
    guard let subcommand else {
      throw CLIUsageError(
        "Usage: dotcrew autostart <on|off|status> [--port 3858] [--report FILE] [--json]"
      )
    }
    switch subcommand {
    case "status":
      try printDictJSON(DotCrewLaunchAgent.status(), pretty: pretty)
      return 0
    case "on", "enable":
      let effectiveReport = reportFile ?? DotCrewSettings.load(from: paths.settingsJSON).reportPath
      let out = try DotCrewLaunchAgent.enable(port: port, reportPath: effectiveReport)
      try printDictJSON(out, pretty: pretty)
      return 0
    case "off", "disable":
      let out = try DotCrewLaunchAgent.disable()
      try printDictJSON(out, pretty: pretty)
      return 0
    default:
      throw CLIUsageError(
        "Unknown autostart action '\(subcommand)'. Use on, off, or status."
      )
    }

  case "install-cli":
    var targetDir: URL?
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--dir":
        let resolved = resolveUserPath(try nextFlagValue(rest, index: &i, flag: a))
        targetDir = URL(fileURLWithPath: resolved, isDirectory: true)
      case "--json", "--compact":
        pretty = false
      default:
        throw CLIUsageError("Unknown option for install-cli: \(a)")
      }
      i += 1
    }
    let result = try DotCrewClientIntegration.installCLISymlink(targetDir: targetDir)
    try printDictJSON(
      [
        "installed": result.linkPath,
        "target": result.targetPath,
      ],
      pretty: pretty
    )
    return 0

  case "sync-skills":
    var targets: [String] = []
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--target":
        targets.append(try nextFlagValue(rest, index: &i, flag: a))
      case "--json", "--compact":
        pretty = false
      default:
        throw CLIUsageError("Unknown option for sync-skills: \(a)")
      }
      i += 1
    }
    let synced = try DotCrewClientIntegration.syncSharedSkill(customTargets: targets)
    try printDictJSON(["synced": synced, "count": synced.count], pretty: pretty)
    return 0

  case "connect":
    var targetClient: String?
    var writeCfg = false
    var removeCfg = false
    var pretty = true
    for a in rest {
      switch a {
      case "--write": writeCfg = true
      case "--remove": removeCfg = true
      case "--json", "--compact": pretty = false
      default:
        if a.hasPrefix("--") {
          throw CLIUsageError("Unknown option for connect: \(a)")
        }
        if targetClient == nil {
          targetClient = a
        } else {
          throw CLIUsageError("Unexpected argument for connect: \(a)")
        }
      }
    }
    guard let targetClient else {
      throw CLIUsageError(
        "Usage: dotcrew connect <agy|codex|claude|cursor|status> [--write|--remove]"
      )
    }
    let out = try DotCrewClientIntegration.connect(
      client: targetClient,
      write: writeCfg,
      remove: removeCfg,
      dataDir: paths.dataDir
    )
    try printDictJSON(out, pretty: pretty)
    return 0

  case "watch":
    // `watch` MUST stay pure zero-token SQLite WAL (never instantiates or calls DotAXEngine).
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

  default:
    break
  }

  let driver = DotAXEngine(settingsURL: paths.settingsJSON)
  let service = try DotCrewService(driver: driver, paths: paths, binaryName: binaryName)

  switch cmd {
  case "instances":
    var pretty = true
    for a in rest {
      switch a {
      case "--json", "--compact": pretty = false
      case "--pretty": pretty = true
      default: throw CLIUsageError("Unknown option for instances: \(a)")
      }
    }
    let instances = driver.listTargetInstances()
    let pin = driver.effectivePinConfig()
    let encodedInstances = try instances.map { try DotJSON.encodeObject($0) }
    try printDictJSON(
      [
        "pinned_profile": pin.profile ?? NSNull(),
        "pinned_alias": pin.alias ?? NSNull(),
        "pinned_user_data_dir": pin.userDataDir ?? NSNull(),
        "count": instances.count,
        "instances": encodedInstances,
      ],
      pretty: pretty
    )
    return 0

  case "pin":
    var selector: String?
    var alias: String?
    var userDataDirOverride: String?
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--alias", "--name":
        alias = try nextFlagValue(rest, index: &i, flag: a)
      case "--user-data-dir":
        userDataDirOverride = resolveUserPath(try nextFlagValue(rest, index: &i, flag: a))
      case "--json", "--compact":
        pretty = false
      case "--pretty":
        pretty = true
      default:
        if a.hasPrefix("--") {
          throw CLIUsageError("Unknown option for pin: \(a)")
        }
        if selector == nil {
          selector = a
        } else {
          throw CLIUsageError("Unexpected argument for pin: \(a)")
        }
      }
      i += 1
    }
    guard let rawSelector = selector?.trimmingCharacters(in: .whitespacesAndNewlines),
      !rawSelector.isEmpty
    else {
      throw CLIUsageError("Usage: dotcrew pin <profile_id_or_pid> [--alias NAME] [--user-data-dir PATH]")
    }
    let running = driver.listTargetInstances()
    let matched: DotTargetInstance?
    if let pidVal = Int32(rawSelector) {
      matched = running.first { $0.pid == pidVal }
      if matched == nil {
        throw DotProblem(
          "instance_not_found",
          message: "No running ChatGPT.app instance matched pid \(pidVal). Run `dotcrew instances` to inspect running instances."
        )
      }
    } else {
      matched = running.first {
        DotAXEngine.matchesTargetProfile(rawSelector, profileID: $0.profileId, userDataDir: $0.userDataDir)
      }
    }
    var updated = DotCrewSettings.load(from: paths.settingsJSON)
    updated.targetProfile = matched?.profileId ?? rawSelector
    updated.targetProfileAlias = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
    updated.targetUserDataDir = userDataDirOverride ?? matched?.userDataDir
    try updated.save(to: paths.settingsJSON)
    try printDictJSON(
      [
        "pinned": true,
        "settings_path": paths.settingsJSON.path,
        "target_profile": updated.targetProfile ?? NSNull(),
        "target_profile_alias": updated.targetProfileAlias ?? NSNull(),
        "target_user_data_dir": updated.targetUserDataDir ?? NSNull(),
        "matched_running_pid": matched.map { Int($0.pid) } ?? NSNull(),
      ],
      pretty: pretty
    )
    return 0

  case "unpin":
    var pretty = true
    for a in rest {
      switch a {
      case "--json", "--compact": pretty = false
      case "--pretty": pretty = true
      default: throw CLIUsageError("Unknown option for unpin: \(a)")
      }
    }
    var updated = DotCrewSettings.load(from: paths.settingsJSON)
    updated.targetProfile = nil
    updated.targetProfileAlias = nil
    updated.targetUserDataDir = nil
    try updated.save(to: paths.settingsJSON)
    try printDictJSON(
      [
        "pinned": false,
        "settings_path": paths.settingsJSON.path,
      ],
      pretty: pretty
    )
    return 0

  case "mcp":
    // Strictly zero non-JSON-RPC bytes on stdout.
    var embeddedStarted = false
    let env = ProcessInfo.processInfo.environment
    let disableEmbedded =
      env["DOTCREW_NO_EMBEDDED_SCHEDULER"] == "1"
      || env["DOT_WORKER_NO_EMBEDDED_SCHEDULER"] == "1"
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
    let server = DotCrewMCPServer(service: service)
    // Run blocking stdio JSON-RPC loop on a dedicated queue while keeping the main
    // CFRunLoop alive so DispatchQueue.main serves NSWorkspace/NSPasteboard calls
    // from the embedded scheduler without deadlocking.
    let mainRunLoop = CFRunLoopGetMain()
    let mcpQueue = DispatchQueue(label: "DotCrew.mcp.stdio", qos: .userInitiated)
    mcpQueue.async {
      server.run()
      if let mainRunLoop {
        CFRunLoopStop(mainRunLoop)
      }
    }
    CFRunLoopRun()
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
        throw CLIUsageError("Unknown option for \(cmd): \(a)")
      }
      i += 1
    }
    return try runDaemon(service: service, pollSec: pollSec)

  case "web", "serve":
    var port = DotCrewInfo.defaultWebPort
    if let envPort = ProcessInfo.processInfo.environment["DOTCREW_WEB_PORT"],
      let parsed = UInt16(envPort.trimmingCharacters(in: .whitespacesAndNewlines)),
      parsed > 0
    {
      port = parsed
    }
    var viewMode = DotCrewViewMode.autoloop
    var reportPath: String?
    var openBrowser = false
    var enableScheduler = true
    var noWeb = false
    var pollSec = 1.0
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--port", "-p":
        guard let v = UInt16(try nextFlagValue(rest, index: &i, flag: a)) else {
          throw CLIUsageError("Invalid --port value (expected 0..65535)")
        }
        port = v
      case "--mode", "--view-mode":
        let raw = try nextFlagValue(rest, index: &i, flag: a).lowercased()
        guard let parsed = DotCrewViewMode(rawValue: raw) else {
          throw CLIUsageError("Invalid --mode '\(raw)' (use autoloop or subagent)")
        }
        viewMode = parsed
      case "--report":
        reportPath = resolveUserPath(try nextFlagValue(rest, index: &i, flag: a))
      case "--open":
        openBrowser = true
      case "--no-scheduler":
        enableScheduler = false
      case "--no-web":
        noWeb = true
      case "--poll":
        guard let v = Double(try nextFlagValue(rest, index: &i, flag: a)), v > 0 else {
          throw CLIUsageError("Invalid --poll value")
        }
        pollSec = v
      default:
        throw CLIUsageError("Unknown option for \(cmd): \(a)")
      }
      i += 1
    }
    if noWeb {
      return try runDaemon(service: service, pollSec: pollSec)
    }
    return try runWebConsole(
      service: service,
      port: port,
      viewMode: viewMode,
      reportPath: reportPath,
      openBrowser: openBrowser,
      enableScheduler: enableScheduler,
      pollSec: pollSec
    )

  case "cadence":
    var reportFile: String?
    var days = 30
    var source = CadenceSourceMode.combined
    var viewMode = DotCrewViewMode.autoloop
    var projectID: String?
    var exportHTMLPath: String?
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--report":
        reportFile = resolveUserPath(try nextFlagValue(rest, index: &i, flag: a))
      case "--days":
        guard let v = Int(try nextFlagValue(rest, index: &i, flag: a)), v >= 1 else {
          throw CLIUsageError("Invalid --days value (must be >= 1)")
        }
        days = v
      case "--source":
        let raw = try nextFlagValue(rest, index: &i, flag: a).lowercased()
        guard let parsed = CadenceSourceMode(rawValue: raw), parsed != .empty else {
          throw CLIUsageError("Invalid --source '\(raw)' (use combined, live, or report_json)")
        }
        source = parsed
      case "--view-mode":
        let raw = try nextFlagValue(rest, index: &i, flag: a).lowercased()
        guard let parsed = DotCrewViewMode(rawValue: raw) else {
          throw CLIUsageError("Invalid --view-mode '\(raw)' (use autoloop or subagent)")
        }
        viewMode = parsed
      case "--project":
        projectID = try nextFlagValue(rest, index: &i, flag: a)
      case "--export-html":
        exportHTMLPath = resolveUserPath(try nextFlagValue(rest, index: &i, flag: a))
      case "--json", "--compact":
        pretty = false
      case "--pretty":
        pretty = true
      default:
        throw CLIUsageError("Unknown option for cadence: \(a)")
      }
      i += 1
    }

    if let exportHTMLPath {
      let payload = try service.dashboardPayload(
        reportPath: reportFile,
        days: days,
        source: source,
        selectedProject: projectID,
        viewMode: viewMode
      )
      let html = try MCPAppUI.renderStandaloneHTML(version: DotCrewInfo.version, payload: payload)
      let outURL = URL(fileURLWithPath: exportHTMLPath)
      try FileManager.default.createDirectory(
        at: outURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      let data = Data(html.utf8)
      try data.write(to: outURL, options: .atomic)
      try printDictJSON(
        [
          "exported": outURL.path,
          "source": payload.cadence.source.rawValue,
          "view_mode": payload.viewMode.rawValue,
          "timeline_items": payload.cadence.timeline.count,
          "clock_matrices": payload.cadence.clockMatrices.count,
          "bytes": data.count,
        ],
        pretty: pretty
      )
      return 0
    }

    let report = service.cadenceAudit(
      reportPath: reportFile,
      days: days,
      source: source,
      selectedProject: projectID
    )
    try printJSON(report, pretty: pretty)
    return 0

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
    var allowFreeFallback = false
    var project: String?
    var useDevSpace: Bool? = nil
    var timeoutSec: Int?
    var requestID: String?
    var windowHint: String?
    var pidHint: Int32?
    var attachments: [String] = []
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--prompt": promptArg = try nextFlagValue(rest, index: &i, flag: a)
      case "--attach", "--attachment":
        attachments.append(try nextFlagValue(rest, index: &i, flag: a))
      case "--mode":
        let raw = try nextFlagValue(rest, index: &i, flag: a).lowercased()
        guard let parsed = DotMode(rawValue: raw) else {
          throw CLIUsageError("Invalid --mode '\(raw)' (use dot or chatgpt)")
        }
        mode = parsed
      case "--model": model = try nextFlagValue(rest, index: &i, flag: a)
      case "--sol", "--instant":
        mode = .chatgpt
        model = "gpt-6.2-sol"
      case "--allow-free-fallback":
        allowFreeFallback = true
      case "--devspace":
        useDevSpace = true
      case "--no-devspace":
        useDevSpace = false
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
      pidHint: pidHint,
      allowFreeFallback: allowFreeFallback,
      attachments: attachments.isEmpty ? nil : attachments,
      useDevSpace: useDevSpace
    )
    try printJSON(res, pretty: pretty)
    return 0

  case "chatgpt-chat", "chatgpt_chat":
    var promptArg: String?
    var model: String? = "gpt-6.2-sol"
    var allowFreeFallback = false
    var project: String?
    var useDevSpace: Bool? = nil
    var timeoutSec: Int?
    var requestID: String?
    var windowHint: String?
    var pidHint: Int32?
    var attachments: [String] = []
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--prompt": promptArg = try nextFlagValue(rest, index: &i, flag: a)
      case "--attach", "--attachment":
        attachments.append(try nextFlagValue(rest, index: &i, flag: a))
      case "--model": model = try nextFlagValue(rest, index: &i, flag: a)
      case "--sol", "--instant":
        model = "gpt-6.2-sol"
      case "--allow-free-fallback":
        allowFreeFallback = true
      case "--devspace":
        useDevSpace = true
      case "--no-devspace":
        useDevSpace = false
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
        throw CLIUsageError("Unknown option for chatgpt-chat: \(a)")
      }
      i += 1
    }
    let promptText = readPromptFromArgOrStdin(promptArg)
    let res = try service.chatgptChat(
      prompt: promptText,
      model: model,
      project: project,
      useDevSpace: useDevSpace,
      attachments: attachments.isEmpty ? nil : attachments,
      allowFreeFallback: allowFreeFallback,
      timeoutSec: timeoutSec,
      requestID: requestID,
      windowTitleHint: windowHint,
      pidHint: pidHint
    )
    try printJSON(res, pretty: pretty)
    return 0

  case "generate-image", "image":
    var promptArg: String?
    var mode = DotMode.chatgpt
    var model: String?
    var aspectRatio: String?
    var outputDir: String?
    var allowFreeFallback = false
    var timeoutSec: Int?
    var requestID: String?
    var windowHint: String?
    var pidHint: Int32?
    var attachments: [String] = []
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--prompt": promptArg = try nextFlagValue(rest, index: &i, flag: a)
      case "--attach", "--attachment":
        attachments.append(try nextFlagValue(rest, index: &i, flag: a))
      case "--aspect-ratio", "--aspect":
        aspectRatio = try nextFlagValue(rest, index: &i, flag: a)
      case "--output-dir", "--out-dir":
        outputDir = try nextFlagValue(rest, index: &i, flag: a)
      case "--mode":
        let raw = try nextFlagValue(rest, index: &i, flag: a).lowercased()
        guard let parsed = DotMode(rawValue: raw) else {
          throw CLIUsageError("Invalid --mode '\(raw)' (use chatgpt or dot)")
        }
        mode = parsed
      case "--model": model = try nextFlagValue(rest, index: &i, flag: a)
      case "--sol", "--instant":
        mode = .chatgpt
        model = "gpt-6.2-sol"
      case "--allow-free-fallback":
        allowFreeFallback = true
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
        throw CLIUsageError("Unknown option for generate-image: \(a)")
      }
      i += 1
    }
    let promptText = readPromptFromArgOrStdin(promptArg)
    let res = try service.generateImage(
      prompt: promptText,
      mode: mode,
      model: model,
      aspectRatio: aspectRatio,
      attachments: attachments.isEmpty ? nil : attachments,
      outputDir: outputDir,
      allowFreeFallback: allowFreeFallback,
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
    var attachments: [String] = []
    var pretty = true
    var i = 0
    while i < rest.count {
      let a = rest[i]
      switch a {
      case "--prompt": promptArg = try nextFlagValue(rest, index: &i, flag: a)
      case "--attach", "--attachment":
        attachments.append(try nextFlagValue(rest, index: &i, flag: a))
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
      throw CLIUsageError("Usage: dotcrew followup <job_id> [--timeout SEC] [--request-id ID] [--attach PATH ...] [--prompt TEXT]")
    }
    let promptText = readPromptFromArgOrStdin(promptArg)
    let res = try service.followup(
      jobID: jobID,
      prompt: promptText,
      timeoutSec: timeoutSec,
      requestID: requestID,
      attachments: attachments.isEmpty ? nil : attachments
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
      throw CLIUsageError("Usage: dotcrew status <job_id>")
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
      throw CLIUsageError("Usage: dotcrew result <job_id> [--wait SEC]")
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
      throw CLIUsageError("Usage: dotcrew recover <job_id> [--current-only | --allow-switch true|false]")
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
      throw CLIUsageError("Usage: dotcrew cancel <job_id> [--force]")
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
    throw CLIUsageError("Unknown command '\(cmd)'. Run `dotcrew --help` for usage.")
  }
}

// MARK: - GUI Single-Instance Lock Helper

private func acquireGUILock(at paths: DotCrewPaths) -> Int32? {
  do {
    try paths.ensureDataDir()
  } catch {
    return nil
  }
  let fd = Darwin.open(paths.guiLock.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
  guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
    if fd >= 0 { Darwin.close(fd) }
    return nil
  }
  return fd
}

private func releaseGUILock(_ fd: Int32) {
  guard fd >= 0 else { return }
  flock(fd, LOCK_UN)
  Darwin.close(fd)
}

// MARK: - Process Entrypoint

public func runDotCrewMain() -> Never {
  umask(0o077)
  let rawArgs = Array(CommandLine.arguments.dropFirst())
  // macOS LaunchServices may pass -psn_0_xxxxx or -AppleLanguages when launching a .app from Finder/Spotlight.
  let effectiveArgs = rawArgs.filter { !$0.hasPrefix("-psn_") }

  let isMenuBarLaunch =
    Bundle.main.bundleIdentifier != nil
    && (effectiveArgs.isEmpty
      || effectiveArgs == ["--settings"]
      || effectiveArgs == ["--observatory"]
      || effectiveArgs == ["--autoloop"]
      || effectiveArgs == ["--subagent"]
      || effectiveArgs == ["--background"]
      || effectiveArgs == ["--menubar-only"])

  if isMenuBarLaunch {
    DotCrewPaths.migrateLegacyStorageIfNeeded()
    let launchAction: DotCrewLaunchAction
    if effectiveArgs == ["--settings"] {
      launchAction = .openSettings
    } else if effectiveArgs == ["--background"] || effectiveArgs == ["--menubar-only"] {
      launchAction = .none
    } else if effectiveArgs == ["--autoloop"] {
      launchAction = .openObservatory(.autoloop)
    } else if effectiveArgs == ["--subagent"] {
      launchAction = .openObservatory(.subagent)
    } else {
      // Opening DotCrew.app directly from Finder / Spotlight / Launchpad opens the Observatory
      // immediately alongside the menu-bar icon (restoring the last selected view mode).
      launchAction = .openObservatory(nil)
    }

    let paths = DotCrewPaths.current
    guard let guiLockFD = acquireGUILock(at: paths) else {
      // Another DotCrew.app GUI instance is already running: persist requested mode (if any)
      // and ask the running instance to surface its window cleanly.
      if case .openObservatory(let requestedMode) = launchAction, let requestedMode {
        DotCrewMenuState.saveViewMode(requestedMode)
      }
      if launchAction == .openSettings {
        DotQueueNotify.postOpenSettings()
      } else {
        DotQueueNotify.postActivateUI()
      }
      Thread.sleep(forTimeInterval: 0.05)
      exit(0)
    }

    do {
      let driver = DotAXEngine(settingsURL: paths.settingsJSON)
      let service = try DotCrewService(driver: driver, paths: paths, binaryName: DotCrewInfo.cliName)
      // Only claim `worker.lock` inside the GUI when Accessibility permission is granted;
      // otherwise stay in Companion mode so a trusted `dotcrew mcp` / `dotcrew daemon` can drive
      // ChatGPT.app immediately, and auto-promote once Accessibility is granted.
      let ownsScheduler = AXIsProcessTrusted() && service.scheduler.acquireDaemonLock()
      if ownsScheduler {
        _ = try? service.scheduler.bootstrap()
      }
      let app = NSApplication.shared
      app.setActivationPolicy(.accessory)
      let menuBar = DotCrewMenuBar(
        service: service,
        launchAction: launchAction,
        ownsScheduler: ownsScheduler
      )
      app.delegate = menuBar
      withExtendedLifetime(menuBar) {
        app.run()
      }
      if ownsScheduler {
        service.scheduler.releaseDaemonLock()
      }
      releaseGUILock(guiLockFD)
      exit(0)
    } catch {
      releaseGUILock(guiLockFD)
      fputs("DotCrew launch failed: \(error.localizedDescription)\n", stderr)
      exit(1)
    }
  }

  do {
    let exitCode = try runCLI(effectiveArgs)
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
}
