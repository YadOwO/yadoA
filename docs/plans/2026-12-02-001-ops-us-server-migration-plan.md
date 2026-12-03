# 线上服务从阿里云广州搬到腾讯云美国

2026-12-02 写。目标：海外上架前，把线上整套服务搬到美国，广州那台留给开发环境和以后的大陆版。

## 两台机器

| | 旧：阿里云广州 | 新：腾讯云美国（硅谷） |
| --- | --- | --- |
| 公网 IP | 8.163.21.152 | 43.153.106.134 |
| Tailscale | 100.84.210.17 | 100.92.175.112（`yado-us`，不过期） |
| 规格 | 2 核 1.6G，40G 盘 | 2 核 1.9G + 1.9G 交换，50G 盘 |
| 登录 | 云助手（root） | SSH `ubuntu`，钥匙 `~/.ssh/yado_us_migration` |

新机器已装好：Docker 29 + compose、ufw 只开 22/80/443、SSH 只认钥匙且禁 root、Tailscale。

## 一、要搬的东西（2026-12-02 只读核对）

| 东西 | 旧机器位置 | 怎么搬 |
| --- | --- | --- |
| compose 文件 | `/opt/yado/docker-compose.yml` | 原样复制 |
| 各服务密钥 | `/opt/yado/{logto,yado-ai,yado-hub,yadoa-be,yadoi-be}/.env`、`logto/smtp.env`、`*/.db_password`、根目录 `.env` | 原样复制，**`SYNC_PAYLOAD_KEY` 一个字都不能变**（指纹 8723a1db） |
| 数据库 | postgres 16：logto 18MB、yado 15MB、postgres 7.5MB | `pg_dumpall` 导出 → 新机导入 |
| Redis | 只是缓存 | 不搬，新开 |
| nginx | `/opt/yado/nginx/{conf.d,html}`（含 console 网页、自定义登录页、限流配置、studio 密码文件） | 原样复制；dev-*、temp-mcp 的配置不带 |
| HTTPS 证书 | acme.sh（root）用 `dns_ali` 签 `*.yado1225.top` 通配证书 | 新机装 acme.sh，用阿里云 DNS 接口重新签（要一把只管 DNS 的阿里云钥匙） |
| 脚本 | `/opt/yado/scripts/`：5 个 deploy-*.sh、backup-db.sh、offsite-backup.sh、backup-serve.sh、logto-setup.sh | 复制 |
| 系统用户 `yado` | 跑服务和部署 | 新机建同名用户，加进 docker 组 |
| 部署钥匙 | `yado` 的 authorized_keys：5 把带 forced command 的部署钥匙 + 1 把 mini 拉备份的钥匙 | 只复制这 6 把（公钥，不含私钥） |
| 定时任务 | 03:00 备份数据库；acme 续签 | 新机照配 |
| 日志页 dozzle | 只绑本机 8080 | 跟着 compose 走 |

**不搬：**
- dev-* 子域名、temp-mcp：开发环境，继续留在广州，那台机器照常转发到 mini。
- 头像（`avatar.yado1225.top`，阿里云 OSS 广州 + CDN）：正式版 App 里上传入口是藏着的，只有开发包能传，线上没有真实用户的头像。以后正式做头像时，桶建在美国，上传地址由后端下发，不写死在 App 里。
- 官网 `my.yado1225.top`：在 Vercel 上，不动。
- 邮件：Logto 用阿里云邮件推送（`mail.yado1225.top`）发验证码，美国机器照样能连，先不换。隐私政策里要写明它。

## 二、准备（不影响线上）

1. 新机建 `yado` 用户和 `/opt/yado`，复制 compose、nginx、脚本、各 `.env`。
   - 传法：旧机通过 Tailscale 直接推给新机（新机临时加一把只允许 100.84.210.17 登录的钥匙，用完删掉）。密钥不经过这台 Mac，也不进聊天记录。
2. 新机装 acme.sh，用 DNS 接口签好 `*.yado1225.top`。
3. 拉镜像（GHCR 镜像是公开的，新机能直接拉，已试过）。
4. compose 里把只针对旧机器的写法改掉（比如 dozzle 注释里的 IP）。

## 三、演练（不影响线上）

1. 旧机 `pg_dumpall` → 新机导入 → 起全部服务，看健康检查。
2. 在 Mac 上用 `curl --resolve` 把域名临时指到新机，逐个测：登录页、`/health`、带 token 调同步接口、用 SYNC_PAYLOAD_KEY 解开一条账本记录。
3. 测完把新机数据库清空，等正式切换。

## 四、正式切换（停机约 20 分钟，挑美西半夜）

1. 提前一天把这些 DNS 记录的 TTL 从 600 降到 60。
2. 旧机停掉 logto 和 4 个后端（postgres 不停），这时 App 会提示网络错误，本地记账不受影响。
3. 旧机最后导出一次 → 新机导入 → 起服务 → 健康检查。
4. 改 DNS：`accounts`、`admin`、`ai-api`、`console`、`hub-api`、`studio`、`yadoa-api`、`yadoi-api`、`api.c`、`www`、`@` 都指向 43.153.106.134。
5. 旧机 nginx 把这些域名转发到新机（走 Tailscale），DNS 还没刷新的手机也会落到新机，不会写进旧库。
6. 用真机走一遍：登录、记一笔同步、语音记账、签到、反馈、注销页。

## 五、切换后

- **发布流程**：
  - 5 个仓库（yadoA_be、yado_ai、yado_hub、yadoI_be、yado_console）的 `.github/workflows/deploy.yml` 里，`DEPLOY_HOST` 和 `DEPLOY_HOST_KEY` 换成新机。
  - agentd 的发布流程现在靠阿里云云助手（`~/.yado-agents/release.json`），要改成通过 Tailscale SSH 连新机。这一项要改 yado_agents 的代码。
- **备份**：
  - 每天 03:00 的导出照旧。
  - 异地备份现在传到阿里云 OSS 广州，改成传腾讯云 COS 美国（同样只给写入权限）。
  - mini 的 `~/.yado-backup/pull.sh` 里 `SERVER=yado@100.84.210.17` 改成新机。
- **隐私政策**（yado_run 中英文 privacy / sharing）：存放地改成「美国（腾讯云硅谷）」；邮件推送（阿里云）、AI 服务商（中国）照实写；改完打 tag 发布。
- **旧机清理**：一周没问题后，删掉旧机上线上的 logto、4 个后端和数据库，只留 dev 转发。旧机的快照和备份按大陆版的需要再定。
- **收尾**：删掉新机上 `ubuntu` 的临时迁移钥匙。更新 memory 里服务器相关的几条。

## 六、要用户做或决定的

1. 一把**只能改 DNS** 的阿里云钥匙（RAM 用户只给 `AliyunDNSFullAccess`），给新机签证书用。
2. 旧机 `yado` 用户有一把**不带任何限制**的钥匙，备注是 `fe2@xingwennetwork.com`。是谁的？不认识的话不复制，旧机上也删掉。
3. 停机时间。
4. 腾讯云 COS 美国的备份桶，切换后再建也行，这段时间 mini 那份异地备份还在。
