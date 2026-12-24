# 赞、踩和「帮忙改进 AI」

2026-12-24 和维护者定下并开始做。规则写在 `docs/rules/voice-bookkeeping-session-rules.md` 8.2，服务端见 yado_ai `AGENTS.md`「赞踩与错题」。
分支都叫 `feat/ai-improve`（yadoA、yado_ai、yado_console、yado_run），1.8 的 `feat/ai-consent` 已在 2026-12-24 合进 dev，这几个分支从合并后的 dev 分出。

## 做好了

- yado_ai：收赞踩和句子（不记是谁）、30 天删、60 点每账号一次、后台整理成错题、重跑看对了几条；测试全过。
- App：同意卡和「AI 点数」里的开关（A 种豆）、手机上先遮掉、24 小时内自己改掉或撤销的交上去、关掉时请服务端一起删；聊天页的赞踩（红笔圈错，点下面的词，圈跟着走）。
- yado_console：「AI 错题」页，只有数字和改写过的题。
- yado_run：隐私政策、共享清单、官网常见问题。

## 还没做

- 真机看开关动画、同意卡放不放得下；点踩展开、画圈顺不顺，翻到上面几轮再点踩时选项会不会被输入栏挡住。

## 上线时按顺序做

1. **先改两台服务器的备份脚本**：`pg_dumpall` 加 `--no-unlogged-table-data`，跑一次确认备份里没有 `ai_improve_samples` 的内容。广州的备份会拉到美国的 mini、留 90 天以上，用户的句子不能进去。
2. yado_run 的法律文本 → yado_ai（迁移 `0025_ai_improve.sql`，两台）→ yado_console → App。
3. App Store Connect 隐私标签：「其他财务信息」「其他用户内容」的用途再勾「分析」。
4. 正式开始收之前，最好请律师看一眼：服务器管理权限在维护者手里，人在美国。

## 以后

- 服务端旧的 Langfuse 代码和依赖还没删（新版 App 不再带那个请求头，线上也没配过）。
- 先只收出错的；以后不够用想多收，要换新的同意记录、重新问一次用户。
