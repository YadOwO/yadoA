# 1.0 被拒（Guideline 2.1 需要补充信息）后重新送审

2026-12-04 整理。苹果要两样：真机录屏、更完整的审核备注（App Review Information → Notes）。

## 一、录屏前准备

- 设备：装最新正式版 iOS 27 的真 iPhone，装 TestFlight 里的 **build 12**（就是要送审的包）。
- 手机语言设成 **English**，地区设成 **United States**：审核员在美国，看英文界面最省事，也不会弹出大陆地区才有的隐私协议页。
- 确认这台手机登录的 App Store 账号**不是中国大陆区**：App 按商店地区选服务器，大陆区会连到广州那套，和审核员用的不是同一套。
- 先删掉 App 再从 TestFlight 重装，录的是全新安装后的第一次启动。
- 准备一个**没注册过**的邮箱，用来演示注册；录完会注销它。不要用审核账号 appreview 演示注销。
- TestFlight 包里买点数走沙盒，不扣真钱，不用另配沙盒账号；弹出购买确认时照常确认即可。
- 打开控制中心的录屏，麦克风开不开都行（语音记账靠屏幕上的文字也看得出来）。
- 视频控制在 5 分钟左右，一镜到底，不剪辑。

## 二、录屏分镜（按这个顺序，一口气录完）

1. **启动**：从桌面点开 App，过引导页，进入 Ledger。
2. **不登录也能记账**：Ledger 右上角 **+（Add Transaction）** → 填金额、选账户 → **Save**，列表里出现这笔。
3. **注册**：底部 **Profile** → **Sign In / Sign Up** → **Continue with Email** → 输新邮箱 → 去邮箱拿验证码填进去 → 设密码，完成注册，回到 App 已登录。
4. **退出再登录**：Profile → Settings → **Sign Out**；再 **Sign In / Sign Up** → 用刚才的邮箱登录回来（演示「登录」）。
5. **购买 AI 点数**：Profile → **AI Points** → 看余额 → **Buy Points** → 选一档 → 系统购买弹窗确认（沙盒）→ 回到页面，余额增加。
6. **使用付费功能**：
   - 回到 Ledger，长按底部麦克风说 "Lunch 32, taxi 28"；第一次会弹 **About AI Bookkeeping** → **Agree and Continue**，以及麦克风和语音识别权限，都允许。
   - 看到生成两笔账 → 确认保存。
   - 再点麦克风旁的键盘 **Type instead**，在 Yado Assistant 里打一句 "How much did I spend on food this month?"，看到回答。
   - 回到 **AI Points**，余额减少了（演示扣点）。
7. **注销账号**（放最后）：Profile → **Settings** → **Account & Security** → **Delete Yado Account** → 选 **Erase Local Data**（或保留，任选）→ **Delete Account** → 收邮箱验证码 → **Next** → 看到 **Your Yado account has been deleted** → **Done**，回到未登录状态。
8. 结束录屏。

App 里没有用户之间互相可见的内容，所以不用录举报和屏蔽（备注里说明）。

## 三、视频怎么交

两种都行，选一种：

- **传附件**：App Store Connect → 1.0 版本页 → App Review Information → **Attachment**，上传视频文件。
- **给链接**：传到不公开的地方（例如 YouTube「不公开」、iCloud Drive 共享链接），把链接写进下面备注第一行。

## 四、审核备注（贴进 App Review Information → Notes）

审核账号的用户名和密码已经在 Sign-In Information 里（appreview），备注里不重复写密码。`<VIDEO>` 换成视频链接；如果用附件上传，就写 "attached to this submission"。

```
DEMO VIDEO
A screen recording on a physical iPhone (latest iOS 27, this build) is <VIDEO>. It shows: first launch, an entry without an account, sign-up, sign-in, buying AI Points (sandbox), using the paid AI features, and account deletion.

WHAT THE APP IS
Yado Asset is a personal bookkeeping app for individuals who want to track spending, accounts and net worth. Users add entries by hand, or by voice / typing / receipt photo with an AI assistant. The app does not connect to banks, move money, lend, invest or give financial advice; it only records what the user enters. No licenses apply.

HOW TO REVIEW
1. No account needed: Ledger tab > "+" (top right) > enter amount > Save.
2. Sign in: Profile > "Sign In / Sign Up" > "Continue with Password" > use the demo account in Sign-In Information. New users sign up on the same page ("Continue with Email" with a verification code, or "Continue with Apple").
3. AI features (use AI Points; the demo account already has 500): on Ledger, hold the mic at the bottom and say "Lunch 32, taxi 28", or tap "Type instead" to chat with Yado Assistant and attach a receipt photo. A one-time "About AI Bookkeeping" consent sheet appears first. The cost per request is shown on Profile > AI Points; failed requests are free.
4. In-app purchases: Profile > AI Points > "Buy Points". Four consumable packs (top.yado1225.yadoA.points_s / points_m / points_l, and points_starter, a one-time new-user pack shown only to eligible accounts). Purchased points never expire. Free points come from Profile > Daily Check-in.
5. Delete account: Profile > Settings > Account & Security > "Delete Yado Account". The user re-verifies (email code, password, or Apple), and the account and its cloud data are deleted immediately on the server.

USER-GENERATED CONTENT
There is no content shared between users: no public profiles, comments or sharing. "Feedback" is a private conversation between the user and the developer. So there is no report/block feature.

THIRD-PARTY SERVICES
- Sign-in: Logto (open-source identity server, self-hosted on our own servers), with email codes, password, and Sign in with Apple through Logto.
- Payments: Apple In-App Purchase (StoreKit 2) only. Purchases are verified by our server.
- AI: our server forwards AI requests to OpenRouter (Qwen models). Speech is turned into text on-device by Apple Speech; audio is not uploaded.
- Hosting: our own backend on Tencent Cloud (US region).

REGIONAL DIFFERENCES
Available in US, UK, Canada, Australia, New Zealand, Japan, Korea, Singapore, Hong Kong and Taiwan; not in mainland China. The default currency, the account templates (local banks/wallets) and the number format follow the user's region. All features are the same in every available region.
```

## 五、交了之后

1. ASC 1.0 版本页把构建换成 build 12（build 12 上好 TestFlight 后才选得到）。
2. 备注、视频填好，4 个内购保持勾选，提交审核。
3. 在被拒那条消息（Resolution Center / App Review 消息）里回一句：已经补了视频和备注，见 App Review Information。
