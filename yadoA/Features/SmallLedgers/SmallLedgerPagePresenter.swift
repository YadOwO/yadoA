import Observation
import SwiftUI

/// 小账本页面上现在弹着哪一层。
///
/// 单独拿出来，开关弹层时只有挂弹层的那一层重新计算，整页的账不用跟着再算一遍。
@Observable
final class SmallLedgerPagePresenter {
    /// 这一页能弹出的几层；同时只有一层。
    enum Sheet: Identifiable {
        /// 右上角「…」打开的「账本设置」。
        case settings

        /// 「默认记到这本」；`turnsOn` 是点了小纸条进来的，弹层站稳后直接打开。
        case defaultPeriod(turnsOn: Bool)

        /// 「钱花在哪」的完整排行。
        case ranking(SmallLedgerRanking)

        var id: String {
            switch self {
            case .settings: "settings"
            case .defaultPeriod: "defaultPeriod"
            case .ranking: "ranking"
            }
        }
    }

    /// 正弹着的；没有时为 `nil`。
    var sheet: Sheet?

    /// 在「账本设置」里确认了删除，等它收起来再删。
    var isDeletionConfirmed = false
}

/// 挂小账本页面上的几层弹层。
struct SmallLedgerPageSheets: ViewModifier {
    /// 现在弹着哪一层。
    @Bindable var presenter: SmallLedgerPagePresenter

    /// 翻开的那本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 确认了删除、「账本设置」也收起来了：删掉这本。
    let onDelete: () -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: $presenter.sheet, onDismiss: deleteIfConfirmed) { sheet in
                switch sheet {
                case .settings:
                    SmallLedgerSettingsSheet(ledger: ledger) { presenter.isDeletionConfirmed = true }
                case let .defaultPeriod(turnsOn):
                    SmallLedgerDefaultSheet(ledger: ledger, turnsOnWhenShown: turnsOn)
                case let .ranking(ranking):
                    SmallLedgerRankingSheet(ledgerName: ledger.name, ranking: ranking)
                }
            }
            // 弹层开着时这本在别的设备上删了，页面连弹层一起没了；不清掉，翻开下一本会自己弹出来
            .onDisappear { presenter.sheet = nil }
    }

    /// 弹层落到底了再删，接着翻回日常，两个动作不叠在一起。
    private func deleteIfConfirmed() {
        guard presenter.isDeletionConfirmed else { return }
        presenter.isDeletionConfirmed = false
        onDelete()
    }
}
