import SwiftUI

/// 「给 AI 的补充」：从截图记账页的「拿不准时交给 AI」下面进来，写自己的记法，下次截图 AI 一起看。
///
/// 上面是输入框和三个能点的例子，芽豆自己的默认说明收在最下面，点开能看、不能改。
/// 存空的就是恢复默认。改了没存就返回时先问一句，免得白写。
struct ScreenshotAINoteView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    /// 登录状态，决定去哪套服务器取默认说明；预览中没有注入时为 nil。
    @Environment(AuthStore.self) private var authStore: AuthStore?
    /// 隐私政策同意状态，不允许联网时不去取默认说明；预览中没有注入时为 nil。
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?

    /// 正在写的补充。
    @State private var draft = ScreenshotAINote.current()
    /// 已经存下的补充，和 `draft` 比出有没有改。
    @State private var saved = ScreenshotAINote.current()
    /// 从服务端取到的默认说明；还没取到时为 nil，先显示手上那份。
    @State private var latestPrompt: String?
    /// 默认说明是否展开。
    @State private var isPromptExpanded = false
    /// 是否正在问「放弃未保存的修改？」。
    @State private var isConfirmingDiscard = false
    /// 存好以后的轻提示。
    @State private var toast: AppToast?
    @FocusState private var isFieldFocused: Bool

    /// 三个例子的文案 key，点一下加到补充最后。
    private static let exampleKeys = [
        "shortcut.screenshot.ai_note.example.store",
        "shortcut.screenshot.ai_note.example.person",
        "shortcut.screenshot.ai_note.example.keyword"
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                editor
                examples
                defaultPrompt
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .readableContentWidth()
        .paperPage()
        .appToast($toast)
        .navigationTitle(text("shortcut.screenshot.ai_note.title"))
        .navigationBarTitleDisplayMode(.inline)
        // 改了没存时换成自己的返回按钮（侧滑返回也跟着关掉），先问要不要放弃
        .navigationBarBackButtonHidden(hasChanges)
        .toolbar { toolbar }
        .confirmationDialog(text("bookkeeping.edit.discard.title"), isPresented: $isConfirmingDiscard) {
            Button(text("bookkeeping.edit.discard.action"), role: .destructive) { dismiss() }
            Button(text("common.cancel"), role: .cancel) { }
        }
        .task { await refreshDefaultPrompt() }
    }

    /// 有没有改动没存。
    private var hasChanges: Bool {
        ScreenshotAINote.normalized(draft) != saved
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if hasChanges {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    isConfirmingDiscard = true
                } label: {
                    Label(text("common.cancel"), systemImage: "xmark")
                }
                .accessibilityIdentifier("screenshot-ai-note-cancel")
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button {
                save()
            } label: {
                Label(text("common.save"), systemImage: "checkmark")
            }
            .disabled(!hasChanges)
            .accessibilityIdentifier("screenshot-ai-note-save")
        }
    }

    // MARK: - 输入

    /// 一句话说明这页能做什么、要不要多扣点数。
    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text("shortcut.screenshot.ai_note.heading"))
                .font(.system(.title3, design: .serif, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(text("shortcut.screenshot.ai_note.subtitle"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }

    /// 手绘框里的输入框，下面一行是「清空」和字数。
    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(
                text("shortcut.screenshot.ai_note.title"),
                text: Binding(
                    get: { draft },
                    set: { draft = ScreenshotAINote.clamped($0) }
                ),
                prompt: Text(text("shortcut.screenshot.ai_note.placeholder")),
                axis: .vertical
            )
            .lineLimit(4...10)
            .focused($isFieldFocused)
            .accessibilityIdentifier("screenshot-ai-note-field")

            HStack {
                if !draft.isEmpty {
                    Button(text("shortcut.screenshot.ai_note.clear")) {
                        draft = ""
                    }
                    .foregroundStyle(.primary)
                    .underline()
                    .accessibilityIdentifier("screenshot-ai-note-clear")
                }
                Spacer(minLength: 0)
                Text(verbatim: "\(draft.utf16.count)/\(ScreenshotAINote.maxLength)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .font(.footnote)
        }
        .padding(16)
        .contentShape(.rect)
        // 点框里的空白也能开始写
        .onTapGesture { isFieldFocused = true }
        .background {
            HandDrawnBox(cornerRadius: 18, seed: 73)
                .stroke(
                    Color.primary.opacity(0.85),
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
                )
        }
    }

    // MARK: - 例子

    /// 「可以这样写」：点一下加到补充最后；已经写了的打勾，加不下的变灰。
    private var examples: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text("shortcut.screenshot.ai_note.examples"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 4)
            ForEach(Array(Self.exampleKeys.enumerated()), id: \.element) { index, key in
                exampleRow(text(key))
                    .accessibilityIdentifier("screenshot-ai-note-example-\(index)")
                HandDrawnRule(seed: UInt64(80 + index))
                    .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .frame(height: 3)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 4)
    }

    /// 一条例子。
    private func exampleRow(_ example: String) -> some View {
        let appended = ScreenshotAINote.appending(example, to: draft)
        let isIncluded = ScreenshotAINote.contains(example, in: draft)
        return Button {
            guard let appended else { return }
            draft = appended
            AppHaptics.play(.selection)
        } label: {
            HStack(spacing: 10) {
                Text(example)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: isIncluded ? "checkmark" : "plus")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .font(.subheadline)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(appended == nil)
    }

    // MARK: - 默认说明

    /// 「芽豆默认告诉 AI 的话」：平时收着，点开能看、能拷贝，不能改。
    private var defaultPrompt: some View {
        DisclosureGroup(isExpanded: $isPromptExpanded) {
            Text(latestPrompt ?? ScreenshotDefaultPrompts.text(for: locale))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .conversationTextSelection()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .accessibilityIdentifier("screenshot-ai-note-default-text")
        } label: {
            Text(text("shortcut.screenshot.ai_note.default"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityIdentifier("screenshot-ai-note-default")
        }
        .tint(.secondary)
        .padding(.horizontal, 4)
    }

    /// 取一次最新的默认说明；没取到时照旧显示手上那份。
    private func refreshDefaultPrompt() async {
        guard privacyAgreement?.allowsNetwork ?? true else { return }
        await ScreenshotDefaultPrompts.refresh(isSignedIn: authStore?.isAuthenticated ?? false)
        latestPrompt = ScreenshotDefaultPrompts.text(for: locale)
    }

    // MARK: - 保存

    /// 存下来，留在这一页弹一条轻提示；存空的说「已恢复默认」。
    private func save() {
        ScreenshotAINote.save(draft)
        saved = ScreenshotAINote.current()
        draft = saved
        isFieldFocused = false
        AppHaptics.play(.success)
        toast = .success(
            text(saved.isEmpty ? "shortcut.screenshot.ai_note.restored" : "shortcut.screenshot.ai_note.saved"),
            accessibilityIdentifier: "screenshot-ai-note-toast"
        )
    }

    /// 取文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview {
    NavigationStack { ScreenshotAINoteView() }
}
