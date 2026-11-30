import Foundation

// MARK: - Harness (Norma: harness.Query — stream, schedule tools, pair every call with a result)

public enum HarnessEvent: Sendable {
    case text(String)
    case thinking(String)
    case turn(Int)
    case toolStart(name: String, input: JSONValue)
    case toolEnd(name: String, text: String, isError: Bool)
    case denied(tool: String, reason: String)
    case usage(prompt: Int, completion: Int)
    case finished(reason: String)
    case failed(String)
}

public struct HarnessConfig: Sendable {
    public var system: String
    public var maxTurns: Int
    public var maxTokens: Int
    public var compactionWindow: Int

    public init(system: String, maxTurns: Int = 24, maxTokens: Int = 4096, compactionWindow: Int = 40) {
        self.system = system; self.maxTurns = maxTurns
        self.maxTokens = maxTokens; self.compactionWindow = compactionWindow
    }
}

public struct HarnessResult: Sendable {
    public var text: String
    public var turns: Int
    public var promptTokens: Int
    public var completionTokens: Int
    public var toolCalls: Int
    public var failure: String?
    /// Accumulated thinking / reasoning deltas for this run.
    public var reasoning: String = ""
}

public struct Harness: Sendable {
    let provider: LLMProvider
    let registry: ToolRegistry
    let permission: PermissionPolicy
    let gate: ApprovalGate
    let context: ToolContext
    let onEvent: @Sendable (HarnessEvent) -> Void

    public init(
        provider: LLMProvider, registry: ToolRegistry, permission: PermissionPolicy,
        gate: ApprovalGate, context: ToolContext,
        onEvent: @escaping @Sendable (HarnessEvent) -> Void = { _ in }
    ) {
        self.provider = provider; self.registry = registry; self.permission = permission
        self.gate = gate; self.context = context; self.onEvent = onEvent
    }

    public func run(_ messages: [LLMMessage], config: HarnessConfig) async -> HarnessResult {
        var history = messages
        var result = HarnessResult(text: "", turns: 0, promptTokens: 0, completionTokens: 0, toolCalls: 0)
        let specs = registry.specs()
        let fence = UntrustedBoundary.nonce()
        let system = config.system + "\n\n" + UntrustedBoundary.instruction(nonce: fence)

        for turn in 1...max(1, config.maxTurns) {
            result.turns = turn
            onEvent(.turn(turn))

            var assistantBlocks: [ContentBlock] = []
            var text = ""
            var toolOrder: [String] = []
            var toolBuffers: [String: (name: String, args: String)] = [:]
            var stopReason: StopReason = .endTurn

            do {
                for try await event in provider.stream(
                    system: system,
                    messages: compact(history, window: config.compactionWindow),
                    tools: specs,
                    maxTokens: config.maxTokens
                ) {
                    switch event {
                    case .textDelta(let delta):
                        text += delta
                        onEvent(.text(delta))
                    case .thinkingDelta(let delta):
                        result.reasoning += delta
                        onEvent(.thinking(delta))
                    case .toolUseStart(let id, let name):
                        if toolBuffers[id] == nil { toolOrder.append(id) }
                        toolBuffers[id] = (name, "")
                    case .toolUseInputDelta(let id, let fragment):
                        if var buffer = toolBuffers[id] {
                            buffer.args += fragment
                            toolBuffers[id] = buffer
                        } else {
                            toolOrder.append(id)
                            toolBuffers[id] = ("", fragment)
                        }
                    case .usage(let prompt, let completion):
                        result.promptTokens += prompt
                        result.completionTokens += completion
                        onEvent(.usage(prompt: prompt, completion: completion))
                    case .finished(let reason):
                        stopReason = reason
                    }
                }
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                result.failure = message
                onEvent(.failed(message))
                return result
            }

            if !text.isEmpty { assistantBlocks.append(.text(text)) }
            for id in toolOrder {
                guard let buffer = toolBuffers[id], !buffer.name.isEmpty else { continue }
                let input = JSONValue.parse(buffer.args.isEmpty ? "{}" : buffer.args)
                assistantBlocks.append(.toolUse(id: id, name: buffer.name, input: input))
            }
            history.append(LLMMessage(role: .assistant, blocks: assistantBlocks))

            let toolCalls = assistantBlocks.compactMap { block -> (String, String, JSONValue)? in
                if case .toolUse(let id, let name, let input) = block { return (id, name, input) }
                return nil
            }
            if toolCalls.isEmpty {
                result.text = text
                onEvent(.finished(reason: stopReason.rawValue))
                return result
            }

            var outputs: [(id: String, content: String, isError: Bool)] = []
            for (id, name, input) in toolCalls {
                result.toolCalls += 1
                onEvent(.toolStart(name: name, input: input))
                guard let tool = registry.tool(name) else {
                    let message = "未知工具 \(name)"
                    outputs.append((id, message, true))
                    onEvent(.toolEnd(name: name, text: message, isError: true))
                    continue
                }
                let decision = permission.evaluate(tool: tool, input: input, context: context)
                if !decision.allowed {
                    outputs.append((id, "PERMISSION DENIED: \(decision.reason)", true))
                    onEvent(.denied(tool: name, reason: decision.reason))
                    continue
                }
                if decision.requiresApproval {
                    let approval = PendingApproval(
                        taskID: context.taskID, sessionID: context.sessionID, agent: context.agent,
                        tool: name, command: describe(input), risk: decision.reason
                    )
                    let approved = await gate.ask(approval)
                    guard approved else {
                        let message = "OPERATOR DENIED: \(decision.reason)"
                        outputs.append((id, message, true))
                        onEvent(.denied(tool: name, reason: decision.reason))
                        continue
                    }
                }
                let toolResult = await tool.execute(input, context: context)
                outputs.append((id, UntrustedBoundary.wrap(toolResult.content, nonce: fence), toolResult.isError))
                onEvent(.toolEnd(name: name, text: toolResult.content, isError: toolResult.isError))
            }
            history.append(.toolResults(outputs))
        }

        result.text = "达到最大轮数上限"
        onEvent(.finished(reason: "max_turns"))
        return result
    }

    private func describe(_ input: JSONValue) -> String {
        if let command = input["command"]?.stringValue { return command }
        if let url = input["url"]?.stringValue { return url }
        return input.jsonText
    }

    /// Snip compaction: keep the first user turn and the most recent messages.
    private func compact(_ history: [LLMMessage], window: Int) -> [LLMMessage] {
        guard history.count > window else { return history }
        let head = history.prefix(1)
        let tail = history.suffix(window - 1)
        return Array(head) + Array(tail)
    }
}
