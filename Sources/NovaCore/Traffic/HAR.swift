import Foundation

// MARK: - HAR 1.2 bridge
//
// Rather than re-implementing a TLS MITM stack inside the app (Apple-only APIs,
// fragile in a CLI toolchain), Nova treats any recorder's HAR as a first-class
// traffic source: mitmproxy, Charles, Chrome DevTools, Burp.
// Import → evidence store → searchable / bindable / reportable.

public enum HARError: Error, LocalizedError {
    case invalid(String)
    case empty

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): return "HAR 解析失败：\(message)"
        case .empty: return "HAR 中没有 entries"
        }
    }
}

public enum HARImporter {
    public struct Result: Sendable {
        public var imported: Int
        public var skipped: Int
        public var exchangeIDs: [Int64]
    }

    public static func importData(
        _ data: Data, taskID: Int64?, sessionID: String = "har", store: Store
    ) throws -> Result {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HARError.invalid("不是合法 JSON 对象")
        }
        let log = root["log"] as? [String: Any]
        guard let entries = log?["entries"] as? [[String: Any]], !entries.isEmpty else {
            throw HARError.empty
        }

        var result = Result(imported: 0, skipped: 0, exchangeIDs: [])
        for entry in entries {
            guard let request = entry["request"] as? [String: Any],
                  let urlString = request["url"] as? String,
                  let url = URL(string: urlString),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  url.host != nil else {
                // Relative or malformed URLs are not traffic we can replay.
                result.skipped += 1
                continue
            }
            let response = entry["response"] as? [String: Any] ?? [:]
            let method = (request["method"] as? String ?? "GET").uppercased()
            let status = intValue(response["status"]) ?? 0
            let started = parseDate(entry["startedDateTime"] as? String) ?? Date()
            let duration = Int((doubleValue(entry["time"]) ?? 0).rounded())

            let requestHeaders = headerDict(request["headers"])
            let responseHeaders = headerDict(response["headers"])
            let requestBody = bodyData(request["postData"] as? [String: Any])
            let content = response["content"] as? [String: Any]
            let responseBody = bodyData(content)
            let mime = (content?["mimeType"] as? String) ?? (responseHeaders.first { $0.key.lowercased() == "content-type" }?.value ?? "")

            let exchange = Exchange(
                taskID: taskID, sessionID: sessionID, method: method, url: urlString,
                host: url.host ?? "", path: url.path.isEmpty ? "/" : url.path,
                statusCode: status, requestHeaders: requestHeaders, requestBody: requestBody,
                responseHeaders: responseHeaders, responseBody: responseBody,
                mime: mime, durationMS: duration, source: "har", createdAt: started
            )
            if let id = try? store.traffic.record(exchange) {
                result.imported += 1
                result.exchangeIDs.append(id)
            } else {
                result.skipped += 1
            }
        }
        return result
    }

    // MARK: HAR field helpers

    private static func headerDict(_ value: Any?) -> [String: String] {
        guard let rows = value as? [[String: Any]] else { return [:] }
        var out: [String: String] = [:]
        for row in rows {
            if let name = row["name"] as? String, let value = row["value"] as? String {
                out[name] = value
            }
        }
        return out
    }

    private static func bodyData(_ object: [String: Any]?) -> Data {
        guard let object else { return Data() }
        let text = (object["text"] as? String) ?? ""
        if text.isEmpty { return Data() }
        if (object["encoding"] as? String)?.lowercased() == "base64" {
            return Data(base64Encoded: text) ?? Data(text.utf8)
        }
        return Data(text.utf8)
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let int = value as? Int { return int }
        if let double = value as? Double { return Int(double) }
        if let string = value as? String { return Int(string) }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private static func parseDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

public enum HARExporter {
    public static func export(store: Store, taskID: Int64?, limit: Int = 5_000) throws -> Data {
        let exchanges = try store.traffic.all(taskID: taskID, limit: limit)
        let entries: [[String: Any]] = exchanges.reversed().map { exchange in
            var entry: [String: Any] = [
                "startedDateTime": iso(exchange.createdAt),
                "time": exchange.durationMS,
                "request": [
                    "method": exchange.method,
                    "url": exchange.url,
                    "httpVersion": "HTTP/1.1",
                    "headers": exchange.requestHeaders.map { ["name": $0.key, "value": $0.value] },
                    "queryString": queryItems(exchange.url),
                    "cookies": [],
                    "headersSize": -1,
                    "bodySize": exchange.requestBody.count,
                ],
                "response": [
                    "status": exchange.statusCode,
                    "statusText": "",
                    "httpVersion": "HTTP/1.1",
                    "headers": exchange.responseHeaders.map { ["name": $0.key, "value": $0.value] },
                    "cookies": [],
                    "content": content(exchange),
                    "redirectURL": exchange.responseHeaders.first { $0.key.lowercased() == "location" }?.value ?? "",
                    "headersSize": -1,
                    "bodySize": exchange.responseBody.count,
                ],
                "cache": [:],
                "timings": ["send": 0, "wait": exchange.durationMS, "receive": 0],
            ]
            if !exchange.requestBody.isEmpty {
                var request = entry["request"] as? [String: Any] ?? [:]
                var postData: [String: Any] = ["mimeType": exchange.requestHeaders.first { $0.key.lowercased() == "content-type" }?.value ?? "application/octet-stream"]
                if let text = String(data: exchange.requestBody, encoding: .utf8) {
                    postData["text"] = text
                } else {
                    postData["text"] = exchange.requestBody.base64EncodedString()
                    postData["encoding"] = "base64"
                }
                request["postData"] = postData
                entry["request"] = request
            }
            entry["_nova"] = ["exchange_id": exchange.id, "source": exchange.source, "task_id": exchange.taskID ?? 0]
            return entry
        }

        let har: [String: Any] = [
            "log": [
                "version": "1.2",
                "creator": ["name": "ARTEX Nova", "version": "1.0.0"],
                "entries": entries,
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: har, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }

    private static func content(_ exchange: Exchange) -> [String: Any] {
        var content: [String: Any] = [
            "size": exchange.responseBody.count,
            "mimeType": exchange.mime,
        ]
        if let text = String(data: exchange.responseBody, encoding: .utf8), isMostlyText(text) {
            if text.count > 262_144 {
                content["text"] = String(text.prefix(262_144))
                content["_truncated"] = true
            } else {
                content["text"] = text
            }
        } else if !exchange.responseBody.isEmpty {
            content["text"] = exchange.responseBody.base64EncodedString()
            content["encoding"] = "base64"
        }
        return content
    }

    private static func isMostlyText(_ text: String) -> Bool {
        guard !text.isEmpty else { return true }
        let controls = CharacterSet.controlCharacters
        let allowed: Set<Unicode.Scalar> = ["\n", "\t", "\r"]
        let sample = text.unicodeScalars.prefix(2_000)
        var printable = 0
        for scalar in sample where !controls.contains(scalar) || allowed.contains(scalar) {
            printable += 1
        }
        return Double(printable) / Double(max(1, min(text.unicodeScalars.count, 2_000))) > 0.9
    }

    private static func queryItems(_ urlString: String) -> [[String: String]] {
        guard let components = URLComponents(string: urlString), let items = components.queryItems else { return [] }
        return items.map { ["name": $0.name, "value": $0.value ?? ""] }
    }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}
