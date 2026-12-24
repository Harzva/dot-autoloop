import Foundation

/// Self-contained SEP-1865 MCP App resources (`ui://dotcrew/panel.html` & `ui://dotcrew/card.html`)
/// and standalone Observatory `WKWebView` / static export renderer for `DotCrew.app`.
///
/// Design invariants:
/// - Zero external scripts, stylesheets, fonts, or CDN fetches (strict `default-src 'none'` CSP safe).
/// - Warm editorial paper light theme (`#FAF8F4`) + high-contrast warm dark theme (`#141312`).
/// - Strict zero dark/military green color redline: terracotta, slate-indigo, warm stone, amber, crimson only.
/// - Flat borderless minimal controls, authentic Booktabs 3-line table, crisp `:focus-visible` rings,
///   `prefers-reduced-motion: reduce`, `forced-colors: active`, and 320px–1440px zero horizontal overflow.
public enum MCPAppUI {
  public static let panelURI = "ui://dotcrew/panel.html"
  public static let cardURI = "ui://dotcrew/card.html"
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

  /// MCP `resources/list` entry for the compact inline Subagent live progress & answer card.
  public static let cardResourceDefinition: [String: Any] = [
    "uri": cardURI,
    "name": "DotCrew Subagent Live Card",
    "title": "DotCrew Subagent",
    "description": "Compact live inline Subagent progress, multi-bubble answer, and recovery card (SEP-1865 MCP App).",
    "mimeType": mimeType,
    "_meta": [
      "ui": [
        "prefersBorder": false,
      ],
      "com.google.antigravity/ui": [
        "scrollable": false,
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

  /// Tool `_meta` for conversation tools that render inline with the DotCrew cadence panel.
  public static let panelMeta: [String: Any] = [
    "ui": [
      "resourceUri": panelURI,
    ],
  ]

  /// Tool `_meta` for Subagent conversation tools that embed the live inline progress card (`ui://dotcrew/card.html`).
  public static let inlineCardMeta: [String: Any] = [
    "ui": [
      "resourceUri": cardURI,
    ],
  ]

  /// Tool `_meta` for app-only RPC bridge actions (`dotcrew_ui_action`), hidden from model tool lists.
  public static let appOnlyMeta: [String: Any] = [
    "ui": [
      "visibility": ["app"],
    ],
  ]

  /// Handles MCP `resources/read` for both `ui://dotcrew/panel.html` and `ui://dotcrew/card.html`.
  public static func readResource(
    uri: String,
    version: String = DotCrewInfo.version,
    initialSkin: String = DotCrewSettings.defaultCardSkin
  ) throws -> [String: Any] {
    switch uri {
    case panelURI:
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

    case cardURI:
      return [
        "contents": [
          [
            "uri": cardURI,
            "mimeType": mimeType,
            "text": renderInlineCardHTML(
              version: version,
              initialPayloadJSON: nil,
              webAPI: false,
              initialSkin: initialSkin
            ),
            "_meta": [
              "ui": [
                "prefersBorder": false,
              ],
              "com.google.antigravity/ui": [
                "scrollable": false,
              ],
            ],
          ],
        ],
      ]

    default:
      throw DotProblem("resource_not_found", message: "Unknown DotCrew MCP UI resource: \(uri)")
    }
  }

  /// Renders the single self-contained HTML document for the main Observatory panel (`ui://dotcrew/panel.html`).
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

  /// Renders the single self-contained HTML document for the inline chat Subagent live card (`ui://dotcrew/card.html`).
  /// When `initialPayloadJSON` is provided, injects `window.__DOTCREW_INITIAL_DATA__` for deterministic
  /// standalone previews, `GET /card`, `dotcrew card-preview`, and `ui-kb audit`.
  public static func renderInlineCardHTML(
    version: String = DotCrewInfo.version,
    initialPayloadJSON: String? = nil,
    webAPI: Bool = false,
    initialSkin: String = DotCrewSettings.defaultCardSkin
  ) -> String {
    let safeVersion = escapeJSString(version)
    let normalizedSkin = DotCrewSettings.normalizeCardSkin(initialSkin)
    var bootstrapLines: [String] = [
      "window.__DOTCREW_VERSION__ = \"\(safeVersion)\";",
      "window.__DOTCREW_WEB_API__ = \(webAPI ? "true" : "false");",
      "window.__DOTCREW_INITIAL_SKIN__ = \"\(normalizedSkin)\";",
    ]
    if let raw = initialPayloadJSON?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
      bootstrapLines.append("window.__DOTCREW_STANDALONE__ = true;")
      bootstrapLines.append("window.__DOTCREW_INITIAL_DATA__ = \(safeScriptJSON(raw));")
    } else {
      bootstrapLines.append("window.__DOTCREW_STANDALONE__ = false;")
    }
    let injection = bootstrapLines.joined(separator: "\n")
    return cardTemplate
      .replacingOccurrences(of: "<html lang=\"zh-CN\">", with: "<html lang=\"zh-CN\" data-skin=\"\(normalizedSkin)\">")
      .replacingOccurrences(of: "/*__DOTCREW_CARD_INITIAL_SKIN__*/", with: normalizedSkin)
      .replacingOccurrences(of: "/*__DOTCREW_CARD_BOOTSTRAP__*/", with: injection)
  }

  /// Convenience overload encoding any `Encodable` Subagent response (e.g. `DotJobResponse`,
  /// `DotHealthResponse`, `DotUsageResponse`, or `DotListJobsResponse`) into `ui://dotcrew/card.html`.
  public static func renderInlineCardHTML<T: Encodable>(
    version: String = DotCrewInfo.version,
    payload: T,
    webAPI: Bool = false,
    initialSkin: String = DotCrewSettings.defaultCardSkin
  ) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(payload)
    let json = String(decoding: data, as: UTF8.self)
    return renderInlineCardHTML(
      version: version,
      initialPayloadJSON: json,
      webAPI: webAPI,
      initialSkin: initialSkin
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
<link rel="icon" type="image/svg+xml" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'%3E%3Crect width='32' height='32' rx='7' fill='%23151920'/%3E%3Ccircle cx='11.5' cy='16' r='4.2' fill='%238c9bea'/%3E%3Ccircle cx='20.5' cy='16' r='4.2' fill='%23df7a58'/%3E%3C/svg%3E">
<style>
:root {
  color-scheme: light dark;
  --bg-page: #f4f6f9;
  --bg-surface: #ffffff;
  --bg-surface-hover: #eef1f5;
  --bg-surface-selected: #e8edf4;
  --bg-night-band: #eef1f5;
  --ink-primary: #171a21;
  --ink-body: #4b5565;
  --ink-muted: #697487;
  --hairline: rgba(15, 23, 42, 0.11);
  --hairline-strong: rgba(15, 23, 42, 0.2);
  --accent: #4169d8;
  --accent-soft: rgba(65, 105, 216, 0.11);
  --accent-hover: rgba(65, 105, 216, 0.18);
  --terracotta: #a64222;
  --terracotta-tint: rgba(166, 66, 34, 0.1);
  --slate: #4169d8;
  --slate-tint: rgba(65, 105, 216, 0.1);
  --stone: #5b6575;
  --stone-soft: #858fa1;
  --amber: #8b5207;
  --amber-tint: rgba(217, 119, 6, 0.1);
  --crimson: #b4232d;
  --crimson-tint: rgba(220, 38, 38, 0.09);
  --cta-bg: rgba(65, 105, 216, 0.12);
  --cta-ink: #2c4fb3;
  --danger-cta-bg: #b4232d;
  --danger-cta-ink: #ffffff;
  --focus: #4169d8;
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
    --bg-page: #0e1117;
    --bg-surface: #151920;
    --bg-surface-hover: #1b2029;
    --bg-surface-selected: #222834;
    --bg-night-band: #13171f;
    --ink-primary: #f0f2f7;
    --ink-body: #b9c0cd;
    --ink-muted: #858fa1;
    --hairline: rgba(225, 232, 255, 0.09);
    --hairline-strong: rgba(225, 232, 255, 0.17);
    --accent: #8c9bea;
    --accent-soft: rgba(140, 155, 234, 0.14);
    --accent-hover: rgba(140, 155, 234, 0.22);
    --terracotta: #df7a58;
    --terracotta-tint: rgba(223, 122, 88, 0.14);
    --slate: #7aa2f7;
    --slate-tint: rgba(122, 162, 247, 0.13);
    --stone: #9aa4b5;
    --stone-soft: #6e788a;
    --amber: #e8c76b;
    --amber-tint: rgba(251, 191, 36, 0.11);
    --crimson: #f19aa5;
    --crimson-tint: rgba(248, 113, 113, 0.11);
    --cta-bg: rgba(140, 155, 234, 0.16);
    --cta-ink: #c7d0f9;
    --danger-cta-bg: #d95a67;
    --danger-cta-ink: #0e1117;
    --focus: #8c9bea;
  }
}

:root[data-theme="dark"] {
  color-scheme: dark;
  --bg-page: #0e1117;
  --bg-surface: #151920;
  --bg-surface-hover: #1b2029;
  --bg-surface-selected: #222834;
  --bg-night-band: #13171f;
  --ink-primary: #f0f2f7;
  --ink-body: #b9c0cd;
  --ink-muted: #858fa1;
  --hairline: rgba(225, 232, 255, 0.09);
  --hairline-strong: rgba(225, 232, 255, 0.17);
  --accent: #8c9bea;
  --accent-soft: rgba(140, 155, 234, 0.14);
  --accent-hover: rgba(140, 155, 234, 0.22);
  --terracotta: #df7a58;
  --terracotta-tint: rgba(223, 122, 88, 0.14);
  --slate: #7aa2f7;
  --slate-tint: rgba(122, 162, 247, 0.13);
  --stone: #9aa4b5;
  --stone-soft: #6e788a;
  --amber: #e8c76b;
  --amber-tint: rgba(251, 191, 36, 0.11);
  --crimson: #f19aa5;
  --crimson-tint: rgba(248, 113, 113, 0.11);
  --cta-bg: rgba(140, 155, 234, 0.16);
  --cta-ink: #c7d0f9;
  --danger-cta-bg: #d95a67;
  --danger-cta-ink: #0e1117;
  --focus: #8c9bea;
}

:root[data-theme="light"] {
  color-scheme: light;
}

*, *::before, *::after {
  box-sizing: border-box;
}

[hidden] {
  display: none !important;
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
  background: var(--accent-hover);
  color: var(--ink-primary);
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
  flex-wrap: wrap;
  align-items: baseline;
  justify-content: space-between;
  gap: 6px 8px;
  margin-bottom: 10px;
}

.section-head-meta {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  max-width: 100%;
}

.status-pill {
  max-width: 100%;
  overflow-wrap: anywhere;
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

.queue-filter-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 8px;
  margin-bottom: 6px;
}

.queue-filter-label {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--ink-muted);
}

.job-account-tag {
  display: inline-flex;
  align-items: center;
  padding: 0 6px;
  border-radius: 4px;
  border: 1px solid var(--hairline-strong);
  background: transparent;
  color: var(--ink-muted);
  font-size: 11px;
  font-weight: 500;
  line-height: 1.5;
  max-width: 100%;
  overflow-wrap: anywhere;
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
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11.5px;
  font-weight: 600;
  padding: 1px 6px;
  border-radius: 4px;
  background: var(--bg-surface);
  color: var(--ink-body);
}

.job-state[data-state="queued"]::before,
.job-state[data-state="starting"]::before,
.job-state[data-state="sending"]::before,
.job-state[data-state="running"]::before {
  content: "";
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: currentColor;
  animation: queue-dot-pulse 1.5s ease-in-out infinite;
}

@keyframes queue-dot-pulse {
  0%, 100% { opacity: 1; }
  50% { opacity: 0.35; }
}

.job-state[data-state="running"],
.job-state[data-state="sending"],
.job-state[data-state="starting"] {
  background: var(--accent-soft);
  color: var(--accent);
}

.job-state[data-state="queued"] {
  background: var(--accent-soft);
  color: var(--ink-body);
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
  background: var(--accent-hover);
  color: var(--ink-primary);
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
  background: var(--danger-cta-bg);
  color: var(--danger-cta-ink);
  font-size: 12px;
  font-weight: 600;
  padding: 4px 10px;
  min-height: 28px;
}

.btn-confirm-danger:hover:not(:disabled) {
  opacity: 0.9;
  background: var(--danger-cta-bg);
  color: var(--danger-cta-ink);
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
        <div class="section-head-meta">
          <span class="status-pill" id="subagent-pin-pill" data-tone="info" hidden></span>
          <span class="section-span tabular" id="subagent-span">实时通道状态</span>
        </div>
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

  const APP_VERSION = window.__DOTCREW_VERSION__ || '0.2.4';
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
    accountFilter: 'all',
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

  function shortProfileId(raw) {
    const s = String(raw || '').trim();
    if (!s) return '';
    if (s.length <= 18) return s;
    const cleaned = s.replace(/[-_]+$/g, '');
    const head = cleaned.slice(0, 7).replace(/[-_]+$/g, '');
    const tail = cleaned.slice(-4).replace(/^[-_]+/g, '');
    return head && tail ? `${head}…${tail}` : cleaned.slice(0, 12);
  }

  function jobAccountInfo(job) {
    if (!job || typeof job !== 'object') return null;
    const alias = typeof job.target_alias === 'string' ? job.target_alias.trim() : '';
    const profile = typeof job.target_profile === 'string' ? job.target_profile.trim() : '';
    if (!alias && !profile) return null;
    const label = alias || shortProfileId(profile);
    const key = profile || alias;
    const title = alias && profile && alias !== profile
      ? `执行账号：${alias} (${profile})`
      : `执行账号：${alias || profile}`;
    return { key, label, title };
  }

  function renderQueue() {
    const allJobs = getJobs();
    const meta = document.getElementById('queue-meta');
    const toggleBtn = document.getElementById('queue-toggle');
    const arrow = document.getElementById('queue-arrow');
    const body = document.getElementById('queue-body');

    toggleBtn.setAttribute('aria-expanded', state.queueExpanded ? 'true' : 'false');
    arrow.textContent = state.queueExpanded ? '收起' : '展开';
    body.hidden = !state.queueExpanded;
    body.textContent = '';

    if (!allJobs.length) {
      state.accountFilter = 'all';
      state.pendingClearHistory = false;
      meta.textContent = '0 项任务';
      body.appendChild(el('div', {
        class: 'empty-note',
        text: '当前本地 SQLite 队列暂无实时任务记录。通过 DotCrew 提交任务后，此处将实时追踪运行进度、模型降级告警，并为待核对任务提供只读结果补取。'
      }));
      return;
    }

    // Collect distinct recorded accounts from jobs (never guess current global pin for legacy jobs)
    const accountMap = new Map();
    let hasUnrecorded = false;
    for (const j of allJobs) {
      const info = jobAccountInfo(j);
      if (info) {
        if (!accountMap.has(info.key)) accountMap.set(info.key, info);
      } else {
        hasUnrecorded = true;
      }
    }
    const distinctAccounts = Array.from(accountMap.values());
    const validKeys = new Set(['all']);
    distinctAccounts.forEach((a) => validKeys.add(a.key));
    if (distinctAccounts.length > 0 && hasUnrecorded) validKeys.add('__unrecorded__');
    if (!validKeys.has(state.accountFilter)) {
      state.accountFilter = 'all';
    }

    const jobs = state.accountFilter === 'all'
      ? allJobs
      : allJobs.filter((j) => {
          const info = jobAccountInfo(j);
          if (state.accountFilter === '__unrecorded__') return !info;
          return info && info.key === state.accountFilter;
        });

    meta.textContent = state.accountFilter === 'all'
      ? `${allJobs.length} 项任务`
      : `${jobs.length}/${allJobs.length} 项任务`;

    if (distinctAccounts.length > 0) {
      const makeFilterBtn = (key, label, title) => el('button', {
        type: 'button',
        class: 'seg-btn',
        'data-account-key': key,
        'aria-pressed': state.accountFilter === key ? 'true' : 'false',
        title: title || null,
        text: label,
        onclick: () => {
          if (state.accountFilter === key) return;
          state.accountFilter = key;
          renderQueue();
          const btn = document.querySelector(`#queue-account-filter button[data-account-key="${CSS && CSS.escape ? CSS.escape(key) : key.replace(/"/g, '\\"')}"]`);
          if (btn) btn.focus();
        }
      });
      const segs = [makeFilterBtn('all', '全部账号', null)];
      distinctAccounts.forEach((acc) => {
        segs.push(makeFilterBtn(acc.key, acc.label, acc.title));
      });
      if (hasUnrecorded) {
        segs.push(makeFilterBtn('__unrecorded__', '未记录', '未记录账号来源的历史任务'));
      }
      body.appendChild(el('div', {
        class: 'queue-filter-row',
        id: 'queue-account-filter'
      }, [
        el('span', { class: 'queue-filter-label', text: '账号' }),
        el('div', {
          class: 'seg-group',
          role: 'group',
          'aria-label': '按执行账号筛选队列'
        }, segs)
      ]));
    }

    let prunableCount = 0;
    let unconfirmedCount = 0;
    for (const j of allJobs) {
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

      const rawAttachments = (job.request && Array.isArray(job.request.attachments) && job.request.attachments.length)
        ? job.request.attachments
        : (Array.isArray(job.attachments) ? job.attachments : []);
      const attachNames = rawAttachments.map((item) => {
        const s = typeof item === 'string' ? item.trim() : ((item && (item.filename || item.path)) || '');
        if (!s) return '';
        const parts = String(s).split(/[\\/]/);
        return parts[parts.length - 1] || s;
      }).filter(Boolean);
      const attachCount = Math.max(attachNames.length, Number(job.attachment_count) || 0);

      const accInfo = jobAccountInfo(job);
      const idBadges = [
        el('span', { class: 'job-state', 'data-state': jState, text: STATE_LABELS[jState] || jState }),
        el('span', { class: 'job-id', text: jid.slice(0, 12) }),
        accInfo ? el('span', { class: 'job-account-tag', title: accInfo.title, text: accInfo.label }) : null,
        attachCount > 0 ? el('span', {
          class: 'status-meta',
          title: attachNames.length ? `附件：${attachNames.join('、')}` : null,
          text: `${attachCount} 个附件`
        }) : null,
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
    const probe = (health && health.probe) || null;
    const usage = p.usage || (health && health.quota) || null;
    const cadence = getCadence();
    const solRounds = Number(cadence && cadence.sol_instant_rounds) || 0;
    const bCode = (health && health.blocker_code) || '';

    const profileAlias = (probe && probe.profile_alias) ? String(probe.profile_alias).trim() : '';
    const profileId = (probe && probe.profile_id) ? String(probe.profile_id).trim() : '';
    const pinBadgeText = (profileAlias && profileId && profileAlias !== profileId)
      ? `已锁定：${profileAlias} (${profileId})`
      : (profileAlias ? `已锁定：${profileAlias}` : (profileId ? `已锁定：${profileId}` : ''));
    const pinPill = document.getElementById('subagent-pin-pill');
    if (pinPill) {
      if (pinBadgeText) {
        pinPill.textContent = pinBadgeText;
        pinPill.hidden = false;
      } else {
        pinPill.textContent = '';
        pinPill.hidden = true;
      }
    }

    // 1. Target ChatGPT.app live channel (calm consumer Chinese, zero AX jargon)
    let chVal = '离线快照';
    let chTone = 'neutral';
    let chDetail = '连接本地服务后将实时显示通道状态';
    if (health) {
      if (health.app_running === false) {
        chVal = '等待 ChatGPT.app 启动';
        chTone = 'neutral';
        chDetail = pinBadgeText ? `${pinBadgeText} · 派发任务时自动启动本机客户端` : '派发任务时将自动在后台启动本机客户端';
      } else if (bCode === 'accessibility_required') {
        chVal = '等待辅助功能授权';
        chTone = 'error';
        chDetail = pinBadgeText ? `${pinBadgeText} · 授权完成后即可自动接通` : '授权完成后即可自动接通实时调度通道';
      } else if (health.web_area_reached && !isStandbyBlocker(bCode)) {
        const modeLabel = health.mode === 'dot' ? 'Dot 模式' : (health.mode === 'chatgpt' ? 'ChatGPT 模式' : '已连接');
        chVal = '已连接 · 实时通道就绪';
        chTone = 'ready';
        const parts = [modeLabel];
        if (pinBadgeText) parts.push(pinBadgeText);
        if (health.window_title) parts.push(`窗口 ${health.window_title}`);
        if (health.active_model) parts.push(`当前模型 ${health.active_model}`);
        chDetail = parts.join(' · ');
      } else {
        chVal = '后台待机 · 有任务自动唤醒';
        chTone = 'neutral';
        const parts = [];
        if (pinBadgeText) parts.push(pinBadgeText);
        if (health.window_title) parts.push(`目标窗口 ${health.window_title}`);
        parts.push('收到任务自动展开');
        chDetail = parts.join(' · ');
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

  // MARK: - Inline Chat Subagent Live Card (`ui://dotcrew/card.html`)

  private static let cardTemplate: String = ##"""
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>DotCrew Subagent · 实时状态卡</title>
<link rel="icon" type="image/svg+xml" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'%3E%3Crect width='32' height='32' rx='7' fill='%23151920'/%3E%3Ccircle cx='11.5' cy='16' r='4.2' fill='%238c9bea'/%3E%3Ccircle cx='20.5' cy='16' r='4.2' fill='%2369d99a'/%3E%3C/svg%3E">
<style>
:root {
  color-scheme: light dark;
  --bg-page: var(--color-background-primary, #f4f6f9);
  --bg-surface: var(--color-background-secondary, #ffffff);
  --bg-surface-alt: #eef1f5;
  --bg-surface-hover: #e8edf4;
  --bg-surface-selected: #dfe6f0;
  --ink-primary: var(--color-text-primary, #171a21);
  --ink-body: var(--color-text-secondary, #4b5565);
  --ink-muted: #697487;
  --hairline: var(--color-border-primary, rgba(15, 23, 42, 0.11));
  --border-strong: rgba(15, 23, 42, 0.2);
  --accent: #4169d8;
  --accent-soft: rgba(65, 105, 216, 0.1);
  --accent-hover: rgba(65, 105, 216, 0.17);
  --accent-ink: #2c4fb3;
  --ok-fg: #4169d8;
  --ok-bg: transparent;
  --neutral-tint: rgba(15, 23, 42, 0.055);
  --warn-fg: #8b5207;
  --warn-bg: rgba(217, 119, 6, 0.1);
  --danger-fg: #b4232d;
  --danger-bg: rgba(220, 38, 38, 0.09);
  --danger-cta-bg: #b4232d;
  --danger-cta-ink: #ffffff;
  --focus: #4169d8;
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
    --bg-page: var(--color-background-primary, #0e1117);
    --bg-surface: var(--color-background-secondary, #151920);
    --bg-surface-alt: #1b2029;
    --bg-surface-hover: #222834;
    --bg-surface-selected: #2a3140;
    --ink-primary: var(--color-text-primary, #f0f2f7);
    --ink-body: var(--color-text-secondary, #b9c0cd);
    --ink-muted: #858fa1;
    --hairline: var(--color-border-primary, rgba(225, 232, 255, 0.09));
    --border-strong: rgba(225, 232, 255, 0.17);
    --accent: #8c9bea;
    --accent-soft: rgba(140, 155, 234, 0.14);
    --accent-hover: rgba(140, 155, 234, 0.22);
    --accent-ink: #c7d0f9;
    --ok-fg: #69d99a;
    --ok-bg: transparent;
    --neutral-tint: rgba(225, 232, 255, 0.065);
    --warn-fg: #e8c76b;
    --warn-bg: rgba(251, 191, 36, 0.11);
    --danger-fg: #f19aa5;
    --danger-bg: rgba(248, 113, 113, 0.11);
    --danger-cta-bg: #d95a67;
    --danger-cta-ink: #0e1117;
    --focus: #8c9bea;
  }
}

:root[data-theme="dark"] {
  color-scheme: dark;
  --bg-page: var(--color-background-primary, #0e1117);
  --bg-surface: var(--color-background-secondary, #151920);
  --bg-surface-alt: #1b2029;
  --bg-surface-hover: #222834;
  --bg-surface-selected: #2a3140;
  --ink-primary: var(--color-text-primary, #f0f2f7);
  --ink-body: var(--color-text-secondary, #b9c0cd);
  --ink-muted: #858fa1;
  --hairline: var(--color-border-primary, rgba(225, 232, 255, 0.09));
  --border-strong: rgba(225, 232, 255, 0.17);
  --accent: #8c9bea;
  --accent-soft: rgba(140, 155, 234, 0.14);
  --accent-hover: rgba(140, 155, 234, 0.22);
  --accent-ink: #c7d0f9;
  --ok-fg: #69d99a;
  --ok-bg: transparent;
  --neutral-tint: rgba(225, 232, 255, 0.065);
  --warn-fg: #e8c76b;
  --warn-bg: rgba(251, 191, 36, 0.11);
  --danger-fg: #f19aa5;
  --danger-bg: rgba(248, 113, 113, 0.11);
  --danger-cta-bg: #d95a67;
  --danger-cta-ink: #0e1117;
  --focus: #8c9bea;
}

:root[data-theme="light"] {
  color-scheme: light;
}

*, *::before, *::after {
  box-sizing: border-box;
}

[hidden] {
  display: none !important;
}

.theme-switching,
.theme-switching * {
  transition: none !important;
}

html, body {
  margin: 0;
  padding: 0;
  background: var(--bg-page);
  color: var(--ink-body);
  font-family: var(--font-ui);
  font-size: 13px;
  line-height: 1.5;
  -webkit-font-smoothing: antialiased;
  overflow-x: clip;
}

body {
  padding: 12px;
}

html.in-iframe,
html.in-iframe body {
  background: transparent;
}

html.in-iframe body {
  padding: 2px;
}

.card {
  position: relative;
  width: 100%;
  max-width: 720px;
  margin: 0 auto;
  padding: 0;
  border-radius: 10px;
  border: 1px solid var(--hairline);
  background: var(--bg-surface);
  overflow: hidden;
}

.card-stream-bar {
  position: absolute;
  inset: 0 0 auto;
  height: 2px;
  overflow: hidden;
  background: var(--accent-soft);
  pointer-events: none;
  z-index: 2;
}

.card-stream-bar::after {
  content: "";
  position: absolute;
  inset: 0 auto 0 0;
  width: 34%;
  border-radius: 999px;
  background: var(--accent);
  opacity: 0.72;
  animation: stream-sweep 2.1s ease-in-out infinite;
}

@keyframes stream-sweep {
  from { transform: translateX(-110%); }
  to { transform: translateX(390%); }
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
  padding: 4px 9px;
  min-height: 28px;
  border-radius: 6px;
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
  opacity: 0.45;
  cursor: default;
}

:where(button, a, [tabindex="0"]):focus-visible {
  outline: 2px solid var(--focus);
  outline-offset: 2px;
}

@keyframes pulse-dot {
  0%, 100% { opacity: 1; }
  50% { opacity: 0.35; }
}

@media (prefers-reduced-motion: reduce) {
  *, *::before, *::after {
    transition-duration: 0.01ms !important;
    animation-duration: 0.01ms !important;
    animation-iteration-count: 1 !important;
  }
  .card-stream-bar::after {
    width: 100%;
    transform: none;
    background: var(--accent);
    opacity: 0.45;
  }
  .progress-ring.active::before {
    transform: rotate(45deg);
  }
  .progress-ring.active::after,
  .header-progress.is-active .header-progress-fill::after,
  .step-item.current .step-dot::before {
    display: none;
  }
  .header-progress.is-indeterminate .header-progress-fill {
    width: 42% !important;
    transform: none;
  }
  .dot-matrix.is-active .dot-cell {
    opacity: 0.72;
    transform: none;
  }
}

/* Header */
.card-head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 6px 10px;
  padding: 10px 14px;
  border-bottom: 1px solid var(--hairline);
}

.head-left {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 8px;
  min-width: 0;
  flex: 1 1 200px;
}

.head-right {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px 10px;
  flex: 0 1 auto;
}

.brand-mark {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  min-width: 0;
}

.status-dot {
  width: 8px;
  height: 8px;
  border-radius: 50%;
  flex: 0 0 auto;
  background: var(--ink-muted);
}

.status-dot[data-tone="active"] {
  background: var(--accent);
  animation: pulse-active-dot 1.6s ease-in-out infinite;
}

@keyframes pulse-active-dot {
  0%, 100% { opacity: 1; }
  50% { opacity: 0.45; }
}

.status-dot[data-tone="ready"] { background: var(--ok-fg); }
.status-dot[data-tone="warn"] { background: var(--warn-fg); }
.status-dot[data-tone="error"] { background: var(--danger-fg); }

/* Animated Progress Ring (Bot Studio style, flat solid strokes, zero DOM border) */
.progress-ring {
  position: relative;
  display: inline-block;
  flex: 0 0 auto;
  width: 22px;
  height: 22px;
  border: 0;
  background: transparent;
  border-radius: 50%;
}

.progress-ring.active {
  animation: ring-breathe 1.8s ease-in-out infinite;
}

.progress-ring.active::before {
  content: "";
  position: absolute;
  inset: 0;
  border: 2px solid var(--accent-soft);
  border-top-color: var(--accent);
  border-right-color: var(--accent);
  border-radius: 50%;
  animation: ring-spin 1.15s linear infinite;
}

.progress-ring.active::after {
  content: "";
  position: absolute;
  inset: -3px;
  border: 1.5px solid var(--accent-soft);
  border-radius: 50%;
  animation: ring-halo 1.8s ease-in-out infinite;
  pointer-events: none;
}

.progress-ring.complete::before {
  content: "";
  position: absolute;
  inset: 0;
  border: 2px solid var(--ok-fg);
  border-radius: 50%;
}

.progress-ring.complete::after {
  content: "";
  position: absolute;
  left: 8px;
  top: 4.5px;
  width: 5.5px;
  height: 9.5px;
  border: solid var(--ok-fg);
  border-width: 0 2px 2px 0;
  transform: rotate(45deg);
}

.progress-ring.review::before {
  content: "";
  position: absolute;
  inset: 0;
  border: 2px solid var(--warn-fg);
  background: var(--warn-bg);
  border-radius: 50%;
}

.progress-ring.review::after {
  content: "!";
  position: absolute;
  inset: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  font-size: 12px;
  font-weight: 700;
  line-height: 1;
  color: var(--warn-fg);
}

.progress-ring.error::before {
  content: "";
  position: absolute;
  inset: 0;
  border: 2px solid var(--danger-fg);
  background: var(--danger-bg);
  border-radius: 50%;
}

.progress-ring.error::after {
  content: "×";
  position: absolute;
  inset: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  font-size: 13px;
  font-weight: 700;
  line-height: 1;
  color: var(--danger-fg);
}

@keyframes ring-spin {
  to { transform: rotate(360deg); }
}

@keyframes ring-breathe {
  0%, 100% { opacity: 1; }
  50% { opacity: 0.72; }
}

@keyframes ring-halo {
  0%, 100% { opacity: 0.45; transform: scale(0.94); }
  50% { opacity: 0.9; transform: scale(1.1); }
}

/* Staged Header Progress Bar (flat solid fills) */
.header-progress {
  position: relative;
  height: 3px;
  width: 100%;
  overflow: hidden;
  background: var(--accent-soft);
  pointer-events: none;
}

.header-progress-fill {
  position: relative;
  display: block;
  height: 100%;
  width: 0%;
  border-radius: 0 999px 999px 0;
  background: var(--accent);
  overflow: hidden;
  transition: width 420ms cubic-bezier(0.22, 1, 0.36, 1), background-color 200ms ease;
}

.header-progress.is-active .header-progress-fill::after {
  content: "";
  position: absolute;
  inset: 0 auto 0 0;
  width: 28%;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.28);
  animation: header-shimmer 1.5s ease-in-out infinite;
}

.header-progress.is-indeterminate .header-progress-fill {
  width: 36% !important;
  border-radius: 999px;
  background: var(--accent);
  animation: header-sweep 1.8s ease-in-out infinite;
}

.header-progress.is-complete .header-progress-fill {
  background: var(--ok-fg);
  border-radius: 0;
}

.header-progress.is-warn .header-progress-fill {
  background: var(--warn-fg);
}

.header-progress.is-danger .header-progress-fill {
  background: var(--danger-fg);
  border-radius: 0;
}

@keyframes header-sweep {
  from { transform: translateX(-110%); }
  to { transform: translateX(300%); }
}

@keyframes header-shimmer {
  from { transform: translateX(-120%); }
  to { transform: translateX(420%); }
}

/* 3-Step Horizontal Stepper (flexbox — lines strictly between labels & dots) */
.stepper {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 2px 0 3px;
}

.stepper[hidden] {
  display: none;
}

.step-item {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex: 0 0 auto;
  min-width: 0;
  color: var(--ink-muted);
  font-size: 11px;
  font-weight: 500;
}

.step-item:not(:last-child) {
  flex: 1 1 auto;
}

.step-item:not(:last-child)::after {
  content: "";
  flex: 1 1 14px;
  min-width: 10px;
  height: 1px;
  margin-left: 2px;
  background: var(--border-strong);
}

.step-item.done:not(:last-child)::after {
  background: var(--ok-fg);
  opacity: 0.72;
}

.step-dot {
  position: relative;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 15px;
  height: 15px;
  border: 0;
  border-radius: 50%;
  background: var(--bg-surface-alt);
  flex: 0 0 auto;
}

.step-dot::before {
  content: "";
  position: absolute;
  inset: 0;
  border-radius: 50%;
  border: 1px solid var(--border-strong);
  pointer-events: none;
}

.step-item.done,
.step-item.current {
  color: var(--ink-body);
}

.step-item.current {
  font-weight: 600;
  color: var(--ink-primary);
}

.step-item.done .step-dot {
  background: var(--ok-fg);
}

.step-item.done .step-dot::before {
  display: none;
}

.step-item.done .step-dot::after {
  content: "";
  position: absolute;
  left: 5.5px;
  top: 3px;
  width: 4px;
  height: 7px;
  border: solid var(--bg-surface);
  border-width: 0 1.6px 1.6px 0;
  transform: rotate(45deg);
}

.step-item.current .step-dot {
  background: var(--accent);
}

.step-item.current .step-dot::before {
  inset: -4px;
  border: 1.5px solid var(--accent-soft);
  animation: ring-halo 1.8s ease-in-out infinite;
}

.step-item.is-warn {
  color: var(--warn-fg);
  font-weight: 600;
}

.step-item.is-warn .step-dot {
  background: var(--warn-fg);
}

.step-item.is-warn .step-dot::before {
  display: none;
}

.step-item.is-warn .step-dot::after {
  content: "!";
  font-size: 9.5px;
  font-weight: 800;
  line-height: 1;
  color: var(--bg-surface);
}

.step-item.is-error {
  color: var(--danger-fg);
  font-weight: 600;
}

.step-item.is-error .step-dot {
  background: var(--danger-fg);
}

.step-item.is-error .step-dot::before {
  display: none;
}

.step-item.is-error .step-dot::after {
  content: "×";
  font-size: 11px;
  font-weight: 800;
  line-height: 1;
  color: var(--bg-surface);
}

.step-label {
  flex: 0 1 auto;
  min-width: 0;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

/* Inline 3-dot staggered pulse */
.dot-matrix {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  flex: 0 0 auto;
  vertical-align: middle;
}

.dot-cell {
  width: 4.5px;
  height: 4.5px;
  border-radius: 50%;
  background: var(--accent);
  opacity: 0.35;
}

.dot-matrix.is-active .dot-cell {
  animation: dot-matrix-pulse 1.3s ease-in-out infinite;
}

.dot-matrix.is-active .dot-cell:nth-child(2) {
  animation-delay: 180ms;
}

.dot-matrix.is-active .dot-cell:nth-child(3) {
  animation-delay: 360ms;
}

@keyframes dot-matrix-pulse {
  0%, 100% { opacity: 0.3; transform: scale(0.82); }
  45% { opacity: 1; transform: scale(1.1); }
}

.prog-row {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px 8px;
}

.loading-row {
  display: inline-flex;
  align-items: center;
  gap: 8px;
}

.card-title {
  margin: 0;
  font-size: 13px;
  font-weight: 650;
  line-height: 1.3;
  color: var(--ink-primary);
  letter-spacing: -0.01em;
}

.pill {
  display: inline-flex;
  align-items: center;
  padding: 1px 7px;
  border-radius: 5px;
  font-size: 11px;
  font-weight: 600;
  line-height: 1.5;
  background: var(--neutral-tint);
  color: var(--ink-body);
  max-width: 100%;
  overflow-wrap: anywhere;
}

.pill-quiet {
  padding: 0;
  background: transparent;
  color: var(--ink-muted);
  font-size: 11.5px;
  font-weight: 500;
}

.pill-quiet::before {
  content: "·";
  margin-right: 7px;
  color: var(--border-strong);
}

.pill[data-tone="active"] {
  background: var(--accent-soft);
  color: var(--accent-ink);
}

.pill[data-tone="info"] {
  background: var(--accent-soft);
  color: var(--accent-ink);
}

.pill-quiet[data-tone="info"] {
  background: transparent;
  color: var(--ink-muted);
}

.pill[data-tone="ready"] {
  background: var(--ok-bg);
  color: var(--ok-fg);
  padding-left: 2px;
  padding-right: 2px;
}

.pill[data-tone="warn"] {
  background: var(--warn-bg);
  color: var(--warn-fg);
}

.pill[data-tone="error"] {
  background: var(--danger-bg);
  color: var(--danger-fg);
}

.elapsed-txt {
  font-family: var(--font-mono);
  font-size: 11.5px;
  font-weight: 500;
  color: var(--ink-muted);
}

.theme-btn {
  font-size: 11.5px;
  color: var(--ink-muted);
  padding: 2px 7px;
  min-height: 24px;
}

.theme-btn[hidden] {
  display: none;
}

/* Bot Studio-style Skin Switcher (zero DOM nested borders, flat surfaces) */
.skin-trigger {
  font-size: 11.5px;
  font-weight: 550;
  color: var(--ink-body);
  padding: 2px 7px;
  min-height: 24px;
  border-radius: 5px;
  background: transparent;
}

.skin-trigger:hover:not(:disabled),
.skin-trigger[aria-expanded="true"] {
  background: var(--accent-soft);
  color: var(--accent-ink);
}

.skin-menu {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 6px;
  padding: 8px 14px 10px;
  border-bottom: 1px solid var(--hairline);
  background: var(--bg-surface-alt);
}

.skin-menu[hidden] {
  display: none;
}

.skin-option {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  justify-content: flex-start;
  gap: 2px;
  width: 100%;
  padding: 7px 9px;
  min-height: 0;
  border: 0;
  border-radius: 7px;
  box-shadow: none;
  background: var(--bg-surface);
  color: var(--ink-primary);
  text-align: left;
  white-space: normal;
  cursor: pointer;
}

.skin-option:hover:not(:disabled) {
  background: var(--bg-surface-hover);
  color: var(--ink-primary);
}

.skin-option.is-active {
  background: var(--accent-soft);
  color: var(--accent-ink);
}

.skin-option-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  width: 100%;
}

.skin-option-label {
  font-size: 11.5px;
  font-weight: 650;
  line-height: 1.3;
  color: var(--ink-primary);
}

.skin-option.is-active .skin-option-label {
  color: var(--accent-ink);
}

.skin-option-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: transparent;
  flex: 0 0 auto;
}

.skin-option.is-active .skin-option-dot {
  background: var(--accent);
}

.skin-option-desc {
  font-size: 10.5px;
  line-height: 1.32;
  color: var(--ink-muted);
}

.skin-option.is-active .skin-option-desc {
  color: var(--ink-body);
}

/* Skin: kimi (Kimi 极简 — quiet dot, numbered inline steps, airy reading surface) */
:root[data-skin="kimi"] .progress-ring,
:root[data-skin="kimi"] .header-progress,
:root[data-skin="kimi"] .card-stream-bar {
  display: none !important;
}

:root[data-skin="kimi"] .stepper {
  counter-reset: kimi-step;
  gap: 10px;
  padding: 0 0 2px;
}

:root[data-skin="kimi"] .step-item {
  flex: 0 0 auto !important;
  gap: 4px;
  color: var(--ink-muted);
  font-size: 11px;
  font-weight: 450;
}

:root[data-skin="kimi"] .step-item:not(:last-child)::after {
  content: "·";
  flex: 0 0 auto;
  min-width: 0;
  height: auto;
  margin-left: 6px;
  background: transparent;
  color: var(--border-strong);
  font-weight: 700;
}

:root[data-skin="kimi"] .step-dot {
  display: none;
}

:root[data-skin="kimi"] .step-item::before {
  counter-increment: kimi-step;
  content: "0" counter(kimi-step);
  font-family: var(--font-mono);
  font-size: 10.5px;
  font-weight: 600;
  color: var(--ink-muted);
}

:root[data-skin="kimi"] .step-item.done,
:root[data-skin="kimi"] .step-item.done::before {
  color: var(--ok-fg);
}

:root[data-skin="kimi"] .step-item.current,
:root[data-skin="kimi"] .step-item.current::before {
  color: var(--accent-ink);
  font-weight: 650;
}

:root[data-skin="kimi"] .step-item.is-warn,
:root[data-skin="kimi"] .step-item.is-warn::before {
  color: var(--warn-fg);
}

:root[data-skin="kimi"] .step-item.is-error,
:root[data-skin="kimi"] .step-item.is-error::before {
  color: var(--danger-fg);
}

:root[data-skin="kimi"] .answer-box {
  background: transparent;
  border-radius: 0;
  border-top: 1px solid var(--hairline);
  padding: 9px 2px 2px;
}

/* Skin: rail (紧凑胶囊 — ultra-compact low-height bar for dense chats) */
:root[data-skin="rail"] .card {
  border-radius: 10px;
}

:root[data-skin="rail"] .progress-ring,
:root[data-skin="rail"] .stepper,
:root[data-skin="rail"] .meta-strip,
:root[data-skin="rail"] .card-stream-bar {
  display: none !important;
}

:root[data-skin="rail"] .card-head {
  padding: 6px 12px;
  gap: 4px 8px;
}

:root[data-skin="rail"] .header-progress {
  height: 2px;
}

:root[data-skin="rail"] .card-inner {
  padding: 6px 12px;
  gap: 5px;
}

:root[data-skin="rail"] .strip[data-tone="active"] {
  font-size: 11.5px;
  padding: 0 0 0 7px;
}

:root[data-skin="rail"] .answer-box {
  padding: 6px 10px;
  border-radius: 6px;
}

:root[data-skin="rail"] .answer-head {
  margin-bottom: 3px;
}

:root[data-skin="rail"] .answer-pre {
  font-size: 12.5px;
  line-height: 1.44;
}

:root[data-skin="rail"] .answer-pre[data-collapsed="true"] {
  -webkit-line-clamp: 2;
}

:root[data-skin="rail"] .action-bar {
  padding: 5px 12px 6px;
}

:root[data-skin="rail"] .action-bar button {
  min-height: 24px;
  padding: 2px 8px;
  font-size: 11.5px;
}

/* Skin: terminal (极客终端 — sharp radius, monospace telemetry ruler) */
:root[data-skin="terminal"] .card {
  border-radius: 5px;
  font-family: var(--font-mono);
}

:root[data-skin="terminal"] .card-title,
:root[data-skin="terminal"] .pill,
:root[data-skin="terminal"] .meta-strip,
:root[data-skin="terminal"] .strip,
:root[data-skin="terminal"] .stepper,
:root[data-skin="terminal"] .action-bar button,
:root[data-skin="terminal"] .skin-trigger,
:root[data-skin="terminal"] .skin-option-label,
:root[data-skin="terminal"] .answer-label,
:root[data-skin="terminal"] .copy-btn,
:root[data-skin="terminal"] .mini-btn,
:root[data-skin="terminal"] .health-k,
:root[data-skin="terminal"] .health-v {
  font-family: var(--font-mono);
}

:root[data-skin="terminal"] .card-title {
  font-size: 12px;
  letter-spacing: 0.02em;
}

:root[data-skin="terminal"] .pill,
:root[data-skin="terminal"] .strip,
:root[data-skin="terminal"] .answer-box,
:root[data-skin="terminal"] .answer-empty,
:root[data-skin="terminal"] .banner,
:root[data-skin="terminal"] .health-grid,
:root[data-skin="terminal"] .skin-option,
:root[data-skin="terminal"] button {
  border-radius: 3px;
}

:root[data-skin="terminal"] .header-progress-fill,
:root[data-skin="terminal"] .header-progress.is-active .header-progress-fill::after,
:root[data-skin="terminal"] .header-progress.is-indeterminate .header-progress-fill {
  border-radius: 0;
}

:root[data-skin="terminal"] .stepper {
  counter-reset: term-step;
  gap: 6px;
}

:root[data-skin="terminal"] .step-dot {
  display: none;
}

:root[data-skin="terminal"] .step-item::before {
  counter-increment: term-step;
  content: "[" counter(term-step) "]";
  font-size: 10.5px;
  font-weight: 600;
  color: var(--ink-muted);
}

:root[data-skin="terminal"] .step-item.done::before {
  content: "[✓]";
  color: var(--ok-fg);
}

:root[data-skin="terminal"] .step-item.current::before {
  content: "[>]";
  color: var(--accent);
}

:root[data-skin="terminal"] .step-item.is-warn::before {
  content: "[!]";
  color: var(--warn-fg);
}

:root[data-skin="terminal"] .step-item.is-error::before {
  content: "[×]";
  color: var(--danger-fg);
}

/* Inner body container */
.card-inner {
  padding: 10px 14px 12px;
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.card-inner:empty {
  display: none;
}

/* Meta strip */
.meta-strip {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 3px 12px;
  font-size: 11.5px;
  color: var(--ink-muted);
}

.meta-strip[hidden] {
  display: none;
}

.meta-item {
  min-width: 0;
  overflow-wrap: anywhere;
}

.meta-mono {
  font-family: var(--font-mono);
  font-size: 11px;
  color: var(--ink-body);
}

.meta-id-btn {
  display: inline-flex;
  align-items: center;
  min-height: 20px;
  padding: 1px 5px;
  border: 0;
  border-radius: 4px;
  box-shadow: none;
  background: transparent;
  color: var(--ink-body);
  font-family: var(--font-mono);
  font-size: 11px;
  line-height: 1.4;
  cursor: pointer;
}

.meta-id-btn:hover:not(:disabled) {
  background: var(--bg-surface-hover);
  color: var(--ink-primary);
}

.meta-id-btn[data-copied] {
  background: var(--accent-soft);
  color: var(--accent-ink);
}

.meta-id-btn[data-failed] {
  background: var(--danger-bg);
  color: var(--danger-fg);
}

.sr-only {
  position: absolute !important;
  width: 1px !important;
  height: 1px !important;
  padding: 0 !important;
  margin: -1px !important;
  overflow: hidden !important;
  clip-path: inset(50%) !important;
  white-space: nowrap !important;
  border: 0 !important;
}

/* Progress & notice strips */
.strip {
  padding: 7px 10px;
  border-radius: 7px;
  font-size: 12px;
  line-height: 1.48;
  background: var(--bg-surface-alt);
  color: var(--ink-body);
  overflow-wrap: anywhere;
}

.strip[data-tone="active"] {
  padding: 1px 0 1px 9px;
  border-radius: 0;
  border-left: 2px solid var(--border-strong);
  background: transparent;
  color: var(--ink-muted);
}

.strip[data-tone="warn"] {
  background: var(--warn-bg);
  color: var(--warn-fg);
}

.strip[data-tone="error"] {
  background: var(--danger-bg);
  color: var(--danger-fg);
}

.strip[data-tone="info"] {
  background: var(--accent-soft);
  color: var(--accent-ink);
}

.strip[hidden] {
  display: none;
}

/* Answer / preview region */
.answer-box {
  padding: 10px 12px;
  border-radius: 8px;
  background: var(--bg-surface-alt);
}

.answer-box[hidden] {
  display: none;
}

.answer-head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 4px 8px;
  margin-bottom: 6px;
}

.answer-label {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--ink-muted);
}

.answer-tools {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 6px;
}

.mini-btn {
  font-size: 11.5px;
  font-weight: 500;
  color: var(--ink-body);
  padding: 2px 8px;
  min-height: 24px;
  background: transparent;
}

.mini-btn:hover:not(:disabled) {
  background: var(--bg-surface-hover);
  color: var(--ink-primary);
}

.copy-wrap {
  display: inline-flex;
  align-items: center;
  gap: 5px;
}

.copy-btn {
  font-size: 11.5px;
  font-weight: 550;
  color: var(--ink-primary);
  background: var(--bg-surface-hover);
  padding: 2px 8px;
  min-height: 24px;
  min-width: 68px;
}

.copy-btn:hover:not(:disabled) {
  background: var(--bg-surface-selected);
}

.copy-btn[data-copied] {
  background: var(--accent-soft);
  color: var(--accent-ink);
}

.copy-btn[data-failed] {
  background: var(--danger-bg);
  color: var(--danger-fg);
}

.sync-hint {
  font-size: 11.5px;
  color: var(--ink-muted);
  margin-left: 4px;
  white-space: nowrap;
}

.sync-hint[hidden] {
  display: none;
}

.answer-pre {
  margin: 0;
  font-family: var(--font-ui);
  font-size: 13px;
  line-height: 1.58;
  color: var(--ink-primary);
  white-space: pre-wrap;
  overflow-wrap: anywhere;
  word-break: break-word;
  user-select: text;
}

.answer-pre[data-collapsed="true"] {
  display: -webkit-box;
  -webkit-line-clamp: 5;
  -webkit-box-orient: vertical;
  overflow: hidden;
}

.answer-empty {
  padding: 10px 12px;
  border-radius: 8px;
  background: var(--bg-surface-alt);
  font-size: 12.5px;
  color: var(--ink-muted);
  overflow-wrap: anywhere;
}

.answer-empty[hidden] {
  display: none;
}

/* Generated Images Gallery (flat borderless surfaces, 4-skin aware) */
.img-gallery {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.img-item {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding: 8px 10px;
  border-radius: 8px;
  background: var(--bg-surface-alt);
}

.img-thumb {
  display: block;
  width: 100%;
  max-height: 160px;
  border: 0;
  border-radius: 6px;
  object-fit: cover;
  background: var(--bg-surface-hover);
}

.img-meta-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 4px 8px;
}

.img-meta-text {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 2px 6px;
  min-width: 0;
  font-size: 11.5px;
  color: var(--ink-muted);
  overflow-wrap: anywhere;
}

.img-meta-name {
  font-family: var(--font-mono);
  font-size: 11.5px;
  font-weight: 550;
  color: var(--ink-primary);
}

:root[data-skin="rail"] .img-item {
  flex-direction: row;
  align-items: center;
  gap: 8px;
  padding: 5px 8px;
  border-radius: 6px;
}

:root[data-skin="rail"] .img-thumb {
  width: 44px;
  height: 44px;
  max-height: 44px;
  flex: 0 0 auto;
  border-radius: 4px;
}

:root[data-skin="rail"] .img-meta-row {
  flex: 1 1 auto;
  min-width: 0;
}

:root[data-skin="terminal"] .img-item,
:root[data-skin="terminal"] .img-thumb {
  border-radius: 3px;
}

:root[data-skin="kimi"] .img-item {
  background: transparent;
  border-top: 1px solid var(--hairline);
  border-radius: 0;
  padding: 8px 2px 2px;
}

/* Compact Health Strip / Usage / List Views */
.health-grid {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  border-radius: 8px;
  background: var(--bg-surface-alt);
  overflow: hidden;
}

.health-cell {
  padding: 8px 11px;
  min-width: 0;
  border-right: 1px solid var(--hairline);
}

.health-cell:last-child {
  border-right: 0;
}

.health-k {
  margin: 0 0 2px;
  font-size: 11px;
  font-weight: 550;
  color: var(--ink-muted);
}

.health-v {
  margin: 0;
  font-size: 12px;
  font-weight: 650;
  line-height: 1.35;
  color: var(--ink-primary);
  overflow-wrap: anywhere;
}

.health-v[data-tone="ready"] { color: var(--ink-primary); }
.health-v[data-tone="active"] { color: var(--ink-primary); }
.health-v[data-tone="warn"] { color: var(--warn-fg); }
.health-v[data-tone="error"] { color: var(--danger-fg); }

.health-d {
  margin: 2px 0 0;
  font-size: 11px;
  line-height: 1.35;
  color: var(--ink-muted);
  overflow-wrap: anywhere;
}

.model-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

.model-item {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 9px;
  border-radius: 6px;
  background: var(--bg-surface-alt);
  font-size: 12px;
  color: var(--ink-primary);
}

.model-item[data-state="available"] {
  color: var(--ok-fg);
}

.model-item[data-state="locked"] {
  background: var(--warn-bg);
  color: var(--warn-fg);
}

.job-mini-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.job-mini-btn {
  width: 100%;
  justify-content: space-between;
  text-align: left;
  padding: 7px 10px;
  border-radius: 7px;
  background: var(--bg-surface-alt);
  white-space: normal;
  flex-wrap: wrap;
  gap: 4px 8px;
}

.job-mini-btn:hover:not(:disabled) {
  background: var(--bg-surface-hover);
}

.job-mini-main {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  min-width: 0;
}

.job-mini-sub {
  font-size: 11.5px;
  color: var(--ink-muted);
  overflow-wrap: anywhere;
}

/* Action bar */
.action-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 6px 8px;
  padding: 8px 14px 10px;
  border-top: 1px solid var(--hairline);
}

.action-group {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 6px;
}

.btn-flat {
  font-size: 12px;
  font-weight: 500;
  color: var(--ink-body);
  padding: 4px 9px;
  min-height: 28px;
}

.btn-recover {
  font-size: 12px;
  font-weight: 550;
  color: var(--ink-body);
  background: var(--bg-surface-alt);
  padding: 4px 9px;
  min-height: 28px;
}

.btn-recover:hover:not(:disabled) {
  background: var(--bg-surface-hover);
  color: var(--ink-primary);
}

.btn-cancel {
  font-size: 12px;
  font-weight: 500;
  color: var(--danger-fg);
  padding: 4px 9px;
  min-height: 28px;
}

.btn-cancel:hover:not(:disabled) {
  background: var(--danger-bg);
  color: var(--danger-fg);
}

.btn-confirm-danger {
  font-size: 12px;
  font-weight: 600;
  background: var(--danger-cta-bg);
  color: var(--danger-cta-ink);
  padding: 4px 10px;
  min-height: 28px;
}

.btn-confirm-danger:hover:not(:disabled) {
  opacity: 0.9;
  background: var(--danger-cta-bg);
  color: var(--danger-cta-ink);
}

.btn-primary {
  font-size: 12px;
  font-weight: 600;
  background: var(--accent-soft);
  color: var(--accent-ink);
  padding: 4px 11px;
  min-height: 28px;
}

.btn-primary:hover:not(:disabled) {
  background: var(--accent-hover);
  color: var(--ink-primary);
}

.banner {
  padding: 6px 10px;
  border-radius: 7px;
  background: var(--accent-soft);
  color: var(--ink-body);
  font-size: 12px;
  overflow-wrap: anywhere;
}

.banner[data-tone="error"] {
  background: var(--danger-bg);
  color: var(--danger-fg);
}

.banner[data-tone="warn"] {
  background: var(--warn-bg);
  color: var(--warn-fg);
}

.banner[hidden] {
  display: none;
}

@media (max-width: 620px) {
  .health-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
  .health-cell:nth-child(2n) {
    border-right: 0;
  }
  .health-cell:nth-child(1),
  .health-cell:nth-child(2) {
    border-bottom: 1px solid var(--hairline);
  }
}

@media (max-width: 460px) {
  .skin-menu {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

@media (max-width: 380px) {
  .skin-prefix {
    display: none;
  }
  .skin-menu {
    padding: 7px 10px 8px;
  }
  body {
    padding: 8px;
  }
  .card-head {
    padding: 9px 11px;
  }
  .card-inner {
    padding: 9px 11px 10px;
  }
  .action-bar {
    padding: 8px 11px 9px;
  }
  .pill-quiet::before {
    margin-right: 5px;
  }
  .stepper {
    gap: 5px;
  }
  .step-item {
    gap: 4px;
    font-size: 10.5px;
  }
  .step-item:not(:last-child)::after {
    min-width: 6px;
    margin-left: 1px;
  }
  .step-dot {
    width: 14px;
    height: 14px;
  }
  .step-item.done .step-dot::after {
    left: 5px;
    top: 2.5px;
    width: 3.5px;
    height: 6.5px;
  }
  .health-grid {
    grid-template-columns: 1fr;
  }
  .health-cell {
    border-right: 0;
    border-bottom: 1px solid var(--hairline);
  }
  .health-cell:last-child {
    border-bottom: 0;
  }
}

@media (pointer: coarse) {
  button {
    min-height: 36px;
  }
}

@media (forced-colors: active) {
  .card {
    border-color: CanvasText;
  }
  .status-dot,
  .progress-ring,
  .header-progress,
  .step-dot,
  .dot-cell {
    forced-color-adjust: none;
  }
  .card-stream-bar {
    display: none;
  }
  :where(button, a, [tabindex="0"]):focus-visible {
    outline: 2px solid Highlight;
  }
}
</style>
</head>
<body>
<main class="card" id="card-root">
  <div class="card-stream-bar" id="card-stream-bar" hidden aria-hidden="true"></div>
  <header class="card-head">
    <div class="head-left">
      <span class="brand-mark">
        <span class="status-dot" id="card-dot" data-tone="neutral" aria-hidden="true"></span>
        <span class="progress-ring" id="card-ring" hidden aria-hidden="true"></span>
        <h1 class="card-title" id="card-title">DotCrew Subagent</h1>
      </span>
      <span class="pill pill-quiet" id="card-mode-pill" hidden></span>
      <span class="pill pill-quiet" id="card-pin-pill" data-tone="info" hidden></span>
      <span class="pill" id="card-downgrade-pill" data-tone="warn" hidden>MODEL_DOWNGRADED</span>
    </div>
    <div class="head-right tabular">
      <span class="pill" id="card-state-pill">准备中</span>
      <span class="elapsed-txt" id="card-elapsed" hidden></span>
      <button type="button" class="skin-trigger" id="btn-card-skin" aria-haspopup="menu" aria-expanded="false" aria-controls="card-skin-menu" aria-label="切换卡片皮肤"><span class="skin-prefix">皮肤 · </span>Studio</button>
      <button type="button" class="theme-btn" id="btn-card-theme" aria-label="切换浅色或深色主题">深色</button>
    </div>
  </header>
  <div class="skin-menu" id="card-skin-menu" role="menu" aria-label="选择卡片皮肤" hidden>
    <button type="button" class="skin-option is-active" role="menuitemradio" data-skin-option="studio" aria-checked="true">
      <span class="skin-option-head"><span class="skin-option-label">Studio 经典</span><span class="skin-option-dot" aria-hidden="true"></span></span>
      <span class="skin-option-desc">进度环与三步阶段</span>
    </button>
    <button type="button" class="skin-option" role="menuitemradio" data-skin-option="kimi" aria-checked="false">
      <span class="skin-option-head"><span class="skin-option-label">Kimi 极简</span><span class="skin-option-dot" aria-hidden="true"></span></span>
      <span class="skin-option-desc">编号进度与静谧阅读</span>
    </button>
    <button type="button" class="skin-option" role="menuitemradio" data-skin-option="rail" aria-checked="false">
      <span class="skin-option-head"><span class="skin-option-label">紧凑胶囊</span><span class="skin-option-dot" aria-hidden="true"></span></span>
      <span class="skin-option-desc">低高度条状，适合密集对话</span>
    </button>
    <button type="button" class="skin-option" role="menuitemradio" data-skin-option="terminal" aria-checked="false">
      <span class="skin-option-head"><span class="skin-option-label">极客终端</span><span class="skin-option-dot" aria-hidden="true"></span></span>
      <span class="skin-option-desc">等宽遥测标尺与锐利圆角</span>
    </button>
  </div>
  <div class="header-progress" id="card-header-progress" hidden aria-hidden="true">
    <span class="header-progress-fill" id="card-header-progress-fill"></span>
  </div>

  <div class="card-inner">
    <div class="stepper" id="card-stepper" hidden role="list" aria-label="执行阶段"></div>
    <div class="meta-strip tabular" id="card-meta" hidden></div>
    <div class="strip" id="card-progress" hidden></div>
    <div class="strip" id="card-notice" hidden></div>
    <div id="card-body"></div>
    <div class="banner" id="card-banner" role="status" aria-live="polite" hidden></div>
  </div>

  <div class="action-bar" id="card-actions" role="toolbar" aria-label="任务操作">
    <div class="action-group" id="card-actions-left"></div>
    <div class="action-group" id="card-actions-right">
      <button type="button" class="btn-primary" id="btn-card-open-panel">打开总控台</button>
    </div>
  </div>
  <span class="sr-only" id="card-copy-tip" role="status" aria-live="polite"></span>
</main>

<script id="dotcrew-card-bootstrap">
/*__DOTCREW_CARD_BOOTSTRAP__*/
</script>
<script>
(() => {
  'use strict';

  const APP_VERSION = window.__DOTCREW_VERSION__ || '0.2.4';
  const INITIAL_SKIN = "/*__DOTCREW_CARD_INITIAL_SKIN__*/";
  const VALID_SKINS = ['studio', 'kimi', 'rail', 'terminal'];
  const SKIN_SHORT_LABELS = {
    studio: 'Studio',
    kimi: 'Kimi',
    rail: '胶囊',
    terminal: '终端'
  };
  const POLL_INTERVAL_MS = 1200;
  const COLLAPSE_CHAR_THRESHOLD = 260;
  const COLLAPSE_LINE_THRESHOLD = 6;

  const isIframe = (() => {
    try { return window.parent && window.parent !== window; } catch { return false; }
  })();
  if (isIframe) document.documentElement.classList.add('in-iframe');
  const isWebAPI = Boolean(window.__DOTCREW_WEB_API__) && !isIframe;

  const STATE_LABELS = {
    queued: '排队中',
    starting: '准备中',
    sending: '发送中',
    running: '执行中',
    done: '已完成',
    unconfirmed: '待核实',
    canceled: '已取消',
    error: '执行异常'
  };

  const WAIT_REASON_LABELS = {
    draft_present: 'ChatGPT.app 输入框有未发送草稿，等待处理',
    busy_or_draft: 'ChatGPT.app 当前有草稿或正在生成，等待空闲',
    chatgpt_window_minimized: '窗口当前最小化，后台自动唤醒中…',
    ax_tree_not_materialized: '正在唤醒 ChatGPT.app 窗口内容…',
    window_not_found: '等待 ChatGPT.app 主窗口就绪…',
    no_chatgpt_window: '等待 ChatGPT.app 主窗口就绪…',
    accessibility_required: '需要授予 macOS 辅助功能权限',
    quota_exhausted: '当前模型额度已达上限',
    model_locked: '目标模型已锁定',
    paused: 'DotCrew 派单当前已暂停',
    user_interacting: '检测到正在手动操作 ChatGPT.app，稍候自动继续'
  };

  const state = {
    kind: 'loading', // loading | job | health | usage | list | error
    job: null,
    health: null,
    usage: null,
    list: null,
    errorInfo: null,
    loadingHint: '正在连接本机 DotCrew Subagent…',
    answerExpanded: false,
    answerJobId: null,
    pendingCancel: false,
    busyAction: false,
    busyOp: null, // 'refresh' | 'recover' | null
    lastSyncedLabel: '',
    pollInFlight: false,
    pollTimer: null,
    elapsedTimer: null,
    baseElapsedSec: 0,
    baseElapsedAtMs: 0,
    hostConnected: false,
    hostDrivenTheme: false,
    themeOverride: null,
    skin: 'studio',
    skinLockedByUser: false,
    skinMenuOpen: false,
    sizeQueued: false
  };

  function isActiveState(s) {
    return s === 'queued' || s === 'starting' || s === 'sending' || s === 'running';
  }

  function stateTone(s) {
    if (s === 'done') return 'ready';
    if (s === 'running' || s === 'starting' || s === 'sending') return 'active';
    if (s === 'unconfirmed') return 'warn';
    if (s === 'error') return 'error';
    return 'neutral';
  }

  function formatElapsed(sec) {
    const n = Math.max(0, Math.floor(Number(sec) || 0));
    if (n < 60) return `${n}s`;
    const m = Math.floor(n / 60);
    const rem = n % 60;
    if (m < 60) return `${m}m ${String(rem).padStart(2, '0')}s`;
    const h = Math.floor(m / 60);
    return `${h}h ${m % 60}m`;
  }

  function formatShortJobId(rawId) {
    const full = String(rawId || '').trim();
    if (!full) return '';
    const cleaned = full.replace(/[-_]+$/g, '');
    if (cleaned.length <= 12) return cleaned;
    const head = cleaned.slice(0, 6).replace(/[-_]+$/g, '');
    const tail = cleaned.slice(-4).replace(/^[-_]+/g, '');
    if (!head || !tail) return cleaned.slice(0, 8).replace(/[-_]+$/g, '');
    return `${head}…${tail}`;
  }

  function formatSyncTime(d) {
    const dt = d instanceof Date ? d : new Date();
    const hh = String(dt.getHours()).padStart(2, '0');
    const mm = String(dt.getMinutes()).padStart(2, '0');
    return `已同步 ${hh}:${mm}`;
  }

  function extractBasename(p) {
    const raw = String(p || '').trim();
    if (!raw) return '';
    const trimmed = raw.replace(/[\\/]+$/, '');
    const parts = trimmed.split(/[\\/]/).filter(Boolean);
    return parts.length ? parts[parts.length - 1] : raw;
  }

  function extractAttachmentsInfo(job) {
    if (!job || typeof job !== 'object') return null;
    const rawList = Array.isArray(job.attachment_filenames) && job.attachment_filenames.length
      ? job.attachment_filenames
      : (Array.isArray(job.attachments) && job.attachments.length
        ? job.attachments
        : (job.request && Array.isArray(job.request.attachments) && job.request.attachments.length
          ? job.request.attachments
          : []));
    const names = rawList.map((item) => {
      if (typeof item === 'string') {
        const s = item.trim();
        if (!s) return '';
        const parts = s.split(/[\\/]/);
        return parts[parts.length - 1] || s;
      }
      if (item && typeof item === 'object') {
        if (typeof item.filename === 'string' && item.filename.trim()) return item.filename.trim();
        if (typeof item.path === 'string' && item.path.trim()) {
          const parts = item.path.trim().split(/[\\/]/);
          return parts[parts.length - 1] || item.path.trim();
        }
      }
      return '';
    }).filter(Boolean);
    const count = Math.max(names.length, Number(job.attachment_count) || 0);
    if (count <= 0) return null;
    return { count, names };
  }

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

  // --- Theme & Host Style Variables ---
  const darkMQ = window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)') : null;

  function systemTheme() {
    return darkMQ && darkMQ.matches ? 'dark' : 'light';
  }

  function effectiveTheme() {
    return state.themeOverride || systemTheme();
  }

  function applyTheme(theme) {
    document.documentElement.classList.add('theme-switching');
    const meta = document.querySelector('meta[name="color-scheme"]');
    if (theme === 'dark' || theme === 'light') {
      document.documentElement.setAttribute('data-theme', theme);
      if (meta) meta.setAttribute('content', theme);
    } else {
      document.documentElement.removeAttribute('data-theme');
      if (meta) meta.setAttribute('content', 'light dark');
    }
    void document.documentElement.offsetHeight;
    document.documentElement.classList.remove('theme-switching');
    const btn = document.getElementById('btn-card-theme');
    if (btn) {
      const cur = effectiveTheme();
      btn.textContent = cur === 'dark' ? '浅色' : '深色';
      btn.setAttribute('aria-label', cur === 'dark' ? '切换到浅色主题' : '切换到深色主题');
    }
  }

  const ALLOWED_HOST_VARS = [
    '--color-background-primary',
    '--color-background-secondary',
    '--color-text-primary',
    '--color-text-secondary',
    '--color-border-primary',
    '--font-sans'
  ];

  function applyHostStyleVariables(vars) {
    if (!vars || typeof vars !== 'object') return;
    for (const key of ALLOWED_HOST_VARS) {
      const val = vars[key];
      if (typeof val === 'string' && val.trim()) {
        document.documentElement.style.setProperty(key, val.trim());
      }
    }
  }

  if (darkMQ && typeof darkMQ.addEventListener === 'function') {
    darkMQ.addEventListener('change', () => {
      if (!state.themeOverride) applyTheme(null);
    });
  }

  const themeBtn = document.getElementById('btn-card-theme');
  if (themeBtn) {
    themeBtn.addEventListener('click', () => {
      const target = effectiveTheme() === 'dark' ? 'light' : 'dark';
      state.themeOverride = (target === systemTheme()) ? null : target;
      applyTheme(state.themeOverride);
    });
  }

  // --- Bot Studio-style 4-Skin Switcher ---
  function normalizeSkin(raw) {
    const k = String(raw || '').trim().toLowerCase();
    return VALID_SKINS.includes(k) ? k : 'studio';
  }

  function readStoredSkin() {
    try {
      const v = window.localStorage.getItem('dotcrew.card.skin');
      return VALID_SKINS.includes(v) ? v : null;
    } catch {
      return null;
    }
  }

  function writeStoredSkin(skin) {
    try {
      window.localStorage.setItem('dotcrew.card.skin', skin);
    } catch {}
  }

  function syncSkinUI(skin) {
    const btn = document.getElementById('btn-card-skin');
    if (btn) {
      btn.textContent = '';
      btn.appendChild(el('span', { class: 'skin-prefix', text: '皮肤 · ' }));
      btn.appendChild(document.createTextNode(SKIN_SHORT_LABELS[skin] || 'Studio'));
    }
    const opts = document.querySelectorAll('#card-skin-menu [data-skin-option]');
    opts.forEach((opt) => {
      const active = opt.getAttribute('data-skin-option') === skin;
      opt.classList.toggle('is-active', active);
      opt.setAttribute('aria-checked', active ? 'true' : 'false');
    });
  }

  function persistSkinRemote(skin) {
    if (isIframe && state.hostConnected) {
      callHostRequest('tools/call', {
        name: 'dotcrew_ui_action',
        arguments: { action: 'set_card_skin', skin }
      }).catch(() => {});
      return;
    }
    if (isWebAPI) {
      fetch('/api/action', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ action: 'set_card_skin', skin })
      }).catch(() => {});
    }
  }

  function applySkin(rawSkin, opts) {
    const skin = normalizeSkin(rawSkin);
    const o = opts || {};
    state.skin = skin;
    document.documentElement.setAttribute('data-skin', skin);
    syncSkinUI(skin);
    if (o.userInitiated) {
      state.skinLockedByUser = true;
      writeStoredSkin(skin);
    }
    if (o.notifyServer) {
      persistSkinRemote(skin);
    }
    if (state.kind !== 'loading' || document.getElementById('card-ring')) {
      const dot = document.getElementById('card-dot');
      const ring = document.getElementById('card-ring');
      if (dot && ring) {
        if (state.kind === 'job' && state.job) {
          applyRingState(dot, ring, computeJobProgress(state.job).ring);
        } else if (state.kind === 'loading') {
          applyRingState(dot, ring, 'active');
        } else if (state.kind === 'error') {
          applyRingState(dot, ring, 'error');
        }
      }
    }
    scheduleReportSize();
  }

  function setSkinMenuOpen(open, restoreFocus) {
    const btn = document.getElementById('btn-card-skin');
    const menu = document.getElementById('card-skin-menu');
    if (!btn || !menu) return;
    state.skinMenuOpen = Boolean(open);
    menu.hidden = !state.skinMenuOpen;
    btn.setAttribute('aria-expanded', state.skinMenuOpen ? 'true' : 'false');
    if (restoreFocus) btn.focus();
    scheduleReportSize();
  }

  const skinBtn = document.getElementById('btn-card-skin');
  const skinMenu = document.getElementById('card-skin-menu');
  if (skinBtn && skinMenu) {
    skinBtn.addEventListener('click', (e) => {
      e.stopPropagation();
      setSkinMenuOpen(!state.skinMenuOpen, false);
      if (state.skinMenuOpen) {
        const activeOpt = skinMenu.querySelector(`[data-skin-option="${state.skin}"]`) || skinMenu.querySelector('[data-skin-option]');
        if (activeOpt) activeOpt.focus();
      }
    });
    skinMenu.addEventListener('click', (e) => {
      e.stopPropagation();
      const opt = e.target && e.target.closest ? e.target.closest('[data-skin-option]') : null;
      if (!opt) return;
      const chosen = opt.getAttribute('data-skin-option');
      applySkin(chosen, { userInitiated: true, notifyServer: true });
      setSkinMenuOpen(false, true);
    });
    skinMenu.addEventListener('keydown', (e) => {
      const items = Array.from(skinMenu.querySelectorAll('[data-skin-option]'));
      const idx = items.indexOf(document.activeElement);
      if (e.key === 'ArrowRight' || e.key === 'ArrowDown') {
        e.preventDefault();
        items[(idx + 1 + items.length) % items.length].focus();
      } else if (e.key === 'ArrowLeft' || e.key === 'ArrowUp') {
        e.preventDefault();
        items[(idx - 1 + items.length) % items.length].focus();
      } else if (e.key === 'Home') {
        e.preventDefault();
        items[0].focus();
      } else if (e.key === 'End') {
        e.preventDefault();
        items[items.length - 1].focus();
      }
    });
    document.addEventListener('click', () => {
      if (state.skinMenuOpen) setSkinMenuOpen(false, false);
    });
  }

  function showBanner(msg, tone) {
    const box = document.getElementById('card-banner');
    if (!box) return;
    if (!msg) {
      box.hidden = true;
      box.textContent = '';
      box.removeAttribute('data-tone');
    } else {
      box.textContent = msg;
      if (tone) box.setAttribute('data-tone', tone);
      else box.removeAttribute('data-tone');
      box.hidden = false;
    }
    scheduleReportSize();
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

  function reportSizeNow() {
    state.sizeQueued = false;
    if (!isIframe || !state.hostConnected) return;
    const h = Math.ceil(document.documentElement.scrollHeight);
    const w = Math.ceil(document.documentElement.clientWidth);
    notifyHost('ui/notifications/size-changed', { width: w, height: h });
  }

  function scheduleReportSize() {
    if (!isIframe || !state.hostConnected || state.sizeQueued) return;
    state.sizeQueued = true;
    requestAnimationFrame(reportSizeNow);
  }

  function applyHostContext(ctx) {
    if (!ctx || typeof ctx !== 'object') return;
    if (ctx.theme === 'dark' || ctx.theme === 'light') {
      state.hostDrivenTheme = true;
      state.themeOverride = ctx.theme;
      applyTheme(ctx.theme);
      if (themeBtn) themeBtn.hidden = true;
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
        if (typeof args.prompt === 'string' && args.prompt.trim()) {
          const p = args.prompt.trim();
          const clipped = p.length > 90 ? p.slice(0, 90) + '…' : p;
          state.loadingHint = `正在派发至本机 ChatGPT.app：“${clipped}”`;
        } else if (typeof args.job_id === 'string' && args.job_id.trim()) {
          state.loadingHint = `正在读取任务 #${args.job_id.trim().slice(0, 8)} 的最新状态…`;
        } else {
          state.loadingHint = '正在读取本机 DotCrew 实时状态…';
        }
        if (state.kind === 'loading') render();
      } else if (msg.method === 'ui/notifications/tool-result') {
        const incoming = extractToolPayload(msg.params);
        if (msg.params && msg.params.isError) {
          state.kind = 'error';
          state.errorInfo = incoming || { error_code: 'tool_error', error_message: '工具执行失败' };
          stopPolling();
          render();
        } else if (incoming) {
          ingestPayload(incoming);
        }
      } else if (msg.method === 'ui/notifications/tool-cancelled') {
        stopPolling();
        showBanner('工具调用已取消。', 'warn');
      }
    });

    callHostRequest('ui/initialize', {
      protocolVersion: '2026-01-26',
      appInfo: { name: 'DotCrew Subagent', version: APP_VERSION },
      appCapabilities: {}
    }).then((res) => {
      state.hostConnected = true;
      if (res && res.hostContext) applyHostContext(res.hostContext);
      notifyHost('ui/notifications/initialized', {});
      scheduleReportSize();
      if (typeof ResizeObserver !== 'undefined') {
        const ro = new ResizeObserver(() => scheduleReportSize());
        ro.observe(document.documentElement);
      }
      syncPolling();
    }).catch(() => {});
  }

  // --- Polling & Elapsed Ticker ---
  function stopPolling() {
    if (state.pollTimer) {
      clearInterval(state.pollTimer);
      state.pollTimer = null;
    }
    if (state.elapsedTimer) {
      clearInterval(state.elapsedTimer);
      state.elapsedTimer = null;
    }
  }

  function currentElapsedSec() {
    if (!state.job) return 0;
    if (!isActiveState(state.job.state)) return state.baseElapsedSec;
    const delta = Math.max(0, Math.floor((Date.now() - state.baseElapsedAtMs) / 1000));
    return state.baseElapsedSec + delta;
  }

  function updateElapsedDisplay() {
    const elNode = document.getElementById('card-elapsed');
    if (!elNode || state.kind !== 'job' || !state.job) return;
    elNode.textContent = formatElapsed(currentElapsedSec());
    elNode.hidden = false;
  }

  async function pollJobStatusOnce(manual) {
    if (state.kind !== 'job' || !state.job || !state.job.job_id) return;
    if (state.pollInFlight || (manual && state.busyOp)) return;
    const jid = state.job.job_id;
    const canLive = (isIframe && state.hostConnected) || isWebAPI;
    if (!canLive) {
      if (manual) {
        state.busyOp = 'refresh';
        render();
        setTimeout(() => {
          state.busyOp = null;
          state.lastSyncedLabel = formatSyncTime(new Date());
          render();
          showBanner('静态预览模式：真实会话中将按 1.2s 自动轮询最新进度。');
        }, 260);
      }
      return;
    }

    state.pollInFlight = true;
    if (manual) {
      state.busyOp = 'refresh';
      render();
    }
    try {
      let data = null;
      if (isIframe && state.hostConnected) {
        const res = await callHostRequest('tools/call', {
          name: 'dotcrew_ui_action',
          arguments: { action: 'job_status', job_id: jid, include_answer: true }
        });
        data = extractToolPayload(res);
        if (res && res.isError) {
          if (manual) showBanner((data && (data.error_message || data.message)) || '刷新状态失败', 'error');
          return;
        }
      } else if (isWebAPI) {
        const resp = await fetch('/api/action', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ action: 'job_status', job_id: jid, include_answer: true })
        });
        data = await resp.json().catch(() => null);
        if (!resp.ok || (data && data.ok === false)) {
          if (manual) showBanner((data && (data.error_message || data.message)) || `刷新失败（HTTP ${resp.status}）`, 'error');
          return;
        }
      }
      if (data) {
        if (manual) state.lastSyncedLabel = formatSyncTime(new Date());
        ingestPayload(data);
        if (manual) showBanner('');
      }
    } catch (err) {
      if (manual) showBanner('状态同步失败：' + (err && err.message ? err.message : '连接中断'), 'error');
    } finally {
      state.pollInFlight = false;
      if (manual) {
        state.busyOp = null;
        render();
      }
    }
  }

  function syncPolling() {
    const activeJob = state.kind === 'job' && state.job && isActiveState(state.job.state);
    if (!activeJob) {
      stopPolling();
      return;
    }

    const canLive = (isIframe && state.hostConnected) || isWebAPI;
    if (canLive && !state.elapsedTimer) {
      state.elapsedTimer = setInterval(() => {
        if (!document.hidden) updateElapsedDisplay();
      }, 1000);
    }

    if (canLive && !state.pollTimer) {
      state.pollTimer = setInterval(() => {
        if (document.hidden || state.busyAction || state.pendingCancel) return;
        pollJobStatusOnce(false);
      }, POLL_INTERVAL_MS);
    }
  }

  // --- Action Dispatcher ---
  async function runServerTool(toolName, args, successMsg) {
    const op = (args && args.action === 'recover_job')
      ? 'recover'
      : ((toolName === 'health_check' || toolName === 'usage_limits' || toolName === 'list_jobs') ? 'refresh' : null);
    if (op && state.busyOp) return;

    if (isIframe && state.hostConnected) {
      state.busyAction = true;
      if (op) { state.busyOp = op; render(); }
      try {
        const res = await callHostRequest('tools/call', { name: toolName, arguments: args || {} });
        const data = extractToolPayload(res);
        if (res && res.isError) {
          showBanner((data && (data.error_message || data.message)) || '操作执行失败', 'error');
        } else {
          if (op) state.lastSyncedLabel = formatSyncTime(new Date());
          if (data && toolName !== 'open_dotcrew_panel') ingestPayload(data);
          if (successMsg && !op) showBanner(successMsg);
          else if (op) showBanner('');
        }
      } catch (err) {
        showBanner('与 DotCrew 服务通信失败：' + (err && err.message ? err.message : '未知错误'), 'error');
      } finally {
        state.busyAction = false;
        if (op) { state.busyOp = null; render(); }
      }
      return;
    }

    if (isWebAPI) {
      if (toolName === 'open_dotcrew_panel') {
        try { window.open('/?mode=subagent', '_blank', 'noopener'); } catch { window.location.href = '/?mode=subagent'; }
        return;
      }
      if (toolName === 'dotcrew_ui_action') {
        state.busyAction = true;
        if (op) { state.busyOp = op; render(); }
        try {
          const resp = await fetch('/api/action', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(args || {})
          });
          const data = await resp.json().catch(() => null);
          if (!resp.ok || (data && data.ok === false)) {
            showBanner((data && (data.error_message || data.message)) || `操作失败（HTTP ${resp.status}）`, 'error');
          } else if (data) {
            if (op) state.lastSyncedLabel = formatSyncTime(new Date());
            ingestPayload(data);
            if (successMsg && !op) showBanner(successMsg);
            else if (op) showBanner('');
          }
        } catch (err) {
          showBanner('无法连接本地 DotCrew Web 服务：' + (err && err.message ? err.message : '未知错误'), 'error');
        } finally {
          state.busyAction = false;
          if (op) { state.busyOp = null; render(); }
        }
        return;
      }
    }

    // Pure static preview feedback
    if (toolName === 'open_dotcrew_panel') {
      showBanner('静态预览模式：在真实会话中将直接打开 DotCrew 总控台（aux_pane）。');
    } else if (args && args.action === 'recover_job') {
      state.busyOp = 'recover';
      render();
      setTimeout(() => {
        state.busyOp = null;
        state.lastSyncedLabel = formatSyncTime(new Date());
        render();
        showBanner('静态预览模式：在真实会话中将执行只读 AX 复核并同步最新正文。');
      }, 260);
    } else if (args && args.action === 'cancel_job') {
      state.pendingCancel = false;
      showBanner('静态预览模式已完成二次确认交互（实际取消需在实时 DotCrew 服务中执行）。');
      render();
    } else if (op === 'refresh') {
      state.busyOp = 'refresh';
      render();
      setTimeout(() => {
        state.busyOp = null;
        state.lastSyncedLabel = formatSyncTime(new Date());
        render();
        showBanner('静态预览模式：已按当前嵌入数据刷新显示。');
      }, 260);
    } else {
      showBanner('静态预览模式：已按当前嵌入数据刷新显示。');
      render();
    }
  }

  // --- Payload Normalization & Routing ---
  function ingestPayload(raw) {
    if (!raw || typeof raw !== 'object') return;
    if (typeof raw.card_skin === 'string' && !state.skinLockedByUser) {
      applySkin(raw.card_skin, { userInitiated: false, notifyServer: false });
    }

    // 1. Wrapper from dotcrew_ui_action (job_status / recover_job / cancel_job)
    if (raw.job && typeof raw.job === 'object' && (raw.job.job_id || raw.job.id)) {
      const mergedJob = Object.assign({}, raw.job);
      if (!mergedJob.job_id && mergedJob.id) mergedJob.job_id = mergedJob.id;
      if (isActiveState(mergedJob.state)) {
        if (!mergedJob.target_profile && raw.target_profile) mergedJob.target_profile = raw.target_profile;
        if (!mergedJob.target_alias && raw.target_alias) mergedJob.target_alias = raw.target_alias;
      }
      if (raw.is_active === false && isActiveState(mergedJob.state)) {
        stopPolling();
      }
      applyJobPayload(mergedJob);
      return;
    }

    // 2. Direct single-job payload (submit / followup / status / result_by_id / recover_answer / cancel_job)
    if (raw.job_id || (raw.id && raw.state && !Array.isArray(raw.jobs))) {
      const normalized = Object.assign({}, raw);
      if (!normalized.job_id && normalized.id) normalized.job_id = normalized.id;
      applyJobPayload(normalized);
      return;
    }

    // 3. list_jobs payload
    if (Array.isArray(raw.jobs)) {
      state.kind = 'list';
      state.list = raw;
      state.pendingCancel = false;
      stopPolling();
      render();
      return;
    }

    // 4. health_check payload
    if (typeof raw.daemon_online === 'boolean' || (raw.probe && typeof raw.ok === 'boolean')) {
      state.kind = 'health';
      state.health = raw;
      state.pendingCancel = false;
      stopPolling();
      render();
      return;
    }

    // 5. usage_limits payload
    if (Array.isArray(raw.models) && typeof raw.exhausted === 'boolean') {
      state.kind = 'usage';
      state.usage = raw;
      state.pendingCancel = false;
      stopPolling();
      render();
      return;
    }

    // 6. Error payload
    if (raw.error_code || raw.error_message) {
      state.kind = 'error';
      state.errorInfo = raw;
      state.pendingCancel = false;
      stopPolling();
      render();
    }
  }

  function applyJobPayload(job) {
    const prevId = state.answerJobId;
    if (prevId !== job.job_id) {
      state.answerJobId = job.job_id;
      state.answerExpanded = false;
      state.pendingCancel = false;
    }
    if (!isActiveState(job.state)) {
      state.pendingCancel = false;
    }
    state.kind = 'job';
    state.job = job;
    state.baseElapsedSec = Number(job.elapsed_s) || 0;
    state.baseElapsedAtMs = Date.now();
    render();
    syncPolling();
  }

  // --- Copy Button Helper (Invoker Commands + click fallback + VoiceOver dedup) ---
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
    const srTip = document.getElementById('card-copy-tip');
    clearTimeout(copyTimers.get(button));
    if (!button.dataset.origLabel) {
      button.dataset.origLabel = button.textContent || '复制';
    }
    const w = button.getBoundingClientRect ? Math.ceil(button.getBoundingClientRect().width) : 0;
    if (w > 0 && !button.style.minWidth) {
      button.style.minWidth = `${w}px`;
    }
    button.removeAttribute('data-copied');
    button.removeAttribute('data-failed');
    if (srTip) srTip.textContent = '';

    let msg = ok ? '已复制' : '复制失败';
    button.textContent = msg;
    button.setAttribute(ok ? 'data-copied' : 'data-failed', '');
    if (srTip) {
      let announce = msg;
      if (announce === lastCopyAnnouncement) announce += '\u00A0';
      lastCopyAnnouncement = announce;
      requestAnimationFrame(() => { srTip.textContent = announce; });
    }
    copyTimers.set(button, setTimeout(() => {
      button.removeAttribute('data-copied');
      button.removeAttribute('data-failed');
      button.textContent = button.dataset.origLabel || '复制';
      button.style.minWidth = '';
      if (srTip) srTip.textContent = '';
    }, 1800));
  }

  async function copyRawText(button, text) {
    const raw = String(text || '');
    if (!raw.trim()) return;
    try {
      if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
        await navigator.clipboard.writeText(raw);
        reportCopy(button, true);
        return;
      }
      throw new Error('clipboard_unavailable');
    } catch {
      const ok = legacyCopy(raw);
      reportCopy(button, ok);
    }
  }

  async function runCopy(button, target) {
    const text = target ? (target.textContent || '') : '';
    return copyRawText(button, text);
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

  // --- Helpers for Mode/Model & Pinned Profile Badges ---
  function formatModeModelBadge(job) {
    const isDevSpace = job.route_lane === 'chatgpt_devspace' || Boolean(job.devspace_project);
    const modeLabel = isDevSpace ? 'ChatGPT · DevSpace' : (job.mode === 'chatgpt' ? 'ChatGPT' : 'Dot');
    const rawModel = job.actual_model || job.requested_model || '';
    const lower = rawModel.toLowerCase();
    if (lower.includes('sol') || lower.includes('instant')) {
      if (isDevSpace) return `${modeLabel} · Sol Instant`;
      return job.mode === 'chatgpt' ? 'Sol Instant' : `${modeLabel} · Sol Instant`;
    }
    if (rawModel) return `${modeLabel} · ${rawModel}`;
    return modeLabel;
  }

  function formatPinnedBadge(alias, profile) {
    const a = alias ? String(alias).trim() : '';
    const p = profile ? String(profile).trim() : '';
    if (a && p && a !== p) return { text: `已锁定：${a}`, title: `已锁定实例：${a} (${p})` };
    if (a) return { text: `已锁定：${a}`, title: `已锁定实例：${a}` };
    if (p) return { text: `已锁定：${p}`, title: `已锁定实例：${p}` };
    return null;
  }

  function createDotMatrix(active) {
    return el('span', { class: active ? 'dot-matrix is-active' : 'dot-matrix', 'aria-hidden': 'true' }, [
      el('span', { class: 'dot-cell' }),
      el('span', { class: 'dot-cell' }),
      el('span', { class: 'dot-cell' })
    ]);
  }

  function applyRingState(dot, ring, mode) {
    if (!ring) return;
    const toneMap = { active: 'active', complete: 'ready', review: 'warn', error: 'error' };
    if (mode && toneMap[mode]) {
      dot.setAttribute('data-tone', toneMap[mode]);
    }
    if (!mode || state.skin === 'kimi' || state.skin === 'rail') {
      ring.hidden = true;
      ring.className = 'progress-ring';
      dot.hidden = false;
      return;
    }
    dot.hidden = true;
    ring.hidden = false;
    ring.className = `progress-ring ${mode}`;
  }

  function applyHeaderProgress(track, fill, mode, pct) {
    if (!track || !fill) return;
    if (!mode) {
      track.hidden = true;
      track.className = 'header-progress';
      fill.style.width = '0%';
      return;
    }
    track.hidden = false;
    track.className = `header-progress ${mode}`;
    if (mode !== 'is-indeterminate') {
      const clamped = Math.max(0, Math.min(100, Number(pct) || 0));
      fill.style.width = `${clamped}%`;
    }
  }

  function computeJobProgress(job) {
    const st = (job && job.state) || 'queued';
    const hasStreaming = Boolean(
      (job && typeof job.partial_answer === 'string' && job.partial_answer.trim().length > 0)
      || ((Number(job && job.bubble_count) || 0) > 0)
    );
    if (st === 'queued') return { mode: 'is-active', pct: 18, ring: 'active' };
    if (st === 'starting') return { mode: 'is-active', pct: 32, ring: 'active' };
    if (st === 'sending') return { mode: 'is-active', pct: 48, ring: 'active' };
    if (st === 'running') return { mode: 'is-active', pct: hasStreaming ? 84 : 66, ring: 'active' };
    if (st === 'done') return { mode: 'is-complete', pct: 100, ring: 'complete' };
    if (st === 'unconfirmed') return { mode: 'is-warn', pct: 88, ring: 'review' };
    if (st === 'error' || st === 'canceled') return { mode: 'is-danger', pct: 100, ring: 'error' };
    return { mode: 'is-active', pct: 18, ring: 'active' };
  }

  function isExpectImageJob(job) {
    return Boolean(job && (job.expect_image || (job.request && job.request.expect_image)));
  }

  function formatByteSize(bytes) {
    const n = Math.max(0, Number(bytes) || 0);
    if (n < 1024) return `${n} B`;
    if (n < 1024 * 1024) return `${(n / 1024).toFixed(n < 10240 ? 1 : 0)} KB`;
    return `${(n / (1024 * 1024)).toFixed(1)} MB`;
  }

  function formatCaptureSource(src) {
    const s = String(src || '').trim().toLowerCase();
    if (s === 'download') return '原生下载';
    if (s === 'window_crop') return '窗口精裁';
    if (s === 'clipboard') return '剪贴板';
    return s;
  }

  function renderStepper(container, job) {
    if (!container) return;
    const st = (job && job.state) || 'queued';
    const expectImg = isExpectImageJob(job);
    const step2Label = (job && job.mode === 'chatgpt')
      ? (expectImg ? '模型生图中' : '模型生成中')
      : (expectImg ? 'Dot 生图中' : 'Dot 生成中');
    let s1 = 'pending', s2 = 'pending', s3 = 'pending', s3Label = '结果就绪';
    if (st === 'queued' || st === 'starting' || st === 'sending') {
      s1 = 'current';
    } else if (st === 'running') {
      s1 = 'done';
      s2 = 'current';
    } else if (st === 'done') {
      s1 = 'done';
      s2 = 'done';
      s3 = 'done';
    } else if (st === 'unconfirmed') {
      s1 = 'done';
      s2 = 'is-warn';
      s3 = 'is-warn';
      s3Label = '待核对';
    } else if (st === 'error') {
      s1 = 'done';
      s2 = 'is-error';
      s3 = 'is-error';
      s3Label = '执行失败';
    } else if (st === 'canceled') {
      s1 = 'done';
      s2 = 'is-error';
      s3 = 'is-error';
      s3Label = '已取消';
    }
    const items = [
      { label: '送达 ChatGPT', cls: s1 },
      { label: step2Label, cls: s2 },
      { label: s3Label, cls: s3 }
    ];
    container.textContent = '';
    items.forEach((it) => {
      container.appendChild(el('div', {
        class: it.cls ? `step-item ${it.cls}` : 'step-item',
        role: 'listitem'
      }, [
        el('span', { class: 'step-dot', 'aria-hidden': 'true' }),
        el('span', { class: 'step-label', text: it.label })
      ]));
    });
    container.hidden = false;
  }

  // --- Main Render ---
  function render() {
    const streamBar = document.getElementById('card-stream-bar');
    const dot = document.getElementById('card-dot');
    const ring = document.getElementById('card-ring');
    const hProg = document.getElementById('card-header-progress');
    const hProgFill = document.getElementById('card-header-progress-fill');
    const stepper = document.getElementById('card-stepper');
    const modePill = document.getElementById('card-mode-pill');
    const pinPill = document.getElementById('card-pin-pill');
    const downPill = document.getElementById('card-downgrade-pill');
    const statePill = document.getElementById('card-state-pill');
    const elapsedEl = document.getElementById('card-elapsed');
    const metaStrip = document.getElementById('card-meta');
    const progStrip = document.getElementById('card-progress');
    const noticeStrip = document.getElementById('card-notice');
    const bodyEl = document.getElementById('card-body');
    const actionsLeft = document.getElementById('card-actions-left');

    if (streamBar) {
      streamBar.hidden = state.kind !== 'loading';
    }

    applyRingState(dot, ring, null);
    applyHeaderProgress(hProg, hProgFill, null, 0);
    if (stepper) {
      stepper.hidden = true;
      stepper.textContent = '';
    }
    modePill.hidden = true;
    pinPill.hidden = true;
    downPill.hidden = true;
    elapsedEl.hidden = true;
    metaStrip.hidden = true;
    metaStrip.textContent = '';
    progStrip.hidden = true;
    progStrip.textContent = '';
    progStrip.removeAttribute('data-tone');
    noticeStrip.hidden = true;
    noticeStrip.textContent = '';
    noticeStrip.removeAttribute('data-tone');
    bodyEl.textContent = '';
    actionsLeft.textContent = '';

    if (state.kind === 'loading') {
      dot.setAttribute('data-tone', 'active');
      applyRingState(dot, ring, 'active');
      applyHeaderProgress(hProg, hProgFill, 'is-indeterminate', 36);
      statePill.textContent = '执行中';
      statePill.setAttribute('data-tone', 'active');
      bodyEl.appendChild(el('div', { class: 'answer-empty' }, [
        el('span', { class: 'loading-row' }, [
          createDotMatrix(true),
          el('span', { text: state.loadingHint })
        ])
      ]));
      scheduleReportSize();
      return;
    }

    if (state.kind === 'error') {
      const err = state.errorInfo || {};
      dot.setAttribute('data-tone', 'error');
      applyRingState(dot, ring, 'error');
      applyHeaderProgress(hProg, hProgFill, 'is-danger', 100);
      statePill.textContent = '调用失败';
      statePill.setAttribute('data-tone', 'error');
      noticeStrip.textContent = err.error_message || err.error_code || '执行失败，请检查本机 DotCrew 服务状态。';
      noticeStrip.setAttribute('data-tone', 'error');
      noticeStrip.hidden = false;
      scheduleReportSize();
      return;
    }

    if (state.kind === 'health') {
      renderHealthCard(state.health, { dot, modePill, pinPill, statePill, bodyEl, actionsLeft });
      scheduleReportSize();
      return;
    }

    if (state.kind === 'usage') {
      renderUsageCard(state.usage, { dot, modePill, statePill, noticeStrip, bodyEl, actionsLeft });
      scheduleReportSize();
      return;
    }

    if (state.kind === 'list') {
      renderListCard(state.list, { dot, modePill, statePill, bodyEl, actionsLeft });
      scheduleReportSize();
      return;
    }

    if (state.kind === 'job' && state.job) {
      const prog = computeJobProgress(state.job);
      applyRingState(dot, ring, prog.ring);
      applyHeaderProgress(hProg, hProgFill, prog.mode, prog.pct);
      renderStepper(stepper, state.job);
      renderJobCard(state.job, {
        dot, modePill, pinPill, downPill, statePill, elapsedEl,
        metaStrip, progStrip, noticeStrip, bodyEl, actionsLeft
      });
    }

    scheduleReportSize();
  }

  function renderJobCard(job, ui) {
    const st = job.state || 'queued';
    const active = isActiveState(st);
    const tone = stateTone(st);
    const bubbles = Number(job.bubble_count) || 0;
    const typing = Boolean(job.typing_indicator_active);

    ui.dot.setAttribute('data-tone', tone);
    ui.statePill.textContent = STATE_LABELS[st] || st;
    ui.statePill.setAttribute('data-tone', tone);

    ui.modePill.textContent = formatModeModelBadge(job);
    ui.modePill.setAttribute('data-tone', job.fallback_used ? 'info' : 'neutral');
    ui.modePill.hidden = false;

    const pin = formatPinnedBadge(job.target_alias, job.target_profile);
    if (pin) {
      ui.pinPill.textContent = pin.text;
      ui.pinPill.setAttribute('title', pin.title);
      ui.pinPill.hidden = false;
    }

    if (job.model_downgraded) {
      ui.downPill.hidden = false;
    }

    ui.elapsedEl.textContent = formatElapsed(currentElapsedSec());
    ui.elapsedEl.hidden = false;

    // Meta row: conversation + short job_id + bubble count
    const metaNodes = [];
    if (job.conversation) {
      metaNodes.push(el('span', { class: 'meta-item', text: `会话：${job.conversation}` }));
    }
    if (job.job_id) {
      const fullId = String(job.job_id);
      metaNodes.push(el('button', {
        type: 'button',
        class: 'meta-item meta-id-btn',
        id: 'btn-card-copy-id',
        title: `点击复制完整任务 ID：${fullId}`,
        'aria-label': `复制完整任务 ID ${fullId}`,
        text: `#${formatShortJobId(fullId)}`,
        onclick: (ev) => copyRawText(ev.currentTarget, fullId)
      }));
    }
    if (job.devspace_project) {
      const dsPath = String(job.devspace_project);
      const dsBase = extractBasename(dsPath) || dsPath;
      metaNodes.push(el('span', {
        class: 'meta-item',
        id: 'card-meta-devspace',
        title: `DevSpace 工作区：${dsPath}`,
        text: `工作区：${dsBase}`
      }));
    } else if (job.project) {
      metaNodes.push(el('span', { class: 'meta-item', text: `项目：${job.project}` }));
    }
    if (bubbles > 0) {
      metaNodes.push(el('span', {
        class: 'meta-item',
        text: st === 'done' ? `共合并 ${bubbles} 段回复` : `已收 ${bubbles} 段回复`
      }));
    }
    const attachInfo = extractAttachmentsInfo(job);
    if (attachInfo) {
      const attrs = {
        class: 'meta-item',
        id: 'card-meta-attachments',
        text: `${attachInfo.count} 个附件`
      };
      if (attachInfo.names.length) {
        attrs.title = `附件：${attachInfo.names.join('、')}`;
      }
      metaNodes.push(el('span', attrs));
    }
    if (metaNodes.length) {
      metaNodes.forEach((n) => ui.metaStrip.appendChild(n));
      ui.metaStrip.hidden = false;
    }

    // Active progress strip (stage + live dot-matrix pulse + streaming count)
    if (active) {
      const partialLen = typeof job.partial_answer === 'string' ? job.partial_answer.trim().length : 0;
      const stageTarget = job.mode === 'chatgpt' ? '模型' : 'Dot';
      let progMsg = '任务已入队，等待调度执行…';
      let progTone = 'active';
      let showDots = true;

      if (job.wait_reason) {
        progMsg = WAIT_REASON_LABELS[job.wait_reason] || `等待中：${job.wait_reason}`;
        if (job.wait_reason === 'draft_present' || job.wait_reason === 'busy_or_draft' || job.wait_reason === 'paused') {
          progTone = 'warn';
          showDots = false;
        }
      } else if (st === 'starting') {
        progMsg = '正在准备本机 ChatGPT.app 会话…';
      } else if (st === 'sending') {
        progMsg = '正在送达 ChatGPT.app…';
      } else if (st === 'running') {
        const countParts = [];
        if (bubbles > 0) countParts.push(`已收 ${bubbles} 段`);
        if (partialLen > 0) countParts.push(`约 ${partialLen} 字`);
        const suffix = countParts.length ? ` · ${countParts.join(' · ')}…` : '…';
        if (typing) {
          progMsg = `${stageTarget} 正在继续输入${suffix}`;
        } else if (bubbles > 0 || partialLen > 0) {
          progMsg = `正在接收回复${suffix}`;
        } else if (isExpectImageJob(job)) {
          progMsg = '正在生成图片，请稍候…';
        } else {
          progMsg = `等待 ${stageTarget} 首字回复…`;
        }
      }

      ui.progStrip.textContent = '';
      if (showDots) {
        ui.progStrip.appendChild(el('span', { class: 'prog-row' }, [
          createDotMatrix(true),
          el('span', { text: progMsg })
        ]));
      } else {
        ui.progStrip.textContent = progMsg;
      }
      ui.progStrip.setAttribute('data-tone', progTone);
      ui.progStrip.hidden = false;
    }

    // Notice strip for unconfirmed / resend_blocked / model_downgraded / error / quota
    if (job.resend_blocked || st === 'unconfirmed') {
      ui.noticeStrip.textContent = '提交点后状态未确认，已自动拦截重复发送。请点击下方「只读复核」核查回复。';
      ui.noticeStrip.setAttribute('data-tone', 'warn');
      ui.noticeStrip.hidden = false;
    } else if (st === 'error' || job.error_message) {
      const parts = [job.error_message || job.error_code || '任务执行异常'];
      if (Array.isArray(job.available_models) && job.available_models.length) {
        parts.push(`可用模型：${job.available_models.slice(0, 3).join('、')}`);
      }
      if (job.reset_at_raw) {
        parts.push(`恢复时间：${job.reset_at_raw}`);
      }
      ui.noticeStrip.textContent = parts.join(' · ');
      ui.noticeStrip.setAttribute('data-tone', st === 'done' && job.model_downgraded ? 'warn' : 'error');
      ui.noticeStrip.hidden = false;
    }

    // Generated Images Gallery (or honest image_error warning)
    const genImages = Array.isArray(job.images) ? job.images.filter((im) => im && typeof im === 'object') : [];
    if (genImages.length > 0) {
      const gallery = el('section', { class: 'img-gallery', 'aria-label': '生成图片' });
      genImages.forEach((img, idx) => {
        const previewData = typeof img.preview_data_url === 'string' && /^data:image\//i.test(img.preview_data_url)
          ? img.preview_data_url
          : '';
        const webImgSrc = (!previewData && isWebAPI && job.job_id)
          ? `/api/image?job_id=${encodeURIComponent(String(job.job_id))}&index=${idx}`
          : '';
        const thumbSrc = previewData || webImgSrc;
        const fname = String(img.filename || `image-${idx + 1}.png`);
        const metaParts = [];
        const dims = (Number(img.width) > 0 && Number(img.height) > 0) ? `${img.width}×${img.height}` : '';
        if (dims) metaParts.push(dims);
        if (Number(img.size_bytes) > 0) metaParts.push(formatByteSize(img.size_bytes));
        const srcLabel = formatCaptureSource(img.capture_source);
        if (srcLabel) metaParts.push(srcLabel);
        const copyPath = String(img.copied_to || img.path || '').trim();

        const itemChildren = [];
        if (thumbSrc) {
          itemChildren.push(el('img', {
            class: 'img-thumb',
            src: thumbSrc,
            alt: `生成图片：${fname}`,
            loading: 'eager'
          }));
        }
        itemChildren.push(el('div', { class: 'img-meta-row' }, [
          el('div', { class: 'img-meta-text tabular' }, [
            el('span', { class: 'img-meta-name', text: fname }),
            metaParts.length ? el('span', { text: `· ${metaParts.join(' · ')}` }) : null
          ]),
          copyPath ? el('button', {
            type: 'button',
            class: 'copy-btn',
            title: `复制图片路径：${copyPath}`,
            'aria-label': `复制图片 ${fname} 的本地路径`,
            text: '复制路径',
            onclick: (ev) => copyRawText(ev.currentTarget, copyPath)
          }) : null
        ]));
        gallery.appendChild(el('div', { class: 'img-item' }, itemChildren));
      });
      ui.bodyEl.appendChild(gallery);
    } else if (typeof job.image_error === 'string' && job.image_error.trim()) {
      ui.bodyEl.appendChild(el('div', {
        class: 'strip',
        'data-tone': 'warn',
        text: `图片抓取未成功：${job.image_error.trim()}`
      }));
    }

    // Answer or Partial Answer box
    const hasVerified = st === 'done' && typeof job.answer === 'string' && job.answer.trim().length > 0;
    const hasPartial = !hasVerified && typeof job.partial_answer === 'string' && job.partial_answer.trim().length > 0;
    const contentText = hasVerified ? job.answer : (hasPartial ? job.partial_answer : '');

    if (contentText) {
      const linesCount = contentText.split('\n').length;
      const isLong = contentText.length > COLLAPSE_CHAR_THRESHOLD || linesCount > COLLAPSE_LINE_THRESHOLD;
      const collapsed = isLong && !state.answerExpanded;

      let labelText = hasVerified ? '回复正文' : (active ? '实时预览（等待终态确认）' : '已保留部分回复（未完结）');
      if (hasVerified && bubbles > 1) labelText += ` · 共 ${bubbles} 段合并`;
      if (hasVerified && job.recovered) labelText += ' · 只读补取';

      const tools = [];
      if (isLong) {
        tools.push(el('button', {
          type: 'button',
          class: 'mini-btn',
          id: 'btn-card-expand',
          'aria-expanded': collapsed ? 'false' : 'true',
          'aria-controls': 'card-answer-text',
          text: collapsed ? `展开全部（${contentText.length} 字）` : '收起正文',
          onclick: () => {
            state.answerExpanded = !state.answerExpanded;
            render();
            const btn = document.getElementById('btn-card-expand');
            if (btn) btn.focus();
          }
        }));
      }

      tools.push(el('button', {
        type: 'button',
        class: 'copy-btn',
        id: 'btn-card-copy',
        command: '--copy',
        commandfor: 'card-answer-text',
        'aria-label': '复制回复正文',
        text: '复制回复'
      }));

      const answerBox = el('section', { class: 'answer-box', 'aria-label': labelText }, [
        el('div', { class: 'answer-head' }, [
          el('span', { class: 'answer-label tabular', text: labelText }),
          el('div', { class: 'answer-tools' }, tools)
        ]),
        el('pre', {
          class: 'answer-pre',
          id: 'card-answer-text',
          'data-collapsed': collapsed ? 'true' : null,
          text: contentText
        })
      ]);
      ui.bodyEl.appendChild(answerBox);
    } else if (active && genImages.length === 0) {
      ui.bodyEl.appendChild(el('div', {
        class: 'answer-empty',
        text: isExpectImageJob(job)
          ? '任务已派发至本机 ChatGPT.app，等待生成图片返回…'
          : '任务已入队并在本机 ChatGPT.app 中处理，等待首段回复抵达…'
      }));
    } else if (st === 'canceled') {
      ui.bodyEl.appendChild(el('div', {
        class: 'answer-empty',
        text: '该任务已取消，无已确认的完整回复。'
      }));
    }

    // Action Bar Left
    const isRefreshing = state.busyOp === 'refresh';
    const isRecovering = state.busyOp === 'recover';
    ui.actionsLeft.appendChild(el('button', {
      type: 'button',
      class: 'btn-flat',
      id: 'btn-card-refresh',
      'aria-label': '刷新任务状态',
      disabled: isRefreshing || isRecovering,
      text: isRefreshing ? '刷新中…' : '刷新',
      onclick: () => pollJobStatusOnce(true)
    }));

    const showRecover = st === 'unconfirmed'
      || st === 'error'
      || (job.incomplete && !active)
      || (st === 'done' && job.mode === 'dot');
    if (showRecover && job.job_id) {
      ui.actionsLeft.appendChild(el('button', {
        type: 'button',
        class: 'btn-recover',
        id: 'btn-card-recover',
        'aria-label': '只读复核 ChatGPT.app 最新回复',
        disabled: isRefreshing || isRecovering,
        text: isRecovering ? '复核中…' : '只读复核',
        onclick: () => runServerTool(
          'dotcrew_ui_action',
          { action: 'recover_job', job_id: job.job_id },
          '已完成只读复核并同步最新状态。'
        )
      }));
    }

    if (state.lastSyncedLabel) {
      ui.actionsLeft.appendChild(el('span', {
        class: 'sync-hint tabular',
        id: 'card-sync-hint',
        text: state.lastSyncedLabel
      }));
    }

    if (active && job.job_id) {
      if (state.pendingCancel) {
        ui.actionsLeft.appendChild(el('button', {
          type: 'button',
          class: 'btn-confirm-danger',
          id: 'btn-card-confirm-cancel',
          text: '确认取消',
          onclick: () => {
            state.pendingCancel = false;
            runServerTool(
              'dotcrew_ui_action',
              { action: 'cancel_job', job_id: job.job_id, confirm: true },
              '已取消当前任务。'
            );
          }
        }));
        ui.actionsLeft.appendChild(el('button', {
          type: 'button',
          class: 'btn-flat',
          id: 'btn-card-keep-running',
          text: '保留运行',
          onclick: () => {
            state.pendingCancel = false;
            render();
            const cBtn = document.getElementById('btn-card-cancel');
            if (cBtn) cBtn.focus();
          }
        }));
      } else {
        ui.actionsLeft.appendChild(el('button', {
          type: 'button',
          class: 'btn-cancel',
          id: 'btn-card-cancel',
          'aria-label': '取消正在执行的任务',
          text: '取消',
          onclick: () => {
            state.pendingCancel = true;
            render();
            const confirmBtn = document.getElementById('btn-card-confirm-cancel');
            if (confirmBtn) confirmBtn.focus();
          }
        }));
      }
    }
  }

  function renderHealthCard(h, ui) {
    const probe = h.probe || {};
    const bCode = h.blocker_code || probe.blocker_code || '';
    const isReady = Boolean(h.ok && probe.can_drive && !h.paused);
    const isStandby = !bCode || bCode === 'chatgpt_window_minimized' || bCode === 'ax_tree_not_materialized' || bCode === 'window_not_found';

    const tone = h.paused ? 'warn' : (isReady ? 'ready' : (bCode === 'accessibility_required' || bCode === 'quota_exhausted' ? 'error' : (isStandby ? 'neutral' : 'warn')));
    ui.dot.setAttribute('data-tone', tone);
    ui.modePill.textContent = '通道自检';
    ui.modePill.setAttribute('data-tone', 'info');
    ui.modePill.hidden = false;

    const pin = formatPinnedBadge(probe.profile_alias, probe.profile_id);
    if (pin) {
      ui.pinPill.textContent = pin.text;
      ui.pinPill.setAttribute('title', pin.title);
      ui.pinPill.hidden = false;
    }

    ui.statePill.textContent = h.paused ? '已暂停' : (isReady ? '已就绪' : (bCode === 'accessibility_required' ? '需授权' : (isStandby ? '后台待机' : '待处理')));
    ui.statePill.setAttribute('data-tone', tone);

    const avail = Array.isArray(h.available_models) ? h.available_models : [];
    const locked = Array.isArray(h.locked_models) ? h.locked_models : [];
    const cells = [
      {
        k: 'ChatGPT.app 通道',
        v: isReady ? (probe.mode === 'chatgpt' ? 'ChatGPT 模式就绪' : 'Dot 模式就绪') : (probe.app_running === false ? '未启动 · 自动拉起' : '后台待机 · 自动唤醒'),
        tone: isReady ? 'ready' : tone,
        d: probe.window_title ? `窗口：${probe.window_title}` : '支持后台零 Token 监听'
      },
      {
        k: '本地任务队列',
        v: `运行 ${h.running_count || 0} · 排队 ${h.queued_count || 0} · 待核 ${h.unconfirmed_count || 0}`,
        tone: (h.running_count || 0) > 0 ? 'active' : 'neutral',
        d: h.daemon_online ? '后台守护进程在线' : '按需自动唤醒执行'
      },
      {
        k: '模型与额度',
        v: (h.quota && h.quota.active_model) || (avail[0] ? `${avail[0]} 可用` : '未检测到受限'),
        tone: locked.length > 0 ? 'warn' : 'ready',
        d: h.reset_at_raw ? `恢复时间：${h.reset_at_raw}` : (avail.length ? `可用：${avail.slice(0, 3).join('、')}` : '随时可用 --sol 免费快道')
      },
      {
        k: '实例锁定',
        v: pin ? pin.text.replace(/^已锁定：/, '') : '自动选择主实例',
        tone: pin ? 'ready' : 'neutral',
        d: probe.profile_id ? `Profile: ${probe.profile_id}` : '可通过 dotcrew pin 锁定目标窗口'
      }
    ];

    const grid = el('div', { class: 'health-grid tabular' });
    cells.forEach((c) => {
      grid.appendChild(el('div', { class: 'health-cell' }, [
        el('p', { class: 'health-k', text: c.k }),
        el('p', { class: 'health-v', 'data-tone': c.tone, text: c.v }),
        el('p', { class: 'health-d', text: c.d })
      ]));
    });
    ui.bodyEl.appendChild(grid);

    const isRefreshing = state.busyOp === 'refresh';
    ui.actionsLeft.appendChild(el('button', {
      type: 'button',
      class: 'btn-flat',
      id: 'btn-card-refresh',
      disabled: isRefreshing,
      text: isRefreshing ? '刷新中…' : '刷新自检',
      onclick: () => runServerTool('health_check', {}, '已刷新通道自检。')
    }));
    if (state.lastSyncedLabel) {
      ui.actionsLeft.appendChild(el('span', {
        class: 'sync-hint tabular',
        id: 'card-sync-hint',
        text: state.lastSyncedLabel
      }));
    }
  }

  function renderUsageCard(u, ui) {
    const models = Array.isArray(u.models) ? u.models : [];
    const avail = Array.isArray(u.available_models) ? u.available_models : [];
    const tone = u.upgrade_required ? 'error' : (u.exhausted ? (avail.length ? 'warn' : 'error') : 'ready');

    ui.dot.setAttribute('data-tone', tone);
    ui.modePill.textContent = '额度与模型';
    ui.modePill.setAttribute('data-tone', 'info');
    ui.modePill.hidden = false;

    ui.statePill.textContent = u.upgrade_required ? '需升级订阅' : (u.exhausted ? (avail.length ? '高级受限 · 免费可用' : '额度耗尽') : '额度正常');
    ui.statePill.setAttribute('data-tone', tone);

    if (u.banner_text || u.reset_at_raw) {
      const parts = [];
      if (u.banner_text) parts.push(u.banner_text);
      if (u.reset_at_raw) parts.push(`恢复时间：${u.reset_at_raw}`);
      ui.noticeStrip.textContent = parts.join(' · ');
      ui.noticeStrip.setAttribute('data-tone', tone === 'ready' ? 'info' : tone);
      ui.noticeStrip.hidden = false;
    }

    if (models.length) {
      const ul = el('ul', { class: 'model-list', role: 'list' });
      models.forEach((m) => {
        const st = m.state || 'unknown';
        const suffix = st === 'available' ? '可用' : (st === 'locked' ? '已锁定' : '未知');
        ul.appendChild(el('li', {
          class: 'model-item',
          'data-state': st,
          text: `${m.name || m.slug}${m.is_active ? ' · 当前' : ''} (${suffix})`
        }));
      });
      ui.bodyEl.appendChild(ul);
    } else {
      ui.bodyEl.appendChild(el('div', {
        class: 'answer-empty',
        text: u.active_model ? `当前模型：${u.active_model}` : '暂未采集到模型锁定清单，点击下方刷新同步。'
      }));
    }

    ui.actionsLeft.appendChild(el('button', {
      type: 'button',
      class: 'btn-flat',
      id: 'btn-card-refresh',
      text: '刷新额度',
      onclick: () => runServerTool('usage_limits', { refresh: true }, '已同步最新额度信息。')
    }));
  }

  function renderListCard(listData, ui) {
    const jobs = Array.isArray(listData.jobs) ? listData.jobs : [];
    const activeCount = Array.isArray(listData.active_ids) ? listData.active_ids.length : jobs.filter((j) => isActiveState(j.state)).length;
    const tone = activeCount > 0 ? 'active' : 'ready';

    ui.dot.setAttribute('data-tone', tone);
    ui.modePill.textContent = '队列快照';
    ui.modePill.setAttribute('data-tone', 'info');
    ui.modePill.hidden = false;

    ui.statePill.textContent = activeCount > 0 ? `进行中 ${activeCount} 项` : `共 ${jobs.length} 项`;
    ui.statePill.setAttribute('data-tone', tone);

    if (!jobs.length) {
      ui.bodyEl.appendChild(el('div', {
        class: 'answer-empty',
        text: '本地任务队列当前为空。'
      }));
    } else {
      const ul = el('ul', { class: 'job-mini-list', role: 'list' });
      jobs.slice(0, 6).forEach((j) => {
        const st = j.state || 'queued';
        const jid = j.job_id || j.id || '';
        const preview = j.conversation || (j.answer ? j.answer.slice(0, 48) : (j.partial_answer ? j.partial_answer.slice(0, 48) : (j.actual_model || j.mode || '')));
        ul.appendChild(el('li', null, el('button', {
          type: 'button',
          class: 'job-mini-btn',
          'aria-label': `查看任务 ${formatShortJobId(jid)} 详情`,
          onclick: () => applyJobPayload(j)
        }, [
          el('span', { class: 'job-mini-main' }, [
            el('span', { class: 'pill', 'data-tone': stateTone(st), text: STATE_LABELS[st] || st }),
            el('span', { class: 'meta-mono', text: `#${formatShortJobId(jid)}` }),
            preview ? el('span', { class: 'job-mini-sub', text: preview }) : null
          ]),
          el('span', { class: 'job-mini-sub tabular', text: formatElapsed(j.elapsed_s || 0) })
        ])));
      });
      ui.bodyEl.appendChild(ul);
    }

    ui.actionsLeft.appendChild(el('button', {
      type: 'button',
      class: 'btn-flat',
      id: 'btn-card-refresh',
      text: '刷新队列',
      onclick: () => runServerTool('list_jobs', { limit: 10 }, '已刷新任务列表。')
    }));
  }

  // --- Global controls ---
  const openPanelBtn = document.getElementById('btn-card-open-panel');
  if (openPanelBtn) {
    openPanelBtn.addEventListener('click', () => {
      runServerTool('open_dotcrew_panel', {}, '已打开 DotCrew 总控台。');
    });
  }

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      if (state.skinMenuOpen) {
        setSkinMenuOpen(false, true);
        return;
      }
      if (state.pendingCancel) {
        state.pendingCancel = false;
        render();
        const cBtn = document.getElementById('btn-card-cancel');
        if (cBtn) cBtn.focus();
      }
    }
  });

  window.__DOTCREW_CARD_UPDATE__ = (payload) => ingestPayload(payload);

  // Initial render
  const initialSkin = (() => {
    const serverSkin = normalizeSkin(window.__DOTCREW_INITIAL_SKIN__ || INITIAL_SKIN);
    if (serverSkin !== 'studio' || isIframe) return serverSkin;
    return readStoredSkin() || serverSkin;
  })();
  applySkin(initialSkin, { userInitiated: false, notifyServer: false });
  applyTheme(state.themeOverride);
  if (window.__DOTCREW_INITIAL_DATA__) {
    ingestPayload(window.__DOTCREW_INITIAL_DATA__);
  } else {
    render();
  }
})();
</script>
</body>
</html>
"""##
}
