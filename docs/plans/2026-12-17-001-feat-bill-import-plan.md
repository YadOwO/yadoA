# 导入其他 App 的账单（会员功能）

2026-12-17 用户定的。样稿 `docs/prototypes/2026-12-17-bill-import.html`（流程、文案、手绘风格以它为准）。

## 要做什么

从微信、支付宝导出的账单，或其他记账 App 导出的表格（CSV、Excel，可以是带密码的压缩包），把收支导进现在的账本。**往账本里加，不替换**；7 天内可以撤销这次导入。

## 定下来的做法（不要改）

1. **AI 只写对照表，不碰数据。** AI 只看文件前 30 行和几列的不重复取值，写一份对照表（`BillImportRecipe`：哪列是日期、日期是年月日还是月日年、哪列是金额、正负怎么判断、哪些行跳过、对方的分类对应我们哪个分类）。手机照着对照表转换每一行，**金额从原文件照抄**。
2. **核对靠硬算。** 数据行数 = 导入 + 跳过 + 没认出 + 不导入（日期在已记账之后）；文件自己写了合计的（支付宝），合计必须对上；日期不能在未来（超过今天）、不能早于 1990 年；日月顺序靠「有没有一行的某段大于 12」来证伪。
3. **微信、支付宝的对照表内置**（按表头认出来），不用 AI 认格式。支付宝的分类是固定的一套，内置对应表。微信没有分类列，按「交易对方」问 AI 定分类。
4. **AI 调用时机**（都不扣点，由服务方出钱，每人每天有上限）：
   - 认格式：只有不认识的格式才调，一次（`POST /v1/yadoa/bill-import/recipe`）。分类对应在同一次里给。
   - 定分类：没有分类列（微信）或分类名不在内置表里时，按不重复的商家名/分类名调（`POST /v1/yadoa/bill-import/categorize`），每次最多 300 个名字，一次导入最多 3 次。
   - 补救：没认出的行超过 10% 时自动调一次 recipe（带上旧对照表和最多 20 行失败的行），或者用户点「让 AI 再看看这几行」。一次导入最多补救 2 次。
   - 逐行转换、核对、查重、写入都不调 AI。
5. **默认不动账户余额**：导入的账全记到隐藏的「不动余额」账户（`Account.unlinkedID`，第一次用时创建）。原因：账户余额已经是今天的数，再记过去的支出会扣两遍。
6. **和已经手记的账重叠**：「在芽豆里现场记的账」= 收支流水里 `savedAt` 的本地日期减去它的业务日 ≤ 2 天的那些。其中最早的业务日叫「开始记账日」。文件里业务日 ≥ 开始记账日的行默认不导入（预览里一行说明，可以切到「全部导入」）。没有现场记的账就没有这条线。
7. **同一份文件导两次**：和账本里已有的收支比，按（业务日、收/支、金额、整理后的备注）做多重集合匹配，对上的算「已记过」跳过。文件内部的行互相不去重。
8. **会员功能**：非会员点入口，按现有「先看示例再开会员」的做法弹示例页（`MembershipFeature` 加一项）；会员直接进流程。AI 步骤需要登录（和别的 AI 功能一样）；没登录时内置格式照样能导（微信的分类全放「其他」，提示登录后可以自动分类），不认识的格式提示登录。
9. **撤销只撤这次导入的**：导入时把这批流水的 ID 记到本机文件，7 天内「设置 › 数据」里出现「撤销上次导入」，删掉这些 ID 里还在的流水。之后手记的账不受影响。不改本地库结构（不加字段，不升 V7）。
10. **服务端不存账单内容**，不上报 Langfuse（`isTraceConsented: false`）。隐私政策要写「导入账单时，文件开头几十行、分类名和商家名会发给 AI 服务商」（yado_run，另做）。

## 接口约定：yado_ai

挂在 `/v1/yadoa/bill-import`。两个接口都：`requireAuth`、`bodyLimit`（128 KB）、`aiPauseGuard`、`assertNewTurnCapacity`（全站额度）、每用户每日上限（recipe 20 次、categorize 30 次，内存计数，参考 `subscription-icons/resolver.ts` 的 `createDailyCounter`）、`DEFAULT_TIER` 文本模型、`generateStructured`、不扣点、不存内容、`isTraceConsented: false`。超上限返回 429（错误码 `BILL_IMPORT_DAILY_LIMIT`）。**模型输出一律在服务端校验后再返回**：列号超出范围的去掉、分类 key 不在请求给的列表里的去掉、文字截断。

### `POST /recipe`

请求（JSON，键名固定，App 端 Codable 照这个写）：

```json
{
  "fileName": "记账导出_2024.xlsx",
  "rows": [["交易时间", "分类", "金额", "..."], ["2024/03/05 12:01", "餐饮", "-28.00", "..."]],
  "columnValues": [{ "column": 1, "values": ["餐饮", "交通", "..."] }],
  "categories": [{ "key": "dining", "name": "餐饮", "kind": "expense" }, { "key": "salary", "name": "工资", "kind": "income" }],
  "ledgerCurrency": "CNY",
  "locale": "zh-Hans",
  "previous": {
    "recipe": { "...": "上一次的对照表" },
    "failedRows": [{ "row": 214, "cells": ["2023/06/14", "餐饮美食", "--"], "reason": "badAmount" }]
  }
}
```

- `rows`：文件最前面最多 30 行（含说明行和表头），每行最多 40 格，每格最多 80 字。
- `columnValues`：手机从整份文件挑出的「像分类」的列（不重复取值 2–60 个、不是数字、不是日期）的全部取值，最多 12 列，每个值最多 40 字。AI 用它选分类列并给出对应。
- `categories`：账本现有的收支分类（预置 + 自定义，各最多 80 个），`kind` 是 `expense` / `income`。
- `previous`：补救时才带；`failedRows` 最多 20 行，`row` 是文件里的行号（0 起）。

响应（就是对照表，App 端 `BillImportRecipe` 原样解码）：

```json
{
  "headerRow": 0,
  "firstDataRow": 1,
  "date": { "column": 0, "order": "ymd", "timeColumn": null },
  "amount": { "mode": "signed", "column": 2, "expenseColumn": null, "incomeColumn": null, "negativeIs": "expense" },
  "direction": null,
  "categoryColumn": 1,
  "merchantColumn": null,
  "noteColumns": [4],
  "currencyColumn": null,
  "externalIdColumn": null,
  "skipRules": [{ "column": 6, "contains": "关闭", "reason": "closed" }],
  "categoryMap": [{ "source": "餐饮", "kind": "expense", "target": "dining", "uncertain": false }],
  "recognized": true
}
```

- `order`：`ymd` / `mdy` / `dmy`（分隔符、年月日字样、时间部分由手机宽松解析）/ `excelSerial` / `unixSeconds` / `unixMillis`。
- `amount.mode`：`signed`（一列带正负，`negativeIs` 说负数是支出还是收入）/ `direction`（一列金额 + `direction` 那一列判断收支）/ `split`（支出、收入各一列）。
- `direction`：`{ "column": 4, "expense": ["支出"], "income": ["收入"], "skip": ["不计收支", "/"] }`，整格去空白后精确匹配。
- `skipRules[].reason`：`notIncomeOrExpense`（转账、理财、还款）/ `closed`（关闭、失败、全额退款）/ `other`。`contains` 是子串匹配。
- `categoryMap[].kind`：这个来源分类出现在支出还是收入里（同名可能两边都有，各一条）。拿不准的 `uncertain: true`。对不上的不给（手机放「其他」）。
- `recognized: false` 表示看不出这是账单（这时其他字段随便给，手机提示「看不出是账单」）。

### `POST /categorize`

请求：

```json
{
  "items": [{ "name": "美团", "hint": "美团订单-黄焖鸡米饭", "kind": "expense" }],
  "categories": [{ "key": "dining", "name": "餐饮", "kind": "expense" }],
  "locale": "zh-Hans"
}
```

- `items` 最多 300 个；`name` 最多 40 字，`hint` 最多 60 字（第一次出现时的商品说明，可空）。
- 响应：`{ "results": [{ "name": "美团", "kind": "expense", "target": "dining", "uncertain": false }] }`，只回认得出的，`target` 必须是请求里同 `kind` 的 key。

## App 端结构（yadoA）

全部放在 `yadoA/Features/BillImport/`，测试放在 `yadoATests/BillImport/`（Swift Testing）。

| 文件夹 | 是什么 | 谁写 |
| --- | --- | --- |
| `Engine/BillImportModels.swift` | 共用的数据类型、和服务端的 JSON 契约 | 已写好，改要两边对齐 |
| `Engine/` 其余 | 纯计算，不碰 SwiftData、不联网、不碰界面：读文件（CSV 编码识别、xlsx、zip 含密码）、认微信/支付宝、照对照表转换、核对、查重和开始记账日、挑给 AI 的样本、对照表的白话说明、预览汇总 | 引擎 |
| `AI/`、`Flow/`、`UI/`、`Persistence/` | 调 yado_ai、流程状态机、各个页面、写进账本和撤销、会员示例页、设置入口、文案 | 界面 |

### 引擎对外的函数（界面只调这些）

- `BillImportFileReader.read(from url: URL, password: String?) throws -> BillImportTable`（只抛 `BillImportReadError`）
- `BillImportBuiltInFormat.detect(in table: BillImportTable) -> BillImportBuiltInMatch?`（支付宝、微信；给出内置对照表、文件自己写的合计、要不要按商家问 AI）
- `BillImportSampler.recipeRequest(for table: BillImportTable, categories: [BillImportCategoryOption], ledgerCurrency: String, locale: String) -> BillImportRecipeRequest`
- `BillImportConverter.convert(_ table: BillImportTable, recipe: BillImportRecipe, ledgerCurrency: String, today: Int) -> BillImportConversion`
- `BillImportSampler.categorizeItems(for conversion: BillImportConversion, recipe: BillImportRecipe) -> [BillImportCategorizeItem]`：要问 AI 的名字。有分类列时是 `categoryMap` 里没有的对方分类名；没有分类列时是商家名。按出现次数从多到少，最多 900 个，界面每 300 个一批调
- `BillImportReconciler.reconcile(_ conversion: BillImportConversion, existing: [BillImportExistingEntry], calendar: Calendar) -> BillImportReconciliation`（已记过、开始记账日之后的）
- `BillImportPreviewBuilder.build(conversion:reconciliation:recipe:categorized:overrides:includesAfterStart:declaredTotals:fallbackKeys:) -> BillImportPreview`
  - `categorized: [BillImportCategorizeResult]`：定分类接口的结果；`overrides: [String: String]`：用户在分类页改的（键是 `BillImportCategoryGroup.id`）；`fallbackKeys: [BillImportKind: String]`：两个方向「其他」的 key。
  - 每笔的分类：先看用户改的，再看 `recipe.categoryMap`（按对方分类名 + 收支），再看 `categorized`（有分类列时按对方分类名，没有时按商家名），都没有就是「其他」。
  - 核对：文件写了合计时，拿「没跳过、没失败」的行（查重前）按收支各自加总比；差了给 `totalsMismatch`，不拦着导入。
- `BillImportRecipeDescriber.lines(for recipe: BillImportRecipe, table: BillImportTable) -> [BillImportRecipeLine]`（「日期在『交易时间』列」这类白话的结构，界面负责翻成文案）

引擎内部怎么拆由引擎自己定，但上面这些签名和 `BillImportModels.swift` 里的类型不要改名；要加字段直接加在 `BillImportModels.swift`。

## 上限

- 文件最大 30 MB，最多 100,000 行；超过提示「文件太大」。
- 转换、查重在后台线程做（`nonisolated`），转换 10 万行要在几秒内。
- 写入照恢复备份的做法：每 500 笔一块、`autoreleasepool`、最后一次 `saveOrRollback`，失败整次不算。同步记录照现有新增流水的做法登记（按流水正常新增走，同步每批 250 条自己会分批）。

## 上线顺序

yado_ai（两台）先上，再发 App。yado_run 的隐私政策和共享清单在 App 发布前上线。旧服务端没有这两个接口时，App 遇到 404 按「AI 暂时用不了」处理，内置格式照样能导。
