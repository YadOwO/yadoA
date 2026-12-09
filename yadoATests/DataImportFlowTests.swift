import Foundation
import Testing
@testable import yadoA

@Suite("数据恢复流程", .serialized)
@MainActor
struct DataImportFlowTests {
    private let fileURL = URL(fileURLWithPath: "/tmp/yadoA-flow-test.yadoabackup")

    private func makePlan(replacesExistingData: Bool = true) -> BackupImportPlan {
        BackupImportPlan(
            backup: BackupFile(
                exportedAt: Date(timeIntervalSince1970: 1_000),
                appVersion: "1.0",
                appBuild: "1",
                accounts: [],
                transactions: [],
                bookkeepingPreference: nil
            ),
            replacesExistingData: replacesExistingData
        )
    }

    @Test("选择文件只进入确认状态，确认后才执行恢复")
    func restoresOnlyAfterExplicitConfirmation() async {
        let plan = makePlan()
        var restoredPlans: [BackupImportPlan] = []
        let flow = DataImportFlow(
            prepareAction: { _ in plan },
            restoreAction: { restoredPlans.append($0) }
        )

        let loading = flow.loadBackup(from: fileURL)
        #expect(flow.state == .loading)
        #expect(flow.isWorking)
        await loading?.value
        #expect(flow.state == .confirming(plan))
        #expect(restoredPlans.isEmpty)

        let restoring = flow.confirmRestore()
        // 确认后立刻进入恢复中：提示框关闭时的回调不会把流程复位
        #expect(flow.state == .restoring(plan))
        flow.dismiss()
        #expect(flow.state == .restoring(plan))
        await restoring?.value
        #expect(flow.state == .succeeded(plan))
        #expect(restoredPlans == [plan])

        flow.dismiss()
        #expect(flow.state == .idle)
    }

    @Test("取消确认不会写入，未确认时调用恢复无效")
    func cancelSkipsRestore() async {
        var restoreCount = 0
        var discardCount = 0
        let flow = DataImportFlow(
            prepareAction: { [self] _ in makePlan() },
            restoreAction: { _ in restoreCount += 1 },
            discardAction: { discardCount += 1 }
        )

        #expect(flow.confirmRestore() == nil)
        await flow.loadBackup(from: fileURL)?.value
        flow.dismiss()
        #expect(flow.confirmRestore() == nil)

        #expect(flow.state == .idle)
        #expect(restoreCount == 0)
        // 取消确认时丢掉校验结果
        #expect(discardCount == 1)
    }

    @Test("读取校验进行中拒绝再次选择文件")
    func loadingRejectsReentry() async {
        var prepareCount = 0
        let flow = DataImportFlow(
            prepareAction: { [self] _ in
                prepareCount += 1
                return makePlan()
            },
            restoreAction: { _ in }
        )

        let first = flow.loadBackup(from: fileURL)
        #expect(flow.loadBackup(from: fileURL) == nil)
        flow.failSelection()
        #expect(flow.state == .loading)
        await first?.value

        #expect(prepareCount == 1)
        #expect(flow.pendingPlan != nil)
    }

    @Test("校验失败进入失败状态，关闭后可重新选择")
    func prepareFailureCanBeRetried() async {
        var shouldFail = true
        let plan = makePlan()
        let flow = DataImportFlow(
            prepareAction: { _ in
                if shouldFail { throw BackupImportError.invalidFormat }
                return plan
            },
            restoreAction: { _ in }
        )

        await flow.loadBackup(from: fileURL)?.value
        #expect(flow.failure == .invalidFormat)

        shouldFail = false
        flow.dismiss()
        await flow.loadBackup(from: fileURL)?.value
        #expect(flow.pendingPlan == plan)
    }

    @Test("恢复失败与未知错误统一映射为可展示的导入错误")
    func restoreFailureMapsToImportError() async {
        struct InjectedFailure: Error {}
        let flow = DataImportFlow(
            prepareAction: { [self] _ in makePlan() },
            restoreAction: { _ in throw InjectedFailure() }
        )

        await flow.loadBackup(from: fileURL)?.value
        await flow.confirmRestore()?.value
        #expect(flow.failure == .restoreFailed)

        flow.dismiss()
        flow.failSelection()
        #expect(flow.failure == .fileUnreadable)
    }
}
