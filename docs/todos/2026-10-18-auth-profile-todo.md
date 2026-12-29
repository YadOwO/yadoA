---
date: 2026-10-18
topic: auth-profile
---

# 登录与用户资料 TODO

2026-10-18 对 yadoA 登录（Logto）与“我的”页资料功能做了一轮梳理，下面是待完善事项。
已完成：用户名改为只读（编辑弹层只展示、可长按复制，不再走密码验证改名）。

---

## 上架前必须完成

- [x] **App 内注销账号**（2026-11-09 已完成）
  - 实现：yadoA_be `DELETE /v1/me` 用 Logto Management API 删除用户并清云端同步数据，yado_ai `DELETE /v1/account` 清空点数账本；App 在 yado_ai 之后、yadoA_be 之前调 yado_hub 的 `DELETE /v1/account`，删除意见反馈对话、消息和诊断，反馈单只留不含用户和内容的匿名统计；App 设置页两步确认后依次调用，再按选择保留或清除本机账本并退出登录。
  - 2026-11-09：芽豆系列所有 App 共用一个芽豆账号，注销删的是整个 Logto 用户。入口和弹窗改叫「注销芽豆账号」，第一步警告先讲明会影响全部芽豆 App、各 App 的云端数据都会删除。
  - 2026-11-11：yado_hub 注销清理已接入。App 注销时依次调 yado_ai、yado_hub、yadoA_be；hub 在事务里删掉该用户所有产品下的反馈会话、消息（含设备信息和诊断），反馈单只留匿名统计。
  - 待办（其他仓库）：文案已承诺删除所有芽豆 App 的云端数据，但 yadoI_be（`yadoi` 物品、分类）目前还不会随注销清理。芽豆有物上线前必须补上，计划由各后端订阅 Logto 的用户删除事件，或由一处统一调用各服务清理。
  - App 支持注册，App Store 审核条款 5.1.1(v) 要求 App 内可发起删除账号。
  - Logto Account API 未见用户自助删除接口（未核实），大概率需要后端用 Management API 删除；删除前二次确认，并说明本地账本数据不受影响。
- [x] **头像上传不再用 App 里的 OSS 密钥**（2026-12-14，分支 `feat/avatar-moderation`）
  - 没用 STS：App 把处理好的 JPEG 直接交给 yado_hub（`PUT /v1/profile/yadoa/avatar`），hub 审核通过后存进对象存储（广州用阿里云 OSS，美国用腾讯云 COS），再用 Management API 写进 Logto；昵称同样改走 hub（`PUT /v1/profile/yadoa/name`）。广州服务器的 hub 会先交给阿里云内容安全审核，美国服务器不审。
  - Debug 包里的长期 AccessKey（`Secrets.xcconfig`、Info.plist 的 OSS 键、`OSSRequestSigner`）已删掉，正式包登录后也能换头像。
  - Logto 账户中心的 name、avatar 字段要改为只读，防止绕过审核直接调 Account API 改；这一步跟着 hub 的上线清单做。
- [x] **登录页补《隐私政策》《用户协议》链接**（2026-11-09）
  - 登录页底部加「登录即表示你已阅读并同意《用户协议》和《隐私政策》」，设置 › 关于加用户协议、隐私政策、第三方信息共享清单三行；都在 App 内用 Safari 视图打开 yado_run 网站上对应语言的页面（`LegalDocument`）。
  - 未做：Logto 托管登录页自身的协议勾选，需要在 Logto 控制台「登录体验」里填协议链接。

## 功能缺陷

- [x] **会话失效后界面仍显示已登录**（2026-10-20 随语音记账完成）
  - `refreshProfile` 与 `accessTokenForAIService` 遇到 `invalid_grant` / `invalid_target` 或缺少 refresh token 时清除本地凭证，界面回到未登录。
  - `updateProfile` 仍只报“不允许修改”，未接入同样的清理。
- [ ] **App 会自己退出登录**
  - 2026-12-29 App 端已修（换 token 排队、切后台也换完、没收到回复马上再试一次），原因和规则见 `docs/rules/login-session-rules.md`。
  - 待办：真机确认；要不要把 Logto 的 refresh token 有效期从 14 天改成 90 天，由维护者决定。
- [ ] **回到前台不刷新资料**
  - 目前只在“我的”页 `.task(id: isAuthenticated)` 时刷新；监听 `scenePhase` 变为 `.active` 时也调用 `refreshProfile()`。
- [ ] **社交登录用户的身份验证**
  - Apple 登录接通后（`AuthSocialProvider.apple.isConnected`），这类用户通常没有密码，甚至没有用户名。
  - 后续凡是需要验证身份的敏感操作（改用户名、绑定邮箱、注销），都要支持邮箱 / 短信验证码（Logto verification-code 接口），不能只靠密码。
  - 用户名为空时，编辑弹层目前显示“未设置”，需确认是否引导用户补充。
  - 2026-11-19：绑定邮箱已覆盖只有 Apple 的用户：Logto 不认 Apple 验证记录，App 带 `acr_values=urn:logto:acr:1fa` 重新打开托管页（step-up），由托管页让用户重新登录并设置邮箱或密码。

## 账号安全与找回

- [ ] **绑定邮箱**：只有用户名和密码的账号忘记密码后无法找回；用 Account API 支持绑定 / 更换邮箱（需验证码）。
  - 2026-11-19 App 端已完成（`AuthConfig.isEmailAccountAvailable`），2026-11-20 线上也打开：
    - 设置 › 账号分组第一行新增「账号与安全」：用户名（只读）、Apple 是否关联、邮箱（打码显示，可绑定 / 更换）、是否设置密码；「注销芽豆账号」从设置页搬到这一页底部，流程不变。
    - 绑定 / 更换邮箱：先验证身份（有密码输密码 → 否则给当前邮箱发 `UserPermissionValidation` 验证码 → 只有 Apple 时走 OIDC step-up），再给新邮箱发码、校验，`POST /api/my-account/primary-email` 保存。身份验证记录只存内存，10 分钟过期后重新验证。
    - 登录页在 Apple 和「账号密码」之间加「邮箱登录」，直接进入托管页的邮箱输入页。
    - 登录额外申请 `email`、`identities` scope；之前登录的会话在「账号与安全」页提示重新登录一次。step-up 或重新登录时在托管页登了别的账号，直接退出登录（本机账本和同步绑定保留，不会同步到新账号）。
  - 2026-11-20 线上 Logto 升到 1.46.0（支持 step-up），按下面的清单配好，`AuthConfig.prod.isEmailAccountAvailable` 改为 true。
  - 待办：用 `yadoA-prod` 真机走一遍，再随下个版本上架。
- [ ] **修改密码入口**：「账号与安全」的密码行可设置 / 修改密码（`AccountCredentialChangeFlow` 的 `.password`，`AuthConfig.isPasswordChangeAvailable`），dev 和线上都已打开（线上 2026-11-20）。
  - 待办：用 `yadoA-prod` 真机走一遍。

## Logto 后台配置清单

邮箱登录和绑定邮箱依赖下面这些配置，dev 和线上都已配好。dev 的配置由 mini 上 `~/yado-dev/scripts/logto-setup.mjs` 下发；线上由云服务器 `/opt/yado/scripts/logto-setup.sh` 下发（脚本本体在 `/opt/yado/scripts/logto/`，SMTP 账号在 `/opt/yado/logto/smtp.env`），两边要保持一致，不要在管理后台手改。

- [x] **邮件连接器**：配一个邮件连接器（阿里云邮件推送或 SMTP），模板覆盖 SignIn / Register / ForgotPassword / BindNewIdentifier / UserPermissionValidation。没配时发验证码返回 501，App 提示「邮件服务暂未开通」。dev 已配（2026-11-19，阿里云邮件推送 SMTP，见 mini 上 `~/yado-dev/scripts/logto-setup.mjs`）；Gmail 会进垃圾箱，App 和 Logto 的验证码页都提示「没收到看看垃圾邮件箱」。邮件正文是 HTML，中英文各一套（写进 Logto 的邮件模板表，按 App 请求的语言挑），文案和版式在 mini 上 `~/yado-dev/scripts/email-templates.mjs`；线上用同一份模板，不带「DEV」标记，发件人 `no-reply@mail.yado1225.top`（2026-11-20，Apple 后台的 Email Sources 已登记这个域名，Apple 隐藏邮箱才收得到）。
- [x] **登录体验**：开启邮箱 + 验证码登录（登录页「邮箱登录」按钮、只有 Apple 的用户 step-up 后设置邮箱都靠它），注册允许用户名或邮箱（`signUp.identifiers = [username, email]`，`verify = true`，`password = true`：邮箱注册收完验证码还要设密码），邮箱找回密码。dev 已配（2026-11-19），线上已配（2026-11-20）。
- [x] **账户中心字段**：email = Edit，password = Edit（App 内设置 / 修改密码），social = Edit（App 内关联 Apple），username = ReadOnly，name / avatar 保持 Edit。dev 已配（2026-11-19），线上已配（2026-11-20）。
- [x] **关联 Apple 的回程**：Apple 授权完 form_post 到 Logto 的 `/callback/<连接器 ID>`，Logto 转成同路径的 GET，但不会跳回 App。云服务器 nginx 接住 `state` 以 `yadoa_` 开头的这个 GET，302 到 App 的 `<scheme>://apple-link?<原参数>`。dev 已配（Air 上 `~/yado-dev-tools/server/install-dev-proxy.sh`）；线上 2026-11-20 已加（`/opt/yado/nginx/conf.d/accounts.yado1225.top.conf`，跳 `com.yado.yadoa://apple-link`），线上 Apple 连接器 ID `iyxaim1nvvp792xmq1fjr`。Apple 开发者后台的 Services ID `top.yado1225.auth` 要登记 Return URL `https://<Logto 域名>/callback/<连接器 ID>`。

## 用户名修改（远期）

- 当前：App 内只读；dev 和线上 Logto 的账户中心 `username` 字段都已设为 `ReadOnly`（由上面说的配置脚本下发），防止绕过 App 直接调用 Account API 改名。
- Logto 本身不支持“修改冷却期”，只有 Off / ReadOnly / Edit 三档；webhook 只能事后通知，无法拦截。
- 若以后开放改名，走后端：Logto token 鉴权 → 校验冷却期（如 30 天一次）→ Management API 修改；上次修改时间存在用户不可写的位置（不要用对用户开放编辑的 `customData`）。
- 可考虑旧用户名保留一段时间不被他人注册，防止冒用。
- 改资料的 `LogtoAccountAPI.updateProfile`（含没被调用的 `username` 参数）已删掉，昵称和头像都走 yado_hub；以后开放改用户名也走后端。`verifyPassword` 仍用于绑定邮箱前验证身份。

## 体验与细节

- [ ] “我的”页页头在昵称下方显示 `@username`，用户名只读后这是用户唯一能看到登录名的地方。
- [ ] 头像加缓存：`ProfileAvatarView` 使用 `AsyncImage`，没有持久缓存，每次进入页面都重新加载并闪一下占位图。
- [x] OSS 旧头像清理：换头像改由 yado_hub 保存后，hub 换头像时会删掉这个用户以前的头像文件，注销时删掉全部头像（2026-12-14）。
- [ ] Logto Console 中用户头像不显示（旧流程写进 Logto 后 App 里显示正常、Console 里不显示，没查完）：优先排查 OSS 防盗链（Referer 白名单）、跨域或 CSP。
- [ ] 登录页加载失败时被归为“用户取消”而不提示（`AuthStore.isUserCancellation` 已记录的局限），可考虑在登录前检查网络可达性。
