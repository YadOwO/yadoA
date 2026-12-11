# 1.0 第三次送审：录屏和审核备注

2026-12-09 改写。前两次被拒：12-04 是 2.1（要真机录屏和完整备注），12-08 是 5.1.1（语音记账要登录才能用）。这次的包加了「不登录试用 5 次 AI」和「不登录也能开会员」，备注要先正面回答 5.1.1。

## 一、录屏前准备

- 真 iPhone，最新正式版 iOS，装 TestFlight 里这次要送审的构建。
- 语言 English、地区 United States；App Store 账号不能是中国大陆区（大陆区会连广州那套服务器）。
- 删掉 App 再从 TestFlight 重装，录全新安装后的第一次启动。**这台手机的 5 次试用不能事先用掉**：DeviceCheck 记的是这台手机，删 App 重装也不会恢复。录之前别在这台手机上未登录用 AI。
- 准备一个没注册过的邮箱，录完会注销它。
- TestFlight 里的购买走沙盒，不扣钱。线上已放开沙盒入账，新注册的账号买了也能到账（见第五节）。
- 一镜到底，5 分钟左右，不剪辑。

## 二、录屏分镜

1. **启动**：桌面点开，过引导页，进入 Ledger。
2. **不登录手动记账**：右上角 **+** → 填金额 → **Save**。
3. **不登录用 AI**：按住底部麦克风说 "Lunch 32, taxi 28" → 第一次弹 **About AI Bookkeeping** → **Agree and Continue** → 允许麦克风和语音识别 → 生成两笔、保存。镜头停一下麦克风旁的 **"4 free tries left"**。
4. **不登录开会员**：Charts → 点分类进 Category breakdown → 先看到示例数据演示 → **Become a Member** → 会员页（价格、续费说明、Terms / Privacy 链接、**Restore Purchases** 都入镜）→ 选月付 → 沙盒确认 → 回到分类统计，已解锁。
5. **试用用完**：再说 4 句（或打字 4 次）把试用用完，第 5 次（最后一次）的结果出来后立即弹出 **"Your 5 free tries are used up"**，有 **Sign In** 和 **Enter Manually** 两个按钮。点 **Sign In**。
6. **注册**：**Continue with Email** → 新邮箱 → 验证码 → 设密码 → 回到 App 已登录。Profile 上能看到会员已绑定到这个账号、AI 点数里有赠送点数和会员每月点数。
7. **买点数**：Profile → **AI Points** → **Buy Points** → 选一档 → 沙盒确认 → 余额增加。
8. **登录后用 AI**：键盘图标打开 Yado Assistant，问 "How much did I spend on food this month?" → 看到回答 → 回 AI Points，余额减少。
9. **退出再登录**：Settings → **Sign Out** → 再登录回来。
10. **注销**（放最后）：Settings → Account & Security → **Delete Yado Account** → 验证 → 看到已删除 → **Done**。
11. 结束录屏。

## 三、视频怎么交

App Store Connect → 1.0 版本页 → App Review Information → **Attachment** 上传（先删掉 12-04 那个旧视频）。

## 四、审核备注（贴进 App Review Information → Notes）

13 换成构建号。IN-APP PURCHASES 最后一句依赖线上沙盒入账放开（第五节第 1 条）。

```
RESPONSE TO THE PREVIOUS REVIEW (Guideline 5.1.1)
AI bookkeeping now works without an account. Every device can try AI bookkeeping (voice, typing, receipt photo) 5 times without signing in; the remaining tries are shown next to the mic. After that, the app explains why and offers "Sign In" or "Enter Manually".
Why AI needs an account after the trial: each AI request runs on our server and is paid for with AI Points. Points, including purchased points, are stored in the user's account, so they are kept across devices and reinstalls and are never lost. The trial is counted per device with Apple DeviceCheck; no personal data is collected.
Everything else works without an account: manual entries, accounts, charts, subscriptions, recurring entries, search, export and Face ID lock.
Yado Asset Plus (auto-renewing subscription) can be bought and restored without an account. Its features unlock on the device right away. The monthly AI points are added once the user signs in, because points belong to an account.

DEMO VIDEO
A screen recording on a physical iPhone is attached to this submission. It was recorded on build 13; build 14 only adds a small layout fix and performance fixes, so every screen is unchanged. It shows: manual and AI entry without an account, buying Yado Asset Plus without an account, the end of the free tries, sign-up, buying AI Points, AI while signed in, sign-out/sign-in and account deletion.

HOW TO REVIEW
1. Without an account: Ledger > "+" (top right) to add an entry. Press and hold "Hold to speak" at the bottom and say "Lunch 32, taxi 28" for an AI entry (or tap the keyboard icon to type). A one-time "About AI Bookkeeping" consent sheet comes first.
2. Membership: Profile > "Join Yado Asset Plus", or tap a locked feature (Charts > category breakdown, Accounts > asset analysis), which shows a demo with sample data first. The page shows price, period, renewal terms, Terms of Use, Privacy Policy and Restore Purchases.
3. Sign in: Profile > "Sign In / Sign Up" > "Continue with Password" with the demo account in Sign-In Information. The demo account already has AI Points. New users can sign up by email code or Sign in with Apple.
4. AI Points: Profile > AI Points shows the balance and the cost per request; failed requests are free. Free points come from Profile > Daily Check-in.
5. Delete account: Profile > Settings > Account & Security > "Delete Yado Account". After re-verifying, the account and its cloud data are deleted on the server right away.

IN-APP PURCHASES
- Auto-renewing subscription group "Yado Asset Plus": top.yado1225.yadoA.member_monthly and member_yearly. Members get 300 AI points a month, category breakdown, asset analysis, foreign-currency entries and unlimited subscriptions/recurring entries.
- Consumable AI Points packs: points_s, points_m, points_l, and points_starter (a one-time new-user pack, shown only to eligible new accounts). Purchased points never expire.
- Sandbox purchases are credited to any account during review.

USER-GENERATED CONTENT
Nothing is shared between users (no public profiles, comments or sharing). "Feedback" is a private chat with the developer.

THIRD-PARTY SERVICES
- Sign-in: Logto (open-source, self-hosted): email code, password, Sign in with Apple.
- Payments: Apple In-App Purchase (StoreKit 2) only, verified by our server.
- AI: our server forwards AI requests to OpenRouter (Qwen models). The user agrees to this before the first AI request. Speech is turned into text by Apple Speech; audio is not sent to us.
- Hosting: our own backend on Tencent Cloud (US region).

WHAT THE APP IS
A personal bookkeeping app. Spending, accounts and net worth are recorded by hand or with AI. It does not connect to banks, move money, lend, invest or give financial advice. No licenses apply.

REGIONS
US, UK, Canada, Australia, New Zealand, Japan, Korea, Singapore, Hong Kong and Taiwan; not mainland China. Features are the same everywhere.
```

## 五、提交前后要做的

1. **沙盒入账（已放开）**：2026-12-09 已在美国服务器执行 `yado_ai/deploy/scripts/review-sandbox.sh on`，所有账号的沙盒购买都入账（全站每天最多 2000 点）。录视频时新注册的账号买点数、开会员也能到账。**过审或被拒后执行 `review-sandbox.sh off`**，恢复成只给审核演示账号入账；`status` 看当前模式。
2. **ASC 文字和截图（已换）**：2026-12-09 四个语言的名称、副标题、关键词、宣传文本、描述已按 `listing.md` 写入并读回核对；截图四组各 7 张已换成 `docs/appstore/out/` 的新图。
3. 1.0 挂上新构建 14（视频是 13 录的，备注已说明），换视频，贴备注（第四节，13 换成构建号）。
4. 版本页勾上 2 个会员订阅和 4 个点数包，一起提交。
5. 提交前可以在被拒消息（App Review）里回一句：已按 5.1.1 修改，见审核备注第一段。
