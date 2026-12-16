import Foundation

/// 账本打不开时「发邮件联系我们」用的 mailto 链接。
nonisolated enum LocalDataSupportMail {
    /// 标题和正文里原样保留的字符：只有 ASCII 字母、数字和 `-._~`。
    ///
    /// 不用 `.alphanumerics`（会放过中文等非 ASCII 字符），也不用 `URLQueryItem`（`+` 和 `&` 在各邮件客户端里含义不一）；
    /// 其余字符一律百分号编码，空格是 `%20`，换行是 `%0A`。
    private static let allowedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// 拼出 `mailto:<收件人>?subject=<标题>&body=<正文>`。
    ///
    /// - Parameters:
    ///   - recipient: 收件人邮箱，取 `AuthConfig.supportEmail`。
    ///   - subject: 已本地化的邮件标题。
    ///   - body: 已本地化的邮件正文，只含版本和错误编号，不含账本内容。
    /// - Returns: 可交给 `openURL` 的链接；编码失败时为 nil。
    static func makeURL(recipient: String, subject: String, body: String) -> URL? {
        guard
            let encodedSubject = subject.addingPercentEncoding(withAllowedCharacters: allowedCharacters),
            let encodedBody = body.addingPercentEncoding(withAllowedCharacters: allowedCharacters)
        else {
            return nil
        }
        return URL(string: "mailto:\(recipient)?subject=\(encodedSubject)&body=\(encodedBody)")
    }
}
