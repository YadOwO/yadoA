# 芽豆账本 App Store 上架资料

整理日期：2026-11-26；2026-12-01 补上订阅管理和记账币种；2026-12-08 补上会员（见下面的「2026-12-08 会员更新」）；2026-12-09 做了一轮搜索优化（见「2026-12-09 ASO 更新」）；2026-12-20 随 1.5 补上「敲两下截屏记账」ASO 与更新说明（见「2026-12-20 1.5 截屏记账 ASO 更新」）；2026-12-22 补满 1.6 简繁副标题，备好 `es-MX`（先不用，见「2026-12-22 ASO 补强」）。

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

## 2026-12-20 1.5 截图记账 ASO 更新

**底稿是 App Store Connect 线上 1.4.1 的文案**（2026-12-20 用 API 读回）：维护者 2026-12-17 在 ASC 里亲手改成「极简丝滑、纸墨」的口径（名称、副标题、宣传文本、描述、关键词都换了），这份文件当时没跟上。下面二、三、三之二节的字段现在 = 线上原文 + 1.5 的增量，提审时整块粘贴不会把维护者的改动冲掉。第一节「统一口径」里的口号、备选名还是旧的语音优先版本，只作历史参考。

1.5 的增量：

- **名称、副标题**：不动，保持线上原文。
- **宣传文本**：中文在「基础记账不登录也能用」前加一句「付完款敲两下手机背面，也能自动记一笔（会员）」；英文线上已 168/170，不动。宣传文本随时能改，不用等提审。
- **描述**：在「克制审美」一段后面加「敲两下截图记账（会员）」一段（中文三条、英文两条）；日常工具里加「导入其他记账 App 的账单，不需要会员」（英文放不下，只写在中文）；会员段补上截图记账、年度报告、导出为 Excel，「不需要会员」那句补上导入账单，并把「数据导出」写成「导出全部数据」，和会员的「导出为 Excel」分开。英文线上已 3998/4000，为放下新段落，删了开头第二段的最后一句、AI 点数和会员段里几处重复的半句，没有动审核必需的条款。
- **关键词**：简繁各加「截屏记账、截图记账、自动记账」（繁体「截屏記帳、截圖記帳、自動記帳」），去掉「存钱、明细、提醒」（「省钱」还在）；英文加 `screenshot`，去掉 `cash,card`。
- **不写「Beta」**：商店文字里写 beta 容易被审核按 2.2（测试版不上架）挑出来；App 里和官网照常标 Beta。
- **「截图不存进相册」**：苹果对快捷指令「截屏」动作截的图进不进相册没有官方说法；2026-12-21 维护者用 TestFlight 1.5 (4) 真机试过，相册里没多出截图，描述的截图记账一段加上了这句。英文为了放下这句，删了「日常工具」里重复的 ledger currency settings（会员段「不需要会员」那句还有），通知那句缩成 shows the entry。
- **锁屏**：写「手机锁着时要先解锁才会记」，不写「锁屏不触发」：Intent 要求解锁，面容 ID 当场解开时会接着记。

## 2026-12-21 ASO 更新（随下个版本提审）

目的是多拿搜索下载：12-10 到 12-20 的 123 次首次下载里有 101 次来自 App Store 搜索（包括看了帖子再搜名字的人）。宣传文本、描述、截图都不动，只改名称、副标题和关键词。

- **名称**（简繁）把「极简丝滑记账」调成「丝滑极简记账」，字数不变，维护者 2026-12-21 同意：名称里有了连着的「极简记账」；改之前搜这个词找不到芽豆，可能是中间隔了「丝滑」。英文名称不动。
- **副标题**从讲美感改成讲功能，维护者 2026-12-21 同意；美感留给截图和宣传文本。原来的「温润纸墨」「流畅跟手」几乎没人搜。
- **简繁关键词**：去掉和副标题重复的「语音记账、订阅管理」，多数词去掉「记账」两个字，腾出的位置补「多币种、汇率、海外、留学生、流水账、导入、小组件」。
- **英文关键词**：`voice`、`spending` 移到副标题，补 `simple`、`journal`、`currency`。
- **英式英文关键词**改填简体中文，见「英式英文关键词」下面的说明。

改之前的大致排名（2026-12-21，App Store 搜索接口，每个词最多看约 250 名，和手机上看到的可能差几名；上线两周后再查一次对比）：

| 中国区 | 排名 | 中国区 | 排名 |
| --- | --- | --- | --- |
| 多账户记账 | 1 | 语音记账 | 20 |
| 周期记账 | 3 | 信用卡记账 | 22 |
| 小票记账 | 12 | 手账记账 | 23 |
| 截图记账 | 14 | 个人记账 | 34 |
| 外币记账 | 15 | 家庭记账 | 38 |
| 订阅记账 | 15 | 日常记账 | 43 |
| 拍照记账 | 17 | AI记账 | 209 |
| 账户管理 | 19 | 自动记账 | 218 |

没搜到：极简记账、订阅管理、多币种记账、海外记账、留学生记账、本地记账、导入账单、记账小组件、开销记录、自动续费管理。美区查了 17 个英文词，也都没搜到。

如果两周后「截图记账」「周期记账」「外币记账」明显掉了，或英式英文那一栏的词一个都没出现，就把对应的改动退回去。

## 2026-12-22 ASO 补强（随 1.6 提审）

在 12-21 方向不变（保留维护者已定的名称、宣传文本、描述、截图）的基础上，补掉两个明显的词库空位：

- **简繁副标题填满高权重字数**：从 17/30 扩到 29/30，把原先挤在低权重关键词栏的 `AI`、`自动`、`截图记账`、`多币种`（繁中 `多幣別`）提进副标题，名称不动。「语音记账」（中国区排第 20）和「截图记账」（排第 14）都保留连着的整词，不拆开。
- **简繁关键词回填 1.5 新卖点**：腾出的位置补 `快捷指令、轻点背面、续费、本地、离线、导出、Excel`（繁中按台湾用语写 `捷徑、輕點背面、續訂、本機、離線、匯出、Excel`），去掉同义或低转化的「花销、生活、明细、省钱」。
- **备好 `es-MX`（墨西哥西班牙语），1.6 先不填进后台**（维护者 2026-12-22 同意）：App 没有西语界面，墨西哥区没上架，只有美区的西语用户会看到，还要另配截图；等美区英文词有起色再说。原来的打算：美区 App Store 同时索引 `en-US` 与 `es-MX`。`es-MX` 展示字段写合规西语，关键词栏填第二套不与 `en-US` 重复的英文长尾词（`bookkeeping,money,finance,wallet,cash,card,bank,export,excel,offline,private,widget,shortcut,tracker`，100/100），白拿一倍美区词库，且不影响英/澳/新/港的 `en-GB`。

## 2026-12-26 ASO 小调整（随 1.8 提审）

名称、副标题、宣传文本、描述、截图都不动，只换三个关键词，维护者 2026-12-26 同意。1.6 的文案才上线 4 天，改多了分不清是哪处起的作用。

- **简繁**：去掉「轻点背面」（繁中「輕點背面」），加「预算」（1.7 起有每月预算），「外币」改回整词「外币记账」。
- **英文**：`journal` 换成 `budget`。英式英文那一栏（填的中文词）不动。

2026-12-26 的大致排名（同一个搜索接口，括号里是 12-21 的）：

- 上升：多币种记账 8（无）、极简记账 17（无）、订阅记账 6（15）、留学生记账 4（无）。
- 下降：语音记账 79（20）、截图记账 37（14）、外币记账 55（15）、小票记账 29（12）、手账记账 46（23）、周期记账 4（3）。
- 没变：多账户记账 1。没搜到：记账、自动记账、AI记账、预算、预算记账、家庭记账、订阅管理。

1 月 5 日前后再查一次；「截图记账」「语音记账」还没回来的话，再考虑动副标题。

## 〇、怎么用

- 每个字段（名称、副标题、宣传文本、描述、关键词）都单独放在一个代码块里，整块复制粘贴，不要连标题和「字数」那一行一起选。
- 每个代码块上一行有一条看不见的注释，写着语言和字段名，第八节的脚本靠它找到文案，不要删。
- 改了文案，要重跑第八节的脚本，再把下面的总表、各字段后面的「字数」和第八节贴出来的输出一起改成新数字。
- 字数按苹果的算法：用 Python 的 `len()` 数字符，一个汉字算 1，空格、标点、换行都算。
- 先写的是简体中文（zh-Hans）和英文（en-US）两套，2026-12-02 又加了繁体中文（zh-Hant）和英式英文（en-GB），2026-12-22 新增墨西哥西班牙语（es-MX）扩充美区词库，见「三之二」。
- 截图、App 审核说明、App 隐私问卷（已在 [app-store-privacy-labels.md](../rules/app-store-privacy-labels.md) 第二节）、App 内购买商品的上架资料都不在这份文档里。

### 总表

| 字段 | 苹果上限 | zh-Hans 字数 | en-US 字数 | zh-Hant 字数 | en-GB 字数 | es-MX 字数 |
| --- | --- | --- | --- | --- | --- | --- |
| 名称 | 30 | 23 | 27 | 23 | 27 | 28 |
| 副标题 | 30 | 29 | 30 | 29 | 30 | 29 |
| 宣传文本 | 170 | 110 | 168 | 110 | 168 | 148 |
| 描述 | 4000 | 1967 | 3985 | 1982 | 3985 | 2639 |
| 关键词 | 100 | 100 | 94 | 98 | 96 | 100 |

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
| iPad、横屏 | iPad 已经支持，后台也有 iPad 截图，但现有文案都按 iPhone 写，先不加；要写时连同第八节脚本里的 `ipad` 一起放开。iPhone 只支持竖屏 |
| 「最」「第一」「唯一」「首个」「国家级」「顶级」「100%」这类绝对化用语 | 中国《广告法》禁止；中文文案里连「最近」这样带「最」字的词也不用，省得被机器筛到 |
| 单独写「免费」 | App 有内购和会员。要说基础功能时写「基础记账不登录也能用」「不需要会员」。「免费」只用在点数上（「签到免费领点数」），不能用来形容 App、功能或版本，也不写「免费版」；订阅和周期记账的上限写成「未开通会员时至多 3 个」 |
| 把会员功能写成人人可用 | 截图记账、分类统计、分类预算、资产分析、年度报告、外币记账、导出为 Excel、不限个数的订阅管理和周期记账要标「（会员）」（英文 Yado Asset Plus）。会员功能以会员计划 [2026-12-08-001-feat-membership-plan.md](../plans/2026-12-08-001-feat-membership-plan.md) 第五节为准，不写以后才做的功能 |
| 线上包里藏起来的功能：重看引导 | 只在「开发」页（只有从 Xcode 装的 DEBUG 包才有），线上看不到入口 |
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
芽豆账本 - 丝滑极简记账·多账户收支账单软件
```
字数：23 / 30

### 副标题

<!-- field: zh-Hans subtitle -->
```
AI语音记账·自动截图记账·订阅管理·多币种日常开销手账本
```
字数：29 / 30

### 宣传文本

<!-- field: zh-Hans promo -->
```
一款为 iPhone 打造的极简丝滑个人记账本。温润克制的纸墨版式，流畅跟手的动画与触感，让日常记账、多账户余额与订阅管理自然顺手。付完款敲两下手机背面，也能自动记一笔（会员）。基础记账不登录也能用，部分功能需开通会员。
```
字数：110 / 170

### 描述

<!-- field: zh-Hans description -->
```
芽豆账本（Yado Asset）是一款为 iPhone 打造的极简、丝滑、多账户个人记账 App。

我们把注意力放在每天反复触碰的细节上：温润克制的纸墨页面、零顿挫的跟手过渡、卡片落位时的物理弹性与细腻触感。没有杂乱入口，记一笔消费、翻看月历、核对各账户余额与净资产，全程流畅顺手，像翻开一本趁手的纸质手账。

【克制审美与丝滑交互】
· 温润留白的纸墨界面，浅色柔和、深色沉静，久看不累。
· 每一处手势与切换都经过物理曲线打磨——记账、切换账户、查看订阅卡叠、拖动趋势图，全程跟手丝滑。
· 桌面小组件、锁屏小组件与控制中心直达，不进 App 也能一触开记。

【敲两下截图记账（会员）】
· 付完款停在付款结果页，敲两下 iPhone 背面（或按操作按钮），后台自动记一笔，不用打开 App；通知告诉你记了哪一笔，点一下就能查看。
· 先在手机上识别，不联网、不用 AI 点数；拿不准时才交给 AI，每张消耗 AI 点数，需要登录、联网，不想用可以关掉。
· 截图不存进相册；同一张截图 24 小时内不会重复记，也不再扣点；手机锁着时要先解锁才会记。
· 不开会员也能先试 10 次。

【账户与净资产】
· 现金、储蓄卡、信用卡、信用支付（花呗、白条这类）、虚拟账户、投资、负债、债权，都可以建成账户，放在一处看。
· 账户页汇总净资产，不需要会员。
· 资产分析（会员）：按净资产、资产、负债看走势、负债率、构成和排行。

【图表与趋势】
· 按周、月、年看收入和支出，支持点按滑动查看每个数据点，不需要会员。
· 分类统计（会员）：用环形图按分类看钱花在了哪里、怎么变化。
· 每月预算：定一个数，首页一眼看到还能花多少，不需要会员。
· 分类预算（会员）：给想管的分类单独设一个数。

【多账本、订阅与日常工具】
· 多账本：旅行、装修这类事单独记一本，花了多少、花在哪一翻就知道，要不要算进每月收支由你定。未开通会员时 1 本，会员不限本数。
· 订阅管理：影音会员、AI 工具、云存储这些订阅记在一处，支持概览与月历双视图、试用期统计与扣费提醒。未开通会员时至多记 3 个，会员不限个数。
· 周期记账：房租、会员这类固定收支，到日子自动记上。未开通会员时至多 3 条，会员不限条数。
· 每日记账提醒、关键词与日期搜索、自由分类管理。
· 支持导入其他记账 App 导出的账单，不需要会员。
· 记账币种默认跟着手机地区走，也可以在设置里换；外币记账（会员）自动折算成账本主币种。

【语音记账与芽豆助手】
· 不想手动输入时，按住底部麦克风说一句「午饭 32，打车 28」，自动拆成两笔、分好类、选好账户。
· 记、改、删、查都可以直接说，或点键盘图标在芽豆助手里打字、拍小票记账。

【隐私与掌控】
· 基础记账不登录也能用，账本默认只存在这台手机上。
· 云端同步默认关闭，要不要同步由你打开，随时能关；登录本身不会上传账本。
· 语音由 iOS 系统转成文字，录音不会发送到芽豆的服务器。
· 面容 ID / 密码锁保护账本；随时「导出全部数据」备份，换手机时「从备份恢复」。

【AI 点数】
· 没登录时，每台设备可试用 5 次 AI 记账（语音、打字、拍小票）；用完后登录才能继续。AI 记账需要联网，使用时会消耗 AI 点数。
· 新账号会赠送点数，每日签到也能免费领取，也可以在 App 内购买。
· 在 App 内购买的点数永不过期；签到等免费获得的点数有有效期，以 App 内显示为准。
· 点数用于 App 内的 AI 功能，不能提现，也不能转让。具体数量和价格以 App 内显示为准。
· AI 的结果可能有误，请核对后再保存；统计和图表只是对你所记数据的整理，不构成理财建议。

【芽豆账本会员（自动续期订阅）】
· 按月或按年订阅，价格在购买前于 App 内显示。
· 会员每月获赠 300 点 AI 点数，当月有效，不累积到下个月；年付会员同样每月发放。
· 会员功能：截图记账、分类统计、分类预算、资产分析、年度报告、外币记账、导出为 Excel，以及不限个数的多账本、订阅管理和周期记账。
· 其余功能不需要会员，包括基础记账、账户与净资产、按周月年的图表、每月预算、每日签到、导入其他 App 的账单、「导出全部数据」和备份。
· 锁住的功能会先用示例数据演示，再由你决定是否订阅。
· 付款：确认购买后，费用记入你的 Apple 账户。订阅会自动续期，除非在当期结束前至少 24 小时关闭自动续期；续期费用在当期结束前 24 小时内扣取。可在 App Store 的账户设置里管理和取消订阅。

用户协议（EULA）：https://my.yadoapp.top/zh/legal/yadoa/terms/
隐私政策：https://my.yadoapp.top/zh/legal/yadoa/privacy/
```
字数：1967 / 4000

### 关键词

<!-- field: zh-Hans keywords -->
```
周期记账,截屏,拍照,小票,外币记账,汇率,预算,海外,留学生,个人,家庭,信用卡,银行卡,钱包,现金,余额,流水账,消费,图表,分类,导入,导出,Excel,小组件,备份,快捷指令,续费,本地,离线
```
字数：100 / 100

选词的原则：英文逗号分隔，逗号后不加空格；不重复名称和副标题里的词（芽豆、账本、极简、丝滑、多账户、收支、账单、软件、AI、语音、自动、截图、订阅、管理、多币种、日常、开销、手账）；「截屏」「小票」「本地」「离线」这类词和名称/副标题里的「记账」自动组合，「续费」与副标题里的「自动」组合，不用再带重复字，只保留整词「周期记账」「外币记账」；为了上架，名称、副标题、关键词都不写「资产」，所以也没有「净资产」；只写 App 里真有的功能；不写别家的商标（微信、支付宝这类名字不放进关键词）；「预算」和完整的「外币记账」是 1.8 换进来的（见「2026-12-26 ASO 小调整」）。

## 三、英文（en-US）

英文是按英文读者的习惯写的，不是逐字翻译。

### 名称

<!-- field: en-US name -->
```
Yado Asset: Expense Tracker
```
字数：27 / 30

### 副标题

<!-- field: en-US subtitle -->
```
Voice Spending Log & Net Worth
```
字数：30 / 30

### 宣传文本

<!-- field: en-US promo -->
```
A calm, silky-smooth expense tracker for iPhone. Crafted typography, fluid gestures, and multi-account net worth. Core ledger needs no account; some features need Plus.
```
字数：168 / 170

### 描述

<!-- field: en-US description -->
```
Yado Asset is a minimal, silky-smooth personal expense tracker and multi-account net worth ledger for iPhone.

Built with the quiet restraint of warm paper and ink, every interaction feels effortlessly fluid.

CRAFTED DESIGN & SILKY INTERACTION
• Warm paper-inspired surfaces with restrained typography in light and dark modes.
• Fluid motion across every gesture—quick entries, account switching and trend charts.
• Home Screen, Lock Screen and Control Center widgets to start in one tap.

SCREENSHOT BOOKKEEPING (YADO ASSET PLUS)
• On a payment screen, double-tap the back of your iPhone to log it in the background; a notification shows the entry.
• Read on device first (offline, no AI points); AI helps only if unsure (uses points). Screenshots aren't saved to Photos.

ACCOUNTS AND NET WORTH
• Cash, debit cards, credit cards, virtual accounts, investments, debts and receivables in one view.
• The Accounts tab sums up your net worth—no membership required.
• Asset analysis (Yado Asset Plus): net worth trend, debt ratio, breakdown and ranking.

CHARTS
• Income and expenses by week, month or year; scrub to inspect any point.
• Category breakdown (Yado Asset Plus): a ring chart of spending by category.
• Monthly budget: see what's left to spend. Category budgets need Yado Asset Plus.

SUBSCRIPTIONS, RECURRING & DAILY TOOLS
• Subscriptions: streaming, AI tools and more, with overview and calendar views, trial-period tracking, and renewal reminders. Up to 3, or unlimited with Yado Asset Plus.
• Recurring: rent and regular items log automatically when due. Up to 3, or unlimited with Yado Asset Plus.
• Extra ledgers: keep a trip or renovation separate. One, or unlimited with Yado Asset Plus.
• Daily reminder, keyword/date search and custom categories.
• Foreign-currency entries (Yado Asset Plus), converted to your main currency.

OPTIONAL VOICE ENTRY & YADO ASSISTANT
• Hold the mic and say "Lunch 32, taxi 28" to log several entries at once, or edit, delete and query by voice. You can also type or scan receipts in Yado Assistant.

PRIVATE BY DEFAULT, YOURS TO CONTROL
• Core bookkeeping works without an account, and your ledger stays on this phone by default.
• Cloud sync is off until you turn it on; turn it off anytime. Signing in does not upload your ledger.
• Speech is turned into text by iOS; recordings are not sent to Yado's servers.
• Face ID / Passcode Lock, full data export, and backup restore.

AI POINTS
• Not signed in? Try AI bookkeeping 5 times on this device, then sign in to continue. It needs internet and uses AI points.
• New accounts get points, Daily Check-in gives free points, and you can buy points in the app.
• Purchased points never expire; free points expire as shown in the app. Points work for in-app AI features and can't be cashed out or transferred.
• AI results can be wrong, so check entries before saving. Charts and stats summarize what you record and are not financial advice.

YADO ASSET PLUS (AUTO-RENEWING SUBSCRIPTION)
• Subscribe monthly or yearly; prices are shown in the app before purchase.
• Members get 300 AI points monthly (valid for that month, no rollover; yearly members get them monthly too), plus screenshot bookkeeping, category breakdown, category budgets, asset analysis, annual report, foreign-currency entries, Excel export, and unlimited extra ledgers, subscriptions and recurring entries.
• Without membership: basic bookkeeping, accounts and net worth, weekly/monthly/yearly charts, monthly budget, ledger currency, Daily Check-in, and full data export/backup.
• Locked features show a sample-data demo before you buy.
• Payment is charged to your Apple Account at confirmation. Subscriptions renew automatically unless cancelled at least 24 hours before the current period ends, with renewal charged within 24 hours before period end. Manage or cancel in App Store account settings.

Terms of Use (EULA): https://my.yadoapp.top/legal/yadoa/terms/
Privacy Policy: https://my.yadoapp.top/legal/yadoa/privacy/
```
字数：3985 / 4000

### 关键词

<!-- field: en-US keywords -->
```
simple,minimal,screenshot,receipt,subscription,recurring,bill,income,ledger,budget,currency,ai
```
字数：94 / 100

选词的原则同中文：英文逗号分隔，逗号后不加空格；不重复名称和副标题里的 Yado、Asset、Expense、Tracker、Voice、Spending、Log、Net、Worth（单复数算同一个词，所以也不写 expenses）；不写别家的商标；`budget` 是 1.8 换进来的。

## 三之二、繁體中文（zh-Hant）和英式英文（en-GB）

2026-12-02 加。苹果的商店按语言显示：英国、新加坡、韩国、香港、台湾的商店不显示美式英文（en-US），所以要单独建这两个版本。繁体给香港和台湾共用，用台湾用语，金额例子按台币；英式英文沿用美式英文的文案，只改英式拼写。法律页网址仍填简体中文和英文那两个（官网没有繁体版），描述末尾的用户协议和隐私政策链接也是这样：繁体描述放简体中文那两个，英式英文描述放英文那两个。

### 繁體名稱

<!-- field: zh-Hant name -->
```
芽豆帳本 - 絲滑極簡記帳·多帳戶收支帳單軟體
```
字数：23 / 30

### 繁體副標題

<!-- field: zh-Hant subtitle -->
```
AI語音記帳·自動截圖記帳·訂閱管理·多幣別日常開銷手帳本
```
字数：29 / 30

### 繁體宣傳文本

<!-- field: zh-Hant promo -->
```
一款為 iPhone 打造的極簡絲滑個人記帳本。溫潤克制的紙墨版式，流暢跟手的動畫與觸感，讓日常記帳、多帳戶餘額與訂閱管理自然順手。付完款敲兩下手機背面，也能自動記一筆（會員）。基本記帳不登入也能用，部分功能需開通會員。
```
字数：110 / 170

### 繁體描述

<!-- field: zh-Hant description -->
```
芽豆帳本（Yado Asset）是一款為 iPhone 打造的極簡、絲滑、多帳戶個人記帳 App。

我們把注意力放在每天反覆觸碰的細節上：溫潤克制的紙墨頁面、零頓挫的跟手過渡、卡片落位時的物理彈性與細膩觸感。沒有雜亂入口，記一筆消費、翻看月曆、核對各帳戶餘額與淨資產，全程流暢順手，像翻開一本趁手的紙本手帳。

【克制審美與絲滑互動】
· 溫潤留白的紙墨介面，淺色柔和、深色沉靜，久看不累。
· 每一處手勢與切換都經過物理曲線打磨——記帳、切換帳戶、檢視訂閱卡疊、拖動趨勢圖，全程跟手絲滑。
· 桌面小工具、鎖定畫面小工具與控制中心直達，不進 App 也能一觸開記。

【敲兩下截圖記帳（會員）】
· 付完款停在付款結果頁，敲兩下 iPhone 背面（或按動作按鈕），背景自動記一筆，不用開啟 App；通知告訴你記了哪一筆，點一下就能查看。
· 先在手機上辨識，不連網、不用 AI 點數；拿不準時才交給 AI，每張消耗 AI 點數，需要登入、連網，不想用可以關掉。
· 截圖不會存進相簿；同一張截圖 24 小時內不會重複記，也不再扣點；手機鎖著時要先解鎖才會記。
· 不開會員也能先試 10 次。

【帳戶與淨資產】
· 現金、金融卡、信用卡、信用支付（先買後付）、虛擬帳戶、投資、負債、債權，都可以建成帳戶，放在一起看。
· 帳戶頁彙總淨資產，不需要會員。
· 資產分析（會員）：按淨資產、資產、負債看走勢、負債率、組成和排行。

【圖表與趨勢】
· 按週、月、年看收入和支出，支援點按滑動檢視每個資料點，不需要會員。
· 分類統計（會員）：用環形圖按分類看錢花在哪裡、怎麼變化。
· 每月預算：定一個數，首頁一眼看到還能花多少，不需要會員。
· 分類預算（會員）：給想管的分類單獨設一個數。

【多帳本、訂閱與日常工具】
· 多帳本：旅行、裝修這類事單獨記一本，花了多少、花在哪一翻就知道，要不要算進每月收支由你定。未開通會員時 1 本，會員不限本數。
· 訂閱管理：影音會員、AI 工具、雲端儲存這些訂閱記在一起，支援概覽與月曆雙視圖、試用期統計與扣款提醒。未開通會員時至多記 3 個，會員不限個數。
· 週期記帳：房租、會員這類固定收支，到日子自動記上。未開通會員時至多 3 筆，會員不限筆數。
· 每日記帳提醒、關鍵字與日期搜尋、自由分類管理。
· 支援匯入其他記帳 App 匯出的帳單，不需要會員。
· 記帳幣別預設跟著手機地區，也可以在設定裡更換；外幣記帳（會員）自動換算成帳本主要幣別。

【語音記帳與芽豆助手】
· 不想手動輸入時，按住底部麥克風說一句「午餐 120，計程車 180」，自動拆成兩筆、分好類、選好帳戶。
· 記、改、刪、查都可以直接說，或點鍵盤圖示在芽豆助手裡打字、拍收據記帳。

【隱私與掌控】
· 基本記帳不登入也能用，帳本預設只存在這支手機上。
· 雲端同步預設關閉，要不要同步由你開啟，隨時能關；登入本身不會上傳帳本。
· 語音由 iOS 系統轉成文字，錄音不會傳送到芽豆的伺服器。
· Face ID / 密碼鎖保護帳本；隨時「匯出全部資料」備份，換手機時「從備份回復」。

【AI 點數】
· 沒登入時，每台裝置可試用 5 次 AI 記帳（語音、打字、拍收據）；用完後登入才能繼續。AI 記帳需要連網，使用時會消耗 AI 點數。
· 新帳號會贈送點數，每日簽到也能免費領取，也可以在 App 內購買。
· 在 App 內購買的點數永不過期；簽到等免費獲得的點數有有效期限，以 App 內顯示為準。
· 點數用於 App 內的 AI 功能，不能提領，也不能轉讓。具體數量和價格以 App 內顯示為準。
· AI 的結果可能有誤，請核對後再儲存；統計和圖表只是對你所記資料的整理，不構成理財建議。

【芽豆帳本會員（自動續期訂閱）】
· 按月或按年訂閱，價格在購買前於 App 內顯示。
· 會員每月獲贈 300 點 AI 點數，當月有效，不累積到下個月；年付會員同樣每月發放。
· 會員功能：截圖記帳、分類統計、分類預算、資產分析、年度報告、外幣記帳、匯出為 Excel，以及不限個數的多帳本、訂閱和週期記帳。
· 其餘功能不需要會員，包括基本記帳、帳戶與淨資產、按週月年的圖表、每月預算、每日簽到、匯入其他 App 的帳單、「匯出全部資料」和備份。
· 鎖住的功能會先用範例資料示範，再由你決定是否訂閱。
· 付款：確認購買後，費用會從你的 Apple 帳號扣款。訂閱會自動續期，除非在目前期間結束前至少 24 小時關閉自動續期；續期費用會在期間結束前 24 小時內扣款。可在 App Store 的帳號設定裡管理和取消訂閱。

使用者條款（EULA）：https://my.yadoapp.top/zh/legal/yadoa/terms/
隱私權政策：https://my.yadoapp.top/zh/legal/yadoa/privacy/
```
字数：1982 / 4000

### 繁體關鍵詞

<!-- field: zh-Hant keywords -->
```
週期記帳,截屏,拍照,收據,外幣記帳,匯率,預算,海外,留學生,個人,家庭,信用卡,金融卡,錢包,現金,餘額,流水帳,消費,圖表,分類,匯入,匯出,Excel,小工具,備份,捷徑,續訂,本機,離線
```
字数：98 / 100

### 英式英文名称

<!-- field: en-GB name -->
```
Yado Asset: Expense Tracker
```
字数：27 / 30

### 英式英文副标题

<!-- field: en-GB subtitle -->
```
Voice Spending Log & Net Worth
```
字数：30 / 30

### 英式英文宣传文本

<!-- field: en-GB promo -->
```
A calm, silky-smooth expense tracker for iPhone. Crafted typography, fluid gestures, and multi-account net worth. Core ledger needs no account; some features need Plus.
```
字数：168 / 170

### 英式英文描述

<!-- field: en-GB description -->
```
Yado Asset is a minimal, silky-smooth personal expense tracker and multi-account net worth ledger for iPhone.

Built with the quiet restraint of warm paper and ink, every interaction feels effortlessly fluid.

CRAFTED DESIGN & SILKY INTERACTION
• Warm paper-inspired surfaces with restrained typography in light and dark modes.
• Fluid motion across every gesture—quick entries, account switching and trend charts.
• Home Screen, Lock Screen and Control Center widgets to start in one tap.

SCREENSHOT BOOKKEEPING (YADO ASSET PLUS)
• On a payment screen, double-tap the back of your iPhone to log it in the background; a notification shows the entry.
• Read on device first (offline, no AI points); AI helps only if unsure (uses points). Screenshots aren't saved to Photos.

ACCOUNTS AND NET WORTH
• Cash, debit cards, credit cards, virtual accounts, investments, debts and receivables in one view.
• The Accounts tab sums up your net worth—no membership required.
• Asset analysis (Yado Asset Plus): net worth trend, debt ratio, breakdown and ranking.

CHARTS
• Income and expenses by week, month or year; scrub to inspect any point.
• Category breakdown (Yado Asset Plus): a ring chart of spending by category.
• Monthly budget: see what's left to spend. Category budgets need Yado Asset Plus.

SUBSCRIPTIONS, RECURRING & DAILY TOOLS
• Subscriptions: streaming, AI tools and more, with overview and calendar views, trial-period tracking, and renewal reminders. Up to 3, or unlimited with Yado Asset Plus.
• Recurring: rent and regular items log automatically when due. Up to 3, or unlimited with Yado Asset Plus.
• Extra ledgers: keep a trip or renovation separate. One, or unlimited with Yado Asset Plus.
• Daily reminder, keyword/date search and custom categories.
• Foreign-currency entries (Yado Asset Plus), converted to your main currency.

OPTIONAL VOICE ENTRY & YADO ASSISTANT
• Hold the mic and say "Lunch 32, taxi 28" to log several entries at once, or edit, delete and query by voice. You can also type or scan receipts in Yado Assistant.

PRIVATE BY DEFAULT, YOURS TO CONTROL
• Core bookkeeping works without an account, and your ledger stays on this phone by default.
• Cloud sync is off until you turn it on; turn it off anytime. Signing in does not upload your ledger.
• Speech is turned into text by iOS; recordings are not sent to Yado's servers.
• Face ID / Passcode Lock, full data export, and backup restore.

AI POINTS
• Not signed in? Try AI bookkeeping 5 times on this device, then sign in to continue. It needs internet and uses AI points.
• New accounts get points, Daily Check-in gives free points, and you can buy points in the app.
• Purchased points never expire; free points expire as shown in the app. Points work for in-app AI features and can't be cashed out or transferred.
• AI results can be wrong, so check entries before saving. Charts and stats summarise what you record and are not financial advice.

YADO ASSET PLUS (AUTO-RENEWING SUBSCRIPTION)
• Subscribe monthly or yearly; prices are shown in the app before purchase.
• Members get 300 AI points monthly (valid for that month, no rollover; yearly members get them monthly too), plus screenshot bookkeeping, category breakdown, category budgets, asset analysis, annual report, foreign-currency entries, Excel export, and unlimited extra ledgers, subscriptions and recurring entries.
• Without membership: basic bookkeeping, accounts and net worth, weekly/monthly/yearly charts, monthly budget, ledger currency, Daily Check-in, and full data export/backup.
• Locked features show a sample-data demo before you buy.
• Payment is charged to your Apple Account at confirmation. Subscriptions renew automatically unless cancelled at least 24 hours before the current period ends, with renewal charged within 24 hours before period end. Manage or cancel in App Store account settings.

Terms of Use (EULA): https://my.yadoapp.top/legal/yadoa/terms/
Privacy Policy: https://my.yadoapp.top/legal/yadoa/privacy/
```
字数：3985 / 4000

### 英式英文关键词

<!-- field: en-GB keywords -->
```
极简记账,记账本,记账软件,订阅记账,手账本,账户管理,账单管理,开销记录,会员订阅,自动记账,本地记账,海外记账,留学生记账,多币种记账,记账小组件,AI记账本,语音记账本,导入账单,流水账
```
字数：96 / 100

这一栏故意填简体中文：中国大陆的商店支持简体中文和英式英文两种语言，业内普遍认为两种语言的关键词都会参与搜索（苹果只公布了每个商店支持哪些语言，没有明说这一点，所以当作一次试验）。不同语言的词不会跨语言组合，所以这里每个词都写完整，不靠名称里的「记账」去拼。代价是英国、新加坡等显示英式英文的商店只剩名称和副标题里的英文词。

### 墨西哥西班牙语（es-MX，扩充美区词库）

2026-12-22 写好，**1.6 先不填进后台**，原因见「2026-12-22 ASO 补强」。美区 App Store 同时索引 `en-US` 与 `es-MX`。展示给墨西哥和美区西语用户的名称、副标题、宣传文本和描述按自然西语撰写；关键词栏填第二套英文长尾词（不与 `en-US` 重复，并放入 `tracker` 供本栏内自由组合如 `money tracker`、`finance tracker`、`offline tracker`）。

#### es-MX 名称

<!-- field: es-MX name -->
```
Yado Asset: Gastos y Cuentas
```
字数：28 / 30

#### es-MX 副标题

<!-- field: es-MX subtitle -->
```
Registro por voz y patrimonio
```
字数：29 / 30

#### es-MX 宣传文本

<!-- field: es-MX promo -->
```
Un registro de gastos minimalista para iPhone con cuentas y patrimonio neto. Registra por voz o captura (Plus). El libro básico funciona sin cuenta.
```
字数：148 / 170

#### es-MX 描述

<!-- field: es-MX description -->
```
Yado Asset es una app minimalista y fluida de control de gastos, cuentas y patrimonio neto para iPhone.

Inspirada en el papel y la tinta, ofrece un diseño sereno en modo claro y oscuro, transiciones suaves y widgets de inicio, bloqueo y Centro de Control.

REGISTRO POR CAPTURA (YADO ASSET PLUS)
• En una pantalla de pago, toca dos veces la parte trasera del iPhone (o el botón de Acción) para registrar el gasto en segundo plano; una notificación muestra el movimiento.
• Elige reconocimiento en el dispositivo (sin conexión ni puntos IA) o con IA (usa puntos IA). Las capturas no se guardan en Fotos.

CUENTAS Y PATRIMONIO NETO
• Reúne efectivo, tarjetas de débito y crédito, cuentas virtuales, inversiones, deudas y cobros pendientes en un solo lugar.
• La pestaña Cuentas calcula tu patrimonio neto sin suscripción.
• Análisis patrimonial (Yado Asset Plus): evolución, nivel de deuda, composición y resumen.

GRÁFICAS, SUSCRIPCIONES Y MONEDAS
• Ingresos y gastos por semana, mes o año sin suscripción; desglose por categoría con Yado Asset Plus.
• Suscripciones y movimientos periódicos con recordatorios antes del cobro (hasta 3 de cada tipo sin Plus; ilimitados con Yado Asset Plus).
• Moneda principal configurable; movimientos en moneda extranjera con conversión automática (Yado Asset Plus).

ENTRADA POR VOZ Y ASISTENTE YADO
• Mantén pulsado el micrófono y di varios gastos en una frase, o escribe y escanea recibos en el Asistente Yado.

PRIVACIDAD Y CONTROL
• El registro básico funciona sin iniciar sesión y tus datos permanecen en el iPhone por defecto.
• La sincronización en la nube está desactivada hasta que la actives. La voz se transcribe con iOS y el audio no se envía a los servidores de Yado.
• Bloqueo con Face ID o código, exportación completa y restauración local.

PUNTOS IA Y YADO ASSET PLUS (SUSCRIPCIÓN AUTORRENOVABLE)
• Sin cuenta puedes probar 5 registros con IA por dispositivo; después inicia sesión para usar puntos IA (regalo de bienvenida, registro diario, paquetes que no caducan o 300 puntos mensuales con Plus).
• Yado Asset Plus (mensual o anual; precios visibles en la app antes de comprar) incluye 300 puntos IA al mes sin acumulación, registro por captura, categorías, análisis patrimonial, informe anual, moneda extranjera, exportación a Excel y suscripciones/periódicos ilimitados.
• El cargo se realiza a tu cuenta de Apple al confirmar y se renueva automáticamente salvo cancelación al menos 24 horas antes del fin del periodo en los ajustes de App Store.

Términos de uso (EULA): https://my.yadoapp.top/legal/yadoa/terms/
Política de privacidad: https://my.yadoapp.top/legal/yadoa/privacy/
```
字数：2639 / 4000

#### es-MX 关键词

<!-- field: es-MX keywords -->
```
bookkeeping,money,finance,wallet,cash,card,bank,export,excel,offline,private,widget,shortcut,tracker
```
字数：100 / 100

## 三之三、1.5 版本更新说明（What's New）

这一版写得太长，只作存档；以后照「三之四」的规矩写。

提审 1.5 时直接复制到 App Store Connect 的「此版本的新增内容」（不计入第八节字段检查，但同样不写「Beta」「最」、不写 iPad）。对照 1.4.1（main 上 f12c73a）之后合进来的功能写：截图记账（会员）、导出为 Excel（会员）、导入账单改成不要会员、新手引导的截图记账演示、宽屏两栏细节、新版本提醒可稍后或跳过。

### 简体中文（zh-Hans）

```
· 新增截图记账（会员）：付完款停在付款结果页，敲两下 iPhone 背面（或按操作按钮），后台自动记一笔，不用打开 App；通知告诉你记了哪一笔，点一下就能查看。
· 识别方式二选一：本机识别不联网、不用 AI 点数；AI 识别能认更多版式，每张消耗 AI 点数。在「我的 › 设置 › 截图记账」跟着引导设置一次，约 1 分钟，也有教学视频。
· 新增导出为 Excel（会员）：账单导出成表格，用电脑查看、整理。
· 从其他记账 App 导入账单，现在不需要会员。
· 新手引导加上截图记账的演示；宽屏两栏布局和多处交互细节打磨；新版本提醒可以 3 天后再提醒，或跳过这个版本。
```

### 繁體中文（zh-Hant）

```
· 新增截圖記帳（會員）：付完款停在付款結果頁，敲兩下 iPhone 背面（或按動作按鈕），背景自動記一筆，不用開啟 App；通知告訴你記了哪一筆，點一下就能查看。
· 辨識方式二選一：本機辨識不連網、不用 AI 點數；AI 辨識能認更多版式，每張消耗 AI 點數。在「我的 › 設定 › 截圖記帳」跟著引導設定一次，約 1 分鐘，也有教學影片。
· 新增匯出為 Excel（會員）：帳單匯出成表格，用電腦查看、整理。
· 從其他記帳 App 匯入帳單，現在不需要會員。
· 新手引導加上截圖記帳的示範；寬螢幕兩欄版面和多處互動細節打磨；新版本提醒可以 3 天後再提醒，或略過這個版本。
```

### 英文（en-US / en-GB）

```
• New: Screenshot Bookkeeping (Yado Asset Plus). On a payment screen, double-tap the back of your iPhone (or press the Action button) to log it in the background without opening the app. A notification shows what was recorded; tap it to see the entry.
• Read it on device (offline, no AI points) or with AI (more layouts, uses AI points). Set it up once in Profile › Settings › Screenshot Bookkeeping; it takes about a minute, and there's a tutorial video.
• New: Export to Excel (Yado Asset Plus): your records as a spreadsheet, ready for your computer.
• Importing bills from other apps no longer needs Yado Asset Plus.
• Onboarding now shows Screenshot Bookkeeping; refined two-column wide layout and interactions; update reminders can wait 3 days or skip a version.
```

## 三之四、1.6 版本更新说明（What's New）

**1.6 已经发布，这一节的文案只作存档；** 下面「更新说明怎么写」的规矩以后各版继续照用。1.7 的文案见「三之五」。对照 1.5（build 4，合并 `60d6d69`）之后合进 dev 的功能写，截至 2026-12-21 的 `93046ca`。

没写的：首次引导改版（老用户看不到）、评分弹窗时机、问题修复。如果 1 月过后才上线，删掉「新年特别版」那一条。

### 更新说明怎么写（1.6 起都照这样）

App 里的「发现新版本」弹窗原样显示这段文字，写长了就是给用户添负担。维护者 2026-12-21 定的规矩：

- 一个功能一行、一句话，只说有什么；不讲怎么用、不写设置路径和规则细节，想看的人自己进去看。
- 只挑用户会在意的，三到五条；中文一行尽量不超过 18 个字，手机上不折行。
- 小修小补合成一句，或者不写。
- 会员功能仍然在后面标「（会员）」（英文 Yado Asset Plus），第一节第 3 条不能写的话同样适用。

### 简体中文（zh-Hans）

```
· 豆架：一天一颗豆，一个月一罐
· 1 月有新年特别版的罐子
· 月度报告可以分享成图片
· 记过账的账户也能永久删除
· 银行卡可以更换所属银行
```

### 繁體中文（zh-Hant）

```
· 豆架：一天一顆豆，一個月一罐
· 1 月有新年特別版的罐子
· 月度報告可以分享成圖片
· 記過帳的帳戶也能永久刪除
· 銀行卡可以更換所屬銀行
```

### 英文（en-US / en-GB）

```
• Bean Shelf: a jar of beans for each month
• A special New Year jar in January
• Share your Monthly Report as an image
• Permanently delete accounts that have entries
• Change the bank on your cards
```

## 三之五、1.7 版本更新说明（What's New）

提审时复制到「此版本的新增内容」，照「三之四」里「更新说明怎么写」的规矩写。写的是 1.6 之后加的功能：每月预算（不需要会员）、分类预算（会员功能）、记账礼包（一个月记满 7 天送一次 AI 点数，不需要会员，要登录；不能提评分，见 [ledger-gift-rules.md](../rules/ledger-gift-rules.md)）、App 内兑换码（会员页和 AI 点数页，打开的是苹果的兑换框）；提审前再有功能合进来，按同样的规矩增减。四个描述已经为这一版补上预算那几行，英文两版为了留在 4000 字内删掉了两处修饰性的半句。

提审前先确认：

- `yadoA_be` 已经接受同步类型 `budget`，并且发布到两台服务器，否则带预算的整批上传会被拒绝（见 [budget-rules.md](../rules/budget-rules.md)）。
- `yado_ai` 已经在两台服务器执行迁移 `0023_ledger_gifts.sql` 并发布，否则用户记满 7 天也看不到礼包。
- App 和小组件的版本号是 1.7（2026-12-22 已改）。

### 简体中文（zh-Hans）

```
· 每月预算：首页看到还能花多少
· 分类也能单独设预算（会员）
· 记账礼包：每月记满 7 天送点数
· 会员和点数可以用兑换码了
```

### 繁體中文（zh-Hant）

```
· 每月預算：首頁看到還能花多少
· 分類也能單獨設預算（會員）
· 記帳禮包：每月記滿 7 天送點數
· 會員和點數可以用兌換碼了
```

### 英文（en-US / en-GB）

```
• Monthly budget: see what's left to spend
• Budgets by category (Yado Asset Plus)
• Logging Gift: AI points for 7 days of entries a month
• Redeem codes for membership and AI points
```

## 三之六、1.8 版本更新说明（What's New）

提审时复制到「此版本的新增内容」，照「三之四」里「更新说明怎么写」的规矩写。写的是 1.7 之后加的功能：记住的习惯（不需要会员）、截图记账拿不准会问（会员功能）、AI 结果可以点赞点踩（要登录）、意见反馈发图片（要登录）、手绘线条收正。

没写的：DeepSeek 模型（第一节第 3 条不写 AI 服务商的名字，而且广州没配密钥时大陆看不到）、公告弹层（用户不用知道有这个机制）、「帮忙改进 AI」送 60 点（App 里会提示）、首次引导改动（老用户看不到）。

提审前先确认：

- `yado_ai`（迁移 0024–0027）、`yado_hub`（迁移 0009、0010）已经发到两台服务器，yado_run 的 1.8 法律文本已经上线，大陆镜像也更新了。
- App Store Connect 的隐私标签按 [app-store-privacy-labels.md](../rules/app-store-privacy-labels.md) 第二节改好。
- App 和小组件的版本号是 1.8（2026-12-25 已改）。

### 简体中文（zh-Hans）

```
· 记住你改过的分类，下次照着记
· 截图记账拿不准时会问你（会员）
· AI 记得好不好，点一下告诉我们
· 意见反馈可以发图片了
· 手绘线条更齐整
```

### 繁體中文（zh-Hant）

```
· 記住你改過的分類，下次照著記
· 截圖記帳拿不準時會問你（會員）
· AI 記得好不好，點一下告訴我們
· 意見回饋可以傳圖片了
· 手繪線條更齊整
```

### 英文（en-US / en-GB）

```
• Remembers the categories you correct
• Screenshot bookkeeping asks when unsure (Yado Asset Plus)
• Rate AI results with a tap
• Send images with your feedback
• Tidier hand-drawn lines
```

## 三之七、1.8.1 版本更新说明（What's New）

提审时复制到「此版本的新增内容」，照「三之四」里「更新说明怎么写」的规矩写。写的是 1.8 之后加的功能：预算小组件（不需要会员）、截图记账免费试 10 次（每台设备，用 AI 识别仍要登录、扣点）、换头像时裁剪（要登录）、按住说话和弹窗按钮的修复。

没写的：截图记账每张改扣 1 点（点数由后端定，以后可能再调）。描述里简繁中文的「敲两下截图记账」补了一行「不开会员也能先试 10 次」；英文两版离 4000 字上限只差十几个字，放不下，没改。

提审前先确认：

- `yado_ai`（迁移 0028）和 `yado_console` 已经发到两台服务器。
- yado_run 的截图记账说明、头像裁剪的开源组件说明已经和这一版一起准备好，App 上线当天发布。
- App 和小组件的版本号是 1.8.1（2026-12-27 已改）。

### 简体中文（zh-Hans）

```
· 预算小组件：今天还能花多少
· 不开会员也能先试 10 次截图记账
· 换头像时可以裁剪
· 按住说话更稳，弹窗按钮更清楚
```

### 繁體中文（zh-Hant）

```
· 預算小工具：今天還能花多少
· 不開會員也能先試 10 次截圖記帳
· 換頭像時可以裁剪
· 按住說話更穩，彈窗按鈕更清楚
```

### 英文（en-US / en-GB）

```
• Budget widget: what you can still spend today
• Try screenshot bookkeeping 10 times without Plus
• Crop your profile photo
• Steadier hold-to-speak, clearer buttons
```

## 三之八、1.9 版本更新说明（What's New）

原来叫 1.8.2，只上过内部 TestFlight；界面改动大，维护者 2026-12-29 定改叫 1.9。**先只上内部 TestFlight，还没定什么时候送审。** 提审时复制到「此版本的新增内容」，照「三之四」里「更新说明怎么写」的规矩写；提审前再有功能合进来，按同样的规矩增减。写的是 1.8.1 之后加的功能：「我的」、记账、图表三页重新排版，首页日历（人人免费），在原来那笔支出上记退款，所有填金额的地方都能写加减乘除，新年第一罐封好送点数（要登录，每个账号一次）。

没写的：截图记账先在手机上认、拿不准才交给 AI（会员功能，满五行后让位给人人能用的算式）、节日皮肤（显示不显示由后台定）、按住月份换月（App 里有引导）、周期记账分组和红勾、免费兑换点数后还能买新人包（只和少数人有关），以及这些修复：App 自己退出登录、新装后第一次按住说话会断、导入账单时转账算进收支、空月份不能继续上拉。

提审前先确认：

- `yado_ai` 的封罐赠点接口（`/v1/billing/jar-gift`）已经发到两台服务器。新年第一罐最早北京时间 2027-01-09 18:00 能领，最好在那之前上架；3 月以后才上架的话，删掉「新年第一罐」那一条。
- `yado_ai` 的迁移 0029–0031 和 `yado_console` 已经发到两台服务器（2026-12-29 已发）。
- yado_run 里跟着「我的」页改的路径说明，和 App 同一天上线。
- 两台服务器的「皮肤」都选了 2027 新年，不然更新后看不到装饰。
- App 和小组件的版本号是 1.9（2026-12-29 已改）。

### 简体中文（zh-Hans）

```
· 「我的」、记账、图表页更清爽
· 首页日历：每天结余一眼看清
· 退款直接记在原来那笔上
· 填金额时能直接加减乘除
· 新年第一罐封好，送点数
```

### 繁體中文（zh-Hant）

```
· 「我的」、記帳、圖表頁更清爽
· 首頁日曆：每天結餘一眼看清
· 退款直接記在原來那筆上
· 填金額時能直接加減乘除
· 新年第一罐封好，送點數
```

### 英文（en-US / en-GB）

```
• Cleaner Profile, Home and Charts pages
• Home calendar: see each day's balance
• Record refunds on the original expense
• Do the math right in any amount field
• Fill your New Year jar, get AI Points
```

## 三之九、1.9.1 版本更新说明（What's New）

小版本，从 v1.9 拉的补丁分支 `fix/1.9.1`，不含 dev 上的多账本等新功能，不依赖后端改动。起因：有年费用户换了登录方式，不小心建了新账号，会员和点数都用不上，自己却没察觉。

没写的：从控制中心或小组件来记账时，公告等记完再弹；「数据与同步」页的说明改成先教换回原账号。

### 简体中文（zh-Hans）

```
· 登错账号、会员用不上时，首页会提醒你
```

### 繁體中文（zh-Hant）

```
· 登錯帳號、會員用不上時，首頁會提醒你
```

### 英文（en-US / en-GB）

```
• A reminder on the home page when your membership is on another account
```

## 三之十、1.10 版本更新说明（What's New）

1.9.1 之后 dev 上的全部改动，主要是多账本。商店页的名称、副标题、关键词、截图这次不动，留给后面单独一版（见 2027-01 的商店页改版）；描述只补了事实：多账本一行、账户里的信用支付、会员功能列表里的多账本，英文为了放得下删短了几句原有的话。

没写的：小账本里的「默认记到这本」「算进日常」「按日期添加」（App 里有引导）、导出时选一本、新建账户多 11 家大陆银行（只有大陆地区看得到，并进信用支付那行会太长）、「怎么退订」从后端拿、公告收进首页小纸条、灵动岛落款，以及几处修复。

提审前先确认：

- `yadoA_be` 认识 `small_ledger`、`small_ledger_link`（2027-01-01 已发，两台）。
- `yado_ai`（迁移 0033、银行名单、退订做法、不登录也能取的图标名单）、`yado_hub`（迁移 0015）、`yado_console` 已经发到两台服务器。hub 没先发，App 报的「公告被划掉」会被拒收。
- yado_run 的隐私政策（公告分开记点按钮和划掉、意见反馈的已读记录）已经上线，最晚和这一版同一天。
- App 和小组件的版本号是 1.10（2027-01-01 已改）。

### 简体中文（zh-Hans）

```
· 多账本：旅行、装修各记一本
· 花呗、白条、月付单独成一类
· 不登录也能认出订阅和图标
```

### 繁體中文（zh-Hant）

```
· 多帳本：旅行、裝修各記一本
· 先買後付的帳戶單獨成一類
· 不登入也能認出訂閱和圖示
```

### 英文（en-US / en-GB）

```
• Multiple ledgers: keep a trip or renovation separate
• Pay Later accounts get their own type
• Subscription icons, even without signing in
```

## 四、App 信息

| 项目 | 填写 | 说明 |
| --- | --- | --- |
| 主要语言 | 简体中文 | 建议。由维护者定 |
| 主分类 | 财务（Finance） | |
| 次分类 | 效率（Productivity） | 建议。最终由维护者定 |
| 内容版权（是否包含第三方内容） | 否 | App 里显示的都是用户自己记的账和自己的 AI 对话；界面、图标和文字是自己做的，系统图标来自 Apple 的 SF Symbols；三个开源组件（Logto Swift SDK、JOSESwift、KeychainAccess）只管登录和保存凭证，不展示内容；AI 的回复是按用户自己的账本现场生成的，不是别人的版权内容 |
| 版权 | `2026 <运营者名称>` | 名称留占位，由维护者填；填的名称要和开发者账号的主体、隐私政策里写的运营者一致 |
| 技术支持网址 | zh-Hans：`https://my.yadoapp.top/zh/works/yadoa/`<br>en-US：`https://my.yadoapp.top/works/yadoa/` | 统一备案域名支持页（同时提供 `/yadoa/`、`/en/yadoa/` 入口；旧域名 `my.yado1225.top` 保留给已发布版本） |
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
| 不受限制的网页访问 / Unrestricted Web Access | 否 | App 只用 Safari 视图打开自己备案域名的法律页面（`Features/Legal/LegalDocument.swift` 的 `baseURL` 是 `https://my.yadoapp.top`），登录页是自家 Logto 的登录页，没有给用户开放浏览别的网站的入口 |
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
| 截图记账（会员） | 标「（会员）」：付完款敲两下 iPhone 背面（或按操作按钮），后台自动记一笔；先在手机上识别，不联网、不用 AI 点数，拿不准时才交给 AI（每张消耗 AI 点数，可以关掉） | 我的 › 记账设置 › 截图记账（`ScreenshotShortcutSetupView`，非会员标题旁有「会员」小标）；非会员也能进这一页看引导，每台设备能先免费记成 10 张（1.8 之后的版本起，次数只记在本机钥匙串），按钮下面写还剩几次；用完后按钮换成「开通会员后添加」，点了打开会员页，不弹示例演示；后台也不再记 | 不要（不登录也能开通会员；本机识别不用登录）；AI 识别要登录、联网、有 AI 点数；轻点背面要真机 | - [ ] |
| 手动记账 | 基础记账不登录也能用 | 记账 Tab 右上角的「记一笔」 | 不要 | - [ ] |
| 账户 | 现金、储蓄卡、信用卡、虚拟账户、投资、负债、债权 | 账户 Tab | 不要 | - [ ] |
| 净资产 | 账户页汇总净资产（不需要会员） | 账户 Tab 顶部的汇总卡片 | 不要 | - [ ] |
| 资产分析（会员） | 标「（会员）」：净资产走势、负债率、构成、排行 | 账户 Tab 顶部的汇总卡片，点进资产分析；非会员先弹演示 | 不要（不登录也能开通会员） | - [ ] |
| 图表 | 按周、月、年看收入和支出（不需要会员） | 图表 Tab | 不要 | - [ ] |
| 分类统计（会员） | 标「（会员）」：环形图按分类看 | 图表 Tab，点分类进入分类统计；非会员先弹演示 | 不要（不登录也能开通会员） | - [ ] |
| 多账本 | 旅行、装修单独记一本，要不要算进每月收支自己定；未开通会员时 1 本，会员不限 | 记账 Tab 左上角的小本子 ›「新建」；已有 1 本再点「新建」打开会员页（不弹示例演示） | 不要 | - [ ] |
| 每月预算 | 定一个数，首页一眼看到还能花多少（不需要会员） | 我的 › 预算；设好后点记账 Tab 顶部的汇总也能进 | 不要 | - [ ] |
| 分类预算（会员） | 标「（会员）」：给想管的分类单独设一个数 | 我的 › 预算，先设好每月预算，再点「分类」旁的「单独设一个」；非会员先弹演示 | 不要（不登录也能开通会员） | - [ ] |
| 年度报告（会员） | 标「（会员）」：一年收支写成一页，存下多少、钱花在哪 | 我的 › 账单（`BillView`）：月账单下汇总框底部的「2026 年度报告 ›」（这一年有收支才出现），或切到年账单点某一年（该年有收支才能点）；非会员先弹演示 | 不要（不登录也能开通会员） | - [ ] |
| 周期记账 | 房租、会员这类固定收支到日子自动记；未开通会员时至多 3 条，会员不限 | 我的 › 周期记账；记满 3 条再点「+」弹演示 | 不要 | - [ ] |
| 订阅管理 | 订阅记在一处，看每月花多少，扣费前提醒；未开通会员时至多 3 个，会员不限（英文描述为控制字数没有写对芽豆助手说一句就能添加） | 我的 › 订阅（最上面一排图标，挨着周期记账）；记满 3 个再点「+」弹演示；说着加要登录 | 不要（AI 添加要） | - [ ] |
| 记账币种 | 默认跟手机地区，设置里能换（不需要会员） | 我的 › 记账设置 › 记账币种 | 不要 | - [ ] |
| 外币记账（会员） | 标「（会员）」：用其他币种记一笔，折算成账本主币种 | 记一笔时选外币；非会员先弹演示 | 不要（不登录也能开通会员） | - [ ] |
| 芽豆账本会员 | 自动续期订阅，月付或年付，每月 300 点，会员功能，取消方法 | 我的 › 会员卡，打开会员页；会员页有价格、恢复购买、管理订阅、条款和隐私链接 | 不要（不登录也能看价格、开通、恢复购买；每月点数登录后发到账号）；App Store Connect 里订阅商品建好才有价格 | - [ ] |
| 每日记账提醒 | 按设的时间提醒 | 我的 › 记账设置 › 每日记账提醒（开关加提醒时间） | 不要；要允许通知 | - [ ] |
| 搜索记账 | 按关键词和日期找回任何一笔 | 记账 Tab 右上角的放大镜「搜索记账」；账本里至少有一笔流水才会出现 | 不要 | - [ ] |
| 分类管理 | 增减、调整分类 | 我的 › 记账设置 › 分类管理 | 不要 | - [ ] |
| 云端同步 | 默认关闭，要不要同步由你打开 | 我的 › 数据与同步 › 云端同步 | 要；默认是关的 | - [ ] |
| 面容 ID / 密码锁 | 打开 App 先验证 | 我的 › 设置 › 隐私与安全 › 面容 ID / 密码锁；设备要先设了密码 | 不要 | - [ ] |
| 导出全部数据 | 随时备份 | 我的 › 数据与同步 › 导出全部数据 | 不要 | - [ ] |
| 导出为 Excel（会员） | 标「（会员）」：账单导出成表格，用电脑查看、整理；和不需要会员的「导出全部数据」分开 | 我的 › 数据与同步 › 导出为 Excel（`ExcelExportEntryView`）；非会员先弹演示，会员点开后选时间范围（全部 / 今年 / 自定义）再导出，导出后弹系统分享面板 | 不要（不登录也能开通会员） | - [ ] |
| 从备份恢复 | 换手机时找回 | 我的 › 数据与同步 › 从备份恢复 | 不要 | - [ ] |
| 从其他 App 导入账单 | 支持导入其他记账 App 导出的账单，不需要会员 | 我的 › 数据与同步 › 从其他 App 导入（`BillImportEntryView`，`bill_import.entry.title`）；往现有账本里加，和整份替换的「从备份恢复」分开 | 不要；遇到不认识的格式、要 AI 帮忙分类时要登录并同意「AI 记账说明」 | - [ ] |
| 深色模式 | 夜里也不刺眼 | 我的 › 设置 › 通用 › 亮暗色 | 不要 | - [ ] |
| AI 点数 | 使用 AI 记账会消耗 AI 点数 | 我的 › AI 点数 | 要（未登录时行尾提示登录后可用） | - [ ] |
| 每日签到 | 每日签到也能免费领取点数 | 我的 › 每日签到（在 AI 点数下面） | 要（未登录点它会先问是否去登录） | - [ ] |
| 充值点数 | 也可以在 App 内购买 | 我的 › AI 点数 › 充值点数 | 要；App Store Connect 里的内购商品上架、StoreKit 查得到才会出现，没有商品时这一块整个不显示 | - [ ] |
| 意见反馈 | （描述里没有单独写，支持网址里提到） | 我的 › 意见反馈 | 要 | - [ ] |

两个要特意试的场景：

- **离线模式：** 系统地区是中国大陆、首次启动没同意隐私政策时是离线模式，麦克风、AI 点数、每日签到、云端同步、意见反馈、充值入口都会藏起来（描述里这些功能的说法在这个模式下对不上，属正常，同意之后就有了）。
- **没有内购商品时：** 「充值点数」不出现，会员页也拿不到价格。提审前要确认内购商品和会员订阅商品已经在 App Store Connect 建好、状态正确，否则审核员看不到描述里说的「可以在 App 内购买」和会员。
- **非会员点会员功能：** 分类统计、分类预算、资产分析、年度报告、外币记账、导出为 Excel、订阅和周期记账到上限，都先弹带示例数据的演示，再换成会员页；描述里「锁住的功能会先用示例数据演示」就是这个。截图记账是例外：非会员每台设备能先免费记成 10 张，次数用完后引导页第一步的按钮才直接打开会员页，不弹示例演示，要单独点一遍（开发页有「重置截图记账免费次数」）。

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
| 会员功能（截图记账、分类统计、分类预算、资产分析、年度报告、外币记账、导出为 Excel、不限个数的订阅和周期记账）以会员页为准；到期后超出上限的订阅和周期记账仍保留 | — | 六、第 5 条 |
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
    "zh-Hans": ["芽豆", "账本", "极简", "丝滑", "多账户", "收支", "账单", "软件", "ai", "语音", "自动", "截图", "订阅", "管理", "多币种", "日常", "开销", "手账"],
    "zh-Hant": ["芽豆", "帳本", "極簡", "絲滑", "多帳戶", "收支", "帳單", "軟體", "ai", "語音", "自動", "截圖", "訂閱", "管理", "多幣別", "日常", "開銷", "手帳"],
    "en-US": ["yado", "asset", "expense", "tracker", "voice", "spending", "log", "net", "worth"],
    "en-GB": ["yado", "asset", "expense", "tracker", "voice", "spending", "log", "net", "worth"],
    "es-MX": ["yado", "asset", "gastos", "cuentas", "registro", "voz", "patrimonio"],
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
        if lang.startswith(("en", "es")):
            tokens = {t.rstrip("s") for t in re.split(r"[,\s]+", body.lower())}
            bad += [f"重复了名称或副标题里的「{w}」" for w in NAME_WORDS[lang] if w.rstrip("s") in tokens]
        else:
            bad += [f"重复了名称或副标题里的「{w}」" for w in NAME_WORDS[lang] if w in body.lower()]
        problems += len(bad)
        print(f"关键词检查 {lang}：{'；'.join(bad) if bad else '通过'}")

# 为了上架，简繁的名称、副标题、关键词（含备选名）都不写「资产」
# en-GB 的关键词栏填的是中文词，一起查
SEARCH_BANNED = {"zh-Hans": ["资产"], "zh-Hant": ["資產"], "en-GB": ["资产", "資產"]}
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
    "zh-Hans": ["https://my.yadoapp.top/zh/legal/yadoa/terms/", "https://my.yadoapp.top/zh/legal/yadoa/privacy/"],
    "zh-Hant": ["https://my.yadoapp.top/zh/legal/yadoa/terms/", "https://my.yadoapp.top/zh/legal/yadoa/privacy/"],
    "en-US": ["https://my.yadoapp.top/legal/yadoa/terms/", "https://my.yadoapp.top/legal/yadoa/privacy/"],
    "en-GB": ["https://my.yadoapp.top/legal/yadoa/terms/", "https://my.yadoapp.top/legal/yadoa/privacy/"],
    "es-MX": ["https://my.yadoapp.top/legal/yadoa/terms/", "https://my.yadoapp.top/legal/yadoa/privacy/"],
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

实际输出（2026-12-27 运行，退出码 0）：

```text
字段 | 语言 | 字数 | 上限 | 是否超限
名称（备选） | zh-Hans | 9 | 30 | 未超限
名称（备选） | zh-Hans | 13 | 30 | 未超限
名称（备选） | en-US | 24 | 30 | 未超限
名称（备选） | en-US | 30 | 30 | 未超限
名称 | zh-Hans | 23 | 30 | 未超限
副标题 | zh-Hans | 29 | 30 | 未超限
宣传文本 | zh-Hans | 110 | 170 | 未超限
描述 | zh-Hans | 1967 | 4000 | 未超限
关键词 | zh-Hans | 100 | 100 | 未超限
名称 | en-US | 27 | 30 | 未超限
副标题 | en-US | 30 | 30 | 未超限
宣传文本 | en-US | 168 | 170 | 未超限
描述 | en-US | 3985 | 4000 | 未超限
关键词 | en-US | 94 | 100 | 未超限
名称 | zh-Hant | 23 | 30 | 未超限
副标题 | zh-Hant | 29 | 30 | 未超限
宣传文本 | zh-Hant | 110 | 170 | 未超限
描述 | zh-Hant | 1982 | 4000 | 未超限
关键词 | zh-Hant | 98 | 100 | 未超限
名称 | en-GB | 27 | 30 | 未超限
副标题 | en-GB | 30 | 30 | 未超限
宣传文本 | en-GB | 168 | 170 | 未超限
描述 | en-GB | 3985 | 4000 | 未超限
关键词 | en-GB | 96 | 100 | 未超限
名称 | es-MX | 28 | 30 | 未超限
副标题 | es-MX | 29 | 30 | 未超限
宣传文本 | es-MX | 148 | 170 | 未超限
描述 | es-MX | 2639 | 4000 | 未超限
关键词 | es-MX | 100 | 100 | 未超限
关键词检查 zh-Hans：通过
关键词检查 en-US：通过
关键词检查 zh-Hant：通过
关键词检查 en-GB：通过
关键词检查 es-MX：通过
资产检查：未发现
禁用词检查：未发现
链接检查 zh-Hans：通过
链接检查 en-US：通过
链接检查 zh-Hant：通过
链接检查 en-GB：通过
链接检查 es-MX：通过
人工确认 zh-Hans description：…数，每日签到也能免费领取，也可以在 …
人工确认 zh-Hans description：…永不过期；签到等免费获得的点数有有效…
人工确认 en-US description：…n gives free points,…
人工确认 en-US description：…expire; free points …
人工确认 en-GB description：…n gives free points,…
人工确认 en-GB description：…expire; free points …
共 29 个字段，0 处问题
```
