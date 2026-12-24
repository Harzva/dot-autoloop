import Foundation

public struct DotDevSpaceSnapshot: Codable, Equatable, Sendable {
  public let enabled: Bool
  public let configPath: String
  public let allowedRootsCount: Int
  public let allowedRoots: [String]

  public init(
    enabled: Bool,
    configPath: String,
    allowedRoots: [String]
  ) {
    self.enabled = enabled
    self.configPath = configPath
    self.allowedRootsCount = allowedRoots.count
    self.allowedRoots = allowedRoots
  }

  private enum CodingKeys: String, CodingKey {
    case enabled
    case configPath = "config_path"
    case allowedRootsCount = "allowed_roots_count"
    case allowedRoots = "allowed_roots"
  }
}

public enum DotDevSpaceBridge {
  public static let envConfigPathKey = "DEVSPACE_CONFIG_PATH"

  public static func configPath(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> String {
    if let override = environment[envConfigPathKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
      !override.isEmpty
    {
      return normalizePath(override)
    }
    let home: String
    if let envHome = environment["HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
      !envHome.isEmpty
    {
      home = envHome
    } else {
      home = FileManager.default.homeDirectoryForCurrentUser.path
    }
    return URL(fileURLWithPath: home, isDirectory: true)
      .appendingPathComponent(".devspace/config.jsonc")
      .standardizedFileURL
      .path
  }

  public static func normalizePath(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }
    let expanded = (trimmed as NSString).expandingTildeInPath
    let url = URL(fileURLWithPath: expanded).standardizedFileURL
    let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
    if resolved.count > 1 && resolved.hasSuffix("/") {
      return String(resolved.dropLast())
    }
    return resolved
  }

  /// Strips JSONC `//` line comments, `/* ... */` block comments, and trailing commas before `}`/`]`
  /// while preserving string literals containing `//`, `/*`, `*/`, or commas verbatim.
  public static func stripJSONC(_ raw: String) -> String {
    let chars = Array(raw)
    var out: [Character] = []
    out.reserveCapacity(chars.count)

    var i = 0
    var inString = false
    var escaped = false

    while i < chars.count {
      let c = chars[i]
      if inString {
        out.append(c)
        if escaped {
          escaped = false
        } else if c == "\\" {
          escaped = true
        } else if c == "\"" {
          inString = false
        }
        i += 1
        continue
      }

      if c == "\"" {
        inString = true
        out.append(c)
        i += 1
        continue
      }

      if c == "/", i + 1 < chars.count {
        let next = chars[i + 1]
        if next == "/" {
          i += 2
          while i < chars.count && chars[i] != "\n" && chars[i] != "\r" {
            i += 1
          }
          continue
        }
        if next == "*" {
          i += 2
          while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") {
            i += 1
          }
          i = (i + 1 < chars.count) ? (i + 2) : chars.count
          continue
        }
      }

      out.append(c)
      i += 1
    }

    // Remove trailing commas immediately preceding `}` or `]` outside strings.
    var cleaned: [Character] = []
    cleaned.reserveCapacity(out.count)
    inString = false
    escaped = false
    var j = 0
    while j < out.count {
      let c = out[j]
      if inString {
        cleaned.append(c)
        if escaped {
          escaped = false
        } else if c == "\\" {
          escaped = true
        } else if c == "\"" {
          inString = false
        }
        j += 1
        continue
      }
      if c == "\"" {
        inString = true
        cleaned.append(c)
        j += 1
        continue
      }
      if c == "," {
        var k = j + 1
        while k < out.count && out[k].isWhitespace {
          k += 1
        }
        if k < out.count && (out[k] == "}" || out[k] == "]") {
          j += 1
          continue
        }
      }
      cleaned.append(c)
      j += 1
    }
    return String(cleaned)
  }

  public static func parseAllowedRoots(fromJSONC raw: String) -> [String] {
    let stripped = stripJSONC(raw)
    guard let data = stripped.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let workspaces = obj["workspaces"] as? [String: Any],
      let rawRoots = workspaces["allowedRoots"] as? [String]
    else {
      return []
    }
    var seen = Set<String>()
    var out: [String] = []
    for item in rawRoots {
      let normalized = normalizePath(item)
      guard !normalized.isEmpty, normalized.hasPrefix("/") else { continue }
      if seen.insert(normalized).inserted {
        out.append(normalized)
      }
    }
    return out
  }

  public static func load(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> DotDevSpaceSnapshot {
    let path = configPath(environment: environment)
    guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else {
      return DotDevSpaceSnapshot(enabled: false, configPath: path, allowedRoots: [])
    }
    let roots = parseAllowedRoots(fromJSONC: raw)
    return DotDevSpaceSnapshot(enabled: !roots.isEmpty, configPath: path, allowedRoots: roots)
  }

  /// Checks strict path-component boundary containment and returns the longest matching root.
  /// Example: `/Volumes/Workspace/Builds/foo` matches `/Volumes/Workspace`, while
  /// `/Volumes/Workspace2/foo` does NOT match `/Volumes/Workspace`.
  public static func matchingRoot(
    for rawProject: String,
    allowedRoots: [String]
  ) -> (project: String, root: String)? {
    let project = normalizePath(rawProject)
    guard !project.isEmpty, project.hasPrefix("/") else { return nil }

    var bestRoot: String?
    for rawRoot in allowedRoots {
      let root = normalizePath(rawRoot)
      guard !root.isEmpty, root.hasPrefix("/") else { continue }
      let matches: Bool
      if root == "/" {
        matches = true
      } else if project == root {
        matches = true
      } else {
        matches = project.hasPrefix(root + "/")
      }
      if matches {
        if let current = bestRoot {
          if root.count > current.count {
            bestRoot = root
          }
        } else {
          bestRoot = root
        }
      }
    }
    guard let matched = bestRoot else { return nil }
    return (project: project, root: matched)
  }

  public static func chatGPTDevSpacePrompt(
    userPrompt: String,
    project: String,
    matchedRoot: String
  ) -> String {
    """
    [DevSpace Workspace Context]
    - Target local workspace: \(project)
    - Allowed DevSpace root: \(matchedRoot)
    - Call DevSpace tools (`open_workspace("\(project)")`, file read/edit, commands) directly instead of asking for a folder upload.
    - Anti-recursion rule: do NOT call `dotcrew` (`submit`, `followup`, `generate_image`, `chatgpt_chat`) back through DevSpace or shell (`DOTCREW_SUBAGENT=1`).

    \(userPrompt)
    """
  }
}
