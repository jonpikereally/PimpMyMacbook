import Foundation

/// Google Antigravity limits, asked of Antigravity's own language server on
/// this Mac. Antigravity writes `~/.gemini/antigravity/daemon/hub_<port>.json`
/// (pid, httpPort, csrfToken) for local clients; we POST
/// `RetrieveUserQuotaSummary` to 127.0.0.1 with that token. Read-only, nothing
/// leaves the Mac, and nothing is started: if Antigravity isn't running there
/// is simply nothing to show.
///
/// Models are in groups ("Gemini Models", "Claude and GPT models"); each group
/// shares a 5-hour limit and a weekly limit.
struct AntigravityReading: Equatable {
    struct Group: Equatable {
        enum Kind { case gemini, other }
        var kind: Kind
        var name: String
        var session: UsageWindow?
        var weekly: UsageWindow?
    }
    var groups: [Group]
    var at: Date

    var gemini: Group? { groups.first { $0.kind == .gemini } }
    /// The Claude (and GPT) group.
    var claude: Group? { groups.first { $0.kind == .other } }
}

enum AntigravityUsageReader {
    static var daemonDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity/daemon")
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
        guard let url = URL(string: "http://127.0.0.1:\(server.port)/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary") else {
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

    /// No cookies, no cache, no proxy, and never follows a redirect: the token
    /// goes to 127.0.0.1 and nowhere else.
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
              let response = root["response"] as? [String: Any],
              let rawGroups = response["groups"] as? [[String: Any]] else {
            throw AppError(.antigravityMalformed, "no quota groups")
        }
        let iso = ISO8601DateFormatter()
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var groups: [AntigravityReading.Group] = []
        for g in rawGroups {
            let display = (g["displayName"] as? String) ?? "Models"
            let buckets = (g["buckets"] as? [[String: Any]]) ?? []
            let isGemini = display.localizedCaseInsensitiveContains("gemini")
                || buckets.contains { ($0["bucketId"] as? String)?.hasPrefix("gemini") ?? false }
            var group = AntigravityReading.Group(kind: isGemini ? .gemini : .other,
                                                 name: display.replacingOccurrences(of: " models", with: "")
                                                              .replacingOccurrences(of: " Models", with: ""),
                                                 session: nil, weekly: nil)
            for b in buckets {
                let window = (b["window"] as? String) ?? ""
                // A full bucket may leave remainingFraction out; an exhausted one may too,
                // so only a bucket with neither number nor reset time counts as full.
                let reset = (b["resetTime"] as? String).flatMap { iso.date(from: $0) ?? isoFrac.date(from: $0) }
                let fraction = (b["remainingFraction"] as? NSNumber)?.doubleValue ?? (reset == nil ? 1 : 0)
                guard fraction.isFinite else { continue }
                // Round up, so any use at all shows as at least 1%.
                let used = Int(((1 - min(1, max(0, fraction))) * 100 - 0.001).rounded(.up))
                if window == "5h" {
                    group.session = UsageWindow(percent: used, resetsAt: reset, length: 5 * 3600)
                } else if window == "weekly" {
                    group.weekly = UsageWindow(percent: used, resetsAt: reset, length: 7 * 86400)
                }
            }
            if group.session != nil || group.weekly != nil { groups.append(group) }
        }
        guard !groups.isEmpty else { throw AppError(.antigravityMalformed, "no 5-hour or weekly limits in the reply") }
        return AntigravityReading(groups: groups, at: Date())
    }
}
