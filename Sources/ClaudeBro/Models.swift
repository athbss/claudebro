import Foundation

// MARK: - Transcript items

struct ChatItem: Identifiable {
    enum Kind: Equatable {
        case user
        case assistant
        case thinking
        case tool(name: String, detail: String)
        case system
        case error
    }

    let id = UUID()
    var kind: Kind
    var text: String
    /// Image attachments shown inside a user bubble.
    var images: [Attachment] = []
    /// True while text deltas are still arriving for this item.
    var isStreaming = false
    var timestamp = Date()
}

// MARK: - Session metadata

struct SessionInfo {
    var sessionID = ""
    var model = ""
    var fastMode = "off"
    var permissionMode = ""
    var version = ""
    var slashCommands: [String] = []
    var skills: [String] = []
    var agents: [String] = []

    /// Claude Code appends `[1m]` to the model name when the 1M-token context
    /// window is active.
    var contextWindow: Int { model.contains("[1m]") ? 1_000_000 : 200_000 }

    var displayModel: String {
        var name = model.replacingOccurrences(of: "[1m]", with: "")
        name = name.replacingOccurrences(of: "claude-", with: "")
        if let range = name.range(of: #"-\d{8}$"#, options: .regularExpression) {
            name.removeSubrange(range)
        }
        return name
    }
}

struct UsageInfo {
    var inputTokens = 0
    var cacheReadTokens = 0
    var cacheCreationTokens = 0
    var outputTokens = 0

    /// Everything the model had to read plus what it wrote — this is what fills
    /// the context window.
    var contextTokens: Int {
        inputTokens + cacheReadTokens + cacheCreationTokens + outputTokens
    }

    static func parse(_ raw: [String: Any]) -> UsageInfo {
        UsageInfo(
            inputTokens: raw["input_tokens"] as? Int ?? 0,
            cacheReadTokens: raw["cache_read_input_tokens"] as? Int ?? 0,
            cacheCreationTokens: raw["cache_creation_input_tokens"] as? Int ?? 0,
            outputTokens: raw["output_tokens"] as? Int ?? 0
        )
    }
}

struct RateLimitInfo {
    var status = ""
    var kind = ""
    var resetsAt: Date?

    var isConstrained: Bool { status != "allowed" && !status.isEmpty }
}

struct ResultInfo {
    var text = ""
    var isError = false
    var costUSD: Double?
    var durationMS: Int?
    var usage: UsageInfo?
}

// MARK: - Stream decoding

enum StreamEvent {
    case initialized(SessionInfo)
    case textBlockStarted
    case thinkingBlockStarted
    case textDelta(String)
    case thinkingDelta(String)
    case assistantMessage(text: [String], tools: [(name: String, input: [String: Any])])
    case toolResult(text: String, isError: Bool)
    case result(ResultInfo)
    case rateLimit(RateLimitInfo)
    case status(String)
    case unknown

    /// Decodes a single NDJSON line into zero or more events.
    static func parse(line: String) -> [StreamEvent] {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String
        else { return [] }

        switch type {
        case "system":       return parseSystem(obj)
        case "stream_event": return parseStreamEvent(obj)
        case "assistant":    return parseAssistant(obj)
        case "user":         return parseToolResults(obj)
        case "result":       return [parseResult(obj)]
        case "rate_limit_event":
            guard let info = obj["rate_limit_info"] as? [String: Any] else { return [] }
            return [.rateLimit(RateLimitInfo(
                status: info["status"] as? String ?? "",
                kind: info["rateLimitType"] as? String ?? "",
                resetsAt: (info["resetsAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
            ))]
        default:
            return [.unknown]
        }
    }

    private static func parseSystem(_ obj: [String: Any]) -> [StreamEvent] {
        switch obj["subtype"] as? String {
        case "init":
            return [.initialized(SessionInfo(
                sessionID: obj["session_id"] as? String ?? "",
                model: obj["model"] as? String ?? "",
                fastMode: obj["fast_mode_state"] as? String ?? "off",
                permissionMode: obj["permissionMode"] as? String ?? "",
                version: obj["claude_code_version"] as? String ?? "",
                slashCommands: obj["slash_commands"] as? [String] ?? [],
                skills: obj["skills"] as? [String] ?? [],
                agents: obj["agents"] as? [String] ?? []
            ))]
        case "status":
            return [.status(obj["status"] as? String ?? "")]
        default:
            return [.unknown]
        }
    }

    private static func parseStreamEvent(_ obj: [String: Any]) -> [StreamEvent] {
        // Subagent output is forwarded with a parent id; keep the main thread clean.
        guard obj["parent_tool_use_id"] == nil || obj["parent_tool_use_id"] is NSNull,
              let event = obj["event"] as? [String: Any]
        else { return [] }

        switch event["type"] as? String {
        case "content_block_start":
            switch (event["content_block"] as? [String: Any])?["type"] as? String {
            case "text":     return [.textBlockStarted]
            case "thinking": return [.thinkingBlockStarted]
            default:         return []
            }

        case "content_block_delta":
            guard let delta = event["delta"] as? [String: Any] else { return [] }
            switch delta["type"] as? String {
            case "text_delta":
                return [.textDelta(delta["text"] as? String ?? "")]
            case "thinking_delta":
                return [.thinkingDelta(delta["thinking"] as? String ?? "")]
            default:
                return []
            }

        default:
            return []
        }
    }

    private static func parseAssistant(_ obj: [String: Any]) -> [StreamEvent] {
        guard let message = obj["message"] as? [String: Any] else { return [] }

        if let text = message["content"] as? String {
            return [.assistantMessage(text: [text], tools: [])]
        }
        guard let content = message["content"] as? [[String: Any]] else { return [] }

        var texts: [String] = []
        var tools: [(String, [String: Any])] = []
        for block in content {
            switch block["type"] as? String {
            case "text":
                let text = block["text"] as? String ?? ""
                if !text.isEmpty { texts.append(text) }
            case "tool_use":
                tools.append((block["name"] as? String ?? "tool",
                              block["input"] as? [String: Any] ?? [:]))
            default:
                break
            }
        }
        return [.assistantMessage(text: texts, tools: tools)]
    }

    private static func parseToolResults(_ obj: [String: Any]) -> [StreamEvent] {
        guard let message = obj["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]]
        else { return [] }

        return content.compactMap { block in
            guard (block["type"] as? String) == "tool_result" else { return nil }
            return .toolResult(text: flatten(block["content"]),
                               isError: (block["is_error"] as? Bool) ?? false)
        }
    }

    private static func parseResult(_ obj: [String: Any]) -> StreamEvent {
        .result(ResultInfo(
            text: obj["result"] as? String ?? "",
            isError: (obj["is_error"] as? Bool) ?? ((obj["subtype"] as? String) != "success"),
            costUSD: obj["total_cost_usd"] as? Double,
            durationMS: obj["duration_ms"] as? Int,
            usage: (obj["usage"] as? [String: Any]).map(UsageInfo.parse)
        ))
    }

    private static func flatten(_ value: Any?) -> String {
        switch value {
        case let text as String:
            return text
        case let blocks as [[String: Any]]:
            return blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        default:
            return ""
        }
    }
}

/// One-line description shown next to a tool call.
func summarize(tool name: String, input: [String: Any]) -> String {
    for key in ["command", "file_path", "path", "pattern", "prompt", "url", "query", "description"] {
        if let value = input[key] as? String, !value.isEmpty {
            return value.replacingOccurrences(of: "\n", with: " ")
        }
    }
    return ""
}
