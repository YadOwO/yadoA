# 按账号分流：大陆用户连广州，其他地区连美国

2026-12-02 写，还没开工。前提：线上已经整体搬到腾讯云美国（见 `2026-12-02-001-ops-us-server-migration-plan.md`），广州那台的线上服务停着，留着备用。

## 规则

- 用户**登录或注册时**，App 读 StoreKit 的 `Storefront.current.countryCode`（App 拉商品时已经在读）：
  - `CHN` → 大陆服务器；
  - 其他地区，或者读不到 → 美国服务器。
  - 读 Storefront 最多等 5 秒；超时不当美国，改按手机地区（`AppRegion.code`）：`CN` → 广州，其他 → 美国。
- 选定的地区存在手机上，退出登录前不变，出差、开 VPN 都不影响。退出登录后，下次登录重新判断。
- 已经登录的老用户，本机还没存地区时，一律算美国（他们的账号本来就在美国）。
- 旧版本 App 只认主域名，主域名继续指向美国，所以老版本不受影响。
- 两边的数据和账号互不相通：在一边注册的账号，在另一边登录不了。

## 域名

| 用途 | 美国（不变） | 大陆（新加） |
| --- | --- | --- |
| 登录 | accounts.yado1225.top | cn-accounts.yado1225.top |
| 记账同步 | yadoa-api | cn-yadoa-api |
| AI | ai-api | cn-ai-api |
| hub | hub-api | cn-hub-api |
| 有物 | yadoi-api | cn-yadoi-api（yadoI App 以后再跟） |

## 广州服务器

1. 把美国现在的数据库复制一份过去，这样 Logto 的应用、Apple 登录、邮件、登录页这些设置都不用重配。
2. 复制过去后**清空所有用户数据**：Logto 用户、同步记录、点数账本、反馈、关联授权等，确保两边没有同一个人的数据。
3. Logto 的 `ENDPOINT` 改成 cn-accounts。各后端的 `LOGTO_ISSUER` 跟着改。
   - 美国签发的登录凭证，地址和广州不一样，广州会直接拒掉，不会串号。
4. 账本加密密钥：广州**单独生成一把新的**，不和美国共用。
5. nginx 按 cn-* 域名配，删掉 `zz-forward-to-us.conf`。
6. 每日备份重新打开，mini 两边都拉。

## App（yadoA）

- `AuthConfig` 现在是编译时固定的一套地址，要改成两套线上地址，运行时按存下的地区选。改动集中在 AuthConfig 和 AuthStore，大约 35 处调用不用改。
- 登录页在判断地区之前就要先拿到 Storefront；读不到时按美国处理。
- 开发页加一个「服务器地区」切换，方便测试。
- 要发新版本，提审时一起带上。

## 发布流程

- 5 个后端仓库的 deploy.yml 改成**两台都部署**（美国和广州各一个目标）。
- agentd 的发布流程也要能连两台服务器。

## 要用户做或决定的

1. **Apple 登录**：在 Apple Developer 后台，把 Sign in with Apple 的 Services ID 里加上 `cn-accounts.yado1225.top` 的回调地址（具体网址开工时给）。
2. **大陆的 AI 先开不开**：之前说过，大陆的生成式 AI 可能要登记，个人身份未必办得下来。
3. **yado1225.top 有没有做过网站 ICP 备案**：广州服务器用这个域名对外提供服务，阿里云要求域名备案。之前一直能访问，说明大概率已经备过，开工前确认一下。

## 不在这次做

- yadoI App 分流（它也用同一个登录）：先只连美国。
- 账号跨地区迁移。
- 大陆单独的管理后台：先用 SSH 和 Tailscale 管。

## 实现步骤（2026-12-02 定：用不同域名；大陆开 AI；yado1225.top 已备案）

查过的现状：
- 4 个后端的 Logto 地址都从 `.env` 的 `LOGTO_ISSUER` 读，代码里没写死域名，**后端不用改代码**，只改广州的配置。
- App 的地址全在 `AuthConfig`，约 35 处调用都读 `AuthConfig.current`；Logto 客户端在 `AuthStore.makeClient()` 里只建一次。
- 通配证书 `*.yado1225.top` 已经覆盖 `cn-*`，不用另签。

### 1. 广州服务器（不影响现在的用户）
1. 从美国导一份最新库到广州，Logto 的应用 ID、Apple 连接器 ID 都跟美国一样，App 只需要换域名。
2. 清空所有用户数据：Logto 用户和会话、同步记录、点数账本、反馈、关联授权、注销记录。
3. **Logto 签名钥匙换新**（`logto db config rotate oidc.privateKeys` / `oidc.cookieKeys`），两边的登录凭证互相验不过。
4. 生成新的 `SYNC_PAYLOAD_KEY`、`BILLING_FINGERPRINT_SECRET`、各机器凭证，不与美国共用。
5. Logto `ENDPOINT=https://cn-accounts.yado1225.top`，`ADMIN_ENDPOINT=https://cn-admin.yado1225.top`（只许 Tailscale）；各后端 `LOGTO_ISSUER` 跟着改。
6. nginx 按 cn-* 配，删掉 `zz-forward-to-us.conf`，Apple 关联的 302 规则也搬到 cn-accounts。
7. 阿里云 DNS 加 `cn-accounts`、`cn-admin`、`cn-yadoa-api`、`cn-ai-api`、`cn-hub-api`、`cn-yadoi-api` → 8.163.21.152。
8. 重新打开每日备份（OSS 广州照旧），mini 两台都拉（备份文件名加前缀区分）。
9. 用 `curl` 逐个验：登录页、`/health`、拿美国的 token 调广州接口要被拒。

### 2. App（yadoA）
- 新增 `ServerRegion`（`.global` / `.mainland`），存在 UserDefaults；没存过 = `.global`（老用户本来就在美国）。
- `AuthConfig.prod` 拆成 `prodGlobal`、`prodMainland` 两套，`current` 按 `ServerRegion.current` 选；dev 不变。
- 点登录时先 `await Storefront.current?.countryCode`：`CHN` → `.mainland`，其他或读不到 → `.global`，存下来后再按它建 Logto 客户端（`AuthStore` 的 client 从 `let` 改成可重建）。
- 退出登录 / 注销后清掉存的地区，下次登录重新判断。
- 开发页加「服务器地区」切换（只在没登录时能切），方便用 DebugProd 包测大陆那套。
- 单元测试：两套地址、地区判断、退出后重置。

### 3. 发布流程
- 5 个后端仓库的 `deploy.yml` 改成美国、广州各部署一次（顺带修好现在还指向广州的问题）。
- agentd 发布流程要能连两台：先改成 SSH 连美国，再加广州。

### 4. 要注意的
- **Apple 服务器通知只能填一个地址**：填美国的 `ai-api`；美国的 yado_ai 收到不认识的 `appAccountToken` 时转给 `cn-ai-api`。配 `APPLE_IAP_*` 时一起做。
- yadoI 先只连美国，大陆账号暂时不能和芽豆有物联动。
- 管理后台 console 先只看美国的反馈，大陆的以后再接。
- 隐私政策：大陆用户的数据存广州，其他地区存美国。

### 要用户做
- Apple Developer → Identifiers → Services ID（Sign in with Apple）→ Return URLs 加 `https://cn-accounts.yado1225.top/callback/iyxaim1nvvp792xmq1fjr`，第 1 步做完再加。
