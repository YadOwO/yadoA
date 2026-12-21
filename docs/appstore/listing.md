# 芽豆账本 App Store 上架资料

整理日期：2026-11-26；2026-12-01 补上订阅管理和记账币种；2026-12-08 补上会员（见下面的「2026-12-08 会员更新」）；2026-12-09 做了一轮搜索优化（见「2026-12-09 ASO 更新」）；2026-12-20 随 1.5 补上「敲两下截屏记账」ASO 与更新说明（见「2026-12-20 1.5 截屏记账 ASO 更新」）。

依据：yadoA `dev` 上的代码、yado_run `dev` 上的法律文档（`src/content/legal/yadoa/` 下的用户协议、隐私政策、第三方信息共享清单）、yado_ai `dev` 上的点数和内购配置。

开发者账号下来后，照着这份文档往 App Store Connect 里复制粘贴就行；拿不准的地方都标了「需要维护者决定」。

## 2026-12-08 会员更新

1.0 带自动续期会员「芽豆账本会员」（Yado Asset Plus / 芽豆帳本會員，月付、年付），提审前把上架文案改成能过审核的样子：

- 审核指南 2.3.2：描述要说清哪些功能需要购买。四个语言的描述里，分类统计、资产分析、外币记账都标成「（会员）」（英文 Yado Asset Plus），订阅管理和周期记账写明未开通会员时至多 3 个；新增一段会员说明，写清每月 300 点、会员功能、哪些不需要会员。
- 审核指南 3.1.2：描述最后另起两行放用户协议（EULA）和隐私政策的链接，描述里还写了自动续期、到期前至少 24 小时可在 App Store 账户设置里取消。四条网址 2026-12-08 都用 curl 查过，返回 200。
- 副标题、关键词没有把会员功能写成基础功能，不用改；宣传文本补了「部分功能需开通会员」。
- 描述里不写价格、不写原价或划线价、不承诺以后的新功能；价格以 App 内显示为准。
- 英文版为了留在 4000 字以内，删掉了「Dark mode」那一条和导语里的一句；中文版没删。
- 第八节脚本改了两处：禁用词只扫正文，不扫网址（网址里的 `.top` 会被「top」命中）；新加「链接检查」，要求每个描述都带用户协议和隐私政策链接。

## 2026-12-09 ASO 更新

目的是提高 App Store 搜索排名。苹果只索引名称、副标题、关键词三个字段，三个字段里的词是合在一起搜的，所以同一个词只写一次；描述和宣传文本不参与搜索，但影响用户点不点下载。审核指南 2.3.7 仍然有效：不堆砌关键词、不写竞品或商标名、不写和 App 无关的词。

- 名称和副标题由维护者定：zh-Hans 名称「芽豆账本 - AI语音记账本·自动记账软件」、副标题「说一句话就记好，账户资产一目了然」；en-US 名称「Yado Asset: AI Expense Tracker」、副标题「Voice bookkeeping & net worth」；zh-Hant 是前者的台湾用语；en-GB 和 en-US 相同。
- 四个语言的关键词重写：去掉已经在名称、副标题里的词（语音记账、自动记账、记账软件、AI、expense、tracker、voice、bookkeeping、net worth 等），腾出的空间补了生活、开销、记录、明细、diary、log 这类真实搜索词；仍然没有预算、理财和任何商标。
- 事实更新：不登录时每台设备可试用 5 次 AI 记账（语音、打字、拍小票），用完后登录才能继续，AI 记账仍然消耗 AI 点数。宣传文本、描述的「AI 点数」一段、第一节第 4 条和承诺表都改了；文案写「试用」，不写「免费」。**线上隐私政策和用户协议有没有写这一条，提审前要核对。**
- 描述只改开头两三行，换成按住说一句「午饭 32，打车 28」的具体钩子，「更多」折叠之前就能看到；英文版为留在 4000 字内删掉了开头的一小段介绍。会员和 EULA、隐私政策链接没动。
- 第八节脚本：关键词检查不再只查「芽豆、资产」，把名称和副标题里的整词（中文按子串、英文按单词，单复数算同一个词）都查一遍。
- 截图同步调整（`screenshots.html` 和截图演示数据）：去掉微信、支付宝等第三方商标（审核指南 5.2.1），前三张改成语音、账户和净资产、图表，会员功能加「会员 / Plus」小标签，最后一张换成「不登录先试 5 次」。

## 2026-12-10 改名更新

App 中文名从「芽豆资产」改为「芽豆账本」（繁体「芽豆帳本」），英文 Yado Asset 不变。为了上架避开「资产」，名称、副标题、关键词里都不再出现这个词。

- 名称：zh-Hans「芽豆账本 - AI语音记账·多账户自动记账软件」、zh-Hant「芽豆帳本 - AI語音記帳·多帳戶自動記帳軟體」（23 字）。品牌里已经有「账本」，去掉了原来的「记账本」，补上「多账户」。
- 副标题：zh-Hans「说一句话就记好，收支余额一目了然」、zh-Hant「說一句話就記好，收支餘額一目了然」（16 字），「账户资产」换成「收支余额」；名称里已经有「多账户」，副标题不再写「账户」。
- 关键词：「账本」「收支」已经在名称、副标题里，从简繁关键词里删掉，空出的位置补「钱包、现金」（繁中「錢包、現金」）；「资产」「净资产」不补回来。
- 英文名称、副标题、关键词不变。
- 第八节脚本：名称、副标题的词表跟着换；另外检查简繁名称、副标题、关键词里没有「资产」「資產」。
- App Store Connect 里的名称随 1.1 提审一起改。

## 2026-12-20 1.5 截屏记账 ASO 更新

1.5 新增「截屏记账 / 截图记账（Beta，会员）」：在付款结果页轻点 iPhone 背面两下（或按操作按钮），通过快捷指令自动截屏并在后台记账，支持本机识别（不联网、不登录、不用 AI 点数）与 AI 识别二选一；同时「从其他 App 导入账单」改为不需要会员即可使用。对应更新四个语言的 ASO：

- **副标题**：简中改为「说一句、敲两下就记好，收支余额一目了然」（19 字），繁中改为「說一句、敲兩下就記好，收支餘額一目了然」（19 字），保留原有核心词的同时把高搜索词「敲两下」放进副标题；英文副标题已有 29 字，保持不变。
- **关键词**：简中替换泛词（生活、日常、记录、省钱、花销），补入「截屏记账、截图记账、快捷指令、轻点背面」；繁中补入「截屏記帳、截圖記帳、捷徑、背面輕點」；英文（en-US / en-GB）去掉主分类已覆盖的 `finance` 与低效词 `log,diary,card`，补入 `shortcut,screenshot,auto`。
- **宣传文本与描述**：四个语言均补上「敲两下截屏记账（Beta，会员）」说明，并在会员说明段补列截屏记账，写清本机识别与 AI 识别的区别、不存相册、锁屏防误触、24 小时防重复，不写第三方支付商标；英文描述为留在 4000 字以内略微精简了旧句措辞，保留全部审核必备条款与协议链接。
- **1.5 版本更新说明**：新增在「三之三」，提审时可直接复制到「此版本的新增内容」。
- **第八节脚本**：`NAME_WORDS` 简繁补上「敲两下」「敲兩下」，避免与副标题重复。

## 〇、怎么用

- 每个字段（名称、副标题、宣传文本、描述、关键词）都单独放在一个代码块里，整块复制粘贴，不要连标题和「字数」那一行一起选。
- 每个代码块上一行有一条看不见的注释，写着语言和字段名，第八节的脚本靠它找到文案，不要删。
- 改了文案，要重跑第八节的脚本，再把下面的总表、各字段后面的「字数」和第八节贴出来的输出一起改成新数字。
- 字数按苹果的算法：用 Python 的 `len()` 数字符，一个汉字算 1，空格、标点、换行都算。
- 先写的是简体中文（zh-Hans）和英文（en-US）两套，2026-12-02 又加了繁体中文（zh-Hant）和英式英文（en-GB），见「三之二」。
- 截图、App 审核说明、App 隐私问卷（已在 [app-store-privacy-labels.md](../rules/app-store-privacy-labels.md) 第二节）、App 内购买商品的上架资料都不在这份文档里。

### 总表

| 字段 | 苹果上限 | zh-Hans 字数 | en-US 字数 | zh-Hant 字数 | en-GB 字数 |
| --- | --- | --- | --- | --- | --- |
| 名称 | 30 | 23 | 30 | 23 | 30 |
| 副标题 | 30 | 19 | 29 | 19 | 29 |
| 宣传文本 | 170 | 95 | 157 | 95 | 157 |
| 描述 | 4000 | 1885 | 3999 | 1903 | 3999 |
| 关键词 | 100 | 99 | 99 | 97 | 99 |

这些数字和第八节脚本的输出一致，都没有超限。

### 需要维护者决定的事

| 事项 | 在哪一节 |
| --- | --- |
| 英文名仍写着 yado Assets 的地方改不改；App Store 上「Yado Asset」被占用时用哪个备选名 | 一、1 |
| 主要语言、次分类 | 四 |
| 版权里的运营者名称 | 四 |
| 官网产品页上架后的状态和 TestFlight 链接 | 四 |
| 年龄分级是否要比问卷算出来的 4+ 调得更高 | 五 |
| 首发是否包含中国大陆（看 ICP 进度） | 六 |
| 提审前发布 yado_run，让线上的隐私政策和共享清单追上 dev | 七、2 |

## 一、统一口径

### 1. 名称

- 手机桌面显示的名字（`CFBundleDisplayName`）仍是「芽豆账本」和「Yado Asset」，只有 App Store 名称加了搜索词。
- App Store 名称：zh-Hans / zh-Hant「芽豆账本 - AI语音记账·多账户自动记账软件」/「芽豆帳本 - AI語音記帳·多帳戶自動記帳軟體」（23 字，2026-12-10 改名后重定，见「2026-12-10 改名更新」）；en-US / en-GB「Yado Asset: AI Expense Tracker」（30 字，正好满）。
- 副标题：zh-Hans / zh-Hant 各 16 字，en-US / en-GB 29 字。
- 理由（品牌部分）：名称里的品牌词和手机桌面显示的名字一致（`yadoA/InfoPlist.xcstrings` 的 `CFBundleDisplayName`：en 是 Yado Asset，zh-Hans 是芽豆账本，zh-Hant 是芽豆帳本）；yado_run 的隐私政策和用户协议在 `dbd797d` 已经统一成 Yado Asset；截图页 `screenshots.html` 的 brand 也是 Yado Asset。

**仍写着 yado Assets（带 s）的地方，这次不改，维护者决定改不改：**

| 位置 | 内容 | 谁能看到 |
| --- | --- | --- |
| yado_run `src/data/products.ts` 第 137 行 | yadoa 的 `name.en`，是官网产品页的英文标题 | 官网访客 |
| yado_run `src/content/legal/yadoa/en/sharing.md` 共 5 处 | 第 63 行 1 处、第 67 行 2 处、第 69 行 2 处 | 英文版第三方信息共享清单的读者 |
| yadoA `yadoATests/SeriesCatalogTests.swift` 第 17、149 行 | 测试用的假数据，不是对外文案 | 只有开发者；可以不改 |

**如果上面定下的名称被占用**，给两个备选（2026-12-09 前写的，是比较短的写法；备选名带了 voice、语音记账，用的话副标题和关键词里的这些词要拿掉，免得重复，用之前重跑第八节的脚本）：

<!-- field: zh-Hans name-alt1 -->
```
芽豆账本：语音记账
```
字数：9 / 30

<!-- field: zh-Hans name-alt2 -->
```
芽豆账本 - 说一句话记账
```
字数：13 / 30

<!-- field: en-US name-alt1 -->
```
Yado Asset: Voice Ledger
```
字数：24 / 30

<!-- field: en-US name-alt2 -->
```
Yado Asset - Voice Bookkeeping
```
字数：30 / 30

### 2. 口号、截图标题和功能名

- 口号（出自 yado_run `src/data/products.ts` 里 yadoa 的 `logline`）：
  - 中文：会听话的账本。说一句话，账就记好了。
  - 英文：A ledger that listens. Say it once, and it's written down.
- 截图大标题（`screenshots.html` 里 `COPY` 的 `h`）可以借用：「说一句，记好几笔」（Say it once. Log it all）、「想到什么，就说什么」（Just say what you need）、「净资产，一直心里有数」（Your net worth, always in view）、「拍张小票，也能记账」（Snap a receipt. It's recorded）、「不登录，先试 5 次 AI 记账」（Try AI entries 5 times first）。
- 功能名用 App 里的叫法（`Localizable.xcstrings`）：

| 功能 | 中文 | English |
| --- | --- | --- |
| 语音记账 | 语音记账 | Voice Entry |
| 截屏 / 截图记账 | 截图记账（对外常称「截屏记账」「敲两下记账」） | Screenshot Bookkeeping |
| 对话记账 | 芽豆助手 | Yado Assistant |
| 麦克风旁的打字入口 | 键盘图标（界面上没有文字，「打字记账」只是无障碍标签） | keyboard icon (no visible text; "Type instead" is only the accessibility label) |
| 周期记账 | 周期记账 | Recurring |
| 提醒 | 每日记账提醒 | Daily Reminder |
| 签到 | 每日签到 | Daily Check-in |
| 点数 | AI 点数 | AI Points |
| 充值 | 充值点数 | Buy Points |
| 同步 | 云端同步 | Cloud sync |
| 搜索 | 搜索记账 | Search |
| 分类 | 分类管理 | Categories |
| 备份 | 导出全部数据 | Export all data |
| 恢复 | 从备份恢复 | Restore from backup |
| 应用锁 | 面容 ID / 密码锁 | Face ID / Passcode Lock |
| 深色模式 | 亮暗色（设置里选浅色、深色或跟随系统） | Appearance |
| 底部导航 | 记账、图表、账户、我的 | Ledger、Charts、Accounts、Profile |
| 反馈 | 意见反馈 | Feedback |

### 3. 文案里不能写的话

适用于名称、副标题、宣传文本、描述、关键词。第八节的脚本会扫一遍这些词，但脚本只是兜底，改文案时自己也要过一遍。

| 不能写 | 原因 |
| --- | --- |
| 「不投广告」「没有广告」「无广告」这类保证 | 已从引导页和隐私政策删掉（yado_run `85c9824`、yadoA `8e3835c`，后者是 2026-11-17 的提交），维护者要求相关的全部下掉。隐私政策现在写的是「以后如果加入广告，会先更新本政策」。上架页文字里一个字都不提广告 |
| 「端到端加密」 | 云同步传输中走 HTTPS 加密，服务器上加密保存，但密钥在服务器、服务器自己能解开，不是端到端加密（[app-store-privacy-labels.md](../rules/app-store-privacy-labels.md) 第一节） |
| iPad、横屏 | iPhone 只支持竖屏；iPad 版正在适配，发布前不写 iPad（仓库根目录 `AGENTS.md`） |
| 「最」「第一」「唯一」「首个」「国家级」「顶级」「100%」这类绝对化用语 | 中国《广告法》禁止；中文文案里连「最近」这样带「最」字的词也不用，省得被机器筛到 |
| 单独写「免费」 | App 有内购和会员。要说基础功能时写「基础记账不登录也能用」「不需要会员」。「免费」只用在点数上（「签到免费领点数」），不能用来形容 App、功能或版本，也不写「免费版」；订阅和周期记账的上限写成「未开通会员时至多 3 个」 |
| 把会员功能写成人人可用 | 分类统计、资产分析、外币记账、不限个数的订阅管理和周期记账要标「（会员）」（英文 Yado Asset Plus）。会员功能以会员计划 [2026-12-08-001-feat-membership-plan.md](../plans/2026-12-08-001-feat-membership-plan.md) 第五节为准，不写以后才做的功能 |
| 线上包里藏起来的功能：重看引导、帮助改进 AI | `AuthConfig.swift` 里 prod 的 `isOnboardingReplayAvailable`、`isAITraceConsentAvailable` 都是 false，对应这两个功能，线上看不到入口 |
| 线上暂时不可用的功能：数据联动、更多芽豆产品、上传头像 | 数据联动（芽豆有物估值联动）要等芽豆有物上架，由 `DataLinkStore.isItemValueLinkAvailable` 控制；更多芽豆产品在目录里只有自己时不显示（`SeriesCatalogStore`）；上传头像要等 yado_hub 两台服务器配好头像存储（广州还要配内容审核）、改走 hub 的 App（`feat/avatar-moderation`）发布后才能用，之后也不必写进上架页 |
| 「录音不上传」「数据不离开手机」这类绝对说法 | 没有离线识别的设备，iOS 会把音频交给 Apple；打开同步后账本会上传。只能写「录音不会发送到芽豆的服务器」「默认只存在本机，同步由你打开」 |
| AI 服务商的名字、价格 | yado_ai 上架前会换服务商；价格以 App 内显示为准，调整时不用回头改上架页。说 AI 时只用「AI 记账」「芽豆助手」。点数数量除了会员每月送的 300 点（审核要看到会员给什么），也不写；会员的价格、原价和划线价都不写 |

### 4. 文案里必须写的话

AI 记账（语音、打字、拍小票）要联网，会消耗 AI 点数。没登录时每台设备可试用 5 次，之后要登录才能继续（文案写「试用」，不写「免费」）；新账号赠送点数，每日签到也能免费领，也可以在 App 内购买；在 App 内购买的点数永不过期。

出处：yado_run `dev` 的用户协议第五节「AI 点数」第 1、2 条（英文版 5.1、5.2），隐私政策第一节「AI 点数与每日签到」。描述的「AI 点数」一段把这些都写全了。

会员（审核指南 2.3.2、3.1.2）：描述里要有一段会员说明，写清是自动续期订阅、月付或年付、会员有什么、哪些功能不需要会员、到期前至少 24 小时可在 App Store 账户设置里取消；描述最后另起两行放用户协议（EULA）和隐私政策的链接。出处：yado_run `dev` 的用户协议第六节「会员（自动续期订阅）」。

## 二、简体中文（zh-Hans）

### 名称

<!-- field: zh-Hans name -->
```
芽豆账本 - AI语音记账·多账户自动记账软件
```
字数：23 / 30

### 副标题

<!-- field: zh-Hans subtitle -->
```
说一句、敲两下就记好，收支余额一目了然
```
字数：19 / 30

### 宣传文本

<!-- field: zh-Hans promo -->
```
会听话的账本。说一句话记多笔，在付款页敲背面两下就能截屏记账（Beta）：本机识别不联网不扣点，也可选 AI 识别。不登录可试 5 次 AI 记账，基础记账不登录也能用，部分功能需开通会员。
```
字数：95 / 170

### 描述

<!-- field: zh-Hans description -->
```
按住说一句「午饭 32，打车 28」，自动记成两笔、分好类；付款后轻点手机背面两下，截屏自动记账。账户、净资产、图表都在一处。

芽豆账本是会听话的账本：想到什么，就说什么，钱去了哪、还剩多少，心里有数。

【语音记账与芽豆助手】
· 按住屏幕底部的麦克风，说「午饭 32，打车 28」，一句话记成两笔，自动分好类、选好账户。
· 记、改、删、查都可以说：「刚才打车那笔改成 40」「早上那杯咖啡删掉」「这个月吃饭花了多少」。
· 不方便说话，就点麦克风右边的键盘图标，在芽豆助手里打字；拍张小票或从相册选一张图，也能记账。

【敲两下截屏记账（Beta，会员）】
· 在付款结果页轻点 iPhone 背面两下（或按操作按钮），通过快捷指令自动截屏并在后台记账，不用打开 App；结果以通知横幅提示，点一下直接查看小票。
· 识别方式二选一：本机识别不联网、不用登录、不用 AI 点数，支持常见付款结果页和账单详情页，按卡尾号与付款方式匹配账户、沿用同商家上次分类；AI 识别可处理更多账单版式，每张消耗 AI 点数，需登录联网。
· 截屏由快捷指令直接传入，不存相册；锁屏时不触发，24 小时内同一张截屏不会重复记账，也不再扣点；识别不了时会打开 App 并把截屏放在表单上方供对照手动记。

【账户与净资产】
· 现金、储蓄卡、信用卡、虚拟账户、投资、负债、债权，都可以建成账户，放在一处看。
· 账户页汇总净资产，不需要会员。
· 资产分析（会员）：按净资产、资产、负债看走势、负债率、构成和排行。

【图表】
· 按周、月、年看收入和支出，不需要会员。
· 分类统计（会员）：用环形图按分类看钱花在了哪里、怎么变化。

【订阅、周期记账、提醒、搜索和分类】
· 订阅管理：影音会员、AI 工具、云存储这些订阅记在一处，每月花多少一眼看清，扣费前提醒你；对芽豆助手说一句也能记好。未开通会员时至多记 3 个，会员不限个数。
· 周期记账：房租、会员这类固定收支，到日子自动记上。未开通会员时至多 3 条，会员不限条数。
· 每日记账提醒：按你设的时间轻轻提醒一下，不再忘记。
· 搜索记账：按关键词和日期找回任何一笔。
· 分类管理：按自己的习惯增减、调整分类。
· 记账币种：默认跟着手机地区走，也可以在设置里换，不需要会员。
· 外币记账（会员）：用其他币种记一笔，自动折算成账本的主币种。

【隐私与掌控】
· 基础记账不登录也能用，账本默认只存在这台手机上。
· 云端同步默认关闭，要不要同步由你打开，随时能关；登录本身不会上传账本。
· 语音由 iOS 系统转成文字，录音不会发送到芽豆的服务器。
· 面容 ID / 密码锁：打开 App 先验证，防止他人查看你的账本。
· 随时「导出全部数据」做备份，换手机时用「从备份恢复」找回。
· 深色模式：夜里也不刺眼。

【AI 点数】
· 没登录时，每台设备可试用 5 次 AI 记账（语音、打字、拍小票）；用完后登录才能继续。AI 记账需要联网，使用时会消耗 AI 点数。
· 新账号会赠送点数，每日签到也能免费领取，也可以在 App 内购买。
· 在 App 内购买的点数永不过期；签到等免费获得的点数有有效期，以 App 内显示为准。
· 点数用于 App 内的 AI 功能，不能提现，也不能转让。具体数量和价格以 App 内显示为准。
· AI 的结果可能有误，请核对后再保存；统计和图表只是对你所记数据的整理，不构成理财建议。

【芽豆账本会员（自动续期订阅）】
· 按月或按年订阅，价格在购买前于 App 内显示。
· 会员每月获赠 300 点 AI 点数，当月有效，不累积到下个月；年付会员同样每月发放。
· 会员功能：截屏记账（Beta）、分类统计、资产分析、外币记账，以及不限个数的订阅管理和周期记账。
· 其余功能不需要会员，包括基础记账、账户与净资产、按周月年的图表、每日签到、数据导出和备份。
· 锁住的功能会先用示例数据演示，再由你决定是否订阅。
· 付款：确认购买后，费用记入你的 Apple 账户。订阅会自动续期，除非在当期结束前至少 24 小时关闭自动续期；续期费用在当期结束前 24 小时内扣取。可在 App Store 的账户设置里管理和取消订阅。

用户协议（EULA）：https://my.yado1225.top/zh/legal/yadoa/terms/
隐私政策：https://my.yado1225.top/zh/legal/yadoa/privacy/
```
字数：1885 / 4000

### 关键词

<!-- field: zh-Hans keywords -->
```
记账app,截屏记账,截图记账,快捷指令,轻点背面,家庭,个人,账单,开销,消费,流水,明细,信用卡,银行卡,钱包,现金,订阅管理,周期记账,存钱,小票,拍照记账,图表,分类,提醒,备份,外币,财务
```
字数：99 / 100

选词的原则：英文逗号分隔，逗号后不加空格；不重复名称和副标题里的词（芽豆、账本、语音记账、多账户、自动记账、记账软件、敲两下、收支、余额）；「家庭」「个人」与名称里的「记账」自动组合；为了上架，名称、副标题、关键词都不写「资产」，所以也没有「净资产」；只写 App 里真有的功能；不写别家的商标（微信、支付宝这类名字不放进关键词）；没有「预算」，因为 App 没有预算功能。

## 三、英文（en-US）

英文是按英文读者的习惯写的，不是逐字翻译。

### 名称

<!-- field: en-US name -->
```
Yado Asset: AI Expense Tracker
```
字数：30 / 30

### 副标题

<!-- field: en-US subtitle -->
```
Voice bookkeeping & net worth
```
字数：29 / 30

### 宣传文本

<!-- field: en-US promo -->
```
A ledger that listens. Speak to log, or double-tap the back of iPhone for screenshot bookkeeping (beta). 5 AI tries without sign-in; some features need Plus.
```
字数：157 / 170

### 描述

<!-- field: en-US description -->
```
Hold the mic and say "Lunch 32, taxi 28" to log two sorted entries, or double-tap the back of your iPhone on a payment screen to log automatically. Accounts, net worth and charts live in one place.

VOICE ENTRY AND YADO ASSISTANT
• Hold the mic and say "Lunch 32, taxi 28." One sentence becomes two categorized entries matched to your accounts.
• Add, edit, delete and query by voice: "Change that taxi to 40." "Delete this morning's coffee." "How much did I spend on food this month?"
• Prefer typing? Tap the keyboard icon beside the mic to open Yado Assistant, or take/pick a receipt photo.

SCREENSHOT BOOKKEEPING (BETA, PLUS)
• Double-tap the back of your iPhone (or press the Action button) on a payment screen to log in the background via Shortcuts without opening the app. A banner shows what was logged; tap it to view the receipt.
• Choose on-device recognition (offline, no sign-in, no AI points; common payment screens) or AI recognition (broader screens, uses AI points, sign-in required).
• Screenshots pass straight from Shortcuts without saving to Photos, stay blocked on the lock screen, and skip duplicates for 24h.

ACCOUNTS AND NET WORTH
• Cash, debit cards, credit cards, virtual accounts, investments, debts and receivables in one view.
• The Accounts tab sums up your net worth.
• Asset analysis (Yado Asset Plus): net worth trend, debt ratio, breakdown and ranking.

CHARTS
• Income and expenses by week, month or year.
• Category breakdown (Yado Asset Plus): ring chart of spending by category.

SUBSCRIPTIONS, RECURRING, REMINDERS, SEARCH AND CATEGORIES
• Subscriptions: keep streaming, AI tools and cloud storage in one list with monthly totals and renewal reminders. Up to 3, or unlimited with Yado Asset Plus.
• Recurring: rent and regular items log when due. Up to 3, or unlimited with Yado Asset Plus.
• Daily Reminder, Search, Categories and customizable ledger currency.
• Foreign-currency entries (Yado Asset Plus): log in another currency, converted to main currency.

PRIVATE BY DEFAULT, YOURS TO CONTROL
• Core bookkeeping works without an account; your ledger stays on this phone by default.
• Cloud sync is off until you turn it on, and you can turn it off anytime. Signing in does not upload your ledger.
• Speech is turned into text by iOS; recordings are not sent to Yado's servers.
• Face ID / Passcode Lock, plus Export all data and Restore from backup.

AI POINTS
• Not signed in? Try AI bookkeeping (voice, typing, receipt photos) 5 times on this device, then sign in to continue. AI bookkeeping needs internet and uses AI points.
• New accounts get points, Daily Check-in gives free points, and you can buy points in the app.
• Purchased points never expire. Free points expire as shown in the app.
• Points work for in-app AI features and can't be cashed out or transferred. Details are shown in the app.
• AI results can be wrong, so check entries before saving. Charts and stats summarize what you record and are not financial advice.

YADO ASSET PLUS (AUTO-RENEWING SUBSCRIPTION)
• Subscribe monthly or yearly; price is shown in the app before purchase.
• Members get 300 AI points every month (valid for that month, no rollover; yearly members get them monthly too), plus screenshot bookkeeping (beta), category breakdown, asset analysis, foreign-currency entries, and unlimited subscriptions and recurring entries.
• Included without membership: basic bookkeeping, accounts and net worth, weekly/monthly/yearly charts, ledger currency, Daily Check-in, and data export/backup.
• Locked features show a sample-data demo before you subscribe.
• Payment is charged to your Apple Account at purchase confirmation. Subscription renews automatically unless auto-renew is turned off at least 24 hours before the current period ends; renewal is charged within 24 hours before then. Manage or cancel in App Store account settings.

Terms of Use (EULA): https://my.yado1225.top/legal/yadoa/terms/
Privacy Policy: https://my.yado1225.top/legal/yadoa/privacy/
```
字数：3999 / 4000

### 关键词

<!-- field: en-US keywords -->
```
money,spending,ledger,income,receipt,scan,bill,subscription,recurring,cash,shortcut,screenshot,auto
```
字数：99 / 100

选词的原则同中文：英文逗号分隔，逗号后不加空格；不重复名称和副标题里的 Yado、Asset、AI、Expense、Tracker、Voice、Bookkeeping、Net、Worth（单复数算同一个词，所以也不写 expenses）；不写别家的商标；没有 budget，因为 App 没有预算功能。「net worth」中间的空格是词内的空格，不是逗号后的空格。

## 三之二、繁體中文（zh-Hant）和英式英文（en-GB）

2026-12-02 加。苹果的商店按语言显示：英国、新加坡、韩国、香港、台湾的商店不显示美式英文（en-US），所以要单独建这两个版本。繁体给香港和台湾共用，用台湾用语，金额例子按台币；英式英文沿用美式英文的文案，只改英式拼写。法律页网址仍填简体中文和英文那两个（官网没有繁体版），描述末尾的用户协议和隐私政策链接也是这样：繁体描述放简体中文那两个，英式英文描述放英文那两个。

### 繁體名稱

<!-- field: zh-Hant name -->
```
芽豆帳本 - AI語音記帳·多帳戶自動記帳軟體
```
字数：23 / 30

### 繁體副標題

<!-- field: zh-Hant subtitle -->
```
說一句、敲兩下就記好，收支餘額一目了然
```
字数：19 / 30

### 繁體宣傳文本

<!-- field: zh-Hant promo -->
```
會聽話的帳本。說一句話記多筆，在付款頁敲背面兩下就能截屏記帳（Beta）：本機辨識不連網不扣點，也可選 AI 辨識。不登入可試 5 次 AI 記帳，基本記帳不登入也能用，部分功能需開通會員。
```
字数：95 / 170

### 繁體描述

<!-- field: zh-Hant description -->
```
按住說一句「午餐 120，計程車 180」，自動記成兩筆、分好類；付款後輕點手機背面兩下，截屏自動記帳。帳戶、淨資產、圖表都在一處。

芽豆帳本是會聽話的帳本：想到什麼，就說什麼，錢花到哪、還剩多少，心裡有數。

【語音記帳與芽豆助手】
· 按住螢幕底部的麥克風，說「午餐 120，計程車 180」，一句話記成兩筆，自動分好類、選好帳戶。
· 記、改、刪、查都可以用說的：「剛剛計程車那筆改成 200」「早上那杯咖啡刪掉」「這個月吃飯花了多少」。
· 不方便說話，就點麥克風右邊的鍵盤圖示，在芽豆助手裡打字；拍張收據或從相簿選一張圖，也能記帳。

【敲兩下截屏記帳（Beta，會員）】
· 在付款結果頁輕點 iPhone 背面兩下（或按動作按鈕），透過捷徑自動截屏並在背景記帳，不用開啟 App；結果以通知橫幅提示，點一下直接查看收據。
· 辨識方式二選一：本機辨識不連網、不用登入、不用 AI 點數，支援常見付款結果頁和帳單詳情頁，依卡號末四碼與付款方式對應帳戶、沿用同商家上次分類；AI 辨識可處理更多帳單版式，每張消耗 AI 點數，需登入連網。
· 截屏由捷徑直接傳入，不存相簿；鎖定螢幕時不觸發，24 小時內同一張截屏不會重複記帳，也不再扣點；辨識不了時會開啟 App 並把截屏放在表單上方供對照手動記。

【帳戶與淨資產】
· 現金、金融卡、信用卡、虛擬帳戶、投資、負債、債權，都可以建成帳戶，放在一起看。
· 帳戶頁彙總淨資產，不需要會員。
· 資產分析（會員）：按淨資產、資產、負債看走勢、負債率、組成和排行。

【圖表】
· 按週、月、年看收入和支出，不需要會員。
· 分類統計（會員）：用環形圖按分類看錢花在哪裡、怎麼變化。

【訂閱、週期記帳、提醒、搜尋和分類】
· 訂閱：影音會員、AI 工具、雲端儲存這些訂閱記在一起，每月花多少一眼看清，扣款前提醒你；對芽豆助手說一句也能記好。未開通會員時至多記 3 個，會員不限個數。
· 週期記帳：房租、會員這類固定收支，到日子自動記上。未開通會員時至多 3 筆，會員不限筆數。
· 每日記帳提醒：按你設定的時間輕輕提醒一下，不再忘記。
· 搜尋記帳：按關鍵字和日期找回任何一筆。
· 分類管理：按自己的習慣增減、調整分類。
· 記帳幣別：預設跟著手機地區，也可以在設定裡更換，不需要會員。
· 外幣記帳（會員）：用其他幣別記一筆，自動換算成帳本的主要幣別。

【隱私與掌控】
· 基本記帳不登入也能用，帳本預設只存在這支手機上。
· 雲端同步預設關閉，要不要同步由你開啟，隨時能關；登入本身不會上傳帳本。
· 語音由 iOS 系統轉成文字，錄音不會傳送到芽豆的伺服器。
· Face ID / 密碼鎖：打開 App 先驗證，防止他人查看你的帳本。
· 隨時「匯出全部資料」做備份，換手機時用「從備份回復」找回。
· 深色模式：晚上也不刺眼。

【AI 點數】
· 沒登入時，每台裝置可試用 5 次 AI 記帳（語音、打字、拍收據）；用完後登入才能繼續。AI 記帳需要連網，使用時會消耗 AI 點數。
· 新帳號會贈送點數，每日簽到也能免費領取，也可以在 App 內購買。
· 在 App 內購買的點數永不過期；簽到等免費獲得的點數有有效期限，以 App 內顯示為準。
· 點數用於 App 內的 AI 功能，不能提領，也不能轉讓。具體數量和價格以 App 內顯示為準。
· AI 的結果可能有誤，請核對後再儲存；統計和圖表只是對你所記資料的整理，不構成理財建議。

【芽豆帳本會員（自動續期訂閱）】
· 按月或按年訂閱，價格在購買前於 App 內顯示。
· 會員每月獲贈 300 點 AI 點數，當月有效，不累積到下個月；年付會員同樣每月發放。
· 會員功能：截屏記帳（Beta）、分類統計、資產分析、外幣記帳，以及不限個數的訂閱和週期記帳。
· 其餘功能不需要會員，包括基本記帳、帳戶與淨資產、按週月年的圖表、每日簽到、資料匯出和備份。
· 鎖住的功能會先用範例資料示範，再由你決定是否訂閱。
· 付款：確認購買後，費用會從你的 Apple 帳號扣款。訂閱會自動續期，除非在目前期間結束前至少 24 小時關閉自動續期；續期費用會在期間結束前 24 小時內扣款。可在 App Store 的帳號設定裡管理和取消訂閱。

使用者條款（EULA）：https://my.yado1225.top/zh/legal/yadoa/terms/
隱私權政策：https://my.yado1225.top/zh/legal/yadoa/privacy/
```
字数：1903 / 4000

### 繁體關鍵詞

<!-- field: zh-Hant keywords -->
```
記帳app,截屏記帳,截圖記帳,捷徑,背面輕點,家庭,個人,帳單,花費,開銷,消費,明細,信用卡,金融卡,錢包,現金,訂閱管理,週期記帳,存錢,收據,拍照記帳,圖表,分類,提醒,備份,外幣,財務
```
字数：97 / 100

### 英式英文名称

<!-- field: en-GB name -->
```
Yado Asset: AI Expense Tracker
```
字数：30 / 30

### 英式英文副标题

<!-- field: en-GB subtitle -->
```
Voice bookkeeping & net worth
```
字数：29 / 30

### 英式英文宣传文本

<!-- field: en-GB promo -->
```
A ledger that listens. Speak to log, or double-tap the back of iPhone for screenshot bookkeeping (beta). 5 AI tries without sign-in; some features need Plus.
```
字数：157 / 170

### 英式英文描述

<!-- field: en-GB description -->
```
Hold the mic and say "Lunch 32, taxi 28" to log two sorted entries, or double-tap the back of your iPhone on a payment screen to log automatically. Accounts, net worth and charts live in one place.

VOICE ENTRY AND YADO ASSISTANT
• Hold the mic and say "Lunch 32, taxi 28." One sentence becomes two categorised entries matched to your accounts.
• Add, edit, delete and query by voice: "Change that taxi to 40." "Delete this morning's coffee." "How much did I spend on food this month?"
• Prefer typing? Tap the keyboard icon beside the mic to open Yado Assistant, or take/pick a receipt photo.

SCREENSHOT BOOKKEEPING (BETA, PLUS)
• Double-tap the back of your iPhone (or press the Action button) on a payment screen to log in the background via Shortcuts without opening the app. A banner shows what was logged; tap it to view the receipt.
• Choose on-device recognition (offline, no sign-in, no AI points; common payment screens) or AI recognition (broader screens, uses AI points, sign-in required).
• Screenshots pass straight from Shortcuts without saving to Photos, stay blocked on the lock screen, and skip duplicates for 24h.

ACCOUNTS AND NET WORTH
• Cash, debit cards, credit cards, virtual accounts, investments, debts and receivables in one view.
• The Accounts tab sums up your net worth.
• Asset analysis (Yado Asset Plus): net worth trend, debt ratio, breakdown and ranking.

CHARTS
• Income and expenses by week, month or year.
• Category breakdown (Yado Asset Plus): ring chart of spending by category.

SUBSCRIPTIONS, RECURRING, REMINDERS, SEARCH AND CATEGORIES
• Subscriptions: keep streaming, AI tools and cloud storage in one list with monthly totals and renewal reminders. Up to 3, or unlimited with Yado Asset Plus.
• Recurring: rent and regular items log when due. Up to 3, or unlimited with Yado Asset Plus.
• Daily Reminder, Search, Categories and customisable ledger currency.
• Foreign-currency entries (Yado Asset Plus): log in another currency, converted to main currency.

PRIVATE BY DEFAULT, YOURS TO CONTROL
• Core bookkeeping works without an account; your ledger stays on this phone by default.
• Cloud sync is off until you turn it on, and you can turn it off anytime. Signing in does not upload your ledger.
• Speech is turned into text by iOS; recordings are not sent to Yado's servers.
• Face ID / Passcode Lock, plus Export all data and Restore from backup.

AI POINTS
• Not signed in? Try AI bookkeeping (voice, typing, receipt photos) 5 times on this device, then sign in to continue. AI bookkeeping needs internet and uses AI points.
• New accounts get points, Daily Check-in gives free points, and you can buy points in the app.
• Purchased points never expire. Free points expire as shown in the app.
• Points work for in-app AI features and can't be cashed out or transferred. Details are shown in the app.
• AI results can be wrong, so check entries before saving. Charts and stats summarise what you record and are not financial advice.

YADO ASSET PLUS (AUTO-RENEWING SUBSCRIPTION)
• Subscribe monthly or yearly; price is shown in the app before purchase.
• Members get 300 AI points every month (valid for that month, no rollover; yearly members get them monthly too), plus screenshot bookkeeping (beta), category breakdown, asset analysis, foreign-currency entries, and unlimited subscriptions and recurring entries.
• Included without membership: basic bookkeeping, accounts and net worth, weekly/monthly/yearly charts, ledger currency, Daily Check-in, and data export/backup.
• Locked features show a sample-data demo before you subscribe.
• Payment is charged to your Apple Account at purchase confirmation. Subscription renews automatically unless auto-renew is turned off at least 24 hours before the current period ends; renewal is charged within 24 hours before then. Manage or cancel in App Store account settings.

Terms of Use (EULA): https://my.yado1225.top/legal/yadoa/terms/
Privacy Policy: https://my.yado1225.top/legal/yadoa/privacy/
```
字数：3999 / 4000

### 英式英文关键词

<!-- field: en-GB keywords -->
```
money,spending,ledger,income,receipt,scan,bill,subscription,recurring,cash,shortcut,screenshot,auto
```
字数：99 / 100

## 三之三、1.5 版本更新说明（What's New）

提审 1.5 时直接复制到 App Store Connect 的「此版本的新增内容」（不计入第八节字段检查）：

### 简体中文（zh-Hans）

```
· 新增截屏记账（Beta，会员功能）：在付款结果页轻点 iPhone 背面两下（或按操作按钮），通过快捷指令后台自动截屏并记账，不用打开 App；记好后通过通知横幅提示，点一下直接查看小票。
· 截屏记账支持两种识别方式：本机识别（不联网、不登录、不用 AI 点数，支持常见付款页与账单详情页，按卡尾号匹配账户并沿用同商家上次分类）与 AI 识别（支持更多账单版式，每张消耗 AI 点数）。可在「我的 › 设置 › 记账 › 截图记账」查看引导和教学视频。
· 权益调整：「从其他 App 导入账单」现已不再需要会员，所有人均可使用。
· 新手引导新增敲两下截屏记账演示，宽屏两栏布局与多项交互细节优化（宽屏点击流水可在右栏直接编辑，新版本提醒支持 3 天后再提醒或跳过）。
```

### 繁體中文（zh-Hant）

```
· 新增截屏記帳（Beta，會員功能）：在付款結果頁輕點 iPhone 背面兩下（或按動作按鈕），透過捷徑在背景自動截屏並記帳，不用開啟 App；記好後以通知橫幅提示，點一下直接查看收據。
· 截屏記帳支援兩種辨識方式：本機辨識（不連網、不登入、不用 AI 點數，支援常見付款頁與帳單詳情頁，依卡號末四碼對應帳戶並沿用同商家上次分類）與 AI 辨識（支援更多帳單版式，每張消耗 AI 點數）。可在「我的 › 設定 › 記帳 › 截圖記帳」查看引導和教學影片。
· 權益調整：「從其他 App 匯入帳單」現已不再需要會員，所有人皆可使用。
· 新手引導新增敲兩下截屏記帳示範，寬螢幕兩欄版面與多項互動細節最佳化（寬螢幕點選明細可在右欄直接編輯，新版本提醒支援 3 天後再提醒或略過）。
```

### 英文（en-US / en-GB）

```
• New: Screenshot Bookkeeping (beta, Yado Asset Plus) — on a payment screen, double-tap the back of your iPhone (or press the Action button) to capture and log in the background via Shortcuts, with a banner notification to review the receipt.
• Two recognition modes: On-device recognition (offline, no sign-in, no AI points, supports common payment screens with account matching and merchant category memory) and AI recognition (broader payment screens, uses AI points). View the setup guide and tutorial video under Profile › Settings › Bookkeeping › Screenshot Bookkeeping.
• Bill import from other apps no longer requires Yado Asset Plus and is now available to everyone.
• Added a Back Tap screenshot bookkeeping walkthrough to onboarding, plus two-column wide-screen layout refinements and update reminder snooze/skip options.
```

## 四、App 信息

| 项目 | 填写 | 说明 |
| --- | --- | --- |
| 主要语言 | 简体中文 | 建议。由维护者定 |
| 主分类 | 财务（Finance） | |
| 次分类 | 效率（Productivity） | 建议。最终由维护者定 |
| 内容版权（是否包含第三方内容） | 否 | App 里显示的都是用户自己记的账和自己的 AI 对话；界面、图标和文字是自己做的，系统图标来自 Apple 的 SF Symbols；三个开源组件（Logto Swift SDK、JOSESwift、KeychainAccess）只管登录和保存凭证，不展示内容；AI 的回复是按用户自己的账本现场生成的，不是别人的版权内容 |
| 版权 | `2026 <运营者名称>` | 名称留占位，由维护者填；填的名称要和开发者账号的主体、隐私政策里写的运营者一致 |
| 技术支持网址 | zh-Hans：`https://my.yado1225.top/zh/works/yadoa/`<br>en-US：`https://my.yado1225.top/works/yadoa/` | 官网的芽豆账本产品页 |
| 营销网址 | 同上两个地址 | |
| 隐私政策网址 | 见 [app-store-privacy-labels.md](../rules/app-store-privacy-labels.md) 第二节 | 那里按语言分别写了地址，这里不重复抄 |

**联系方式在哪里找到：** 产品页（yado_run `src/views/ProductView.astro`）最下面是片尾（Credits），写着「联系」邮箱和 GitHub；App 里「我的 › 意见反馈」也能联系到我们（要登录）。这够苹果对支持网址「打开后能找到联系方式」的要求，所以不用另做支持页，也不用改 yado_run。

### 需要维护者决定

1. **联系邮箱（已决定）。** 2026-12-08 维护者决定统一用 yado.support@gmail.com：官网片尾用的 yado_run `src/i18n/index.ts` 里 `contact.email`，以及隐私政策和用户协议「联系我们」都已经是这个地址；App 里本地账本打不开时阻断页的「发邮件联系我们」读 `AuthConfig.supportEmail`，也是这个地址。
2. **官网产品页现在是「即将上映」，还带着 TestFlight 入口。** `products.ts` 里 `testFlight` 的注释写着「上架后删掉」。上架后要在 yado_run 改产品状态、去掉 TestFlight 链接，这样用户从 App Store 点进来看到的才是对的。这次不改。
3. 主要语言、次分类、版权里的运营者名称，见上表。

## 五、年龄分级问卷

对照的是苹果 Age ratings reference（https://developer.apple.com/help/app-store-connect/reference/age-ratings）2026-11-26 打开时的题目分类。这页只列题目分类和频率，没有给出每题的原文和选项文字，所以下面用「中文叫法 / 苹果的英文名」对应，**以 App Store Connect 里实际的题目和选项为准**。表里的「无」「否」就是选「没有 / 否」。

| 题目 | 答案 | 一句理由 |
| --- | --- | --- |
| 家长控制 / Parental Controls | 否 | App 里没有家长控制或监护人设置 |
| 年龄验证 / Age Assurance | 否 | 不做年龄验证，也没有用苹果的年龄范围接口 |
| 不受限制的网页访问 / Unrestricted Web Access | 否 | App 只用 Safari 视图打开自己官网的法律页面（`Features/Legal/LegalDocument.swift` 的 `baseURL` 是 `https://my.yado1225.top`），登录页是自家 Logto 的登录页，没有给用户开放浏览别的网站的入口 |
| 用户生成内容 / User-Generated Content | 否 | 账本只有自己看；AI 对话也不会给别人看 |
| 社交媒体 / Social Media | 否 | 没有信息流、关注、点赞这类功能 |
| 消息与聊天 / Messaging and Chat | 否 | AI 对话是人和 AI 之间的，不是用户之间的交流；意见反馈是用户和开发者一对一，用户之间看不到彼此 |
| 共享位置 / Shared Location | 否 | 不读定位，也不分享位置 |
| 广告 / Advertising | 否 | 按现状申报，**不写进文案，也不是对用户的承诺**；以后如果加广告，要把这一题改成「是」，同时先更新隐私政策和第三方信息共享清单 |
| 低俗语言或粗俗幽默 / Profanity or Crude Humor | 无 | 没有这类内容 |
| 恐怖或惊吓主题 / Horror/Fear Themes | 无 | 没有这类内容 |
| 酒精、烟草或毒品使用或提及 / Alcohol, Tobacco, or Drug Use or References | 无 | 没有这类内容 |
| 约会与恋爱 / Dating and Relationships | 无 | 没有这类内容 |
| 医疗或治疗信息 / Medical or Treatment Information | 无 | 预设分类里的「医疗」只是一个花销分类名，App 不提供医疗信息 |
| 健康或养生话题 / Health or Wellness Topics | 无 | 预设分类里的「健康」同样只是花销分类名 |
| 成人或暗示性主题 / Mature or Suggestive Themes | 无 | 没有这类内容 |
| 性内容或裸露 / Sexual Content or Nudity | 无 | 没有这类内容 |
| 露骨的性内容和裸露 / Graphic Sexual Content and Nudity | 无 | 没有这类内容 |
| 卡通或幻想暴力 / Cartoon or Fantasy Violence | 无 | 没有这类内容 |
| 写实暴力 / Realistic Violence | 无 | 没有这类内容 |
| 长时间的露骨或虐待性写实暴力 / Prolonged Graphic or Sadistic Realistic Violence | 无 | 没有这类内容 |
| 枪支或其他武器 / Guns or Other Weapons | 无 | 没有这类内容 |
| 赌博 / Gambling | 无 | 没有任何用真钱下注的玩法 |
| 模拟赌博 / Simulated Gambling | 无 | 每日签到和连签礼包给的是免费的随机点数，礼包不能花钱买；能花钱买的只有固定数量的点数包（yado_ai `src/config/store.ts`：60、180、450 点，以及新账号限时可买的 100 点新人包；限时多送加的点数也是固定的）。按审核指南 3.1.1，只有付费的随机物品才必须公开概率 |
| 开箱盒 / Loot Boxes | 无 | 苹果问的是花钱买到的随机物品；这里的随机礼包不卖，买到的点数数量固定，和模拟赌博同一个理由 |
| 竞赛 / Contests | 无 | 没有排名、对战或比赛；连续签到只是自己的签到记录 |

**预计结果：4+。**

**签到礼包为什么不算模拟赌博：** 礼包是签到送的，免费，不能花钱买；用户花钱买的点数，每一档的数量都是固定的，买之前就知道得到多少。随机的只有免费礼包里的点数。

**以后如果要开卖随机礼包：** 必须改「模拟赌博」「开箱盒」两题的答案，并在 App 内、购买前显示各档概率（审核指南 3.1.1）。

**需要维护者决定：** 隐私政策和用户协议写了「本 App 不面向不满 14 周岁的未成年人」，而问卷按内容算出来是 4+。这两件事不矛盾（一个看内容，一个是个人信息合规），但如果希望分级也体现这一点，要看 App Store Connect 有没有手动调高分级的选项，调不调由维护者定。另外不要选「儿童」类别。

## 六、App 与合规信息（中国大陆）

对照的是苹果的两页说明：[App 与合规信息](https://developer.apple.com/help/app-store-connect/reference/app-information/app-and-compliance-information)、[国务院令第 810 号](https://developer.apple.com/cn/help/app-store-connect/manage-compliance-information/manage-information-for-state-council-decree-no-810)。下面只写三件事的现状和后果，不写办理步骤。

### 1. ICP 备案号

- **现状：** 中国大陆区上架需要已核验的 ICP 备案号；现在没有。苹果的说明是：App 信息页里填的备案号和元数据要和工信部（MIIT）备案的一致，核验通过后会显示在中国大陆区的产品页上。
- **后果：** 没有已核验的备案号，就不能在中国大陆区上架。
- **首发范围：** 是否包含中国大陆，看维护者的 ICP 进度，这份文档不替维护者定。没办好时，在「价格与销售范围」里先不勾中国大陆，备案好了再加上。

### 2. 生成式 AI 和算法备案的申报项

- **现状：** App Store Connect 的合规信息里有生成式 AI 和算法备案相关的申报项。芽豆账本有 AI 记账（芽豆助手、语音记账），属于会被问到的那类。苹果的说明是：提供 AI 聊天机器人、图像或视频生成等服务的，要声明是否提供，并填已通过的大模型或算法备案信息；AI 能力用的是别人的技术时，还要提供授权或使用协议。
- 同一页还有「安全评估」一项：功能里分发 AI 生成内容的，要交安全评估的证明和报告。芽豆账本的 AI 回复算不算这一类，要看后台实际问到什么。
- **后果：** 上中国大陆区时，这些项要如实填写。苹果的页面没有写这些项没填或填不了会怎样，以 App Store Connect 里的提示为准。

### 3. 《国务院令第 810 号》报送

- **现状：** 按苹果的说明，自 2025 年 7 月起，中国大陆开发者通过 App Store 分发 App，苹果要把开发者的信息按季度报给国家税务总局。个人开发者要提供姓名、居民身份证号、联系电话等综合信息，苹果自己带上交易次数、总收入、退款金额。入口在 App Store Connect 的「商务」页「合规」部分。
- **后果：** 苹果的页面没有写不报送会怎样，只提醒这不影响开发者自己的纳税义务；后果不明，以 App Store Connect 里出现的提示为准。
- 苹果这一页看的是开发者所在地，不是上架哪些国家和地区，所以它和首发是否含中国大陆没有直接关系。

## 七、核对表

### 1. 功能表

描述里提到的每个功能占一行。「入口」是照着代码写的：Tab 在 `Features/App/AppTabView.swift`，「我的」页在 `Features/Profile/ProfileView.swift`，「设置」在 `Features/Profile/SettingsView.swift`。每一行都确认过在线上包（prod）里没有被 `AuthConfig` 的开关、`DataLinkStore.isItemValueLinkAvailable` 或 `SeriesCatalogStore` 藏起来。勾选框留给维护者，在 DebugProd 包（连线上）里逐条点一遍。

| 功能 | 描述里的说法 | App 里的入口 | 要登录吗 | DebugProd 包点过了吗 |
| --- | --- | --- | --- | --- |
| 语音记账 | 按住屏幕底部的麦克风说话，一句话记成几笔 | 记账、图表、账户、我的四个 Tab 的一级页面底部的麦克风（Tab Bar 附属栏），按住说话；进入二级页面时收起 | 联网；未登录时每台设备可试用 5 次，用完后会问是否去登录，首次使用前有 AI 处理同意 | - [ ] |
| 说着改、删、查 | 「改成 40」「删掉」「这个月花了多少」 | 同上，语音或芽豆助手里打字都行 | 要 | - [ ] |
| 芽豆助手 | 点麦克风右边的键盘图标，在芽豆助手里打字 | 麦克风右边的键盘图标（无障碍标签叫「打字记账」），打开芽豆助手对话页 | 要；首次使用前有 AI 处理同意 | - [ ] |
| 拍小票记账 | 拍张小票或从相册选一张图 | 芽豆助手输入框的「添加图片」，选「拍照」「从相册选择」或「粘贴图片」 | 要；拍照要真机 | - [ ] |
| 手动记账 | 基础记账不登录也能用 | 记账 Tab 右上角的「记一笔」 | 不要 | - [ ] |
| 账户 | 现金、储蓄卡、信用卡、虚拟账户、投资、负债、债权 | 账户 Tab | 不要 | - [ ] |
| 净资产 | 账户页汇总净资产（不需要会员） | 账户 Tab 顶部的汇总卡片 | 不要 | - [ ] |
| 资产分析（会员） | 标「（会员）」：净资产走势、负债率、构成、排行 | 账户 Tab 顶部的汇总卡片，点进资产分析；非会员先弹演示 | 不要（不登录也能开通会员） | - [ ] |
| 图表 | 按周、月、年看收入和支出（不需要会员） | 图表 Tab | 不要 | - [ ] |
| 分类统计（会员） | 标「（会员）」：环形图按分类看 | 图表 Tab，点分类进入分类统计；非会员先弹演示 | 不要（不登录也能开通会员） | - [ ] |
| 周期记账 | 房租、会员这类固定收支到日子自动记；未开通会员时至多 3 条，会员不限 | 我的 › 周期记账；记满 3 条再点「+」弹演示 | 不要 | - [ ] |
| 订阅管理 | 订阅记在一处，看每月花多少，扣费前提醒；未开通会员时至多 3 个，会员不限（英文描述为控制字数没有写对芽豆助手说一句就能添加） | 我的 › 订阅（记账那组，挨着周期记账）；记满 3 个再点「+」弹演示；说着加要登录 | 不要（AI 添加要） | - [ ] |
| 记账币种 | 默认跟手机地区，设置里能换（不需要会员） | 我的 › 设置 › 记账 › 记账币种 | 不要 | - [ ] |
| 外币记账（会员） | 标「（会员）」：用其他币种记一笔，折算成账本主币种 | 记一笔时选外币；非会员先弹演示 | 不要（不登录也能开通会员） | - [ ] |
| 芽豆账本会员 | 自动续期订阅，月付或年付，每月 300 点，会员功能，取消方法 | 我的 › 会员卡，打开会员页；会员页有价格、恢复购买、管理订阅、条款和隐私链接 | 不要（不登录也能看价格、开通、恢复购买；每月点数登录后发到账号）；App Store Connect 里订阅商品建好才有价格 | - [ ] |
| 每日记账提醒 | 按设的时间提醒 | 我的 › 设置 › 记账 › 每日记账提醒（开关加提醒时间） | 不要；要允许通知 | - [ ] |
| 搜索记账 | 按关键词和日期找回任何一笔 | 记账 Tab 右上角的放大镜「搜索记账」；账本里至少有一笔流水才会出现 | 不要 | - [ ] |
| 分类管理 | 增减、调整分类 | 我的 › 分类管理 | 不要 | - [ ] |
| 云端同步 | 默认关闭，要不要同步由你打开 | 我的 › 云端同步 | 要；默认是关的 | - [ ] |
| 面容 ID / 密码锁 | 打开 App 先验证 | 我的 › 设置 › 隐私与安全 › 面容 ID / 密码锁；设备要先设了密码 | 不要 | - [ ] |
| 导出全部数据 | 随时备份 | 我的 › 设置 › 数据 › 导出全部数据 | 不要 | - [ ] |
| 从备份恢复 | 换手机时找回 | 我的 › 设置 › 数据 › 从备份恢复 | 不要 | - [ ] |
| 深色模式 | 夜里也不刺眼 | 我的 › 设置 › 通用 › 亮暗色 | 不要 | - [ ] |
| AI 点数 | 使用 AI 记账会消耗 AI 点数 | 我的 › AI 点数 | 要（未登录时行尾提示登录后可用） | - [ ] |
| 每日签到 | 每日签到也能免费领取点数 | 我的 › 每日签到（在 AI 点数下面） | 要（未登录点它会先问是否去登录） | - [ ] |
| 充值点数 | 也可以在 App 内购买 | 我的 › AI 点数 › 充值点数 | 要；App Store Connect 里的内购商品上架、StoreKit 查得到才会出现，没有商品时这一块整个不显示 | - [ ] |
| 意见反馈 | （描述里没有单独写，支持网址里提到） | 我的 › 意见反馈 | 要 | - [ ] |

两个要特意试的场景：

- **离线模式：** 系统地区是中国大陆、首次启动没同意隐私政策时是离线模式，麦克风、AI 点数、每日签到、云端同步、意见反馈、充值入口都会藏起来（描述里这些功能的说法在这个模式下对不上，属正常，同意之后就有了）。
- **没有内购商品时：** 「充值点数」不出现，会员页也拿不到价格。提审前要确认内购商品和会员订阅商品已经在 App Store Connect 建好、状态正确，否则审核员看不到描述里说的「可以在 App 内购买」和会员。
- **非会员点会员功能：** 分类统计、资产分析、外币记账、订阅和周期记账到上限，都先弹带示例数据的演示，再换成会员页；描述里「锁住的功能会先用示例数据演示」就是这个。

### 2. 承诺表

文案里的每条承诺，对应隐私政策或用户协议的哪一节。出处是 yado_run `src/content/legal/yadoa/{zh,en}/{privacy,terms}.md`，按 `dev` 的内容（隐私政策更新于 2026-11-25，用户协议更新于 2026-11-22）。中文版标题用顿号编号（一、二），英文版用数字编号（1、2）。

| 文案里的承诺 | 隐私政策 | 用户协议 |
| --- | --- | --- |
| 基础记账不登录也能用，账本默认只存在手机上 | 「一句话概括」第 1 条；第一节开头「本 App 的功能分为基本功能和可选功能」（英文：The short version；1. What we collect and why 开头） | 一、服务内容「基本功能」（英文 1. The service） |
| 云端同步默认关闭，由你打开，随时能关；登录本身不会上传账本 | 「一句话概括」第 2 条；第一节「2. 云同步（默认关闭）」；第二节「敏感个人信息」 | 六、数据与备份（第 3 条）；英文 6. Your data and backups |
| 录音不会发送到芽豆的服务器 | 「一句话概括」第 3 条；第一节「8. 设备权限」里的「关于语音识别」 | 八、第三方服务（语音识别由 Apple 提供） |
| 没登录时试用 5 次 AI 记账，之后要登录 | 第一节「1. 登录账号」和「3. AI 记账（需要登录）」；2026-12-09 起 App 有未登录试用 5 次，**提审前核对线上的隐私政策和用户协议有没有写这一条** | 一、服务内容「可选功能」（同样要核对） |
| AI 记账会消耗 AI 点数 | 第一节「4. AI 点数与每日签到」 | 五、第 1 条 |
| 新账号赠送点数，每日签到可免费领 | 第一节「4. AI 点数与每日签到」 | 五、第 1 条 |
| 可以在 App 内购买点数 | 第一节「4. AI 点数与每日签到」第二段；第三节「App 内购买」 | 五、第 1、4 条 |
| 买的点数永不过期 | 第一节「4. AI 点数与每日签到」第二段 | 五、第 2 条（英文 5.2） |
| 免费获得的点数有有效期，以 App 内显示为准 | — | 五、第 2 条 |
| 点数只在 App 内用于 AI 功能，不能提现、转让 | — | 五、第 1、3 条 |
| 具体点数数量和价格以 App 内显示为准 | — | 五、第 4 条（价格以购买前 App 内显示的为准） |
| 会员是自动续期订阅，月付或年付，价格在购买前于 App 内显示 | 第三节「App 内购买」 | 六、第 1 条（会员（自动续期订阅）） |
| 到期前至少 24 小时可在 App Store 账户设置里取消自动续期，续期费用在到期前 24 小时内扣取 | — | 六、第 2 条 |
| 会员每月获赠 300 点，当月有效，不累积；年付也按月发 | — | 六、第 4 条（数量以 App 内显示为准；300 点来自会员计划第三节） |
| 会员功能（分类统计、资产分析、外币记账、不限个数的订阅和周期记账）以会员页为准；到期后超出上限的订阅和周期记账仍保留 | — | 六、第 5 条 |
| AI 的结果可能有误，请核对后再保存 | — | 四、第 1 条 |
| 统计和图表不构成理财建议 | — | 四、第 2 条 |
| 随时导出全部数据，换手机时从备份恢复 | 第六节「你的权利」的「查阅和复制」 | 六、第 1 条（建议定期导出）；第 2 条（导出文件没有加密，所以文案里不写备份加密） |
| 面容 ID / 密码锁在手机上验证 | 隐私政策里没有单独写，因为不涉及收集数据；本机验证的依据见 [app-store-privacy-labels.md](../rules/app-store-privacy-labels.md) 第一节「不上传的」 | — |

**会员的说法也以 yado_run `dev` 的用户协议第六节为准**（隐私政策第三节「App 内购买」是否已写会员，提审前核对一次）；描述里的用户协议和隐私政策链接已经在 2026-12-08 用 curl 核对过，四个都返回 200。

**点数说法以 yado_run `dev` 为准。** 需求里说线上（main）的用户协议还写着「不支持购买」，但这次在本机看到的 yado_run `origin/main`（2026-11-22 的提交 `2682026`）上，用户协议已经是「可以购买、买的点数永不过期」的写法，内容和 `dev` 一致。本机的远端引用可能不是最新，提审前请直接打开线上的页面核对一次（`https://my.yado1225.top/zh/legal/yadoa/terms/` 和英文版 `/legal/yadoa/terms/`）。

隐私政策和第三方信息共享清单，本机的 `origin/main` 是 2026-11-22 的版本，`dev` 是 2026-11-25，多了芽豆有物估值联动的内容。**提审前先发布 yado_run，让线上的法律文档追上 `dev`**，再提交审核。

### 3. 已知不一致

2026-12-01 已处理：`screenshots.html` 第 7 张图的「轻点背面 / 截图记账」（线上包里藏着）换成「订阅管理 / 扣费前提醒你」；第 6 张图标题从「只存在这台手机上」改成「默认只在手机上」（英文 Private by default），和描述的口径一致。2026-12-09：第 7 张图整帧换成「不登录，先试 5 次 AI 记账」（英文 Try AI entries 5 times first），不再展示订阅管理。

## 八、字数统计

在仓库根目录（yadoA）下运行。脚本读 `docs/appstore/listing.md`，按每个代码块上一行的字段注释取出内容，去掉首尾换行后用 `len()` 计数，打印字段、语言、字数、上限和是否超限；顺带检查关键词的格式、关键词有没有重复名称里的词、文案里有没有第一节第 3 条的禁用词，以及「免费」「free」出现在哪里（要人工看是不是只指点数）。有问题时退出码为 1。

```bash
python3 -I - <<'EOF'
import re
import sys
from pathlib import Path

# 苹果规定的字符数上限
LIMITS = {"name": 30, "subtitle": 30, "promo": 170, "description": 4000, "keywords": 100}
LABELS = {"name": "名称", "subtitle": "副标题", "promo": "宣传文本", "description": "描述", "keywords": "关键词"}
# 关键词里不能重复名称和副标题里的词（名称、副标题、关键词三个字段的词是合在一起搜的）
# 中文按子串比较，英文按单词比较（单复数算同一个词）；「记账」「账本」这类单字级的重叠不查，只查整词
NAME_WORDS = {
    "zh-Hans": ["芽豆", "账本", "语音记账", "多账户", "自动记账", "记账软件", "敲两下", "收支", "余额", "一目了然", "ai"],
    "zh-Hant": ["芽豆", "帳本", "語音記帳", "多帳戶", "自動記帳", "記帳軟體", "敲兩下", "收支", "餘額", "一目了然", "ai"],
    "en-US": ["yado", "asset", "ai", "expense", "tracker", "voice", "bookkeeping", "net", "worth"],
    "en-GB": ["yado", "asset", "ai", "expense", "tracker", "voice", "bookkeeping", "net", "worth"],
}
# 文案里不能出现的写法（第一节第 3 条），按正则匹配、不分大小写
BANNED = [
    r"广告", r"\bads?\b", r"advertis", r"端到端", r"end-to-end", r"ipad", r"横屏", r"landscape",
    r"最", r"第一", r"唯一", r"首个", r"国家级", r"顶级", r"100%", r"\b(best|first|only|most|top)\b", r"#1",
    r"重看引导", r"replay", r"帮助改进", r"help improve",
    r"数据联动", r"data link", r"更多芽豆", r"more from yado", r"头像", r"avatar",
    r"录音不上传", r"不离开手机",
]
# 要人工确认只指点数的词
REVIEW = [r"免费", r"\bfree\b"]

path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("docs/appstore/listing.md")
text = path.read_text(encoding="utf-8")
fence = chr(96) * 3
marker = re.escape("<!" + "-- field: ")
pattern = re.compile(marker + r"(\S+) (\S+) -->\n" + fence + r"\n(.*?)\n" + fence, re.S)
fields = [(lang, name, body.strip("\n")) for lang, name, body in pattern.findall(text)]

problems = 0
print("字段 | 语言 | 字数 | 上限 | 是否超限")
for lang, name, body in fields:
    base = name.split("-alt")[0]
    limit = LIMITS[base]
    count = len(body)
    problems += count > limit
    label = LABELS[base] + ("（备选）" if "-alt" in name else "")
    print(f"{label} | {lang} | {count} | {limit} | {'超限' if count > limit else '未超限'}")

for lang in NAME_WORDS:
    for base in LIMITS:
        if not any(f[0] == lang and f[1] == base for f in fields):
            problems += 1
            print(f"缺少字段：{lang} {base}")

for lang, name, body in fields:
    if name == "keywords":
        bad = []
        if ", " in body or "，" in body or "\n" in body:
            bad.append("逗号后有空格、用了中文逗号或换行了")
        if lang.startswith("en"):
            tokens = {t.rstrip("s") for t in re.split(r"[,\s]+", body.lower())}
            bad += [f"重复了名称或副标题里的「{w}」" for w in NAME_WORDS[lang] if w.rstrip("s") in tokens]
        else:
            bad += [f"重复了名称或副标题里的「{w}」" for w in NAME_WORDS[lang] if w in body.lower()]
        problems += len(bad)
        print(f"关键词检查 {lang}：{'；'.join(bad) if bad else '通过'}")

# 为了上架，简繁的名称、副标题、关键词（含备选名）都不写「资产」
SEARCH_BANNED = {"zh-Hans": ["资产"], "zh-Hant": ["資產"]}
asset_hits = [(lang, name) for lang, name, body in fields
              if name.split("-alt")[0] in ("name", "subtitle", "keywords")
              and any(w in body for w in SEARCH_BANNED.get(lang, []))]
problems += len(asset_hits)
print("资产检查：" + ("未发现" if not asset_hits else "；".join(f"{lang} {name} 写了资产" for lang, name in asset_hits)))

# 网址里的 .top 会被「top」命中，扫禁用词前先去掉网址
hits = [(lang, name, p) for lang, name, body in fields for p in BANNED if re.search(p, re.sub(r"https?://\S+", "", body), re.I)]
problems += len(hits)
print("禁用词检查：" + ("未发现" if not hits else "；".join(f"{lang} {name} 命中 {p}" for lang, name, p in hits)))

# 描述必须带用户协议（EULA）和隐私政策链接（审核指南 3.1.2），每行一个、放在最后
LINKS = {
    "zh-Hans": ["https://my.yado1225.top/zh/legal/yadoa/terms/", "https://my.yado1225.top/zh/legal/yadoa/privacy/"],
    "zh-Hant": ["https://my.yado1225.top/zh/legal/yadoa/terms/", "https://my.yado1225.top/zh/legal/yadoa/privacy/"],
    "en-US": ["https://my.yado1225.top/legal/yadoa/terms/", "https://my.yado1225.top/legal/yadoa/privacy/"],
    "en-GB": ["https://my.yado1225.top/legal/yadoa/terms/", "https://my.yado1225.top/legal/yadoa/privacy/"],
}
for lang, name, body in fields:
    if name == "description":
        last = body.splitlines()[-2:]
        ok = all(u in line for u, line in zip(LINKS[lang], last))
        problems += not ok
        print(f"链接检查 {lang}：{'通过' if ok else '描述末尾没有用户协议和隐私政策链接'}")

for lang, name, body in fields:
    for p in REVIEW:
        for m in re.finditer(p, body, re.I):
            print(f"人工确认 {lang} {name}：…{body[max(0, m.start() - 8):m.end() + 8]}…".replace("\n", " "))

print(f"共 {len(fields)} 个字段，{problems} 处问题")
sys.exit(1 if problems else 0)
EOF
```

实际输出（2026-12-20 运行，退出码 0）：

```text
字段 | 语言 | 字数 | 上限 | 是否超限
名称（备选） | zh-Hans | 9 | 30 | 未超限
名称（备选） | zh-Hans | 13 | 30 | 未超限
名称（备选） | en-US | 24 | 30 | 未超限
名称（备选） | en-US | 30 | 30 | 未超限
名称 | zh-Hans | 23 | 30 | 未超限
副标题 | zh-Hans | 19 | 30 | 未超限
宣传文本 | zh-Hans | 95 | 170 | 未超限
描述 | zh-Hans | 1885 | 4000 | 未超限
关键词 | zh-Hans | 99 | 100 | 未超限
名称 | en-US | 30 | 30 | 未超限
副标题 | en-US | 29 | 30 | 未超限
宣传文本 | en-US | 157 | 170 | 未超限
描述 | en-US | 3999 | 4000 | 未超限
关键词 | en-US | 99 | 100 | 未超限
名称 | zh-Hant | 23 | 30 | 未超限
副标题 | zh-Hant | 19 | 30 | 未超限
宣传文本 | zh-Hant | 95 | 170 | 未超限
描述 | zh-Hant | 1903 | 4000 | 未超限
关键词 | zh-Hant | 97 | 100 | 未超限
名称 | en-GB | 30 | 30 | 未超限
副标题 | en-GB | 29 | 30 | 未超限
宣传文本 | en-GB | 157 | 170 | 未超限
描述 | en-GB | 3999 | 4000 | 未超限
关键词 | en-GB | 99 | 100 | 未超限
关键词检查 zh-Hans：通过
关键词检查 en-US：通过
关键词检查 zh-Hant：通过
关键词检查 en-GB：通过
资产检查：未发现
禁用词检查：未发现
链接检查 zh-Hans：通过
链接检查 en-US：通过
链接检查 zh-Hant：通过
链接检查 en-GB：通过
人工确认 zh-Hans description：…数，每日签到也能免费领取，也可以在 …
人工确认 zh-Hans description：…永不过期；签到等免费获得的点数有有效…
人工确认 en-US description：…n gives free points,…
人工确认 en-US description：…expire. Free points …
人工确认 en-GB description：…n gives free points,…
人工确认 en-GB description：…expire. Free points …
共 24 个字段，0 处问题
```
