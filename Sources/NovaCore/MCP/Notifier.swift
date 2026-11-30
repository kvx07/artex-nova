import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Outbound notifications and webhook bridging for task lifecycle events.
public enum Notifier {
    public static func taskFinished(store: Store, task: SecurityTask, findings: Int) {
        let enabled = ((try? store.config.setting("notify_enabled")) ?? "") == "1"
        let webhook = (try? store.config.setting("webhook_url")) ?? ""

        if enabled {
            let title = task.status == .done ? "任务完成" : "任务结束"
            let script = "display notification \"\(task.name) · \(findings) 条发现\" with title \"ARTEX Nova\" subtitle \"\(title)\""
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            try? process.run()
        }

        guard !webhook.isEmpty, let url = URL(string: webhook) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 8
        let body: [String: Any] = [
            "event": "task.finished",
            "task_id": task.id,
            "name": task.name,
            "status": task.status.rawValue,
            "findings": findings,
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: request).resume()
    }
}
