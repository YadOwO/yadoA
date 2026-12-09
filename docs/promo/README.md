# 宣传视频（Remotion）

竖屏 1080 × 1920、60 帧、约 47 秒，中英文两版。画面是模拟器里的真实录屏，手机两侧的「震动纹」和音效按 App 记下的真实触感事件放。

## 目录

| 路径 | 内容 | 进 git |
| --- | --- | --- |
| `src/timeline.ts` | 分镜：每段放哪个录屏、从哪秒开始、推镜、字幕 | 是 |
| `src/` 其余 | 合成和组件（手机、字幕、震动纹、手指圆点、音效） | 是 |
| `tools/sync.mjs` | 找录屏里的品红闪屏，把事件换成视频时间，写 `raw/<lang>/<scene>.timeline.json` | 是 |
| `tools/sfx.mjs` | 用代码合成音效，写 `public/sfx/*.wav` | 是 |
| `tools/prepare.mjs` | 把素材放进 `public/clips/`，写清单 `manifest.json` | 是 |
| `raw/<lang>/<scene>.mp4` + `.events.jsonl` | 录屏和 App 记下的事件（`record.sh` 产出） | 否 |
| `raw/stills/` | 地区静帧 `region-<地区>.png`（两版共用）、功能静帧 `feature-<名>-<zh\|en>.png` | 否 |
| `public/clips/`、`public/sfx/` | 生成的 | 否 |
| `out/` | 成片 | 否 |

场景名：voice、edit、delete、month、chart、checkin、onboarding。没有录屏的段用 `docs/appstore/raw/<lang>/` 的截图当占位，配一组示意事件（`src/demoEvents.ts`），整条照样能出片。

## 录素材

```bash
./record.sh                 # 编译 Debug 包，录简体中文和英文全部场景，再截静帧（约 45 分钟）
SCENES="edit month" BUILD=0 ./record.sh zh   # 只重录几段
SCENES=none ./record.sh zh  # 只截静帧
```

App 端的录屏模式见 `yadoA/Support/PromoRecording.swift`，每段的操作在 `yadoAUITests/PromoRecordingUITests.swift`。
录的时候别同时渲染视频或跑别的模拟器：机器一忙，测试进程连不上，录屏也会掉帧。
宣传里不出现任何银行、钱包的标志：录屏模式下简体中文的演示账户也换成不带品牌的通用账户。

## 命令

先 `npm install`（node 22）。

```bash
npm run render:zh     # 出 out/yadoA-promo-zh.mp4
npm run render:en     # 出 out/yadoA-promo-en.mp4
npm run studio        # 浏览器里边看边调
npm run sync -- --force            # 重新对齐全部录屏
npm run sync -- --nudge-ms=-30     # 震动纹和音效整体提前 30ms（对不准时微调）
```

`render:*` 和 `studio` 会先自动跑音效、对齐和素材准备（`PROMO_RAW=<目录>` 可以换一个素材目录做测试）。渲染用本机 Chrome（`remotion.config.ts`），整条约 10 多分钟。

## 录完后改时间线

1. `npm run sync`，看 `raw/<lang>/<scene>.timeline.json` 的 `events`：每个事件有 `at`（品红闪屏后第几秒）。
2. 在 `src/timeline.ts` 里把对应段的 `in` 填成「想对齐的那个事件的 at − 它在这一段里出现的秒数」。例如想让删除那一下（`destructive`）落在删除段的第 2 秒：`in = at − 2`。中英文不同就写 `in: {zh: 5.1, en: 5.4}`。
3. 推镜 `zoom` 的 x、y 是手机屏幕上的点（pt，440 × 956），scale 1 是不放大；关键帧之间自动缓动。
4. `npm run studio` 里拖时间轴检查，满意了再 `render:*`。

录屏开头是 xcodebuild 启动测试、App 冷启动的画面，有效画面大约从闪屏后 2.6 秒开始，所以 `in` 一般不小于 2.6（首次引导例外：那段一启动就闪屏，开头的动画从 0 秒起就能用）。

一个动作太长、5 秒放不下时，拆成同一个场景的两段（例如修改：先看改金额，再跳回首页看划掉旧值），第二段加 `captionContinues: true`，字幕不会再淡入一次。

模拟器录屏是变帧率的（画面不动就不出帧，两帧之间能隔好几秒），直接拿来取帧会落到更早的画面上。`prepare.mjs` 渲染前先转成恒定 60 帧的 `raw/<lang>/<scene>.cfr.mp4`（录屏没变就不重转），查原始录屏时用 `ffmpeg -i 录屏 -ss 秒数`（`-ss` 放在 `-i` 后面）。

## 开场

0–5 秒是一镜到底（`src/components/Intro.tsx`）：图标浮出来 → 红色对勾写上去、嗒一下 → 图标侧过来，A 和对勾分出前后层次 → 展开成手机屏幕、长出边框 → 标题浮出来。
手机最后停的位置和画面，和 `landsOn` 指的那一段（语音记账）第一帧完全一样，所以接上时看不出剪辑；改了那一段的 `in` 或推镜起点，开场会跟着变。
各个动作的时刻在 `Intro.tsx` 顶部的 `T` 里调。想换回之前的三下快切加标题页，把 `timeline.ts` 里的 `OPENING_STYLE` 改成 `'teasers'`。

## 配乐版

成片 `out/yadoA-promo-<lang>.mp4` 只有音效；`npm run music:zh` / `music:en` 再出一版带背景音乐的 `out/yadoA-promo-<lang>-music.mp4`
（`tools/music.mjs`：音效响时音乐压低约 7 dB，结尾淡出，响度约 -16 LUFS）。

- 曲子：Mixkit「Tears of Joy」（Michael Ramir C.），<https://assets.mixkit.co/music/839/839.mp3>，Mixkit Stock Music Free License（<https://mixkit.co/license/#musicFree>），可商用、不用署名。2026-12-04 选定。
- 音乐文件放 `raw/music/mixkit-839-tears-of-joy.mp3`，不进 git：授权不允许把音乐文件单独再分发，仓库是公开的。
- 发小红书、抖音、TikTok 也可以用不带配乐的版本，配平台曲库，原声音量调高、配乐压到 20%–30%。

