import AppKit
import ApplicationServices
import DotCrewCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// MARK: - Launch Intent & Live Menu State

enum DotCrewLaunchAction {
  case none
  case openSettings
  case openObservatory
}

enum DotCrewPreferencesKeys {
  static let autoPollIntervalSec = "DotCrew.autoPollIntervalSec"
}

final class DotCrewMenuState: ObservableObject {
  @Published var health: DotHealthResponse?
  @Published var accessibilityTrusted: Bool = AXIsProcessTrusted()
  @Published var paused: Bool = false
  @Published var pollIntervalSec: Double = DotCrewMenuState.loadPollInterval()

  static func loadPollInterval() -> Double {
    let v = UserDefaults.standard.double(forKey: DotCrewPreferencesKeys.autoPollIntervalSec)
    return v >= 1.0 ? v : 2.0
  }

  static func savePollInterval(_ sec: Double) {
    let clamped = max(1.0, min(60.0, sec))
    UserDefaults.standard.set(clamped, forKey: DotCrewPreferencesKeys.autoPollIntervalSec)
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
  private let workQueue = DispatchQueue(label: "DotCrew.observatory", qos: .userInitiated)
  private var window: NSWindow?
  private var webView: WKWebView?
  private var sourceControl: NSSegmentedControl?
  private var projectPopup: NSPopUpButton?
  private var statusLabel: NSTextField?

  private var currentSource: CadenceSourceMode = .combined
  private var selectedProjectID: String?
  private var availableProjects: [(id: String, label: String)] = []
  private var latestPayload: DotCrewDashboardPayload?
  private var hasLoadedHTML = false

  init(service: DotCrewService) {
    self.service = service
    super.init()
  }

  deinit {
    webView?.configuration.userContentController.removeScriptMessageHandler(forName: "dotcrew")
  }

  var isVisible: Bool {
    window?.isVisible == true
  }

  func showWindow() {
    NSRunningApplication.current.activate()
    NSApp.activate()
    if let existing = window {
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
    win.title = "DotCrew · Cadence 观测台 (v\(DotCrewInfo.version))"
    win.minSize = NSSize(width: 440, height: 540)
    win.isReleasedWhenClosed = false
    win.delegate = self

    let container = NSView(frame: win.contentRect(forFrameRect: win.frame))
    container.autoresizingMask = [.width, .height]

    // Compact native macOS top bar (Refresh + Source switcher + Project switcher + Export HTML)
    let toolbarBar = NSView()
    toolbarBar.translatesAutoresizingMaskIntoConstraints = false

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

    let exportBtn = NSButton(title: "导出 HTML…", target: self, action: #selector(exportHTMLClicked))
    exportBtn.bezelStyle = .rounded
    exportBtn.translatesAutoresizingMaskIntoConstraints = false

    let sep = NSBox()
    sep.boxType = .separator
    sep.translatesAutoresizingMaskIntoConstraints = false

    toolbarBar.addSubview(seg)
    toolbarBar.addSubview(popup)
    toolbarBar.addSubview(status)
    toolbarBar.addSubview(refreshBtn)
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

    NSLayoutConstraint.activate([
      toolbarBar.topAnchor.constraint(equalTo: container.topAnchor),
      toolbarBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      toolbarBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      toolbarBar.heightAnchor.constraint(equalToConstant: 44),

      seg.leadingAnchor.constraint(equalTo: toolbarBar.leadingAnchor, constant: 14),
      seg.centerYAnchor.constraint(equalTo: toolbarBar.centerYAnchor),

      popup.leadingAnchor.constraint(equalTo: seg.trailingAnchor, constant: 10),
      popup.centerYAnchor.constraint(equalTo: toolbarBar.centerYAnchor),
      popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 140),
      popup.widthAnchor.constraint(lessThanOrEqualToConstant: 240),

      status.leadingAnchor.constraint(equalTo: popup.trailingAnchor, constant: 10),
      status.centerYAnchor.constraint(equalTo: toolbarBar.centerYAnchor),
      status.trailingAnchor.constraint(lessThanOrEqualTo: refreshBtn.leadingAnchor, constant: -10),

      exportBtn.trailingAnchor.constraint(equalTo: toolbarBar.trailingAnchor, constant: -14),
      exportBtn.centerYAnchor.constraint(equalTo: toolbarBar.centerYAnchor),

      refreshBtn.trailingAnchor.constraint(equalTo: exportBtn.leadingAnchor, constant: -8),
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
    win.center()
    win.orderFrontRegardless()
    win.makeKeyAndOrderFront(nil)
    window = win
    hasLoadedHTML = false
    reloadData()
  }

  func reloadData() {
    guard window != nil else { return }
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
          selectedProject: selected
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
        initialPayloadJSON: rawJSON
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

    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    let ts = formatter.string(from: Date(timeIntervalSince1970: payload.generatedAt))
    statusLabel?.stringValue = "数据源：\(payload.cadence.source.rawValue) · \(ts)"
  }

  private func syncControls(from payload: DotCrewDashboardPayload) {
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
    let settings = DotCrewSettings.load(from: service.paths.settingsJSON)
    if params["report_path"] == nil, let rp = settings.reportPath, !rp.isEmpty {
      params["report_path"] = rp
    }

    workQueue.async { [weak self] in
      guard let self else { return }
      do {
        let result = try self.service.handleUIAction(action: action, params: params)
        let jsonStr = try DotJSON.format(result, pretty: false)
        let payload = try self.service.dashboardPayload(
          reportPath: settings.reportPath,
          days: 30,
          source: self.currentSource,
          selectedProject: self.selectedProjectID
        )
        DispatchQueue.main.async {
          self.latestPayload = payload
          self.syncControls(from: payload)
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

// MARK: - Native SwiftUI Settings Window

private struct DotCrewSettingsView: View {
  @ObservedObject var state: DotCrewMenuState
  let paths: DotCrewPaths
  let onSaved: (Double) -> Void
  let onOpenAccessibility: () -> Void
  let onOpenObservatory: () -> Void

  @State private var reportPath: String
  @State private var defaultMode: DotMode
  @State private var defaultModel: String
  @State private var pollIntervalSec: Double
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
    onSaved: @escaping (Double) -> Void,
    onOpenAccessibility: @escaping () -> Void,
    onOpenObservatory: @escaping () -> Void
  ) {
    self.state = state
    self.paths = paths
    self.onSaved = onSaved
    self.onOpenAccessibility = onOpenAccessibility
    self.onOpenObservatory = onOpenObservatory
    let current = DotCrewSettings.load(from: paths.settingsJSON)
    _reportPath = State(initialValue: current.reportPath ?? "")
    _defaultMode = State(initialValue: current.defaultMode)
    _defaultModel = State(initialValue: current.defaultModel ?? "")
    _pollIntervalSec = State(initialValue: state.pollIntervalSec)
  }

  var body: some View {
    VStack(spacing: 0) {
      // Header strip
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
          Text("macOS 菜单栏调度器 · AutoLoop Cadence 复盘 · 反向 MCP App")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button("打开观测台") {
          onOpenObservatory()
        }
        .buttonStyle(.bordered)
      }
      .padding(16)

      Divider()

      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          // 1. Cadence & Dispatch Defaults
          GroupBox("复盘数据源与调度默认值") {
            VStack(alignment: .leading, spacing: 12) {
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

              HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                  Text("默认交互模式")
                    .font(.subheadline.weight(.medium))
                  Picker("模式", selection: $defaultMode) {
                    Text("Dot").tag(DotMode.dot)
                    Text("ChatGPT").tag(DotMode.chatgpt)
                  }
                  .labelsHidden()
                  .pickerStyle(.segmented)
                  .frame(width: 180)
                }

                VStack(alignment: .leading, spacing: 6) {
                  Text("默认模型（留空使用当前模型）")
                    .font(.subheadline.weight(.medium))
                  TextField("例如 gpt-5.4 / auto", text: $defaultModel)
                    .textFieldStyle(.roundedBorder)
                }
              }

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
                Button("保存设置") {
                  saveSettings()
                }
                .buttonStyle(.borderedProminent)
                .tint(terracotta)
              }
            }
            .padding(8)
          }

          // 2. One-click MCP Config Copy / Write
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

          // 3. System Permissions & Local Tools
          GroupBox("本机权限与命令行工具") {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                Circle()
                  .fill(state.accessibilityTrusted ? slateIndigo : terracotta)
                  .frame(width: 8, height: 8)
                Text(
                  state.accessibilityTrusted
                    ? "辅助功能（Accessibility）已授权"
                    : "尚未授予辅助功能权限（只读探针与派单需要）"
                )
                .font(.subheadline)
                Spacer()
                Button("打开系统设置…") {
                  onOpenAccessibility()
                }
              }

              Divider()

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
            }
            .padding(8)
          }

          if !noticeText.isEmpty {
            HStack(spacing: 8) {
              Circle()
                .fill(noticeIsError ? terracotta : slateIndigo)
                .frame(width: 7, height: 7)
              Text(noticeText)
                .font(.caption)
                .foregroundStyle(noticeIsError ? terracotta : .primary)
                .textSelection(.enabled)
            }
            .padding(.horizontal, 4)
          }
        }
        .padding(16)
      }
    }
    .frame(width: 640, height: 590)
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
  private let accessibilityItem = NSMenuItem(
    title: "打开辅助功能设置…",
    action: #selector(openAccessibilitySettings),
    keyEquivalent: ""
  )
  private let observatoryItem = NSMenuItem(
    title: "打开 Cadence 观测台…",
    action: #selector(openObservatory),
    keyEquivalent: "o"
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

    accessibilityItem.target = self
    accessibilityItem.isHidden = AXIsProcessTrusted()
    observatoryItem.target = self
    settingsItem.target = self
    pauseItem.target = self
    dataDirItem.target = self
    quitItem.target = NSApp

    menu.addItem(headlineItem)
    menu.addItem(countsItem)
    menu.addItem(quotaItem)
    menu.addItem(accessibilityItem)
    menu.addItem(.separator())
    menu.addItem(observatoryItem)
    menu.addItem(settingsItem)
    menu.addItem(.separator())
    menu.addItem(pauseItem)
    menu.addItem(dataDirItem)
    menu.addItem(.separator())
    menu.addItem(quitItem)

    statusItem.menu = menu
    statusItem.autosaveName = "DotCrewStatusItem"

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
      self?.openObservatory()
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
    case .openObservatory:
      openObservatory()
    case .none:
      break
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    refreshTimer?.invalidate()
    refreshTimer = nil
    queueObserver = nil
    activateUIObserver = nil
    openSettingsObserver = nil
    if ownsScheduler {
      service.scheduler.stop()
      service.scheduler.releaseDaemonLock()
    }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    openObservatory()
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
      if blocker == "chatgpt_window_minimized" {
        return ("窗口最小化", "!", true)
      }
    }
    if !health.probe.appRunning {
      return ("等待 ChatGPT", "", false)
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

    accessibilityItem.isHidden = trusted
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

  @objc private func openObservatory() {
    if observatoryController == nil {
      observatoryController = DotCrewObservatoryController(service: service)
    }
    observatoryController?.showWindow()
  }

  @objc private func openSettings() {
    NSRunningApplication.current.activate()
    NSApp.activate()
    if let existing = settingsWindow, existing.isVisible {
      existing.deminiaturize(nil)
      existing.orderFrontRegardless()
      existing.makeKeyAndOrderFront(nil)
      return
    }

    let win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 640, height: 590),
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
        onSaved: { [weak self] newPollSec in
          self?.scheduleRefreshTimer(interval: newPollSec)
          self?.observatoryController?.reloadData()
        },
        onOpenAccessibility: { [weak self] in
          self?.openAccessibilitySettings()
        },
        onOpenObservatory: { [weak self] in
          self?.openObservatory()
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

  @objc private func openAccessibilitySettings() {
    if let url = URL(
      string:
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
    ) {
      NSWorkspace.shared.open(url)
    }
  }
}
