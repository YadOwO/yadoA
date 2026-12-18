import SwiftUI
import UniformTypeIdentifiers

/// 导入账单的弹层：一个导航栈，根页面跟着流程换（选文件 → 认文件 → 预览 → 完成，或说明页），
/// 预览里的分类、跳过、没认出、账户推进去看。
///
/// 解压密码用系统输入框，「AI 记账说明」用和语音记账同一个说明弹层；右上角随时能关，
/// 已经算出预览时先问「放弃这次导入？」，写进账本时不能关。
struct BillImportSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    /// 导入流程。
    let flow: BillImportFlow

    /// 要去登录：调用方先关掉弹层，再盖上登录页。
    let onRequestSignIn: () -> Void

    /// 导航路径。
    @State private var path: [BillImportRoute] = []

    /// 是否打开文件选择器。
    @State private var isPickingFile = false

    /// 是否弹出解压密码输入框。
    @State private var isPasswordAlertPresented = false

    /// 正在输的解压密码。
    @State private var passwordText = ""

    /// 是否弹出「AI 记账说明」。
    @State private var isConsentPresented = false

    /// 说明弹层里点了「同意并继续」；向下滑关掉等同于不同意。
    @State private var didAcceptConsent = false

    /// 是否问「放弃这次导入？」。
    @State private var isCloseConfirmationPresented = false

    /// 文件选择器允许的类型：CSV、Excel、网页表格（.html / .htm）、XML 表格、压缩包；经聊天工具转发后类型可能丢失，按扩展名再补几种。
    static let fileTypes: [UTType] = {
        var types: [UTType] = [.commaSeparatedText, .tabSeparatedText, .plainText, .spreadsheet, .zip, .html, .xml]
        for fileExtension in ["csv", "xlsx", "xls", "zip", "htm"] {
            if let type = UTType(filenameExtension: fileExtension), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }()

    /// 关掉一个系统弹窗后、弹下一个之前等一下，免得 iOS 把还没关完时弹的那个丢掉。
    private static let modalGap: Duration = .milliseconds(350)

    var body: some View {
        // 触感单独挂在外层，免得和下面一长串弹窗修饰符放在同一个表达式里拖慢类型检查
        content
            .appHaptic(.success, trigger: isDone) { _, done in done }
            .appHaptic(.error, trigger: isFailed) { _, failed in failed }
            .appHaptic(.error, trigger: flow.importFailure != nil) { _, failed in failed }
    }

    /// 共用文案和格式。
    private var text: BillImportText {
        BillImportText(locale: locale, calendar: calendar, currencyCode: ledgerCurrencyCode)
    }

    /// 导航栈和各种弹窗。
    private var content: some View {
        NavigationStack(path: $path) {
            root
                .paperPage()
                .navigationTitle(text.string("bill_import.title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(text.string("common.close"), systemImage: "xmark") {
                            close()
                        }
                        .disabled(flow.isImporting)
                        .accessibilityIdentifier("bill-import-close")
                    }
                }
                .navigationDestination(for: BillImportRoute.self) { route in
                    destination(route)
                }
        }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: Self.fileTypes) { result in
            switch result {
            case let .success(url):
                flow.selectFile(url)
            case .failure:
                flow.failSelection()
            }
        }
        .alert(text.string("bill_import.password.title"), isPresented: $isPasswordAlertPresented) {
            SecureField(text.string("bill_import.password.placeholder"), text: $passwordText)
                .accessibilityIdentifier("bill-import-password-field")
            Button(text.string("bill_import.password.action")) {
                let value = passwordText
                passwordText = ""
                flow.submitPassword(value)
            }
            .accessibilityIdentifier("bill-import-password-submit")
            Button(text.string("common.cancel"), role: .cancel) {
                passwordText = ""
                flow.cancelPassword()
            }
        } message: {
            Text(passwordMessage)
        }
        .alert(
            text.string("bill_import.import.error.title"),
            isPresented: importFailureBinding,
            presenting: flow.importFailure
        ) { _ in
            Button(text.string("common.close"), role: .cancel) {
                flow.dismissImportFailure()
            }
        } message: { failure in
            Text(text.string(failure == .busy ? "bill_import.import.error.busy" : "bill_import.import.error.message"))
        }
        .confirmationDialog(
            text.string("bill_import.close.confirm.title"),
            isPresented: $isCloseConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button(text.string("bill_import.close.confirm.action"), role: .destructive) {
                flow.cancel()
                dismiss()
            }
            Button(text.string("common.cancel"), role: .cancel) {}
        } message: {
            Text(text.string("bill_import.close.confirm.message"))
        }
        .sheet(isPresented: $isConsentPresented, onDismiss: finishConsent) {
            AIProcessingConsentSheet(
                titleKey: "bill_import.consent.title",
                messageKey: "bill_import.consent.message",
                onAccept: {
                    didAcceptConsent = true
                    isConsentPresented = false
                },
                onDecline: {
                    isConsentPresented = false
                }
            )
        }
        .onChange(of: flow.passwordPrompt) { _, prompt in
            guard prompt != nil else { return }
            presentAfterGap { flow.passwordPrompt != nil } present: { isPasswordAlertPresented = true }
        }
        .onChange(of: flow.consentRequest) { _, request in
            guard request != nil else { return }
            didAcceptConsent = false
            presentAfterGap { flow.consentRequest != nil } present: { isConsentPresented = true }
        }
        .onChange(of: pageKind) { _, _ in
            // 根页面换了（出预览、导入完、出错）：推进去的页面都收回来
            path = []
        }
        // 算出预览以后有没导入的结果、写入时不能下滑关，只能点关闭
        .interactiveDismissDisabled(flow.asksBeforeClosing || flow.isImporting)
        .presentationDetents([.large])
        .presentationSizing(.form)
        .onDisappear {
            flow.cancel()
        }
    }

    // MARK: - 根页面

    /// 根页面的种类；换种类时用分步的过渡，预览和写入中是同一页。
    private enum PageKind: Hashable {
        case pick
        case recognize
        case signIn
        case failed
        case preview
        case done
    }

    /// 现在的根页面种类。
    private var pageKind: PageKind {
        switch flow.phase {
        case .choosingFile: .pick
        case .recognizing: .recognize
        case .needsSignIn: .signIn
        case .failed: .failed
        case .preview, .importing: .preview
        case .done: .done
        }
    }

    /// 是否导入完了。
    private var isDone: Bool {
        if case .done = flow.phase { return true }
        return false
    }

    /// 是否停在失败页。
    private var isFailed: Bool {
        if case .failed = flow.phase { return true }
        return false
    }

    /// 换步的过渡：新的一页从下方淡入，旧的一页往上淡出；减弱动态效果时只淡入淡出。
    private var stepTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 28)),
            removal: .opacity
                .combined(with: .offset(y: -28))
                .combined(with: .scale(scale: 0.98, anchor: .top))
        )
    }

    /// 换步的曲线。
    private var stepAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.55, bounce: 0.12)
    }

    /// 根页面：新旧两页叠在同一个 ZStack 里换，互不挤高度。
    private var root: some View {
        ZStack {
            page
                .id(pageKind)
                .transition(stepTransition)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(stepAnimation, value: pageKind)
    }

    /// 现在这一页。
    @ViewBuilder
    private var page: some View {
        switch flow.phase {
        case .choosingFile:
            BillImportPickPage(text: text) { isPickingFile = true }
        case .recognizing:
            if let progress = flow.progress {
                BillImportRecognizePage(text: text, progress: progress)
            }
        case let .needsSignIn(isExpired):
            BillImportMessagePage(
                title: text.string("bill_import.signIn.title"),
                message: text.string(isExpired ? "bill_import.signIn.expired" : "bill_import.signIn.message"),
                systemImage: "person.crop.circle",
                primary: (title: text.string("bill_import.signIn.action"), action: onRequestSignIn),
                secondary: (title: text.string("bill_import.error.retry"), action: { isPickingFile = true })
            )
        case let .failed(error):
            BillImportMessagePage(
                title: text.errorTitle(error),
                message: text.errorMessage(error),
                systemImage: "doc.questionmark",
                primary: (title: text.string("bill_import.error.retry"), action: { isPickingFile = true }),
                secondary: (title: text.string("common.close"), action: { dismiss() })
            )
        case .preview, .importing:
            BillImportPreviewPage(text: text, flow: flow, onRequestSignIn: onRequestSignIn)
        case let .done(info):
            BillImportDonePage(text: text, info: info) { dismiss() }
        }
    }

    /// 推进去的页面。
    @ViewBuilder
    private func destination(_ route: BillImportRoute) -> some View {
        switch route {
        case let .exportGuide(source):
            BillImportExportGuidePage(text: text, source: source)
        case .categories:
            BillImportCategoriesPage(text: text, flow: flow)
        case .skipped:
            BillImportSkippedPage(text: text, flow: flow)
        case .failures:
            BillImportFailuresPage(text: text, flow: flow)
        case .account:
            BillImportAccountPage(text: text)
        }
    }

    // MARK: - 弹窗

    /// 解压密码输入框的说明：第一次说密码在哪，输错后先说不对。
    private var passwordMessage: String {
        let key = flow.passwordPrompt?.isRetry == true ? "bill_import.password.wrong" : "bill_import.password.message"
        return text.string(key)
    }

    /// 导入失败提示的显隐；关掉提示即清空失败原因。
    private var importFailureBinding: Binding<Bool> {
        Binding(
            get: { flow.importFailure != nil },
            set: { isPresented in
                if !isPresented { flow.dismissImportFailure() }
            }
        )
    }

    /// 点了右上角关闭：算出预览以后先问一次，其余直接关。
    private func close() {
        if flow.asksBeforeClosing {
            isCloseConfirmationPresented = true
        } else {
            flow.cancel()
            dismiss()
        }
    }

    /// 「AI 记账说明」完全关掉以后：点过同意就接着做停下的那一步，否则按不同意处理。
    private func finishConsent() {
        if didAcceptConsent {
            flow.acceptConsent()
        } else {
            flow.declineConsent()
        }
        didAcceptConsent = false
    }

    /// 稍等一下再弹：上一个系统弹窗（例如密码框）可能还没关完。等完后条件还成立才弹。
    ///
    /// - Parameters:
    ///   - isStillNeeded: 等完后是否还要弹。
    ///   - present: 弹出的动作。
    private func presentAfterGap(_ isStillNeeded: @escaping () -> Bool, present: @escaping () -> Void) {
        Task {
            try? await Task.sleep(for: Self.modalGap)
            guard isStillNeeded() else { return }
            present()
        }
    }
}
