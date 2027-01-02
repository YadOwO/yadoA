# 项目通用规则

本文件适用于整个仓库。后续新增规则统一记录在这里。

## Git 提交

- 本项目提交或推送代码时，不使用 `wb-commit` 技能；按照本仓库自身的 Git 约定执行。

## 测试与验证

- 代码改完即可交付，不主动执行编译、单元测试或 UI 测试（如 `xcodebuild build/test`、启动模拟器）；验证由开发者本人完成。
- 例外：yado_agents 里 agentd 的 testflight 流程可以在它自己的 worktree 里 Archive（Release，scheme `yadoA-prod`）并导出上传 TestFlight，这会编译；其他场景（包括 review、一次实现、对话里的 agent）照旧不主动编译、不跑测试。
- 仍需同步维护受影响的测试代码（新增或更新断言），只是不运行；交付时说明哪些内容未经验证、建议重点测试什么。
- 只有在开发者明确要求时才运行测试。

## 环境与构建配置

- 环境只有两套：dev（Mac mini 上的整套服务，独立的 Logto、数据库和各后端，经 `dev-*.yado1225.top` 这组公网域名访问）和线上。由构建配置在编译时决定，见 `Features/Auth/AppEnvironment.swift`。

  | 配置 | 环境 | Bundle ID | 图标 | Scheme | 用途 |
  | --- | --- | --- | --- | --- | --- |
  | Debug | dev | `top.yado1225.yadoA.dev` | `AppIconDev` | `yadoA` | 日常开发、测试 |
  | DebugProd | 线上 | `top.yado1225.yadoA` | `AppIcon` | `yadoA-prod` | 断点排查线上问题 |
  | Release | 线上 | `top.yado1225.yadoA` | `AppIcon` | 各 Scheme 的 Archive | 出包（TestFlight 和上架是同一个包） |

- dev 包靠图标区分：`AppIconDev.icon` 是 `AppIcon.icon` 的副本，换成蓝色背景、右上角加黄色「DEV」丝带。改正式图标时同步改这份副本。显示名两个包相同，因为 `InfoPlist.xcstrings` 按语言给 `CFBundleDisplayName` 定了值，会盖过构建设置。
- App 名（芽豆账本 / 芽豆帳本 / Yado Asset）只写在 `Localizable.xcstrings` 的 `app.name` 一条里，其他文案写 `{app}`，`AccountLocalization.string` 取文案时替换（`AppNameLocalizationTests` 会拦直接写名字的文案）。系统直接读的文案没法用占位符，改名时另外改：`InfoPlist.xcstrings`（桌面名称、权限说明、备份文件类型名）和 `shortcut.screenshot.description`，以及英文分单复数的 `account.delete.summary.yadoa.synced_records`，还有控制中心按钮说明 `widget.control.newEntry.description`、`widget.control.voice.description`（主 App 的 `Localizable.xcstrings` 和 `yadoAWidgets/Localizable.xcstrings` 各一份）。

- 登录、各后端地址、本机数据整套跟着环境走：dev 包和线上包是两个 App，数据各一份，不要做"同一个包里切环境"。
- 随环境变化的值只放在 `AuthConfig` 的 `dev` / `prod` 两套取值里，业务代码读 `AuthConfig.xxx`，不要在别处写死地址或自己按环境分支。
- 开发机上不跑后端：dev 的服务都在 Mac mini 上，App 里没有"改连本机服务"的开关，不要再加。
- 新增构建配置必须带 `ENV_DEV` 或 `ENV_PROD` 标志，否则编译失败。
- 支持 iPhone 和 iPad：App、两个测试 target 和小组件的 `TARGETED_DEVICE_FAMILY` 都是 `1,2`。iPad 支持一旦随版本发布，后续版本就不能再去掉。
- iPhone 只用竖屏：`INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone` 只有 `UIInterfaceOrientationPortrait`，不要恢复横屏。iPhone Duo 内屏不受这条竖屏锁定约束，见下一节，这不算"恢复横屏"。
- iPad 四个方向都开（`_iPad` 写全四个），也不设 `UIRequiresFullScreen`：iPadOS 26 起窗口能随意拉伸，锁方向、锁全屏都不再管用。
- 只开一个窗口：`yadoA-Info.plist` 里 `UIApplicationSupportsMultipleScenes` 是 `false`，工程里不要再设 `INFOPLIST_KEY_UIApplicationSceneManifest_Generation`（设成 YES 会生成多窗口的声明，盖掉这条）。两个窗口各有一份页面状态，同时改同一本账容易出错；要开多窗口先和维护者确认。

## iPhone Duo（折叠屏 iPhone）

- iPhone Duo 是 iPhone，`userInterfaceIdiom` 是 `.phone`，走 iPhone 的设置（竖屏锁定、麦克风放 Tab Bar 附属栏）。
- 本节讲宽屏的规则（两栏、限宽、工具栏按钮、少写死尺寸、尺寸变化时保留状态）同样适用于 iPad：iPad 旋转、调整窗口大小，和 Duo 开合是一回事。iPad 上 `userInterfaceIdiom` 是 `.pad`，但除了麦克风放哪（`VoiceMicPlacement.usesCornerDock`：iPad 的 Tab Bar 在顶部，语音区域整个挂在每个 Tab 内容区的右下角，两栏时横跨两栏，见 `voiceCornerDock(isShown:)`）以外，布局不按设备判断。
- 用 Xcode 27.1 及以上出包，App 在 Duo 上自动铺满全屏：
  - 外屏比普通 iPhone 更宽更矮，宽度是 compact；系统会把导航栏、工具栏和 Tab Bar 放到屏幕侧边竖排。
  - 内屏的宽高都是 regular，而且不管 App 的竖屏锁定，横着展开时 App 会被拉成横宽的样子。
  - 内屏还能和别的 App 左右分屏，这时宽度又会变窄。
- 布局只按可用宽度和尺寸类型判断：不要按屏幕方向、`userInterfaceIdiom` 或 `UIScreen.main` 做布局决定。
- 开合是同一个窗口变大变小，不是重启；页面状态（填到一半的表单、当前月份、导航路径）在开合前后必须保留。
- 记账、账户、"我的"三个 Tab 在宽屏上是左右两栏：左边一级页面，右边二级页面；内屏竖着时宽度不够，仍是单栏。图表 Tab 保持单栏。
  - 这三个 Tab 在所有 iPhone 上都用同一个分栏容器 `TabSplitNavigation`（`Features/App/TabSplitNavigation.swift`，合上时系统把它收成一层层的导航，和普通 iPhone 一样），不要改回只在展开时才换成分栏：换容器会重建页面，开合一下填到一半的内容就没了。展开的宽度门槛和语音麦克风的显示规则在 `TabSplitLayout` 里。
  - 导航路径仍是唯一状态：路径第一项显示在右栏，后面的项在右栏里继续往下推，拆分规则在 `TabSplitPath`。新增路由要实现 `TabSplitRoute.hasOwnBottomBar`：页面自带贴底操作栏时为 `true`，两栏时右栏是它就收起麦克风。
  - 一级页面上的入口用 `TabRouteLink(value:)`，两栏时换掉右栏；不要直接写 `NavigationLink(value:)`，否则宽屏时会越叠越深。二级页面里的入口照常用 `NavigationLink(value:)`。
  - 右栏根页面要关掉自己（例如删除、保存后）时，先取环境里的 `tabDetailClose`，取不到再用 `dismiss()`：两栏展开时 `dismiss()` 对右栏根页面没有效果。
- 单栏页面在宽屏上用 `readableContentWidth(sideMargin:)`（`Components/ReadableContentWidth.swift`）把滚动内容限制在约 620pt 居中，背景照样铺满；分组列表（`List`）用 `readableListWidth()`，不要给列表用前者（iPad 上列表内容会整体偏左）；表单页沿用 `.frame(maxWidth: 620)`。
- 工具栏按钮一律同时给标题和 SF Symbol（`Label(标题, systemImage:)`），只有文字或自定义视图的按钮系统不会竖排；只负责关闭弹层的按钮放 `.cancellationAction`、用 `xmark`。键盘上方（`.keyboard`）的按钮不受影响。
- 少写死尺寸；确实要固定尺寸的动画舞台，空间不够时整体等比缩小。
- Duo 专用的新 API（`ReservedRegion`、`ArrangementView`、工具栏竖排相关的修饰符等）是 iOS 27.0 / 27.1 才有的，按下一节要求加 `#available`。
- 改到布局时，用 Xcode 设备中心里的 iPhone Duo 模拟器看合上、打开、半折、旋转和左右分屏几种状态；iPad 模拟器看横竖屏和窗口拉窄。

## 系统版本兼容

- 截至 **2026-09-30**，当前最新系统版本为 **iOS 27**；开发与适配时应同时考虑 iOS 27、iOS 26 和最低支持版本 iOS 18。
- 本项目最低支持 **iOS 18**，所有功能必须在 iOS 18 上可编译、可运行。
- **鼓励使用 iOS 26 及更高版本的新 API**（如 Liquid Glass 系列 `glassEffect`、`GlassEffectContainer`、`tabBarMinimizeBehavior`、`scrollEdgeEffect`、`FoundationModels` 等），让高版本系统拿到更好的体验。
- 使用高版本 API 时必须做可用性判断与降级处理，保证 iOS 18 上有可接受的等价表现（可以是简化效果或原生替代方案，但不能崩溃、不能功能缺失）：
  - Swift 代码按 API 实际引入版本判断，例如 `if #available(iOS 27, *) { ... } else { ... }` 或 `if #available(iOS 26, *) { ... } else { ... }`；
  - SwiftUI 修饰符用条件包装（如自定义 `ViewModifier` + `@available` 分支）或 `if #available` 分支返回不同视图，不要直接裸调用。
- 禁止的只是**无降级分支的裸调用**，以及为了用新 API 而抬高工程最低版本。
- 新增依赖或 SPM 包前，需确认其 deployment target 不高于 iOS 18。
- 工程 `IPHONEOS_DEPLOYMENT_TARGET` 应保持为 18.x，不得随 Xcode 升级被自动抬高。
- 底部导航固定为记账、图表、账户、“我的”四个一级入口，不再设搜索 Tab；记账搜索是记账页右上角进入的二级页面。启动页面对应的 Tab 排第一，“我的”始终在最右。
- “我的”一级页面只放两个手绘框：账单 / 预算 / 订阅 / 周期记账四个图标一排，下面 AI 点数、数据与同步、记账设置、设置、意见反馈；没开会员的人中间多一张开通会员的卡片。要安静、一屏看完，不再往上加行、加框、加小字。新的设置项按用途放进二级页：怎么记账放「记账设置」（`BookkeepingSettingsView`），数据存在哪、导入导出放「数据与同步」（`DataSettingsView`），其余放「设置」（`SettingsView`）；每日签到的入口在 AI 点数页，更多芽豆产品在「设置」的「关于」。
- “我的”页的现状由图标自己说（`ProfileToolsLook`、`ProfileToolIcons`），图标说了右边就不再写字；读屏照样念出来，不念金额（这页没有显示金额的开关）。只有变过的图标才动，从左到右错开，动一次就静下来。红勾只表示「有自动记的账、订阅扣费还没看过」（`RecurringEntryNews`），点进去要指出是哪几笔，看过就收起；「好了」用墨色的勾。

## 多语言与外观适配

- 所有面向用户的文案必须支持本地化，使用 iOS 原生本地化资源，不直接硬编码仅适用于单一语言的文案。
- 新增面向用户的文案要同时提供 en、zh-Hans、zh-Hant 三种；繁体用台湾通行的说法（帳戶、記帳、資料、設定、登入等），不要只做逐字转换。`LocalizationCompletenessTests` 会检查三种语言是否齐全。
- 所有界面必须同时适配浅色和深色外观；优先使用系统语义色或在 Asset Catalog 中配置的动态颜色，避免写死只适用于单一外观的颜色值。
- 实底的胶囊主按钮用 `InkCapsuleButtonStyle`（`Components/InkCapsuleButtonStyle.swift`）；其他实底按钮、选中的实底标签用 `accentColor` 做底、`onAccent` 做字（或 `onAccentForeground()`），不要用 `Color.primary` 配 `systemBackground`：iOS 26 起半屏弹层是玻璃底，系统会把 `Color.primary` 的实底压暗，按钮几乎看不见。
- 按钮不可点时换成灰底灰字，不要用 `.opacity` 整体变淡：`.plain` 样式会自己再淡一次，叠起来字看不见。
- 自己写的弹层内容要铺 `paperPage()`，不要露出系统玻璃底。
- 手绘线条歪多少统一在 `HandDrawnStyle`（`Components/HandDrawnShapes.swift`）里调，全 App 和小组件一起生效；新画手绘图形也从这里取值，不要在页面里写死幅度。

## 一级页面的留白和装饰

- 首屏先给正事：记账页的提醒（登错账号、订阅扣费、礼包、罐子）写在汇总框底下的小纸条上（`HomeHintSlip`），不另占一整行；新加提醒走 `HomeTopHint`，同时只写一样；每样都要能点「×」收起，也要有自己停下来的时候，收起后当天安静（`HomeHintDismissals`）。
- 账号、购买出了问题，只有用户自己有办法解决的才上小纸条（`AccountMismatch`），断网、服务端出错不上；点开说清原因和步骤，同一种收起 3 次就不再写。
- 图表页的趋势图把最高那天画到顶；个别特别大的日子断开画、旁边写真实金额，规则在 `ChartTrendScale`。
- 收紧一级页面的间距前，先对照框上的装饰：胶带、垫纸和缝线（启动页）、会员印、预算的豆子都伸出框外，各占多少在 `StartPageDecorationLayout`。圣诞的彩灯只挂账户页；记账页框底要贴纸条，不挂。
- 列表的行（`List`）和滚动视图的顶边会裁掉伸出去的内容。列表里有东西伸出框外时，让那一行多伸一截、列表再提回来（见 `AccountSummaryRowLayout`），不要靠加留白，也不要去关列表格子的裁剪：内容一变系统就悄悄开回来（2026-12 在 iOS 27 上看到）。画好要在真的页面上截图看，iOS 18、26、27 都要看：单独画出来看不出缺一截，同一个写法在 iOS 18 上还可能整段不显示。

## 节日皮肤

- 显示哪个皮肤、到哪天由管理后台（yado_console「皮肤」）指定，美国和大陆两台服务器分开设；什么都没选就什么都不显示。App 里不写日期，也不给用户开关。
- 皮肤画在 App 里，后台只能选已经画好的：`AppSkin` 的代号要和 yado_hub `modules/skins/schemas.ts` 的 `SKIN_IDS`、yado_console `modules/skins/api.ts` 一致，发布后不能改名。
- App 打开、回到前台时问一次（`AppSkinStore`），记在本机；没联网用上次的，从没问到过、不认识代号、过了最后一天都不显示。
- 页面只读环境值 `appSkin`，用 `skinBoxDecoration`、`skinAvatarHat` 挂装饰。加新皮肤：`AppSkin` 加一项，在 `SkinDecoration.swift` 里补上框顶和帽子，颜色只用 `DecorationPalette` 和账本红、绿。
- 装饰叠在框上，不改框本身的大小。挂着皮肤时框连同下面的内容整体往下让一点（`SkinDecorationLayout.topGap`，每个皮肤按自己伸出框顶多高单独定），不和上面的标题、按钮挤在一起；没有皮肤时一点不挪。让开以后还碰到别的内容，就挪装饰或不挂，不再加留白。
- 开发时在「开发 › 外观」里固定用某一个看样子；UI 测试加启动参数 `--ui-testing-skin-<代号>`。

- 灵动岛下面藏着一枚落款，截屏时才看得到（`Features/App/IslandSignature.swift`）。系统没有公开灵动岛的位置，按机型记在 `DynamicIslandGeometry.pixelFrames`；出带灵动岛的新 iPhone 时补一行实测值，没补之前那台机器上不显示。iPad 和 iPhone Duo 不显示，不要补进表里。拍宣传素材（`--appstore-scene`、`--promo-record`）时不显示。

## 更新说明与升级介绍

- App Store Connect 的「此版本的新增内容」会原样显示在 App 的「发现新版本」弹窗里，一律写成轻负担的样子：一个功能一行、一句短话，只说有什么，不讲怎么用，不写设置路径和规则细节；小修小补合成一句或不写。
- 升级后弹一次的功能介绍弹层也照这个风格。
- 各版本的文案和细则在 `docs/appstore/listing.md`（「更新说明怎么写」）。

## 登录凭证

- 取 access token 只走 `AuthStore` 的 `accessTokenFor…()`，不要直接调 Logto SDK：它不排队，同时换两次 token 会让整个登录作废、App 自己退出。
- 只有服务器明确说登录无效才能退出登录，断网、超时、5xx 都不算。原因和细则见 `docs/rules/login-session-rules.md`。

## 公告

- 管理后台（yado_console「公告」）发布、存在 yado_hub，打开 App 时弹出：新功能、通知、祝福、礼物。代码在 `Features/Announcements/`，版式照 `docs/prototypes/2026-12-23-announcement.html`。
- 一次打开最多弹一个：需要更新（426）> 公告 >「发现新版本」> 截图记账介绍。新加启动后自己弹的东西，要先看 `AnnouncementStore.shared` 的 `isDeciding` 和 `hasPresentedThisVisit`。
- 每条只自己弹一次，弹过以后靠首页汇总框底下的小纸条（`AnnouncementStore.hint`），点了重新打开：
  - 带礼物的没领就关掉：写到领到或结束为止；点「×」只收起今天。
  - 别的公告弹出 2 秒内没点按钮就划掉（`quickSwipeLimit`），当作没看到：纸条上写它的标题，再打开过、点「×」、满三天或公告结束就不再写。点了任何按钮的（再快也算）、过了 2 秒才划掉的，都算看到了，不写。
- 「知道了」（`acknowledge`）和划掉（`swipe`）分开报给 yado_hub；`dismiss` 是老版本报的，分不清。
- 点控制中心按钮或小组件来记一笔的，记的时候不弹公告，记上以后再弹；正常打开的也避开正在说话、等结果的时候（`AppUpdateNotice.entryVisit`、`AnnouncementStore.isVoiceInUse`）。
- 新功能用公告介绍，不再为某个功能单独写一次性的介绍弹层。
- 「去看看」能打开的页面在 `AnnouncementPage`，新加时同步 yado_console 的 `APP_PAGES`，写明从哪个版本开始支持。
- 礼物里送的会员只有会员功能，不带每月点数（那是订阅时额外送的），要送点数单独填；正在订阅的人天数先存着（`savedGiftDays`），订阅结束后由 yado_ai 接上，App 不自己算。
- 看过哪些只记在本机；登录用户看到了、点了什么会报给 yado_hub，没登录的只报总数，不带账号和设备标识。

## 银行和钱包的名单

- 名单、名称、各地区的排列和 logo 以 yado_ai 下发的为准（`modules/yadoa/account-institutions/institutions.ts`，App 里是 `AccountInstitutionCatalog`）；App 自带的一份（`Models/AccountTemplateCatalog.swift`、`AccountType.swift` 和 Asset Catalog）只在没取到时兜底。加机构、改名称和顺序都改 yado_ai，不用发新版。
- 查模板一律用 `AccountTemplate.template(id:)`、`templates(for:region:)`、`all`，会自己选用哪份；`builtIn` 只有自带的。画标志用 `AccountInstitutionCatalog.shared.brandImage(named:logoFile:)`，不要直接写 `Image(brandImageName)`。
- 发布过的编号只能加、不能删也不能改，两边都一样。
- 股票、基金和各类型的「其他」只在 App 里。
- 界面上按 `AccountCategory` 分类：信用支付（花呗、白条、月付）单独一类，存的类型仍是 `creditCard`，靠模板的 `isPayLater` 区分。不要给它加新的 `AccountType`：旧版本不认识，会把欠款算成资产。余额方向这些规则照旧看 `AccountType`。
- 跑测试和 UI 自动化时只有自带的。

## 「怎么退订」的做法

- 步骤和提醒以 yado_ai 下发的为准（在 yado_console「App 内容 → 怎么退订」改，App 里是 `UserSubscriptionCancelGuideCatalog`）；字符串目录里的 `subscription.guide.*` 只在没取到时兜底，不用跟着改。
- 按钮（打开哪个 App 或网页）只在 App 里，见 `UserSubscriptionCancelGuide`。
- 跑测试和 UI 自动化时只有自带的。

## 多账本

- 规则见 `docs/rules/small-ledger-rules.md`。共用查询 `AccountTransaction.bookkeepingEntriesDescriptor` 默认只读「每月收支」口径，不含单独算的小账本；搜索、查重这类要看到全部流水的传 `includesKeptApart: true`。
- 新加记账入口时先定记到哪本：记账页上动手记的（「＋」、话筒、从那里进的聊天页）和小组件、控制中心按钮进翻开的那本（`SmallLedgerShelf.recordingTarget`）；截图记账、图表 / 账户 / 我的三页的话筒平时进日常，「默认记到这本」开着的那几天进那一本（`elsewhereTarget`）；周期记账、订阅扣费、导入账单一直进日常。
- 流水上的 `smallLedgerID`、`isKeptApart` 是本机缓存，只经 `ModelContext.assign(_:toSmallLedger:)` 改。

## 操作反馈

- 用户做完一个会改东西的操作（保存、取消、导出、拷贝等），要能看出来成没成。页面上看不出变化时弹一条轻提示（`AppToast`），一句短话；失败也要说，不能用 `try?` 吞掉。
- 结果已经明摆着的不弹：新的一行出现、开关拨过去、整屏成功页、系统自己的提示。
- 停在原页面用页面自己的 `appToast(_:)`；做完就关掉这一页的用 `AppToastCenter`，弹在回到的页面上；弹层收起来才弹，写在 `onDismiss` 或保存成功的回调里。

## 金额输入

- 所有填金额的输入框都要能写加减乘除：状态用 `AmountCalculator`，键盘上方的按钮用 `AmountOperatorKeys`，下面的结果用 `AmountExpressionResult`（都在 `Components/AmountCalculatorInput.swift`），不要各写一份。
- 键盘上方的一条用 `keyboardBar`，不要用系统的 `ToolbarItemGroup(placement: .keyboard)`：它自动弹键盘时会不出来，还会压住底部的保存栏。写在底部保存栏的后面；`ScrollView` 再加 `revealsAmountResult()`，结果才不会藏在保存栏后面。
- 不要把金额输入框放进系统弹窗（`.alert`）：弹窗里放不了键盘上方的按钮，改用半屏弹层。

## 系统权限（通知、麦克风、语音识别、相机、面容 ID 等）

- 不缓存权限状态：用户随时能在系统设置里关掉，每次用之前都现查（`authorizationStatus` 这类查询很便宜）。统一入口在 `Support/SystemPermission.swift`，新增权限往这里加。
- 三种状态分开处理：
  - 没问过：在用户点到这个功能的那一刻请求，不在启动或引导页提前要。唯一的例外是语音记账（2026-12-25 用户定）：首次引导放完「说一句」后停下来，把「AI 记账说明」、麦克风、语音识别一次问完（`OnboardingVoiceAsk`）。
  - 弹系统权限之前自己的那一页只放一个中性按钮（「继续」），不放「以后再说」「跳过」，也不写「允许」「开启」：苹果设计规范的要求，有开发者因此被拒审。不想用的人在我们自己的同意卡上选「暂不使用」。
  - 拒绝过或受限：系统不会再弹窗，不能静默失败；弹窗说明原因，给「去设置」（`SystemPermission.openAppSettings()`）。
  - 已允许：照常用。
- 真正碰硬件（打开麦克风、相机）的最底层再查一次，防止上层漏查（参考 `VoiceAudioCapture.open`）。
- 后台才生效的功能（每日提醒、订阅扣费提醒）：App 里的开关不跟着系统改，保留用户的选择；页面出现和回到前台时现查（`refreshesNotificationPermission(into:)`），开关开着但系统关了，就在开关下面放 `SystemPermissionOffNotice`；重排通知前也要查。
- 先查权限再打开界面：例如拍照先确认相机权限再弹取景器，否则拒绝时只看到一片黑。
- 用系统自带、不需要权限的组件时不要多要权限：相册用 `PhotosPicker`（在系统进程里选图，不用相册权限）；面容 ID 用 `.deviceOwnerAuthentication`，失败或不允许时系统自动退回设备密码。
- 新增权限要在 `yadoA-Info.plist` 写用途说明，并同步 `InfoPlist.xcstrings` 三种语言。

## 小组件

- 小组件扩展是 target `yadoAWidgets`（文件夹 `yadoAWidgets/`），App 打包时嵌进去。包名在 App 后面加 `.widgets`：dev `top.yado1225.yadoA.dev.widgets`，线上 `top.yado1225.yadoA.widgets`。
- App 和扩展靠 App Group 传数据：dev `group.top.yado1225.yadoA.dev`，线上 `group.top.yado1225.yadoA`，写在两个 target 的构建设置 `YADO_APP_GROUP` 里，entitlements 和 Info.plist（`YadoAppGroup`）都从它取，代码读 `WidgetAppGroup.identifier`，不要按环境写死。
- 小组件不读账本数据库。App 把要显示的东西算成一份摘要 `WidgetSnapshot`，写进 App Group 里的 JSON；账本保存、设置变化、退到后台时重写，内容没变就不刷新。数字的口径和首页一致（`WidgetSnapshotBuilder` 复用首页的查询和投影）。
- 点小组件都是打开 App 再做事：URL `yadoa-widget://…`（`WidgetLink`）只在 App 和自己的小组件之间用，没有注册成对外的 URL scheme。控制中心按钮用 `StartVoiceEntryIntent` / `NewEntryIntent`，这两个 intent 两个 target 都编。
- `yadoA/` 里也要编进扩展的文件（`WidgetSnapshot.swift`、`WidgetControlIntents.swift`、`HandDrawnShapes.swift`、`BudgetToday.swift`、`BudgetFrameInk.swift`）登记在工程的「Exceptions for "yadoA" folder in "yadoAWidgets" target」里；这些文件只能用扩展里也有的类型，扩展专用的分支用 `#if WIDGET_EXTENSION`。
- 小组件的文字在 `yadoAWidgets/Localizable.xcstrings`，跟 App 的界面语言走（摘要里带 `localeIdentifier`），不跟系统语言。小组件上的金额只在手机解锁后显示：手机锁着时（锁屏、待机显示）系统带上 `.privacy` 遮罩原因，金额写成「••••」（`WidgetSnapshot.maskingAmounts(when:)`），金额文字另标 `privacySensitive` 兜底；不跟 App 的应用锁、也不跟首页汇总框的眼睛走。

## 对话文字交互

- 对话类页面（意见反馈、AI 对话、语音卡片）里用户的话和回复正文加 `conversationTextSelection()`，气泡底色用 `conversationBubble(_:in:)`，都在 `Components/ConversationStyle.swift`；不要直接写 `.textSelection(.enabled)` 或自己挑气泡底色。
- 背后是系统的长按选中：iOS 27 起出现选择手柄，可以选中一段；iOS 18～26 弹出系统菜单，拷贝或共享整段。强调色是中性墨色，选中颜色因此改用系统蓝，气泡也只用浅底，不用墨色实心。
- 同一段文字不要再叠 `.contextMenu`，会和长按选中冲突；`Button` 里的文字系统不支持选中。

## 注释规范

- 新增或修改类型、属性、常量、方法和函数时，尽量补充中文文档注释，说明业务含义、职责或关键约束。
- Swift 的声明级文档注释统一使用 `///`，不要用 `/** */` 代替；需要补充参数、返回值或异常时使用 `- Parameter`、`- Returns`、`- Throws` 等 Swift 文档标记。
- 普通 `//` 只用于流程说明、局部实现细节和 `// MARK:` 分组；局部变量不要求逐个写文档注释，只有在含义不明显时补充说明。

## 本地数据模型改动

- 本地 SwiftData 库从 `FinanceSchemaV1`（`versionIdentifier` 9.0.0）开始版本化，所有版本和迁移步骤都在 `Persistence/FinanceSchema.swift` 的 `FinanceMigrationPlan` 里；`AccountDataContainer` 的文件容器和内存容器都带这个迁移计划打开，`AccountDataContainer.schema` 始终取最新版本。
- 上线后改任何 `@Model`（加字段、改关系、改类型、删字段），按下面的顺序做：
  1. 先把当前版本的模型定义原样冻结进旧版本的 VersionedSchema：把要改的模型复制成 `FinanceSchemaV<n>` 的嵌套 `@Model` 类。类名、存储属性、`@Attribute` / `@Relationship` 和初始化方法照抄，计算属性和业务方法不用带。旧版本的 `models` 改为引用这些冻结副本，旧版本里不能再引用这次要改的顶层类。写法参照 yadoI 的 `LocalDataSchemaV1.LocalItemRecord`。没改的模型可以继续引用顶层类。
  2. 再改顶层模型，新建 `FinanceSchemaV<n+1>`：`versionIdentifier` 必须比上一版大且不重复，例如 V2 用 10.0.0；`models` 引用顶层类。
  3. 把新版本追加到 `FinanceMigrationPlan.schemas` 末尾，在 `stages` 里追加对应的一步：能轻量迁移的（新增可选字段或带默认值的字段、新增模型等）用 `.lightweight`；不能的写 `.custom`，在 `willMigrate` / `didMigrate` 里搬数据。
  4. `AccountDataContainer.schema` 改为取 `FinanceSchemaV<n+1>.schema`。`ModelConfiguration` 的名字（`FinanceSchemaV9` / `FinanceSchemaV9Preview`）和默认存储路径不要改，否则用户手机上的库会找不到。
  5. 同时补一条迁移测试：在临时目录用 `FinanceSchemaV<n>.schema` 建文件库，写入数据后关掉，再用 `AccountDataContainer.fileBacked(storeURL:)` 打开，校验记录数和关键字段，参照 `yadoATests/FinanceSchemaMigrationTests.swift`。
- 已发布的版本只追加，不修改也不删除。不要直接改模型后指望 SwiftData 自动推断迁移：推断失败时启动会停在「本地数据暂不可用」的阻断页，用户打不开 App。

## 经验

动手改代码前先读 `docs/agent-lessons/` 下的文件：以前的 agent 犯过的错总结成的规则，由 yado_agents 自动维护。
