import Foundation
import Observation

/// 导出为 Excel 的状态。
enum ExcelExportState: Equatable {
    /// 还没开始导出，或分享面板关闭后已复位。
    case idle

    /// 正在读取数据、生成表格。
    case preparing

    /// 表格已经写好，等系统分享面板结束。
    case sharing(URL)

    /// 导出失败，可以重试或关闭提示。
    case failed
}

/// 一次打开「导出为 Excel」弹层的流程：选好范围后导出、分享、清理临时文件，失败时可以重试。
///
/// 每次点设置里的入口新建一个，弹层按它呈现（`sheet(item:)`）；弹层关掉后流程随之释放。
@MainActor
@Observable
final class ExcelExportFlow: Identifiable {
    /// 每次打开弹层一个新流程。
    let id = UUID()

    /// 当前状态；弹层据此控制按钮、失败提示和分享面板。
    private(set) var state: ExcelExportState = .idle

    /// 实际的导出动作；生产环境由 `ExcelExportService` 提供，测试可注入。
    private let exportAction: (ExcelExportRequest) async throws -> URL

    /// 数一个范围里有几笔记录的动作。
    private let countAction: (ExcelExportRange, ExcelExportLedger) -> Int

    /// 分享面板关闭后删除临时文件的动作。
    private let removeExportedFile: (URL) -> Void

    /// 上一次点「导出」时的请求，重试时原样再用。
    @ObservationIgnored private var lastRequest: ExcelExportRequest?

    /// 用生产导出服务创建流程，顺手清扫上次分享时被杀进程留下的文件。
    ///
    /// - Parameter service: 当前本地财务容器对应的导出服务。
    convenience init(service: ExcelExportService) {
        self.init(
            exportAction: { try await service.export($0) },
            countAction: { service.recordCount(in: $0, ledger: $1) },
            removeExportedFile: { service.removeExportedFile(at: $0) }
        )
        service.sweepStaleExports()
    }

    /// 创建可注入的流程，供测试覆盖失败与重试。
    ///
    /// - Parameters:
    ///   - exportAction: 点「导出」后执行的完整导出。
    ///   - countAction: 数一个范围、一本账里有几笔记录。
    ///   - removeExportedFile: 分享关闭后删除临时文件。
    init(
        exportAction: @escaping (ExcelExportRequest) async throws -> URL,
        countAction: @escaping (ExcelExportRange, ExcelExportLedger) -> Int,
        removeExportedFile: @escaping (URL) -> Void
    ) {
        self.exportAction = exportAction
        self.countAction = countAction
        self.removeExportedFile = removeExportedFile
    }

    /// 是否正在导出。
    var isPreparing: Bool {
        state == .preparing
    }

    /// 是否停在失败状态。
    var isFailed: Bool {
        state == .failed
    }

    /// 已生成、等分享的文件；不在分享状态时为 nil。
    var shareItem: DataExportShareItem? {
        guard case let .sharing(url) = state else { return nil }
        return DataExportShareItem(url: url)
    }

    /// 范围里有几笔记录。
    ///
    /// - Parameters:
    ///   - range: 时间范围。
    ///   - ledger: 导出哪本。
    func recordCount(in range: ExcelExportRange, ledger: ExcelExportLedger = .all) -> Int {
        countAction(range, ledger)
    }

    /// 开始一次导出。只有空闲或失败状态可以开始，导出中、分享中拒绝重入。
    ///
    /// `.preparing` 在调用当下同步切换，按钮能立刻转圈；导出本身在返回的任务里进行。
    ///
    /// - Parameter request: 时间范围、语言和日历。
    /// - Returns: 执行导出的任务，测试可等待它完成；拒绝重入时为 nil。
    @discardableResult
    func startExport(_ request: ExcelExportRequest) -> Task<Void, Never>? {
        guard state == .idle || state == .failed else { return nil }
        lastRequest = request
        state = .preparing
        return Task {
            do {
                state = .sharing(try await exportAction(request))
            } catch {
                state = .failed
            }
        }
    }

    /// 从失败状态按上一次的请求重新导出。
    ///
    /// - Returns: 执行导出的任务；不在失败状态时为 nil。
    @discardableResult
    func retry() -> Task<Void, Never>? {
        guard state == .failed, let lastRequest else { return nil }
        return startExport(lastRequest)
    }

    /// 分享面板关闭后删除临时文件，回到空闲。
    func finishSharing() {
        if case let .sharing(url) = state {
            removeExportedFile(url)
        }
        state = .idle
    }

    /// 关闭失败提示。
    func dismissFailure() {
        guard state == .failed else { return }
        state = .idle
    }
}
