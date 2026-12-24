import ApplicationServices
import Cocoa
import Foundation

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
  let messages: [DotMessageTurn]
  let composer: AXUIElement?
  let composerIsProseMirror: Bool
  let composerDraftText: String?
  let sendButton: AXUIElement?
  let sendButtonEnabled: Bool
  let stopButton: AXUIElement?
  let modelPickerButton: AXUIElement?
  let activeModelHint: String?
  let menuItems: [ModelMenuItemInput]
  let chromeTexts: [String]
  let errorBanner: String?
  let modalDialogTitle: String?
  let quota: QuotaSnapshot
}

// MARK: - DotAXEngine

public final class DotAXEngine: DotAXDriving {
  public let bundleID: String
  public let userIdleThresholdSec: Double
  public let maxParentHops: Int

  public init(
    bundleID: String = DotCrewInfo.targetBundleID,
    userIdleThresholdSec: Double = 4.0,
    maxParentHops: Int = 35
  ) {
    self.bundleID = bundleID
    self.userIdleThresholdSec = userIdleThresholdSec
    self.maxParentHops = maxParentHops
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
      return DotProbeSnapshot(
        appRunning: false,
        accessibilityTrusted: true,
        blockerCode: "chatgpt_not_running",
        blockerReason: "ChatGPT.app (\(bundleID)) is not running"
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
      if screen.composer == nil && screen.stopButton == nil {
        return ("composer_not_ready", "ChatGPT composer is not visible")
      }
      return (nil, nil)
    }()

    let latestMsg = screen.messages.last
    let preview: String? = latestMsg.map { msg in
      if msg.text.count <= 240 { return msg.text }
      return String(msg.text.prefix(240)) + "…"
    }

    return DotProbeSnapshot(
      appRunning: true,
      accessibilityTrusted: true,
      pid: screen.penetrated.pid,
      windowTitle: screen.penetrated.windowTitle,
      webAreaReached: true,
      webAreaURL: screen.penetrated.webAreaURL,
      mode: screen.mode,
      activeConversation: screen.activeConversation,
      hasSidebar: screen.hasSidebar,
      hasComposer: screen.composer != nil,
      composerDraftText: screen.composerDraftText,
      isGenerating: screen.stopButton != nil,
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

    // Case A: ChatGPT.app is not running -> silently launch in background without activating.
    if apps.isEmpty {
      let appURL = URL(fileURLWithPath: DotCrewInfo.targetAppPath)
      guard FileManager.default.fileExists(atPath: appURL.path) else {
        return false
      }
      dotOnMain {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = false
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
    try dotRequire(AXIsProcessTrusted(), "accessibility_required", message: "Accessibility required")
    let trimmedPrompt = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    try dotRequire(!trimmedPrompt.isEmpty, "prompt_required", message: "Prompt cannot be empty")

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
      screen.stopButton == nil,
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
      screen.stopButton == nil,
      "busy_or_draft",
      message: "ChatGPT is currently generating a response"
    )
    try dotRequire(
      screen.composerDraftText == nil,
      "draft_present",
      message: "Unsent draft is present in ChatGPT composer"
    )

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

    // Populate composer safely: zero-flash direct AXValue write-first, then verified paste fallback.
    try populateComposer(
      pid: screen.penetrated.pid,
      appAX: screen.penetrated.appAX,
      composer: composer,
      sendButtonEnabled: screen.sendButtonEnabled,
      prompt: request.prompt,
      windowTitleHint: request.windowTitleHint,
      pidHint: effectivePidHint,
      focusGuard: focusGuard
    )
    _ = focusGuard.restoreIfTargetStoleFocus()

    // Wait briefly for Send button to become enabled.
    let readyScreen: ParsedDotScreen = try dotUntil(
      timeout: 3.5,
      pollInterval: 0.15,
      code: "send_button_not_ready",
      message: "ChatGPT Send button did not become enabled after entering prompt"
    ) {
      let live = try self.resolveScreen(
        windowTitleHint: request.windowTitleHint, pidHint: effectivePidHint)
      if live.quota.upgradeRequired || live.quota.exhausted {
        _ = try self.validateQuotaBeforeSend(
          quota: live.quota,
          requestedModel: effectiveModel,
          allowFreeFallback: request.allowFreeFallback
        )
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
        if live.stopButton != nil { return live }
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
      sentAt: Date().timeIntervalSince1970
    )
  }

  public func extractLatestReply(
    conversation: String?,
    windowTitleHint: String?,
    pidHint: Int32?
  ) throws -> DotReplySnapshot {
    let screen = try resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)
    return makeReplySnapshot(from: screen, requestedConversation: conversation)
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

    let isGenerating = screen.stopButton != nil
    let normTarget = normalizePromptForMatch(prompt)

    // Locate the latest user turn matching `prompt`.
    if !normTarget.isEmpty,
      let promptIndex = screen.messages.lastIndex(where: { turn in
        turn.isUser && promptMatches(candidate: turn.text, targetNormalized: normTarget)
      })
    {
      let afterTurns = screen.messages[(promptIndex + 1)...]
      let assistantTurns = afterTurns.prefix(while: { !$0.isUser })
      let combinedReply =
        assistantTurns
        .map(\.text)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .joined(separator: "\n\n")

      if !combinedReply.isEmpty {
        if isGenerating {
          return DotRecoveryResult(
            found: true,
            isGenerating: true,
            conversation: screen.activeConversation,
            answer: nil,
            partialAnswer: combinedReply,
            actualModel: screen.quota.activeModel,
            quota: screen.quota,
            reason: "prompt_found_still_generating"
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
          reason: "recovered_verified_reply"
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
        reason: isGenerating ? "prompt_found_waiting_for_tokens" : "prompt_found_no_reply_yet"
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
      reason: "prompt_not_found_in_visible_conversation"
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
          refreshed.stopButton == nil
        {
          return makeReplySnapshot(from: refreshed, requestedConversation: conversation)
        }
      }
    }
    let latest = (try? resolveScreen(windowTitleHint: windowTitleHint, pidHint: pidHint)) ?? screen
    return makeReplySnapshot(from: latest, requestedConversation: conversation)
  }

  // MARK: - Window Discovery & HitTest -> AXWebArea Penetration

  private func runningTargetApps(pidHint: Int32?) -> [NSRunningApplication] {
    let all = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
      .filter { !$0.isTerminated }
    if let pidHint {
      return all.filter { $0.processIdentifier == pidHint }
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
    pidHint: Int32?
  ) throws -> ParsedDotScreen {
    try dotRequire(
      AXIsProcessTrusted(),
      "accessibility_required",
      message: "macOS Accessibility permission is required"
    )
    let apps = runningTargetApps(pidHint: pidHint)
    try dotRequire(
      !apps.isEmpty,
      "chatgpt_not_running",
      message: pidHint != nil
        ? "No running ChatGPT.app (\(bundleID)) process matched pid \(pidHint!)"
        : "ChatGPT.app (\(bundleID)) is not running"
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
        return parseWebArea(penetrated)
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

  private func parseWebArea(_ penetrated: PenetratedWebArea) -> ParsedDotScreen {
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
      inMenu: Bool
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
            inMenu: inMenu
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
        // Do NOT treat chat message bodies as UI chrome/quota banners!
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

      // 7. Model selector button (e.g. `选择 ChatGPT 模型` wrapping child static text `Instant`)
      if modelPickerButton == nil && (role == kAXPopUpButtonRole || role == kAXButtonRole)
        && label != penetrated.windowTitle && label != penetrated.webAreaTitle
        && isModelPickerAnchor(domId: domId, label: label)
      {
        modelPickerButton = node
        if activeModelHint == nil {
          activeModelHint = extractModelHint(from: node, fallbackLabel: label)
        }
      }

      // 8. UI Chrome texts (paywall buttons, quota banners, error banners outside message bodies)
      if role == kAXButtonRole || role == kAXStaticTextRole || role == "AXHeading"
        || role == "AXLink"
      {
        let val = axString(node, kAXValueAttribute)
        if !label.isEmpty && (!nowInConversation || QuotaDetector.looksLikeQuotaBanner(label)) {
          recordChromeText(label)
        }
        if !val.isEmpty && val != label
          && (!nowInConversation || QuotaDetector.looksLikeQuotaBanner(val))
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
          inMenu: nowInMenu
        )
      }
    }

    walk(penetrated.webArea, depth: 0, inSidebar: false, inConversation: false, inMenu: false)

    // Parse message turns: Dot mode uses `AXDocumentArticle`; ChatGPT mode uses heading-delimited turns inside `对话`/`Conversation`.
    var messages = articleElements.compactMap(parseMessageArticle)
    if messages.isEmpty, let convGroup = conversationGroup {
      messages = parseChatGPTConversationTurns(in: convGroup)
    }

    // Determine effective composer draft (filtering out ProseMirror placeholder text).
    let draftText: String? = composer.flatMap { box in
      extractComposerDraft(box: box, sendButtonEnabled: sendButtonEnabled)
    }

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
      messages: messages,
      composer: composer,
      composerIsProseMirror: composerIsProseMirror,
      composerDraftText: draftText,
      sendButton: sendButton,
      sendButtonEnabled: sendButtonEnabled,
      stopButton: stopButton,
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

  private func parseMessageArticle(_ article: AXUIElement) -> DotMessageTurn? {
    var sender = axString(article, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
    var copyButton: AXUIElement?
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
        }
        return
      }

      if role == kAXStaticTextRole {
        let val = axString(node, kAXValueAttribute)
        let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return }
        // Skip duplicate sender header text or bare date stamp right at start of article.
        if blocks.isEmpty && currentInline.isEmpty {
          if trimmed == sender || isBareDateStamp(trimmed) {
            return
          }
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
      copyButton: copyButton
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

      if role == kAXStaticTextRole {
        guard currentSender != nil else { return }
        let val = axString(node, kAXValueAttribute)
        let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isChatGPTDisclaimer(trimmed) || isTurnBoundaryNoiseHeading(trimmed) {
          flushTurn()
          return
        }
        if currentBlocks.isEmpty && currentInline.isEmpty
          && (isUserTurnHeading(trimmed) || isAssistantTurnHeading(trimmed) || isBareDateStamp(trimmed))
        {
          return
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
    requestedConversation: String?
  ) -> DotReplySnapshot {
    let isGenerating = screen.stopButton != nil
    let messages = screen.messages
    let conv = screen.activeConversation ?? requestedConversation

    // If the most recent turn is from the user, assistant hasn't produced tokens yet.
    if let last = messages.last, last.isUser {
      return DotReplySnapshot(
        conversation: conv,
        isGenerating: isGenerating,
        text: nil,
        sender: nil,
        messageCount: messages.count,
        actualModel: screen.quota.activeModel,
        quota: screen.quota,
        errorBanner: screen.errorBanner
      )
    }

    // Collect trailing assistant turns after the latest user turn (if a user turn is visible);
    // otherwise return the latest assistant message (e.g. proactive Dot feed).
    let replyText: String?
    let replySender: String?
    if let lastUserIdx = messages.lastIndex(where: \.isUser) {
      let trailing = messages[(lastUserIdx + 1)...].filter { !$0.isUser && !$0.text.isEmpty }
      if trailing.isEmpty {
        replyText = nil
        replySender = nil
      } else {
        replyText = trailing.map(\.text).joined(separator: "\n\n")
        replySender = trailing.last?.sender
      }
    } else if let lastAssistant = messages.last(where: { !$0.isUser && !$0.text.isEmpty }) {
      replyText = lastAssistant.text
      replySender = lastAssistant.sender
    } else {
      replyText = nil
      replySender = nil
    }

    return DotReplySnapshot(
      conversation: conv,
      isGenerating: isGenerating,
      text: replyText,
      sender: replySender,
      messageCount: messages.count,
      actualModel: screen.quota.activeModel,
      quota: screen.quota,
      errorBanner: screen.errorBanner
    )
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
    let lowerDom = domId.lowercased()
    if lowerDom.contains("model-switcher") || lowerDom.contains("model-selector") {
      return true
    }
    let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if lower.isEmpty || lower.contains("切换模式") || lower.contains("switch mode")
      || lower.contains("项目操作")
    {
      return false
    }
    if lower.contains("模型") || lower.contains("model") || lower.hasPrefix("gpt-") {
      return true
    }
    // Whole-word token match so conversation titles like "resolve bug" or "SOL_RESCUE_OK"
    // are never mistaken for the model picker button.
    let tokens = Set(
      lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    )
    return !tokens.isDisjoint(with: ["astra", "sol", "terra", "instant", "thinking", "fast"])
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
    guard !cleaned.isEmpty else { return nil }
    let lower = cleaned.lowercased()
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
