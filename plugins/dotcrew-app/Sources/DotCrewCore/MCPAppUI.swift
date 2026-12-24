import Foundation

/// Self-contained SEP-1865 MCP App (`ui://dotcrew/panel.html`) and standalone
/// Observatory `WKWebView` / static export renderer for `DotCrew.app`.
///
/// Design invariants:
/// - Zero external scripts, stylesheets, fonts, or CDN fetches (strict `default-src 'none'` CSP safe).
/// - Warm editorial paper light theme (`#FAF8F4`) + high-contrast warm dark theme (`#141312`).
/// - Strict zero dark/military green color redline: terracotta, slate-indigo, warm stone, amber, crimson only.
/// - Flat borderless minimal controls, authentic Booktabs 3-line table, crisp `:focus-visible` rings,
///   `prefers-reduced-motion: reduce`, `forced-colors: active`, and 320px–1440px zero horizontal overflow.
public enum MCPAppUI {
  public static let panelURI = "ui://dotcrew/panel.html"
  public static let mimeType = "text/html;profile=mcp-app"

  /// MCP `resources/list` entry for the DotCrew editorial cadence panel.
  public static let resourceDefinition: [String: Any] = [
    "uri": panelURI,
    "name": "DotCrew Cadence Observatory",
    "title": "DotCrew",
    "description": "Interactive editorial AutoLoop Cadence Audit (A/B/C) and live DotCrew queue panel (SEP-1865 MCP App).",
    "mimeType": mimeType,
    "_meta": [
      "ui": [
        "prefersBorder": false,
      ],
    ],
  ]

  /// Tool `_meta` for `open_dotcrew_panel` — registers both `aux_pane` (side panel) and `global` (sidebar) entrypoints.
  public static let entrypointMeta: [String: Any] = [
    "ui": [
      "resourceUri": panelURI,
    ],
    "com.google.antigravity/ui": [
      "entrypoints": [
        [
          "type": "aux_pane",
          "title": "DotCrew",
          "hideFloatingComposer": true,
        ],
        [
          "type": "global",
          "title": "DotCrew",
        ],
      ],
    ],
  ]

  /// Tool `_meta` for conversation tools that render inline with the DotCrew panel.
  public static let panelMeta: [String: Any] = [
    "ui": [
      "resourceUri": panelURI,
    ],
  ]

  /// Tool `_meta` for app-only RPC bridge actions (`dotcrew_ui_action`), hidden from model tool lists.
  public static let appOnlyMeta: [String: Any] = [
    "ui": [
      "visibility": ["app"],
    ],
  ]

  /// Handles MCP `resources/read` for `ui://dotcrew/panel.html`.
  public static func readResource(
    uri: String,
    version: String = DotCrewInfo.version
  ) throws -> [String: Any] {
    guard uri == panelURI else {
      throw DotProblem("resource_not_found", message: "Unknown DotCrew MCP UI resource: \(uri)")
    }
    return [
      "contents": [
        [
          "uri": panelURI,
          "mimeType": mimeType,
          "text": renderStandaloneHTML(version: version, initialPayloadJSON: nil),
          "_meta": [
            "ui": [
              "prefersBorder": false,
            ],
          ],
        ],
      ],
    ]
  }

  /// Renders the single self-contained HTML document.
  /// When `initialPayloadJSON` is provided, injects `window.__DOTCREW_INITIAL_DATA__` for immediate
  /// standalone rendering inside `DotCrew.app`'s `WKWebView`, `dotcrew web`, `--export-html`, and `ui-kb audit`.
  /// - Parameters:
  ///   - webAPI: Enables live loopback HTTP transport (`/api/action` & `/api/dashboard`) when served by `DotCrewWebServer`.
  ///   - nativeHost: Hides web controls already provided by `DotCrew.app`'s native macOS Cocoa toolbar to prevent duplicate chrome.
  public static func renderStandaloneHTML(
    version: String = DotCrewInfo.version,
    initialPayloadJSON: String? = nil,
    webAPI: Bool = false,
    nativeHost: Bool = false
  ) -> String {
    let safeVersion = escapeJSString(version)
    var bootstrapLines: [String] = [
      "window.__DOTCREW_VERSION__ = \"\(safeVersion)\";",
      "window.__DOTCREW_WEB_API__ = \(webAPI ? "true" : "false");",
      "window.__DOTCREW_NATIVE_HOST__ = \(nativeHost ? "true" : "false");",
    ]
    if let raw = initialPayloadJSON?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
      bootstrapLines.append("window.__DOTCREW_STANDALONE__ = true;")
      bootstrapLines.append("window.__DOTCREW_INITIAL_DATA__ = \(safeScriptJSON(raw));")
    } else {
      bootstrapLines.append("window.__DOTCREW_STANDALONE__ = false;")
    }
    let injection = bootstrapLines.joined(separator: "\n")
    return htmlTemplate.replacingOccurrences(of: "/*__DOTCREW_BOOTSTRAP__*/", with: injection)
  }

  /// Convenience overload encoding any `Encodable` payload (e.g. `DotCrewDashboardPayload` or `CadenceAuditReport`).
  public static func renderStandaloneHTML<T: Encodable>(
    version: String = DotCrewInfo.version,
    payload: T,
    webAPI: Bool = false,
    nativeHost: Bool = false
  ) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(payload)
    let json = String(decoding: data, as: UTF8.self)
    return renderStandaloneHTML(
      version: version,
      initialPayloadJSON: json,
      webAPI: webAPI,
      nativeHost: nativeHost
    )
  }

  private static func escapeJSString(_ value: String) -> String {
    value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
      .replacingOccurrences(of: "<", with: "\\u003c")
      .replacingOccurrences(of: ">", with: "\\u003e")
      .replacingOccurrences(of: "\n", with: "\\n")
      .replacingOccurrences(of: "\r", with: "\\r")
  }

  private static func safeScriptJSON(_ rawJSON: String) -> String {
    rawJSON
      .replacingOccurrences(of: "<", with: "\\u003c")
      .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
      .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
  }

  private static let htmlTemplate: String = ##"""
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>DotCrew · 持续时长与轮次复盘</title>
<link rel="icon" type="image/svg+xml" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'%3E%3Crect width='32' height='32' rx='7' fill='%23FAF8F4'/%3E%3Ccircle cx='11' cy='16' r='4.5' fill='%232C547E'/%3E%3Ccircle cx='21' cy='16' r='4.5' fill='%23A64222'/%3E%3C/svg%3E">
<style>
:root {
  color-scheme: light dark;
  --bg-page: #FAF8F4;
  --bg-surface: #F3EFE9;
  --bg-surface-hover: #EAE4DB;
  --bg-surface-selected: #E4DCD1;
  --bg-night-band: #F4F0E9;
  --ink-primary: #1F1C19;
  --ink-body: #4F4A44;
  --ink-muted: #6E6963;
  --hairline: #E3DDD4;
  --hairline-strong: #C9C1B5;
  --terracotta: #A64222;
  --terracotta-tint: #F4E6DF;
  --slate: #2C547E;
  --slate-tint: #E7EEF5;
  --stone: #6E635B;
  --stone-soft: #968B82;
  --amber: #8A5A00;
  --amber-tint: #F5ECD8;
  --crimson: #A33131;
  --crimson-tint: #F6E4E4;
  --cta-bg: #1F1C19;
  --cta-ink: #FAF8F4;
  --focus: #A64222;
  --font-ui: var(--font-sans, -apple-system, BlinkMacSystemFont, "PingFang SC", "Hiragino Sans GB", "Noto Sans CJK SC", sans-serif);
  --font-mono: ui-monospace, SFMono-Regular, "SF Mono", Menlo, Monaco, Consolas, monospace;
}

:root:has(> head > meta[name="color-scheme"][content="dark"]) {
  color-scheme: dark;
}

:root:has(> head > meta[name="color-scheme"][content="light"]) {
  color-scheme: light;
}

@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) {
    --bg-page: #141312;
    --bg-surface: #1F1D1B;
    --bg-surface-hover: #2A2724;
    --bg-surface-selected: #34302C;
    --bg-night-band: #1B1917;
    --ink-primary: #EFECE6;
    --ink-body: #C9C3B9;
    --ink-muted: #A6A097;
    --hairline: #2E2A26;
    --hairline-strong: #4A443D;
    --terracotta: #DF7A58;
    --terracotta-tint: #2F201B;
    --slate: #78A9DB;
    --slate-tint: #1B2530;
    --stone: #A59A90;
    --stone-soft: #7E746B;
    --amber: #E0A83E;
    --amber-tint: #2D2516;
    --crimson: #E37070;
    --crimson-tint: #2E1B1B;
    --cta-bg: #EFECE6;
    --cta-ink: #141312;
    --focus: #DF7A58;
  }
}

:root[data-theme="dark"] {
  color-scheme: dark;
  --bg-page: #141312;
  --bg-surface: #1F1D1B;
  --bg-surface-hover: #2A2724;
  --bg-surface-selected: #34302C;
  --bg-night-band: #1B1917;
  --ink-primary: #EFECE6;
  --ink-body: #C9C3B9;
  --ink-muted: #A6A097;
  --hairline: #2E2A26;
  --hairline-strong: #4A443D;
  --terracotta: #DF7A58;
  --terracotta-tint: #2F201B;
  --slate: #78A9DB;
  --slate-tint: #1B2530;
  --stone: #A59A90;
  --stone-soft: #7E746B;
  --amber: #E0A83E;
  --amber-tint: #2D2516;
  --crimson: #E37070;
  --crimson-tint: #2E1B1B;
  --cta-bg: #EFECE6;
  --cta-ink: #141312;
  --focus: #DF7A58;
}

:root[data-theme="light"] {
  color-scheme: light;
}

*, *::before, *::after {
  box-sizing: border-box;
}

html, body {
  margin: 0;
  padding: 0;
  background: var(--bg-page);
  color: var(--ink-body);
  font-family: var(--font-ui);
  font-size: 13.5px;
  line-height: 1.5;
  -webkit-font-smoothing: antialiased;
  overflow-x: clip;
}

.sheet {
  width: 100%;
  max-width: 780px;
  margin: 0 auto;
  padding: 20px 24px 32px;
}

.visually-hidden:where(:not(:focus-within, :active)) {
  position: absolute !important;
  clip-path: inset(50%) !important;
  overflow: hidden !important;
  width: 1px !important;
  height: 1px !important;
  margin: -1px !important;
  padding: 0 !important;
  border: 0 !important;
  white-space: nowrap !important;
}

.tabular {
  font-variant-numeric: tabular-nums;
}

button {
  font: inherit;
  color: inherit;
  background: transparent;
  border: 0;
  box-shadow: none;
  margin: 0;
  padding: 5px 9px;
  min-height: 28px;
  border-radius: 5px;
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 5px;
  white-space: nowrap;
  transition: background-color 140ms ease, color 140ms ease;
}

button:hover:not(:disabled) {
  background: var(--bg-surface-hover);
  color: var(--ink-primary);
}

button:disabled {
  opacity: 0.48;
  cursor: default;
}

:where(button, a, select, [tabindex="0"]):focus-visible {
  outline: 2px solid var(--focus);
  outline-offset: 2px;
}

@media (prefers-reduced-motion: reduce) {
  *, *::before, *::after {
    transition-duration: 0.01ms !important;
    animation-duration: 0.01ms !important;
  }
}

/* Native macOS WKWebView host: avoid duplicating Cocoa toolbar controls */
body.native-host .mode-switcher,
body.native-host #source-seg-group,
body.native-host #btn-refresh {
  display: none !important;
}

body.native-host .mast-top {
  justify-content: flex-start;
  margin-bottom: 4px;
}

/* Header & ChatGPT-style Mode Dropdown */
.mast {
  padding-bottom: 12px;
}

.mast-top {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 6px 12px;
  margin-bottom: 6px;
}

.mode-switcher {
  position: relative;
  display: inline-flex;
  align-items: center;
  max-width: 100%;
}

.mode-select {
  appearance: none;
  -webkit-appearance: none;
  font: inherit;
  font-size: 13px;
  font-weight: 700;
  color: var(--ink-primary);
  background: var(--bg-surface);
  border: 0;
  box-shadow: none;
  border-radius: 6px;
  padding: 5px 28px 5px 10px;
  min-height: 30px;
  max-width: 100%;
  cursor: pointer;
  transition: background-color 140ms ease, color 140ms ease;
}

.mode-select:hover {
  background: var(--bg-surface-hover);
}

.mode-chevron {
  position: absolute;
  right: 9px;
  top: 50%;
  transform: translateY(-50%);
  width: 12px;
  height: 12px;
  color: var(--ink-muted);
  pointer-events: none;
}

.eyebrow {
  margin: 0;
  font-size: 11px;
  font-weight: 700;
  letter-spacing: 0.13em;
  text-transform: uppercase;
  color: var(--terracotta);
}

.mast-title {
  margin: 0;
  font-size: clamp(20px, 3vw, 24px);
  font-weight: 700;
  line-height: 1.24;
  letter-spacing: -0.02em;
  color: var(--ink-primary);
}

.mast-sub {
  margin: 4px 0 0;
  font-size: 13px;
  color: var(--ink-muted);
}

/* Live Status & Control Strip */
.status-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 8px 12px;
  padding: 8px 12px;
  margin-bottom: 4px;
  background: var(--bg-surface);
  border-radius: 6px;
}

.status-left {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 5px 10px;
  min-width: 0;
  flex: 1 1 200px;
}

.status-state {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12.5px;
  font-weight: 600;
  color: var(--ink-primary);
}

.status-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  flex: 0 0 auto;
  background: var(--stone);
}

.status-dot[data-tone="ready"] { background: var(--slate); }
.status-dot[data-tone="active"] { background: var(--terracotta); }
.status-dot[data-tone="warn"] { background: var(--amber); }
.status-dot[data-tone="error"] { background: var(--crimson); }

.status-meta {
  font-size: 12px;
  color: var(--ink-muted);
}

.status-pill {
  display: inline-flex;
  align-items: center;
  padding: 1px 6px;
  border-radius: 4px;
  font-size: 11.5px;
  font-weight: 600;
}

.status-pill[data-tone="warn"] {
  background: var(--amber-tint);
  color: var(--amber);
}

.status-pill[data-tone="error"] {
  background: var(--crimson-tint);
  color: var(--crimson);
}

.status-pill[data-tone="info"] {
  background: var(--slate-tint);
  color: var(--slate);
}

.controls-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px;
  flex: 0 1 auto;
}

.seg-group {
  display: inline-flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 2px;
}

.seg-btn {
  position: relative;
  font-size: 12px;
  font-weight: 500;
  color: var(--ink-muted);
  padding: 4px 8px;
  min-height: 28px;
}

.seg-btn[aria-pressed="true"] {
  color: var(--ink-primary);
  font-weight: 700;
  background: var(--bg-surface-selected);
}

.seg-btn[aria-pressed="true"]::after {
  content: "";
  position: absolute;
  left: 6px;
  right: 6px;
  bottom: 0;
  border-bottom: 2px solid var(--terracotta);
}

.util-btn {
  font-size: 12px;
  color: var(--ink-body);
  padding: 4px 8px;
  min-height: 28px;
}

.live-banner {
  margin: 8px 0 0;
  padding: 6px 10px;
  border-radius: 5px;
  background: var(--terracotta-tint);
  color: var(--ink-primary);
  font-size: 12px;
}

.live-banner[data-tone="error"] {
  background: var(--crimson-tint);
  color: var(--crimson);
}

.live-banner[data-tone="warn"] {
  background: var(--amber-tint);
  color: var(--amber);
}

.live-banner[hidden] {
  display: none;
}

.panel-section[hidden] {
  display: none;
}

.seg-group[hidden] {
  display: none;
}

/* Subagent Mode Overview & Quick Commands */
.subagent-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 8px;
}

.subagent-cell {
  background: var(--bg-surface);
  border-radius: 6px;
  padding: 10px 12px;
  min-width: 0;
}

.subagent-k {
  margin: 0 0 3px;
  font-size: 11.5px;
  font-weight: 600;
  color: var(--ink-muted);
}

.subagent-v {
  margin: 0;
  font-size: 13.5px;
  font-weight: 700;
  color: var(--ink-primary);
  overflow-wrap: anywhere;
}

.subagent-v[data-tone="ready"] { color: var(--slate); }
.subagent-v[data-tone="active"] { color: var(--terracotta); }
.subagent-v[data-tone="warn"] { color: var(--amber); }
.subagent-v[data-tone="error"] { color: var(--crimson); }

.subagent-d {
  margin: 3px 0 0;
  font-size: 12px;
  color: var(--ink-muted);
  overflow-wrap: anywhere;
}

.subagent-actions {
  margin-top: 8px;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
}

.subagent-wake-btn {
  background: var(--bg-surface-selected);
  color: var(--ink-primary);
  font-size: 12px;
  font-weight: 600;
  padding: 4px 10px;
  min-height: 28px;
}

.subagent-wake-btn:hover:not(:disabled) {
  background: var(--cta-bg);
  color: var(--cta-ink);
}

.subagent-cta {
  background: var(--cta-bg);
  color: var(--cta-ink);
  font-size: 12px;
  font-weight: 600;
  padding: 4px 10px;
  min-height: 28px;
}

.subagent-cta:hover:not(:disabled) {
  background: var(--terracotta);
  color: #FAF8F4;
}

.cmd-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.cmd-item {
  background: var(--bg-surface);
  border-radius: 6px;
  padding: 9px 11px;
}

.cmd-head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 6px 10px;
  margin-bottom: 5px;
}

.cmd-label {
  font-size: 12px;
  font-weight: 600;
  color: var(--ink-primary);
}

.copy-wrap {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.copy-btn {
  font-size: 12px;
  font-weight: 600;
  color: var(--ink-primary);
  background: var(--bg-surface-hover);
  padding: 3px 9px;
  min-height: 26px;
  min-width: 44px;
}

.copy-btn:hover:not(:disabled) {
  background: var(--bg-surface-selected);
}

.copy-btn[data-copied] {
  background: var(--slate-tint);
  color: var(--slate);
}

.copy-btn[data-failed] {
  background: var(--crimson-tint);
  color: var(--crimson);
}

.copy-tip {
  font-size: 11.5px;
  color: var(--slate);
  min-width: 0;
}

.copy-tip[data-failed] {
  color: var(--crimson);
}

.cmd-code {
  display: block;
  margin: 0;
  font-family: var(--font-mono);
  font-size: 11.5px;
  line-height: 1.45;
  color: var(--ink-body);
  overflow-wrap: anywhere;
  word-break: break-word;
  user-select: text;
}

.foot-engine-note {
  display: block;
  margin-top: 4px;
  color: var(--ink-muted);
}

/* Editorial Sections */
.panel-section {
  padding: 15px 0 14px;
  border-top: 1px solid var(--hairline);
}

.section-head {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 8px;
  margin-bottom: 10px;
}

.section-head h2 {
  margin: 0;
  font-size: 15px;
  font-weight: 700;
  line-height: 1.3;
  color: var(--ink-primary);
}

.section-span {
  font-size: 12px;
  color: var(--ink-muted);
  white-space: nowrap;
}

/* Section A: Timeline */
.tl-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 9px;
}

.tl-row,
.tl-ticks-row {
  display: flex;
  align-items: center;
  gap: 10px;
}

.tl-ticks-row {
  align-items: flex-end;
  margin-bottom: 6px;
}

.tl-ticks-spacer-l {
  flex: 0 0 84px;
}

.tl-ticks-spacer-r {
  flex: 0 0 80px;
}

.tl-ticks {
  flex: 1 1 auto;
  min-width: 0;
  position: relative;
  height: 18px;
  font-size: 11.5px;
  color: var(--ink-muted);
}

.tl-tick {
  position: absolute;
  top: 0;
  transform: translateX(-50%);
  white-space: nowrap;
}

.tl-tick[data-edge="start"] {
  transform: none;
}

.tl-tick[data-edge="end"] {
  transform: translateX(-100%);
}

.tl-name {
  flex: 0 0 84px;
  font-size: 13px;
  font-weight: 600;
  color: var(--ink-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.tl-track {
  flex: 1 1 auto;
  min-width: 0;
  position: relative;
  height: 11px;
  background: var(--bg-surface);
  border-radius: 1px;
}

.tl-bar {
  position: absolute;
  top: 0;
  bottom: 0;
  border-radius: 1px;
  min-width: 3px;
}

.tl-bar[data-cat="long_cycle"] { background: var(--terracotta); }
.tl-bar[data-cat="scan_audio"] { background: var(--slate); }
.tl-bar[data-cat="neutral"] { background: var(--stone); }
.tl-bar[data-cat="neutral_muted"] { background: var(--stone-soft); }

.tl-ref-mark {
  position: absolute;
  top: -3px;
  bottom: -3px;
  width: 1px;
  background: var(--hairline-strong);
  pointer-events: none;
}

.tl-handoff-line {
  position: absolute;
  top: 50%;
  height: 0;
  border-top: 1.5px dashed var(--ink-muted);
  transform: translateY(-0.5px);
}

.tl-handoff-dot {
  position: absolute;
  top: 50%;
  width: 7px;
  height: 7px;
  border-radius: 50%;
  transform: translate(-50%, -50%);
}

.tl-handoff-dot[data-cat="long_cycle"] { background: var(--terracotta); }
.tl-handoff-dot[data-cat="scan_audio"] { background: var(--slate); }
.tl-handoff-dot[data-cat="neutral"] { background: var(--stone); }

.tl-summary {
  flex: 0 0 80px;
  font-size: 12px;
  color: var(--ink-body);
  text-align: right;
  white-space: nowrap;
}

.legend-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px 16px;
  margin-top: 12px;
  font-size: 12px;
  color: var(--ink-muted);
}

.legend-item {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.swatch-sq {
  width: 9px;
  height: 9px;
  border-radius: 1px;
  display: inline-block;
  flex: 0 0 auto;
}

.swatch-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  display: inline-block;
  flex: 0 0 auto;
}

.swatch-dash {
  width: 16px;
  height: 0;
  border-top: 1.5px dashed var(--ink-muted);
  display: inline-block;
  flex: 0 0 auto;
}

.swatch-terra { background: var(--terracotta); }
.swatch-slate { background: var(--slate); }
.swatch-stone { background: var(--stone); }

/* Section B: Clock Dot Matrix */
.project-tabs {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 6px;
  margin-bottom: 10px;
}

.tab-btn {
  position: relative;
  font-size: 12.5px;
  font-weight: 500;
  color: var(--ink-muted);
  padding: 5px 9px;
  min-height: 29px;
}

.tab-btn[aria-selected="true"] {
  color: var(--ink-primary);
  font-weight: 700;
  background: var(--bg-surface);
}

.tab-btn[aria-selected="true"]::after {
  content: "";
  position: absolute;
  left: 6px;
  right: 6px;
  bottom: 0;
  border-bottom: 2px solid var(--terracotta);
}

.clock-hours-row {
  display: flex;
  align-items: flex-end;
  gap: 8px;
  margin-bottom: 3px;
}

.clock-hours-spacer-l {
  flex: 0 0 42px;
}

.clock-hours-spacer-r {
  flex: 0 0 38px;
}

.clock-hours {
  flex: 1 1 auto;
  min-width: 0;
  position: relative;
  height: 18px;
  font-size: 11.5px;
  color: var(--ink-muted);
}

.clock-hour-lbl {
  position: absolute;
  top: 0;
  transform: translateX(-50%);
}

.clock-hour-lbl[data-pos="0"] { left: 0%; transform: none; }
.clock-hour-lbl[data-pos="6"] { left: 25%; }
.clock-hour-lbl[data-pos="12"] { left: 50%; }
.clock-hour-lbl[data-pos="18"] { left: 75%; }
.clock-hour-lbl[data-pos="24"] { left: 100%; transform: translateX(-100%); }

.clock-body-row {
  display: flex;
  align-items: stretch;
  gap: 8px;
}

.clock-days-col {
  flex: 0 0 42px;
  display: flex;
  flex-direction: column;
  padding-top: 8px;
}

.clock-counts-col {
  flex: 0 0 38px;
  display: flex;
  flex-direction: column;
  padding-top: 8px;
}

.clock-day-lbl {
  height: 24px;
  display: flex;
  align-items: center;
  font-size: 12px;
  color: var(--ink-body);
}

.clock-count-lbl {
  height: 24px;
  display: flex;
  align-items: center;
  justify-content: flex-end;
  font-size: 12px;
  color: var(--ink-muted);
}

.clock-count-lbl[data-full="true"] {
  color: var(--ink-primary);
  font-weight: 700;
}

.clock-plot-host {
  flex: 1 1 auto;
  min-width: 0;
  position: relative;
}

.clock-svg {
  display: block;
  width: 100%;
  overflow: visible;
}

.summary-strip {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 6px 14px;
  margin-top: 10px;
  padding: 9px 12px;
  background: var(--bg-surface);
  border-radius: 5px;
  font-size: 12.5px;
  color: var(--ink-body);
}

.hl-terra {
  color: var(--terracotta);
  font-weight: 700;
}

.hl-slate {
  color: var(--slate);
  font-weight: 700;
}

/* Section C: Booktabs 3-Line Table */
.table-region {
  container-type: inline-size;
  container-name: rhythm-table;
  width: 100%;
}

.booktabs {
  width: 100%;
  border-collapse: collapse;
  border-top: 1.5px solid var(--ink-primary);
  font-size: 12.5px;
  line-height: 1.45;
}

.booktabs th,
.booktabs td {
  padding: 9px 8px 9px 0;
  text-align: left;
  vertical-align: top;
  border-bottom: 1px solid var(--hairline);
}

.booktabs th:last-child,
.booktabs td:last-child {
  padding-right: 0;
}

.booktabs thead th {
  padding-top: 7px;
  padding-bottom: 7px;
  font-weight: 600;
  font-size: 12px;
  color: var(--ink-muted);
  border-bottom: 1px solid var(--hairline-strong);
}

.booktabs tbody tr:last-child th,
.booktabs tbody tr:last-child td {
  border-bottom: 1.5px solid var(--ink-primary);
}

.rhythm-main {
  display: block;
  font-weight: 700;
  color: var(--ink-primary);
}

.rhythm-main[data-cat="long_cycle"] { color: var(--terracotta); }
.rhythm-main[data-cat="scan_audio"] { color: var(--slate); }
.rhythm-main[data-cat="neutral"] { color: var(--stone); }

.rhythm-sub {
  display: block;
  color: var(--ink-body);
  font-weight: 400;
}

.cell-primary {
  display: block;
  color: var(--ink-primary);
  font-weight: 500;
}

.cell-secondary {
  display: block;
  color: var(--ink-muted);
  font-size: 12px;
}

.plans-strip {
  margin-top: 10px;
  padding: 7px 10px;
  background: var(--bg-surface);
  border-radius: 5px;
  font-size: 12px;
  color: var(--ink-body);
}

@container rhythm-table (max-width: 340px) {
  .booktabs thead {
    display: none;
  }
  .booktabs,
  .booktabs tbody,
  .booktabs tr,
  .booktabs th,
  .booktabs td {
    display: block;
    width: 100%;
  }
  .booktabs tr {
    padding: 8px 0;
    border-bottom: 1px solid var(--hairline);
  }
  .booktabs tbody tr:last-child {
    border-bottom: 1.5px solid var(--ink-primary);
  }
  .booktabs th,
  .booktabs td,
  .booktabs tbody tr:last-child th,
  .booktabs tbody tr:last-child td {
    border-bottom: 0;
    padding: 2px 0;
  }
  .booktabs td::before {
    content: attr(data-label) "：";
    color: var(--ink-muted);
    font-size: 11.5px;
    margin-right: 4px;
  }
  .booktabs td .cell-primary,
  .booktabs td .cell-secondary {
    display: inline;
    margin-right: 6px;
  }
}

/* Section D: Live Queue & Recovery */
.disclosure-head {
  margin: 0;
}

.disclosure-btn {
  width: 100%;
  justify-content: space-between;
  padding: 4px 6px;
  margin: -4px -6px;
  font-size: 15px;
  font-weight: 700;
  color: var(--ink-primary);
  text-align: left;
}

.disclosure-title-wrap {
  display: inline-flex;
  align-items: baseline;
  gap: 8px;
  min-width: 0;
  flex-wrap: wrap;
}

.disclosure-meta {
  font-size: 12px;
  font-weight: 400;
  color: var(--ink-muted);
}

.disclosure-btn:hover .disclosure-meta {
  color: var(--ink-body);
}

.disclosure-arrow {
  font-size: 11.5px;
  font-weight: 500;
  color: var(--ink-muted);
  flex: 0 0 auto;
}

.queue-body {
  margin-top: 10px;
}

.queue-body[hidden] {
  display: none;
}

.queue-toolbar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 6px 10px;
  padding: 6px 10px;
  margin-bottom: 6px;
  background: var(--bg-surface);
  border-radius: 5px;
  font-size: 12px;
  color: var(--ink-muted);
}

.queue-toolbar-actions {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
}

.job-list {
  list-style: none;
  margin: 0;
  padding: 0;
}

.job-item {
  padding: 10px 0;
  border-bottom: 1px solid var(--hairline);
}

.job-item:last-child {
  border-bottom: 0;
}

.job-top {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 6px 10px;
}

.job-id-row {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  min-width: 0;
}

.job-id {
  font-family: var(--font-mono);
  font-size: 11.5px;
  color: var(--ink-muted);
}

.job-state {
  font-size: 11.5px;
  font-weight: 600;
  padding: 1px 6px;
  border-radius: 4px;
  background: var(--bg-surface);
  color: var(--ink-body);
}

.job-state[data-state="running"],
.job-state[data-state="sending"],
.job-state[data-state="starting"] {
  background: var(--terracotta-tint);
  color: var(--terracotta);
}

.job-state[data-state="done"] {
  background: var(--slate-tint);
  color: var(--slate);
}

.job-state[data-state="unconfirmed"] {
  background: var(--amber-tint);
  color: var(--amber);
}

.job-state[data-state="error"],
.job-state[data-state="canceled"] {
  background: var(--crimson-tint);
  color: var(--crimson);
}

.downgrade-tag {
  font-family: var(--font-mono);
  font-size: 10.5px;
  font-weight: 700;
  padding: 1px 6px;
  border-radius: 4px;
  background: var(--amber-tint);
  color: var(--amber);
}

.job-prompt {
  margin: 5px 0 0;
  font-size: 12.5px;
  color: var(--ink-primary);
  overflow-wrap: anywhere;
}

.job-snippet {
  margin: 4px 0 0;
  padding: 5px 8px;
  border-radius: 4px;
  background: var(--bg-surface);
  font-size: 12px;
  color: var(--ink-body);
  overflow-wrap: anywhere;
}

.job-actions {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  margin-top: 6px;
}

.btn-recover {
  background: var(--cta-bg);
  color: var(--cta-ink);
  font-size: 12px;
  font-weight: 600;
  padding: 4px 10px;
  min-height: 28px;
}

.btn-recover:hover:not(:disabled) {
  background: var(--terracotta);
  color: #FAF8F4;
}

.btn-cancel {
  font-size: 12px;
  color: var(--crimson);
  padding: 4px 8px;
  min-height: 28px;
}

.btn-cancel:hover:not(:disabled) {
  background: var(--crimson-tint);
  color: var(--crimson);
}

.btn-confirm-danger {
  background: var(--crimson);
  color: #FAF8F4;
  font-size: 12px;
  font-weight: 600;
  padding: 4px 10px;
  min-height: 28px;
}

.btn-confirm-danger:hover:not(:disabled) {
  opacity: 0.9;
  background: var(--crimson);
  color: #FAF8F4;
}

.empty-note {
  padding: 12px;
  background: var(--bg-surface);
  border-radius: 5px;
  font-size: 12.5px;
  color: var(--ink-muted);
}

/* Footer */
.sheet-foot {
  margin-top: 14px;
  padding-top: 12px;
  border-top: 1px solid var(--hairline);
  font-size: 11.5px;
  line-height: 1.55;
  color: var(--ink-muted);
}

/* Narrow adjustments (320px - 460px aux_pane & mobile) */
@media (max-width: 460px) {
  .sheet {
    padding: 14px 14px 24px;
  }
  .tl-row,
  .tl-ticks-row {
    gap: 7px;
  }
  .tl-name,
  .tl-ticks-spacer-l {
    flex: 0 0 78px;
    font-size: 12px;
  }
  .tl-summary,
  .tl-ticks-spacer-r {
    flex: 0 0 68px;
    font-size: 11.5px;
  }
  .clock-hours-row,
  .clock-body-row {
    gap: 6px;
  }
  .clock-days-col,
  .clock-hours-spacer-l {
    flex: 0 0 36px;
  }
  .clock-counts-col,
  .clock-hours-spacer-r {
    flex: 0 0 34px;
  }
  .clock-day-lbl,
  .clock-count-lbl {
    font-size: 11.5px;
  }
  .subagent-grid {
    grid-template-columns: 1fr;
  }
}

@media (max-width: 360px) {
  .sheet {
    padding: 12px 10px 22px;
  }
  .mode-select {
    font-size: 12.5px;
    padding: 4px 24px 4px 8px;
  }
  .tl-row,
  .tl-ticks-row {
    gap: 5px;
  }
  .tl-name,
  .tl-ticks-spacer-l {
    flex: 0 0 72px;
    font-size: 10.5px;
  }
  .tl-summary,
  .tl-ticks-spacer-r {
    flex: 0 0 58px;
    font-size: 10px;
  }
  .tl-ticks {
    font-size: 9.5px;
    letter-spacing: -0.02em;
  }
}

@media (pointer: coarse) {
  button,
  .mode-select {
    min-height: 36px;
  }
}

@media (forced-colors: active) {
  .tl-bar,
  .swatch-sq,
  .swatch-dot,
  .tl-handoff-dot {
    forced-color-adjust: none;
  }
  .mode-select {
    border: 1px solid ButtonText;
  }
  .seg-btn[aria-pressed="true"]::after,
  .tab-btn[aria-selected="true"]::after {
    border-bottom-color: Highlight;
  }
  :where(button, a, select, [tabindex="0"]):focus-visible {
    outline: 2px solid Highlight;
  }
}
</style>
</head>
<body>
<div class="sheet" id="app">
  <header class="mast">
    <div class="mast-top">
      <div class="mode-switcher">
        <label for="view-mode-select" class="visually-hidden">切换 DotCrew 工作模式</label>
        <select id="view-mode-select" name="view_mode" class="mode-select" aria-label="切换 DotCrew 工作模式">
          <option value="autoloop">AutoLoop · 持续总控</option>
          <option value="subagent">Subagent · 子智能体</option>
        </select>
        <svg class="mode-chevron" viewBox="0 0 12 12" fill="none" aria-hidden="true">
          <path d="M2.5 4.25L6 7.75L9.5 4.25" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/>
        </svg>
      </div>
      <p class="eyebrow" id="mast-eyebrow">AUTOLOOP · CADENCE AUDIT</p>
    </div>
    <h1 class="mast-title" id="page-title">DotCrew 持续时长与轮次复盘</h1>
    <p class="mast-sub" id="page-subtitle">正在载入轮次检查点与实时队列…</p>
  </header>

  <main id="main-content">
    <div class="status-bar" aria-label="DotCrew 实时状态与视图切换">
      <div class="status-left">
        <span class="status-state">
          <span class="status-dot" id="health-dot" data-tone="neutral" aria-hidden="true"></span>
          <span id="health-text">状态检测中</span>
        </span>
        <span class="status-meta tabular" id="queue-counts">运行 0 · 排队 0 · 待核 0</span>
        <span class="status-pill" id="window-pill" hidden></span>
        <span class="status-pill" id="blocker-pill" hidden></span>
        <span class="status-pill" id="quota-pill" hidden></span>
        <span class="status-pill" id="sol-pill" hidden></span>
      </div>
      <div class="controls-bar" role="toolbar" aria-label="数据源与外观控制">
        <div class="seg-group" id="source-seg-group" role="group" aria-label="数据来源">
          <button type="button" class="seg-btn" data-source="combined" aria-pressed="true">全部</button>
          <button type="button" class="seg-btn" data-source="live" aria-pressed="false">实时</button>
          <button type="button" class="seg-btn" data-source="report_json" aria-pressed="false">复盘</button>
        </div>
        <button type="button" class="util-btn" id="btn-refresh" aria-label="刷新数据">刷新</button>
        <button type="button" class="util-btn" id="btn-theme" aria-label="切换浅色或深色主题">深色</button>
      </div>
    </div>

    <div class="live-banner" id="action-banner" role="status" aria-live="polite" hidden></div>

    <section class="panel-section" id="sec-subagent-overview" hidden>
      <div class="section-head">
        <h2>通道与免费快道概览</h2>
        <span class="section-span tabular" id="subagent-span">实时通道状态</span>
      </div>
      <div class="subagent-grid tabular" id="subagent-grid"></div>
    </section>

    <section class="panel-section" id="sec-timeline">
      <div class="section-head">
        <h2 id="tl-heading">A · 多任务持续时间轴</h2>
        <span class="section-span tabular" id="tl-span"></span>
      </div>
      <div id="tl-body"></div>
      <div class="legend-row" id="tl-legend" aria-label="时间轴图例">
        <span class="legend-item"><span class="swatch-sq swatch-terra" aria-hidden="true"></span>长周期/图稿</span>
        <span class="legend-item"><span class="swatch-sq swatch-slate" aria-hidden="true"></span>扫描/音频</span>
        <span class="legend-item"><span class="swatch-dash" aria-hidden="true"></span>停写后换号接力</span>
      </div>
    </section>

    <section class="panel-section" id="sec-clock">
      <div class="section-head">
        <h2 id="clock-heading">B · 轮次时钟点阵</h2>
        <span class="section-span tabular" id="clock-span"></span>
      </div>
      <div class="project-tabs" id="clock-tabs" role="tablist" aria-label="选择点阵项目"></div>
      <div id="clock-panel" role="tabpanel">
        <div id="clock-body"></div>
        <div class="summary-strip tabular" id="clock-summary" hidden></div>
        <div class="legend-row tabular" id="clock-legend" hidden></div>
      </div>
    </section>

    <section class="panel-section" id="sec-rhythm">
      <div class="section-head">
        <h2 id="rhythm-heading">C · 两种轮次节奏对照</h2>
        <span class="section-span" id="rhythm-span">中位间隔与产出</span>
      </div>
      <div class="table-region" id="rhythm-body"></div>
      <div class="plans-strip tabular" id="plans-strip" hidden></div>
    </section>

    <section class="panel-section" id="sec-queue">
      <h2 class="disclosure-head">
        <button type="button" class="disclosure-btn" id="queue-toggle" aria-expanded="false" aria-controls="queue-body">
          <span class="disclosure-title-wrap">
            <span id="queue-heading-text">D · 实时队列与恢复区</span>
            <span class="disclosure-meta tabular" id="queue-meta">0 项任务</span>
          </span>
          <span class="disclosure-arrow" id="queue-arrow" aria-hidden="true">展开</span>
        </button>
      </h2>
      <div class="queue-body" id="queue-body" hidden></div>
    </section>

    <section class="panel-section" id="sec-subagent-cmds" hidden>
      <h2 class="disclosure-head">
        <button type="button" class="disclosure-btn" id="cmds-toggle" aria-expanded="false" aria-controls="cmds-body">
          <span class="disclosure-title-wrap">
            <span>MCP &amp; Sol 快道快捷命令</span>
            <span class="disclosure-meta">4 条通用接入</span>
          </span>
          <span class="disclosure-arrow" id="cmds-arrow" aria-hidden="true">展开</span>
        </button>
      </h2>
      <div class="queue-body" id="cmds-body" hidden>
        <ul class="cmd-list" role="list">
          <li class="cmd-item">
            <div class="cmd-head">
              <span class="cmd-label">一键写入 MCP（支持 agy / codex / claude / cursor）</span>
              <span class="copy-wrap">
                <button type="button" class="copy-btn" command="--copy" commandfor="cmd-connect" aria-label="复制一键接入 MCP 命令">复制</button>
                <span class="copy-tip" role="status"></span>
              </span>
            </div>
            <code class="cmd-code" id="cmd-connect">dotcrew connect codex --write</code>
          </li>
          <li class="cmd-item">
            <div class="cmd-head">
              <span class="cmd-label">Antigravity / Codex / Claude 通用 MCP 接入</span>
              <span class="copy-wrap">
                <button type="button" class="copy-btn" command="--copy" commandfor="cmd-agy" aria-label="复制 Antigravity MCP 接入命令">复制</button>
                <span class="copy-tip" role="status"></span>
              </span>
            </div>
            <code class="cmd-code" id="cmd-agy">agy mcp add dotcrew /Applications/DotCrew.app/Contents/MacOS/DotCrew mcp</code>
          </li>
          <li class="cmd-item">
            <div class="cmd-head">
              <span class="cmd-label">GPT-6.2 Sol 免费快道试发</span>
              <span class="copy-wrap">
                <button type="button" class="copy-btn" command="--copy" commandfor="cmd-sol" aria-label="复制 Sol 免费快道提交命令">复制</button>
                <span class="copy-tip" role="status"></span>
              </span>
            </div>
            <code class="cmd-code" id="cmd-sol">dotcrew submit --sol --prompt "总结当前项目结构并给出 3 条可执行建议"</code>
          </li>
          <li class="cmd-item">
            <div class="cmd-head">
              <span class="cmd-label">开启后台常驻 Web 控制台（127.0.0.1:3858）</span>
              <span class="copy-wrap">
                <button type="button" class="copy-btn" command="--copy" commandfor="cmd-autostart" aria-label="复制开启后台常驻命令">复制</button>
                <span class="copy-tip" role="status"></span>
              </span>
            </div>
            <code class="cmd-code" id="cmd-autostart">dotcrew autostart on</code>
          </li>
        </ul>
      </div>
    </section>
  </main>

  <footer class="sheet-foot" id="sheet-footer">
    数据来源：DotCrew 本地队列与检查点记录（北京时间）。
  </footer>
</div>

<script id="dotcrew-bootstrap">
/*__DOTCREW_BOOTSTRAP__*/
</script>
<script>
(() => {
  'use strict';

  const APP_VERSION = window.__DOTCREW_VERSION__ || '0.2.3';
  const isIframe = (() => {
    try { return window.parent && window.parent !== window; } catch { return false; }
  })();
  const isWebKitBridge = Boolean(
    window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dotcrew
  );
  const isWebAPI = Boolean(window.__DOTCREW_WEB_API__) && !isIframe && !isWebKitBridge;
  const isNativeHost = Boolean(window.__DOTCREW_NATIVE_HOST__) || isWebKitBridge;
  if (isNativeHost && document.body) {
    document.body.classList.add('native-host');
  }

  function normalizeViewMode(raw) {
    if (raw === 'subagent') return 'subagent';
    if (raw === 'autoloop') return 'autoloop';
    return null;
  }

  function readStoredViewMode() {
    if (isIframe) return null;
    try {
      return normalizeViewMode(window.localStorage.getItem('dotcrew.viewMode'));
    } catch {
      return null;
    }
  }

  function writeStoredViewMode(mode) {
    if (isIframe) return;
    try {
      window.localStorage.setItem('dotcrew.viewMode', mode);
    } catch {}
  }

  const state = {
    payload: null,
    viewMode: readStoredViewMode() || 'autoloop',
    viewModeLockedByUser: false,
    source: 'combined',
    sourceLockedByUser: false,
    selectedProject: null,
    queueExpanded: false,
    queueUserToggled: false,
    cmdsExpanded: false,
    pendingCancelJobId: null,
    pendingClearHistory: false,
    busyAction: false,
    hostDrivenTheme: false,
    hostConnected: false,
    receivedToolResult: false,
    themeOverride: null,
    clockResizeObserver: null
  };

  // --- Safe DOM helpers (zero innerHTML) ---
  function el(tag, attrs, children) {
    const node = document.createElement(tag);
    if (attrs) {
      for (const [k, v] of Object.entries(attrs)) {
        if (v === null || v === undefined || v === false) continue;
        if (k === 'class') node.className = v;
        else if (k === 'text') node.textContent = String(v);
        else if (k.startsWith('on') && typeof v === 'function') node.addEventListener(k.slice(2), v);
        else node.setAttribute(k, v === true ? '' : String(v));
      }
    }
    if (children) {
      for (const c of (Array.isArray(children) ? children : [children])) {
        if (c === null || c === undefined) continue;
        node.appendChild(typeof c === 'string' ? document.createTextNode(c) : c);
      }
    }
    return node;
  }

  function svgEl(tag, attrs) {
    const node = document.createElementNS('http://www.w3.org/2000/svg', tag);
    if (attrs) {
      for (const [k, v] of Object.entries(attrs)) {
        if (v !== null && v !== undefined) node.setAttribute(k, String(v));
      }
    }
    return node;
  }

  function clamp01(v) {
    const n = Number(v);
    if (!Number.isFinite(n)) return 0;
    return Math.max(0, Math.min(1, n));
  }

  function appendHighlightedMetrics(parent, text, cls) {
    const str = String(text || '');
    const re = /(\d+(?:\.\d+)?\s*(?:轮\/天|轮|分钟|h\s*\d*m?|\+\d+\s*卡))/g;
    let last = 0;
    let match;
    while ((match = re.exec(str)) !== null) {
      if (match.index > last) {
        parent.appendChild(document.createTextNode(str.slice(last, match.index)));
      }
      parent.appendChild(el('span', { class: cls || 'hl-terra', text: match[0] }));
      last = match.index + match[0].length;
    }
    if (last < str.length) {
      parent.appendChild(document.createTextNode(str.slice(last)));
    }
  }

  function formatTimezone(tz) {
    if (!tz) return '北京时间';
    const norm = String(tz).trim();
    if (norm === 'Asia/Shanghai' || norm === 'CST' || norm === '+08:00' || norm === 'UTC+8') {
      return '北京时间';
    }
    return norm;
  }

  // --- Theme management (system + host + 2-state standalone toggle) ---
  const darkMQ = window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)') : null;

  function systemTheme() {
    return darkMQ && darkMQ.matches ? 'dark' : 'light';
  }

  function effectiveTheme() {
    return state.themeOverride || systemTheme();
  }

  function applyTheme(theme) {
    const meta = document.querySelector('meta[name="color-scheme"]');
    if (theme === 'dark' || theme === 'light') {
      document.documentElement.setAttribute('data-theme', theme);
      if (meta) meta.setAttribute('content', theme);
    } else {
      document.documentElement.removeAttribute('data-theme');
      if (meta) meta.setAttribute('content', 'light dark');
    }
    const btn = document.getElementById('btn-theme');
    if (btn) {
      const current = effectiveTheme();
      btn.textContent = current === 'dark' ? '浅色' : '深色';
      btn.setAttribute('aria-label', current === 'dark' ? '切换到浅色纸面主题' : '切换到深色墨水主题');
    }
  }

  function applyHostStyleVariables(vars) {
    if (!vars || typeof vars !== 'object') return;
    if (typeof vars['--font-sans'] === 'string' && vars['--font-sans'].trim()) {
      document.documentElement.style.setProperty('--font-sans', vars['--font-sans']);
    }
  }

  if (darkMQ && typeof darkMQ.addEventListener === 'function') {
    darkMQ.addEventListener('change', () => {
      if (!state.themeOverride) applyTheme(null);
    });
  }

  document.getElementById('btn-theme').addEventListener('click', () => {
    const current = effectiveTheme();
    const target = current === 'dark' ? 'light' : 'dark';
    state.themeOverride = (target === systemTheme()) ? null : target;
    applyTheme(state.themeOverride);
  });

  // --- Banner feedback ---
  function showBanner(msg, tone) {
    const box = document.getElementById('action-banner');
    if (!msg) {
      box.hidden = true;
      box.textContent = '';
      box.removeAttribute('data-tone');
      return;
    }
    box.textContent = msg;
    if (tone) box.setAttribute('data-tone', tone);
    else box.removeAttribute('data-tone');
    box.hidden = false;
  }

  // --- SEP-1865 JSON-RPC postMessage Bridge ---
  let rpcNextId = 1;
  const rpcPending = new Map();

  function postRPC(msg) {
    if (!isIframe) return;
    window.parent.postMessage(msg, '*');
  }

  function callHostRequest(method, params) {
    return new Promise((resolve, reject) => {
      if (!isIframe) {
        reject(new Error('standalone_mode'));
        return;
      }
      const id = rpcNextId++;
      rpcPending.set(id, { resolve, reject });
      postRPC({ jsonrpc: '2.0', id, method, params: params || {} });
      setTimeout(() => {
        if (rpcPending.has(id)) {
          rpcPending.delete(id);
          reject(new Error('rpc_timeout'));
        }
      }, 15000);
    });
  }

  function notifyHost(method, params) {
    if (!isIframe) return;
    postRPC({ jsonrpc: '2.0', method, params: params || {} });
  }

  function applyHostContext(ctx) {
    if (!ctx || typeof ctx !== 'object') return;
    if (ctx.theme === 'dark' || ctx.theme === 'light') {
      state.hostDrivenTheme = true;
      state.themeOverride = ctx.theme;
      applyTheme(ctx.theme);
      const btn = document.getElementById('btn-theme');
      if (btn) btn.hidden = true;
    }
    if (ctx.styles && ctx.styles.variables) {
      applyHostStyleVariables(ctx.styles.variables);
    }
  }

  function extractToolPayload(params) {
    if (!params || typeof params !== 'object') return null;
    if (params.structuredContent && typeof params.structuredContent === 'object') {
      return params.structuredContent;
    }
    if (Array.isArray(params.content)) {
      for (const item of params.content) {
        if (item && item.type === 'text' && typeof item.text === 'string') {
          try { return JSON.parse(item.text); } catch {}
        }
      }
    }
    return params;
  }

  function reportSize() {
    if (!isIframe || !state.hostConnected) return;
    const h = Math.ceil(document.documentElement.scrollHeight);
    const w = Math.ceil(document.documentElement.clientWidth);
    notifyHost('ui/notifications/size-changed', { width: w, height: h });
  }

  if (isIframe) {
    window.addEventListener('message', (ev) => {
      const msg = ev.data;
      if (!msg || typeof msg !== 'object' || msg.jsonrpc !== '2.0') return;
      if (msg.id !== undefined && (msg.result !== undefined || msg.error !== undefined)) {
        const entry = rpcPending.get(msg.id);
        if (entry) {
          rpcPending.delete(msg.id);
          if (msg.error) entry.reject(new Error(msg.error.message || 'rpc_error'));
          else entry.resolve(msg.result);
        }
        return;
      }
      if (msg.method === 'ping' && msg.id !== undefined) {
        postRPC({ jsonrpc: '2.0', id: msg.id, result: {} });
        return;
      }
      if (msg.method === 'ui/notifications/host-context-changed') {
        applyHostContext(msg.params);
      } else if (msg.method === 'ui/notifications/tool-input') {
        const args = (msg.params && msg.params.arguments) || {};
        if (args.source && ['combined', 'live', 'report_json'].includes(args.source)) {
          state.source = args.source;
        }
        if (args.selected_project || args.project) {
          state.selectedProject = args.selected_project || args.project;
        }
        const vm = normalizeViewMode(args.view_mode);
        if (vm) state.viewMode = vm;
      } else if (msg.method === 'ui/notifications/tool-result') {
        state.receivedToolResult = true;
        const incoming = extractToolPayload(msg.params);
        if (incoming) ingestPayload(incoming);
      } else if (msg.method === 'ui/notifications/tool-cancelled') {
        showBanner('工具调用已取消。', 'warn');
      }
    });

    callHostRequest('ui/initialize', {
      protocolVersion: '2026-01-26',
      appInfo: { name: 'DotCrew', version: APP_VERSION },
      appCapabilities: {}
    }).then((res) => {
      state.hostConnected = true;
      if (res && res.hostContext) applyHostContext(res.hostContext);
      notifyHost('ui/notifications/initialized', {});
      reportSize();
      if (typeof ResizeObserver !== 'undefined') {
        const ro = new ResizeObserver(() => reportSize());
        ro.observe(document.documentElement);
      }
      setTimeout(() => {
        if (!state.receivedToolResult && !state.payload) {
          invokeUIAction('refresh', { source: state.source });
        }
      }, 650);
    }).catch(() => {});
  }

  // --- Server / Native WKWebView / Standalone Action Dispatch ---
  async function invokeUIAction(action, extra) {
    const args = Object.assign({ action, view_mode: state.viewMode }, extra || {});
    if (isIframe && state.hostConnected) {
      state.busyAction = true;
      try {
        const res = await callHostRequest('tools/call', {
          name: 'dotcrew_ui_action',
          arguments: args
        });
        const data = extractToolPayload(res);
        if (res && res.isError) {
          showBanner((data && (data.error_message || data.message)) || '操作执行失败', 'error');
        } else if (data) {
          ingestPayload(data);
          if (action === 'recover_job') showBanner('已执行只读补取，队列状态已刷新。');
          else if (action === 'cancel_job') showBanner('已取消任务并刷新队列。');
          else if (action === 'clear_history') showBanner(`已清理 ${data.deleted_count ?? 0} 条历史记录。`);
          else if (action === 'wake_chatgpt') showBanner('已尝试在后台唤醒 ChatGPT.app 并刷新状态。');
          else if (action === 'request_accessibility') showBanner('已唤起系统辅助功能授权引导，授权后点击刷新即可。');
          else showBanner('');
        }
      } catch (err) {
        showBanner('与 DotCrew 服务通信失败：' + (err && err.message ? err.message : '未知错误'), 'error');
      } finally {
        state.busyAction = false;
      }
      return;
    }

    if (isWebKitBridge) {
      window.webkit.messageHandlers.dotcrew.postMessage(args);
      if (action === 'switch_source') {
        state.source = args.source || 'combined';
        render();
      } else if (action === 'select_project') {
        state.selectedProject = args.project_id || null;
        render();
      } else if (action === 'switch_view_mode') {
        render();
      } else if (action === 'wake_chatgpt') {
        showBanner('已尝试在后台唤醒 ChatGPT.app 并刷新状态。');
      } else if (action === 'request_accessibility') {
        showBanner('已唤起系统辅助功能授权引导，授权后点击刷新即可。');
      }
      return;
    }

    if (isWebAPI) {
      state.busyAction = true;
      try {
        const resp = await fetch('/api/action', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(args)
        });
        const data = await resp.json().catch(() => null);
        if (!resp.ok || (data && data.ok === false)) {
          showBanner((data && (data.error_message || data.message)) || `操作失败（HTTP ${resp.status}）`, 'error');
        } else if (data) {
          ingestPayload(data);
          if (action === 'recover_job') showBanner('已执行只读补取，队列状态已刷新。');
          else if (action === 'cancel_job') showBanner('已取消任务并刷新队列。');
          else if (action === 'clear_history') showBanner(`已清理 ${data.deleted_count ?? 0} 条历史记录。`);
          else if (action === 'wake_chatgpt') showBanner('已尝试在后台唤醒 ChatGPT.app 并刷新状态。');
          else if (action === 'request_accessibility') showBanner('已唤起系统辅助功能授权引导，授权后点击刷新即可。');
          else showBanner('');
        }
      } catch (err) {
        showBanner('无法连接本地 DotCrew Web 服务：' + (err && err.message ? err.message : '请确认 dotcrew web 正在运行'), 'error');
      } finally {
        state.busyAction = false;
      }
      return;
    }

    // Pure standalone static preview mode (zero errors, full local interactivity)
    if (action === 'switch_source') {
      state.source = args.source || 'combined';
      showBanner('');
      render();
    } else if (action === 'select_project') {
      state.selectedProject = args.project_id || null;
      showBanner('');
      render();
    } else if (action === 'switch_view_mode') {
      showBanner('');
      render();
    } else if (action === 'refresh') {
      showBanner('静态快照预览模式：已按当前嵌入数据重新渲染。');
      render();
    } else if (action === 'recover_job') {
      showBanner('静态预览模式无法直接调用 AX 只读补取；请在 DotCrew.app 或 Antigravity 面板中执行。');
    } else if (action === 'cancel_job') {
      state.pendingCancelJobId = null;
      showBanner('静态预览模式已完成二次确认交互（实际取消需在实时 DotCrew 服务中执行）。');
      render();
    } else if (action === 'clear_history') {
      state.pendingClearHistory = false;
      showBanner('静态预览模式已完成二次确认交互（实际清理需在实时 DotCrew 服务中执行）。');
      render();
    } else if (action === 'wake_chatgpt') {
      showBanner('已尝试在后台唤醒 ChatGPT.app 并刷新状态。');
    } else if (action === 'request_accessibility') {
      showBanner('已唤起系统辅助功能授权引导，授权后点击刷新即可。');
    }
  }

  // --- Payload Normalization ---
  function ingestPayload(raw) {
    if (!raw || typeof raw !== 'object') return;

    // Unwrap nested dashboard payload if dotcrew_ui_action returns { dashboard: {...} }
    const data = (raw.dashboard && typeof raw.dashboard === 'object') ? raw.dashboard : raw;

    if (data.cadence || data.health || data.recent_jobs || data.usage) {
      state.payload = Object.assign({}, state.payload || {}, data);
    } else if (Array.isArray(data.timeline) || Array.isArray(data.clock_matrices) || Array.isArray(data.rhythm_rows)) {
      state.payload = Object.assign({}, state.payload || {}, { cadence: data });
    } else if (data.job_id || data.id) {
      const prevJobs = getJobs();
      const jid = data.job_id || data.id;
      const merged = [data, ...prevJobs.filter((j) => (j.id || j.job_id) !== jid)];
      state.payload = Object.assign({}, state.payload || {}, { recent_jobs: merged });
    } else if (typeof data.app_running === 'boolean' || typeof data.can_drive === 'boolean') {
      state.payload = Object.assign({}, state.payload || {}, { health: data });
    }

    const cadence = getCadence();
    if (cadence && !state.sourceLockedByUser) {
      const reqSrc = cadence.requested_source || cadence.source;
      if (['combined', 'live', 'report_json'].includes(reqSrc)) {
        state.source = reqSrc;
      }
    }
    const urlModeParam = (() => {
      if (!isWebAPI) return null;
      try {
        const sp = new URLSearchParams(window.location.search);
        return normalizeViewMode(sp.get('mode') || sp.get('view_mode'));
      } catch { return null; }
    })();
    const storedMode = readStoredViewMode();
    const incomingViewMode = normalizeViewMode(data.view_mode || raw.view_mode);
    if (!state.viewModeLockedByUser) {
      if (isIframe || isWebKitBridge) {
        if (incomingViewMode) state.viewMode = incomingViewMode;
      } else if (urlModeParam) {
        state.viewMode = urlModeParam;
      } else if (incomingViewMode === 'subagent') {
        state.viewMode = 'subagent';
      } else if (storedMode) {
        state.viewMode = storedMode;
      } else if (incomingViewMode) {
        state.viewMode = incomingViewMode;
      }
    }
    const sel = (state.payload && state.payload.selected_project)
      || (cadence && cadence.default_clock_project_id);
    if (!state.selectedProject && sel) {
      state.selectedProject = sel;
    }
    syncQueueExpansion();
    render();
  }

  function hasAttentionJobs() {
    const p = state.payload || {};
    const h = p.health || null;
    if (h && ((h.running_count || 0) > 0 || (h.queued_count || 0) > 0 || (h.unconfirmed_count || 0) > 0)) {
      return true;
    }
    return getJobs().some((j) => isActiveState(j.state) || j.state === 'unconfirmed');
  }

  function syncQueueExpansion() {
    if (state.viewMode === 'subagent') {
      state.queueExpanded = true;
    } else if (!state.queueUserToggled) {
      state.queueExpanded = hasAttentionJobs();
    }
  }

  function setViewMode(mode, opts) {
    const norm = normalizeViewMode(mode);
    if (!norm) return;
    const options = Object.assign({ emit: true, persist: true, userInitiated: true }, opts || {});
    state.viewMode = norm;
    if (options.userInitiated) state.viewModeLockedByUser = true;
    if (options.persist) writeStoredViewMode(norm);
    if (isWebAPI && window.history && typeof window.history.replaceState === 'function') {
      try {
        const url = new URL(window.location.href);
        url.searchParams.set('mode', norm);
        window.history.replaceState(null, '', url.toString());
      } catch {}
    }
    if (norm === 'subagent') {
      state.queueExpanded = true;
    } else {
      state.queueUserToggled = false;
      state.queueExpanded = hasAttentionJobs();
    }
    const sel = document.getElementById('view-mode-select');
    if (sel && sel.value !== norm) sel.value = norm;
    render();
    if (options.emit) {
      invokeUIAction('switch_view_mode', { view_mode: norm });
    }
  }

  function getCadence() {
    return (state.payload && state.payload.cadence) || null;
  }

  function getJobs() {
    const p = state.payload || {};
    return Array.isArray(p.recent_jobs) ? p.recent_jobs : [];
  }

  function isStandbyBlocker(code) {
    return code === 'chatgpt_window_minimized'
      || code === 'ax_tree_not_materialized'
      || code === 'window_not_found'
      || code === 'no_chatgpt_window';
  }

  // --- Render Status Strip ---
  function renderStatus() {
    const p = state.payload || {};
    const health = p.health || null;
    const usage = p.usage || (health && health.quota) || null;
    const jobs = getJobs();

    let running = 0, queued = 0, unconfirmed = 0;
    if (health && typeof health.running_count === 'number') {
      running = health.running_count;
      queued = health.queued_count || 0;
      unconfirmed = health.unconfirmed_count || 0;
    } else {
      for (const j of jobs) {
        const s = j.state || '';
        if (s === 'running' || s === 'starting' || s === 'sending') running++;
        else if (s === 'queued') queued++;
        else if (s === 'unconfirmed') unconfirmed++;
      }
    }

    const dot = document.getElementById('health-dot');
    const txt = document.getElementById('health-text');
    const counts = document.getElementById('queue-counts');
    const windowPill = document.getElementById('window-pill');
    const blockerPill = document.getElementById('blocker-pill');
    const quotaPill = document.getElementById('quota-pill');
    const solPill = document.getElementById('sol-pill');

    counts.textContent = `运行 ${running} · 排队 ${queued} · 待核 ${unconfirmed}`;

    windowPill.hidden = true;
    blockerPill.hidden = true;
    quotaPill.hidden = true;
    if (solPill) solPill.hidden = true;

    if (!health) {
      dot.setAttribute('data-tone', 'neutral');
      txt.textContent = '离线复盘快照';
    } else {
      const bCode = health.blocker_code || '';
      const activeModel = health.active_model || (usage && usage.active_model) || '';
      const isStandby = running === 0 && (health.app_running === false || isStandbyBlocker(bCode));
      if (health.paused) {
        dot.setAttribute('data-tone', 'warn');
        txt.textContent = '派单已暂停';
      } else if (running > 0) {
        dot.setAttribute('data-tone', 'active');
        txt.textContent = activeModel ? `执行中 · ${activeModel}` : 'ChatGPT.app 执行中';
      } else if (bCode === 'accessibility_required') {
        dot.setAttribute('data-tone', 'error');
        txt.textContent = '需辅助功能权限';
      } else if (isStandby) {
        dot.setAttribute('data-tone', 'neutral');
        txt.textContent = '待机 · 有任务自动唤醒';
      } else if (bCode) {
        const isCritical = bCode === 'quota_exhausted';
        dot.setAttribute('data-tone', isCritical ? 'error' : 'warn');
        txt.textContent = isCritical ? 'ChatGPT.app 存在阻塞' : 'ChatGPT.app 待处理';
      } else if (health.can_drive) {
        dot.setAttribute('data-tone', 'ready');
        txt.textContent = activeModel ? `已就绪 · ${activeModel}` : 'ChatGPT.app 已就绪';
      } else {
        dot.setAttribute('data-tone', 'neutral');
        txt.textContent = '待机 · 有任务自动唤醒';
      }

      if (health.window_title && health.app_running !== false) {
        windowPill.textContent = `窗口：${health.window_title}`;
        windowPill.setAttribute('data-tone', 'info');
        windowPill.hidden = false;
      }

      const actionNeededLabels = {
        draft_present: '草稿待处理',
        busy_or_draft: '草稿待处理',
        accessibility_required: '需辅助功能权限',
        quota_exhausted: '额度已达上限',
        model_locked: '模型已锁定',
        paused: '已暂停'
      };
      if (health.paused) {
        blockerPill.textContent = '已暂停';
        blockerPill.setAttribute('data-tone', 'warn');
        blockerPill.hidden = false;
      } else if (bCode && actionNeededLabels[bCode]) {
        blockerPill.textContent = actionNeededLabels[bCode];
        blockerPill.setAttribute('data-tone', (bCode === 'accessibility_required' || bCode === 'quota_exhausted') ? 'error' : 'warn');
        blockerPill.hidden = false;
      }
    }

    if (usage) {
      const exhausted = usage.exhausted === true;
      const upgradeRequired = usage.upgrade_required === true;
      const availableFromModels = Array.isArray(usage.models)
        ? usage.models.filter((m) => m && m.state === 'available').map((m) => m.name).filter(Boolean)
        : [];
      const lockedFromModels = Array.isArray(usage.models)
        ? usage.models.filter((m) => m && m.state === 'locked').map((m) => m.name).filter(Boolean)
        : [];
      if (exhausted && !upgradeRequired && availableFromModels.length > 0) {
        const freeName = availableFromModels[0];
        quotaPill.textContent = `高级锁 · 可用 ${freeName}`;
        quotaPill.setAttribute('data-tone', 'warn');
        quotaPill.hidden = false;
      } else if (exhausted || upgradeRequired) {
        const reset = usage.reset_at_raw || '';
        quotaPill.textContent = reset ? `额度耗尽 (${reset})` : '额度耗尽';
        quotaPill.setAttribute('data-tone', 'error');
        quotaPill.hidden = false;
      } else if (lockedFromModels.length > 0) {
        quotaPill.textContent = `锁定：${lockedFromModels.slice(0, 2).join(', ')}`;
        quotaPill.setAttribute('data-tone', 'warn');
        quotaPill.hidden = false;
      }
    }

    const cadence = getCadence();
    if (solPill && cadence && Number(cadence.sol_instant_rounds) > 0) {
      solPill.textContent = `Sol 免费 ${cadence.sol_instant_rounds}轮`;
      solPill.setAttribute('data-tone', 'info');
      solPill.hidden = false;
    }

    for (const btn of document.querySelectorAll('.seg-btn[data-source]')) {
      btn.setAttribute('aria-pressed', btn.getAttribute('data-source') === state.source ? 'true' : 'false');
    }
  }

  // --- Client-side source filtering for standalone preview ---
  function shouldFilterLocally() {
    return !(isIframe && state.hostConnected) && !isWebKitBridge && !isWebAPI;
  }

  function isLiveProjectId(id) {
    return id === 'dotcrew_queue' || id === 'live' || (typeof id === 'string' && id.startsWith('live_'));
  }

  function filteredTimelineItems(cadence) {
    const items = (cadence && Array.isArray(cadence.timeline)) ? cadence.timeline : [];
    if (!shouldFilterLocally()) return items;
    if (state.source === 'live') {
      return items.filter((it) => it.source === 'live' || isLiveProjectId(it.id));
    }
    if (state.source === 'report_json') {
      return items.filter((it) => it.source !== 'live' && !isLiveProjectId(it.id));
    }
    return items;
  }

  // --- Section A: Timeline ---
  function renderTimeline(cadence) {
    const head = document.getElementById('tl-heading');
    const span = document.getElementById('tl-span');
    const body = document.getElementById('tl-body');
    const legend = document.getElementById('tl-legend');
    body.textContent = '';

    const daysWin = cadence && cadence.days_window;
    const items = filteredTimelineItems(cadence);
    head.textContent = (daysWin && daysWin > 0 && items.length > 0)
      ? `A · ${daysWin} 天多任务持续时间轴`
      : 'A · 多任务持续时间轴';
    span.textContent = (cadence && cadence.range_label) || '';

    if (!items.length) {
      legend.hidden = true;
      body.appendChild(el('div', {
        class: 'empty-note',
        text: state.source === 'live'
          ? '本机实时队列暂无记录；切到「Subagent · 子智能体」试发一条任务，或切回「全部」查看复盘。'
          : '首次使用：先授予辅助功能权限，再用 dotcrew connect <agy|codex|claude|cursor> --write 接入你的 AI 工具，或切换到「Subagent · 子智能体」直接派发第一条任务。'
      }));
      return;
    }

    legend.hidden = false;

    const ticks = (cadence && Array.isArray(cadence.axis_ticks)) ? cadence.axis_ticks : [];
    const ticksRow = el('div', { class: 'tl-ticks-row', 'aria-hidden': 'true' });
    ticksRow.appendChild(el('div', { class: 'tl-ticks-spacer-l' }));
    const ticksWrap = el('div', { class: 'tl-ticks tabular' });
    ticks.forEach((t, idx) => {
      const frac = typeof t === 'object' ? clamp01(t.fraction) : (ticks.length > 1 ? idx / (ticks.length - 1) : 0);
      const label = typeof t === 'object' ? t.label : String(t);
      const edge = frac <= 0.04 ? 'start' : (frac >= 0.98 ? 'end' : null);
      const node = el('span', { class: 'tl-tick', 'data-edge': edge, text: label });
      const pct = (frac * 100).toFixed(2) + '%';
      node.style.left = edge ? pct : `clamp(14px, ${pct}, calc(100% - 14px))`;
      ticksWrap.appendChild(node);
    });
    ticksRow.appendChild(ticksWrap);
    ticksRow.appendChild(el('div', { class: 'tl-ticks-spacer-r' }));
    body.appendChild(ticksRow);

    const list = el('ul', { class: 'tl-list', role: 'list' });
    const cutoffFrac = cadence && cadence.timeline_cutoff_fraction;
    let neutralSeen = 0;

    items.forEach((item) => {
      const cat = item.category || 'neutral';
      let barCat = cat;
      if (cat === 'neutral') {
        neutralSeen++;
        if (neutralSeen > 1 && !item.active) barCat = 'neutral_muted';
      }

      const sFrac = clamp01(item.start_fraction ?? 0);
      const eFrac = clamp01(item.end_fraction ?? sFrac);
      const widthPct = Math.max(1.4, (eFrac - sFrac) * 100);

      const row = el('li', { class: 'tl-row' });
      row.appendChild(el('div', { class: 'tl-name', title: item.detail_note || item.name, text: item.name }));

      const track = el('div', {
        class: 'tl-track',
        role: 'img',
        'aria-label': `${item.name}：${item.summary_label || ''}`
      });

      if (typeof cutoffFrac === 'number' && Number.isFinite(cutoffFrac)) {
        const mk = el('div', { class: 'tl-ref-mark' });
        mk.style.left = (clamp01(cutoffFrac) * 100).toFixed(2) + '%';
        track.appendChild(mk);
      }

      const bar = el('div', { class: 'tl-bar', 'data-cat': barCat });
      bar.style.left = (sFrac * 100).toFixed(2) + '%';
      bar.style.width = widthPct.toFixed(2) + '%';
      track.appendChild(bar);

      const hf = item.handoff_from_fraction;
      const ht = item.handoff_to_fraction;
      if (typeof hf === 'number' && typeof ht === 'number' && ht > hf) {
        const line = el('div', { class: 'tl-handoff-line' });
        line.style.left = (clamp01(hf) * 100).toFixed(2) + '%';
        line.style.width = ((clamp01(ht) - clamp01(hf)) * 100).toFixed(2) + '%';
        track.appendChild(line);

        const dot = el('div', {
          class: 'tl-handoff-dot',
          'data-cat': item.handoff_category || cat
        });
        dot.style.left = (clamp01(ht) * 100).toFixed(2) + '%';
        track.appendChild(dot);
      }

      row.appendChild(track);
      row.appendChild(el('div', {
        class: 'tl-summary tabular',
        text: item.summary_label || ''
      }));
      list.appendChild(row);
    });

    body.appendChild(list);
  }

  // --- Section B: Clock Dot Matrix ---
  function getClockMatrices(cadence) {
    const raw = (cadence && Array.isArray(cadence.clock_matrices)) ? cadence.clock_matrices : [];
    if (!shouldFilterLocally()) return raw;
    if (state.source === 'live') {
      return raw.filter((m) => isLiveProjectId(m.project_id));
    }
    if (state.source === 'report_json') {
      return raw.filter((m) => !isLiveProjectId(m.project_id));
    }
    return raw;
  }

  function drawClockSVG(host, matrix) {
    host.textContent = '';
    const days = Array.isArray(matrix.days) ? matrix.days : [];
    const topPad = 8;
    const rowH = 24;
    const H = topPad + Math.max(rowH, days.length * rowH);
    const W = Math.max(170, Math.round(host.getBoundingClientRect().width || 440));
    const compact = W < 240;
    const dotR = compact ? 3.2 : 4.1;
    const padX = dotR + 2;
    const plotW = Math.max(100, W - padX * 2);
    const xOf = (hourFrac) => padX + (Math.max(0, Math.min(24, hourFrac)) / 24) * plotW;

    const svg = svgEl('svg', {
      class: 'clock-svg',
      viewBox: `0 0 ${W} ${H}`,
      height: H,
      role: 'img',
      'aria-label': `${matrix.title || '轮次时钟点阵'}，共 ${days.length} 天，深夜 ${matrix.night_rounds ?? 0} 轮，日间 ${matrix.day_rounds ?? 0} 轮`
    });
    const titleNode = svgEl('title');
    titleNode.textContent = `${matrix.title || '轮次时钟点阵'}：${days.length} 天 24 小时分布`;
    svg.appendChild(titleNode);

    // Night 00-07h subtle band
    svg.appendChild(svgEl('rect', {
      x: xOf(0),
      y: topPad,
      width: Math.max(0, xOf(7) - xOf(0)),
      height: H - topPad,
      fill: 'var(--bg-night-band)'
    }));

    // Vertical hairlines at 00, 06, 12, 18, 24
    [0, 6, 12, 18, 24].forEach((hr) => {
      const x = Math.round(xOf(hr)) + 0.5;
      svg.appendChild(svgEl('line', {
        x1: x, y1: topPad, x2: x, y2: H,
        stroke: 'var(--hairline)',
        'stroke-width': 1
      }));
    });

    days.forEach((day, idx) => {
      const cy = topPad + idx * rowH + rowH / 2;
      if (idx < days.length - 1) {
        svg.appendChild(svgEl('line', {
          x1: xOf(0), y1: topPad + (idx + 1) * rowH + 0.5,
          x2: xOf(24), y2: topPad + (idx + 1) * rowH + 0.5,
          stroke: 'var(--hairline)',
          'stroke-opacity': 0.55,
          'stroke-width': 0.75
        }));
      }

      const gaps = Array.isArray(day.gaps) ? day.gaps : [];
      gaps.forEach((g) => {
        const x1 = xOf(g.from_hour_fraction ?? 0);
        const x2 = xOf(g.to_hour_fraction ?? 0);
        if (x2 <= x1 + 4) return;
        svg.appendChild(svgEl('line', {
          x1: x1 + dotR + 2,
          y1: cy,
          x2: x2 - dotR - 2,
          y2: cy,
          stroke: 'var(--terracotta)',
          'stroke-opacity': 0.72,
          'stroke-width': 1.2,
          'stroke-dasharray': '2.5 2.5'
        }));
        if (g.label) {
          const lbl = svgEl('text', {
            x: (x1 + x2) / 2,
            y: cy - 6,
            'text-anchor': 'middle',
            fill: 'var(--ink-muted)',
            'font-size': compact ? 9.5 : 10.5,
            'font-family': 'var(--font-ui)'
          });
          lbl.textContent = g.label;
          svg.appendChild(lbl);
        }
      });

      const dots = Array.isArray(day.dots) ? day.dots : [];
      dots.forEach((d) => {
        const hr = d.hour_fraction ?? 0;
        const isNight = (typeof d.is_night === 'boolean') ? d.is_night : (hr >= 0 && hr < 7);
        const circle = svgEl('circle', {
          cx: xOf(hr).toFixed(1),
          cy: cy.toFixed(1),
          r: dotR,
          fill: isNight ? 'var(--slate)' : 'var(--terracotta)'
        });
        const tip = svgEl('title');
        const ts = d.timestamp_iso || `${day.label || day.date_key} ${Math.floor(hr)}:${String(Math.round((hr % 1) * 60)).padStart(2, '0')}`;
        tip.textContent = d.label ? `${ts} · ${d.label}` : ts;
        circle.appendChild(tip);
        svg.appendChild(circle);
      });
    });

    host.appendChild(svg);
  }

  function renderClock(cadence) {
    const head = document.getElementById('clock-heading');
    const span = document.getElementById('clock-span');
    const tabsEl = document.getElementById('clock-tabs');
    const body = document.getElementById('clock-body');
    const summaryEl = document.getElementById('clock-summary');
    const legendEl = document.getElementById('clock-legend');

    if (state.clockResizeObserver) {
      state.clockResizeObserver.disconnect();
      state.clockResizeObserver = null;
    }
    tabsEl.textContent = '';
    body.textContent = '';
    summaryEl.textContent = '';
    legendEl.textContent = '';
    summaryEl.hidden = true;
    legendEl.hidden = true;

    const matrices = getClockMatrices(cadence);
    if (!matrices.length) {
      head.textContent = 'B · 轮次时钟点阵';
      span.textContent = '';
      body.appendChild(el('div', {
        class: 'empty-note',
        text: '当前筛选下暂无轮次时间戳记录。'
      }));
      return;
    }

    let selected = matrices.find((m) => m.project_id === state.selectedProject);
    if (!selected) {
      const defId = cadence && cadence.default_clock_project_id;
      selected = matrices.find((m) => m.project_id === defId) || matrices[0];
      state.selectedProject = selected.project_id;
    }

    matrices.forEach((m, i) => {
      const pid = m.project_id || `p${i}`;
      const isSel = pid === selected.project_id;
      const tabLabel = m.short_label || `${m.title || pid} ${m.total_rounds ?? 0}轮`;
      const btn = el('button', {
        type: 'button',
        class: 'tab-btn tabular',
        role: 'tab',
        id: `tab-${pid}`,
        'aria-selected': isSel ? 'true' : 'false',
        tabindex: isSel ? '0' : '-1',
        text: tabLabel,
        onclick: () => {
          state.selectedProject = pid;
          invokeUIAction('select_project', { project_id: pid });
        },
        onkeydown: (e) => {
          const all = Array.from(tabsEl.querySelectorAll('[role="tab"]'));
          const cur = all.indexOf(btn);
          let next = -1;
          if (e.key === 'ArrowRight') next = (cur + 1) % all.length;
          else if (e.key === 'ArrowLeft') next = (cur - 1 + all.length) % all.length;
          else if (e.key === 'Home') next = 0;
          else if (e.key === 'End') next = all.length - 1;
          if (next >= 0) {
            e.preventDefault();
            all[next].focus();
            all[next].click();
          }
        }
      });
      tabsEl.appendChild(btn);
    });

    const panel = document.getElementById('clock-panel');
    panel.setAttribute('aria-labelledby', `tab-${selected.project_id}`);

    const rawTitle = selected.title || '轮次时钟点阵';
    head.textContent = rawTitle.startsWith('B ·') ? rawTitle : `B · ${rawTitle}`;
    const days = Array.isArray(selected.days) ? selected.days : [];
    const dayCount = selected.days_count || days.length;
    span.textContent = dayCount > 0 ? `${dayCount} 天 × 24h` : (selected.span_label || '');

    if (!days.length) {
      body.appendChild(el('div', {
        class: 'empty-note',
        text: '该项目当前暂无轮次检查点；提交并完成任务后将自动按北京时间绘入 24h 点阵。'
      }));
      return;
    }

    const hoursOuter = el('div', { class: 'clock-hours-row', 'aria-hidden': 'true' }, [
      el('div', { class: 'clock-hours-spacer-l' }),
      el('div', { class: 'clock-hours tabular' }, [
        el('span', { class: 'clock-hour-lbl', 'data-pos': '0', text: '00' }),
        el('span', { class: 'clock-hour-lbl', 'data-pos': '6', text: '06' }),
        el('span', { class: 'clock-hour-lbl', 'data-pos': '12', text: '12' }),
        el('span', { class: 'clock-hour-lbl', 'data-pos': '18', text: '18' }),
        el('span', { class: 'clock-hour-lbl', 'data-pos': '24', text: '24' })
      ]),
      el('div', { class: 'clock-hours-spacer-r' })
    ]);
    body.appendChild(hoursOuter);

    const daysCol = el('div', { class: 'clock-days-col tabular' });
    const countsCol = el('div', { class: 'clock-counts-col tabular' });
    days.forEach((d) => {
      daysCol.appendChild(el('div', {
        class: 'clock-day-lbl',
        text: d.label || d.date_key || ''
      }));
      const cnt = typeof d.round_count === 'number' ? d.round_count : (Array.isArray(d.dots) ? d.dots.length : 0);
      countsCol.appendChild(el('div', {
        class: 'clock-count-lbl',
        'data-full': d.is_full_cadence_day ? 'true' : 'false',
        text: `${cnt}轮`
      }));
    });

    const plotHost = el('div', { class: 'clock-plot-host' });
    const bodyRow = el('div', { class: 'clock-body-row' }, [daysCol, plotHost, countsCol]);
    body.appendChild(bodyRow);

    drawClockSVG(plotHost, selected);
    if (typeof ResizeObserver !== 'undefined') {
      state.clockResizeObserver = new ResizeObserver(() => {
        drawClockSVG(plotHost, selected);
      });
      state.clockResizeObserver.observe(plotHost);
    }

    // Summary strip
    const sumLeft = selected.summary_left;
    const sumRight = selected.summary_right;
    if (sumLeft || sumRight) {
      const leftSpan = el('span');
      appendHighlightedMetrics(leftSpan, sumLeft || '', 'hl-terra');
      const rightSpan = el('span');
      appendHighlightedMetrics(rightSpan, sumRight || '', 'hl-terra');
      summaryEl.appendChild(leftSpan);
      summaryEl.appendChild(rightSpan);
      summaryEl.hidden = false;
    } else if ((selected.consecutive_full_days || 0) > 0 || (selected.post_first_day_rounds || 0) > 0) {
      const fullTarget = selected.expected_full_day_rounds || 12;
      summaryEl.appendChild(el('span', null, [
        `连续 ${selected.consecutive_full_days || 0} 天满跑 `,
        el('span', { class: 'hl-terra', text: `${fullTarget}轮/天` })
      ]));
      summaryEl.appendChild(el('span', null, [
        '首日后 ',
        el('span', { class: 'hl-terra', text: `${selected.post_first_day_rounds || 0}轮` }),
        selected.zero_miss_after_first_day ? ' 零漏班' : ''
      ]));
      summaryEl.hidden = false;
    } else {
      summaryEl.appendChild(el('span', null, [
        '累计记录 ',
        el('span', { class: 'hl-slate', text: `${selected.total_rounds || 0}轮` })
      ]));
      const med = selected.median_interval_minutes;
      summaryEl.appendChild(el('span', {
        text: typeof med === 'number' && Number.isFinite(med)
          ? `中位间隔 ${med.toFixed(med % 1 === 0 ? 0 : 1)} 分钟`
          : `${days.length} 天跨度`
      }));
      summaryEl.hidden = false;
    }

    // Legend row
    legendEl.appendChild(el('span', { class: 'legend-item' }, [
      el('span', { class: 'swatch-dot swatch-slate', 'aria-hidden': 'true' }),
      `深夜 0–7h（${selected.night_rounds ?? 0} 轮）`
    ]));
    legendEl.appendChild(el('span', { class: 'legend-item' }, [
      el('span', { class: 'swatch-dot swatch-terra', 'aria-hidden': 'true' }),
      `日间 7–24h（${selected.day_rounds ?? 0} 轮）`
    ]));
    legendEl.hidden = false;
  }

  // --- Section C: Booktabs Rhythm Table ---
  function renderRhythm(cadence) {
    const head = document.getElementById('rhythm-heading');
    const body = document.getElementById('rhythm-body');
    const plansEl = document.getElementById('plans-strip');
    body.textContent = '';
    plansEl.textContent = '';
    plansEl.hidden = true;

    let rows = (cadence && Array.isArray(cadence.rhythm_rows)) ? cadence.rhythm_rows : [];
    if (shouldFilterLocally()) {
      if (state.source === 'live') {
        rows = rows.filter((r) => isLiveProjectId(r.id));
      } else if (state.source === 'report_json') {
        rows = rows.filter((r) => !isLiveProjectId(r.id));
      }
    }

    head.textContent = rows.length === 2 ? 'C · 两种轮次节奏对照' : 'C · 轮次节奏对照';

    if (!rows.length) {
      body.appendChild(el('div', {
        class: 'empty-note',
        text: '当前筛选下暂无轮次节奏对比数据。'
      }));
    } else {
      const table = el('table', { class: 'booktabs tabular' });
      table.appendChild(el('caption', { class: 'visually-hidden', text: '不同项目轮次节奏与产出对比表' }));
      table.appendChild(el('thead', null, el('tr', null, [
        el('th', { scope: 'col', text: '轮次类型' }),
        el('th', { scope: 'col', text: '跨度 / 轮数' }),
        el('th', { scope: 'col', text: '中位间隔' }),
        el('th', { scope: 'col', text: '深夜 & 产出' })
      ])));

      const tbody = el('tbody');
      rows.forEach((r) => {
        const tr = el('tr', null, [
          el('th', { scope: 'row' }, [
            el('span', { class: 'rhythm-main', 'data-cat': r.category || 'neutral', text: r.rhythm_label || '' }),
            el('span', { class: 'rhythm-sub', text: r.project_name || '' })
          ]),
          el('td', { 'data-label': '跨度 / 轮数' }, [
            el('span', { class: 'cell-primary', text: r.span_label || '—' }),
            el('span', { class: 'cell-secondary', text: r.rounds_label || '' })
          ]),
          el('td', { 'data-label': '中位间隔' }, [
            el('span', { class: 'cell-primary', text: r.median_interval_label || '—' }),
            el('span', { class: 'cell-secondary', text: r.punctuality_note || '' })
          ]),
          el('td', { 'data-label': '深夜 & 产出' }, [
            el('span', { class: 'cell-primary', text: r.night_rounds_label || '—' }),
            el('span', { class: 'cell-secondary', text: r.output_label || '' })
          ])
        ]);
        tbody.appendChild(tr);
      });
      table.appendChild(tbody);
      body.appendChild(table);
    }

    const plans = (cadence && Array.isArray(cadence.plans)) ? cadence.plans : [];
    if (plans.length > 0) {
      const parts = plans.map((pl) =>
        `${pl.name}（已验 ${pl.verified}/${pl.total}${pl.running ? ` · 运行 ${pl.running}` : ''}${pl.blocked ? ` · 阻塞 ${pl.blocked}` : ''}）`
      );
      plansEl.textContent = '本地 Plan 进度：' + parts.join('；');
      plansEl.hidden = false;
    }
  }

  // --- Section D: Live Queue & Recovery ---
  const STATE_LABELS = {
    queued: '排队中',
    starting: '启动中',
    sending: '发送中',
    running: '运行中',
    done: '已完成',
    canceled: '已取消',
    error: '异常',
    unconfirmed: '待核对'
  };

  function isActiveState(s) {
    return s === 'queued' || s === 'starting' || s === 'sending' || s === 'running';
  }

  function renderQueue() {
    const jobs = getJobs();
    const meta = document.getElementById('queue-meta');
    const toggleBtn = document.getElementById('queue-toggle');
    const arrow = document.getElementById('queue-arrow');
    const body = document.getElementById('queue-body');

    meta.textContent = `${jobs.length} 项任务`;
    toggleBtn.setAttribute('aria-expanded', state.queueExpanded ? 'true' : 'false');
    arrow.textContent = state.queueExpanded ? '收起' : '展开';
    body.hidden = !state.queueExpanded;
    body.textContent = '';

    if (!jobs.length) {
      state.pendingClearHistory = false;
      body.appendChild(el('div', {
        class: 'empty-note',
        text: '当前本地 SQLite 队列暂无实时任务记录。通过 DotCrew 提交任务后，此处将实时追踪运行进度、模型降级告警，并为待核对任务提供只读结果补取。'
      }));
      return;
    }

    let prunableCount = 0;
    let unconfirmedCount = 0;
    for (const j of jobs) {
      if (j.state === 'done' || j.state === 'canceled' || j.state === 'error') prunableCount++;
      else if (j.state === 'unconfirmed') unconfirmedCount++;
    }
    const totalClearable = prunableCount + unconfirmedCount;
    if (totalClearable > 0) {
      const summaryParts = [];
      if (prunableCount > 0) summaryParts.push(`已结束 ${prunableCount} 条`);
      if (unconfirmedCount > 0) summaryParts.push(`待核对 ${unconfirmedCount} 条`);

      const toolbarActions = [];
      if (state.pendingClearHistory) {
        if (prunableCount > 0) {
          toolbarActions.push(el('button', {
            type: 'button',
            class: 'btn-confirm-danger',
            id: 'btn-confirm-clear-terminal',
            text: `确认清理已结束 (${prunableCount})`,
            onclick: () => {
              state.pendingClearHistory = false;
              invokeUIAction('clear_history', { confirm: true, include_unconfirmed: false });
            }
          }));
        }
        if (unconfirmedCount > 0) {
          toolbarActions.push(el('button', {
            type: 'button',
            class: prunableCount > 0 ? 'btn-cancel' : 'btn-confirm-danger',
            id: 'btn-confirm-clear-all',
            text: prunableCount > 0 ? `含待核对全部清理 (${totalClearable})` : `确认清理待核对 (${unconfirmedCount})`,
            onclick: () => {
              state.pendingClearHistory = false;
              invokeUIAction('clear_history', { confirm: true, include_unconfirmed: true });
            }
          }));
        }
        toolbarActions.push(el('button', {
          type: 'button',
          class: 'util-btn',
          text: '取消',
          onclick: () => {
            state.pendingClearHistory = false;
            renderQueue();
          }
        }));
      } else {
        toolbarActions.push(el('button', {
          type: 'button',
          class: 'util-btn',
          id: 'btn-clear-history',
          'aria-label': '清理已结束的历史任务记录',
          text: '一键清理历史',
          onclick: () => {
            state.pendingClearHistory = true;
            renderQueue();
            const focusTarget = document.getElementById('btn-confirm-clear-terminal')
              || document.getElementById('btn-confirm-clear-all');
            if (focusTarget) focusTarget.focus();
          }
        }));
      }

      body.appendChild(el('div', { class: 'queue-toolbar tabular' }, [
        el('span', { text: summaryParts.join(' · ') }),
        el('div', { class: 'queue-toolbar-actions' }, toolbarActions)
      ]));
    } else {
      state.pendingClearHistory = false;
    }

    const ul = el('ul', { class: 'job-list', role: 'list' });
    jobs.forEach((job) => {
      const jid = job.id || job.job_id || '';
      const jState = job.state || 'queued';
      const prompt = (job.request && job.request.prompt) || job.prompt || '';
      const project = (job.request && job.request.project) || job.project || job.conversation || '';
      const actualModel = job.actual_model || '';
      const downgraded = Boolean(job.model_downgraded);
      const partial = job.partial_answer || '';
      const errMsg = job.error_message || job.wait_reason || '';

      const idBadges = [
        el('span', { class: 'job-state', 'data-state': jState, text: STATE_LABELS[jState] || jState }),
        el('span', { class: 'job-id', text: jid.slice(0, 12) }),
        project ? el('span', { class: 'status-meta', text: project }) : null,
        actualModel ? el('span', { class: 'status-meta', text: actualModel }) : null,
        downgraded ? el('span', { class: 'downgrade-tag', text: 'MODEL_DOWNGRADED' }) : null
      ];

      const item = el('li', { class: 'job-item' }, [
        el('div', { class: 'job-top' }, el('div', { class: 'job-id-row' }, idBadges))
      ]);

      if (prompt) {
        item.appendChild(el('p', {
          class: 'job-prompt',
          text: prompt.length > 140 ? prompt.slice(0, 140) + '…' : prompt
        }));
      }

      if (partial) {
        item.appendChild(el('div', {
          class: 'job-snippet',
          text: '已保留部分回复：' + (partial.length > 180 ? partial.slice(0, 180) + '…' : partial)
        }));
      } else if (errMsg) {
        item.appendChild(el('div', {
          class: 'job-snippet',
          text: errMsg
        }));
      }

      const actions = [];
      if (jState === 'unconfirmed' || (job.incomplete && jState !== 'running')) {
        actions.push(el('button', {
          type: 'button',
          class: 'btn-recover',
          'aria-label': `只读补取任务 ${jid.slice(0, 8)} 的结果`,
          text: '补取结果',
          onclick: () => invokeUIAction('recover_job', { job_id: jid })
        }));
      }

      if (isActiveState(jState)) {
        if (state.pendingCancelJobId === jid) {
          actions.push(el('button', {
            type: 'button',
            class: 'btn-confirm-danger',
            id: `confirm-cancel-${jid}`,
            text: '确认取消任务',
            onclick: () => {
              state.pendingCancelJobId = null;
              invokeUIAction('cancel_job', { job_id: jid, confirm: true });
            }
          }));
          actions.push(el('button', {
            type: 'button',
            class: 'util-btn',
            text: '保留运行',
            onclick: () => {
              state.pendingCancelJobId = null;
              renderQueue();
            }
          }));
        } else {
          actions.push(el('button', {
            type: 'button',
            class: 'btn-cancel',
            'aria-label': `取消任务 ${jid.slice(0, 8)}`,
            text: '取消任务',
            onclick: () => {
              state.pendingCancelJobId = jid;
              renderQueue();
              const confirmBtn = document.getElementById(`confirm-cancel-${jid}`);
              if (confirmBtn) confirmBtn.focus();
            }
          }));
        }
      }

      if (actions.length) {
        item.appendChild(el('div', { class: 'job-actions' }, actions));
      }

      ul.appendChild(item);
    });

    body.appendChild(ul);
  }

  // --- Subagent Mode Overview (100% real health / usage / sol_instant_rounds, zero technical jargon) ---
  function renderSubagentOverview() {
    const grid = document.getElementById('subagent-grid');
    const span = document.getElementById('subagent-span');
    if (!grid) return;
    grid.textContent = '';

    const p = state.payload || {};
    const health = p.health || null;
    const usage = p.usage || (health && health.quota) || null;
    const cadence = getCadence();
    const solRounds = Number(cadence && cadence.sol_instant_rounds) || 0;
    const bCode = (health && health.blocker_code) || '';

    // 1. Target ChatGPT.app live channel (calm consumer Chinese, zero AX jargon)
    let chVal = '离线快照';
    let chTone = 'neutral';
    let chDetail = '连接本地服务后将实时显示通道状态';
    if (health) {
      if (health.app_running === false) {
        chVal = '等待 ChatGPT.app 启动';
        chTone = 'neutral';
        chDetail = '派发任务时将自动在后台启动本机客户端';
      } else if (bCode === 'accessibility_required') {
        chVal = '等待辅助功能授权';
        chTone = 'error';
        chDetail = '授权完成后即可自动接通实时调度通道';
      } else if (health.web_area_reached && !isStandbyBlocker(bCode)) {
        const modeLabel = health.mode === 'dot' ? 'Dot 模式' : (health.mode === 'chatgpt' ? 'ChatGPT 模式' : '已连接');
        chVal = '已连接 · 实时通道就绪';
        chTone = 'ready';
        const parts = [modeLabel];
        if (health.window_title) parts.push(`窗口 ${health.window_title}`);
        if (health.active_model) parts.push(`当前模型 ${health.active_model}`);
        chDetail = parts.join(' · ');
      } else {
        chVal = '后台待机 · 有任务自动唤醒';
        chTone = 'neutral';
        chDetail = health.window_title
          ? `目标窗口 ${health.window_title} · 收到任务自动展开`
          : '窗口当前最小化，收到任务时自动展开并执行';
      }
    }

    // 2. GPT-6.2 Sol (Instant) free fast-lane
    const models = (usage && Array.isArray(usage.models)) ? usage.models : [];
    const availModels = models.filter((m) => m && m.state === 'available').map((m) => m.name).filter(Boolean);
    const lockedModels = models.filter((m) => m && m.state === 'locked').map((m) => m.name).filter(Boolean);
    const solEntry = models.find((m) => {
      const s = String((m && (m.slug || m.name)) || '').toLowerCase();
      return s.includes('sol') || s.includes('instant');
    });
    let solVal = 'GPT-6.2 Sol Instant';
    let solTone = 'ready';
    let solDetail = solRounds > 0 ? `累计完成 ${solRounds} 轮` : '0 轮（随时可用 --sol 直发）';
    if (solEntry) {
      if (solEntry.state === 'available') {
        solVal = `${solEntry.name} · 可用`;
        solTone = 'ready';
      } else if (solEntry.state === 'locked') {
        solVal = `${solEntry.name} · 已锁定`;
        solTone = 'warn';
      }
    } else if (usage && usage.upgrade_required) {
      solVal = '需检查订阅状态';
      solTone = 'error';
    } else if (solRounds > 0) {
      solVal = `免费快道 · 已跑 ${solRounds} 轮`;
      solTone = 'ready';
      solDetail = '可通过 dotcrew submit --sol 免费调度';
    }

    // 3. Quota / locked models / reset time
    let qVal = '未读取到额度受限';
    let qTone = 'neutral';
    let qDetail = availModels.length ? `可用：${availModels.slice(0, 3).join('、')}` : '点击刷新以同步当前模型列表';
    if (usage) {
      const reset = usage.reset_at_raw || '';
      if (usage.exhausted && !usage.upgrade_required && availModels.length > 0) {
        qVal = `高级模型受限 · ${availModels[0]} 可用`;
        qTone = 'warn';
        qDetail = reset ? `恢复时间：${reset}` : `锁定：${lockedModels.slice(0, 3).join('、') || '高级档'}`;
      } else if (usage.exhausted || usage.upgrade_required) {
        qVal = reset ? `额度耗尽（${reset}）` : '额度耗尽';
        qTone = 'error';
        qDetail = usage.banner_text || (lockedModels.length ? `已锁定：${lockedModels.slice(0, 3).join('、')}` : '请等待恢复或切换可用档位');
      } else if (lockedModels.length > 0) {
        qVal = `已锁定 ${lockedModels.length} 个模型`;
        qTone = 'warn';
        qDetail = `锁定：${lockedModels.slice(0, 3).join('、')}${reset ? ` · ${reset}` : ''}`;
      } else if (availModels.length > 0) {
        qVal = `额度正常（${availModels.length} 个可用）`;
        qTone = 'ready';
        qDetail = availModels.slice(0, 3).join('、');
      }
    }

    // 4. Blocker & readiness (calm human copy + 1-click wake / auth button)
    let bVal = '离线快照';
    let bTone = 'neutral';
    let bDetail = '未读取实时探针数据';
    let bAction = null;
    if (health) {
      if (health.paused) {
        bVal = '派单已暂停';
        bTone = 'warn';
        bDetail = '可在菜单栏恢复派单，队列记录完整保留';
      } else if (bCode === 'accessibility_required') {
        bVal = '需授予辅助功能权限';
        bTone = 'error';
        bDetail = '正式签名版一次授权永久有效；若旧版升级后开关仍亮，先点「-」移除再重新勾选';
        bAction = {
          id: 'btn-request-ax',
          cls: 'subagent-cta',
          label: '一键授权',
          aria: '唤起系统辅助功能权限引导',
          run: () => invokeUIAction('request_accessibility', { open_settings: true })
        };
      } else if (health.app_running === false) {
        bVal = '等待启动 · 自动拉起';
        bTone = 'neutral';
        bDetail = '派发任务时会自动启动本机 ChatGPT.app';
        bAction = {
          id: 'btn-wake-chatgpt',
          cls: 'subagent-wake-btn',
          label: '立即启动',
          aria: '立即在后台启动 ChatGPT.app',
          run: () => invokeUIAction('wake_chatgpt')
        };
      } else if (isStandbyBlocker(bCode)) {
        bVal = '后台待机 · 自动唤醒';
        bTone = 'neutral';
        bDetail = '窗口当前最小化，收到任务时将自动在后台展开并执行';
        bAction = {
          id: 'btn-wake-chatgpt',
          cls: 'subagent-wake-btn',
          label: '立即唤醒',
          aria: '立即在后台唤醒 ChatGPT.app 窗口',
          run: () => invokeUIAction('wake_chatgpt')
        };
      } else if (bCode === 'draft_present' || bCode === 'busy_or_draft') {
        bVal = '输入框有未发送草稿';
        bTone = 'warn';
        bDetail = '草稿保护生效中，请先在 ChatGPT.app 处理或发送草稿后再派单';
      } else if (bCode === 'quota_exhausted') {
        bVal = '额度已达上限';
        bTone = 'error';
        bDetail = '当前模型额度已用尽，可等待恢复或改用免费 GPT-6.2 Sol 快道';
      } else if (bCode === 'model_locked') {
        bVal = '目标模型已锁定';
        bTone = 'warn';
        bDetail = '当前选定模型受限，可切换可用档位或改用免费 Sol 快道';
      } else if (bCode) {
        bVal = '等待处理';
        bTone = 'warn';
        bDetail = '请检查本机 ChatGPT.app 窗口状态后点击刷新';
      } else if (health.can_drive) {
        bVal = '已就绪 · 可直接派单';
        bTone = 'ready';
        bDetail = '后台零 Token 监听与草稿保护均已开启';
      } else {
        bVal = '后台待机 · 自动唤醒';
        bTone = 'neutral';
        bDetail = '窗口当前最小化，收到任务时将自动在后台展开并执行';
        bAction = {
          id: 'btn-wake-chatgpt',
          cls: 'subagent-wake-btn',
          label: '立即唤醒',
          aria: '立即在后台唤醒 ChatGPT.app 窗口',
          run: () => invokeUIAction('wake_chatgpt')
        };
      }
    }

    if (span) {
      if (!health) span.textContent = '离线快照';
      else if (bCode === 'accessibility_required') span.textContent = '等待授权';
      else if (health.app_running === false || isStandbyBlocker(bCode)) span.textContent = '后台待机';
      else span.textContent = 'ChatGPT.app 在线';
    }

    const cells = [
      { k: '目标通道 · ChatGPT.app', v: chVal, tone: chTone, d: chDetail },
      { k: 'GPT-6.2 Sol 免费快道', v: solVal, tone: solTone, d: solDetail },
      { k: '额度与模型锁定', v: qVal, tone: qTone, d: qDetail },
      { k: '就绪与唤醒', v: bVal, tone: bTone, d: bDetail, action: bAction }
    ];

    cells.forEach((c) => {
      const children = [
        el('p', { class: 'subagent-k', text: c.k }),
        el('p', { class: 'subagent-v', 'data-tone': c.tone, text: c.v }),
        el('p', { class: 'subagent-d', text: c.d })
      ];
      if (c.action) {
        children.push(el('div', { class: 'subagent-actions' }, el('button', {
          type: 'button',
          class: c.action.cls,
          id: c.action.id,
          'aria-label': c.action.aria,
          text: c.action.label,
          onclick: c.action.run
        })));
      }
      grid.appendChild(el('div', { class: 'subagent-cell' }, children));
    });
  }

  // --- Footer ---
  function renderFooter(cadence) {
    const foot = document.getElementById('sheet-footer');
    foot.textContent = '';
    const tz = formatTimezone(cadence && cadence.timezone_label);
    const note = cadence && cadence.footer_note;
    if (state.viewMode === 'subagent') {
      foot.appendChild(document.createTextNode('仅切换前台视图焦点 · 后台 AutoLoop 与 Subagent 双引擎始终同步在线'));
      if (note) {
        foot.appendChild(el('span', { class: 'foot-engine-note', text: note }));
      }
    } else {
      foot.appendChild(document.createTextNode(
        note || `数据来源：DotCrew 本地队列与检查点记录（${tz}），跨度含轮间等待。`
      ));
      foot.appendChild(el('span', {
        class: 'foot-engine-note',
        text: '仅切换前台视图焦点 · 后台 AutoLoop 与 Subagent 双引擎始终同步在线'
      }));
    }
  }

  // --- Top-level Render ---
  function render() {
    const cadence = getCadence();
    const isSubagent = state.viewMode === 'subagent';
    const eyebrowEl = document.getElementById('mast-eyebrow');
    const titleEl = document.getElementById('page-title');
    const subEl = document.getElementById('page-subtitle');
    const modeSel = document.getElementById('view-mode-select');
    const srcGroup = document.getElementById('source-seg-group');
    const secSubOverview = document.getElementById('sec-subagent-overview');
    const secSubCmds = document.getElementById('sec-subagent-cmds');
    const secTl = document.getElementById('sec-timeline');
    const secClock = document.getElementById('sec-clock');
    const secRhythm = document.getElementById('sec-rhythm');
    const queueHeadText = document.getElementById('queue-heading-text');

    if (modeSel && modeSel.value !== state.viewMode) {
      modeSel.value = state.viewMode;
    }

    if (isSubagent) {
      if (eyebrowEl) eyebrowEl.textContent = 'DOTCREW · SUBAGENT CONSOLE';
      titleEl.textContent = 'DotCrew 子智能体调度台';
      subEl.textContent = '通过原生 AX + MCP 反向驱动本机 ChatGPT.app，含免费 GPT-6.2 Sol Instant 快道';
      if (queueHeadText) queueHeadText.textContent = '实时队列与恢复区';
    } else {
      if (eyebrowEl) eyebrowEl.textContent = 'AUTOLOOP · CADENCE AUDIT';
      titleEl.textContent = (cadence && cadence.title) || 'DotCrew 持续时长与轮次复盘';
      subEl.textContent = (cadence && cadence.subtitle) || '跨周期多任务检查点与本地队列实时观测';
      if (queueHeadText) queueHeadText.textContent = 'D · 实时队列与恢复区';
    }

    if (srcGroup) srcGroup.hidden = isSubagent;
    if (secSubOverview) secSubOverview.hidden = !isSubagent;
    if (secSubCmds) secSubCmds.hidden = !isSubagent;
    if (secTl) secTl.hidden = isSubagent;
    if (secClock) secClock.hidden = isSubagent;
    if (secRhythm) secRhythm.hidden = isSubagent;

    renderStatus();
    if (isSubagent) {
      renderSubagentOverview();
    } else {
      renderTimeline(cadence);
      renderClock(cadence);
      renderRhythm(cadence);
    }
    renderQueue();
    renderFooter(cadence);
    reportSize();
  }

  // --- Copy Button Helper (Invoker Commands + click fallback + VoiceOver repeat dedup) ---
  const copyTimers = new WeakMap();
  let lastCopyAnnouncement = '';

  function legacyCopy(text) {
    const previousFocus = document.activeElement;
    const field = document.createElement('textarea');
    field.value = text;
    field.setAttribute('readonly', '');
    field.style.cssText = 'position:fixed;inset-block-start:0;opacity:0';
    document.body.appendChild(field);
    field.select();
    try {
      return document.execCommand('copy');
    } catch {
      return false;
    } finally {
      field.remove();
      if (previousFocus && typeof previousFocus.focus === 'function') {
        previousFocus.focus({ preventScroll: true });
      }
    }
  }

  function reportCopy(button, ok) {
    const tip = button.nextElementSibling;
    clearTimeout(copyTimers.get(button));
    button.removeAttribute('data-copied');
    button.removeAttribute('data-failed');
    if (tip) {
      tip.removeAttribute('data-failed');
      tip.textContent = '';
    }
    let msg = ok ? '已复制' : '复制失败';
    if (msg === lastCopyAnnouncement) msg += '\u00A0';
    lastCopyAnnouncement = msg;
    button.setAttribute(ok ? 'data-copied' : 'data-failed', '');
    if (tip) {
      if (!ok) tip.setAttribute('data-failed', '');
      requestAnimationFrame(() => { tip.textContent = msg; });
    }
    copyTimers.set(button, setTimeout(() => {
      button.removeAttribute('data-copied');
      button.removeAttribute('data-failed');
      if (tip) {
        tip.removeAttribute('data-failed');
        tip.textContent = '';
      }
    }, 2000));
  }

  async function runCopy(button, target) {
    const text = target ? (target.textContent || '').trim() : '';
    if (!text) return;
    try {
      if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
        await navigator.clipboard.writeText(text);
        reportCopy(button, true);
        return;
      }
      throw new Error('clipboard_unavailable');
    } catch {
      const ok = legacyCopy(text);
      reportCopy(button, ok);
    }
  }

  if ('CommandEvent' in window) {
    document.addEventListener('command', (event) => {
      if (event.command === '--copy' && event.source && event.target) {
        runCopy(event.source, event.target);
      }
    }, true);
  } else {
    document.addEventListener('click', (event) => {
      if (event.defaultPrevented) return;
      const btn = event.target && event.target.closest ? event.target.closest('button[command="--copy"]') : null;
      if (!btn) return;
      const targetId = btn.getAttribute('commandfor');
      const target = targetId ? document.getElementById(targetId) : null;
      if (target) runCopy(btn, target);
    });
  }

  // --- Static Controls ---
  const viewModeSelect = document.getElementById('view-mode-select');
  if (viewModeSelect) {
    viewModeSelect.addEventListener('change', () => {
      setViewMode(viewModeSelect.value, { emit: true, persist: true, userInitiated: true });
    });
  }

  document.querySelectorAll('.seg-btn[data-source]').forEach((btn) => {
    btn.addEventListener('click', () => {
      state.sourceLockedByUser = true;
      state.source = btn.getAttribute('data-source');
      invokeUIAction('switch_source', { source: state.source, view_mode: state.viewMode });
    });
  });

  document.getElementById('btn-refresh').addEventListener('click', () => {
    invokeUIAction('refresh', {
      source: state.source,
      selected_project: state.selectedProject,
      view_mode: state.viewMode
    });
  });

  document.getElementById('queue-toggle').addEventListener('click', () => {
    state.queueUserToggled = true;
    state.queueExpanded = !state.queueExpanded;
    renderQueue();
    reportSize();
  });

  const cmdsToggle = document.getElementById('cmds-toggle');
  if (cmdsToggle) {
    cmdsToggle.addEventListener('click', () => {
      state.cmdsExpanded = !state.cmdsExpanded;
      const cmdsBody = document.getElementById('cmds-body');
      const cmdsArrow = document.getElementById('cmds-arrow');
      cmdsToggle.setAttribute('aria-expanded', state.cmdsExpanded ? 'true' : 'false');
      if (cmdsBody) cmdsBody.hidden = !state.cmdsExpanded;
      if (cmdsArrow) cmdsArrow.textContent = state.cmdsExpanded ? '收起' : '展开';
      reportSize();
    });
  }

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && (state.pendingCancelJobId || state.pendingClearHistory)) {
      state.pendingCancelJobId = null;
      state.pendingClearHistory = false;
      renderQueue();
    }
  });

  // Live update hooks for macOS WKWebView
  window.__DOTCREW_UPDATE__ = (payload) => ingestPayload(payload);
  window.__DOTCREW_SET_VIEW_MODE__ = (mode) => setViewMode(mode, { emit: false, persist: true, userInitiated: true });

  // Initial render
  applyTheme(state.themeOverride);
  if (window.__DOTCREW_INITIAL_DATA__) {
    ingestPayload(window.__DOTCREW_INITIAL_DATA__);
  } else {
    syncQueueExpansion();
    render();
  }

  // Gentle live polling in loopback Web Console mode (zero polling when tab hidden or dialog active)
  if (isWebAPI) {
    setInterval(async () => {
      if (document.hidden || state.busyAction || state.pendingCancelJobId || state.pendingClearHistory) return;
      try {
        const qs = new URLSearchParams();
        qs.set('view_mode', state.viewMode);
        qs.set('source', state.source);
        if (state.selectedProject) qs.set('project', state.selectedProject);
        const resp = await fetch('/api/dashboard?' + qs.toString(), { cache: 'no-store' });
        if (!resp.ok) return;
        const data = await resp.json();
        if (data && typeof data === 'object') ingestPayload(data);
      } catch {}
    }, 5000);
  }
})();
</script>
</body>
</html>
"""##
}
