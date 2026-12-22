# 「新年第一罐」App Store 活动（In-App Event）

整理日期：2026-12-22。活动可以单独送审，不用跟着版本；但链接要 1.6 才认识，所以等 1.6 上线后再送审。图定了 B（一年的豆架），A、C 只留画法。

| 字段 | 填什么 |
|---|---|
| 时间 | 2027-01-01 到 2027-01-31（最长 31 天，最早提前 14 天展示） |
| 链接 | `top.yado1225.yadoA://jar/202701` |
| 类型（Badge） | Challenge（挑战） |
| 目的（Purpose） | Attract new users（吸引新用户） |
| 优先级 | High |
| 地区 | 全部上架地区 |
| 图 | `out/b-card.png` 3840×2160、`out/b-detail.png` 2160×3840，三种语言共用，图里不放字 |

不写价格、会员和奖励。建好后挂到 1.5 的推荐位申请上（见 `../featuring-1.5.md`）。en-GB 用英文那份。

## 文案

名称与短说明会参与 App Store 搜索索引，因此带上「记账 / Expense」词，同时保留豆罐子的克制感。

### zh-Hans

| 字段 | 上限 | 内容 |
|---|---|---|
| 名称 | 30 | 新年记账打卡：新年第一罐 |
| 短说明 | 50 | 一笔支出一颗豆，1 月记账满 10 天，封好你的新年特别罐。 |
| 长说明 | 120 | 新的一年，从一罐豆开始。一笔支出一颗豆，1 月有 10 天记过账，罐子就会盖上盖、贴好封条、盖上红印，成为新年特别版。 |

### zh-Hant

| 字段 | 上限 | 内容 |
|---|---|---|
| 名称 | 30 | 新年記帳打卡：新年第一罐 |
| 短说明 | 50 | 一筆支出一顆豆，1 月記帳滿 10 天，封好你的新年特別罐。 |
| 长说明 | 120 | 新的一年，從一罐豆開始。一筆支出一顆豆，1 月有 10 天記過帳，罐子就會蓋上蓋、貼好封條、蓋上紅印，成為新年特別版。 |

### en

| 字段 | 上限 | 内容 |
|---|---|---|
| 名称 | 30 | New Year Expense Challenge |
| 短说明 | 50 | Log spending on 10 days in Jan to seal your jar. |
| 长说明 | 120 | One bean per expense. Record on 10 days in January and your jar gets a lid, a paper seal and a red stamp. |

## 出图

`./render.sh b`，画法在 `event.html`，罐子和豆子取自 `docs/prototypes/2026-12-21-new-year-jar.html`。
