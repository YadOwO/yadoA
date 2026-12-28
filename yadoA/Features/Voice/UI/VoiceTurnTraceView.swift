import SwiftUI

/// 「开发 → AI 过程」里的一句话：用户说了什么、每一步用了哪些工具、参数和结果，以及最后显示的文字。
///
/// 说明书（系统指令）和工具说明由服务端加，手机上看不到。
struct VoiceTurnTraceView: View {
    @Environment(\.locale) private var locale

    /// 这句话的耗时，每次请求都有一条。
    let timing: VoiceTurnTiming

    /// 这句话的内容；没留下时为空，只显示耗时。
    let trace: VoiceTurnTrace?

    var body: some View {
        List {
            if let trace {
                saidSection(trace)
            } else {
                Section {
                    Text(text("voice.trace.missing"))
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(timing.requests, id: \.index) { request in
                stepSection(request)
            }

            if let result = trace?.resultText {
                Section(text("voice.trace.result")) {
                    Text(result)
                        .textSelection(.enabled)
                }
            }

            Section {
                if let trace {
                    DisclosureGroup(text("voice.trace.request")) {
                        VoiceTraceCodeText(content: trace.request)
                    }
                }
                DisclosureGroup(text("voice.trace.timing")) {
                    VoiceTimingRowsView(rows: VoiceTimingBreakdown.rows(for: timing, locale: locale))
                        .padding(.vertical, 4)
                }
            } footer: {
                if trace != nil {
                    Text(text("voice.trace.request.footer"))
                }
            }
        }
        .navigationTitle(text("voice.timing.history.title"))
        .navigationBarTitleDisplayMode(.inline)
        .paperPage()
    }

    /// 用户说的话，下面一行是来源、模型档位和时间。
    private func saidSection(_ trace: VoiceTurnTrace) -> some View {
        Section(text("voice.trace.said")) {
            VStack(alignment: .leading, spacing: 4) {
                if !trace.userText.isEmpty {
                    Text(trace.userText)
                        .textSelection(.enabled)
                }
                Text(origin(of: trace))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 一次请求：工具调用、追问或回复，标题带耗时，下面是带了哪几类工具、模型读写了多少 token。
    private func stepSection(_ request: VoiceRequestTiming) -> some View {
        let step = trace?.steps.first { $0.requestIndex == request.index }
        let details = [toolGroupSummary(request), tokenSummary(request)].compactMap { $0 }
        return Section(stepTitle(request)) {
            if !details.isEmpty {
                Text(details.joined(separator: "\n"))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            if request.server?.didLoadMoreTools == true {
                Label(text("voice.trace.toolsLoaded"), systemImage: "plus.circle")
                    .font(.subheadline)
            }
            if retryCount(request) > 0 {
                Label(text("voice.trace.retried"), systemImage: "arrow.counterclockwise")
                    .font(.subheadline)
            }
            if request.outcome == .failed {
                Label(failureText(request), systemImage: "xmark.circle")
                    .foregroundStyle(.red)
            }
            if let step {
                stepRows(step)
            }
        }
    }

    /// 这一步的工具调用、追问和回复。
    @ViewBuilder
    private func stepRows(_ step: VoiceTurnTrace.Step) -> some View {
        ForEach(step.calls) { call in
            VoiceTraceCallRow(call: call)
        }
        if let question = step.question {
            LabeledContent(text("voice.trace.question")) {
                Text(question)
            }
        }
        if let reply = step.reply {
            LabeledContent(text("voice.trace.reply")) {
                Text(reply)
            }
        }
        if step.endsOnPhone {
            Text(text("voice.trace.endsOnPhone"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// 如「语音 · precise · 14:03:21」；档位是服务端认的原始值，不翻译。
    private func origin(of trace: VoiceTurnTrace) -> String {
        var parts = [text("voice.trace.source.\(trace.source.rawValue)")]
        if let tier = trace.tier {
            parts.append(tier)
        }
        parts.append(timing.recordedAt.formatted(date: .omitted, time: .standard))
        return parts.joined(separator: " · ")
    }

    /// 如「第 1 步 · 2.35s」。
    private func stepTitle(_ request: VoiceRequestTiming) -> String {
        let title = String(format: text("voice.trace.step"), locale: locale, request.index)
        return "\(title) · \(VoiceTimingBreakdown.format(request.durationMs))"
    }

    /// 这一步因为回答没通过检查重做了几次；为了多带工具再问的那一次不算。
    private func retryCount(_ request: VoiceRequestTiming) -> Int {
        guard let server = request.server else { return 0 }
        let callCount = server.spans.filter { $0.kind == "gen" }.count
        return callCount - 1 - (server.didLoadMoreTools ? 1 : 0)
    }

    /// 如「带的工具：流水、账户」，取最后一次调用带的；旧服务端没给时为空。
    private func toolGroupSummary(_ request: VoiceRequestTiming) -> String? {
        guard let groups = request.server?.toolGroupsByCall.last else { return nil }
        let names = groups.map { text("voice.trace.toolGroup.\($0)") }.joined(separator: text("voice.trace.toolGroup.separator"))
        return String(format: text("voice.trace.toolGroups"), locale: locale, names)
    }

    /// 模型读了、写了多少 token，重做的也算进去；服务端没给时为空。
    private func tokenSummary(_ request: VoiceRequestTiming) -> String? {
        guard let server = request.server else { return nil }
        let input = server.spans.compactMap { $0.tokens("in") }.reduce(0, +)
        guard input > 0 else { return nil }
        return String(format: text("voice.trace.tokens"), locale: locale, input, server.outputTokens)
    }

    /// 「这一步失败了」，有状态码时带上。
    private func failureText(_ request: VoiceRequestTiming) -> String {
        let title = text("voice.trace.failed")
        guard let statusCode = request.statusCode else { return title }
        return "\(title) · HTTP \(statusCode)"
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 一次工具调用：标题是工具的中文名和原名，点开看参数和结果。
private struct VoiceTraceCallRow: View {
    @Environment(\.locale) private var locale

    /// 这次调用。
    let call: VoiceTurnTrace.Call

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                field("voice.trace.input", content: call.input)
                if let output = call.output {
                    field("voice.trace.output", content: output)
                }
            }
            .padding(.vertical, 4)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: call.isSuccess ? "checkmark.circle" : "xmark.circle")
                    .foregroundStyle(call.isSuccess ? Color.secondary : Color.red)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(text("voice.trace.tool.\(call.toolName)"))
                    Text(call.toolName)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func field(_ key: String, content: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text(key))
                .font(.caption)
                .foregroundStyle(.secondary)
            VoiceTraceCodeText(content: content)
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 等宽显示的 JSON，可以选中拷贝。
private struct VoiceTraceCodeText: View {
    /// 要显示的内容。
    let content: String

    var body: some View {
        Text(content)
            .font(.caption.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
