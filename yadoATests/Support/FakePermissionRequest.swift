@testable import yadoA

/// 代替系统授权框：按给定的结果回答，并数弹了几次。
@MainActor
final class FakePermissionRequest {
    /// 弹过几次。
    private(set) var count = 0

    /// 用户怎么答的。
    private let answer: VoiceSpeechPermission

    init(answer: VoiceSpeechPermission) {
        self.answer = answer
    }

    /// 弹一次，返回用户的回答。
    func ask() -> VoiceSpeechPermission {
        count += 1
        return answer
    }
}
