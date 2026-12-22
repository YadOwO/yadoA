import Foundation
import Observation
import UIKit

/// 首次引导的每一幕；原始值用于保存进度，不能随意改名。
///
/// 2026-12-21 改成自己会放的五幕：同一条墨线依次变成地面、声波、手机、一年的曲线、用户手里的设备。
/// 去掉了隐私、看账、建账户、登录邀请和「第一页」；存着旧步骤的进度解不出来，从开场重来（引导不写账本，重来不丢数据）。
enum OnboardingStep: String, Codable, CaseIterable {
    /// 开场：接着启动屏上的 A，写出产品名，豆子落到地面上。
    case opening
    /// 说一句，就记好了：线是声波，豆子按住麦克风，一句话记两笔。
    case voiceDemo
    /// 敲两下，就记好了：线围成手机，付完款敲两下背面自动记一笔（截图记账，会员功能）；只在 iPhone（含 iPhone Duo）上出现。
    case screenshot
    /// 看见自己的一年：线长成图表页趋势卡上的折线。
    case year
    /// 只存在这台设备上：线围成用户手里的设备；这里点按钮进首页，也给已有芽豆账号的人登录入口。
    case device
    /// 芽豆账号：只在已登录时出现，问账本要不要同步到云端；排在最后，答完进首页。
    case account

    /// 是不是自己会往下放的一幕；后两幕要等用户点按钮。
    var playsAutomatically: Bool {
        switch self {
        case .opening, .voiceDemo, .screenshot, .year: true
        case .device, .account: false
        }
    }
}

/// 账号这一步的结果。
enum OnboardingAccountOutcome: String, Codable {
    /// 已登录芽豆账号：引导开始时就已登录，或在「只存在这台设备上」那一幕登录成功。
    case signedIn
}

/// 账本存在哪里。
enum OnboardingSyncChoice: String, Codable {
    /// 开启云同步。
    case cloud
    /// 只存在本机。
    case localOnly
}

/// 引导中的回答草稿。
struct OnboardingDraft: Codable, Equatable {
    /// 账号这一步的结果；还没答时为 nil。
    var accountOutcome: OnboardingAccountOutcome?

    /// 账本存在哪里；没登录或还没答时为 nil，按只存在本机处理。
    var syncChoice: OnboardingSyncChoice?
}

/// 保存在本机的引导进度，中途退出后下次从这一幕继续。
struct OnboardingProgress: Codable, Equatable {
    /// 当前这一幕。
    var step: OnboardingStep = .opening

    /// 回答草稿。
    var draft = OnboardingDraft()
}

/// 首次引导的状态：当前放到哪一幕、回答草稿，以及往下走、跳过、完成。
///
/// 中途退出时进度保存在本机，下次从同一幕继续。引导不建账户、不写账本：账户以后在账户页建，或由语音记账顺手建。
/// 重看引导时走一遍除账号以外的所有幕，但不保存进度、不写入任何数据。
@MainActor
@Observable
final class OnboardingStore: Identifiable {
    /// 引导的用途。
    enum Mode: Equatable {
        /// 第一次打开 App。
        case firstLaunch
        /// 从开发页重看：不写入数据，也不触发登录和同步。
        case replay
    }

    /// 引导是否已完成或跳过的本机标记；为 true 时启动不再出现引导。
    static let completedKey = "onboarding.completed"

    /// 引导进度的本机存储键。
    static let progressKey = "onboarding.progress"

    /// 读取引导是否已完成。
    ///
    /// - Parameter defaults: 保存标记的本机存储，测试时可注入隔离实例。
    static func isCompleted(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: completedKey)
    }

    /// 引导的用途。
    let mode: Mode

    /// 当前这一幕。
    private(set) var step: OnboardingStep

    /// 回答草稿；每次修改都保存进度。
    var draft: OnboardingDraft {
        didSet { save() }
    }

    /// 是否处于离线模式：中国大陆地区没有同意隐私政策时为 true。
    ///
    /// 离线模式下没有账号这一幕，也不给登录入口，它们都要联网；只是运行时状态，不写进进度。
    private(set) var isOffline = false

    /// 是否出现敲两下那一幕：轻点背面只有 iPhone 有（iPhone Duo 也是 iPhone），iPad 上不出现。
    let showsScreenshotDemo: Bool

    private let defaults: UserDefaults

    /// 创建引导状态；首次引导读取上次没走完的进度。
    ///
    /// - Parameters:
    ///   - mode: 引导用途。
    ///   - defaults: 保存进度的本机存储。
    ///   - showsScreenshotDemo: 是否出现敲两下那一幕；默认只在 iPhone 上出现，测试时可指定。
    init(mode: Mode = .firstLaunch, defaults: UserDefaults = .standard, showsScreenshotDemo: Bool? = nil) {
        self.mode = mode
        self.defaults = defaults
        self.showsScreenshotDemo = showsScreenshotDemo ?? (UIDevice.current.userInterfaceIdiom == .phone)
        let progress = mode == .firstLaunch
            ? defaults.data(forKey: Self.progressKey).flatMap { try? JSONDecoder().decode(OnboardingProgress.self, from: $0) }
            : nil
        // 进度停在敲两下、这台设备却不出现这一幕（例如换到了 iPad）时，接着往后放
        let savedStep = progress?.step ?? .opening
        step = savedStep == .screenshot && !self.showsScreenshotDemo ? .year : savedStep
        draft = progress?.draft ?? OnboardingDraft()
    }

    /// 切换离线模式；正停在账号那一幕时退回到前一幕，由那里的按钮进首页。
    ///
    /// - Parameter isOffline: 是否处于离线模式。
    func setOffline(_ isOffline: Bool) {
        guard self.isOffline != isOffline else { return }
        self.isOffline = isOffline
        guard isOffline, step == .account else { return }
        step = .device
        save()
    }

    /// 本次引导依次放的幕。
    ///
    /// - Parameter isSignedIn: 当前是否已登录：已登录时最后多一幕问同步。
    /// - Returns: 从开场到最后一幕。
    func sequence(isSignedIn: Bool) -> [OnboardingStep] {
        var steps: [OnboardingStep] = [.opening, .voiceDemo]
        if showsScreenshotDemo {
            steps.append(.screenshot)
        }
        steps += [.year, .device]
        // 重看时不问同步，它会真的开同步；离线模式不联网
        if mode == .firstLaunch, !isOffline, isSignedIn || step == .account {
            steps.append(.account)
        }
        return steps
    }

    /// 换到下一幕。
    ///
    /// - Parameter isSignedIn: 当前是否已登录。
    /// - Returns: 已经是最后一幕、引导该结束时返回 false。
    @discardableResult
    func advance(isSignedIn: Bool) -> Bool {
        let steps = sequence(isSignedIn: isSignedIn)
        guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return false }
        step = steps[index + 1]
        save()
        return true
    }

    /// 走完或跳过：标记完成，下次启动不再出现。重看时什么都不写。
    func complete() {
        guard mode == .firstLaunch else { return }
        defaults.set(true, forKey: Self.completedKey)
        defaults.removeObject(forKey: Self.progressKey)
    }

    /// 保存进度；重看引导时不保存。
    private func save() {
        guard mode == .firstLaunch, !Self.isCompleted(in: defaults) else { return }
        if let data = try? JSONEncoder().encode(OnboardingProgress(step: step, draft: draft)) {
            defaults.set(data, forKey: Self.progressKey)
        }
    }
}
