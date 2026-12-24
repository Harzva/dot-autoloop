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
  /// standalone rendering inside `DotCrew.app`'s `WKWebView`, `--export-html`, and `ui-kb audit`.
  public static func renderStandaloneHTML(
    version: String = DotCrewInfo.version,
    initialPayloadJSON: String? = nil
  ) -> String {
    let safeVersion = escapeJSString(version)
    var bootstrapLines: [String] = [
      "window.__DOTCREW_VERSION__ = \"\(safeVersion)\";",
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
    payload: T
  ) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(payload)
    let json = String(decoding: data, as: UTF8.self)
    return renderStandaloneHTML(version: version, initialPayloadJSON: json)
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

:where(button, a, [tabindex="0"]):focus-visible {
  outline: 2px solid var(--focus);
  outline-offset: 2px;
}

@media (prefers-reduced-motion: reduce) {
  *, *::before, *::after {
    transition-duration: 0.01ms !important;
    animation-duration: 0.01ms !important;
  }
}

/* Header */
.mast {
  padding-bottom: 12px;
}

.eyebrow {
  margin: 0 0 4px;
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
}

@media (max-width: 360px) {
  .sheet {
    padding: 12px 10px 22px;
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
  button {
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
  .seg-btn[aria-pressed="true"]::after,
  .tab-btn[aria-selected="true"]::after {
    border-bottom-color: Highlight;
  }
  :where(button, a, [tabindex="0"]):focus-visible {
    outline: 2px solid Highlight;
  }
}
</style>
</head>
<body>
<div class="sheet" id="app">
  <header class="mast">
    <p class="eyebrow">AUTOLOOP · CADENCE AUDIT</p>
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
        <div class="seg-group" role="group" aria-label="数据来源">
          <button type="button" class="seg-btn" data-source="combined" aria-pressed="true">全部</button>
          <button type="button" class="seg-btn" data-source="live" aria-pressed="false">实时</button>
          <button type="button" class="seg-btn" data-source="report_json" aria-pressed="false">复盘</button>
        </div>
        <button type="button" class="util-btn" id="btn-refresh" aria-label="刷新数据">刷新</button>
        <button type="button" class="util-btn" id="btn-theme" aria-label="切换浅色或深色主题">深色</button>
      </div>
    </div>

    <div class="live-banner" id="action-banner" role="status" aria-live="polite" hidden></div>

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
        <button type="button" class="disclosure-btn" id="queue-toggle" aria-expanded="true" aria-controls="queue-body">
          <span class="disclosure-title-wrap">
            <span>D · 实时队列与恢复区</span>
            <span class="disclosure-meta tabular" id="queue-meta">0 项任务</span>
          </span>
          <span class="disclosure-arrow" id="queue-arrow" aria-hidden="true">收起</span>
        </button>
      </h2>
      <div class="queue-body" id="queue-body"></div>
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

  const APP_VERSION = window.__DOTCREW_VERSION__ || '0.2.1';
  const isIframe = (() => {
    try { return window.parent && window.parent !== window; } catch { return false; }
  })();

  const state = {
    payload: null,
    source: 'combined',
    sourceLockedByUser: false,
    selectedProject: null,
    queueExpanded: true,
    pendingCancelJobId: null,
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
    const args = Object.assign({ action }, extra || {});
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
          else showBanner('');
        }
      } catch (err) {
        showBanner('与 DotCrew 服务通信失败：' + (err && err.message ? err.message : '未知错误'), 'error');
      } finally {
        state.busyAction = false;
      }
      return;
    }

    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dotcrew) {
      window.webkit.messageHandlers.dotcrew.postMessage(args);
      if (action === 'switch_source') {
        state.source = args.source || 'combined';
        render();
      } else if (action === 'select_project') {
        state.selectedProject = args.project_id || null;
        render();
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
    } else if (action === 'refresh') {
      showBanner('静态快照预览模式：已按当前嵌入数据重新渲染。');
      render();
    } else if (action === 'recover_job') {
      showBanner('静态预览模式无法直接调用 AX 只读补取；请在 DotCrew.app 或 Antigravity 面板中执行。');
    } else if (action === 'cancel_job') {
      state.pendingCancelJobId = null;
      showBanner('静态预览模式已完成二次确认交互（实际取消需在实时 DotCrew 服务中执行）。');
      render();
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
    const sel = (state.payload && state.payload.selected_project)
      || (cadence && cadence.default_clock_project_id);
    if (!state.selectedProject && sel) {
      state.selectedProject = sel;
    }
    render();
  }

  function getCadence() {
    return (state.payload && state.payload.cadence) || null;
  }

  function getJobs() {
    const p = state.payload || {};
    return Array.isArray(p.recent_jobs) ? p.recent_jobs : [];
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
    } else if (health.app_running === false) {
      dot.setAttribute('data-tone', 'error');
      txt.textContent = 'ChatGPT.app 未运行';
    } else {
      const bCode = health.blocker_code || '';
      const activeModel = health.active_model || (usage && usage.active_model) || '';
      if (health.paused) {
        dot.setAttribute('data-tone', 'warn');
        txt.textContent = '派单已暂停';
      } else if (running > 0) {
        dot.setAttribute('data-tone', 'active');
        txt.textContent = activeModel ? `执行中 · ${activeModel}` : 'ChatGPT.app 执行中';
      } else if (bCode) {
        const isCritical = bCode === 'accessibility_required' || bCode === 'quota_exhausted';
        dot.setAttribute('data-tone', isCritical ? 'error' : 'warn');
        txt.textContent = isCritical ? 'ChatGPT.app 存在阻塞' : 'ChatGPT.app 待处理';
      } else if (health.can_drive) {
        dot.setAttribute('data-tone', 'ready');
        txt.textContent = activeModel ? `已就绪 · ${activeModel}` : 'ChatGPT.app 已就绪';
      } else {
        dot.setAttribute('data-tone', 'warn');
        txt.textContent = 'ChatGPT.app 存在阻塞';
      }

      if (health.window_title) {
        windowPill.textContent = `窗口：${health.window_title}`;
        windowPill.setAttribute('data-tone', 'info');
        windowPill.hidden = false;
      }

      if (bCode) {
        const labels = {
          chatgpt_window_minimized: '窗口已最小化',
          draft_present: '草稿待处理',
          busy_or_draft: '草稿待处理',
          accessibility_required: '缺少辅助功能权限',
          ax_tree_not_materialized: 'AX 树未就绪',
          quota_exhausted: '额度已达上限',
          model_locked: '模型已锁定',
          paused: '已暂停'
        };
        blockerPill.textContent = labels[bCode] || bCode;
        blockerPill.setAttribute('data-tone', bCode === 'accessibility_required' ? 'error' : 'warn');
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
    return !(isIframe && state.hostConnected)
      && !(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dotcrew);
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
          ? '当前实时队列暂无可绘制的多日时间轴；切换到「全部」或「复盘」查看历史检查点。'
          : '暂无时间轴数据。'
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
      body.appendChild(el('div', {
        class: 'empty-note',
        text: '当前本地 SQLite 队列暂无实时任务记录。通过 DotCrew 提交任务后，此处将实时追踪运行进度、模型降级告警，并为待核对任务提供只读结果补取。'
      }));
      return;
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

  // --- Footer ---
  function renderFooter(cadence) {
    const foot = document.getElementById('sheet-footer');
    const tz = formatTimezone(cadence && cadence.timezone_label);
    const note = cadence && cadence.footer_note;
    if (note) {
      foot.textContent = note;
    } else {
      foot.textContent = `数据来源：DotCrew 本地队列与检查点记录（${tz}），跨度含轮间等待。`;
    }
  }

  // --- Top-level Render ---
  function render() {
    const cadence = getCadence();
    const titleEl = document.getElementById('page-title');
    const subEl = document.getElementById('page-subtitle');

    titleEl.textContent = (cadence && cadence.title) || 'DotCrew 持续时长与轮次复盘';
    subEl.textContent = (cadence && cadence.subtitle) || '跨周期多任务检查点与本地队列实时观测';

    renderStatus();
    renderTimeline(cadence);
    renderClock(cadence);
    renderRhythm(cadence);
    renderQueue();
    renderFooter(cadence);
    reportSize();
  }

  // --- Static Controls ---
  document.querySelectorAll('.seg-btn[data-source]').forEach((btn) => {
    btn.addEventListener('click', () => {
      state.sourceLockedByUser = true;
      state.source = btn.getAttribute('data-source');
      invokeUIAction('switch_source', { source: state.source });
    });
  });

  document.getElementById('btn-refresh').addEventListener('click', () => {
    invokeUIAction('refresh', {
      source: state.source,
      selected_project: state.selectedProject
    });
  });

  document.getElementById('queue-toggle').addEventListener('click', () => {
    state.queueExpanded = !state.queueExpanded;
    renderQueue();
    reportSize();
  });

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && state.pendingCancelJobId) {
      state.pendingCancelJobId = null;
      renderQueue();
    }
  });

  // Live update hook for macOS WKWebView
  window.__DOTCREW_UPDATE__ = (payload) => ingestPayload(payload);

  // Initial render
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
