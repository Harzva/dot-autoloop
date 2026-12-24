import ApplicationServices
import Darwin
import Foundation

/// Lightweight, zero-dependency loopback-only (`127.0.0.1`) HTTP Web Console server for DotCrew.
///
/// Serves the live dual-mode editorial UI (`AutoLoop` & `Subagent`) at `http://127.0.0.1:<port>/`
/// and the compact inline Subagent live card at `http://127.0.0.1:<port>/card`
/// along with JSON APIs (`/api/health`, `/api/dashboard`, `/api/job`, `/api/action`) backed by
/// `DotCrewService` and the shared SQLite WAL queue. Enforces strict loopback Host/Origin checks.
public final class DotCrewWebServer: @unchecked Sendable {
  public let service: DotCrewService
  public let requestedPort: UInt16
  public let defaultReportPath: String?
  public let defaultViewMode: DotCrewViewMode

  private let lock = NSLock()
  private let acceptQueue = DispatchQueue(label: "DotCrew.web.accept", qos: .userInitiated)
  private let workerQueue = DispatchQueue(
    label: "DotCrew.web.worker",
    qos: .userInitiated,
    attributes: .concurrent
  )

  private var listenFD: Int32 = -1
  private var acceptSource: DispatchSourceRead?
  private var boundPort: UInt16 = 0
  private var running: Bool = false

  public init(
    service: DotCrewService,
    port: UInt16 = DotCrewInfo.defaultWebPort,
    defaultReportPath: String? = nil,
    defaultViewMode: DotCrewViewMode = .autoloop
  ) {
    self.service = service
    self.requestedPort = port
    self.defaultReportPath = defaultReportPath
    self.defaultViewMode = defaultViewMode
  }

  deinit {
    stop()
  }

  public var isRunning: Bool {
    lock.lock()
    defer { lock.unlock() }
    return running
  }

  public var actualPort: UInt16 {
    lock.lock()
    defer { lock.unlock() }
    return boundPort
  }

  public var baseURL: String {
    let port = actualPort > 0 ? actualPort : requestedPort
    return "http://127.0.0.1:\(port)"
  }

  /// Binds strictly to `127.0.0.1:<requestedPort>` (supports `port: 0` for ephemeral test ports)
  /// and begins accepting connections asynchronously without blocking the calling thread.
  @discardableResult
  public func start() throws -> UInt16 {
    lock.lock()
    if running {
      let port = boundPort
      lock.unlock()
      return port
    }

    let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else {
      let err = errno
      lock.unlock()
      throw DotProblem(
        "web_socket_failed",
        message: "Failed to create loopback socket (errno=\(err))."
      )
    }

    var yes: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = requestedPort.bigEndian
    addr.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)

    let bindResult = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
        Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bindResult == 0 else {
      let err = errno
      Darwin.close(fd)
      lock.unlock()
      throw DotProblem(
        err == EADDRINUSE ? "web_port_in_use" : "web_bind_failed",
        message: "Unable to bind 127.0.0.1:\(requestedPort) (errno=\(err))."
      )
    }

    guard Darwin.listen(fd, 64) == 0 else {
      let err = errno
      Darwin.close(fd)
      lock.unlock()
      throw DotProblem(
        "web_listen_failed",
        message: "Unable to listen on 127.0.0.1:\(requestedPort) (errno=\(err))."
      )
    }

    var actualAddr = sockaddr_in()
    var actualLen = socklen_t(MemoryLayout<sockaddr_in>.size)
    let nameResult = withUnsafeMutablePointer(to: &actualAddr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
        getsockname(fd, sa, &actualLen)
      }
    }
    let resolvedPort: UInt16 =
      nameResult == 0 ? UInt16(bigEndian: actualAddr.sin_port) : requestedPort

    let flags = fcntl(fd, F_GETFL, 0)
    if flags >= 0 {
      _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    }

    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
    source.setEventHandler { [weak self] in
      self?.acceptPendingConnections(listenFD: fd)
    }
    source.setCancelHandler {
      Darwin.close(fd)
    }

    self.listenFD = fd
    self.acceptSource = source
    self.boundPort = resolvedPort
    self.running = true
    lock.unlock()

    source.resume()
    return resolvedPort
  }

  public func stop() {
    lock.lock()
    let source = acceptSource
    acceptSource = nil
    listenFD = -1
    running = false
    lock.unlock()

    source?.cancel()
  }

  // MARK: - Accept & Connection Handling

  private func acceptPendingConnections(listenFD: Int32) {
    while true {
      var clientAddr = sockaddr_storage()
      var clientLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
      let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
          Darwin.accept(listenFD, sa, &clientLen)
        }
      }
      if clientFD < 0 {
        let err = errno
        if err == EAGAIN || err == EWOULDBLOCK || err == EINTR {
          break
        }
        break
      }

      // Clear inherited O_NONBLOCK from listening socket so SO_RCVTIMEO/SO_SNDTIMEO govern blocking I/O.
      let clientFlags = fcntl(clientFD, F_GETFL, 0)
      if clientFlags >= 0, (clientFlags & O_NONBLOCK) != 0 {
        _ = fcntl(clientFD, F_SETFL, clientFlags & ~O_NONBLOCK)
      }

      var noSigPipe: Int32 = 1
      _ = setsockopt(
        clientFD,
        SOL_SOCKET,
        SO_NOSIGPIPE,
        &noSigPipe,
        socklen_t(MemoryLayout<Int32>.size)
      )
      _ = fcntl(clientFD, F_SETFD, FD_CLOEXEC)

      var tv = timeval(tv_sec: 5, tv_usec: 0)
      _ = setsockopt(
        clientFD,
        SOL_SOCKET,
        SO_RCVTIMEO,
        &tv,
        socklen_t(MemoryLayout<timeval>.size)
      )
      _ = setsockopt(
        clientFD,
        SOL_SOCKET,
        SO_SNDTIMEO,
        &tv,
        socklen_t(MemoryLayout<timeval>.size)
      )

      workerQueue.async { [weak self] in
        defer { Darwin.close(clientFD) }
        self?.handleClient(fd: clientFD)
      }
    }
  }

  private struct HTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
    let headers: [String: String]
    let body: Data
  }

  private struct HTTPResponse {
    let statusCode: Int
    let reason: String
    let contentType: String
    let body: Data
    let extraHeaders: [(String, String)]
  }

  private func handleClient(fd: Int32) {
    guard let request = readHTTPRequest(fd: fd) else {
      return
    }
    let response = route(request)
    writeHTTPResponse(fd: fd, response: response)
  }

  private func readHTTPRequest(fd: Int32) -> HTTPRequest? {
    var buffer = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    let headerDelimiter = Data([13, 10, 13, 10])  // \r\n\r\n
    let maxHeaderBytes = 16 * 1024
    let maxBodyBytes = 256 * 1024

    var headerEndRange: Range<Data.Index>?
    while headerEndRange == nil {
      let n = Darwin.recv(fd, &chunk, chunk.count, 0)
      if n < 0 {
        if errno == EINTR { continue }
        return nil
      }
      if n == 0 { return nil }
      buffer.append(contentsOf: chunk[0..<n])
      headerEndRange = buffer.range(of: headerDelimiter)
      if headerEndRange == nil && buffer.count > maxHeaderBytes {
        return nil
      }
    }

    guard let delimiterRange = headerEndRange else { return nil }
    let headerData = buffer.subdata(in: buffer.startIndex..<delimiterRange.lowerBound)
    guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
    let lines = headerText.components(separatedBy: "\r\n")
    guard let requestLine = lines.first else { return nil }
    let reqParts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
    guard reqParts.count >= 2 else { return nil }

    let method = String(reqParts[0]).uppercased()
    let rawTarget = String(reqParts[1])

    var headers: [String: String] = [:]
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      let k = line[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
      if !k.isEmpty {
        headers[k] = v
      }
    }

    let contentLength = Int(headers["content-length"] ?? "0") ?? 0
    if contentLength < 0 || contentLength > maxBodyBytes {
      return nil
    }

    var body = buffer.subdata(in: delimiterRange.upperBound..<buffer.endIndex)
    while body.count < contentLength {
      let remaining = contentLength - body.count
      let toRead = min(chunk.count, remaining)
      let n = Darwin.recv(fd, &chunk, toRead, 0)
      if n < 0 {
        if errno == EINTR { continue }
        break
      }
      if n == 0 { break }
      body.append(contentsOf: chunk[0..<n])
    }
    if body.count > contentLength {
      body = body.prefix(contentLength)
    }

    let (path, query) = parseTarget(rawTarget)
    return HTTPRequest(method: method, path: path, query: query, headers: headers, body: body)
  }

  private func parseTarget(_ rawTarget: String) -> (String, [String: String]) {
    var comps = URLComponents()
    if let qIdx = rawTarget.firstIndex(of: "?") {
      comps.percentEncodedPath = String(rawTarget[..<qIdx])
      comps.percentEncodedQuery = String(rawTarget[rawTarget.index(after: qIdx)...])
    } else {
      comps.percentEncodedPath = rawTarget
    }
    let path = comps.path.isEmpty ? "/" : comps.path
    var query: [String: String] = [:]
    for item in comps.queryItems ?? [] {
      query[item.name] = item.value ?? ""
    }
    return (path, query)
  }

  private func isLoopbackHost(_ rawHost: String?) -> Bool {
    guard let raw = rawHost?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
      !raw.isEmpty
    else {
      return true
    }
    let hostOnly: String
    if raw.hasPrefix("[") {
      hostOnly = raw
    } else if let colon = raw.firstIndex(of: ":") {
      hostOnly = String(raw[..<colon])
    } else {
      hostOnly = raw
    }
    return hostOnly == "127.0.0.1" || hostOnly == "localhost" || hostOnly == "[::1]"
  }

  private func isAllowedLoopbackOrigin(_ rawOrigin: String?) -> Bool {
    guard let raw = rawOrigin?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return true
    }
    guard let url = URL(string: raw),
      let scheme = url.scheme?.lowercased(),
      scheme == "http",
      let host = url.host?.lowercased(),
      host == "127.0.0.1" || host == "localhost"
    else {
      return false
    }
    let bound = Int(actualPort)
    if bound > 0, let originPort = url.port, originPort != bound {
      return false
    }
    return true
  }

  private func effectiveReportPath(query: [String: String]) -> String? {
    if let q = query["report_path"]?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
      return q
    }
    if let def = defaultReportPath?.trimmingCharacters(in: .whitespacesAndNewlines), !def.isEmpty {
      return def
    }
    return DotCrewSettings.load(from: service.paths.settingsJSON).reportPath
  }

  private func parseViewMode(query: [String: String]) -> DotCrewViewMode {
    let raw = (query["mode"] ?? query["view_mode"] ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    if let parsed = DotCrewViewMode(rawValue: raw) {
      return parsed
    }
    return defaultViewMode
  }

  private func parseSource(query: [String: String]) -> CadenceSourceMode {
    let raw = (query["source"] ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    if let parsed = CadenceSourceMode(rawValue: raw), parsed != .empty {
      return parsed
    }
    return .combined
  }

  private func route(_ req: HTTPRequest) -> HTTPResponse {
    guard isLoopbackHost(req.headers["host"]) else {
      return jsonError(status: 403, code: "forbidden_host", message: "Loopback Host required.")
    }

    if req.method == "HEAD" && (req.path == "/" || req.path == "/index.html" || req.path == "/card") {
      return HTTPResponse(
        statusCode: 200,
        reason: "OK",
        contentType: "text/html; charset=utf-8",
        body: Data(),
        extraHeaders: htmlSecurityHeaders()
      )
    }

    if req.method == "GET" && req.path == "/card" {
      let requestedJobID =
        (req.query["job_id"] ?? req.query["id"])?.trimmingCharacters(in: .whitespacesAndNewlines)
      do {
        let initialJSON: String
        if let jobID = requestedJobID, !jobID.isEmpty {
          let jobResp = try service.resultByID(jobID: jobID, waitSeconds: 0)
          initialJSON = try DotJSON.encodeString(jobResp, pretty: false)
        } else if let latest = try service.store.listJobs(limit: 1, state: nil).first {
          let jobResp = try service.resultByID(jobID: latest.id, waitSeconds: 0)
          initialJSON = try DotJSON.encodeString(jobResp, pretty: false)
        } else {
          let healthResp = try service.healthCheck()
          initialJSON = try DotJSON.encodeString(healthResp, pretty: false)
        }
        let rawQuerySkin = req.query["skin"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSkin: String
        if let rawQuerySkin, !rawQuerySkin.isEmpty {
          resolvedSkin = DotCrewSettings.normalizeCardSkin(rawQuerySkin)
        } else {
          resolvedSkin = service.currentCardSkin()
        }
        let html = MCPAppUI.renderInlineCardHTML(
          version: DotCrewInfo.version,
          initialPayloadJSON: initialJSON,
          webAPI: true,
          initialSkin: resolvedSkin
        )
        return HTTPResponse(
          statusCode: 200,
          reason: "OK",
          contentType: "text/html; charset=utf-8",
          body: Data(html.utf8),
          extraHeaders: htmlSecurityHeaders()
        )
      } catch let err as DotProblem where err.code == "job_not_found" {
        return jsonError(status: 404, code: err.code, message: err.message)
      } catch let err as DotProblem {
        return jsonError(status: 400, code: err.code, message: err.message)
      } catch {
        return jsonError(status: 500, code: "render_failed", message: error.localizedDescription)
      }
    }

    if req.method == "GET" && (req.path == "/" || req.path == "/index.html") {
      let viewMode = parseViewMode(query: req.query)
      let source = parseSource(query: req.query)
      let selected = req.query["project"] ?? req.query["selected_project"]
      let days = Int(req.query["days"] ?? "") ?? 30
      let reportPath = effectiveReportPath(query: req.query)
      do {
        let payload = try service.dashboardPayload(
          reportPath: reportPath,
          days: max(1, days),
          source: source,
          selectedProject: selected,
          viewMode: viewMode
        )
        let html = try MCPAppUI.renderStandaloneHTML(
          version: DotCrewInfo.version,
          payload: payload,
          webAPI: true,
          nativeHost: false
        )
        return HTTPResponse(
          statusCode: 200,
          reason: "OK",
          contentType: "text/html; charset=utf-8",
          body: Data(html.utf8),
          extraHeaders: htmlSecurityHeaders()
        )
      } catch {
        return jsonError(status: 500, code: "render_failed", message: error.localizedDescription)
      }
    }

    if req.method == "GET" && req.path == "/api/health" {
      let body: [String: Any] = [
        "ok": true,
        "app": DotCrewInfo.appName,
        "version": DotCrewInfo.version,
        "url": baseURL,
        "port": Int(actualPort),
        "pid": Int(ProcessInfo.processInfo.processIdentifier),
        "accessibility_trusted": AXIsProcessTrusted(),
      ]
      return jsonObject(status: 200, body)
    }

    if req.method == "GET" && req.path == "/api/dashboard" {
      let viewMode = parseViewMode(query: req.query)
      let source = parseSource(query: req.query)
      let selected = req.query["project"] ?? req.query["selected_project"]
      let days = Int(req.query["days"] ?? "") ?? 30
      let reportPath = effectiveReportPath(query: req.query)
      do {
        let payload = try service.dashboardPayload(
          reportPath: reportPath,
          days: max(1, days),
          source: source,
          selectedProject: selected,
          viewMode: viewMode
        )
        let jsonStr = try DotJSON.encodeString(payload, pretty: false)
        return HTTPResponse(
          statusCode: 200,
          reason: "OK",
          contentType: "application/json; charset=utf-8",
          body: Data(jsonStr.utf8),
          extraHeaders: apiSecurityHeaders()
        )
      } catch {
        return jsonError(status: 500, code: "dashboard_failed", message: error.localizedDescription)
      }
    }

    if req.method == "GET" && req.path == "/api/image" {
      guard let jobID = (req.query["job_id"] ?? req.query["id"])?
        .trimmingCharacters(in: .whitespacesAndNewlines),
        !jobID.isEmpty
      else {
        return jsonError(
          status: 400,
          code: "missing_job_id",
          message: "GET /api/image requires a non-empty job_id query parameter."
        )
      }
      let rawIndex = (req.query["index"] ?? "0").trimmingCharacters(in: .whitespacesAndNewlines)
      guard let index = Int(rawIndex), index >= 0 else {
        return jsonError(
          status: 400,
          code: "invalid_image_index",
          message: "GET /api/image requires a non-negative integer index."
        )
      }
      guard let job = try? service.store.getJob(id: jobID) else {
        return jsonError(status: 404, code: "job_not_found", message: "Job '\(jobID)' not found.")
      }
      guard let images = job.generatedImages, index < images.count else {
        return jsonError(
          status: 404,
          code: "image_not_found",
          message: "Image index \(index) not found for job '\(jobID)'."
        )
      }
      let img = images[index]
      let imagesRoot = service.paths.dataDir
        .appendingPathComponent("images", isDirectory: true)
        .resolvingSymlinksInPath()
        .standardizedFileURL
        .path
      let rootPrefix = imagesRoot.hasSuffix("/") ? imagesRoot : imagesRoot + "/"

      var lstatBuf = stat()
      guard lstat(img.path, &lstatBuf) == 0,
        (lstatBuf.st_mode & S_IFMT) == S_IFREG
      else {
        return jsonError(
          status: 403,
          code: "image_path_rejected",
          message: "Image file is missing or not a regular file."
        )
      }
      let resolvedPath = URL(fileURLWithPath: img.path)
        .resolvingSymlinksInPath()
        .standardizedFileURL
        .path
      guard resolvedPath.hasPrefix(rootPrefix) else {
        return jsonError(
          status: 403,
          code: "image_path_rejected",
          message: "Image path is outside the managed images directory."
        )
      }
      let maxBytes = 50 * 1024 * 1024
      guard lstatBuf.st_size > 0 && Int64(lstatBuf.st_size) <= Int64(maxBytes),
        let data = try? Data(contentsOf: URL(fileURLWithPath: resolvedPath))
      else {
        return jsonError(
          status: 404,
          code: "image_unreadable",
          message: "Image file could not be read."
        )
      }
      let mime = img.mimeType.hasPrefix("image/") ? img.mimeType : "image/png"
      return HTTPResponse(
        statusCode: 200,
        reason: "OK",
        contentType: mime,
        body: data,
        extraHeaders: apiSecurityHeaders()
      )
    }

    if req.method == "GET" && req.path == "/api/job" {
      guard let jobID = (req.query["job_id"] ?? req.query["id"])?
        .trimmingCharacters(in: .whitespacesAndNewlines),
        !jobID.isEmpty
      else {
        return jsonError(
          status: 400,
          code: "missing_job_id",
          message: "GET /api/job requires a non-empty job_id query parameter."
        )
      }
      let includeAnswerRaw = (req.query["include_answer"] ?? "true")
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
      let includeAnswer = !(includeAnswerRaw == "false" || includeAnswerRaw == "0")
      do {
        let res = try service.handleUIAction(
          action: "job_status",
          params: [
            "job_id": jobID,
            "include_answer": includeAnswer,
          ]
        )
        return jsonObject(status: 200, res)
      } catch let err as DotProblem where err.code == "job_not_found" {
        return jsonError(status: 404, code: err.code, message: err.message)
      } catch let err as DotProblem {
        return jsonError(status: 400, code: err.code, message: err.message)
      } catch {
        return jsonError(status: 500, code: "job_status_failed", message: error.localizedDescription)
      }
    }

    if req.method == "POST" && req.path == "/api/action" {
      if let fetchSite = req.headers["sec-fetch-site"]?.lowercased(),
        fetchSite == "cross-site"
      {
        return jsonError(
          status: 403,
          code: "forbidden_origin",
          message: "Cross-site POST requests are rejected."
        )
      }
      guard isAllowedLoopbackOrigin(req.headers["origin"]) else {
        return jsonError(
          status: 403,
          code: "forbidden_origin",
          message: "Origin must match this local DotCrew Web Console."
        )
      }
      guard !req.body.isEmpty,
        let parsed = try? JSONSerialization.jsonObject(with: req.body) as? [String: Any],
        let action = parsed["action"] as? String,
        !action.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        return jsonError(
          status: 400,
          code: "invalid_request",
          message: "POST /api/action requires a JSON object with a non-empty 'action' field."
        )
      }
      var params = parsed
      if params["report_path"] == nil, let rp = effectiveReportPath(query: req.query) {
        params["report_path"] = rp
      }
      do {
        let res = try service.handleUIAction(action: action, params: params)
        return jsonObject(status: 200, res)
      } catch let err as DotProblem {
        return jsonError(status: 400, code: err.code, message: err.message)
      } catch {
        return jsonError(status: 500, code: "action_failed", message: error.localizedDescription)
      }
    }

    return jsonError(status: 404, code: "not_found", message: "Route \(req.method) \(req.path) not found.")
  }

  private func htmlSecurityHeaders() -> [(String, String)] {
    [
      ("Cache-Control", "no-store"),
      ("X-Content-Type-Options", "nosniff"),
      (
        "Content-Security-Policy",
        "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self' data:; connect-src 'self'"
      ),
    ]
  }

  private func apiSecurityHeaders() -> [(String, String)] {
    [
      ("Cache-Control", "no-store"),
      ("X-Content-Type-Options", "nosniff"),
    ]
  }

  private func jsonObject(status: Int, _ dict: [String: Any]) -> HTTPResponse {
    let reason: String
    switch status {
    case 200: reason = "OK"
    case 400: reason = "Bad Request"
    case 403: reason = "Forbidden"
    case 404: reason = "Not Found"
    default: reason = "Internal Server Error"
    }
    let str = (try? DotJSON.format(dict, pretty: false)) ?? "{}"
    return HTTPResponse(
      statusCode: status,
      reason: reason,
      contentType: "application/json; charset=utf-8",
      body: Data(str.utf8),
      extraHeaders: apiSecurityHeaders()
    )
  }

  private func jsonError(status: Int, code: String, message: String) -> HTTPResponse {
    jsonObject(status: status, ["ok": false, "error_code": code, "error_message": message])
  }

  private func writeHTTPResponse(fd: Int32, response: HTTPResponse) {
    var header = "HTTP/1.1 \(response.statusCode) \(response.reason)\r\n"
    header += "Content-Type: \(response.contentType)\r\n"
    header += "Content-Length: \(response.body.count)\r\n"
    header += "Connection: close\r\n"
    for (k, v) in response.extraHeaders {
      header += "\(k): \(v)\r\n"
    }
    header += "\r\n"

    var payload = Data(header.utf8)
    payload.append(response.body)

    payload.withUnsafeBytes { rawBuf in
      guard let base = rawBuf.baseAddress else { return }
      var sent = 0
      while sent < rawBuf.count {
        let n = Darwin.send(fd, base.advanced(by: sent), rawBuf.count - sent, 0)
        if n < 0 {
          if errno == EINTR { continue }
          break
        }
        if n == 0 { break }
        sent += n
      }
    }
  }
}
