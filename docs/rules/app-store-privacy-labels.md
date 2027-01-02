# App Store 隐私标签与数据清单

芽豆账本上传到我们服务器或第三方的全部数据，以及它们在 App Store Connect「App 隐私」问卷里怎么填。

三处要保持一致，任何一处变了，另外两处一起改：

| 位置 | 内容 |
| --- | --- |
| `yadoA/PrivacyInfo.xcprivacy` | 隐私清单：收集的数据类型、required-reason API |
| App Store Connect › App 隐私 | 隐私标签，按本文第二节填写 |
| yado_run `src/content/legal/yadoa/` | 隐私政策、第三方信息共享清单（`https://my.yadoapp.top/zh/legal/yadoa/privacy/`，旧域名 `my.yado1225.top` 保留给已发布版本） |

**什么时候要改：** 新增一种上传到服务器的数据、新接一个 AI 服务商或 SDK、用到新的 required-reason API（文件时间戳、开机时间、磁盘空间、键盘列表、UserDefaults）。

整理日期：2026-11-15，依据当时 `dev` 上的代码（含 App 内注销、意见反馈附带诊断、应用锁）；2026-11-22 补上 App 内购买点数；2026-11-23 补上出口合规；2026-12-03 按订阅管理、两套服务器和 OpenRouter 复核，第二节的勾选项不变；2026-12-08 补上未登录试用 AI 记账（试用设备 ID、Apple DeviceCheck），第二节的勾选项不变，但 App Store Connect 要由维护者按第二节末尾的说明复核一遍。2026-12-11 补上订阅图标查询（订阅名和地区发给 yado_ai，可能交给 AI 服务商认名字），归在『其他财务信息』里，第二节勾选项不变；隐私政策和第三方信息共享清单要由维护者补上这一条。2026-12-14 头像、昵称改为交给 yado_hub 保存，广州服务器先经阿里云内容安全审核，正式包也能换头像；头像早已归在「照片或视频」、昵称归在 Logto 资料里，第二节勾选项不变；隐私政策和第三方信息共享清单要补上阿里云内容安全（只在广州服务器、只审头像图片和昵称），以及存头像的对象存储（广州用阿里云 OSS，美国用腾讯云 COS）。

**服务器在哪：** 登录时按 App Store 地区分流，中国大陆的账号连广州（`cn-*.yado1225.top`），其他地区连美国（腾讯云，下表里的域名）。两套各自独立，数据不互通。未登录试用 AI 记账时按同一套规则判断连哪套，但不存成登录用的地区。

## 一、数据从哪来、到哪去

基本记账不登录也能用，数据只在本机 SwiftData 里，不上传。下面这些除了「AI 免费试用」都需要登录，而且大多由用户主动触发。

| 功能 | 上传的数据 | 去向 | 何时发生 | 代码位置 |
| --- | --- | --- | --- | --- |
| 登录 | Logto 账号 ID（`sub`）、昵称、头像地址；Apple 登录时 Apple 提供的姓名和邮箱（可能是中转邮箱）；邮箱注册时填的邮箱 | 自建 Logto（`accounts.yado1225.top` 或 `cn-accounts.yado1225.top`） | 用户点登录 | `Features/Auth/` |
| 修改资料 | 昵称；头像图片（App 裁成 512×512 的 JPEG） | yado_hub（`hub-api.yado1225.top` 或 `cn-hub-api.yado1225.top`）：头像图片存进对象存储（广州服务器用阿里云 OSS，美国服务器用腾讯云 COS），再用 Management API 把昵称、头像地址写进 Logto；广州服务器上 hub 先把头像图片和昵称交给阿里云内容安全审核，没通过的不保存（美国服务器不审）。换头像时删掉以前的头像文件 | 用户主动修改 | `Features/Profile/ProfileEditView.swift`、`Features/Profile/ProfileAPI.swift`、`Features/Profile/Avatar/` |
| 云同步 | 账户（名称、备注、卡号后四位、期初余额、币种）、流水（金额、分类、备注、日期、对方账户）、分类、默认账户、周期规则、订阅（名称、金额、周期、扣款账户等）、小账本（名字、算不算进每月、哪些流水在里面）；App 随机生成的设备 ID | yadoA_be（`yadoa-api.yado1225.top`），服务器上加密保存（密钥在服务器，服务器自己能解开，**不是端到端加密**） | 默认关闭，用户开启后自动同步 | `Features/Sync/`、`Persistence/Sync/` |
| AI 记账 | 说的话转成的文字或打的字、图片、账户列表（名称、类型、余额、是否停用）、分类列表、记住的习惯（商家最多 40 条、付款方式最多 20 条，和用户给它们定的分类、账户，不含金额和日期；付款方式只在有图片时发）、对话上下文（含查到的流水、周期规则和订阅）、当前时间和时区、App 语言 | yado_ai，再转发给 AI 服务商（美国用 OpenRouter，广州用阿里云百炼或 DeepSeek 开放平台，见共享清单）；不转发账号 ID | 用户每次发起 | `Features/Voice/API/VoiceSessionContract.swift` |
| 赞踩和「帮忙改进 AI」 | 赞或踩、原因、输入方式、档位、语言、App 版本；用户打开开关（或点踩时答应附上）后，另有 AI 记错的那一句、AI 记成什么、用户改成什么、当时能选的账户和分类。自己起的账户名、卡号、电话在手机上先遮掉，不带余额、图片和账号 | yado_ai：不记是谁交的，句子 30 天后删，由 AI 服务商（和 AI 记账同一家）改写成练习题 | 用户点赞踩；开关默认关，打开后 AI 记完 24 小时内用户自己改掉或撤销时 | `Features/AI/Improve/` |
| AI 免费试用（未登录） | 和「AI 记账」相同的内容；另外带 App 随机生成的试用设备 ID（存在钥匙串里，只在本机，重装不变）和 Apple DeviceCheck 令牌 | yado_ai：按设备 ID 数这台设备还剩几次（每台设备 5 次），DeviceCheck 令牌交给 Apple 校验是不是真实设备；不关联任何账号 | 未登录的用户每次发起，以及语音区域出现时查一次剩余次数 | `Features/AI/GuestAITrial.swift`、`Features/AI/GuestAITrialStore.swift` |
| AI 点数、签到 | 点数获得和消耗记录（时间、功能、模型档位、点数）、签到日期与连签天数、连签礼包的获得和打开记录、每次请求的不可还原输入指纹 | yado_ai | 使用 AI、点签到、开礼包时 | `Features/AI/AIBillingAPI.swift` |
| 订阅图标 | 订阅名称（只有名字，不含金额、日期等）和 App Store 地区代码；点「图标不对」时报告该订阅名和地区代码；下载图标库名单不带用户数据 | yado_ai：先查自己的图标库，查不到去 Apple App Store 搜索，必要时把名字交给 AI 服务商认（和 AI 记账同一家）；图标图片从 Apple 图片 CDN（mzstatic.com）下载 | 登录后打开订阅页时自动查还没查过的名字（找到的 30 天、没找到或说过不对的 1 天后再查），打开订阅页或编辑页时按时更新图标库名单（没登录也更新，不带账号），用户点「图标不对」时；离线模式不发 | `Features/Subscriptions/SubscriptionServiceIcon.swift`、`Features/Subscriptions/SubscriptionIconCatalog.swift` |
| 购买点数 | App 内购买的交易（Apple 签名的 JWS：交易编号、商品、购买时间、环境、appAccountToken）；服务端保存交易编号、商品、购买与退款时间、点数和随机生成的 appAccountToken。付款由 Apple 处理，收不到卡号和 Apple 账号 | yado_ai；Apple 的购买、退款通知也直接推给 yado_ai | 用户购买、App 启动补传、Apple 推送 | `Features/AI/AIPointsShop.swift`、`Features/AI/AIStoreKitClient.swift` |
| 意见反馈 | 反馈文字；App 版本、系统版本、设备型号、App 语言；**用户打开开关时**附带最近最多 5 份 MetricKit 崩溃、卡顿、磁盘写入报告 | yado_hub（`hub-api.yado1225.top`） | 用户发送反馈 | `Features/Feedback/`、`Features/Diagnostics/` |
| 服务器日志 | IP 地址、时间、接口、结果、耗时；部分服务记账号 ID 和设备 ID | 各后端 | 每次请求 | 各后端 |

**不上传的：** 语音音频（只在本机转文字；不支持离线识别的设备由 iOS 直接发给 Apple，我们收不到）、AI 对话记录（本机保存 90 天）、搜索记录、导出的备份文件、提醒设置、应用锁（面容 ID / 密码验证完全由系统 LocalAuthentication 在本机完成，App 拿不到面容或指纹数据，只知道通过与否；开关和上锁时长只存在本机 UserDefaults，不上传任何数据）。

**没有：** 第三方统计、崩溃收集、广告、推送 SDK；IDFA；跨 App 追踪。

## 二、App Store Connect 怎么填

第一个问题「你或你的第三方合作伙伴是否从此 App 收集数据？」选 **是，我们从此 App 收集数据**。

每种数据类型都按同样的三问回答：

- **用途：** 只勾「App 功能」；「其他财务信息」「其他用户内容」再勾「分析」（赞踩和「帮忙改进 AI」），「产品交互」也再勾「分析」（1.8 起，公告有多少人看了、点了哪个按钮）；
- **是否与用户身份关联：** 是（登录后的请求都带登录凭证，能对应到账号；未登录试用 AI 的请求不关联账号，但同一种数据登录后也会收集，所以整体仍按「关联」申报）；
- **是否用于追踪：** 否。

要勾选的数据类型：

| App Store Connect 分类 | 数据类型 | 对应的数据 |
| --- | --- | --- |
| 联系信息 | 姓名 | 昵称、Apple 登录提供的姓名 |
| 联系信息 | 电子邮件地址 | 邮箱注册时填的邮箱、Apple 登录提供的邮箱（都存在 Logto；验证码邮件经阿里云邮件推送发出） |
| 财务信息 | 其他财务信息 | 同步的账本（含订阅）；AI 记账时发送的账户余额、流水和订阅、查订阅图标时发送的订阅名 |
| 用户内容 | 照片或视频 | 发给 AI 的图片；头像 |
| 用户内容 | 客户支持 | 意见反馈 |
| 用户内容 | 其他用户内容 | 发给 AI 的文字 |
| 标识符 | 用户 ID | Logto 账号 ID |
| 标识符 | 设备 ID | 云同步的设备 ID；未登录试用 AI 记账的设备 ID（只用来数试用次数，不关联账号） |
| 购买项目 | 购买历史 | App 内购买点数的记录 |
| 使用数据 | 产品交互 | AI 点数记录、签到；公告的查看、点按和领取记录 |
| 诊断 | 崩溃数据 | 反馈附带的崩溃报告 |
| 诊断 | 性能数据 | 反馈附带的卡顿、磁盘写入报告 |
| 诊断 | 其他诊断数据 | 反馈里的 App 版本、系统版本、设备型号 |

**不勾的及原因：**

| 数据类型 | 原因 |
| --- | --- |
| 付款信息、信用信息 | 内购的付款由 Apple 完成，我们收不到付款信息；卡号后四位是用户记在账本里的内容，算在「其他财务信息」 |
| 位置（精确、粗略） | 不读定位；服务器日志里的 IP 只用于安全和排障，不用来推算位置 |
| 音频数据 | 语音只在本机或由 iOS 交给 Apple 转文字，我们只收到文字 |
| 搜索历史 | 记账搜索记录只存在本机 |
| 通讯录、健康与健身、浏览历史、敏感信息、其他数据 | 不收集 |
| 广告数据、其他使用数据 | 没有广告，不做统计 |

**未登录试用 AI 记账（2026-12-08）：** 新增的试用设备 ID 归在已勾选的「标识符 › 设备 ID」里，未登录时发给 AI 的内容归在原有的几项里，所以勾选项不变。但这部分由维护者在 App Store Connect 网页上自己确认：打开「App 隐私」，核对「设备 ID」仍为「App 功能、关联、不追踪」，没有需要新增的类型后重新发布隐私信息；隐私政策和第三方信息共享清单也要写上试用设备 ID 和 Apple DeviceCheck。

**隐私政策网址**（App 信息页，按语言分别填）：

- 简体中文：`https://my.yadoapp.top/zh/legal/yadoa/privacy/`
- 英文：`https://my.yadoapp.top/legal/yadoa/privacy/`

**许可协议（EULA）：** 保留 Apple 标准 EULA 即可，不用自定义。我们的用户协议在 App 内（登录页、设置 › 关于）和网站上提供，里面已包含 Apple 要求的最低条款。

**用户隐私选择网址（可选）：** 不填。

## 三、隐私清单（PrivacyInfo.xcprivacy）

| 项目 | 取值 | 依据 |
| --- | --- | --- |
| `NSPrivacyTracking` | false | 不追踪 |
| `NSPrivacyTrackingDomains` | 空 | 不追踪 |
| `NSPrivacyCollectedDataTypes` | 第二节表里的 13 项，全部关联用户、不追踪、用途 App 功能；设备 ID（`NSPrivacyCollectedDataTypeDeviceID`）包括云同步的设备 ID 和未登录试用 AI 的设备 ID，同一种类型只申报一次，按关联填 | — |
| UserDefaults | `CA92.1`：只读写本 App 自己的偏好（应用锁的开关和上锁时长也属于这一类，所以 `PrivacyInfo.xcprivacy` 不用改） | 各处 `@AppStorage` / `UserDefaults.standard`，没有 App Group |
| 文件时间戳 | `C617.1`：读取 App 容器内文件的时间 | `Features/Diagnostics/DiagnosticStore.swift` 读诊断文件的修改时间来排序、清理 |

没有用到开机时间、磁盘空间、键盘列表这几类 API。第三方 SPM 包（Logto Swift SDK、JOSESwift、KeychainAccess）都不在 Apple 要求自带清单的常用 SDK 名单里。

**验证：** Xcode › Product › Archive，在 Organizer 里右键归档 › Generate Privacy Report，报告里应列出上面的数据类型和两类 API，没有缺项。

## 四、上架前还要对上的事

这些是隐私政策已经承诺、或上架时要向 App Store 申报的事，要在上架前确认：

- ~~yado_ai 的模型从魔搭切到阿里云百炼，与共享清单一致~~（2026-12-10 已切到百炼，共享清单和隐私政策去掉了魔搭）；
- 首次使用 AI 记账前单独征得同意（共享清单里写了「首次使用前会单独征得你的同意」）；
- **「帮忙改进 AI」和赞踩上线时要改标签**：类型不变（「其他财务信息」「其他用户内容」早就申报了），App Store Connect 里这两种的用途除了「App 功能」再勾上「分析」；`PrivacyInfo.xcprivacy` 已经一起加上。内容本身不带账号，但同一种数据 AI 记账时是关联的，所以仍按「关联」报；
- ~~中国区首次启动的隐私政策同意弹窗~~（已完成 2026-11-12：系统地区为中国大陆时首次启动先出同意卡，同意前不发任何请求，不同意进入离线模式；见 `Features/Legal/PrivacyAgreementStore.swift`）；
- ~~Logto 托管登录页填上用户协议和隐私政策链接~~（2026-12-03 决定不填：Logto 是 yadoA 和 yadoI 共用的，`termsOfUseUrl`、`privacyPolicyUrl` 只能设一个全局地址，填 yadoA 的会出现在 yadoI 的登录页上；App 自己的登录页（`SignInView` 的 `auth.sign_in.agreement`）已经在打开 Logto 之前列出用户协议和隐私政策。以后要填，先让自定义登录页按 `app_id` 选各产品的地址）；
- ~~出口合规：在 Info.plist 声明 App 只用豁免类加密~~（已完成 2026-11-18：`yadoA-Info.plist` 声明 `ITSAppUsesNonExemptEncryption` 为 NO（`<false/>`），Debug、DebugProd、Release 都用这份 plist，上传构建后不用再在 App Store Connect 回答出口合规问题；依据：网络只走系统 HTTPS（URLSession / TLS），登录凭证由 Logto Swift SDK 存在系统 Keychain；CryptoKit 只用来算 SHA256 摘要（`SyncPayloadCoder` 的同步载荷摘要、周期规则和分类的固定 ID），不加密任何数据（2026-12-14 删掉了 `OSSRequestSigner` 的 OSS V4 签名，头像改由 yado_hub 存进对象存储）；现有 SPM 依赖 Logto Swift SDK（带 JOSESwift、KeychainAccess）只用来校验登录令牌签名和存取凭证，属于认证用途；没有自带或自己实现的加密算法，属于豁免。以后引入自定义加密（例如同步做端到端加密、用 CryptoKit 的 AES / ChaChaPoly 加密数据、新接入带加密算法的第三方库）时，要重新评估这个键，必要时改为 YES，并在 App Store Connect 提交出口合规文件）。
- 上架页文字、App 信息、年龄分级和中国大陆合规的填写内容见 [listing.md](../appstore/listing.md)；文案里的承诺和隐私政策、用户协议的一致性也在那里核对。
