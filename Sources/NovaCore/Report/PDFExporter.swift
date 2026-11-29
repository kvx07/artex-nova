import Foundation

#if canImport(WebKit)
import WebKit

/// Renders a standalone HTML document to a paginated A4 PDF via WKWebView.
public enum PDFExporter {
    public static func export(html: String, to url: URL, timeout: TimeInterval = 25) throws {
        final class State: @unchecked Sendable {
            var done = false
            var error: Error?
        }
        let state = State()
        let semaphore = DispatchSemaphore(value: 0)
        let deadline = Date().addingTimeInterval(timeout)

        DispatchQueue.main.async {
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 794, height: 1123))
            webView.loadHTMLString(html, baseURL: nil)

            func finish(_ error: Error?) {
                guard !state.done else { return }
                state.done = true
                state.error = error
                semaphore.signal()
            }

            func poll() {
                if webView.isLoading, Date() < deadline {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: poll)
                    return
                }
                Task { @MainActor in
                    do {
                        let data = try await webView.pdf(configuration: WKPDFConfiguration())
                        try data.write(to: url)
                        finish(nil)
                    } catch {
                        finish(error)
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: poll)
        }

        while semaphore.wait(timeout: .now()) != .success {
            if Date() > deadline {
                throw PDFError.timeout
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        if let error = state.error { throw error }
    }
}

public enum PDFError: Error, LocalizedError {
    case timeout
    case unavailable

    public var errorDescription: String? {
        switch self {
        case .timeout: return "PDF 渲染超时"
        case .unavailable: return "当前平台不支持 PDF 导出"
        }
    }
}

#else

public enum PDFExporter {
    public static func export(html: String, to url: URL, timeout: TimeInterval = 25) throws {
        throw PDFError.unavailable
    }
}

public enum PDFError: Error, LocalizedError {
    case timeout
    case unavailable

    public var errorDescription: String? {
        switch self {
        case .timeout: return "PDF 渲染超时"
        case .unavailable: return "当前平台不支持 PDF 导出"
        }
    }
}

#endif
