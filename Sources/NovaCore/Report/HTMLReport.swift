import Foundation

/// Markdown → standalone HTML with print-oriented typography.
/// Deliberately small: headings, lists, tables, code, quotes, rules.
public enum HTMLReport {
    public static func document(title: String, markdown: String) -> String {
        """
        <!doctype html>
        <html lang="zh">
        <head>
        <meta charset="utf-8">
        <title>\(escape(title))</title>
        <style>
        @page { size: A4; margin: 20mm 18mm; }
        body { font: 11pt/1.6 -apple-system, "SF Pro Text", "PingFang SC", "Helvetica Neue", sans-serif;
               color: #1d1d1f; margin: 0; }
        h1 { font-size: 22pt; font-weight: 600; letter-spacing: -0.3pt; margin: 0 0 4mm; }
        h2 { font-size: 14pt; font-weight: 600; margin: 7mm 0 2mm; padding-bottom: 1.5mm;
             border-bottom: 0.5pt solid #d2d2d7; }
        h3 { font-size: 12pt; font-weight: 600; margin: 5mm 0 1.5mm; }
        p { margin: 0 0 2.5mm; }
        ul, ol { margin: 0 0 2.5mm 5mm; padding: 0; }
        li { margin: 0 0 1mm; }
        code { font: 9.5pt/1.4 "SF Mono", Menlo, monospace; background: #f5f5f7;
               padding: 0.5mm 1.2mm; border-radius: 2px; }
        pre { background: #f5f5f7; padding: 3mm; border-radius: 4px; overflow: hidden;
              font: 9pt/1.45 "SF Mono", Menlo, monospace; white-space: pre-wrap; }
        table { border-collapse: collapse; width: 100%; margin: 2mm 0 4mm; font-size: 10pt; }
        th { text-align: left; font-weight: 600; border-bottom: 1pt solid #d2d2d7; padding: 1.5mm 2mm; }
        td { border-bottom: 0.5pt solid #e8e8ed; padding: 1.5mm 2mm; vertical-align: top; }
        blockquote { margin: 2mm 0; padding: 2mm 3mm; background: #fff8e6;
                     border-left: 2pt solid #ffb340; font-size: 10pt; }
        hr { border: none; border-top: 0.5pt solid #d2d2d7; margin: 5mm 0; }
        .meta { color: #6e6e73; font-size: 9.5pt; margin-bottom: 6mm; }
        </style>
        </head>
        <body>
        \(render(markdown))
        </body>
        </html>
        """
    }

    /// Compact HTML for in-app preview (no A4 page box, adapts to dark mode).
    public static func embed(markdown: String, dark: Bool) -> String {
        let text = dark ? "#e8e8ed" : "#1d1d1f"
        let dim = dark ? "rgba(255,255,255,0.08)" : "rgba(0,0,0,0.05)"
        let rule = dark ? "#3a3a3c" : "#d2d2d7"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <style>
        body { font: 12.5px/1.6 -apple-system, "SF Pro Text", "PingFang SC", sans-serif;
               color: \(text); margin: 0; padding: 2px 4px; background: transparent; }
        h1 { font-size: 17px; font-weight: 600; margin: 10px 0 5px; }
        h2 { font-size: 14px; font-weight: 600; margin: 12px 0 5px; }
        h3 { font-size: 13px; font-weight: 600; margin: 9px 0 4px; }
        p { margin: 0 0 7px; }
        ul, ol { margin: 0 0 7px 18px; padding: 0; }
        li { margin: 0 0 2px; }
        code { font: 11px "SF Mono", Menlo, monospace; background: \(dim); padding: 1px 4px; border-radius: 3px; }
        pre { background: \(dim); padding: 9px; border-radius: 6px; font: 11px "SF Mono", Menlo, monospace;
              white-space: pre-wrap; word-break: break-word; }
        table { border-collapse: collapse; width: 100%; font-size: 11.5px; margin: 4px 0 10px; }
        th { text-align: left; border-bottom: 1px solid \(rule); padding: 4px 7px; }
        td { border-bottom: 1px solid \(dim); padding: 4px 7px; vertical-align: top; }
        blockquote { margin: 6px 0; padding: 6px 10px; border-left: 2px solid #ffb340; background: \(dim); }
        a { color: #0a84ff; text-decoration: none; }
        hr { border: none; border-top: 1px solid \(dim); margin: 10px 0; }
        </style></head><body>\(render(markdown))</body></html>
        """
    }

    public static func render(_ markdown: String) -> String {
        var out: [String] = []
        var inCode = false
        var tableRows: [[String]] = []
        var listBuffer: [String] = []

        func flushTable() {
            guard !tableRows.isEmpty else { return }
            let header = tableRows.first ?? []
            let body = tableRows.dropFirst()
            var html = "<table><thead><tr>"
            for cell in header { html += "<th>\(inline(cell))</th>" }
            html += "</tr></thead><tbody>"
            for row in body {
                html += "<tr>"
                for cell in row { html += "<td>\(inline(cell))</td>" }
                html += "</tr>"
            }
            html += "</tbody></table>"
            out.append(html)
            tableRows = []
        }

        func flushList() {
            guard !listBuffer.isEmpty else { return }
            out.append("<ul>" + listBuffer.map { "<li>\($0)</li>" }.joined() + "</ul>")
            listBuffer = []
        }

        for rawLine in markdown.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            if line.hasPrefix("```") {
                flushList(); flushTable()
                out.append(inCode ? "</pre>" : "<pre>")
                inCode.toggle()
                continue
            }
            if inCode {
                out.append(escape(rawLine))
                continue
            }
            if line.isEmpty { flushList(); flushTable(); continue }

            if line.hasPrefix("# ") { flushList(); flushTable(); out.append("<h1>\(escape(String(line.dropFirst(2))))</h1>"); continue }
            if line.hasPrefix("## ") { flushList(); flushTable(); out.append("<h2>\(escape(String(line.dropFirst(3))))</h2>"); continue }
            if line.hasPrefix("### ") { flushList(); flushTable(); out.append("<h3>\(escape(String(line.dropFirst(4))))</h3>"); continue }
            if line.hasPrefix("> ") { flushList(); flushTable(); out.append("<blockquote>\(escape(String(line.dropFirst(2))))</blockquote>"); continue }
            if line == "---" { flushList(); flushTable(); out.append("<hr>"); continue }

            if line.hasPrefix("- ") {
                flushTable()
                listBuffer.append(inline(String(line.dropFirst(2))))
                continue
            }
            if line.hasPrefix("|"), line.hasSuffix("|") {
                flushList()
                let cells = line.dropFirst().dropLast()
                    .components(separatedBy: "|")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.allSatisfy({ $0.allSatisfy { $0 == "-" || $0 == ":" } }) { continue }
                tableRows.append(cells)
                continue
            }
            flushList(); flushTable()
            out.append("<p>\(inline(line))</p>")
        }
        flushList(); flushTable()
        if inCode { out.append("</pre>") }
        return out.joined(separator: "\n")
    }

    /// Handles `code` and **bold** inside a line.
    private static func inline(_ text: String) -> String {
        var result = escape(text)
        result = result.replacingOccurrences(of: "`([^`]+)`", with: "<code>$1</code>", options: .regularExpression)
        result = result.replacingOccurrences(of: "\\*\\*([^*]+)\\*\\*", with: "<strong>$1</strong>", options: .regularExpression)
        return result
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
