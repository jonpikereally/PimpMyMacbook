import Foundation

/// Google Antigravity model quotas, asked of Antigravity's own language server
/// on this Mac. Antigravity writes `~/.gemini/antigravity/daemon/hub_<port>.json`
/// (pid, httpPort, csrfToken) for local clients; we POST `GetUserStatus` to
/// 127.0.0.1 with that token. Read-only, nothing leaves the Mac, and nothing is
/// started: if Antigravity isn't running there is simply nothing to show.
struct AntigravityReading: Equatable {
    struct Model: Equatable {
        var name: String
        var window: UsageWindow
    }
    var plan: String?
    /// One row per model family ("Gemini 4 Neon"), using its most-used variant.
    var models: [Model]
    var at: Date

    /// The most-used model, for the menu bar.
    var busiest: Model? { models.max { $0.window.percent < $1.window.percent } }

    /// The most-used Gemini model (Orchestrator counts as Gemini) and the
    /// most-used Claude model, for the two menu bar bars.
    var gemini: UsageWindow? { busiest(models.filter { !$0.name.hasPrefix("Claude") }) }
    var claude: UsageWindow? { busiest(models.filter { $0.name.hasPrefix("Claude") }) }
    private func busiest(_ list: [Model]) -> UsageWindow? {
        list.max { $0.window.percent < $1.window.percent }?.window
    }
}

enum AntigravityUsageReader {
    static var daemonDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity/daemon")
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: daemonDir.deletingLastPathComponent().path)
    }

    private struct Server { let port: Int; let token: String }

    /// The newest discovery file whose process is still alive.
    private static func server() throws -> Server {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: daemonDir.path) else {
            throw AppError(.antigravityNotRunning, "no daemon folder")
        }
        let files = names.filter { $0.hasPrefix("hub_") && $0.hasSuffix(".json") }
            .map { daemonDir.appendingPathComponent($0) }
            .sorted {
                let a = (try? fm.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date) ?? .distantPast
                let b = (try? fm.attributesOfItem(atPath: $1.path)[.modificationDate] as? Date) ?? .distantPast
                return a > b
            }
        for url in files {
            guard let data = try? Data(contentsOf: url), data.count < 64 * 1024,
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = (j["pid"] as? NSNumber)?.int32Value, pid > 0,
                  let port = (j["httpPort"] as? NSNumber)?.intValue, (1...65535).contains(port),
                  let token = j["csrfToken"] as? String, !token.isEmpty else { continue }
            // Signal 0 only checks that the process exists; it sends nothing.
            guard kill(pid, 0) == 0 || errno == EPERM else { continue }
            return Server(port: port, token: token)
        }
        throw AppError(.antigravityNotRunning, files.isEmpty ? "no discovery file" : "server not running")
    }

    /// Asynchronous; `done` is called once, on an arbitrary queue.
    static func read(_ done: @escaping (Result<AntigravityReading, Error>) -> Void) {
        let server: Server
        do { server = try self.server() } catch { done(.failure(error)); return }
        guard let url = URL(string: "http://127.0.0.1:\(server.port)/exa.language_server_pb.LanguageServerService/GetUserStatus") else {
            done(.failure(AppError(.antigravityFailed, "bad port"))); return
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        req.setValue(server.token, forHTTPHeaderField: "X-Codeium-Csrf-Token")
        req.httpBody = try? JSONSerialization.data(withJSONObject:
            ["metadata": ["ideName": "antigravity", "extensionName": "antigravity", "locale": "en"]])
        session.dataTask(with: req) { data, response, error in
            if let error { done(.failure(AppError(.antigravityFailed, error.localizedDescription))); return }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200, let data else {
                done(.failure(AppError(.antigravityFailed, "HTTP \(code)"))); return
            }
            done(Result { try parse(data) })
        }.resume()
    }

    /// No cookies, no cache, and never follows a redirect: the token goes to
    /// 127.0.0.1 and nowhere else.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.connectionProxyDictionary = [:]
        c.timeoutIntervalForResource = 10
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse,
                        newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func parse(_ data: Data) throws -> AntigravityReading {
        guard data.count < 4 * 1024 * 1024,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = root["userStatus"] as? [String: Any] else {
            throw AppError(.antigravityMalformed, "no userStatus")
        }
        let configs = ((status["cascadeModelConfigData"] as? [String: Any])?["clientModelConfigs"] as? [[String: Any]]) ?? []
        let iso = ISO8601DateFormatter()
        var order: [String] = []
        var byFamily: [String: UsageWindow] = [:]
        for c in configs {
            guard let label = c["label"] as? String, let q = c["quotaInfo"] as? [String: Any] else { continue }
            // An exhausted model may leave remainingFraction out altogether.
            let remaining = (q["remainingFraction"] as? NSNumber)?.doubleValue ?? 0
            guard remaining.isFinite else { continue }
            let used = Int(((1 - min(1, max(0, remaining))) * 100).rounded())
            let reset = (q["resetTime"] as? String).flatMap { iso.date(from: $0) }
            // "Gemini 4 Neon (High)" → "Gemini 4 Neon"
            let family = label.range(of: " (").map { String(label[..<$0.lowerBound]) } ?? label
            let w = UsageWindow(percent: used, resetsAt: reset)
            if let old = byFamily[family] {
                if w.percent > old.percent || (w.percent == old.percent && (w.resetsAt ?? .distantFuture) < (old.resetsAt ?? .distantFuture)) {
                    byFamily[family] = w
                }
            } else {
                order.append(family)
                byFamily[family] = w
            }
        }
        guard !order.isEmpty else { throw AppError(.antigravityMalformed, "no model quotas in the reply") }
        let plan = ((status["userTier"] as? [String: Any])?["name"] as? String)
            ?? (((status["planStatus"] as? [String: Any])?["planInfo"] as? [String: Any])?["planName"] as? String)
        return AntigravityReading(plan: plan,
                                  models: order.compactMap { f in byFamily[f].map { .init(name: f, window: $0) } },
                                  at: Date())
    }
}
