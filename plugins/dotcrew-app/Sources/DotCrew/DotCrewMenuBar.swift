import AppKit
import ApplicationServices
import DotCrewCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// MARK: - Launch Intent & Live Menu State

enum DotCrewLaunchAction: Equatable {
  case none
  case openSettings
  case openObservatory(DotCrewViewMode?)
}

enum DotCrewPreferencesKeys {
  static let autoPollIntervalSec = "DotCrew.autoPollIntervalSec"
  static let viewMode = "DotCrew.viewMode"
}

final class DotCrewMenuState: ObservableObject {
  @Published var health: DotHealthResponse?
  @Published var accessibilityTrusted: Bool = AXIsProcessTrusted()
  @Published var paused: Bool = false
  @Published var pollIntervalSec: Double = DotCrewMenuState.loadPollInterval()
  @Published var pinnedProfile: String?
  @Published var pinnedAlias: String?
  @Published var pinnedFromEnv: Bool = false

  var pinnedDisplayLabel: String? {
    let alias = pinnedAlias?.trimmingCharacters(in: .whitespacesAndNewlines)
    let profile = pinnedProfile?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let alias, !alias.isEmpty, let profile, !profile.isEmpty, alias != profile {
      return "\(alias) (\(profile))"
    }
    if let alias, !alias.isEmpty { return alias }
    if let profile, !profile.isEmpty { return profile }
    return nil
  }

  func reloadPinnedProfile(settingsURL: URL) {
    let env = ProcessInfo.processInfo.environment
    let envProfile = env["DOTCREW_TARGET_PROFILE"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    let envAlias = env["DOTCREW_TARGET_ALIAS"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    let saved = DotCrewSettings.load(from: settingsURL)
    if let ep = envProfile, !ep.isEmpty {
      pinnedProfile = ep
      pinnedAlias = (envAlias?.isEmpty == false) ? envAlias : saved.targetProfileAlias
      pinnedFromEnv = true
    } else {
      pinnedProfile = saved.targetProfile
      pinnedAlias = saved.targetProfileAlias
      pinnedFromEnv = false
    }
  }

  static func loadPollInterval() -> Double {
    let v = UserDefaults.standard.double(forKey: DotCrewPreferencesKeys.autoPollIntervalSec)
    return v >= 1.0 ? v : 2.0
  }

  static func savePollInterval(_ sec: Double) {
    let clamped = max(1.0, min(60.0, sec))
    UserDefaults.standard.set(clamped, forKey: DotCrewPreferencesKeys.autoPollIntervalSec)
  }

  static func loadViewMode() -> DotCrewViewMode {
    if let raw = UserDefaults.standard.string(forKey: DotCrewPreferencesKeys.viewMode),
      let parsed = DotCrewViewMode(rawValue: raw)
    {
      return parsed
    }
    return .autoloop
  }

  static func saveViewMode(_ mode: DotCrewViewMode) {
    UserDefaults.standard.set(mode.rawValue, forKey: DotCrewPreferencesKeys.viewMode)
  }
}

// MARK: - Weak WKScriptMessageHandler Proxy (Prevents Retain Cycles)

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
  weak var target: WKScriptMessageHandler?
  init(_ target: WKScriptMessageHandler) {
    self.target = target
  }

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    target?.userContentController(userContentController, didReceive: message)
  }
}

// MARK: - Cadence Observatory WKWebView Window Controller

final class DotCrewObservatoryController: NSObject, NSWindowDelegate, WKNavigationDelegate,
  WKScriptMessageHandler
{
  private let service: DotCrewService
  private let onOpenWebConsole: ((DotCrewViewMode) -> Void)?
  private let workQueue = DispatchQueue(label: "DotCrew.observatory", qos: .userInitiated)
  private var window: NSWindow?
  private var webView: WKWebView?
  private var viewModePopup: NSPopUpButton?
  private var sourceControl: NSSegmentedControl?
  private var projectPopup: NSPopUpButton?
  private var statusLabel: NSTextField?
  private var statusLeadingAutoLoop: NSLayoutConstraint?
  private var statusLeadingSubagent: NSLayoutConstraint?

  private var currentViewMode: DotCrewViewMode = DotCrewMenuState.loadViewMode()
  private var currentSource: CadenceSourceMode = .combined
  private var selectedProjectID: String?
  private var availableProjects: [(id: String, label: String)] = []
  private var latestPayload: DotCrewDashboardPayload?
  private var hasLoadedHTML = false

  init(service: DotCrewService, onOpenWebConsole: ((DotCrewViewMode) -> Void)? = nil) {
    self.service = service
    self.onOpenWebConsole = onOpenWebConsole
    super.init()
  }

  deinit {
    webView?.configuration.userContentController.removeScriptMessageHandler(forName: "dotcrew")
  }

  var isVisible: Bool {
    window?.isVisible == true
  }

  func showWindow(mode: DotCrewViewMode? = nil) {
    let targetMode = mode ?? DotCrewMenuState.loadViewMode()
    if mode != nil || currentViewMode != targetMode {
      currentViewMode = targetMode
      DotCrewMenuState.saveViewMode(targetMode)
    }

    NSRunningApplication.current.activate()
    NSApp.activate()
    if let existing = window {
      applyToolbarForViewMode(currentViewMode)
      if hasLoadedHTML {
        pushViewModeToWebView(currentViewMode)
      }
      existing.deminiaturize(nil)
      existing.orderFrontRegardless()
      existing.makeKeyAndOrderFront(nil)
      reloadData()
      return
    }

    let win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1020, height: 780),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    win.title = Self.windowTitle(for: currentViewMode)
    win.minSize = NSSize(width: 440, height: 540)
    win.isReleasedWhenClosed = false
    win.delegate = self

    let container = NSView(frame: win.contentRect(forFrameRect: win.frame))
    container.autoresizingMask = [.width, .height]

    // Compact native macOS top bar (ChatGPT-style mode dropdown + Source/Project controls + Refresh + Export HTML)
    let toolbarBar = NSView()
    toolbarBar.translatesAutoresizingMaskIntoConstraints = false

    let modePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    modePopup.target = self
    modePopup.action = #selector(viewModeChanged(_:))
    modePopup.translatesAutoresizingMaskIntoConstraints = false
    modePopup.addItem(withTitle: "AutoLoop · 持续总控")
    modePopup.addItem(withTitle: "Subagent · 子智能体")
    modePopup.selectItem(at: currentViewMode == .subagent ? 1 : 0)
    modePopup.toolTip = "切换前台视图焦点（后台 AutoLoop 与 Subagent 双引擎始终同步在线）"
    viewModePopup = modePopup

    let seg = NSSegmentedControl(
      labels: ["全部", "实时", "复盘"],
      trackingMode: .selectOne,
      target: self,
      action: #selector(sourceChanged(_:))
    )
    seg.selectedSegment = 0
    seg.segmentStyle = .texturedRounded
    seg.translatesAutoresizingMaskIntoConstraints = false
    sourceControl = seg

    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    popup.target = self
    popup.action = #selector(projectChanged(_:))
    popup.translatesAutoresizingMaskIntoConstraints = false
    popup.addItem(withTitle: "自动选择项目")
    projectPopup = popup

    let status = NSTextField(labelWithString: "加载中…")
    status.font = NSFont.systemFont(ofSize: 11)
    status.textColor = .secondaryLabelColor
    status.lineBreakMode = .byTruncatingTail
    status.translatesAutoresizingMaskIntoConstraints = false
    statusLabel = status

    let refreshBtn = NSButton(title: "刷新", target: self, action: #selector(refreshClicked))
    refreshBtn.bezelStyle = .rounded
    refreshBtn.translatesAutoresizingMaskIntoConstraints = false

    let webBtn = NSButton(title: "Web 端", target: self, action: #selector(openWebClicked))
    webBtn.bezelStyle = .rounded
    webBtn.toolTip = "在浏览器打开本地 Web 控制台（127.0.0.1:\(DotCrewInfo.defaultWebPort)）"
    webBtn.translatesAutoresizingMaskIntoConstraints = false

    let exportBtn = NSButton(title: "导出 HTML…", target: self, action: #selector(exportHTMLClicked))
    exportBtn.bezelStyle = .rounded
    exportBtn.translatesAutoresizingMaskIntoConstraints = false

    let sep = NSBox()
    sep.boxType = .separator
    sep.translatesAutoresizingMaskIntoConstraints = false

    toolbarBar.addSubview(modePopup)
    toolbarBar.addSubview(seg)
    toolbarBar.addSubview(popup)
    toolbarBar.addSubview(status)
    toolbarBar.addSubview(refreshBtn)
    toolbarBar.addSubview(webBtn)
    toolbarBar.addSubview(exportBtn)

    // WKWebView configured for strictly local, zero-network rendering
    let config = WKWebViewConfiguration()
    let ucc = WKUserContentController()
    ucc.add(WeakScriptMessageHandler(self), name: "dotcrew")
    config.userContentController = ucc
    config.websiteDataStore = .nonPersistent()

    let wv = WKWebView(frame: .zero, configuration: config)
    wv.navigationDelegate = self
    wv.translatesAutoresizingMaskIntoConstraints = false
    wv.setValue(false, forKey: "drawsBackground")
    webView = wv

    container.addSubview(toolbarBar)
    container.addSubview(sep)
    container.addSubview(wv)

    let leadingAutoLoop = status.leadingAnchor.constraint(equalTo: popup.trailingAnchor, constant: 10)
    let leadingSubagent = status.leadingAnchor.constraint(equalTo: modePopup.trailingAnchor, constant: 12)
    statusLeadingAutoLoop = leadingAutoLoop
    statusLeadingSubagent = leadingSubagent

    NSLayoutConstraint.activate([
      toolbarBar.topAnchor.constraint(equalTo: container.topAnchor),
      toolbarBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      toolbarBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      toolbarBar.heightAnchor.constraint(equalToConstant: 44),

      modePopup.leadingAnchor.constraint(equalTo: toolbarBar.leadingAnchor, constant: 14),
      modePopup.centerYAnchor.constraint(equalTo: toolbarBar.centerYAnchor),
      modePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 164),
      modePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 210),

      seg.leadingAnchor.constraint(equalTo: modePopup.trailingAnchor, constant: 10),
      seg.centerYAnchor.constraint(equalTo: toolbarBar.centerYAnchor),

      popup.leadingAnchor.constraint(equalTo: seg.trailingAnchor, constant: 10),
      popup.centerYAnchor.constraint(equalTo: toolbarBar.centerYAnchor),
      popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 130),
      popup.widthAnchor.constraint(lessThanOrEqualToConstant: 220),

      status.centerYAnchor.constraint(equalTo: toolbarBar.centerYAnchor),
      status.trailingAnchor.constraint(lessThanOrEqualTo: refreshBtn.leadingAnchor, constant: -10),

      exportBtn.trailingAnchor.constraint(equalTo: toolbarBar.trailingAnchor, constant: -14),
      exportBtn.centerYAnchor.constraint(equalTo: toolbarBar.centerYAnchor),

      webBtn.trailingAnchor.constraint(equalTo: exportBtn.leadingAnchor, constant: -8),
      webBtn.centerYAnchor.constraint(equalTo: toolbarBar.centerYAnchor),

      refreshBtn.trailingAnchor.constraint(equalTo: webBtn.leadingAnchor, constant: -8),
      refreshBtn.centerYAnchor.constraint(equalTo: toolbarBar.centerYAnchor),

      sep.topAnchor.constraint(equalTo: toolbarBar.bottomAnchor),
      sep.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      sep.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      sep.heightAnchor.constraint(equalToConstant: 1),

      wv.topAnchor.constraint(equalTo: sep.bottomAnchor),
      wv.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      wv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      wv.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])

    win.contentView = container
    window = win
    applyToolbarForViewMode(currentViewMode)
    win.center()
    win.orderFrontRegardless()
    win.makeKeyAndOrderFront(nil)
    hasLoadedHTML = false
    reloadData()
  }

  private static func windowTitle(for mode: DotCrewViewMode) -> String {
    switch mode {
    case .autoloop:
      return "DotCrew · AutoLoop 复盘 (v\(DotCrewInfo.version))"
    case .subagent:
      return "DotCrew · Subagent 控制台 (v\(DotCrewInfo.version))"
    }
  }

  private func applyToolbarForViewMode(_ mode: DotCrewViewMode) {
    let isSubagent = (mode == .subagent)
    let targetIndex = isSubagent ? 1 : 0
    if let modePopup = viewModePopup, modePopup.indexOfSelectedItem != targetIndex {
      modePopup.selectItem(at: targetIndex)
    }
    sourceControl?.isHidden = isSubagent
    projectPopup?.isHidden = isSubagent
    if isSubagent {
      statusLeadingAutoLoop?.isActive = false
      statusLeadingSubagent?.isActive = true
    } else {
      statusLeadingSubagent?.isActive = false
      statusLeadingAutoLoop?.isActive = true
    }
    window?.title = Self.windowTitle(for: mode)
  }

  private func pushViewModeToWebView(_ mode: DotCrewViewMode) {
    let js =
      "if (window.__DOTCREW_SET_VIEW_MODE__) { window.__DOTCREW_SET_VIEW_MODE__('\(mode.rawValue)'); }"
    webView?.evaluateJavaScript(js, completionHandler: nil)
  }

  func reloadData() {
    guard window != nil else { return }
    let viewMode = currentViewMode
    let source = currentSource
    let selected = selectedProjectID
    let settings = DotCrewSettings.load(from: service.paths.settingsJSON)
    statusLabel?.stringValue = "刷新中…"

    workQueue.async { [weak self] in
      guard let self else { return }
      do {
        let payload = try self.service.dashboardPayload(
          reportPath: settings.reportPath,
          days: 30,
          source: source,
          selectedProject: selected,
          viewMode: viewMode
        )
        let payloadJSON = try DotJSON.encodeString(payload, pretty: false)
        DispatchQueue.main.async {
          self.applyPayload(payload, rawJSON: payloadJSON)
        }
      } catch {
        DispatchQueue.main.async {
          self.statusLabel?.stringValue = "加载失败：\(error.localizedDescription)"
        }
      }
    }
  }

  private func applyPayload(_ payload: DotCrewDashboardPayload, rawJSON: String) {
    latestPayload = payload
    syncControls(from: payload)

    if !hasLoadedHTML {
      let html = MCPAppUI.renderStandaloneHTML(
        version: DotCrewInfo.version,
        initialPayloadJSON: rawJSON,
        webAPI: false,
        nativeHost: true
      )
      hasLoadedHTML = true
      webView?.loadHTMLString(html, baseURL: nil)
    } else {
      let safeJS = rawJSON
        .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
        .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
      webView?.evaluateJavaScript(
        "if (window.__DOTCREW_UPDATE__) { window.__DOTCREW_UPDATE__(\(safeJS)); }",
        completionHandler: nil
      )
    }

    updateStatusLabel(from: payload)
  }

  private func updateStatusLabel(from payload: DotCrewDashboardPayload) {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    let ts = formatter.string(from: Date(timeIntervalSince1970: payload.generatedAt))
    if currentViewMode == .subagent {
      statusLabel?.stringValue =
        "通道：\(payload.health.status) · 运行中 \(payload.health.runningCount) · \(ts)"
    } else {
      statusLabel?.stringValue = "数据源：\(payload.cadence.source.rawValue) · \(ts)"
    }
  }

  private func syncControls(from payload: DotCrewDashboardPayload) {
    applyToolbarForViewMode(currentViewMode)

    let sourceIdx: Int
    switch payload.cadence.requestedSource {
    case .live: sourceIdx = 1
    case .reportJSON: sourceIdx = 2
    case .combined, .empty: sourceIdx = 0
    }
    if let seg = sourceControl, seg.selectedSegment != sourceIdx {
      seg.selectedSegment = sourceIdx
    }

    let items: [(id: String, label: String)] = payload.cadence.clockMatrices.map {
      (id: $0.projectID, label: $0.shortLabel)
    }
    availableProjects = items
    guard let popup = projectPopup else { return }
    popup.removeAllItems()
    if items.isEmpty {
      popup.addItem(withTitle: "暂无点阵项目")
      popup.isEnabled = false
    } else {
      popup.isEnabled = true
      for item in items {
        popup.addItem(withTitle: item.label)
      }
      let targetID = payload.selectedProject ?? payload.cadence.defaultClockProjectID
      if let targetID, let idx = items.firstIndex(where: { $0.id == targetID }) {
        popup.selectItem(at: idx)
        selectedProjectID = targetID
      } else {
        popup.selectItem(at: 0)
        selectedProjectID = items.first?.id
      }
    }
  }

  @objc private func viewModeChanged(_ sender: NSPopUpButton) {
    let nextMode: DotCrewViewMode = (sender.indexOfSelectedItem == 1) ? .subagent : .autoloop
    guard nextMode != currentViewMode else { return }
    currentViewMode = nextMode
    DotCrewMenuState.saveViewMode(nextMode)
    applyToolbarForViewMode(nextMode)
    if hasLoadedHTML {
      pushViewModeToWebView(nextMode)
    }
    reloadData()
  }

  @objc private func sourceChanged(_ sender: NSSegmentedControl) {
    switch sender.selectedSegment {
    case 1: currentSource = .live
    case 2: currentSource = .reportJSON
    default: currentSource = .combined
    }
    reloadData()
  }

  @objc private func projectChanged(_ sender: NSPopUpButton) {
    let idx = sender.indexOfSelectedItem
    guard idx >= 0 && idx < availableProjects.count else { return }
    selectedProjectID = availableProjects[idx].id
    reloadData()
  }

  @objc private func refreshClicked() {
    reloadData()
  }

  @objc private func openWebClicked() {
    onOpenWebConsole?(currentViewMode)
  }

  @objc private func exportHTMLClicked() {
    guard let payload = latestPayload else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.html]
    panel.nameFieldStringValue = "dotcrew-cadence.html"
    panel.canCreateDirectories = true
    panel.title = "导出 DotCrew 独立 HTML 观测报告"

    guard let win = window else { return }
    panel.beginSheetModal(for: win) { [weak self] response in
      guard response == .OK, let url = panel.url else { return }
      do {
        let html = try MCPAppUI.renderStandaloneHTML(
          version: DotCrewInfo.version,
          payload: payload
        )
        try Data(html.utf8).write(to: url, options: .atomic)
        self?.statusLabel?.stringValue = "已导出：\(url.lastPathComponent)"
      } catch {
        self?.statusLabel?.stringValue = "导出失败：\(error.localizedDescription)"
      }
    }
  }

  // MARK: - WKNavigationDelegate (Zero External Network Guard)

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = navigationAction.request.url else {
      decisionHandler(.allow)
      return
    }
    let scheme = (url.scheme ?? "").lowercased()
    if scheme == "about" || scheme == "data" || scheme.isEmpty {
      decisionHandler(.allow)
      return
    }
    // Strictly block any external HTTP/HTTPS fetches inside the Observatory WKWebView.
    decisionHandler(.cancel)
  }

  // MARK: - WKScriptMessageHandler (Live Bridge from MCPAppUI JS)

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    guard message.name == "dotcrew",
      let body = message.body as? [String: Any],
      let action = body["action"] as? String
    else { return }

    if let rawViewMode = (body["view_mode"] as? String) ?? (action == "switch_view_mode" ? (body["mode"] as? String) : nil),
      let parsedMode = DotCrewViewMode(rawValue: rawViewMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    {
      currentViewMode = parsedMode
      DotCrewMenuState.saveViewMode(parsedMode)
      applyToolbarForViewMode(parsedMode)
    }
    if let rawSource = body["source"] as? String,
      let parsed = CadenceSourceMode(rawValue: rawSource),
      parsed != .empty
    {
      currentSource = parsed
    }
    if let proj = (body["project_id"] as? String) ?? (body["selected_project"] as? String),
      !proj.isEmpty
    {
      selectedProjectID = proj
    }

    var params = body
    if params["view_mode"] == nil {
      params["view_mode"] = currentViewMode.rawValue
    }
    let settings = DotCrewSettings.load(from: service.paths.settingsJSON)
    if params["report_path"] == nil, let rp = settings.reportPath, !rp.isEmpty {
      params["report_path"] = rp
    }
    let targetViewMode = currentViewMode
    let targetSource = currentSource
    let targetProject = selectedProjectID

    workQueue.async { [weak self] in
      guard let self else { return }
      do {
        let result = try self.service.handleUIAction(action: action, params: params)
        let jsonStr = try DotJSON.format(result, pretty: false)
        let payload = try self.service.dashboardPayload(
          reportPath: settings.reportPath,
          days: 30,
          source: targetSource,
          selectedProject: targetProject,
          viewMode: targetViewMode
        )
        DispatchQueue.main.async {
          self.latestPayload = payload
          self.syncControls(from: payload)
          self.updateStatusLabel(from: payload)
          let safeJS = jsonStr
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
          self.webView?.evaluateJavaScript(
            "if (window.__DOTCREW_UPDATE__) { window.__DOTCREW_UPDATE__(\(safeJS)); }",
            completionHandler: nil
          )
        }
      } catch {
        DispatchQueue.main.async {
          self.statusLabel?.stringValue = "操作失败：\(error.localizedDescription)"
        }
      }
    }
  }
}

// MARK: - Native SwiftUI Settings Window (Gemini-Worker-Style 4-Tab Layout)

private enum DotCrewSettingsTab: Int, CaseIterable {
  case runtime = 0
  case model = 1
  case mcp = 2
  case tools = 3

  var title: String {
    switch self {
    case .runtime: return "运行与后台"
    case .model: return "默认模型"
    case .mcp: return "MCP 接入"
    case .tools: return "权限与工具"
    }
  }
}

private struct DotCrewSettingsView: View {
  @ObservedObject var state: DotCrewMenuState
  let paths: DotCrewPaths
  let webPort: UInt16
  let onSaved: (Double) -> Void
  let onOpenAccessibility: () -> Void
  let onOpenObservatory: () -> Void
  let onOpenWebConsole: () -> Void
  let onWakeChatGPT: (@escaping (Bool, String) -> Void) -> Void
  let onUnpinProfile: () -> Void

  @State private var selectedTab: DotCrewSettingsTab = .runtime
  @State private var reportPath: String
  @State private var defaultMode: DotMode
  @State private var defaultModel: String
  @State private var pollIntervalSec: Double
  @State private var autostartEnabled: Bool
  @State private var autostartLoaded: Bool
  @State private var autostartURL: String
  @State private var isUpdatingAutostart: Bool = false
  @State private var isWakingChatGPT: Bool = false
  @State private var noticeText: String = ""
  @State private var noticeIsError: Bool = false

  private let terracotta = Color(red: 166.0 / 255.0, green: 66.0 / 255.0, blue: 34.0 / 255.0)
  private let slateIndigo = Color(red: 44.0 / 255.0, green: 84.0 / 255.0, blue: 126.0 / 255.0)

  private let mcpClients: [(id: String, label: String, subtitle: String)] = [
    ("agy", "Antigravity (AGY)", "~/.gemini/config/mcp_config.json"),
    ("codex", "Codex CLI", "~/.codex/config.toml"),
    ("claude", "Claude Code", "~/.claude.json"),
    ("cursor", "Cursor", "~/.cursor/mcp.json"),
  ]

  init(
    state: DotCrewMenuState,
    paths: DotCrewPaths,
    webPort: UInt16,
    onSaved: @escaping (Double) -> Void,
    onOpenAccessibility: @escaping () -> Void,
    onOpenObservatory: @escaping () -> Void,
    onOpenWebConsole: @escaping () -> Void,
    onWakeChatGPT: @escaping (@escaping (Bool, String) -> Void) -> Void,
    onUnpinProfile: @escaping () -> Void
  ) {
    self.state = state
    self.paths = paths
    self.webPort = webPort
    self.onSaved = onSaved
    self.onOpenAccessibility = onOpenAccessibility
    self.onOpenObservatory = onOpenObservatory
    self.onOpenWebConsole = onOpenWebConsole
    self.onWakeChatGPT = onWakeChatGPT
    self.onUnpinProfile = onUnpinProfile
    let current = DotCrewSettings.load(from: paths.settingsJSON)
    let launchStatus = DotCrewLaunchAgent.status()
    _reportPath = State(initialValue: current.reportPath ?? "")
    _defaultMode = State(initialValue: current.defaultMode)
    _defaultModel = State(initialValue: current.defaultModel ?? "")
    _pollIntervalSec = State(initialValue: state.pollIntervalSec)
    _autostartEnabled = State(initialValue: (launchStatus["installed"] as? Bool) ?? false)
    _autostartLoaded = State(initialValue: (launchStatus["loaded"] as? Bool) ?? false)
    _autostartURL = State(
      initialValue: (launchStatus["url"] as? String) ?? "http://127.0.0.1:\(webPort)/"
    )
  }

  var body: some View {
    VStack(spacing: 0) {
      // Calm Header strip
      HStack(spacing: 12) {
        Image(nsImage: NSApp.applicationIconImage)
          .resizable()
          .frame(width: 40, height: 40)
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("DotCrew")
              .font(.title3.weight(.semibold))
            Text("v\(DotCrewInfo.version)")
              .font(.caption.monospaced())
              .foregroundStyle(.secondary)
          }
          Text("AutoLoop 总控与 Subagent 调度 · 本地零 Token 监听")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button("Web 控制台") {
          onOpenWebConsole()
        }
        .buttonStyle(.bordered)
        Button("打开观测台") {
          onOpenObservatory()
        }
        .buttonStyle(.bordered)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 14)

      // 4-tab segmented switcher (Gemini-Worker style)
      Picker("设置分类", selection: $selectedTab) {
        ForEach(DotCrewSettingsTab.allCases, id: \.self) { tab in
          Text(tab.title).tag(tab)
        }
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .padding(.horizontal, 16)
      .padding(.bottom, 12)

      Divider()

      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          switch selectedTab {
          case .runtime:
            runtimeTabBody
          case .model:
            modelTabBody
          case .mcp:
            mcpTabBody
          case .tools:
            toolsTabBody
          }
        }
        .padding(16)
      }

      if !noticeText.isEmpty {
        Divider()
        HStack(spacing: 8) {
          Circle()
            .fill(noticeIsError ? terracotta : slateIndigo)
            .frame(width: 7, height: 7)
          Text(noticeText)
            .font(.caption)
            .foregroundStyle(noticeIsError ? terracotta : .primary)
            .textSelection(.enabled)
          Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
      }
    }
    .frame(width: 640, height: 540)
  }

  // MARK: - Tab 1: 运行与后台

  private var runtimeTabBody: some View {
    VStack(alignment: .leading, spacing: 16) {
      GroupBox("后台常驻与快捷操作") {
        VStack(alignment: .leading, spacing: 12) {
          Toggle(
            isOn: Binding(
              get: { autostartEnabled },
              set: { newValue in toggleAutostart(newValue) }
            )
          ) {
            VStack(alignment: .leading, spacing: 2) {
              Text("后台常驻与开机自启（Web 控制台 127.0.0.1:\(webPort)）")
                .font(.subheadline.weight(.medium))
              Text(
                autostartEnabled
                  ? (autostartLoaded
                    ? "已通过 LaunchAgent 加载并常驻运行 · \(autostartURL)"
                    : "已写入 LaunchAgent 配置 · 下次登录自动启动")
                  : "开启后无需保持窗口打开，浏览器随时访问本地 Web 控制台"
              )
              .font(.caption)
              .foregroundStyle(.secondary)
            }
          }
          .disabled(isUpdatingAutostart)

          Divider()

          HStack(spacing: 10) {
            Button("打开 Web 控制台") {
              onOpenWebConsole()
            }
            .buttonStyle(.bordered)
            .tint(slateIndigo)

            Button(isWakingChatGPT ? "正在唤醒…" : "唤醒 ChatGPT.app") {
              wakeChatGPT()
            }
            .buttonStyle(.bordered)
            .disabled(isWakingChatGPT)

            Spacer()
          }
        }
        .padding(8)
      }

      GroupBox("目标实例锁定（多开 Profile）") {
        HStack(spacing: 10) {
          if let pinnedLabel = state.pinnedDisplayLabel {
            Circle()
              .fill(slateIndigo)
              .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
              Text("已锁定：\(pinnedLabel)")
                .font(.subheadline.weight(.medium))
              Text(
                state.pinnedFromEnv
                  ? "当前由环境变量 DOTCREW_TARGET_PROFILE 指定"
                  : "所有派单与探针将精准路由至该 ChatGPT.app 实例"
              )
              .font(.caption)
              .foregroundStyle(.secondary)
            }
            Spacer()
            if !state.pinnedFromEnv {
              Button("解除锁定") {
                unpinTargetProfile()
              }
              .buttonStyle(.bordered)
              .tint(terracotta)
            }
          } else {
            VStack(alignment: .leading, spacing: 2) {
              Text("未锁定特定实例（自动匹配）")
                .font(.subheadline.weight(.medium))
              Text("多开 ChatGPT.app 时可用 `dotcrew instances` 与 `dotcrew pin <profile>` 锁定目标实例。")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
          }
        }
        .padding(8)
      }

      GroupBox("轮询与复盘数据源") {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 12) {
            Text("状态自动轮询间隔")
              .font(.subheadline.weight(.medium))
            Picker("轮询间隔", selection: $pollIntervalSec) {
              Text("1 秒").tag(1.0)
              Text("2 秒").tag(2.0)
              Text("5 秒").tag(5.0)
              Text("10 秒").tag(10.0)
            }
            .labelsHidden()
            .frame(width: 110)
            Spacer()
          }

          VStack(alignment: .leading, spacing: 6) {
            Text("默认 report.json 路径（可选）")
              .font(.subheadline.weight(.medium))
            HStack(spacing: 8) {
              TextField("留空时自动检测项目内 evidence/report.json", text: $reportPath)
                .textFieldStyle(.roundedBorder)
              Button("选择…") {
                chooseReportFile()
              }
              if !reportPath.isEmpty {
                Button("清除") {
                  reportPath = ""
                }
              }
            }
          }

          HStack {
            Spacer()
            Button("保存设置") {
              saveSettings()
            }
            .buttonStyle(.borderedProminent)
            .tint(terracotta)
          }
        }
        .padding(8)
      }
    }
  }

  // MARK: - Tab 2: 默认模型

  private var modelTabBody: some View {
    GroupBox("Subagent 默认模式与模型") {
      VStack(alignment: .leading, spacing: 14) {
        VStack(alignment: .leading, spacing: 6) {
          Text("默认交互模式")
            .font(.subheadline.weight(.medium))
          Picker("模式", selection: $defaultMode) {
            Text("Dot").tag(DotMode.dot)
            Text("ChatGPT").tag(DotMode.chatgpt)
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .frame(width: 220)
        }

        VStack(alignment: .leading, spacing: 6) {
          Text("默认模型（留空跟随当前窗口模型）")
            .font(.subheadline.weight(.medium))
          TextField("例如 gpt-6.2-sol（免费快道）或留空", text: $defaultModel)
            .textFieldStyle(.roundedBorder)
          Text("提示：填入 gpt-6.2-sol 可直走免费 GPT-6.2 Sol Instant 快道；留空则自动沿用 ChatGPT.app 当前已选模型。")
            .font(.caption)
            .foregroundStyle(.secondary)
          HStack(spacing: 8) {
            Button("跟随当前模型") {
              defaultModel = ""
            }
            .buttonStyle(.bordered)
            Button("使用 gpt-6.2-sol（免费快道）") {
              defaultMode = .chatgpt
              defaultModel = "gpt-6.2-sol"
            }
            .buttonStyle(.bordered)
            .tint(slateIndigo)
            Spacer()
          }
        }

        Divider()

        HStack {
          Spacer()
          Button("保存设置") {
            saveSettings()
          }
          .buttonStyle(.borderedProminent)
          .tint(terracotta)
        }
      }
      .padding(8)
    }
  }

  // MARK: - Tab 3: MCP 接入

  private var mcpTabBody: some View {
    GroupBox("MCP 客户端一键配置（dotcrew）") {
      VStack(alignment: .leading, spacing: 10) {
        ForEach(mcpClients, id: \.id) { client in
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
              Text(client.label)
                .font(.subheadline.weight(.medium))
              Text(client.subtitle)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button("复制配置") {
              copyMCPConfig(client: client.id, label: client.label)
            }
            .buttonStyle(.bordered)
            Button("写入配置") {
              writeMCPConfig(client: client.id, label: client.label)
            }
            .buttonStyle(.bordered)
            .tint(slateIndigo)
          }
          if client.id != mcpClients.last?.id {
            Divider()
          }
        }
      }
      .padding(8)
    }
  }

  // MARK: - Tab 4: 权限与工具

  private var toolsTabBody: some View {
    VStack(alignment: .leading, spacing: 16) {
      GroupBox("辅助功能权限（macOS Accessibility）") {
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .center, spacing: 8) {
            Circle()
              .fill(state.accessibilityTrusted ? slateIndigo : terracotta)
              .frame(width: 8, height: 8)
            Text(
              state.accessibilityTrusted
                ? "已授权 · 只读探针与后台调度已就绪"
                : "尚未授权 · 点击右侧按钮前往系统设置开启"
            )
            .font(.subheadline.weight(.medium))
            Spacer()
            Button(state.accessibilityTrusted ? "打开系统设置…" : "一键授权引导…") {
              onOpenAccessibility()
            }
            .buttonStyle(.bordered)
            .tint(state.accessibilityTrusted ? slateIndigo : terracotta)
          }
          Text("正式签名版一次授权永久有效；如曾用 ad-hoc 旧版升级开关仍亮，先点「-」移除再重勾。")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(8)
      }

      GroupBox("命令行与本地技能") {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 10) {
            Button("安装 dotcrew CLI") {
              installCLI()
            }
            Button("同步 SKILL.md") {
              syncSkills()
            }
            Button("查看数据目录") {
              try? paths.ensureDataDir()
              NSWorkspace.shared.open(paths.dataDir)
            }
            Spacer()
          }
          Text("数据目录：\(paths.dataDir.path)")
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        }
        .padding(8)
      }
    }
  }

  // MARK: - Actions

  private func toggleAutostart(_ enable: Bool) {
    isUpdatingAutostart = true
    let targetPort = webPort
    let trimmedReport = reportPath.trimmingCharacters(in: .whitespacesAndNewlines)
    let effectiveReport = trimmedReport.isEmpty ? nil : trimmedReport
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let res: [String: Any]
        if enable {
          res = try DotCrewLaunchAgent.enable(port: targetPort, reportPath: effectiveReport)
        } else {
          res = try DotCrewLaunchAgent.disable()
        }
        let installed = (res["installed"] as? Bool) ?? enable
        let loaded = (res["loaded"] as? Bool) ?? false
        let url = (res["url"] as? String) ?? "http://127.0.0.1:\(targetPort)/"
        DispatchQueue.main.async {
          isUpdatingAutostart = false
          autostartEnabled = installed
          autostartLoaded = loaded
          autostartURL = url
          noticeIsError = false
          noticeText =
            enable
            ? "已启用后台常驻与开机自启（\(url)）。"
            : "已关闭后台常驻与开机自启（已移除 LaunchAgent）。"
        }
      } catch {
        let latest = DotCrewLaunchAgent.status()
        DispatchQueue.main.async {
          isUpdatingAutostart = false
          autostartEnabled = (latest["installed"] as? Bool) ?? false
          autostartLoaded = (latest["loaded"] as? Bool) ?? false
          noticeIsError = true
          noticeText = "切换后台自启失败：\(error.localizedDescription)"
        }
      }
    }
  }

  private func wakeChatGPT() {
    isWakingChatGPT = true
    onWakeChatGPT { ok, detail in
      isWakingChatGPT = false
      noticeIsError = !ok
      noticeText = detail
    }
  }

  private func unpinTargetProfile() {
    do {
      var updated = DotCrewSettings.load(from: paths.settingsJSON)
      updated.targetProfile = nil
      updated.targetProfileAlias = nil
      updated.targetUserDataDir = nil
      try updated.save(to: paths.settingsJSON)
      state.reloadPinnedProfile(settingsURL: paths.settingsJSON)
      onUnpinProfile()
      noticeIsError = false
      noticeText = "已解除目标实例锁定，恢复自动匹配 ChatGPT.app。"
    } catch {
      noticeIsError = true
      noticeText = "解除锁定失败：\(error.localizedDescription)"
    }
  }

  private func chooseReportFile() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.title = "选择 AutoLoop report.json"
    if panel.runModal() == .OK, let url = panel.url {
      reportPath = url.path
    }
  }

  private func saveSettings() {
    do {
      var updated = DotCrewSettings.load(from: paths.settingsJSON)
      let trimmedReport = reportPath.trimmingCharacters(in: .whitespacesAndNewlines)
      let trimmedModel = defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
      updated.reportPath = trimmedReport.isEmpty ? nil : trimmedReport
      updated.defaultMode = defaultMode
      updated.defaultModel = trimmedModel.isEmpty ? nil : trimmedModel
      try updated.save(to: paths.settingsJSON)
      DotCrewMenuState.savePollInterval(pollIntervalSec)
      state.pollIntervalSec = pollIntervalSec
      onSaved(pollIntervalSec)
      noticeIsError = false
      noticeText = "已保存至 \(paths.settingsJSON.path)"
    } catch {
      noticeIsError = true
      noticeText = "保存失败：\(error.localizedDescription)"
    }
  }

  private func copyMCPConfig(client: String, label: String) {
    let text = DotCrewClientIntegration.copyableConfigText(for: client)
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
    noticeIsError = false
    noticeText = "已复制 \(label) 的 dotcrew MCP 配置到剪贴板。"
  }

  private func writeMCPConfig(client: String, label: String) {
    do {
      let res = try DotCrewClientIntegration.connect(
        client: client,
        write: true,
        remove: false,
        dataDir: paths.dataDir
      )
      let cfgPath = (res["config_path"] as? String) ?? ""
      noticeIsError = false
      noticeText = "已安全写入 \(label)（含 0600 备份）：\(cfgPath)"
    } catch {
      noticeIsError = true
      noticeText = "写入 \(label) 失败：\(error.localizedDescription)"
    }
  }

  private func installCLI() {
    do {
      let res = try DotCrewClientIntegration.installCLISymlink()
      noticeIsError = false
      noticeText = "已安装命令行链接：\(res.linkPath) -> \(res.targetPath)"
    } catch {
      noticeIsError = true
      noticeText = "安装 CLI 失败：\(error.localizedDescription)"
    }
  }

  private func syncSkills() {
    do {
      let synced = try DotCrewClientIntegration.syncSharedSkill()
      noticeIsError = false
      noticeText =
        synced.isEmpty
        ? "未发现已安装的本地 Agent 技能目录。"
        : "已同步 SKILL.md 至 \(synced.count) 个目录。"
    } catch {
      noticeIsError = true
      noticeText = "同步 SKILL.md 失败：\(error.localizedDescription)"
    }
  }
}

// MARK: - Native Menu-Bar Delegate (`DotCrewMenuBar`)

final class DotCrewMenuBar: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private let service: DotCrewService
  private let launchAction: DotCrewLaunchAction
  private var ownsScheduler: Bool
  private let state = DotCrewMenuState()
  private let pollQueue = DispatchQueue(label: "DotCrew.menubar.poll", qos: .utility)

  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let menu = NSMenu()

  private let headlineItem = NSMenuItem(
    title: "DotCrew v\(DotCrewInfo.version) · 启动中",
    action: nil,
    keyEquivalent: ""
  )
  private let countsItem = NSMenuItem(title: "运行中 0 · 排队 0 · 待确认 0", action: nil, keyEquivalent: "")
  private let quotaItem = NSMenuItem(title: "额度 · 检查中", action: nil, keyEquivalent: "")
  private let pinnedProfileItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
  private let unpinProfileItem = NSMenuItem(
    title: "解除锁定",
    action: #selector(unpinProfileFromMenu),
    keyEquivalent: ""
  )
  private let accessibilityItem = NSMenuItem(
    title: "请求辅助功能授权…",
    action: #selector(openAccessibilitySettings),
    keyEquivalent: ""
  )
  private let autoLoopItem = NSMenuItem(
    title: "打开 AutoLoop 复盘…",
    action: #selector(openAutoLoopObservatory),
    keyEquivalent: "o"
  )
  private let subagentItem: NSMenuItem = {
    let item = NSMenuItem(
      title: "打开 Subagent 控制台…",
      action: #selector(openSubagentConsole),
      keyEquivalent: "o"
    )
    item.keyEquivalentModifierMask = [.command, .shift]
    return item
  }()
  private let webConsoleItem: NSMenuItem = {
    let item = NSMenuItem(
      title: "在浏览器打开 Web 控制台…",
      action: #selector(openWebConsoleDefault),
      keyEquivalent: "w"
    )
    item.keyEquivalentModifierMask = [.command, .option]
    return item
  }()
  private let wakeChatGPTItem = NSMenuItem(
    title: "唤醒 ChatGPT.app",
    action: #selector(wakeChatGPTFromMenu),
    keyEquivalent: ""
  )
  private let settingsItem = NSMenuItem(
    title: "设置…",
    action: #selector(openSettings),
    keyEquivalent: ","
  )
  private let pauseItem = NSMenuItem(
    title: "暂停派单",
    action: #selector(toggleDispatch),
    keyEquivalent: ""
  )
  private let dataDirItem = NSMenuItem(
    title: "查看数据目录",
    action: #selector(openDataDirectory),
    keyEquivalent: ""
  )
  private let quitItem = NSMenuItem(
    title: "退出 DotCrew",
    action: #selector(NSApplication.terminate(_:)),
    keyEquivalent: "q"
  )

  private var observatoryController: DotCrewObservatoryController?
  private var settingsWindow: NSWindow?
  private var webServer: DotCrewWebServer?
  private var webConsolePort: UInt16 = DotCrewInfo.defaultWebPort
  private var queueObserver: DotQueueObserver?
  private var activateUIObserver: DotDarwinObserver?
  private var openSettingsObserver: DotDarwinObserver?
  private var refreshTimer: Timer?
  private var isPollingHealth = false

  init(
    service: DotCrewService,
    launchAction: DotCrewLaunchAction = .none,
    ownsScheduler: Bool = true
  ) {
    self.service = service
    self.launchAction = launchAction
    self.ownsScheduler = ownsScheduler
    super.init()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    menu.delegate = self
    menu.autoenablesItems = false

    headlineItem.isEnabled = false
    countsItem.isEnabled = false
    quotaItem.isEnabled = false
    pinnedProfileItem.isEnabled = false
    pinnedProfileItem.isHidden = true
    unpinProfileItem.target = self
    unpinProfileItem.isHidden = true

    accessibilityItem.target = self
    accessibilityItem.isHidden = AXIsProcessTrusted()
    autoLoopItem.target = self
    subagentItem.target = self
    webConsoleItem.target = self
    wakeChatGPTItem.target = self
    wakeChatGPTItem.isHidden = true
    settingsItem.target = self
    pauseItem.target = self
    dataDirItem.target = self
    quitItem.target = NSApp

    menu.addItem(headlineItem)
    menu.addItem(countsItem)
    menu.addItem(quotaItem)
    menu.addItem(pinnedProfileItem)
    menu.addItem(unpinProfileItem)
    menu.addItem(accessibilityItem)
    menu.addItem(.separator())
    menu.addItem(autoLoopItem)
    menu.addItem(subagentItem)
    menu.addItem(webConsoleItem)
    menu.addItem(wakeChatGPTItem)
    menu.addItem(settingsItem)
    menu.addItem(.separator())
    menu.addItem(pauseItem)
    menu.addItem(dataDirItem)
    menu.addItem(.separator())
    menu.addItem(quitItem)

    statusItem.menu = menu
    statusItem.autosaveName = "DotCrewStatusItem"

    // Start embedded loopback Web Console (`127.0.0.1:3858`) when port is available;
    // if an external `dotcrew web` process already owns the port, reuse it seamlessly.
    let preferredPort = Self.configuredWebPort()
    webConsolePort = preferredPort
    let server = DotCrewWebServer(service: service, port: preferredPort)
    if let bound = try? server.start() {
      webServer = server
      webConsolePort = bound
    }

    // Start background scheduler when this GUI owns worker.lock; otherwise stay live in companion mode
    // alongside an active `dotcrew mcp` or `dotcrew daemon` process and auto-promote if the lock frees.
    let pollInterval = state.pollIntervalSec
    if ownsScheduler {
      service.scheduler.start(pollIntervalSec: max(1.0, pollInterval))
    }

    // Instant wakeup when any CLI/MCP client modifies SQLite WAL
    queueObserver = DotQueueObserver(queue: pollQueue) { [weak self] in
      self?.refreshHealthAsync()
    }

    // Surface window immediately when user re-opens DotCrew.app from Finder / Spotlight
    activateUIObserver = DotDarwinObserver(
      name: DotCrewInfo.activateUINotification,
      queue: .main
    ) { [weak self] in
      self?.openObservatory(mode: DotCrewMenuState.loadViewMode())
    }
    openSettingsObserver = DotDarwinObserver(
      name: DotCrewInfo.openSettingsNotification,
      queue: .main
    ) { [weak self] in
      self?.openSettings()
    }

    scheduleRefreshTimer(interval: pollInterval)
    updateStatusUI()
    refreshHealthAsync()

    switch launchAction {
    case .openSettings:
      openSettings()
    case .openObservatory(let mode):
      openObservatory(mode: mode)
    case .none:
      break
    }

    // On interactive app launch, trigger macOS's native Accessibility prompt once if not yet trusted
    // so macOS automatically registers DotCrew.app in Privacy & Security -> Accessibility.
    if launchAction != .none && !AXIsProcessTrusted() {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
        self?.requestAccessibilityPermission(openSettingsFallback: false)
      }
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    refreshTimer?.invalidate()
    refreshTimer = nil
    webServer?.stop()
    webServer = nil
    queueObserver = nil
    activateUIObserver = nil
    openSettingsObserver = nil
    if ownsScheduler {
      service.scheduler.stop()
      service.scheduler.releaseDaemonLock()
    }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    openObservatory(mode: nil)
    return true
  }

  func menuWillOpen(_ menu: NSMenu) {
    refreshHealthAsync()
  }

  // MARK: - Polling & Live State Derivation

  private func scheduleRefreshTimer(interval: Double) {
    refreshTimer?.invalidate()
    let effective = max(1.0, min(60.0, interval))
    refreshTimer = Timer.scheduledTimer(withTimeInterval: effective, repeats: true) { [weak self] _ in
      self?.refreshHealthAsync()
    }
  }

  private func refreshHealthAsync() {
    guard !isPollingHealth else { return }
    isPollingHealth = true
    pollQueue.async { [weak self] in
      guard let self else { return }
      let trusted = AXIsProcessTrusted()
      // Only hold worker.lock when this GUI process actually has Accessibility permission;
      // if untrusted, yield worker.lock so a trusted `dotcrew mcp` / `dotcrew daemon` can execute jobs.
      if trusted && !self.ownsScheduler && self.service.scheduler.acquireDaemonLock() {
        self.ownsScheduler = true
        _ = try? self.service.scheduler.bootstrap()
        let interval = max(1.0, DotCrewMenuState.loadPollInterval())
        self.service.scheduler.start(pollIntervalSec: interval)
      } else if !trusted && self.ownsScheduler {
        self.service.scheduler.stop()
        self.service.scheduler.releaseDaemonLock()
        self.ownsScheduler = false
      }
      let paused = FileManager.default.fileExists(atPath: self.service.paths.pausedFlag.path)
      let health = try? self.service.healthCheck()
      DispatchQueue.main.async {
        self.isPollingHealth = false
        self.state.accessibilityTrusted = trusted
        self.state.paused = paused
        self.state.health = health
        self.updateStatusUI()
        if self.observatoryController?.isVisible == true {
          self.observatoryController?.reloadData()
        }
      }
    }
  }

  private func liveStateDisplay(
    health: DotHealthResponse?,
    paused: Bool,
    trusted: Bool
  ) -> (label: String, badge: String, attention: Bool) {
    if paused {
      return ("已暂停派单", "⏸", false)
    }
    if !trusted {
      return ("需辅助功能权限", "!", true)
    }
    guard let health else {
      return ("检查中", "", false)
    }
    if health.runningCount > 0 {
      return ("运行中 \(health.runningCount)", "\(health.runningCount)", false)
    }
    if health.quota.exhausted && !health.quota.upgradeRequired && !health.availableModels.isEmpty {
      return ("可用 \(health.availableModels[0])", "", false)
    }
    if health.quota.exhausted || health.quota.upgradeRequired {
      return ("额度耗尽", "!", true)
    }
    if let blocker = health.blockerCode?.lowercased() {
      if blocker == "draft_present" || blocker == "busy_or_draft" {
        return ("草稿阻塞", "!", true)
      }
      if blocker == "chatgpt_window_minimized" || blocker == "ax_tree_not_materialized" {
        return ("待机 · 自动唤醒", "", false)
      }
    }
    if !health.probe.appRunning {
      return ("待机 · 自动唤醒", "", false)
    }
    if health.probe.webAreaReached && health.probe.canDrive {
      return ("已就绪", "", false)
    }
    if let blocker = health.blockerCode, !blocker.isEmpty {
      return ("受阻（\(blocker)）", "!", true)
    }
    return ("已就绪", "", false)
  }

  private func updateStatusUI() {
    let health = state.health
    let paused = state.paused
    let trusted = state.accessibilityTrusted
    let display = liveStateDisplay(health: health, paused: paused, trusted: trusted)

    headlineItem.title = "DotCrew v\(DotCrewInfo.version) · \(display.label)"
    let running = health?.runningCount ?? 0
    let queued = health?.queuedCount ?? 0
    let unconfirmed = health?.unconfirmedCount ?? 0
    let schedulerRole =
      ownsScheduler ? "本应用托管" : (trusted ? "MCP 托管" : "待授辅助功能")
    countsItem.title = "运行中 \(running) · 排队 \(queued) · 待确认 \(unconfirmed) · \(schedulerRole)"

    if let q = health?.quota {
      if q.exhausted && !q.upgradeRequired && !q.availableModels.isEmpty {
        let freeName = q.availableModels[0]
        let reset = q.resetAtRaw.map { "（恢复 \($0)）" } ?? ""
        quotaItem.title = "额度 · 高级锁 / 免费可用 \(freeName)\(reset)"
      } else if q.exhausted || q.upgradeRequired {
        let reset = q.resetAtRaw.map { "（\($0)）" } ?? ""
        quotaItem.title = "额度 · 已耗尽\(reset)"
      } else if let model = q.activeModel, !model.isEmpty {
        quotaItem.title = "额度 · 正常（\(model)）"
      } else {
        quotaItem.title = "额度 · 正常"
      }
    } else {
      quotaItem.title = "额度 · 尚未读取"
    }

    state.reloadPinnedProfile(settingsURL: service.paths.settingsJSON)
    if let pinnedLabel = state.pinnedDisplayLabel {
      let envSuffix = state.pinnedFromEnv ? "（环境变量）" : ""
      pinnedProfileItem.title = "目标实例 · 已锁定 \(pinnedLabel)\(envSuffix)"
      pinnedProfileItem.isHidden = false
      unpinProfileItem.isHidden = state.pinnedFromEnv
    } else {
      pinnedProfileItem.isHidden = true
      unpinProfileItem.isHidden = true
    }

    accessibilityItem.isHidden = trusted
    let blockerLower = health?.blockerCode?.lowercased() ?? ""
    let showWakeItem =
      trusted
      && (health?.probe.appRunning == false
        || blockerLower == "chatgpt_window_minimized"
        || blockerLower == "ax_tree_not_materialized")
    wakeChatGPTItem.isHidden = !showWakeItem
    pauseItem.title = paused ? "恢复派单" : "暂停派单"

    guard let button = statusItem.button else { return }
    button.image = Self.makeTemplateMenuBarGlyph(attention: display.attention, paused: paused)
    button.imagePosition = display.badge.isEmpty ? .imageOnly : .imageLeading
    button.title = display.badge.isEmpty ? "" : " \(display.badge)"
    let tooltip = "\(headlineItem.title) · \(countsItem.title)"
    button.toolTip = tooltip
    button.setAccessibilityLabel(tooltip)
  }

  /// Crisp 18x18 CoreGraphics macOS menu-bar template glyph representing DotCrew's orbital dual-dot mark.
  private static func makeTemplateMenuBarGlyph(attention: Bool, paused: Bool) -> NSImage {
    let size = NSSize(width: 18, height: 18)
    let image = NSImage(size: size, flipped: false) { rect in
      guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
      ctx.setShouldAntialias(true)
      ctx.setAllowsAntialiasing(true)

      let strokeColor = NSColor.black.cgColor
      let center = CGPoint(x: rect.midX, y: rect.midY)

      // Outer orbital cadence ring
      let ringR: CGFloat = 6.8
      ctx.setStrokeColor(strokeColor)
      ctx.setLineWidth(1.35)
      if paused {
        ctx.setLineDash(phase: 0, lengths: [2.2, 2.0])
      }
      ctx.strokeEllipse(
        in: CGRect(x: center.x - ringR, y: center.y - ringR, width: ringR * 2, height: ringR * 2)
      )
      ctx.setLineDash(phase: 0, lengths: [])

      // Dual DotCrew inner dots (larger left primary + smaller right satellite)
      ctx.setFillColor(strokeColor)
      let leftR: CGFloat = 2.6
      let rightR: CGFloat = 1.7
      ctx.fillEllipse(
        in: CGRect(
          x: center.x - 2.3 - leftR,
          y: center.y - leftR,
          width: leftR * 2,
          height: leftR * 2
        )
      )
      ctx.fillEllipse(
        in: CGRect(
          x: center.x + 2.8 - rightR,
          y: center.y - rightR,
          width: rightR * 2,
          height: rightR * 2
        )
      )

      // Subtle top-right alert dot on the orbital ring when attention is required
      if attention {
        let dotR: CGFloat = 2.0
        ctx.fillEllipse(
          in: CGRect(
            x: rect.maxX - dotR * 2 - 0.5,
            y: rect.maxY - dotR * 2 - 0.5,
            width: dotR * 2,
            height: dotR * 2
          )
        )
      }
      return true
    }
    image.isTemplate = true
    return image
  }

  // MARK: - Actions

  private static func configuredWebPort() -> UInt16 {
    if let raw = ProcessInfo.processInfo.environment["DOTCREW_WEB_PORT"]?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      let parsed = UInt16(raw),
      parsed > 0
    {
      return parsed
    }
    return DotCrewInfo.defaultWebPort
  }

  private func openWebConsole(mode: DotCrewViewMode? = nil) {
    if webServer == nil {
      let server = DotCrewWebServer(service: service, port: webConsolePort)
      if let bound = try? server.start() {
        webServer = server
        webConsolePort = bound
      }
    }
    let query = mode.map { "?mode=\($0.rawValue)" } ?? ""
    if let url = URL(string: "http://127.0.0.1:\(webConsolePort)/\(query)") {
      NSWorkspace.shared.open(url)
    }
  }

  private func openObservatory(mode: DotCrewViewMode?) {
    if observatoryController == nil {
      observatoryController = DotCrewObservatoryController(
        service: service,
        onOpenWebConsole: { [weak self] activeMode in
          self?.openWebConsole(mode: activeMode)
        }
      )
    }
    observatoryController?.showWindow(mode: mode)
  }

  @objc private func openAutoLoopObservatory() {
    openObservatory(mode: .autoloop)
  }

  @objc private func openSubagentConsole() {
    openObservatory(mode: .subagent)
  }

  @objc private func openWebConsoleDefault() {
    openWebConsole(mode: DotCrewMenuState.loadViewMode())
  }

  private func wakeChatGPTAsync(completion: ((Bool, String) -> Void)? = nil) {
    pollQueue.async { [weak self] in
      guard let self else { return }
      do {
        let woke = try self.service.wakeChatGPT()
        let msg =
          woke
          ? "已在后台唤醒 ChatGPT.app，正在刷新实时状态。"
          : "已尝试唤醒 ChatGPT.app，请确认辅助功能已授权。"
        DispatchQueue.main.async {
          completion?(woke, msg)
          self.refreshHealthAsync()
        }
      } catch {
        let msg = "唤醒 ChatGPT.app 失败：\(error.localizedDescription)"
        DispatchQueue.main.async {
          completion?(false, msg)
          self.refreshHealthAsync()
        }
      }
    }
  }

  @objc private func wakeChatGPTFromMenu() {
    wakeChatGPTAsync()
  }

  @objc private func unpinProfileFromMenu() {
    do {
      var updated = DotCrewSettings.load(from: service.paths.settingsJSON)
      updated.targetProfile = nil
      updated.targetProfileAlias = nil
      updated.targetUserDataDir = nil
      try updated.save(to: service.paths.settingsJSON)
      state.reloadPinnedProfile(settingsURL: service.paths.settingsJSON)
      DotQueueNotify.postQueueChanged()
      updateStatusUI()
      refreshHealthAsync()
    } catch {
      let alert = NSAlert(error: error)
      alert.runModal()
    }
  }

  @objc private func openSettings() {
    state.reloadPinnedProfile(settingsURL: service.paths.settingsJSON)
    NSRunningApplication.current.activate()
    NSApp.activate()
    if let existing = settingsWindow, existing.isVisible {
      existing.deminiaturize(nil)
      existing.orderFrontRegardless()
      existing.makeKeyAndOrderFront(nil)
      return
    }

    let win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 540),
      styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered,
      defer: false
    )
    win.title = "DotCrew 设置 · v\(DotCrewInfo.version)"
    win.isReleasedWhenClosed = false
    win.contentView = NSHostingView(
      rootView: DotCrewSettingsView(
        state: state,
        paths: service.paths,
        webPort: webConsolePort,
        onSaved: { [weak self] newPollSec in
          self?.scheduleRefreshTimer(interval: newPollSec)
          self?.observatoryController?.reloadData()
        },
        onOpenAccessibility: { [weak self] in
          self?.openAccessibilitySettings()
        },
        onOpenObservatory: { [weak self] in
          self?.openObservatory(mode: nil)
        },
        onOpenWebConsole: { [weak self] in
          self?.openWebConsole(mode: DotCrewMenuState.loadViewMode())
        },
        onWakeChatGPT: { [weak self] done in
          self?.wakeChatGPTAsync(completion: done)
        },
        onUnpinProfile: { [weak self] in
          DotQueueNotify.postQueueChanged()
          self?.updateStatusUI()
          self?.refreshHealthAsync()
        }
      )
    )
    win.center()
    win.orderFrontRegardless()
    win.makeKeyAndOrderFront(nil)
    settingsWindow = win
  }

  @objc private func toggleDispatch() {
    let url = service.paths.pausedFlag
    let fm = FileManager.default
    do {
      try service.paths.ensureDataDir()
      if fm.fileExists(atPath: url.path) {
        try fm.removeItem(at: url)
      } else {
        try Data().write(to: url, options: .atomic)
      }
      DotQueueNotify.postQueueChanged()
      refreshHealthAsync()
    } catch {
      let alert = NSAlert(error: error)
      alert.runModal()
    }
  }

  @objc private func openDataDirectory() {
    try? service.paths.ensureDataDir()
    NSWorkspace.shared.open(service.paths.dataDir)
  }

  private func requestAccessibilityPermission(openSettingsFallback: Bool) {
    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    let trusted = AXIsProcessTrustedWithOptions(options)
    state.accessibilityTrusted = trusted
    updateStatusUI()
    if trusted {
      refreshHealthAsync()
      return
    }
    if openSettingsFallback,
      let url = URL(
        string:
          "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
      )
    {
      NSWorkspace.shared.open(url)
    }
  }

  @objc private func openAccessibilitySettings() {
    requestAccessibilityPermission(openSettingsFallback: true)
  }
}
