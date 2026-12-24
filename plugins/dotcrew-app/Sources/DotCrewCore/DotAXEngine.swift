import ApplicationServices
import Carbon.HIToolbox
import Cocoa
import CryptoKit
import Darwin
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

// MARK: - Main-Thread & Timing Helpers

private func dotOnMain<T>(_ work: () -> T) -> T {
  Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
}

private func dotUptime() -> Double {
  ProcessInfo.processInfo.systemUptime
}

private func dotNap(_ seconds: Double = 0.15) {
  Thread.sleep(forTimeInterval: seconds)
}

@discardableResult
private func dotUntil<T>(
  timeout: Double,
  pollInterval: Double = 0.12,
  code: String,
  message: String? = nil,
  _ body: () throws -> T?
) throws -> T {
  let deadline = dotUptime() + timeout
  repeat {
    if let value = try body() {
      return value
    }
    dotNap(pollInterval)
  } while dotUptime() < deadline
  throw DotProblem(code, message: message ?? code)
}

// MARK: - Low-Level AX Helpers

private func axAttr(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
  var value: CFTypeRef?
  guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
    return nil
  }
  return value
}

private func asAXElement(_ ref: CFTypeRef?) -> AXUIElement? {
  guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
  return unsafeBitCast(ref, to: AXUIElement.self)
}

private func axString(_ element: AXUIElement, _ attribute: String) -> String {
  (axAttr(element, attribute) as? String) ?? ""
}

private func axURLString(_ element: AXUIElement) -> String? {
  guard let raw = axAttr(element, "AXURL") else { return nil }
  if let url = raw as? URL {
    return url.absoluteString
  }
  if let str = raw as? String, !str.isEmpty {
    return str
  }
  return nil
}

private func axBool(_ element: AXUIElement, _ attribute: String) -> Bool? {
  if let b = axAttr(element, attribute) as? Bool {
    return b
  }
  if let n = axAttr(element, attribute) as? NSNumber {
    return n.boolValue
  }
  return nil
}

private func axParent(_ element: AXUIElement) -> AXUIElement? {
  asAXElement(axAttr(element, kAXParentAttribute))
}

private func axChildren(_ element: AXUIElement) -> [AXUIElement] {
  (axAttr(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}

private func axDOMClassList(_ element: AXUIElement) -> [String] {
  (axAttr(element, "AXDOMClassList") as? [String]) ?? []
}

private func axPoint(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
  guard let raw = axAttr(element, attribute), CFGetTypeID(raw) == AXValueGetTypeID() else {
    return nil
  }
  let val = unsafeBitCast(raw, to: AXValue.self)
  guard AXValueGetType(val) == .cgPoint else { return nil }
  var pt = CGPoint.zero
  return AXValueGetValue(val, .cgPoint, &pt) ? pt : nil
}

private func axSize(_ element: AXUIElement, _ attribute: String) -> CGSize? {
  guard let raw = axAttr(element, attribute), CFGetTypeID(raw) == AXValueGetTypeID() else {
    return nil
  }
  let val = unsafeBitCast(raw, to: AXValue.self)
  guard AXValueGetType(val) == .cgSize else { return nil }
  var sz = CGSize.zero
  return AXValueGetValue(val, .cgSize, &sz) ? sz : nil
}

private func axPress(_ element: AXUIElement, timeout: Float = 1.2) -> Bool {
  AXUIElementSetMessagingTimeout(element, timeout)
  return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
}

// MARK: - PasteboardSnapshot (Full Binary Clipboard Preservation)

public struct PasteboardSnapshot {
  public let items: [[(NSPasteboard.PasteboardType, Data)]]
  public let changeCount: Int

  public static func capture(_ pb: NSPasteboard = .general) -> PasteboardSnapshot {
    dotOnMain {
      autoreleasepool {
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).compactMap {
          item in
          var pairs: [(NSPasteboard.PasteboardType, Data)] = []
          for type in item.types {
            if let data = item.data(forType: type) {
              pairs.append((type, data))
            }
          }
          return pairs.isEmpty ? nil : pairs
        }
        return PasteboardSnapshot(items: saved, changeCount: pb.changeCount)
      }
    }
  }

  @discardableResult
  public func restore(ifChangeCountEquals expectedCount: Int, to pb: NSPasteboard = .general) -> Bool
  {
    dotOnMain {
      autoreleasepool {
        guard pb.changeCount == expectedCount else { return false }
        pb.clearContents()
        guard !items.isEmpty else { return true }
        let restored: [NSPasteboardItem] = items.map { pairs in
          let item = NSPasteboardItem()
          for (type, data) in pairs {
            item.setData(data, forType: type)
          }
          return item
        }
        return pb.writeObjects(restored)
      }
    }
  }
}

// MARK: - BackgroundFocusGuard (Non-Disruptive Background Focus Protection)

public func shouldRestoreStolenFocus(
  hadPreviousApp: Bool,
  targetBecameFrontmostOrAbove: Bool,
  secondsSinceMouseInput: Double,
  commandKeyHeld: Bool,
  operationElapsed: Double
) -> Bool {
  guard hadPreviousApp && targetBecameFrontmostOrAbove else { return false }
  guard !commandKeyHeld else { return false }
  return secondsSinceMouseInput > operationElapsed + 0.15
}

public struct BackgroundFocusGuard {
  public let targetBundleID: String
  public let previousApp: NSRunningApplication?
  public let previousPID: pid_t
  public let startedAt: Double

  public static func capture(
    targetBundleID: String = DotCrewInfo.targetBundleID,
    excludingBundleIDs: Set<String> = []
  ) -> BackgroundFocusGuard {
    let front: NSRunningApplication? = dotOnMain { NSWorkspace.shared.frontmostApplication }
    var excluded = excludingBundleIDs
    excluded.insert(targetBundleID)
    excluded.insert(DotCrewInfo.bundleID)
    if let selfBundle = Bundle.main.bundleIdentifier {
      excluded.insert(selfBundle)
    }
    let validPrev: NSRunningApplication? = {
      guard let front, !front.isTerminated else { return nil }
      if let bid = front.bundleIdentifier, excluded.contains(bid) { return nil }
      return front
    }()
    return BackgroundFocusGuard(
      targetBundleID: targetBundleID,
      previousApp: validPrev,
      previousPID: validPrev?.processIdentifier ?? 0,
      startedAt: dotUptime()
    )
  }

  private static func secondsSinceMouseClick() -> Double {
    let left = CGEventSource.secondsSinceLastEventType(
      .combinedSessionState, eventType: .leftMouseDown)
    let right = CGEventSource.secondsSinceLastEventType(
      .combinedSessionState, eventType: .rightMouseDown)
    return min(left, right)
  }

  private func isTargetWindowAbove(previousPID: pid_t) -> Bool {
    let targetPIDs = Set(
      NSRunningApplication.runningApplications(withBundleIdentifier: targetBundleID).map(
        \.processIdentifier))
    guard !targetPIDs.isEmpty,
      let list = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
      ) as? [[String: Any]]
    else {
      return false
    }
    var targetRank: Int?
    var prevRank: Int?
    for (idx, w) in list.enumerated() {
      let layer = w[kCGWindowLayer as String] as? Int ?? -1
      guard layer == 0 else { continue }
      let ownerPID = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
      if targetPIDs.contains(ownerPID) && targetRank == nil { targetRank = idx }
      if ownerPID == previousPID && prevRank == nil { prevRank = idx }
      if targetRank != nil && prevRank != nil { break }
    }
    guard let t = targetRank, let p = prevRank else { return false }
    return t < p
  }

  @discardableResult
  public func restoreIfTargetStoleFocus() -> Bool {
    guard let prev = previousApp, !prev.isTerminated, previousPID > 0 else { return false }
    let currentFrontBundle: String? = dotOnMain {
      NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }
    let frontIsTarget = (currentFrontBundle == targetBundleID)
    let windowAbove = frontIsTarget || isTargetWindowAbove(previousPID: previousPID)
    let elapsed = max(0, dotUptime() - startedAt)
    let mouseIdle = Self.secondsSinceMouseClick()
    let cmdHeld = CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)

    guard
      shouldRestoreStolenFocus(
        hadPreviousApp: true,
        targetBecameFrontmostOrAbove: windowAbove,
        secondsSinceMouseInput: mouseIdle,
        commandKeyHeld: cmdHeld,
        operationElapsed: elapsed
      )
    else {
      return false
    }

    let prevAX = AXUIElementCreateApplication(previousPID)
    AXUIElementSetMessagingTimeout(prevAX, 0.8)
    let axOK =
      AXUIElementSetAttributeValue(prevAX, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
      == .success
    let appOK: Bool = dotOnMain {
      prev.activate(options: [])
    }
    return axOK || appOK
  }
}

// MARK: - User Interaction Yield Check

public func canDriveChatGPTApp(_ appAX: AXUIElement, userIdleThresholdSec: Double = 4.0) -> Bool {
  if axBool(appAX, kAXFrontmostAttribute) != true {
    return true
  }
  let events: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown]
  return events.allSatisfy { eventType in
    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: eventType)
      > userIdleThresholdSec
  }
}

// MARK: - Internal Parsed Screen Representation

private struct CandidateWindow {
  let pid: pid_t
  let appAX: AXUIElement
  let axWindow: AXUIElement?
  let title: String
  let bounds: CGRect
  let zOrder: Int
}

private struct PenetratedWebArea {
  let pid: pid_t
  let appAX: AXUIElement
  let windowTitle: String
  let windowBounds: CGRect
  let webArea: AXUIElement
  let webAreaTitle: String
  let webAreaURL: String?
  let hops: Int
}

private struct DotMessageTurn {
  let sender: String
  let isUser: Bool
  let text: String
  let copyButton: AXUIElement?
  let deliveryFailed: Bool

  init(
    sender: String,
    isUser: Bool,
    text: String,
    copyButton: AXUIElement?,
    deliveryFailed: Bool = false
  ) {
    self.sender = sender
    self.isUser = isUser
    self.text = text
    self.copyButton = copyButton
    self.deliveryFailed = deliveryFailed
  }
}

private struct ComposerAttachmentSnapshot: Equatable {
  let count: Int
  let isUploading: Bool
  let matchedFilenames: Set<String>
  let attachButtonFound: Bool
  let labels: [String]

  static let empty = ComposerAttachmentSnapshot(
    count: 0,
    isUploading: false,
    matchedFilenames: [],
    attachButtonFound: false,
    labels: []
  )

  var hasExistingAttachment: Bool {
    count > 0 || isUploading
  }
}

private struct ParsedDotScreen {
  let penetrated: PenetratedWebArea
  let mode: DotMode
  let activeConversation: String?
  let hasSidebar: Bool
  let modeSwitcher: AXUIElement?
  let newChatButtons: [(title: String, element: AXUIElement, enabled: Bool)]
  let sidebarConversations: [(title: String, element: AXUIElement)]
  let conversationGroup: AXUIElement?
  let articleElements: [AXUIElement]
  let conversationImageCount: Int
  let conversationImageCandidates: [AXUIElement]
  let latestAssistantImageCandidates: [AXUIElement]
  let messages: [DotMessageTurn]
  let composer: AXUIElement?
  let composerIsProseMirror: Bool
  let composerDraftText: String?
  let attachments: ComposerAttachmentSnapshot
  let sendButton: AXUIElement?
  let sendButtonEnabled: Bool
  let stopButton: AXUIElement?
  let typingIndicatorActive: Bool
  let modelPickerButton: AXUIElement?
  let activeModelHint: String?
  let menuItems: [ModelMenuItemInput]
  let chromeTexts: [String]
  let errorBanner: String?
  let modalDialogTitle: String?
  let quota: QuotaSnapshot

  var isGenerating: Bool {
    stopButton != nil || typingIndicatorActive
  }
}

// MARK: - DotAXEngine

public final class DotAXEngine: DotAXDriving {
  public let bundleID: String
  public let userIdleThresholdSec: Double
  public let maxParentHops: Int
  public let settingsURL: URL
  public let environmentOverride: [String: String]?

  public init(
    bundleID: String = DotCrewInfo.targetBundleID,
    userIdleThresholdSec: Double = 4.0,
    maxParentHops: Int = 35,
    settingsURL: URL = DotCrewPaths.settingsJSON,
    environmentOverride: [String: String]? = nil
  ) {
    self.bundleID = bundleID
    self.userIdleThresholdSec = userIdleThresholdSec
    self.maxParentHops = maxParentHops
    self.settingsURL = settingsURL
    self.environmentOverride = environmentOverride
  }

  // MARK: - Multi-Instance Profile Inspection & Pinning Helpers

  public static func processArguments(for pid: pid_t) -> [String] {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size: Int = 0
    guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
      return []
    }
    var buffer = [UInt8](repeating: 0, count: size)
    let ok = buffer.withUnsafeMutableBytes { rawBuf -> Bool in
      guard let base = rawBuf.baseAddress else { return false }
      return sysctl(&mib, UInt32(mib.count), base, &size, nil, 0) == 0
    }
    guard ok, size > MemoryLayout<Int32>.size else { return [] }

    let argc =
      Int(buffer[0])
      | (Int(buffer[1]) << 8)
      | (Int(buffer[2]) << 16)
      | (Int(buffer[3]) << 24)
    guard argc > 0, argc < 4096 else { return [] }

    var idx = MemoryLayout<Int32>.size
    // Skip exec_path C-string
    while idx < size && buffer[idx] != 0 {
      idx += 1
    }
    // Skip trailing NUL padding after exec_path
    while idx < size && buffer[idx] == 0 {
      idx += 1
    }

    var args: [String] = []
    args.reserveCapacity(min(argc, 32))
    while idx < size && args.count < argc {
      let start = idx
      while idx < size && buffer[idx] != 0 {
        idx += 1
      }
      let slice = buffer[start..<idx]
      args.append(String(decoding: slice, as: UTF8.self))
      idx += 1
    }
    return args
  }

  public static func extractProfileInfo(from arguments: [String]) -> (profileID: String, userDataDir: String?) {
    var rawPath: String?
    var i = 0
    while i < arguments.count {
      let arg = arguments[i]
      if arg.hasPrefix("--user-data-dir=") {
        rawPath = String(arg.dropFirst("--user-data-dir=".count))
        break
      }
      if arg == "--user-data-dir", i + 1 < arguments.count {
        rawPath = arguments[i + 1]
        break
      }
      i += 1
    }
    guard let raw = rawPath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return ("default", nil)
    }
    let normalized = (raw as NSString).standardizingPath
    let leaf = URL(fileURLWithPath: normalized).lastPathComponent
    return (leaf.isEmpty ? normalized : leaf, normalized)
  }

  public static func matchesTargetProfile(
    _ target: String,
    profileID: String,
    userDataDir: String?
  ) -> Bool {
    let needle = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !needle.isEmpty else { return true }
    if profileID.lowercased() == needle {
      return true
    }
    if let dir = userDataDir?.lowercased() {
      if dir == needle || dir.hasSuffix("/" + needle) || dir.contains(needle) {
        return true
      }
    }
    return false
  }

  public func effectivePinConfig() -> (profile: String?, alias: String?, userDataDir: String?) {
    let env = environmentOverride ?? ProcessInfo.processInfo.environment
    let settings = DotCrewSettings.load(from: settingsURL)
    let savedProfile = settings.targetProfile?.trimmingCharacters(in: .whitespacesAndNewlines)
    let savedAlias = settings.targetProfileAlias?.trimmingCharacters(in: .whitespacesAndNewlines)
    let savedDir = settings.targetUserDataDir?.trimmingCharacters(in: .whitespacesAndNewlines)

    if let envProfile = env["DOTCREW_TARGET_PROFILE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
      !envProfile.isEmpty
    {
      let matchesSaved = savedProfile.map { $0.lowercased() == envProfile.lowercased() } ?? false
      let envAlias = env["DOTCREW_TARGET_ALIAS"]?.trimmingCharacters(in: .whitespacesAndNewlines)
      let envDir = env["DOTCREW_TARGET_USER_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines)
      return (
        envProfile,
        (envAlias?.isEmpty == false ? envAlias : (matchesSaved ? savedAlias : nil)),
        (envDir?.isEmpty == false ? envDir : (matchesSaved ? savedDir : nil))
      )
    }
    return (
      savedProfile?.isEmpty == false ? savedProfile : nil,
      savedAlias?.isEmpty == false ? savedAlias : nil,
      savedDir?.isEmpty == false ? savedDir : nil
    )
  }

  public func listTargetInstances() -> [DotTargetInstance] {
    let trusted = AXIsProcessTrusted()
    let pin = effectivePinConfig()
    let all = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
      .filter { !$0.isTerminated }
    var instances: [DotTargetInstance] = []
    for app in all {
      let pid = app.processIdentifier
      let info = Self.extractProfileInfo(from: Self.processArguments(for: pid))
      var winTitle: String?
      var isMinimized = false
      if trusted {
        let appAX = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appAX, 1.0)
        if let axWins = axAttr(appAX, kAXWindowsAttribute) as? [AXUIElement], !axWins.isEmpty {
          let nonMin = axWins.first { axBool($0, kAXMinimizedAttribute) != true }
          let chosen = nonMin ?? axWins[0]
          isMinimized = (nonMin == nil)
          let title = axString(chosen, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
          if !title.isEmpty { winTitle = title }
        }
      }
      let pinned = pin.profile.map {
        Self.matchesTargetProfile($0, profileID: info.profileID, userDataDir: info.userDataDir)
      } ?? false
      instances.append(
        DotTargetInstance(
          pid: pid,
          profileId: info.profileID,
          userDataDir: info.userDataDir,
          windowTitle: winTitle,
          minimized: isMinimized,
          isPinned: pinned
        )
      )
    }
    return instances.sorted { lhs, rhs in
      if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
      return lhs.pid < rhs.pid
    }
  }

  // MARK: - DotAXDriving Protocol Implementation

  public func readOnlyProbe(
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotProbeSnapshot {
    let trusted = AXIsProcessTrusted()
    let apps = runningTargetApps(pidHint: pidHint)

    guard trusted else {
      return DotProbeSnapshot(
        appRunning: !apps.isEmpty,
        accessibilityTrusted: false,
        pid: apps.first?.processIdentifier,
        blockerCode: "accessibility_required",
        blockerReason: "macOS Accessibility permission is required for \(DotCrewInfo.appName)"
      )
    }

    guard !apps.isEmpty else {
      let pin = effectivePinConfig()
      let reason: String
      if let pidHint {
        reason = "No running ChatGPT.app (\(bundleID)) process matched pid \(pidHint)"
      } else if let pinned = pin.profile {
        let label = pin.alias.map { "\($0) (\(pinned))" } ?? pinned
        reason = "Pinned ChatGPT.app instance '\(label)' is not running"
      } else {
        reason = "ChatGPT.app (\(bundleID)) is not running"
      }
      return DotProbeSnapshot(
        appRunning: false,
        accessibilityTrusted: true,
        profileId: pin.profile,
        profileAlias: pin.alias,
        blockerCode: "chatgpt_not_running",
        blockerReason: reason
      )
    }

    let screen = try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)
    let drivable = canDriveChatGPTApp(
      screen.penetrated.appAX, userIdleThresholdSec: userIdleThresholdSec)

    let (blockerCode, blockerReason): (String?, String?) = {
      if screen.quota.upgradeRequired {
        return ("upgrade_required", screen.quota.bannerText ?? "Upgrade subscription to continue")
      }
      if screen.quota.exhausted {
        return ("quota_exhausted", screen.quota.bannerText ?? "Usage limit reached")
      }
      if !drivable {
        return ("user_interacting", "User is actively interacting with ChatGPT.app")
      }
      if let draft = screen.composerDraftText, !draft.isEmpty {
        return ("draft_present", "Unsent draft is present in ChatGPT composer")
      }
      if let modal = screen.modalDialogTitle, screen.composer == nil {
        return ("modal_blocking", "Modal dialog open in ChatGPT.app: \(modal)")
      }
      if screen.composer == nil && !screen.isGenerating {
        return ("composer_not_ready", "ChatGPT composer is not visible")
      }
      return (nil, nil)
    }()

    let latestMsg = screen.messages.last
    let preview: String? = latestMsg.map { msg in
      if msg.text.count <= 240 { return msg.text }
      return String(msg.text.prefix(240)) + "…"
    }

    let probedInfo = Self.extractProfileInfo(from: Self.processArguments(for: screen.penetrated.pid))
    let pin = effectivePinConfig()
    let resolvedAlias: String? = {
      guard let pinned = pin.profile,
        Self.matchesTargetProfile(pinned, profileID: probedInfo.profileID, userDataDir: probedInfo.userDataDir)
      else { return nil }
      return pin.alias
    }()

    return DotProbeSnapshot(
      appRunning: true,
      accessibilityTrusted: true,
      pid: screen.penetrated.pid,
      profileId: probedInfo.profileID,
      profileAlias: resolvedAlias,
      windowTitle: screen.penetrated.windowTitle,
      webAreaReached: true,
      webAreaURL: screen.penetrated.webAreaURL,
      mode: screen.mode,
      activeConversation: screen.activeConversation,
      hasSidebar: screen.hasSidebar,
      hasComposer: screen.composer != nil,
      composerDraftText: screen.composerDraftText,
      isGenerating: screen.isGenerating,
      canDrive: drivable,
      blockerCode: blockerCode,
      blockerReason: blockerReason,
      visibleMessagesCount: screen.messages.count,
      latestSender: latestMsg?.sender,
      latestMessagePreview: preview,
      quota: screen.quota
    )
  }

  public func readQuotaSnapshot(
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> QuotaSnapshot {
    let screen = try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)
    return screen.quota
  }

  public func wakeOrUnminimizeTarget(
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> Bool {
    let focusGuard = BackgroundFocusGuard.capture(targetBundleID: bundleID)
    defer { _ = focusGuard.restoreIfTargetStoleFocus() }

    try dotRequire(
      AXIsProcessTrusted(),
      "accessibility_required",
      message: "macOS Accessibility permission is required"
    )

    // Already visible and AXWebArea materialized — nothing to wake.
    if (try? resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)) != nil {
      return true
    }

    let apps = runningTargetApps(pidHint: pidHint)

    // Case A: ChatGPT.app (or pinned profile instance) is not running -> silently launch in background without activating.
    if apps.isEmpty {
      let appURL = URL(fileURLWithPath: DotCrewInfo.targetAppPath)
      guard FileManager.default.fileExists(atPath: appURL.path) else {
        return false
      }
      let pin = effectivePinConfig()
      let launchArgs: [String]
      let createNewInstance: Bool
      if pidHint == nil, let pinned = pin.profile, pinned.lowercased() != "default" {
        guard let dir = pin.userDataDir, !dir.isEmpty else {
          // Refuse to silently launch the wrong default profile when pinned to a custom profile without a known user-data-dir.
          return false
        }
        launchArgs = ["--user-data-dir=\(dir)"]
        createNewInstance = true
      } else {
        launchArgs = []
        createNewInstance = false
      }
      dotOnMain {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = false
        if !launchArgs.isEmpty {
          config.arguments = launchArgs
        }
        if createNewInstance {
          config.createsNewApplicationInstance = true
        }
        NSWorkspace.shared.openApplication(at: appURL, configuration: config, completionHandler: nil)
      }

      let deadline = dotUptime() + 5.0
      var sawVisibleWindow = false
      while dotUptime() < deadline {
        dotNap(0.25)
        if (try? resolveScreen(windowTitleHint: windowTitleHint, pidHint: nil)) != nil {
          _ = focusGuard.restoreIfTargetStoleFocus()
          return true
        }
        let freshApps = runningTargetApps(pidHint: nil)
        if !freshApps.isEmpty {
          let enumerated = enumerateCandidateWindows(
            apps: freshApps, windowTitleHint: windowTitleHint)
          if !enumerated.candidates.isEmpty {
            sawVisibleWindow = true
          }
        }
      }
      _ = focusGuard.restoreIfTargetStoleFocus()
      return sawVisibleWindow
    }

    // Case B: ChatGPT.app is running, but hidden, minimized, or AX tree not yet materialized.
    var didUnminimizeOrUnhide = false
    let hintLower = windowTitleHint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

    for app in apps {
      if app.isHidden {
        dotOnMain { _ = app.unhide() }
        didUnminimizeOrUnhide = true
      }

      let appAX = AXUIElementCreateApplication(app.processIdentifier)
      AXUIElementSetMessagingTimeout(appAX, 1.5)
      guard let axWins = axAttr(appAX, kAXWindowsAttribute) as? [AXUIElement] else { continue }

      let minimizedWins = axWins.filter { axBool($0, kAXMinimizedAttribute) == true }
      guard !minimizedWins.isEmpty else { continue }

      let preferredWins: [AXUIElement]
      if let hint = hintLower, !hint.isEmpty {
        let matching = minimizedWins.filter {
          axString($0, kAXTitleAttribute).lowercased().contains(hint)
        }
        preferredWins = matching.isEmpty ? minimizedWins : matching
      } else {
        preferredWins = minimizedWins
      }

      for win in preferredWins {
        if AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
          == .success
        {
          didUnminimizeOrUnhide = true
        }
      }
    }

    let wakeStart = dotUptime()
    let deadline = wakeStart + 2.5
    var nudgedUnmaterialized = false

    while dotUptime() < deadline {
      dotNap(0.20)
      if (try? resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)) != nil {
        _ = focusGuard.restoreIfTargetStoleFocus()
        return true
      }
      // If no window was minimized/hidden (e.g. Chromium AX tree unmaterialized on an occluded window),
      // nudge AXRaise / brief background wake once after 0.6s and restore focus immediately.
      if !didUnminimizeOrUnhide && !nudgedUnmaterialized && (dotUptime() - wakeStart) >= 0.60 {
        nudgedUnmaterialized = true
        for app in apps {
          let appAX = AXUIElementCreateApplication(app.processIdentifier)
          AXUIElementSetMessagingTimeout(appAX, 1.2)
          if let axWins = axAttr(appAX, kAXWindowsAttribute) as? [AXUIElement],
            let firstWin = axWins.first
          {
            _ = AXUIElementPerformAction(firstWin, kAXRaiseAction as CFString)
          }
        }
        _ = focusGuard.restoreIfTargetStoleFocus()
      }
    }

    _ = focusGuard.restoreIfTargetStoleFocus()
    return (try? resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)) != nil
  }

  public func sendPrompt(
    request: JobRequest,
    onCommitPoint: () throws -> Void
  ) throws -> DotSendResult {
    let validated = try DotAttachmentValidator.validate(request.attachments)
    return try sendPrompt(request: request, attachments: validated, onCommitPoint: onCommitPoint)
  }

  public func sendPrompt(
    request: JobRequest,
    attachments: [DotValidatedAttachment],
    onCommitPoint: () throws -> Void
  ) throws -> DotSendResult {
    try dotRequire(AXIsProcessTrusted(), "accessibility_required", message: "Accessibility required")
    let trimmedPrompt = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    try dotRequire(!trimmedPrompt.isEmpty, "prompt_required", message: "Prompt cannot be empty")
    let attachmentFilenames = Set(attachments.map { $0.filename.lowercased() })

    let focusGuard = BackgroundFocusGuard.capture(targetBundleID: bundleID)
    defer { _ = focusGuard.restoreIfTargetStoleFocus() }

    let autoWakeCodes: Set<String> = [
      "chatgpt_window_minimized",
      "chatgpt_not_running",
      "ax_tree_not_materialized",
      "window_not_found",
    ]
    var effectivePidHint = request.pidHint
    var screen: ParsedDotScreen
    do {
      screen = try resolveScreen(
        windowTitleHint: request.windowTitleHint, pidHint: effectivePidHint)
    } catch let problem as DotProblem where autoWakeCodes.contains(problem.code) {
      let woke = try wakeOrUnminimizeTarget(
        windowTitleHint: request.windowTitleHint, pidHint: effectivePidHint)
      _ = focusGuard.restoreIfTargetStoleFocus()
      guard woke else { throw problem }
      if problem.code == "chatgpt_not_running" {
        effectivePidHint = nil
      }
      screen = try resolveScreen(
        windowTitleHint: request.windowTitleHint, pidHint: effectivePidHint)
    }
    try dotRequire(
      canDriveChatGPTApp(screen.penetrated.appAX, userIdleThresholdSec: userIdleThresholdSec),
      "user_interacting",
      message: "User is actively interacting with ChatGPT.app"
    )

    // Pre-send quota & model lock check (respecting unlocked GPT-6.2 Sol free lane & opt-in fallback).
    // Defer pre-navigation quota enforcement when:
    //  (a) switching modes (e.g. currently on a paywalled Dot tab while requesting ChatGPT), OR
    //  (b) starting a brand-new ChatGPT free Sol chat while the currently open thread is a locked/paywalled
    //      old thread with no composer/model picker — so New Chat is opened first and the fresh chat's real
    //      quota is enforced immediately in postNavResolution before touching the composer.
    var effectiveModel = request.model
    let startingFreshFreeSolFromLockedThread =
      request.mode == .chatgpt
      && (request.conversation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
      && QuotaDetector.isFreeTierInstantSlug(request.model)
      && screen.quota.upgradeRequired
      && screen.composer == nil
      && screen.quota.models.isEmpty
    if screen.mode == request.mode && !startingFreshFreeSolFromLockedThread {
      let initialResolution = try validateQuotaBeforeSend(
        quota: screen.quota,
        requestedModel: effectiveModel,
        allowFreeFallback: request.allowFreeFallback
      )
      if let resolved = initialResolution.effectiveModel {
        effectiveModel = resolved
      }
    }

    // Refuse to interrupt an active generation.
    try dotRequire(
      !screen.isGenerating,
      "busy_or_draft",
      message: "ChatGPT is currently generating a response"
    )

    // Mode switch (Dot <-> ChatGPT) before conversation routing if needed.
    if screen.mode != request.mode {
      screen = try ensureMode(
        request.mode,
        on: screen,
        focusGuard: focusGuard,
        windowTitleHint: request.windowTitleHint,
        pidHint: effectivePidHint
      )
    }

    // Conversation routing (strictly pre-commit).
    if let targetConv = request.conversation?.trimmingCharacters(in: .whitespacesAndNewlines),
      !targetConv.isEmpty
    {
      if !conversationsMatch(current: screen.activeConversation, target: targetConv) {
        try switchToConversation(targetConv, on: screen)
        screen = try resolveScreen(
          windowTitleHint: request.windowTitleHint, pidHint: effectivePidHint)
      }
    } else if request.mode == .chatgpt {
      if let newBtn = selectNewChatButton(in: screen, project: request.project) {
        _ = axPress(newBtn)
        dotNap(0.45)
        _ = focusGuard.restoreIfTargetStoleFocus()
        screen = try resolveScreen(
          windowTitleHint: request.windowTitleHint, pidHint: effectivePidHint)
      }
    }

    // Re-validate quota & composer state after navigation.
    let postNavResolution = try validateQuotaBeforeSend(
      quota: screen.quota,
      requestedModel: effectiveModel,
      allowFreeFallback: request.allowFreeFallback
    )
    if let resolved = postNavResolution.effectiveModel {
      effectiveModel = resolved
    }
    try dotRequire(
      !screen.isGenerating,
      "busy_or_draft",
      message: "ChatGPT is currently generating a response"
    )
    try dotRequire(
      screen.composerDraftText == nil,
      "draft_present",
      message: "Unsent draft is present in ChatGPT composer"
    )
    if !attachments.isEmpty {
      screen = try resolveScreen(
        windowTitleHint: request.windowTitleHint,
        pidHint: effectivePidHint,
        attachmentFilenames: attachmentFilenames
      )
      try dotRequire(
        !screen.attachments.hasExistingAttachment,
        "existing_attachment",
        message:
          "Existing attachment or active upload is already present in ChatGPT composer; clear it before sending new attachments"
      )
    }

    // Optional model switch if requested and a model picker is exposed in the UI.
    if let requestedModel = effectiveModel?.trimmingCharacters(in: .whitespacesAndNewlines),
      !requestedModel.isEmpty,
      QuotaDetector.canonicalModelSlug(requestedModel) != "auto"
    {
      let downgradeCheck = QuotaDetector.detectModelDowngrade(
        requested: requestedModel, actual: screen.quota.activeModel)
      if downgradeCheck.downgraded || screen.quota.activeModel == nil {
        if let picker = screen.modelPickerButton {
          try selectModelViaPicker(
            picker: picker,
            requestedModel: requestedModel,
            windowTitleHint: request.windowTitleHint,
            pidHint: effectivePidHint
          )
          _ = focusGuard.restoreIfTargetStoleFocus()
          screen = try resolveScreen(
            windowTitleHint: request.windowTitleHint, pidHint: effectivePidHint)
        }
      }
    }

    guard let composer = screen.composer else {
      if screen.quota.upgradeRequired || screen.quota.exhausted {
        _ = try validateQuotaBeforeSend(
          quota: screen.quota,
          requestedModel: effectiveModel,
          allowFreeFallback: request.allowFreeFallback
        )
      }
      throw DotProblem("composer_not_ready", message: "ChatGPT composer is not available")
    }

    // Capture baseline state before inserting/sending.
    let baselineCount = screen.messages.count
    let baselineLastText = screen.messages.last?.text
    let baselineConversation = screen.activeConversation
    let baselineModel = screen.quota.activeModel
    let baselineImageCount = screen.conversationImageCount
    // Never leak outputDir into the prompt sent to ChatGPT.app.
    let outgoingPrompt =
      (request.expectImage == true)
      ? Self.imageGenerationPrompt(basePrompt: request.prompt, aspectRatio: request.aspectRatio)
      : request.prompt

    // When attachments are provided, attach and verify composer evidence BEFORE inserting text or sending.
    // On any failure, throw `attachment_attach_failed` (never silently drop attachments and send text-only).
    if !attachments.isEmpty {
      try attachFilesToComposer(
        attachments: attachments,
        pid: screen.penetrated.pid,
        appAX: screen.penetrated.appAX,
        composer: composer,
        baselineAttachments: screen.attachments,
        windowTitleHint: request.windowTitleHint,
        pidHint: effectivePidHint,
        focusGuard: focusGuard
      )
      _ = focusGuard.restoreIfTargetStoleFocus()
      screen = try resolveScreen(
        windowTitleHint: request.windowTitleHint,
        pidHint: effectivePidHint,
        attachmentFilenames: attachmentFilenames
      )
      guard let refreshedComposer = screen.composer else {
        throw DotProblem(
          "attachment_attach_failed",
          message: "ChatGPT composer disappeared after attaching files"
        )
      }
      try dotRequire(
        !screen.attachments.isUploading,
        "attachment_attach_failed",
        message: "Attachment upload is still in progress after attach wait window"
      )
      try populateComposer(
        pid: screen.penetrated.pid,
        appAX: screen.penetrated.appAX,
        composer: refreshedComposer,
        sendButtonEnabled: screen.sendButtonEnabled,
        prompt: outgoingPrompt,
        windowTitleHint: request.windowTitleHint,
        pidHint: effectivePidHint,
        focusGuard: focusGuard
      )
    } else {
      // Text-only fast path (unchanged): zero-flash direct AXValue write-first, then verified paste fallback.
      try populateComposer(
        pid: screen.penetrated.pid,
        appAX: screen.penetrated.appAX,
        composer: composer,
        sendButtonEnabled: screen.sendButtonEnabled,
        prompt: outgoingPrompt,
        windowTitleHint: request.windowTitleHint,
        pidHint: effectivePidHint,
        focusGuard: focusGuard
      )
    }
    _ = focusGuard.restoreIfTargetStoleFocus()

    // Wait briefly for Send button to become enabled (and ensure any attachment upload is settled).
    let readyTimeout: Double = attachments.isEmpty ? 3.5 : 6.0
    let readyScreen: ParsedDotScreen = try dotUntil(
      timeout: readyTimeout,
      pollInterval: 0.15,
      code: "send_button_not_ready",
      message: "ChatGPT Send button did not become enabled after entering prompt"
    ) {
      let live = try self.resolveScreen(
        windowTitleHint: request.windowTitleHint,
        pidHint: effectivePidHint,
        attachmentFilenames: attachmentFilenames
      )
      if live.quota.upgradeRequired || live.quota.exhausted {
        _ = try self.validateQuotaBeforeSend(
          quota: live.quota,
          requestedModel: effectiveModel,
          allowFreeFallback: request.allowFreeFallback
        )
      }
      if !attachments.isEmpty && live.attachments.isUploading {
        return nil
      }
      if live.sendButton != nil && live.sendButtonEnabled {
        return live
      }
      return nil
    }

    guard let sendBtn = readyScreen.sendButton, readyScreen.sendButtonEnabled else {
      throw DotProblem("send_button_not_ready", message: "Send button is unavailable or disabled")
    }

    // Final user-interaction yield check immediately before commit point.
    try dotRequire(
      canDriveChatGPTApp(
        readyScreen.penetrated.appAX, userIdleThresholdSec: userIdleThresholdSec),
      "user_interacting",
      message: "User interacted with ChatGPT.app right before send"
    )

    // =========================================================================
    // COMMIT-POINT IRON RULE:
    // Invoke `onCommitPoint()` STRICTLY BEFORE triggering `AXPress` on Send.
    // Any failure after this callback returns MUST transition to `unconfirmed`.
    // =========================================================================
    try onCommitPoint()

    let pressed = axPress(sendBtn, timeout: 1.5)
    _ = focusGuard.restoreIfTargetStoleFocus()
    if !pressed {
      throw DotProblem(
        "post_send_unconfirmed",
        message: "AXPress on Send returned failure after commit point; inspect ChatGPT before retrying"
      )
    }

    // Confirm post-send transition (generation started, draft cleared, or message added).
    let confirmed: ParsedDotScreen
    do {
      confirmed = try dotUntil(
        timeout: 4.0,
        pollInterval: 0.18,
        code: "post_send_unconfirmed",
        message: "Send was pressed after commit point but submission state could not be confirmed"
      ) {
        guard
          let live = try? self.resolveScreen(
            windowTitleHint: request.windowTitleHint, pidHint: effectivePidHint)
        else { return nil }
        if live.isGenerating { return live }
        if live.messages.count > baselineCount { return live }
        if live.composerDraftText == nil && !live.sendButtonEnabled { return live }
        if live.quota.exhausted || live.quota.upgradeRequired { return live }
        return nil
      }
    } catch let p as DotProblem {
      throw p
    } catch {
      throw DotProblem(
        "post_send_unconfirmed",
        message: "Error confirming send after commit point: \(error.localizedDescription)"
      )
    }

    _ = focusGuard.restoreIfTargetStoleFocus()

    return DotSendResult(
      conversation: confirmed.activeConversation ?? baselineConversation,
      actualModel: confirmed.quota.activeModel ?? baselineModel,
      baselineMessageCount: baselineCount,
      baselineLastText: baselineLastText,
      baselineImageCount: baselineImageCount,
      sentAt: Date().timeIntervalSince1970
    )
  }

  public func extractLatestReply(
    conversation: String?,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotReplySnapshot {
    try extractLatestReply(
      conversation: conversation,
      expectImage: false,
      windowTitleHint: windowTitleHint,
      pidHint: pidHint
    )
  }

  public func extractLatestReply(
    conversation: String?,
    expectImage: Bool,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotReplySnapshot {
    let screen = try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)
    return makeReplySnapshot(
      from: screen,
      requestedConversation: conversation,
      expectImage: expectImage
    )
  }

  /// Extracts newly generated images from the latest assistant turn as local PNGs (`0600`).
  /// Strategy 1: Native Download button (`~/Downloads` diff + PNG normalization).
  /// Strategy 2: Precision window crop via ScreenCaptureKit `SCScreenshotManager` (no full-window fakes).
  public func extractGeneratedImages(
    jobID: String,
    baselineImageCount: Int,
    imagesDir: URL,
    outputDir: String?,
    windowTitleHint: String?,
    pidHint: Int32?
  ) -> (images: [DotGeneratedImage], imageError: String?) {
    let screen: ParsedDotScreen
    do {
      screen = try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)
    } catch let problem as DotProblem {
      if problem.code == "chatgpt_window_minimized" {
        return ([], "chatgpt_window_minimized_cannot_capture")
      }
      return ([], problem.code)
    } catch {
      return ([], "image_capture_failed")
    }

    let candidates: [AXUIElement] = {
      if !screen.latestAssistantImageCandidates.isEmpty {
        return screen.latestAssistantImageCandidates
      }
      if screen.conversationImageCandidates.count > max(0, baselineImageCount) {
        return Array(screen.conversationImageCandidates.dropFirst(max(0, baselineImageCount)))
      }
      return []
    }()

    guard !candidates.isEmpty else {
      return ([], "no_generated_image_found")
    }

    let fm = FileManager.default
    let safeJobID = Self.sanitizeImageFileToken(jobID, fallback: "job")
    let jobImagesDir = imagesDir.appendingPathComponent(safeJobID, isDirectory: true)
    do {
      try fm.createDirectory(
        at: jobImagesDir,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700]
      )
    } catch {
      return ([], "image_storage_failed")
    }

    let focusGuard = BackgroundFocusGuard.capture(targetBundleID: bundleID)
    defer { _ = focusGuard.restoreIfTargetStoleFocus() }

    let stopRoot = screen.conversationGroup ?? screen.penetrated.webArea
    let targetWindowID = findMatchingWindowID(
      pid: screen.penetrated.pid,
      expectedBounds: screen.penetrated.windowBounds
    )
    let shortID = String(safeJobID.prefix(8))
    var savedImages: [DotGeneratedImage] = []

    for (offset, imageEl) in candidates.enumerated() {
      let index = offset + 1
      let destURL = jobImagesDir.appendingPathComponent("image-\(index).png")

      // Strategy 1: Native download button (preferred when available).
      var captured: (pngData: Data, width: Int, height: Int, source: String)?
      if let downloadBtn = findNearbyDownloadButton(for: imageEl, stopAt: stopRoot) {
        if let downloaded = tryCaptureViaNativeDownload(button: downloadBtn) {
          captured = (downloaded.pngData, downloaded.width, downloaded.height, "download")
        }
      }

      // Strategy 2: Precision window crop via ScreenCaptureKit.
      if captured == nil,
        let windowID = targetWindowID,
        let pos = axPoint(imageEl, kAXPositionAttribute),
        let sz = axSize(imageEl, kAXSizeAttribute),
        Self.isGeneratedImageCandidate(width: Double(sz.width), height: Double(sz.height))
      {
        let imageRect = CGRect(origin: pos, size: sz)
        if let cropped = tryCaptureViaWindowCrop(windowID: windowID, screenRect: imageRect) {
          captured = (cropped.pngData, cropped.width, cropped.height, "window_crop")
        }
      }

      guard let result = captured else { continue }
      guard (try? result.pngData.write(to: destURL, options: .atomic)) != nil else { continue }
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destURL.path)

      var copiedToPath: String?
      if let outputDir = outputDir?.trimmingCharacters(in: .whitespacesAndNewlines),
        !outputDir.isEmpty
      {
        let outDirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        let copyURL = Self.nextCollisionSafeImageURL(
          in: outDirURL, baseName: "dotcrew-\(shortID)-\(index)", ext: "png")
        if (try? result.pngData.write(to: copyURL, options: .atomic)) != nil {
          try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copyURL.path)
          copiedToPath = copyURL.path
        }
      }

      let digest = SHA256.hash(data: result.pngData).map { String(format: "%02x", $0) }.joined()
      savedImages.append(
        DotGeneratedImage(
          path: destURL.path,
          filename: destURL.lastPathComponent,
          mimeType: "image/png",
          width: result.width,
          height: result.height,
          sizeBytes: Int64(result.pngData.count),
          sha256: digest,
          captureSource: result.source,
          copiedTo: copiedToPath
        )
      )
    }

    if savedImages.isEmpty {
      let reason =
        targetWindowID == nil ? "chatgpt_window_minimized_cannot_capture" : "image_capture_failed"
      return ([], reason)
    }
    return (savedImages, nil)
  }

  public func recoverReadOnly(
    conversation: String?,
    prompt: String,
    allowSwitch: Bool,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotRecoveryResult {
    // STRICTLY READ-ONLY WITH RESPECT TO SENDING: never writes composer or presses Send.
    var screen = try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)

    if allowSwitch,
      let targetConv = conversation?.trimmingCharacters(in: .whitespacesAndNewlines),
      !targetConv.isEmpty,
      !conversationsMatch(current: screen.activeConversation, target: targetConv)
    {
      let focusGuard = BackgroundFocusGuard.capture(targetBundleID: bundleID)
      defer { _ = focusGuard.restoreIfTargetStoleFocus() }
      if (try? switchToConversation(targetConv, on: screen)) != nil {
        screen = try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)
      }
    }

    let isGenerating = screen.isGenerating
    let typingActive = screen.typingIndicatorActive
    let normTarget = normalizePromptForMatch(prompt)

    // Locate the latest user turn matching `prompt` (or fallback to last user turn in Dot mode when prompt empty).
    let matchedIndex: Int? = {
      if !normTarget.isEmpty {
        return screen.messages.lastIndex(where: { turn in
          turn.isUser && promptMatches(candidate: turn.text, targetNormalized: normTarget)
        })
      }
      if screen.mode == .dot {
        return screen.messages.lastIndex(where: \.isUser)
      }
      return nil
    }()

    if let promptIndex = matchedIndex {
      let afterTurns = screen.messages[(promptIndex + 1)...]
      let assistantTurns = afterTurns.prefix(while: { !$0.isUser })
      let merged = Self.mergeDotAssistantBubbles(assistantTurns.map(\.text))

      if let combinedReply = merged.text, !combinedReply.isEmpty {
        if isGenerating {
          return DotRecoveryResult(
            found: true,
            isGenerating: true,
            conversation: screen.activeConversation,
            answer: nil,
            partialAnswer: combinedReply,
            actualModel: screen.quota.activeModel,
            quota: screen.quota,
            reason: "prompt_found_still_generating",
            typingIndicatorActive: typingActive,
            bubbleCount: merged.bubbleCount
          )
        }
        return DotRecoveryResult(
          found: true,
          isGenerating: false,
          conversation: screen.activeConversation,
          answer: combinedReply,
          partialAnswer: nil,
          actualModel: screen.quota.activeModel,
          quota: screen.quota,
          reason: "recovered_verified_reply",
          typingIndicatorActive: typingActive,
          bubbleCount: merged.bubbleCount
        )
      }

      return DotRecoveryResult(
        found: true,
        isGenerating: isGenerating,
        conversation: screen.activeConversation,
        answer: nil,
        partialAnswer: nil,
        actualModel: screen.quota.activeModel,
        quota: screen.quota,
        reason: isGenerating ? "prompt_found_waiting_for_tokens" : "prompt_found_no_reply_yet",
        typingIndicatorActive: typingActive,
        bubbleCount: 0
      )
    }

    return DotRecoveryResult(
      found: false,
      isGenerating: isGenerating,
      conversation: screen.activeConversation,
      answer: nil,
      partialAnswer: nil,
      actualModel: screen.quota.activeModel,
      quota: screen.quota,
      reason: "prompt_not_found_in_visible_conversation",
      typingIndicatorActive: typingActive,
      bubbleCount: 0
    )
  }

  public func stopGeneration(
    conversation: String?,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotReplySnapshot {
    let focusGuard = BackgroundFocusGuard.capture(targetBundleID: bundleID)
    defer { _ = focusGuard.restoreIfTargetStoleFocus() }

    let screen = try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)
    if let stopBtn = screen.stopButton {
      _ = axPress(stopBtn, timeout: 1.2)
      _ = focusGuard.restoreIfTargetStoleFocus()
      let deadline = dotUptime() + 1.8
      while dotUptime() < deadline {
        dotNap(0.15)
        if let refreshed = try? resolveScreen(
          windowTitleHint: windowTitleHint, pidHint: pidHint),
          !refreshed.isGenerating
        {
          return makeReplySnapshot(from: refreshed, requestedConversation: conversation)
        }
      }
    }
    let latest = (try? resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)) ?? screen
    return makeReplySnapshot(from: latest, requestedConversation: conversation)
  }

  // MARK: - Pure Static Testable Helpers (Typing, Delivery Failure, Multi-Bubble, Model Filter, Code Newlines)

  /// Detects a transient send/delivery failure badge on the latest user message bubble
  /// (e.g. `未送达` / `消息发送失败` / `Not delivered` / `Failed to send`).
  /// Callers MUST pass ONLY the latest turn when `messages.last?.isUser == true` so historical
  /// failed bubbles earlier in a long thread never false-trigger.
  public static func detectDeliveryFailure(latestUserText: String?) -> String? {
    guard let raw = latestUserText?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty
    else { return nil }
    let lower = raw.lowercased()
    let failureCues: [String] = [
      "未送达",
      "未送達",
      "消息发送失败",
      "消息發送失敗",
      "未发送成功",
      "未發送成功",
      "not delivered",
      "failed to send",
      "message failed to send",
    ]
    if failureCues.contains(where: { lower.contains($0) }) {
      return "Message delivery failed (未送达 / 消息发送失败)"
    }
    return nil
  }

  /// Detects text cues indicating ChatGPT is still actively generating an image.
  public static func isImageGeneratingText(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 200 else { return false }
    let lower = trimmed.lowercased()
    let cues: [String] = [
      "creating image",
      "generating image",
      "getting started",
      "正在创建图片",
      "正在生成图片",
      "图片生成中",
      "正在绘图",
    ]
    return cues.contains(where: { lower.contains($0) })
  }

  /// Detects a native image download/save button label while rejecting unrelated nav/app labels.
  public static func isDownloadImageButtonLabel(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    guard !lower.isEmpty, lower.count <= 48 else { return false }
    let excluded: [String] = [
      "desktop", "macos", "windows", "app", "应用", "客户端", "桌面版",
      "pdf", "audio", "video", "音频", "视频", "chat", "history", "聊天记录",
      "export", "导出", "transcript",
    ]
    if excluded.contains(where: { lower.contains($0) }) {
      return false
    }
    let exactLabels: Set<String> = [
      "download",
      "download image",
      "save image",
      "download png",
      "下载",
      "下载图片",
      "保存图片",
      "下载原图",
      "保存原图",
    ]
    if exactLabels.contains(lower) {
      return true
    }
    return lower.contains("download image")
      || lower.contains("save image")
      || lower.contains("下载图片")
      || lower.contains("保存图片")
  }

  /// Returns true when an AX image rectangle is large enough to be a generated image rather than an avatar/icon.
  public static func isGeneratedImageCandidate(width: Double, height: Double) -> Bool {
    width >= 128 && height >= 128
  }

  /// Builds the outgoing prompt sent to ChatGPT.app for image generation.
  /// Appends a concise aspect ratio hint when present; NEVER includes `outputDir`.
  public static func imageGenerationPrompt(basePrompt: String, aspectRatio: String?) -> String {
    let trimmedBase = basePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let ratio = aspectRatio?.trimmingCharacters(in: .whitespacesAndNewlines), !ratio.isEmpty
    else {
      return trimmedBase
    }
    return "\(trimmedBase)\n\nAspect ratio: \(ratio)"
  }

  /// Detects live Dot / ChatGPT typing or thinking status indicators from non-message UI chrome texts.
  public static func detectTypingIndicator(in chromeTexts: [String]) -> Bool {
    let progressiveSignals: [String] = [
      "正在输入",
      "正在輸入",
      "输入中",
      "輸入中",
      "正在思考",
      "思考中",
      "正在回复",
      "正在回覆",
      "正在生成",
      "正在处理",
      "正在處理",
      "is typing",
      "are typing",
      "typing…",
      "typing...",
      "is thinking",
      "thinking…",
      "thinking...",
      "generating…",
      "generating...",
      "responding…",
      "responding...",
    ]
    for raw in chromeTexts {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, trimmed.count <= 120 else { continue }
      let lower = trimmed.lowercased()
      if progressiveSignals.contains(where: { lower.contains($0) }) {
        return true
      }
    }
    return false
  }

  /// Merges consecutive Dot assistant bubbles after the last user turn, trimming, skipping empties,
  /// deduplicating identical strings in chronological order, and joining with `"\n\n"`.
  public static func mergeDotAssistantBubbles(_ bubbles: [String]) -> (text: String?, bubbleCount: Int) {
    var seen: Set<String> = []
    var unique: [String] = []
    for raw in bubbles {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      if seen.insert(trimmed).inserted {
        unique.append(trimmed)
      }
    }
    guard !unique.isEmpty else { return (nil, 0) }
    return (unique.joined(separator: "\n\n"), unique.count)
  }

  /// Determines whether an AX button/popup label represents a genuine model picker rather than a
  /// Dot task-card / activity button (e.g. `"Task · Astra 6.2 AutoLoop"`).
  public static func isModelPickerButtonLabel(
    _ label: String,
    domId: String = "",
    mode: DotMode? = nil
  ) -> Bool {
    let lowerDom = domId.lowercased()
    let hasExplicitDomID =
      lowerDom.contains("model-switcher") || lowerDom.contains("model-selector")
    if hasExplicitDomID {
      return true
    }

    let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    if lower.isEmpty || trimmed.count > 48 {
      return false
    }
    // Reject Dot task cards, activity items, mode switchers, and project menus.
    if trimmed.contains("·") || trimmed.contains("•") || lower.contains("autoloop")
      || lower.contains("auto loop") || lower.contains("切换模式") || lower.contains("switch mode")
      || lower.contains("项目操作") || lower.contains("标记为已完成") || lower.contains("mark as done")
    {
      return false
    }

    let hasExplicitModelWord = lower.contains("模型") || lower.contains("model")
    if mode == .dot {
      // Dot mode does not expose an unlabeled persona/task pill as a model picker;
      // require an explicit model-selector label (or explicit DOM ID handled above).
      return hasExplicitModelWord
    }

    if hasExplicitModelWord || lower.hasPrefix("gpt-") {
      return true
    }
    // Whole-word token match so conversation titles like "resolve bug" or task badges
    // are never mistaken for the model picker button.
    let tokens = Set(
      lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    )
    return !tokens.isDisjoint(with: ["astra", "sol", "terra", "instant", "thinking", "fast"])
  }

  /// Joins AX text segments collected inside a code block while preserving explicit newline nodes
  /// and guaranteeing single-line `// ...` comments never merge onto the following code token/line.
  public static func joinAXCodeLines(_ segments: [String]) -> String {
    guard !segments.isEmpty else { return "" }
    let normalized = segments.map {
      $0.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
    let hasExplicitNewlines = normalized.contains { $0.contains("\n") }

    if hasExplicitNewlines {
      var out = ""
      for seg in normalized {
        guard !seg.isEmpty else { continue }
        if !out.isEmpty && !out.hasSuffix("\n") && !seg.hasPrefix("\n") {
          let currentLine = lastLine(of: out)
          if lineHasActiveSingleLineComment(currentLine)
            && !isBareCommentPrefix(currentLine)
            && !(seg.first?.isWhitespace ?? false)
          {
            out += "\n"
          }
        }
        out += seg
      }
      return trimOuterEmptyLines(out)
    }

    // No explicit "\n" tokens were exposed by Chromium AX. Decide between standalone code lines
    // vs inline syntax-highlighted tokens while ALWAYS enforcing a newline after a `//` comment line.
    let nonEmpty = normalized.filter { !$0.isEmpty }
    guard !nonEmpty.isEmpty else { return "" }

    let looksInlineTokenized = nonEmpty.contains { seg in
      let trimmed = seg.trimmingCharacters(in: .whitespaces)
      if trimmed.isEmpty { return true }
      // Trailing spaces (e.g. `"const "`, `"return "`) or short operator/delimiter tokens indicate inline spans.
      if seg.hasSuffix(" ") { return true }
      if trimmed.count == 1 && ["(", ")", "{", "}", "[", "]", ";", ",", ".", ":", "="].contains(trimmed) {
        return true
      }
      return false
    }

    if !looksInlineTokenized {
      return trimOuterEmptyLines(nonEmpty.joined(separator: "\n"))
    }

    var out = ""
    for seg in nonEmpty {
      if !out.isEmpty && !out.hasSuffix("\n") {
        let currentLine = lastLine(of: out)
        if lineHasActiveSingleLineComment(currentLine)
          && !isBareCommentPrefix(currentLine)
          && !(seg.first?.isWhitespace ?? false)
        {
          out += "\n"
        }
      }
      out += seg
    }
    return trimOuterEmptyLines(out)
  }

  private static func lastLine(of text: String) -> String {
    if let idx = text.lastIndex(of: "\n") {
      return String(text[text.index(after: idx)...])
    }
    return text
  }

  private static func isBareCommentPrefix(_ line: String) -> Bool {
    let t = line.trimmingCharacters(in: .whitespaces)
    return t == "//" || t == "///" || t == "#" || t == "--"
  }

  private static func lineHasActiveSingleLineComment(_ line: String) -> Bool {
    var searchStart = line.startIndex
    while let range = line.range(of: "//", range: searchStart..<line.endIndex) {
      // Ignore URL schemes like http://, https://, ui://, app://, file://, ws://
      if range.lowerBound > line.startIndex {
        let prevIdx = line.index(before: range.lowerBound)
        if line[prevIdx] == ":" {
          searchStart = range.upperBound
          continue
        }
      }
      return true
    }
    return false
  }

  private static func trimOuterEmptyLines(_ text: String) -> String {
    var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
      lines.removeFirst()
    }
    while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
      lines.removeLast()
    }
    return lines.joined(separator: "\n")
  }

  // MARK: - Window Discovery & HitTest -> AXWebArea Penetration

  private func runningTargetApps(pidHint: Int32?) -> [NSRunningApplication] {
    let all = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
      .filter { !$0.isTerminated }
    if let pidHint {
      return all.filter { $0.processIdentifier == pidHint }
    }
    if let pinned = effectivePinConfig().profile {
      return all.filter { app in
        let info = Self.extractProfileInfo(from: Self.processArguments(for: app.processIdentifier))
        return Self.matchesTargetProfile(pinned, profileID: info.profileID, userDataDir: info.userDataDir)
      }
    }
    return all
  }

  private func enumerateCandidateWindows(
    apps: [NSRunningApplication],
    windowTitleHint: String?
  ) -> (candidates: [CandidateWindow], sawMinimizedWindow: Bool, minimizedTitles: [String]) {
    let pids = Set(apps.map(\.processIdentifier))
    let cgList =
      (CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
      ) as? [[String: Any]]) ?? []

    var candidates: [CandidateWindow] = []
    var seenKeys: Set<String> = []
    var sawMinimizedWindow = false
    var minimizedTitles: [String] = []

    // 1. Primary source: CGWindowListCopyWindowInfo (gives exact screen bounds & z-order).
    for (idx, w) in cgList.enumerated() {
      let layer = w[kCGWindowLayer as String] as? Int ?? -1
      guard layer == 0 else { continue }
      let ownerPID = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
      guard pids.contains(ownerPID) else { continue }
      var rect = CGRect.zero
      if let b = w[kCGWindowBounds as String] as? [String: Any] {
        CGRectMakeWithDictionaryRepresentation(b as CFDictionary, &rect)
      }
      guard rect.width >= 120, rect.height >= 120 else { continue }
      let title = (w[kCGWindowName as String] as? String) ?? ""
      let appAX = AXUIElementCreateApplication(ownerPID)
      AXUIElementSetMessagingTimeout(appAX, 1.8)
      let key = "\(ownerPID):\(Int(rect.origin.x)):\(Int(rect.origin.y)):\(Int(rect.width)):\(Int(rect.height))"
      if seenKeys.insert(key).inserted {
        candidates.append(
          CandidateWindow(
            pid: ownerPID,
            appAX: appAX,
            axWindow: nil,
            title: title,
            bounds: rect,
            zOrder: idx
          ))
      }
    }

    // 2. Supplement with AXWindows (in case CGWindowList missed an off-space or unnamed window).
    for app in apps {
      let pid = app.processIdentifier
      let appAX = AXUIElementCreateApplication(pid)
      AXUIElementSetMessagingTimeout(appAX, 1.8)
      guard let axWins = axAttr(appAX, kAXWindowsAttribute) as? [AXUIElement] else { continue }
      for win in axWins {
        if axBool(win, kAXMinimizedAttribute) == true {
          sawMinimizedWindow = true
          let minTitle = axString(win, kAXTitleAttribute)
            .trimmingCharacters(in: .whitespacesAndNewlines)
          if !minTitle.isEmpty {
            minimizedTitles.append(minTitle)
          }
          continue
        }
        guard let pos = axPoint(win, kAXPositionAttribute),
          let sz = axSize(win, kAXSizeAttribute),
          sz.width >= 120, sz.height >= 120
        else { continue }
        let rect = CGRect(origin: pos, size: sz)
        let title = axString(win, kAXTitleAttribute)
        let key = "\(pid):\(Int(rect.origin.x)):\(Int(rect.origin.y)):\(Int(rect.width)):\(Int(rect.height))"
        if seenKeys.insert(key).inserted {
          candidates.append(
            CandidateWindow(
              pid: pid,
              appAX: appAX,
              axWindow: win,
              title: title,
              bounds: rect,
              zOrder: 10000 + candidates.count
            ))
        }
      }
    }

    let hintLower = windowTitleHint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

    let sorted = candidates.sorted { lhs, rhs in
      let lhsScore = windowPriorityScore(lhs, hintLower: hintLower)
      let rhsScore = windowPriorityScore(rhs, hintLower: hintLower)
      if lhsScore != rhsScore { return lhsScore > rhsScore }
      return lhs.zOrder < rhs.zOrder
    }
    return (sorted, sawMinimizedWindow, minimizedTitles)
  }

  private func windowPriorityScore(_ w: CandidateWindow, hintLower: String?) -> Int {
    let t = w.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    var score = 0
    if let hint = hintLower, !hint.isEmpty {
      if t == hint { score += 10_000 }
      else if t.contains(hint) { score += 5_000 }
    } else {
      if t == "dot" { score += 500 }
      else if t.contains("dot") { score += 300 }
      else if t.contains("chatgpt") { score += 200 }
    }
    // Slight preference for larger primary windows.
    score += min(100, Int((w.bounds.width * w.bounds.height) / 50_000))
    return score
  }

  private func hitTestGrid(for rect: CGRect) -> [CGPoint] {
    let minX = rect.minX + 14
    let maxX = max(minX, rect.maxX - 14)
    let minY = rect.minY + 42
    let maxY = max(minY, rect.maxY - 14)

    func clamp(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(
        x: min(max(x, minX), maxX),
        y: min(max(y, minY), maxY)
      )
    }

    return [
      // Left sidebar strip (most reliable hit into app-shell-sidebar -> AXWebArea)
      clamp(rect.minX + 120, rect.minY + 260),
      clamp(rect.minX + 90, rect.minY + 140),
      clamp(rect.minX + 120, rect.minY + rect.height * 0.55),
      // Center conversation pane
      clamp(rect.minX + rect.width * 0.50, rect.minY + rect.height * 0.45),
      clamp(rect.minX + rect.width * 0.50, rect.minY + rect.height * 0.30),
      clamp(rect.minX + rect.width * 0.50, rect.minY + rect.height * 0.68),
      // Lower composer / paywall banner strip
      clamp(rect.minX + rect.width * 0.50, rect.maxY - 70),
      clamp(rect.minX + rect.width * 0.50, rect.maxY - 115),
      clamp(rect.minX + rect.width * 0.40, rect.maxY - 70),
      // Additional interior points (handles hidden sidebar / narrow split)
      clamp(rect.minX + rect.width * 0.65, rect.minY + rect.height * 0.45),
      clamp(rect.minX + rect.width * 0.30, rect.minY + 110),
      clamp(rect.minX + rect.width * 0.78, rect.minY + rect.height * 0.50),
    ]
  }

  private func penetrateWebArea(candidate: CandidateWindow) -> (
    penetrated: PenetratedWebArea?, sawUnmaterializedScrollArea: Bool
  ) {
    var sawUnmaterializedScrollArea = false
    var fallbackEmptyWebArea: PenetratedWebArea?

    for pt in hitTestGrid(for: candidate.bounds) {
      var hitRef: AXUIElement?
      let status = AXUIElementCopyElementAtPosition(
        candidate.appAX, Float(pt.x), Float(pt.y), &hitRef)
      guard status == .success, let hit = hitRef else { continue }

      let hitRole = axString(hit, kAXRoleAttribute)
      if hitRole == kAXScrollAreaRole && axChildren(hit).isEmpty {
        sawUnmaterializedScrollArea = true
      }

      var current: AXUIElement? = hit
      for hop in 0..<maxParentHops {
        guard let node = current else { break }
        let role = axString(node, kAXRoleAttribute)
        if role == "AXWebArea" {
          let webTitle = axString(node, kAXTitleAttribute)
          let webURL = axURLString(node)
          let effectiveTitle = !candidate.title.isEmpty ? candidate.title : webTitle
          let result = PenetratedWebArea(
            pid: candidate.pid,
            appAX: candidate.appAX,
            windowTitle: effectiveTitle,
            windowBounds: candidate.bounds,
            webArea: node,
            webAreaTitle: webTitle,
            webAreaURL: webURL,
            hops: hop
          )
          if !axChildren(node).isEmpty {
            return (result, sawUnmaterializedScrollArea)
          }
          if fallbackEmptyWebArea == nil {
            fallbackEmptyWebArea = result
          }
          break
        }
        if role == kAXScrollAreaRole && axChildren(node).isEmpty {
          sawUnmaterializedScrollArea = true
        }
        current = axParent(node)
      }
    }

    // Fallback: bounded top-down check if AXWindow happened to expose AXWebArea directly.
    if let win = candidate.axWindow {
      var queue: [(AXUIElement, Int)] = [(win, 0)]
      var idx = 0
      while idx < queue.count && idx < 80 {
        let (node, depth) = queue[idx]
        idx += 1
        let role = axString(node, kAXRoleAttribute)
        if role == "AXWebArea", !axChildren(node).isEmpty {
          let webTitle = axString(node, kAXTitleAttribute)
          return (
            PenetratedWebArea(
              pid: candidate.pid,
              appAX: candidate.appAX,
              windowTitle: !candidate.title.isEmpty ? candidate.title : webTitle,
              windowBounds: candidate.bounds,
              webArea: node,
              webAreaTitle: webTitle,
              webAreaURL: axURLString(node),
              hops: depth
            ),
            sawUnmaterializedScrollArea
          )
        }
        if depth < 7 {
          for child in axChildren(node) {
            queue.append((child, depth + 1))
          }
        }
      }
    }

    if let empty = fallbackEmptyWebArea, !sawUnmaterializedScrollArea {
      return (empty, false)
    }
    return (nil, sawUnmaterializedScrollArea)
  }

  private func resolveScreen(
    windowTitleHint: String?,
    pidHint: Int32?,
    attachmentFilenames: Set<String> = []
  ) throws -> ParsedDotScreen {
    try dotRequire(
      AXIsProcessTrusted(),
      "accessibility_required",
      message: "macOS Accessibility permission is required"
    )
    let apps = runningTargetApps(pidHint: pidHint)
    let pin = effectivePinConfig()
    let notRunningMessage: String = {
      if let pidHint {
        return "No running ChatGPT.app (\(bundleID)) process matched pid \(pidHint)"
      }
      if let pinned = pin.profile {
        let label = pin.alias.map { "\($0) (\(pinned))" } ?? pinned
        return "Pinned ChatGPT.app instance '\(label)' is not running"
      }
      return "ChatGPT.app (\(bundleID)) is not running"
    }()
    try dotRequire(
      !apps.isEmpty,
      "chatgpt_not_running",
      message: notRunningMessage
    )

    let enumerated = enumerateCandidateWindows(apps: apps, windowTitleHint: windowTitleHint)
    let candidates = enumerated.candidates
    if candidates.isEmpty {
      if enumerated.sawMinimizedWindow {
        var details: [String: String] = ["bundle_id": bundleID]
        if let pid = pidHint ?? apps.first?.processIdentifier {
          details["pid"] = String(pid)
        }
        if !enumerated.minimizedTitles.isEmpty {
          details["minimized_titles"] = enumerated.minimizedTitles.joined(separator: ",")
        }
        throw DotProblem(
          "chatgpt_window_minimized",
          message:
            "ChatGPT.app window is minimized; unminimize or focus the window so Accessibility can inspect it",
          details: details
        )
      }
      throw DotProblem(
        "window_not_found",
        message: "No visible ChatGPT.app window found"
      )
    }

    var sawUnmaterialized = false
    for candidate in candidates {
      let attempt = penetrateWebArea(candidate: candidate)
      if attempt.sawUnmaterializedScrollArea {
        sawUnmaterialized = true
      }
      if let penetrated = attempt.penetrated {
        return parseWebArea(penetrated, targetAttachmentFilenames: attachmentFilenames)
      }
    }

    throw DotProblem(
      "ax_tree_not_materialized",
      message: sawUnmaterialized
        ? "ChatGPT.app AX tree is not materialized (all hit tests landed on empty AXScrollArea)"
        : "Unable to penetrate ChatGPT.app AXWebArea via HitTest grid",
      details: [
        "bundle_id": bundleID,
        "candidate_windows": String(candidates.count),
      ]
    )
  }

  // MARK: - Semantic AXWebArea Parsing

  private func parseWebArea(
    _ penetrated: PenetratedWebArea,
    targetAttachmentFilenames: Set<String> = []
  ) -> ParsedDotScreen {
    var hasSidebar = false
    var modeSwitcher: AXUIElement?
    var newChatButtons: [(title: String, element: AXUIElement, enabled: Bool)] = []
    var sidebarConversations: [(title: String, element: AXUIElement)] = []

    var conversationGroup: AXUIElement?
    var articleElements: [AXUIElement] = []

    var composer: AXUIElement?
    var composerIsProseMirror = false
    var sendButton: AXUIElement?
    var sendButtonEnabled = false
    var stopButton: AXUIElement?
    var modelPickerButton: AXUIElement?
    var modelPickerExplicit = false
    var activeModelHint: String?
    var menuItems: [ModelMenuItemInput] = []
    var chromeTexts: [String] = []
    var errorBanner: String?
    var modalDialogTitle: String?
    var hasDotControls = false

    let maxNodes = 6500
    let maxDepth = 42
    var visited = 0

    func recordChromeText(_ text: String) {
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      chromeTexts.append(trimmed)
      if errorBanner == nil && looksLikeErrorBanner(trimmed) {
        errorBanner = trimmed
      }
    }

    func walk(
      _ node: AXUIElement,
      depth: Int,
      inSidebar: Bool,
      inConversation: Bool,
      inMenu: Bool,
      inDotPanel: Bool
    ) {
      guard visited < maxNodes, depth <= maxDepth else { return }
      visited += 1

      let role = axString(node, kAXRoleAttribute)
      let subrole = axString(node, kAXSubroleAttribute)
      let domId = axString(node, "AXDOMIdentifier")
      let title = axString(node, kAXTitleAttribute)
      let desc = axString(node, kAXDescriptionAttribute)
      let label = !title.isEmpty ? title : desc
      let enabled = axBool(node, kAXEnabledAttribute) ?? true

      // 1. Sidebar subtree (`app-shell-sidebar`)
      let nowInSidebar = inSidebar || domId == "app-shell-sidebar"
      if domId == "app-shell-sidebar" {
        hasSidebar = true
      }

      if nowInSidebar {
        if role == kAXPopUpButtonRole && isModeSwitcherLabel(label) {
          modeSwitcher = node
        } else if role == kAXButtonRole && isNewChatLabel(label) {
          newChatButtons.append((title: label, element: node, enabled: enabled))
        } else if role == kAXButtonRole && isSidebarConversationButton(label: label) {
          sidebarConversations.append((title: label, element: node))
        } else if role == kAXStaticTextRole || role == kAXButtonRole {
          let val = axString(node, kAXValueAttribute)
          if QuotaDetector.looksLikeQuotaBanner(label) {
            recordChromeText(label)
          } else if QuotaDetector.looksLikeQuotaBanner(val) {
            recordChromeText(val)
          }
        }
        for child in axChildren(node) {
          walk(
            child,
            depth: depth + 1,
            inSidebar: true,
            inConversation: false,
            inMenu: inMenu,
            inDotPanel: false
          )
        }
        return
      }

      // 2. Detect Dot controls / profile panel cues & blocking modal dialogs (ZH + EN)
      let lowerLabel = label.lowercased()
      if lowerLabel.contains("dot 控件") || lowerLabel.contains("dot 面板")
        || lowerLabel.contains("你的 dot") || lowerLabel.contains("dot controls")
        || lowerLabel.contains("dot panel") || lowerLabel.contains("your dot")
      {
        hasDotControls = true
      }
      let nowInDotPanel =
        inDotPanel
        || lowerLabel.contains("dot 面板") || lowerLabel.contains("dot panel")
        || lowerLabel == "活动历史记录" || lowerLabel == "activity history"

      if modalDialogTitle == nil && subrole == "AXApplicationDialog" {
        let dialogLabel = !label.isEmpty ? label : "dialog"
        modalDialogTitle = dialogLabel
      }

      // 3. Open menus (model picker dropdown, etc. — exclude mode switcher menu)
      let isMenuRoot = (role == kAXMenuRole || subrole == "AXMenu")
      let nowInMenu =
        inMenu || (isMenuRoot && !isModeSwitcherLabel(label))
      if isMenuRoot && isModeSwitcherLabel(label) {
        return
      }
      if nowInMenu && (role == kAXMenuItemRole || role == kAXButtonRole || role == kAXCheckBoxRole) {
        let val = axString(node, kAXValueAttribute)
        let selected = axBool(node, kAXSelectedAttribute) ?? false
        if !title.isEmpty || !desc.isEmpty || !val.isEmpty {
          menuItems.append(
            ModelMenuItemInput(
              title: title,
              description: desc,
              enabled: enabled,
              selected: selected,
              value: val
            ))
        }
      }

      // 4. Conversation container & message articles
      var nowInConversation = inConversation
      if role == kAXGroupRole && isConversationGroupLabel(label) {
        conversationGroup = node
        nowInConversation = true
      }

      if subrole == "AXDocumentArticle" {
        articleElements.append(node)
        // Do NOT treat chat message bodies as UI chrome/quota banners or typing indicators!
        return
      }

      // 5. Composer input (`AXTextArea` / `AXTextField` / `prompt-textarea` / `ProseMirror`)
      if composer == nil && (role == kAXTextAreaRole || role == kAXTextFieldRole) {
        let placeholder = axString(node, "AXPlaceholderValue")
        let classes = axDOMClassList(node)
        let isPM = classes.contains("ProseMirror")
        if domId == "prompt-textarea" || isPM || isComposerAnchor(label: label, placeholder: placeholder)
        {
          composer = node
          composerIsProseMirror = isPM
        }
      }

      // 6. Send & Stop buttons
      if role == kAXButtonRole {
        if stopButton == nil && isStopButton(domId: domId, label: label) {
          stopButton = node
        } else if sendButton == nil && isSendButton(domId: domId, label: label) {
          sendButton = node
          sendButtonEnabled = enabled
        }
      }

      // 7. Model selector button (exclude right-side Dot activity panel & task-card buttons)
      if modelPickerButton == nil && !nowInDotPanel && !nowInConversation
        && (role == kAXPopUpButtonRole || role == kAXButtonRole)
        && label != penetrated.windowTitle && label != penetrated.webAreaTitle
        && isModelPickerAnchor(domId: domId, label: label)
      {
        modelPickerButton = node
        let lowerDom = domId.lowercased()
        modelPickerExplicit =
          lowerDom.contains("model-switcher") || lowerDom.contains("model-selector")
          || lowerLabel.contains("模型") || lowerLabel.contains("model")
        if activeModelHint == nil {
          activeModelHint = extractModelHint(from: node, fallbackLabel: label)
        }
      }

      // 8. UI Chrome texts (paywall buttons, quota banners, typing indicators, error banners outside message bodies)
      if role == kAXButtonRole || role == kAXStaticTextRole || role == "AXHeading"
        || role == "AXLink" || subrole == "AXApplicationStatus" || role == "AXBusyIndicator"
      {
        let val = axString(node, kAXValueAttribute)
        if !label.isEmpty
          && (!nowInConversation || QuotaDetector.looksLikeQuotaBanner(label)
            || Self.detectTypingIndicator(in: [label]))
        {
          recordChromeText(label)
        }
        if !val.isEmpty && val != label
          && (!nowInConversation || QuotaDetector.looksLikeQuotaBanner(val)
            || Self.detectTypingIndicator(in: [val]))
        {
          recordChromeText(val)
        }
      }

      for child in axChildren(node) {
        walk(
          child,
          depth: depth + 1,
          inSidebar: false,
          inConversation: nowInConversation,
          inMenu: nowInMenu,
          inDotPanel: nowInDotPanel
        )
      }
    }

    walk(
      penetrated.webArea,
      depth: 0,
      inSidebar: false,
      inConversation: false,
      inMenu: false,
      inDotPanel: false
    )

    // Parse message turns: Dot mode uses `AXDocumentArticle`; ChatGPT mode uses heading-delimited turns inside `对话`/`Conversation`.
    var messages = articleElements.compactMap(parseMessageArticle)
    if messages.isEmpty, let convGroup = conversationGroup {
      messages = parseChatGPTConversationTurns(in: convGroup)
    }

    // Determine effective composer draft (filtering out ProseMirror placeholder text).
    let draftText: String? = composer.flatMap { box in
      extractComposerDraft(box: box, sendButtonEnabled: sendButtonEnabled)
    }

    // Inspect attachment chips/thumbnails/upload indicators scoped strictly to the composer container.
    let attachments: ComposerAttachmentSnapshot = composer.map { box in
      inspectComposerAttachments(
        composer: box,
        webArea: penetrated.webArea,
        conversationGroup: conversationGroup,
        targetFilenames: targetAttachmentFilenames
      )
    } ?? .empty

    // Determine mode (`dot` vs `chatgpt`).
    let mode: DotMode = {
      if let sw = modeSwitcher {
        let t = (axString(sw, kAXTitleAttribute) + " " + axString(sw, kAXDescriptionAttribute))
          .lowercased()
        if t.contains("当前模式：chatgpt") || t.contains("当前模式: chatgpt")
          || t.contains("current mode: chatgpt")
        {
          return .chatgpt
        }
        if t.contains("当前模式：dot") || t.contains("当前模式: dot")
          || t.contains("current mode: dot")
          || t.contains("当前模式：codex") || t.contains("当前模式: codex")
          || t.contains("current mode: codex")
        {
          return .dot
        }
      }
      let winLower = penetrated.windowTitle.lowercased()
      let webLower = penetrated.webAreaTitle.lowercased()
      if hasDotControls || winLower == "dot" || webLower == "dot" {
        return .dot
      }
      if let box = composer, axString(box, "AXDOMIdentifier") == "prompt-textarea" {
        return .chatgpt
      }
      if winLower == "chatgpt" || webLower == "chatgpt" {
        return .chatgpt
      }
      return .dot
    }()

    // In Dot mode, never let non-explicit buttons or task cards pollute `activeModelHint` / `quota.activeModel`.
    if mode == .dot && !modelPickerExplicit {
      modelPickerButton = nil
      activeModelHint = nil
    } else if let hint = activeModelHint,
      !Self.isModelPickerButtonLabel(hint, mode: mode) && !modelPickerExplicit
    {
      activeModelHint = nil
    }

    // Collect generated-image candidates (`AXImage` >= 128x128) inside the conversation.
    let imageCandidates: (all: [AXUIElement], latestAssistant: [AXUIElement]) = {
      if let convGroup = conversationGroup {
        return collectGeneratedImageCandidates(in: convGroup)
      }
      if !articleElements.isEmpty {
        return collectGeneratedImageCandidates(inArticles: articleElements)
      }
      return ([], [])
    }()

    let typingIndicatorActive = Self.detectTypingIndicator(in: chromeTexts)
      || chromeTexts.contains(where: { Self.isExplicitImageGeneratingChromeText($0) })

    let activeConversation: String? = {
      let webTitle = penetrated.webAreaTitle.trimmingCharacters(in: .whitespacesAndNewlines)
      if !webTitle.isEmpty { return webTitle }
      let winTitle = penetrated.windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
      return winTitle.isEmpty ? nil : winTitle
    }()

    let quota = QuotaDetector.buildQuotaSnapshot(
      texts: chromeTexts,
      menuItems: menuItems,
      activeModelHint: activeModelHint,
      sourceMode: mode
    )

    return ParsedDotScreen(
      penetrated: penetrated,
      mode: mode,
      activeConversation: activeConversation,
      hasSidebar: hasSidebar,
      modeSwitcher: modeSwitcher,
      newChatButtons: newChatButtons,
      sidebarConversations: sidebarConversations,
      conversationGroup: conversationGroup,
      articleElements: articleElements,
      conversationImageCount: imageCandidates.all.count,
      conversationImageCandidates: imageCandidates.all,
      latestAssistantImageCandidates: imageCandidates.latestAssistant,
      messages: messages,
      composer: composer,
      composerIsProseMirror: composerIsProseMirror,
      composerDraftText: draftText,
      attachments: attachments,
      sendButton: sendButton,
      sendButtonEnabled: sendButtonEnabled,
      stopButton: stopButton,
      typingIndicatorActive: typingIndicatorActive,
      modelPickerButton: modelPickerButton,
      activeModelHint: activeModelHint,
      menuItems: menuItems,
      chromeTexts: chromeTexts,
      errorBanner: errorBanner,
      modalDialogTitle: modalDialogTitle,
      quota: quota
    )
  }

  // MARK: - Message Article Text Extraction

  private func isCodeBlockContainer(
    role: String,
    subrole: String,
    domId: String,
    classes: [String]
  ) -> Bool {
    if role == "AXCode" || subrole == "AXCode" {
      return true
    }
    if domId.lowercased().contains("code-block") || domId.lowercased().contains("codeblock") {
      return true
    }
    for cls in classes {
      let lower = cls.lowercased()
      if lower == "hljs" || lower == "code" || lower == "pre"
        || lower.hasPrefix("language-") || lower.hasPrefix("lang-")
        || lower == "cm-content" || lower.contains("code-block")
        || lower.contains("codeblock") || lower.contains("codemirror")
        || lower.contains("prism") || lower.contains("shiki")
      {
        return true
      }
    }
    return false
  }

  private func extractCodeBlockText(from root: AXUIElement) -> String {
    var segments: [String] = []
    var visited = 0
    func collect(_ node: AXUIElement, depth: Int) {
      guard visited < 3000, depth <= 18 else { return }
      visited += 1
      let role = axString(node, kAXRoleAttribute)
      if role == kAXButtonRole || role == kAXPopUpButtonRole {
        return
      }
      if role == kAXStaticTextRole {
        let val = axString(node, kAXValueAttribute)
        if !val.isEmpty {
          segments.append(val)
        }
        return
      }
      let classes = axDOMClassList(node).map { $0.lowercased() }
      let isCodeLineContainer =
        depth > 0
        && (role == kAXRowRole
          || classes.contains("cm-line")
          || classes.contains("code-line")
          || classes.contains("line"))
      let startCount = segments.count
      for child in axChildren(node) {
        collect(child, depth: depth + 1)
      }
      if isCodeLineContainer && segments.count > startCount {
        if let last = segments.last, !last.hasSuffix("\n") {
          segments.append("\n")
        }
      }
    }
    collect(root, depth: 0)
    return Self.joinAXCodeLines(segments)
  }

  private func parseMessageArticle(_ article: AXUIElement) -> DotMessageTurn? {
    var sender = axString(article, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
    var copyButton: AXUIElement?
    var deliveryFailed = false
    var blocks: [String] = []
    var currentInline: String = ""

    func flushInline() {
      let trimmed = currentInline.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        blocks.append(trimmed)
      }
      currentInline = ""
    }

    func visit(_ node: AXUIElement, depth: Int) {
      guard depth <= 22 else { return }
      let role = axString(node, kAXRoleAttribute)
      let subrole = axString(node, kAXSubroleAttribute)
      let domId = axString(node, "AXDOMIdentifier")
      let title = axString(node, kAXTitleAttribute)
      let desc = axString(node, kAXDescriptionAttribute)
      let label = !title.isEmpty ? title : desc

      // Skip message timestamp groups (e.g. `18:50`).
      if subrole == "AXTimeGroup" || domId.hasSuffix("-time") {
        return
      }

      // Capture sender heading and skip its subtree from body text.
      if role == "AXHeading" && (domId.hasSuffix("-sender") || sender.isEmpty || label == sender)
      {
        if sender.isEmpty && !label.isEmpty {
          sender = label
        }
        return
      }

      // Skip message action toolbar (`消息操作` / `Message actions`), capturing Copy button if present.
      if role == kAXGroupRole && isMessageActionsGroup(label: label) {
        for actionChild in axChildren(node) {
          let r = axString(actionChild, kAXRoleAttribute)
          let l = !axString(actionChild, kAXTitleAttribute).isEmpty
            ? axString(actionChild, kAXTitleAttribute)
            : axString(actionChild, kAXDescriptionAttribute)
          if r == kAXButtonRole && isCopyButtonLabel(l) {
            copyButton = actionChild
          }
        }
        return
      }

      if role == kAXButtonRole {
        if isCopyButtonLabel(label) {
          copyButton = node
        } else if Self.detectDeliveryFailure(latestUserText: label) != nil
          || label.contains("重试发送消息")
          || label.lowercased().contains("retry sending")
        {
          deliveryFailed = true
        }
        return
      }

      // Preserve code-block newlines & single-line comments cleanly.
      if depth > 0 && isCodeBlockContainer(
        role: role, subrole: subrole, domId: domId, classes: axDOMClassList(node))
      {
        let codeText = extractCodeBlockText(from: node)
        if !codeText.isEmpty {
          flushInline()
          blocks.append(codeText)
          return
        }
      }

      if role == kAXStaticTextRole {
        let val = axString(node, kAXValueAttribute)
        let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
          // Preserve explicit newline AXStaticText nodes between syntax/comment spans.
          if (val.contains("\n") || val.contains("\r")) && !currentInline.isEmpty {
            flushInline()
          }
          return
        }
        // Skip duplicate sender header text or bare date stamp right at start of article.
        if blocks.isEmpty && currentInline.isEmpty {
          if trimmed == sender || isBareDateStamp(trimmed) {
            return
          }
        }
        if !currentInline.isEmpty
          && Self.lineHasActiveSingleLineComment(Self.lastLine(of: currentInline))
          && !Self.isBareCommentPrefix(Self.lastLine(of: currentInline))
          && !(val.first?.isWhitespace ?? false)
        {
          flushInline()
        }
        currentInline += val
        return
      }

      let isBlockBoundary =
        role == kAXGroupRole && subrole != "AXApplicationGroup" && depth > 1
        || role == "AXListItem" || role == kAXRowRole
      if isBlockBoundary {
        flushInline()
      }

      for child in axChildren(node) {
        visit(child, depth: depth + 1)
      }

      if isBlockBoundary {
        flushInline()
      }
    }

    visit(article, depth: 0)
    flushInline()

    let body = blocks.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty || !sender.isEmpty else { return nil }

    let senderLower = sender.lowercased()
    let isUser = ["你", "you", "user", "我", "me"].contains(senderLower)
    return DotMessageTurn(
      sender: sender.isEmpty ? (isUser ? "user" : "assistant") : sender,
      isUser: isUser,
      text: body,
      copyButton: copyButton,
      deliveryFailed: deliveryFailed
    )
  }

  /// Parses ChatGPT-mode conversation turns inside `[AXGroup/AXLandmarkRegion] t="对话"/"Conversation"`,
  /// where turns are delimited by `AXHeading` markers (`你说：` / `You said:` vs `ChatGPT 说：` / `ChatGPT said:`).
  private func parseChatGPTConversationTurns(in conversationGroup: AXUIElement) -> [DotMessageTurn] {
    var turns: [DotMessageTurn] = []
    var currentSender: String?
    var currentIsUser = false
    var currentBlocks: [String] = []
    var currentInline = ""
    var currentCopyBtn: AXUIElement?

    func flushInline() {
      let trimmed = currentInline.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        currentBlocks.append(trimmed)
      }
      currentInline = ""
    }

    func flushTurn() {
      flushInline()
      guard let sender = currentSender else { return }
      let body = currentBlocks.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
      if !body.isEmpty {
        turns.append(
          DotMessageTurn(
            sender: sender,
            isUser: currentIsUser,
            text: body,
            copyButton: currentCopyBtn
          )
        )
      }
      currentSender = nil
      currentBlocks = []
      currentCopyBtn = nil
    }

    func isUserTurnHeading(_ raw: String) -> Bool {
      let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      return lower.hasPrefix("你说") || lower.hasPrefix("你說")
        || lower.hasPrefix("you said")
    }

    func isAssistantTurnHeading(_ raw: String) -> Bool {
      let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      return lower.hasPrefix("chatgpt 说") || lower.hasPrefix("chatgpt 說")
        || lower.hasPrefix("chatgpt said") || lower.hasPrefix("assistant said")
    }

    func isTurnBoundaryNoiseHeading(_ raw: String) -> Bool {
      let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      return lower == "最新一条回复" || lower == "最新一條回覆" || lower == "latest reply"
        || lower == "latest response"
    }

    func isChatGPTDisclaimer(_ raw: String) -> Bool {
      let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      return lower.contains("chatgpt 可能会出错") || lower.contains("chatgpt 可能會出錯")
        || lower.contains("chatgpt can make mistakes")
    }

    var visited = 0
    func visit(_ node: AXUIElement, depth: Int) {
      guard visited < 6000, depth <= 30 else { return }
      visited += 1

      let role = axString(node, kAXRoleAttribute)
      let subrole = axString(node, kAXSubroleAttribute)
      let domId = axString(node, "AXDOMIdentifier")
      let title = axString(node, kAXTitleAttribute)
      let desc = axString(node, kAXDescriptionAttribute)
      let label = !title.isEmpty ? title : desc

      // Do not walk into the composer input or toolbar controls if nested inside the landmark.
      if role == kAXTextAreaRole || role == kAXTextFieldRole || role == kAXPopUpButtonRole {
        return
      }

      if role == "AXHeading" {
        if isUserTurnHeading(label) {
          flushTurn()
          currentSender = "你"
          currentIsUser = true
          return
        }
        if isAssistantTurnHeading(label) {
          flushTurn()
          currentSender = "ChatGPT"
          currentIsUser = false
          return
        }
        if isTurnBoundaryNoiseHeading(label) {
          flushTurn()
          return
        }
      }

      if role == kAXButtonRole {
        if currentSender != nil && isCopyButtonLabel(label) {
          currentCopyBtn = node
        }
        return
      }

      // Preserve code-block newlines & single-line `//` comment boundaries cleanly.
      if currentSender != nil && depth > 0
        && isCodeBlockContainer(
          role: role, subrole: subrole, domId: domId, classes: axDOMClassList(node))
      {
        let codeText = extractCodeBlockText(from: node)
        if !codeText.isEmpty {
          flushInline()
          currentBlocks.append(codeText)
          return
        }
      }

      if role == kAXStaticTextRole {
        guard currentSender != nil else { return }
        let val = axString(node, kAXValueAttribute)
        let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
          // Preserve explicit newline AXStaticText nodes between syntax/comment spans.
          if (val.contains("\n") || val.contains("\r")) && !currentInline.isEmpty {
            flushInline()
          }
          return
        }
        if isChatGPTDisclaimer(trimmed) || isTurnBoundaryNoiseHeading(trimmed) {
          flushTurn()
          return
        }
        if currentBlocks.isEmpty && currentInline.isEmpty
          && (isUserTurnHeading(trimmed) || isAssistantTurnHeading(trimmed) || isBareDateStamp(trimmed))
        {
          return
        }
        if !currentInline.isEmpty
          && Self.lineHasActiveSingleLineComment(Self.lastLine(of: currentInline))
          && !Self.isBareCommentPrefix(Self.lastLine(of: currentInline))
          && !(val.first?.isWhitespace ?? false)
        {
          flushInline()
        }
        currentInline += val
        return
      }

      let isBlockBoundary =
        (role == kAXGroupRole && subrole != "AXApplicationGroup" && depth > 1)
        || role == "AXListItem" || role == kAXRowRole
      if isBlockBoundary {
        flushInline()
      }

      for child in axChildren(node) {
        visit(child, depth: depth + 1)
      }

      if isBlockBoundary {
        flushInline()
      }
    }

    visit(conversationGroup, depth: 0)
    flushTurn()
    return turns
  }

  private func makeReplySnapshot(
    from screen: ParsedDotScreen,
    requestedConversation: String?,
    expectImage: Bool = false
  ) -> DotReplySnapshot {
    let isGenerating = screen.isGenerating
    let typingActive = screen.typingIndicatorActive
    let messages = screen.messages
    let conv = screen.activeConversation ?? requestedConversation

    // If the most recent turn is from the user, assistant hasn't produced tokens yet.
    if let last = messages.last, last.isUser {
      let resolvedErrorBanner =
        screen.errorBanner
        ?? Self.detectDeliveryFailure(latestUserText: last.text)
        ?? (last.deliveryFailed ? "Message delivery failed (未送达 / 消息发送失败)" : nil)
      return DotReplySnapshot(
        conversation: conv,
        isGenerating: isGenerating,
        text: nil,
        sender: nil,
        messageCount: messages.count,
        actualModel: screen.quota.activeModel,
        quota: screen.quota,
        errorBanner: resolvedErrorBanner,
        typingIndicatorActive: typingActive,
        bubbleCount: 0
      )
    }

    // Collect and merge ALL trailing consecutive assistant turns after the latest user turn;
    // otherwise return the latest assistant message (e.g. proactive Dot feed).
    let replyText: String?
    let replySender: String?
    let bubbleCount: Int
    if let lastUserIdx = messages.lastIndex(where: \.isUser) {
      let trailing = messages[(lastUserIdx + 1)...].filter { !$0.isUser && !$0.text.isEmpty }
      let merged = Self.mergeDotAssistantBubbles(trailing.map(\.text))
      replyText = merged.text
      bubbleCount = merged.bubbleCount
      replySender = merged.bubbleCount > 0 ? trailing.last?.sender : nil
    } else if let lastAssistant = messages.last(where: { !$0.isUser && !$0.text.isEmpty }) {
      replyText = lastAssistant.text
      replySender = lastAssistant.sender
      bubbleCount = 1
    } else {
      replyText = nil
      replySender = nil
      bubbleCount = 0
    }

    let imageStillGenerating: Bool = {
      guard expectImage, let text = replyText, Self.isImageGeneratingText(text) else {
        return false
      }
      let lower = text.lowercased()
      if lower.contains("getting started") {
        return screen.latestAssistantImageCandidates.isEmpty && text.count <= 120
      }
      return text.count <= 160
    }()

    return DotReplySnapshot(
      conversation: conv,
      isGenerating: isGenerating || imageStillGenerating,
      text: replyText,
      sender: replySender,
      messageCount: messages.count,
      actualModel: screen.quota.activeModel,
      quota: screen.quota,
      errorBanner: screen.errorBanner,
      typingIndicatorActive: typingActive || imageStillGenerating,
      bubbleCount: bubbleCount
    )
  }

  // MARK: - Generated Image Detection & Extraction Helpers

  private static func isExplicitImageGeneratingChromeText(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 120 else { return false }
    let lower = trimmed.lowercased()
    let explicitCues = [
      "creating image",
      "generating image",
      "正在创建图片",
      "正在生成图片",
      "图片生成中",
      "正在绘图",
    ]
    return explicitCues.contains(where: { lower.contains($0) })
  }

  private func collectGeneratedImageCandidates(in conversationGroup: AXUIElement) -> (
    all: [AXUIElement], latestAssistant: [AXUIElement]
  ) {
    var all: [AXUIElement] = []
    var latestAssistant: [AXUIElement] = []
    var seenFrames: Set<String> = []
    var currentRoleIsAssistant = false
    var visited = 0
    let maxNodes = 6000

    func isUserHeading(_ raw: String) -> Bool {
      let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      return lower.hasPrefix("你说") || lower.hasPrefix("你說") || lower.hasPrefix("you said")
    }

    func isAssistantHeading(_ raw: String) -> Bool {
      let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      return lower.hasPrefix("chatgpt 说") || lower.hasPrefix("chatgpt 說")
        || lower.hasPrefix("chatgpt said") || lower.hasPrefix("assistant said")
    }

    func recordCandidate(_ node: AXUIElement) {
      guard let sz = axSize(node, kAXSizeAttribute),
        Self.isGeneratedImageCandidate(width: Double(sz.width), height: Double(sz.height))
      else { return }
      if let pos = axPoint(node, kAXPositionAttribute) {
        let key = "\(Int(pos.x.rounded())):\(Int(pos.y.rounded())):\(Int(sz.width.rounded())):\(Int(sz.height.rounded()))"
        guard seenFrames.insert(key).inserted else { return }
      }
      all.append(node)
      if currentRoleIsAssistant {
        latestAssistant.append(node)
      }
    }

    func walk(_ node: AXUIElement, depth: Int) {
      guard visited < maxNodes, depth <= 32 else { return }
      visited += 1
      let role = axString(node, kAXRoleAttribute)
      let title = axString(node, kAXTitleAttribute)
      let desc = axString(node, kAXDescriptionAttribute)
      let label = !title.isEmpty ? title : desc

      if role == "AXHeading" {
        if isUserHeading(label) {
          currentRoleIsAssistant = false
          latestAssistant.removeAll(keepingCapacity: true)
          return
        }
        if isAssistantHeading(label) {
          currentRoleIsAssistant = true
          return
        }
      }

      if role == kAXImageRole {
        recordCandidate(node)
        return
      }

      if role == kAXTextAreaRole || role == kAXTextFieldRole {
        return
      }

      for child in axChildren(node) {
        walk(child, depth: depth + 1)
      }
    }

    walk(conversationGroup, depth: 0)
    return (all, latestAssistant)
  }

  private func collectGeneratedImageCandidates(inArticles articles: [AXUIElement]) -> (
    all: [AXUIElement], latestAssistant: [AXUIElement]
  ) {
    var all: [AXUIElement] = []
    var latestAssistant: [AXUIElement] = []
    var seenFrames: Set<String> = []
    let userSenders: Set<String> = ["你", "you", "user", "我", "me"]

    for article in articles {
      let sender = axString(article, kAXTitleAttribute)
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
      let isUser = userSenders.contains(sender)
      if isUser {
        latestAssistant.removeAll(keepingCapacity: true)
        continue
      }
      var visited = 0
      func walk(_ node: AXUIElement, depth: Int) {
        guard visited < 1200, depth <= 22 else { return }
        visited += 1
        let role = axString(node, kAXRoleAttribute)
        if role == kAXImageRole {
          guard let sz = axSize(node, kAXSizeAttribute),
            Self.isGeneratedImageCandidate(width: Double(sz.width), height: Double(sz.height))
          else { return }
          if let pos = axPoint(node, kAXPositionAttribute) {
            let key = "\(Int(pos.x.rounded())):\(Int(pos.y.rounded())):\(Int(sz.width.rounded())):\(Int(sz.height.rounded()))"
            guard seenFrames.insert(key).inserted else { return }
          }
          all.append(node)
          latestAssistant.append(node)
          return
        }
        for child in axChildren(node) {
          walk(child, depth: depth + 1)
        }
      }
      walk(article, depth: 0)
    }
    return (all, latestAssistant)
  }

  private func findNearbyDownloadButton(for imageElement: AXUIElement, stopAt: AXUIElement)
    -> AXUIElement?
  {
    var current: AXUIElement? = axParent(imageElement)
    for _ in 0..<4 {
      guard let container = current else { break }
      if CFEqual(container, stopAt) { break }
      var visited = 0
      var found: AXUIElement?
      func walk(_ node: AXUIElement, depth: Int) {
        guard found == nil, visited < 80, depth <= 6 else { return }
        visited += 1
        let role = axString(node, kAXRoleAttribute)
        if role == kAXButtonRole {
          let title = axString(node, kAXTitleAttribute)
          let desc = axString(node, kAXDescriptionAttribute)
          let label = !title.isEmpty ? title : desc
          if Self.isDownloadImageButtonLabel(label) && axBool(node, kAXEnabledAttribute) != false {
            found = node
            return
          }
        }
        for child in axChildren(node) {
          walk(child, depth: depth + 1)
          if found != nil { return }
        }
      }
      walk(container, depth: 0)
      if let found { return found }
      current = axParent(container)
    }
    return nil
  }

  private func snapshotDownloadsDirectory() -> [String: (size: Int64, mtime: Date)] {
    let fm = FileManager.default
    let downloadsURL = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    guard
      let urls = try? fm.contentsOfDirectory(
        at: downloadsURL,
        includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
        options: [.skipsHiddenFiles]
      )
    else {
      return [:]
    }
    var snap: [String: (size: Int64, mtime: Date)] = [:]
    for url in urls {
      guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
        vals.isRegularFile == true
      else { continue }
      snap[url.lastPathComponent] = (
        size: Int64(vals.fileSize ?? 0),
        mtime: vals.contentModificationDate ?? .distantPast
      )
    }
    return snap
  }

  private func tryCaptureViaNativeDownload(button: AXUIElement) -> (
    pngData: Data, width: Int, height: Int
  )? {
    let fm = FileManager.default
    let downloadsURL = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    let before = snapshotDownloadsDirectory()
    guard axPress(button, timeout: 1.2) else { return nil }

    let allowedExts: Set<String> = ["png", "webp", "jpg", "jpeg"]
    let tempExts: Set<String> = ["crdownload", "download", "part", "tmp"]
    let deadline = dotUptime() + 8.0
    var candidateURL: URL?
    var lastSize: Int64 = -1
    var stableCount = 0

    while dotUptime() < deadline {
      dotNap(0.25)
      guard
        let urls = try? fm.contentsOfDirectory(
          at: downloadsURL,
          includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
          options: [.skipsHiddenFiles]
        )
      else { continue }

      if let locked = candidateURL {
        if let vals = try? locked.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
          vals.isRegularFile == true
        {
          let curSize = Int64(vals.fileSize ?? 0)
          if curSize > 0 && curSize == lastSize {
            stableCount += 1
            if stableCount >= 2 {
              return Self.normalizeImageFileToPNG(url: locked)
            }
          } else {
            lastSize = curSize
            stableCount = 0
          }
        }
        continue
      }

      for url in urls {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        if tempExts.contains(ext) || !allowedExts.contains(ext) { continue }
        guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
          vals.isRegularFile == true
        else { continue }
        let size = Int64(vals.fileSize ?? 0)
        guard size > 0 else { continue }
        let mtime = vals.contentModificationDate ?? .distantPast
        if let prev = before[name], prev.mtime >= mtime && prev.size == size {
          continue
        }
        candidateURL = url
        lastSize = size
        stableCount = 0
        break
      }
    }

    if let locked = candidateURL, lastSize > 0 {
      return Self.normalizeImageFileToPNG(url: locked)
    }
    return nil
  }

  private func findMatchingWindowID(pid: pid_t, expectedBounds: CGRect) -> CGWindowID? {
    guard
      let list = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
      ) as? [[String: Any]]
    else {
      return nil
    }
    var bestID: CGWindowID?
    var bestScore = Double.infinity
    for w in list {
      let layer = w[kCGWindowLayer as String] as? Int ?? -1
      guard layer == 0 else { continue }
      let ownerPID = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
      guard ownerPID == pid else { continue }
      guard let rawID = w[kCGWindowNumber as String] as? NSNumber else { continue }
      var rect = CGRect.zero
      if let b = w[kCGWindowBounds as String] as? [String: Any] {
        CGRectMakeWithDictionaryRepresentation(b as CFDictionary, &rect)
      }
      guard rect.width >= 120, rect.height >= 120 else { continue }
      let delta =
        abs(rect.origin.x - expectedBounds.origin.x)
        + abs(rect.origin.y - expectedBounds.origin.y)
        + abs(rect.width - expectedBounds.width)
        + abs(rect.height - expectedBounds.height)
      if delta < bestScore {
        bestScore = delta
        bestID = CGWindowID(rawID.uint32Value)
      }
    }
    return bestID
  }

  private final class ScreenCaptureBox: @unchecked Sendable {
    var image: CGImage?
    var error: Error?
  }

  private func tryCaptureViaWindowCrop(windowID: CGWindowID, screenRect: CGRect) -> (
    pngData: Data, width: Int, height: Int
  )? {
    let box = ScreenCaptureBox()
    let semaphore = DispatchSemaphore(value: 0)

    Task.detached {
      do {
        let content = try await SCShareableContent.excludingDesktopWindows(
          false, onScreenWindowsOnly: true)
        guard let scWindow = content.windows.first(where: { $0.windowID == windowID }) else {
          semaphore.signal()
          return
        }
        let winFrame = scWindow.frame
        let intersected = screenRect.intersection(winFrame)
        guard !intersected.isNull,
          Self.isGeneratedImageCandidate(
            width: Double(intersected.width), height: Double(intersected.height))
        else {
          semaphore.signal()
          return
        }
        let localRect = CGRect(
          x: intersected.origin.x - winFrame.origin.x,
          y: intersected.origin.y - winFrame.origin.y,
          width: intersected.width,
          height: intersected.height
        )
        let scale: CGFloat = 2.0
        let maxSide: CGFloat = 2560
        let pixelScale = min(scale, maxSide / max(localRect.width, localRect.height))
        let config = SCStreamConfiguration()
        config.sourceRect = localRect
        config.width = max(1, Int((localRect.width * pixelScale).rounded()))
        config.height = max(1, Int((localRect.height * pixelScale).rounded()))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true

        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let image = try await SCScreenshotManager.captureImage(
          contentFilter: filter, configuration: config)
        box.image = image
      } catch {
        box.error = error
      }
      semaphore.signal()
    }

    guard semaphore.wait(timeout: .now() + 4.0) == .success,
      let cgImage = box.image,
      cgImage.width >= 64,
      cgImage.height >= 64,
      !Self.isMostlyUniformImage(cgImage),
      let pngData = Self.encodeCGImageToPNG(cgImage)
    else {
      return nil
    }
    return (pngData, cgImage.width, cgImage.height)
  }

  private static func normalizeImageFileToPNG(url: URL) -> (
    pngData: Data, width: Int, height: Int
  )? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
      cgImage.width > 0,
      cgImage.height > 0,
      let pngData = encodeCGImageToPNG(cgImage)
    else {
      return nil
    }
    return (pngData, cgImage.width, cgImage.height)
  }

  private static func encodeCGImageToPNG(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard
      let dest = CGImageDestinationCreateWithData(
        data, UTType.png.identifier as CFString, 1, nil)
    else {
      return nil
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
      return nil
    }
    return data as Data
  }

  private static func isMostlyUniformImage(_ image: CGImage) -> Bool {
    let sampleW = 16
    let sampleH = 16
    var pixels = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
    guard
      let ctx = CGContext(
        data: &pixels,
        width: sampleW,
        height: sampleH,
        bitsPerComponent: 8,
        bytesPerRow: sampleW * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else {
      return false
    }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
    let r0 = pixels[0]
    let g0 = pixels[1]
    let b0 = pixels[2]
    let a0 = pixels[3]
    var diffCount = 0
    for i in 0..<(sampleW * sampleH) {
      let base = i * 4
      let dr = abs(Int(pixels[base]) - Int(r0))
      let dg = abs(Int(pixels[base + 1]) - Int(g0))
      let db = abs(Int(pixels[base + 2]) - Int(b0))
      let da = abs(Int(pixels[base + 3]) - Int(a0))
      if dr + dg + db + da > 12 {
        diffCount += 1
        if diffCount >= 4 {
          return false
        }
      }
    }
    return true
  }

  private static func sanitizeImageFileToken(_ raw: String, fallback: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
    let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
    let str = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    return str.isEmpty ? fallback : String(str.prefix(64))
  }

  private static func nextCollisionSafeImageURL(in dir: URL, baseName: String, ext: String) -> URL {
    let fm = FileManager.default
    var candidate = dir.appendingPathComponent("\(baseName).\(ext)")
    if !fm.fileExists(atPath: candidate.path) {
      return candidate
    }
    for n in 2...999 {
      candidate = dir.appendingPathComponent("\(baseName)-\(n).\(ext)")
      if !fm.fileExists(atPath: candidate.path) {
        return candidate
      }
    }
    return dir.appendingPathComponent("\(baseName)-\(UUID().uuidString.prefix(8)).\(ext)")
  }

  // MARK: - Composer Input & Navigation Helpers

  @discardableResult
  private func validateQuotaBeforeSend(
    quota: QuotaSnapshot,
    requestedModel: String?,
    allowFreeFallback: Bool = false
  ) throws -> QuotaPolicyResolution {
    let resolution = DotPolicyEvaluator.evaluateQuotaPolicy(
      quota: quota,
      requestedModel: requestedModel,
      allowFreeFallback: allowFreeFallback
    )
    if let block = resolution.block {
      var details: [String: String] = [
        "upgrade_required": quota.upgradeRequired ? "true" : "false"
      ]
      if let req = requestedModel?.trimmingCharacters(in: .whitespacesAndNewlines), !req.isEmpty {
        details["requested_model"] = req
      }
      if let reset = quota.resetAtRaw { details["reset_at_raw"] = reset }
      if let iso = quota.resetAtISO { details["reset_at_iso"] = iso }
      if !quota.availableModels.isEmpty {
        details["available_models"] = quota.availableModels.joined(separator: ",")
      }
      if !quota.lockedModels.isEmpty {
        details["locked_models"] = quota.lockedModels.joined(separator: ",")
      }
      throw DotProblem(block.errorCode, message: block.errorMessage, details: details)
    }
    return resolution
  }

  private func ensureMode(
    _ target: DotMode,
    on screen: ParsedDotScreen,
    focusGuard: BackgroundFocusGuard,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> ParsedDotScreen {
    guard screen.mode != target else { return screen }
    guard let switcher = screen.modeSwitcher else { return screen }
    let pid = screen.penetrated.pid

    // Radix Popover/Menu in Electron/Chromium opens reliably when the host window is briefly active.
    dotOnMain {
      _ = NSRunningApplication(processIdentifier: pid)?.activate()
    }
    dotNap(0.20)
    _ = axPress(switcher, timeout: 1.0)
    dotNap(0.35)

    let menuScreen = try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)
    if let itemEl = findOpenModeMenuItem(in: menuScreen.penetrated.webArea, target: target) {
      _ = axPress(itemEl, timeout: 1.0)
      dotNap(0.55)
      _ = focusGuard.restoreIfTargetStoleFocus()
      return try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)
    }
    // Dismiss open switcher popup cleanly if target item wasn't found.
    _ = axPress(switcher, timeout: 0.8)
    _ = focusGuard.restoreIfTargetStoleFocus()
    return try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)
  }

  private func findOpenModeMenuItem(in webArea: AXUIElement, target: DotMode) -> AXUIElement? {
    var found: AXUIElement?
    var visited = 0
    func walk(_ node: AXUIElement, depth: Int, inMenu: Bool) {
      guard found == nil, visited < 3000, depth <= 35 else { return }
      visited += 1
      let role = axString(node, kAXRoleAttribute)
      let subrole = axString(node, kAXSubroleAttribute)
      let nowInMenu = inMenu || role == kAXMenuRole || subrole == "AXMenu"
      if nowInMenu && (role == kAXMenuItemRole || role == kAXButtonRole) {
        let title = axString(node, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
        let desc = axString(node, kAXDescriptionAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
        let label = (!title.isEmpty ? title : desc).lowercased()
        let matched: Bool
        switch target {
        case .chatgpt:
          matched = label == "chatgpt" || label.hasPrefix("chatgpt ") || label.contains("chatgpt")
        case .dot:
          matched =
            label == "dot" || label.hasPrefix("dot ") || label.contains("dot 模式")
            || label == "codex" || label.hasPrefix("codex ") || label.contains("codex")
        }
        if matched && axBool(node, kAXEnabledAttribute) != false {
          found = node
          return
        }
      }
      for child in axChildren(node) {
        walk(child, depth: depth + 1, inMenu: nowInMenu)
        if found != nil { return }
      }
    }
    walk(webArea, depth: 0, inMenu: false)
    return found
  }

  private func extractComposerDraft(box: AXUIElement, sendButtonEnabled: Bool) -> String? {
    let raw = axString(box, kAXValueAttribute)
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    let placeholder = axString(box, "AXPlaceholderValue")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if !placeholder.isEmpty && trimmed == placeholder && !sendButtonEnabled {
      return nil
    }

    let knownPlaceholders: Set<String> = [
      "发送消息", "消息", "询问 chatgpt", "ask chatgpt", "message", "message chatgpt",
      "ask anything", "send a message", "询问任何问题", "输入消息", "type a message",
    ]
    if knownPlaceholders.contains(trimmed.lowercased()) && !sendButtonEnabled {
      return nil
    }
    return trimmed
  }

  private func composerMatchesExpectedPrompt(
    _ box: AXUIElement,
    expectedPrompt: String,
    sendButtonEnabled: Bool
  ) -> Bool {
    guard let draft = extractComposerDraft(box: box, sendButtonEnabled: sendButtonEnabled) else {
      return false
    }
    let normExpected = normalizePromptForMatch(expectedPrompt)
    guard !normExpected.isEmpty else { return false }
    return promptMatches(candidate: draft, targetNormalized: normExpected)
  }

  // MARK: - Composer Attachment Detection & Native Paste Delivery

  public static func isAttachmentRemoveButtonLabel(_ label: String) -> Bool {
    let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    guard !lower.isEmpty else { return false }
    let exactOrContains: [String] = [
      "移除附件", "删除附件", "移除文件", "删除文件", "移除图片", "删除图片", "移除照片", "删除照片",
      "取消上传", "remove attachment", "delete attachment", "remove file", "delete file",
      "remove image", "delete image", "remove photo", "delete photo", "cancel upload",
    ]
    if exactOrContains.contains(where: { lower.contains($0) }) {
      return true
    }
    let removePrefixes = ["remove ", "delete ", "移除 ", "移除", "删除 ", "删除"]
    let fileExtensions = [".png", ".jpg", ".jpeg", ".webp", ".gif", ".pdf"]
    if removePrefixes.contains(where: { lower.hasPrefix($0) })
      && fileExtensions.contains(where: { lower.contains($0) })
    {
      return true
    }
    return false
  }

  public static func isAttachmentUploadIndicator(role: String, label: String) -> Bool {
    if role == "AXProgressIndicator" || role == "AXBusyIndicator" {
      return true
    }
    let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !lower.isEmpty, lower.count <= 80 else { return false }
    let cues = ["正在上传", "上传中", "文件处理中", "uploading", "processing file", "attaching"]
    return cues.contains(where: { lower.contains($0) })
  }

  public static func isAttachmentDOMToken(_ token: String) -> Bool {
    let lower = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !lower.isEmpty else { return false }
    let cues = [
      "composer-attachment", "attachment-chip", "attachment-card", "attachment-preview",
      "file-tile", "image-tile", "uploaded-file", "file-preview", "image-preview",
    ]
    return cues.contains(where: { lower.contains($0) })
  }

  public static func isAttachButtonLabel(_ label: String) -> Bool {
    let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !lower.isEmpty, lower.count <= 48 else { return false }
    let cues = [
      "添加附件", "附加文件", "上传文件", "添加文件", "添加图片", "添加照片",
      "add attachment", "attach file", "attach", "upload file", "add files",
      "add photos", "upload image", "add photos & files",
    ]
    return cues.contains(where: { lower.contains($0) })
  }

  public static func hasAttachmentEvidence(
    baselineCount: Int,
    currentCount: Int,
    newlyMatchedFilenames: Int,
    sawUploadActivity: Bool,
    isUploading: Bool
  ) -> Bool {
    if currentCount > baselineCount { return true }
    if newlyMatchedFilenames > 0 { return true }
    if sawUploadActivity && !isUploading { return true }
    return false
  }

  public static func primaryPasteboardStrategy(for attachments: [DotValidatedAttachment]) -> String {
    // Prefer NSURL file URLs for mixed/multi/PDF and single images (preserves filename/bytes/animation).
    return attachments.isEmpty ? "none" : "file_urls"
  }

  private func inspectComposerAttachments(
    composer: AXUIElement,
    webArea: AXUIElement,
    conversationGroup: AXUIElement?,
    targetFilenames: Set<String>
  ) -> ComposerAttachmentSnapshot {
    // Walk up a few parent hops from the composer to capture its surrounding form/tray container
    // WITHOUT crossing into AXWebArea, conversationGroup, app-shell-sidebar, or giant layout roots.
    var container = composer
    var current: AXUIElement? = axParent(composer)
    for _ in 0..<5 {
      guard let parent = current else { break }
      if CFEqual(parent, webArea) { break }
      if let conv = conversationGroup, CFEqual(parent, conv) { break }
      let domId = axString(parent, "AXDOMIdentifier")
      if domId == "app-shell-sidebar" { break }
      if let sz = axSize(parent, kAXSizeAttribute), sz.height > 460 { break }
      let role = axString(parent, kAXRoleAttribute)
      let label = (axString(parent, kAXTitleAttribute) + " " + axString(parent, kAXDescriptionAttribute))
        .lowercased()
      if role == kAXGroupRole && (label == "对话" || label == "conversation") { break }
      container = parent
      current = axParent(parent)
    }

    var removeButtonCount = 0
    var chipContainerCount = 0
    var thumbnailImageCount = 0
    var isUploading = false
    var attachButtonFound = false
    var matchedFilenames: Set<String> = []
    var labels: [String] = []
    var visited = 0
    let maxNodes = 220

    func walk(_ node: AXUIElement, depth: Int, inComposerText: Bool, insideChip: Bool) {
      guard visited < maxNodes, depth <= 12 else { return }
      visited += 1

      if CFEqual(node, composer) {
        return
      }

      let role = axString(node, kAXRoleAttribute)
      let subrole = axString(node, kAXSubroleAttribute)
      if subrole == "AXDocumentArticle" { return }

      let domId = axString(node, "AXDOMIdentifier")
      let classes = axDOMClassList(node)
      let title = axString(node, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
      let desc = axString(node, kAXDescriptionAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
      let val = axString(node, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
      let label = !title.isEmpty ? title : desc

      if !label.isEmpty && labels.count < 24 {
        labels.append(label)
      }

      if !targetFilenames.isEmpty {
        let candidates = [title, desc, val]
        for raw in candidates where !raw.isEmpty {
          let lower = raw.lowercased()
          for fname in targetFilenames where lower.contains(fname) {
            matchedFilenames.insert(fname)
          }
        }
      }

      if Self.isAttachmentUploadIndicator(role: role, label: label)
        || (!val.isEmpty && Self.isAttachmentUploadIndicator(role: role, label: val))
      {
        isUploading = true
      }

      if role == kAXButtonRole {
        if Self.isAttachmentRemoveButtonLabel(label) {
          removeButtonCount += 1
        } else if Self.isAttachButtonLabel(label) {
          attachButtonFound = true
        }
      }

      var nowInsideChip = insideChip
      let hasChipToken =
        Self.isAttachmentDOMToken(domId) || classes.contains(where: { Self.isAttachmentDOMToken($0) })
      if hasChipToken && !insideChip {
        chipContainerCount += 1
        nowInsideChip = true
      }

      if role == kAXImageRole && !inComposerText {
        if let sz = axSize(node, kAXSizeAttribute), sz.width >= 32, sz.height >= 32 {
          thumbnailImageCount += 1
        }
      }

      for child in axChildren(node) {
        walk(child, depth: depth + 1, inComposerText: inComposerText, insideChip: nowInsideChip)
      }
    }

    walk(container, depth: 0, inComposerText: false, insideChip: false)

    let effectiveCount = max(
      removeButtonCount,
      max(chipContainerCount, max(thumbnailImageCount, matchedFilenames.count))
    )
    return ComposerAttachmentSnapshot(
      count: effectiveCount,
      isUploading: isUploading,
      matchedFilenames: matchedFilenames,
      attachButtonFound: attachButtonFound,
      labels: labels
    )
  }

  private func waitUntilFrontmost(pid: pid_t, timeout: Double = 0.6) -> Bool {
    let deadline = dotUptime() + timeout
    while dotUptime() < deadline {
      let current: pid_t? = dotOnMain { NSWorkspace.shared.frontmostApplication?.processIdentifier }
      if current == pid { return true }
      dotNap(0.05)
    }
    return dotOnMain { NSWorkspace.shared.frontmostApplication?.processIdentifier } == pid
  }

  private func postCommandV(to targetPID: pid_t) -> Bool {
    // Safety guard: NEVER post a global Cmd+V unless ChatGPT.app is verified frontmost.
    let isFrontmost: Bool = dotOnMain {
      NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID
    }
    guard isFrontmost else { return false }
    guard let source = CGEventSource(stateID: .hidSystemState),
      let keyDown = CGEvent(
        keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
      let keyUp = CGEvent(
        keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
    else {
      return false
    }
    keyDown.flags = .maskCommand
    keyUp.flags = .maskCommand
    keyDown.post(tap: .cgSessionEventTap)
    dotNap(0.04)
    keyUp.post(tap: .cgSessionEventTap)
    return true
  }

  private func writeFileURLsToPasteboard(
    _ attachments: [DotValidatedAttachment],
    to pb: NSPasteboard
  ) -> Int? {
    let urls = attachments.map { URL(fileURLWithPath: $0.path) as NSURL }
    return dotOnMain {
      pb.clearContents()
      guard pb.writeObjects(urls) else { return nil }
      return pb.changeCount
    }
  }

  private func writeSingleImageToPasteboard(
    _ attachment: DotValidatedAttachment,
    to pb: NSPasteboard
  ) -> Int? {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: attachment.path)),
      !data.isEmpty
    else {
      return nil
    }
    let image = NSImage(data: data)
    let pasteType: NSPasteboard.PasteboardType? = {
      switch attachment.ext.lowercased() {
      case "png":
        return .png
      case "jpg", "jpeg":
        return NSPasteboard.PasteboardType(UTType.jpeg.identifier)
      case "webp":
        return NSPasteboard.PasteboardType(UTType.webP.identifier)
      case "gif":
        return NSPasteboard.PasteboardType(UTType.gif.identifier)
      default:
        return nil
      }
    }()

    return dotOnMain {
      pb.clearContents()
      var wrote = false
      if let pasteType {
        wrote = pb.setData(data, forType: pasteType) || wrote
      }
      if let tiff = image?.tiffRepresentation {
        wrote = pb.setData(tiff, forType: .tiff) || wrote
      }
      if !wrote, let image {
        wrote = pb.writeObjects([image])
      }
      return wrote ? pb.changeCount : nil
    }
  }

  private func triggerPasteForAttachments(
    pid: pid_t,
    appAX: AXUIElement,
    composer: AXUIElement,
    preferMenuPaste: Bool
  ) -> Bool {
    dotOnMain {
      _ = NSRunningApplication(processIdentifier: pid)?.activate()
    }
    guard waitUntilFrontmost(pid: pid, timeout: 0.7) else { return false }

    _ = AXUIElementSetAttributeValue(composer, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    dotNap(0.08)
    if axBool(composer, kAXFocusedAttribute) != true {
      _ = axPress(composer, timeout: 0.5)
      dotNap(0.08)
      _ = AXUIElementSetAttributeValue(composer, kAXFocusedAttribute as CFString, kCFBooleanTrue)
      dotNap(0.06)
    }

    if preferMenuPaste {
      if let pasteItem = findEditPasteMenuItem(appAX), axPress(pasteItem, timeout: 1.0) {
        return true
      }
      return postCommandV(to: pid)
    }
    if postCommandV(to: pid) {
      return true
    }
    if let pasteItem = findEditPasteMenuItem(appAX), axPress(pasteItem, timeout: 1.0) {
      return true
    }
    return false
  }

  private func pollForAttachmentEvidence(
    baseline: ComposerAttachmentSnapshot,
    targetFilenames: Set<String>,
    windowTitleHint: String?,
    pidHint: Int32?,
    evidenceTimeout: Double = 4.0,
    uploadSettleTimeout: Double = 12.0
  ) -> (confirmed: Bool, sawUpload: Bool, lastSnapshot: ComposerAttachmentSnapshot) {
    let minWaitDeadline = dotUptime() + 0.6
    let evidenceDeadline = dotUptime() + evidenceTimeout
    var sawUpload = false
    var last = baseline

    while dotUptime() < evidenceDeadline {
      dotNap(0.18)
      guard
        let live = try? resolveScreen(
          windowTitleHint: windowTitleHint,
          pidHint: pidHint,
          attachmentFilenames: targetFilenames
        )
      else {
        continue
      }
      let snap = live.attachments
      last = snap
      if snap.isUploading {
        sawUpload = true
      }
      let newlyMatched = snap.matchedFilenames.subtracting(baseline.matchedFilenames).count
      let hasEvidence = Self.hasAttachmentEvidence(
        baselineCount: baseline.count,
        currentCount: snap.count,
        newlyMatchedFilenames: newlyMatched,
        sawUploadActivity: sawUpload,
        isUploading: snap.isUploading
      )
      if hasEvidence && !snap.isUploading && dotUptime() >= minWaitDeadline {
        return (true, sawUpload, snap)
      }
      if snap.isUploading {
        // Wait for active upload to complete before returning or failing.
        let uploadDeadline = dotUptime() + uploadSettleTimeout
        while dotUptime() < uploadDeadline {
          dotNap(0.25)
          guard
            let refreshed = try? resolveScreen(
              windowTitleHint: windowTitleHint,
              pidHint: pidHint,
              attachmentFilenames: targetFilenames
            )
          else {
            continue
          }
          last = refreshed.attachments
          if !refreshed.attachments.isUploading {
            let finalMatched = refreshed.attachments.matchedFilenames
              .subtracting(baseline.matchedFilenames).count
            let settled = Self.hasAttachmentEvidence(
              baselineCount: baseline.count,
              currentCount: refreshed.attachments.count,
              newlyMatchedFilenames: finalMatched,
              sawUploadActivity: true,
              isUploading: false
            )
            return (settled, true, refreshed.attachments)
          }
        }
        return (false, true, last)
      }
    }

    let finalMatched = last.matchedFilenames.subtracting(baseline.matchedFilenames).count
    let confirmed = Self.hasAttachmentEvidence(
      baselineCount: baseline.count,
      currentCount: last.count,
      newlyMatchedFilenames: finalMatched,
      sawUploadActivity: sawUpload,
      isUploading: last.isUploading
    ) && !last.isUploading
    return (confirmed, sawUpload, last)
  }

  private func attachFilesToComposer(
    attachments: [DotValidatedAttachment],
    pid: pid_t,
    appAX: AXUIElement,
    composer: AXUIElement,
    baselineAttachments: ComposerAttachmentSnapshot,
    windowTitleHint: String?,
    pidHint: Int32?,
    focusGuard: BackgroundFocusGuard
  ) throws {
    try dotRequire(
      canDriveChatGPTApp(appAX, userIdleThresholdSec: userIdleThresholdSec),
      "user_interacting",
      message: "User is actively interacting with ChatGPT.app before attaching files"
    )

    let targetFilenames = Set(attachments.map { $0.filename.lowercased() })
    let pb = NSPasteboard.general
    let snapshot = PasteboardSnapshot.capture(pb)
    var expectedChangeCount: Int?
    defer {
      if let expectedChangeCount {
        _ = snapshot.restore(ifChangeCountEquals: expectedChangeCount, to: pb)
      }
    }

    var attempts = 0
    var sawUpload = false
    var lastSnapshot = baselineAttachments

    // Attempt 1: NSURL file URLs on pasteboard + Cmd+V inside BackgroundFocusGuard.
    if let count = writeFileURLsToPasteboard(attachments, to: pb) {
      expectedChangeCount = count
      attempts += 1
      dotNap(0.10)
      let triggered = triggerPasteForAttachments(
        pid: pid, appAX: appAX, composer: composer, preferMenuPaste: false)
      dotNap(0.25)
      _ = focusGuard.restoreIfTargetStoleFocus()
      if triggered {
        let result = pollForAttachmentEvidence(
          baseline: baselineAttachments,
          targetFilenames: targetFilenames,
          windowTitleHint: windowTitleHint,
          pidHint: pidHint
        )
        sawUpload = sawUpload || result.sawUpload
        lastSnapshot = result.lastSnapshot
        if result.confirmed {
          return
        }
      }
    }

    // Attempt 2 (single retry): image binary/NSImage representation for single image,
    // or Edit -> Paste menu action for multi-file / PDF attachments.
    let retryAllowed =
      !lastSnapshot.isUploading
      && canDriveChatGPTApp(appAX, userIdleThresholdSec: userIdleThresholdSec)
    if retryAllowed {
      let useSingleImageFallback = (attachments.count == 1 && attachments[0].isImage)
      var readyForRetry = false
      if useSingleImageFallback, let count = writeSingleImageToPasteboard(attachments[0], to: pb) {
        expectedChangeCount = count
        readyForRetry = true
      } else if let count = writeFileURLsToPasteboard(attachments, to: pb) {
        expectedChangeCount = count
        readyForRetry = true
      }

      if readyForRetry {
        attempts += 1
        dotNap(0.10)
        let triggered = triggerPasteForAttachments(
          pid: pid,
          appAX: appAX,
          composer: composer,
          preferMenuPaste: !useSingleImageFallback
        )
        dotNap(0.25)
        _ = focusGuard.restoreIfTargetStoleFocus()
        if triggered {
          let result = pollForAttachmentEvidence(
            baseline: baselineAttachments,
            targetFilenames: targetFilenames,
            windowTitleHint: windowTitleHint,
            pidHint: pidHint
          )
          sawUpload = sawUpload || result.sawUpload
          lastSnapshot = result.lastSnapshot
          if result.confirmed {
            return
          }
        }
      }
    }

    throw DotProblem(
      "attachment_attach_failed",
      message:
        "Failed to attach \(attachments.count) file(s) to ChatGPT composer; refusing to send a text-only prompt",
      details: [
        "attachment_count": String(attachments.count),
        "filenames": attachments.map(\.filename).joined(separator: ","),
        "attempts": String(attempts),
        "baseline_count": String(baselineAttachments.count),
        "final_count": String(lastSnapshot.count),
        "saw_upload_activity": sawUpload ? "true" : "false",
        "is_uploading": lastSnapshot.isUploading ? "true" : "false",
        "attach_button_found":
          (baselineAttachments.attachButtonFound || lastSnapshot.attachButtonFound) ? "true" : "false",
      ]
    )
  }

  private func populateComposer(
    pid: pid_t,
    appAX: AXUIElement,
    composer: AXUIElement,
    sendButtonEnabled: Bool,
    prompt: String,
    windowTitleHint: String?,
    pidHint: Int32?,
    focusGuard: BackgroundFocusGuard
  ) throws {
    // Belt-and-suspenders draft guard: NEVER overwrite a non-empty user draft.
    try dotRequire(
      extractComposerDraft(box: composer, sendButtonEnabled: sendButtonEnabled) == nil,
      "draft_present",
      message: "Unsent draft is present in ChatGPT composer"
    )

    // Step 1: Zero-flash silent background AXValue write-first (NO window activation, 0ms flicker).
    _ = AXUIElementSetAttributeValue(composer, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    dotNap(0.08)

    if AXUIElementSetAttributeValue(composer, kAXValueAttribute as CFString, prompt as CFTypeRef)
      == .success
    {
      dotNap(0.12)
      if let live = try? resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint),
        let liveBox = live.composer,
        live.sendButton != nil && live.sendButtonEnabled,
        composerMatchesExpectedPrompt(
          liveBox, expectedPrompt: prompt, sendButtonEnabled: live.sendButtonEnabled)
      {
        return
      }
      // If silent AXValue populated raw DOM text without enabling Send, clear it before falling back
      // to Edit->Paste so we never double-insert the prompt.
      if composerMatchesExpectedPrompt(composer, expectedPrompt: prompt, sendButtonEnabled: true) {
        _ = AXUIElementSetAttributeValue(composer, kAXValueAttribute as CFString, "" as CFTypeRef)
        dotNap(0.06)
      }
    }

    // Step 2: Verified PasteboardSnapshot + Edit -> Paste fallback (background first, then brief-activate).
    let pb = NSPasteboard.general
    let snapshot = PasteboardSnapshot.capture(pb)
    var expectedChangeCount: Int?
    defer {
      if let expectedChangeCount {
        _ = snapshot.restore(ifChangeCountEquals: expectedChangeCount, to: pb)
      }
    }

    let countAfterWrite: Int = dotOnMain {
      pb.clearContents()
      pb.setString(prompt, forType: .string)
      return pb.changeCount
    }
    expectedChangeCount = countAfterWrite
    dotNap(0.10)

    if axBool(composer, kAXFocusedAttribute) != true {
      _ = axPress(composer, timeout: 0.5)
      dotNap(0.10)
      _ = AXUIElementSetAttributeValue(composer, kAXFocusedAttribute as CFString, kCFBooleanTrue)
      dotNap(0.10)
    }

    if let pasteItem = findEditPasteMenuItem(appAX) {
      if axBool(pasteItem, kAXEnabledAttribute) == false {
        _ = axPress(composer, timeout: 0.5)
        dotNap(0.12)
        _ = AXUIElementSetAttributeValue(composer, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        dotNap(0.10)
      }
      if axPress(pasteItem, timeout: 1.0) {
        dotNap(0.18)
        if let live = try? resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint),
          let liveBox = live.composer,
          live.sendButton != nil && live.sendButtonEnabled,
          composerMatchesExpectedPrompt(
            liveBox, expectedPrompt: prompt, sendButtonEnabled: live.sendButtonEnabled)
        {
          return
        }
        if composerMatchesExpectedPrompt(composer, expectedPrompt: prompt, sendButtonEnabled: true)
        {
          return
        }
      }
      // Electron/Chromium drops background Edit->Paste when NSApp.keyWindow is nil;
      // briefly activate target window for paste, then immediately restore previous frontmost app.
      dotOnMain {
        _ = NSRunningApplication(processIdentifier: pid)?.activate()
      }
      dotNap(0.20)
      _ = AXUIElementSetAttributeValue(composer, kAXFocusedAttribute as CFString, kCFBooleanTrue)
      _ = axPress(composer, timeout: 0.5)
      dotNap(0.12)
      if let refreshedPaste = findEditPasteMenuItem(appAX), axPress(refreshedPaste, timeout: 1.0) {
        dotNap(0.22)
        _ = focusGuard.restoreIfTargetStoleFocus()
        if composerMatchesExpectedPrompt(composer, expectedPrompt: prompt, sendButtonEnabled: true)
        {
          return
        }
      } else {
        _ = focusGuard.restoreIfTargetStoleFocus()
      }
    }

    // Last resort: AXValue fallback if Edit->Paste menu item was unavailable.
    try dotRequire(
      AXUIElementSetAttributeValue(composer, kAXValueAttribute as CFString, prompt as CFTypeRef)
        == .success,
      "input_failed",
      message: "Failed to populate ChatGPT composer via AXValue or Edit->Paste"
    )
    dotNap(0.15)
  }

  private func findEditPasteMenuItem(_ appAX: AXUIElement) -> AXUIElement? {
    guard let menuBar = asAXElement(axAttr(appAX, kAXMenuBarAttribute)) else { return nil }
    let editTitles: Set<String> = [
      "编辑", "編輯", "Edit", "編集", "편집", "Bearbeiten", "Édition", "Editar",
    ]
    let pasteTitles: Set<String> = [
      "粘贴", "貼上", "Paste", "ペースト", "붙여넣기", "Einsetzen", "Coller", "Pegar",
    ]
    for top in axChildren(menuBar) {
      let topTitle = axString(top, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
      guard editTitles.contains(topTitle) else { continue }
      for sub in axChildren(top) {
        for item in axChildren(sub) {
          let itemTitle = axString(item, kAXTitleAttribute)
            .trimmingCharacters(in: .whitespacesAndNewlines)
          if pasteTitles.contains(itemTitle) {
            return item
          }
        }
      }
    }
    return nil
  }

  private func selectNewChatButton(in screen: ParsedDotScreen, project: String?) -> AXUIElement? {
    if let project = project?.trimmingCharacters(in: .whitespacesAndNewlines), !project.isEmpty {
      let lowerProj = project.lowercased()
      if let match = screen.newChatButtons.first(where: {
        $0.enabled && $0.title.lowercased().contains(lowerProj)
      }) {
        return match.element
      }
    }
    // Prefer "在项目外开启新聊天" / "New chat" outside projects.
    let outsidePriorities = ["在项目外开启新聊天", "new chat outside", "新聊天", "new chat"]
    for p in outsidePriorities {
      if let match = screen.newChatButtons.first(where: {
        $0.enabled && $0.title.lowercased() == p
      }) {
        return match.element
      }
    }
    return screen.newChatButtons.first(where: \.enabled)?.element
  }

  private func switchToConversation(_ target: String, on screen: ParsedDotScreen) throws {
    let lower = target.lowercased()
    guard
      let match = screen.sidebarConversations.first(where: {
        let t = $0.title.lowercased()
        return t == lower || t.contains(lower) || lower.contains(t)
      })
    else {
      throw DotProblem(
        "conversation_not_found",
        message: "Conversation '\(target)' was not found in ChatGPT sidebar"
      )
    }
    _ = axPress(match.element, timeout: 1.2)
    dotNap(0.45)
  }

  private func selectModelViaPicker(
    picker: AXUIElement,
    requestedModel: String,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws {
    _ = axPress(picker, timeout: 1.0)
    dotNap(0.30)

    let menuScreen = try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)
    let entries = QuotaDetector.parseModelMenuItems(menuScreen.menuItems)
    let reqSlug = QuotaDetector.canonicalModelSlug(requestedModel)

    if let locked = entries.first(where: {
      $0.state == .locked
        && (QuotaDetector.canonicalModelSlug($0.slug) == reqSlug
          || QuotaDetector.canonicalModelSlug($0.name) == reqSlug)
    }) {
      // Dismiss open popup menu safely by pressing picker again.
      _ = axPress(picker, timeout: 0.8)
      throw DotProblem(
        "model_locked",
        message: "Model '\(locked.name)' is locked (🔒) in ChatGPT model selector",
        details: [
          "requested_model": requestedModel,
          "locked_models": entries.filter { $0.state == .locked }.map(\.name).joined(separator: ","),
          "available_models": entries.filter { $0.state == .available }.map(\.name).joined(separator: ","),
        ]
      )
    }

    // Attempt to click the matching open menu item if present.
    if let itemEl = findOpenMenuItem(
      in: menuScreen.penetrated.webArea, matchingSlug: reqSlug)
    {
      _ = axPress(itemEl, timeout: 1.0)
      dotNap(0.25)
    } else {
      _ = axPress(picker, timeout: 0.8)
    }
  }

  private func findOpenMenuItem(in webArea: AXUIElement, matchingSlug targetSlug: String)
    -> AXUIElement?
  {
    var found: AXUIElement?
    var visited = 0
    func walk(_ node: AXUIElement, depth: Int, inMenu: Bool) {
      guard found == nil, visited < 3000, depth <= 35 else { return }
      visited += 1
      let role = axString(node, kAXRoleAttribute)
      let subrole = axString(node, kAXSubroleAttribute)
      let nowInMenu = inMenu || role == kAXMenuRole || subrole == "AXMenu"
      if nowInMenu && (role == kAXMenuItemRole || role == kAXButtonRole) {
        let title = axString(node, kAXTitleAttribute)
        let desc = axString(node, kAXDescriptionAttribute)
        let label = !title.isEmpty ? title : desc
        let slug = QuotaDetector.canonicalModelSlug(label)
        let matchesTarget =
          !slug.isEmpty
          && (slug == targetSlug || slug.contains(targetSlug)
            || (QuotaDetector.isFreeTierInstantSlug(targetSlug)
              && QuotaDetector.isFreeTierInstantSlug(slug)))
        if matchesTarget {
          if axBool(node, kAXEnabledAttribute) != false {
            found = node
            return
          }
        }
      }
      for child in axChildren(node) {
        walk(child, depth: depth + 1, inMenu: nowInMenu)
        if found != nil { return }
      }
    }
    walk(webArea, depth: 0, inMenu: false)
    return found
  }

  // MARK: - Semantic Anchor Matchers (Locale-Resilient, Zero Volatile IDs)

  private func isModeSwitcherLabel(_ label: String) -> Bool {
    let lower = label.lowercased()
    return label.contains("切换模式") || label.contains("切換模式") || lower.contains("switch mode")
  }

  private func isNewChatLabel(_ label: String) -> Bool {
    let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    return trimmed == "新聊天" || trimmed == "在项目外开启新聊天" || trimmed.contains("开启新聊天")
      || trimmed.contains("开始新聊天") || lower == "new chat" || lower.hasPrefix("new chat in ")
      || lower.contains("new chat outside")
  }

  private func isSidebarConversationButton(label: String) -> Bool {
    let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    let excluded: Set<String> = [
      "置顶聊天", "归档聊天", "展开显示", "收起", "置顶", "插件", "已暂停", "新聊天",
      "在项目外开启新聊天", "隐藏侧边栏", "显示侧边栏", "pin chat", "archive chat", "show more",
      "new chat", "pinned", "plugins",
    ]
    if excluded.contains(trimmed.lowercased()) { return false }
    if trimmed.contains("的项目操作") || trimmed.contains("开启新聊天") || trimmed.contains("开始新聊天")
      || trimmed.lowercased().hasPrefix("new chat in ")
    {
      return false
    }
    return true
  }

  private func isConversationGroupLabel(_ label: String) -> Bool {
    let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return lower == "对话" || lower == "對話" || lower == "conversation"
  }

  private func isComposerAnchor(label: String, placeholder: String) -> Bool {
    let combined = (label + " " + placeholder).lowercased()
    return combined.contains("询问 chatgpt") || combined.contains("ask chatgpt")
      || combined.contains("message") || combined.contains("消息")
      || combined.contains("ask anything") || combined.contains("询问")
  }

  private func isSendButton(domId: String, label: String) -> Bool {
    let lowerDom = domId.lowercased()
    if lowerDom == "send-button" || lowerDom == "composer-submit-button" {
      return true
    }
    let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return [
      "发送", "發送", "发送提示", "发送消息", "提交",
      "send", "send prompt", "send message", "submit",
    ].contains(lower)
  }

  private func isStopButton(domId: String, label: String) -> Bool {
    let lowerDom = domId.lowercased()
    if lowerDom == "stop-button" || lowerDom == "composer-stop-button" {
      return true
    }
    let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return ["停止", "停止生成", "stop", "stop generating", "stop streaming"].contains(lower)
  }

  private func isModelPickerAnchor(domId: String, label: String) -> Bool {
    Self.isModelPickerButtonLabel(label, domId: domId, mode: nil)
  }

  private func extractModelHint(from node: AXUIElement, fallbackLabel: String) -> String? {
    // ChatGPT Desktop exposes the model picker as an AXPopUpButton titled "选择 ChatGPT 模型"
    // whose visible pill text (e.g. "Instant", "GPT-6.2 Sol") lives in descendant AXStaticText nodes.
    var descendantTexts: [String] = []
    func collectTexts(_ el: AXUIElement, depth: Int) {
      guard depth <= 5, descendantTexts.count < 8 else { return }
      let role = axString(el, kAXRoleAttribute)
      if role == kAXStaticTextRole {
        let val = axString(el, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
        if !val.isEmpty { descendantTexts.append(val) }
      }
      for c in axChildren(el) { collectTexts(c, depth: depth + 1) }
    }
    collectTexts(node, depth: 0)
    for raw in descendantTexts {
      if let hint = extractModelHint(from: raw) {
        return hint
      }
    }
    return extractModelHint(from: fallbackLabel)
  }

  private func extractModelHint(from label: String) -> String? {
    let cleaned = QuotaDetector.cleanModelDisplayName(label)
    guard !cleaned.isEmpty, cleaned.count <= 48 else { return nil }
    let lower = cleaned.lowercased()
    if cleaned.contains("·") || cleaned.contains("•") || lower.contains("autoloop")
      || lower.contains("auto loop")
    {
      return nil
    }
    let genericLabels: Set<String> = [
      "模型", "model", "选择模型", "choose model",
      "选择 chatgpt 模型", "choose chatgpt model", "select model", "select chatgpt model",
    ]
    if genericLabels.contains(lower) {
      return nil
    }
    return cleaned
  }

  private func isMessageActionsGroup(label: String) -> Bool {
    let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return lower == "消息操作" || lower == "訊息操作" || lower == "message actions"
  }

  private func isCopyButtonLabel(_ label: String) -> Bool {
    let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return lower == "复制" || lower == "複製" || lower == "copy" || lower == "copy response"
      || lower == "copy message"
  }

  private func looksLikeErrorBanner(_ text: String) -> Bool {
    let lower = text.lowercased()
    return lower.contains("something went wrong")
      || lower.contains("error generating a response")
      || lower.contains("network error")
      || lower.contains("生成回复时出错")
      || lower.contains("发生错误")
      || lower.contains("连接中断")
  }

  private func isBareDateStamp(_ text: String) -> Bool {
    guard text.count <= 16 else { return false }
    if text == "今天" || text == "昨天" || text == "Today" || text == "Yesterday" {
      return true
    }
    let range = NSRange(text.startIndex..., in: text)
    let datePattern = try? NSRegularExpression(
      pattern: #"^(?:\d{1,2}月\d{1,2}日(?:\s+\d{1,2}:\d{2})?|\d{1,2}:\d{2})$"#
    )
    return datePattern?.firstMatch(in: text, options: [], range: range) != nil
  }

  private func conversationsMatch(current: String?, target: String) -> Bool {
    guard let current else { return false }
    let a = current.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let b = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return !a.isEmpty && (a == b || a.contains(b) || b.contains(a))
  }

  private func normalizePromptForMatch(_ raw: String) -> String {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    // Strip leading quote indicator `›` that Dot sometimes prefixes on quoted/replied prompts.
    while s.hasPrefix("›") || s.hasPrefix(">") {
      s.removeFirst()
      s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return s.components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
      .lowercased()
  }

  private func promptMatches(candidate: String, targetNormalized: String) -> Bool {
    let cand = normalizePromptForMatch(candidate)
    guard !cand.isEmpty, !targetNormalized.isEmpty else { return false }
    if cand == targetNormalized { return true }
    if cand.contains(targetNormalized) || targetNormalized.contains(cand) {
      let shorter = min(cand.count, targetNormalized.count)
      let longer = max(cand.count, targetNormalized.count)
      if shorter >= 16 || Double(shorter) / Double(max(1, longer)) >= 0.75 {
        return true
      }
    }
    return false
  }
}
