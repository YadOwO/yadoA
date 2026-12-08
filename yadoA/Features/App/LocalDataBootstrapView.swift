import Combine
import SwiftData
import SwiftUI
import UIKit

/// 本地数据引导当前所处的用户可见阶段。
enum LocalDataBootstrapPhase: Equatable {
    /// 首次初始化文件容器。
    case initializing
    /// 文件容器已准备好，可以进入账户界面。
    case ready
    /// 用户触发重试且初始化尚未完成。
    case retrying
    /// 最近一次初始化失败，关联累计尝试次数。
    case failed(attempts: Int)
}

/// 存储失败对应的用户处理阶段。
enum LocalDataFailureKind: Equatable {
    /// 首次失败，允许用户再次尝试打开同一存储。
    case retryable
    /// 连续失败，强调文件已保留并提供支持提示。
    case dataPreserved
}

/// 管理生产文件容器初始化、阻断和安全重试的状态对象。
@MainActor
final class LocalDataBootstrap: ObservableObject {
    /// 当前引导阶段。
    @Published private(set) var phase: LocalDataBootstrapPhase = .initializing

    /// 仅在生产文件容器成功创建后才会提供的数据容器。
    @Published private(set) var dataContainer: AccountDataContainer?

    /// 最近一次初始化失败的错误编号来源，只有域和错误码；成功或重试成功后清空。
    ///
    /// 生产工厂打开失败时，还带着失败后只读探测账本得到的底层错误码（探测码），编号里会一起显示。
    @Published private(set) var lastFailure: LocalDataFailureInfo?

    /// 生产容器工厂；失败时不会调用内存容器作为降级。
    private let makeDataContainer: () async throws -> AccountDataContainer

    /// 累计初始化次数，用于持续失败后的支持提示。
    private var attempts = 0

    /// 防止同一时刻重复激活容器。
    private var isActivating = false

    /// 根据连续失败次数切换“可重试”或“数据保护与支持”提示。
    var failureKind: LocalDataFailureKind {
        guard case let .failed(attempts) = phase, attempts > 1 else {
            return .retryable
        }
        return .dataPreserved
    }

    /// 创建本地数据引导状态。
    init(
        makeDataContainer: @escaping () async throws -> AccountDataContainer = {
            try await Task.detached(priority: .userInitiated) {
                #if DEBUG
                // 开发页打开了「下次启动时模拟账本打不开」：本次启动的每次尝试都失败，原文件不碰。
                if LocalDataFailureSimulation.isActiveForThisLaunch {
                    throw LocalDataFailureSimulation.makeSimulatedError()
                }
                #endif
                // 失败时只读探测一次账本，把底层错误码一起带出来（SwiftData 只会报 SD-1）。
                return try AccountDataContainer.openProbingOnFailure(
                    storeURL: AccountDataContainer.defaultStoreURL()
                )
            }.value
        }
    ) {
        self.makeDataContainer = makeDataContainer
    }

    /// 首次激活生产容器；就绪或正在激活时不会重复创建。
    func activate() async {
        guard dataContainer == nil, !isActivating else { return }
        await initialize(isRetry: attempts > 0)
    }

    /// 从阻断状态安全重试同一生产位置，不删除或重建存储文件。
    func retry() async {
        guard dataContainer == nil, !isActivating else { return }
        await initialize(isRetry: true)
    }

    /// 执行一次容器初始化并收敛到 ready 或 failed。
    private func initialize(isRetry: Bool) async {
        isActivating = true
        phase = isRetry ? .retrying : .initializing
        attempts += 1
        defer { isActivating = false }

        do {
            let container = try await makeDataContainer()
            guard case .file = container.storage else {
                // 生产引导绝不接受临时存储，即使工厂被错误配置。
                throw LocalDataBootstrapError.ephemeralStoreRejected
            }
            // 补齐预置分类行；失败不阻断启动，分类目录会用预置默认值兜底，下次写分类时再补。
            try? LocalCategoryRepository(container: container.modelContainer).ensurePresets()
            dataContainer = container
            lastFailure = nil
            phase = .ready
        } catch {
            dataContainer = nil
            lastFailure = LocalDataFailureInfo(error: error)
            phase = .failed(attempts: attempts)
        }
    }
}

/// 生产引导拒绝不安全存储配置时的内部错误。
private enum LocalDataBootstrapError: Error {
    case ephemeralStoreRejected
}

/// 在本地文件数据可用前阻断账户界面的应用级引导视图。
///
/// 阻断页显示错误编号，提供重试、发邮件联系我们和导出原始账本文件三个出路。
/// 它在登录、隐私协议和所有依赖账本的界面之前出现，所以只用 `locale` 和 `openURL` 两个环境值，
/// 不读登录状态、`AccountDataContainer` 或任何环境里的 store。
struct LocalDataBootstrapView<Content: View>: View {
    /// 引导与错误提示使用窗口当前选择的界面语言。
    @Environment(\.locale) private var locale
    /// 打开系统邮件的 mailto 链接。
    @Environment(\.openURL) private var openURL
    @StateObject private var bootstrap: LocalDataBootstrap

    /// 是否正在显示「导出原始账本文件」的确认弹窗（提醒文件没有加密）。
    @State private var isConfirmingRawExport = false
    /// 是否正在复制、打包原始账本文件；期间导出按钮不可点并显示进度。
    @State private var isExportingRaw = false
    /// 打包好的 zip，非 nil 时弹出系统分享面板；面板关闭后清理临时文件。
    @State private var rawExportItem: DataExportShareItem?
    /// 是否显示导出失败的提示。
    @State private var isShowingExportFailure = false
    /// 打不开邮件时，是否弹窗显示求助邮箱供拷贝。
    @State private var isShowingMailFallback = false
    private let content: () -> Content

    /// 创建使用生产文件容器的引导视图。
    init(@ViewBuilder content: @escaping () -> Content) {
        _bootstrap = StateObject(wrappedValue: LocalDataBootstrap())
        self.content = content
    }

    /// 创建可注入容器工厂的引导视图，供预览和测试使用。
    init(
        makeDataContainer: @escaping () async throws -> AccountDataContainer,
        @ViewBuilder content: @escaping () -> Content
    ) {
        _bootstrap = StateObject(
            wrappedValue: LocalDataBootstrap(makeDataContainer: makeDataContainer)
        )
        self.content = content
    }

    var body: some View {
        Group {
            switch bootstrap.phase {
            case .initializing, .retrying:
                ProgressView(AccountLocalization.string("local_data.loading", locale: locale))
            case .ready:
                if let dataContainer = bootstrap.dataContainer {
                    content()
                        .modelContainer(dataContainer.modelContainer)
                } else {
                    blockedContent
                }
            case .failed:
                blockedContent
            }
        }
        .task {
            await bootstrap.activate()
        }
    }

    /// 文件容器失败后的数据保护说明、错误编号，以及重试、发邮件、导出原始文件三个入口。
    ///
    /// 放进滚动视图，字号调大或在 iPhone Duo 内屏上内容放不下时可以滚动，宽屏时内容居中限宽。
    private var blockedContent: some View {
        GeometryReader { proxy in
            ScrollView {
                ContentUnavailableView {
                    Label(
                        AccountLocalization.string("local_data.error.title", locale: locale),
                        systemImage: "externaldrive.badge.exclamationmark"
                    )
                } description: {
                    VStack(spacing: 8) {
                        Text(AccountLocalization.string(failureMessageLocalizationKey, locale: locale))
                        if let reference = bootstrap.lastFailure?.reference {
                            Text(
                                AccountLocalization.formatted(
                                    "local_data.error.reference",
                                    value: reference,
                                    locale: locale
                                )
                            )
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("local-data-error-reference")
                        }
                    }
                } actions: {
                    VStack(spacing: 12) {
                        Button(AccountLocalization.string("common.retry", locale: locale)) {
                            Task {
                                await bootstrap.retry()
                            }
                        }
                        .accessibilityIdentifier("local-data-retry")

                        Button(AccountLocalization.string("local_data.support.email", locale: locale)) {
                            emailSupport()
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("local-data-email-support")

                        Button {
                            isConfirmingRawExport = true
                        } label: {
                            if isExportingRaw {
                                ProgressView()
                            } else {
                                Text(AccountLocalization.string("local_data.export.button", locale: locale))
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isExportingRaw)
                        .accessibilityIdentifier("local-data-export-raw")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .readableContentWidth()
        }
        .alert(
            AccountLocalization.string("local_data.export.confirm.title", locale: locale),
            isPresented: $isConfirmingRawExport
        ) {
            Button(AccountLocalization.string("local_data.export.confirm.action", locale: locale)) {
                exportRawLedger()
            }
            Button(AccountLocalization.string("common.cancel", locale: locale), role: .cancel) {}
        } message: {
            Text(AccountLocalization.string("local_data.export.confirm.message", locale: locale))
        }
        .alert(
            AccountLocalization.string("local_data.export.error.title", locale: locale),
            isPresented: $isShowingExportFailure
        ) {
            Button(AccountLocalization.string("common.close", locale: locale), role: .cancel) {}
        } message: {
            Text(AccountLocalization.string("local_data.export.error.message", locale: locale))
        }
        .alert(
            AccountLocalization.string("local_data.support.mail.unavailable.title", locale: locale),
            isPresented: $isShowingMailFallback
        ) {
            Button(AccountLocalization.string("local_data.support.mail.copy_address", locale: locale)) {
                UIPasteboard.general.string = AuthConfig.supportEmail
            }
            Button(AccountLocalization.string("common.close", locale: locale), role: .cancel) {}
        } message: {
            Text(
                AccountLocalization.formatted(
                    "local_data.support.mail.unavailable.message",
                    value: AuthConfig.supportEmail,
                    locale: locale
                )
            )
        }
        .sheet(item: $rawExportItem, onDismiss: { LocalDataRawExport.removeExports() }) { item in
            DataExportShareSheet(url: item.url, onCompleted: {})
        }
    }

    /// 用系统邮件给求助邮箱写信：标题和正文按当前语言填好，只带 App 版本、系统版本和错误编号，不带账本内容。
    ///
    /// 设备上没有可用的邮件 App 时，改为弹窗显示邮箱地址供拷贝。
    private func emailSupport() {
        let reference = bootstrap.lastFailure?.reference ?? "—"
        let clientInfo = FeedbackClientInfo.current(locale: locale)
        let subject = AccountLocalization.formatted(
            "local_data.support.mail.subject",
            value: reference,
            locale: locale
        )
        let body = String(
            format: AccountLocalization.string("local_data.support.mail.body", locale: locale),
            locale: locale,
            clientInfo.appVersion,
            clientInfo.osVersion,
            reference
        )
        guard let url = LocalDataSupportMail.makeURL(
            recipient: AuthConfig.supportEmail,
            subject: subject,
            body: body
        ) else {
            isShowingMailFallback = true
            return
        }
        openURL(url) { accepted in
            if !accepted {
                isShowingMailFallback = true
            }
        }
    }

    /// 用户确认后，在主线程之外把原始账本文件复制到临时目录并打成 zip，成功后弹出系统分享面板。
    ///
    /// 原账本文件只读复制，不移动、不删除、不改写；失败时弹出导出失败的提示。
    private func exportRawLedger() {
        guard !isExportingRaw else { return }
        isExportingRaw = true
        Task {
            defer { isExportingRaw = false }
            do {
                // 只解析路径（必要时建好 Application Support 目录），不碰账本文件本身。
                let storeURL = try AccountDataContainer.defaultStoreURL()
                let archiveURL = try await Task.detached(priority: .userInitiated) {
                    try LocalDataRawExport.makeArchive(storeURL: storeURL)
                }.value
                rawExportItem = DataExportShareItem(url: archiveURL)
            } catch {
                isShowingExportFailure = true
            }
        }
    }

    /// 当前失败阶段对应的本地化说明键。
    private var failureMessageLocalizationKey: String {
        switch bootstrap.failureKind {
        case .retryable:
            "local_data.error.retry_message"
        case .dataPreserved:
            "local_data.error.protection_message"
        }
    }
}
