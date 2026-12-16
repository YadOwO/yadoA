// 宣传视频的时间线：分镜、录屏入点、推镜和字幕都在这里改。
//
// 时间单位都是秒。`start` / `duration` 是成片里的时间；`in` 是录屏里的入点，以品红闪屏那一刻为 0 点
// （录屏开头是 xcodebuild 启动测试、App 冷启动的画面，有效画面大约从闪屏后 2.6 秒开始）。
// 录完跑 `npm run sync` 之后，看 raw/<lang>/<scene>.timeline.json 里事件的 at（闪屏后第几秒）来定：
// 想让某个动作（比如删除那一下）落在这一段的第 2 秒，就把 in 设成「那个事件的 at - 2」。
// 推镜 zoom 的 x / y 是手机屏幕上的点（pt，440 × 956，左上角为原点），scale 1 = 不放大。
//
// 中英文两版的录屏不一样（界面语言、金额不同），入点可能不同：用 `in: {zh: 3.2, en: 3.4}` 分开写。

export type Lang = 'zh' | 'en';
export type Bilingual = {zh: string; en: string};
export type PerLang<T> = T | {zh: T; en: T};

export const pick = <T,>(v: PerLang<T>, lang: Lang): T =>
  v !== null && typeof v === 'object' && 'zh' in (v as object) && 'en' in (v as object) ? (v as {zh: T; en: T})[lang] : (v as T);

/** 录屏场景名：raw/<lang>/<scene>.mp4。 */
export type SceneName = 'voice' | 'edit' | 'delete' | 'month' | 'chart' | 'checkin' | 'onboarding';

export type Zoom = {at: number; x: number; y: number; scale: number};

export type Caption = {title: Bilingual; sub?: Bilingual};

export type ClipSegment = {
  kind: 'clip';
  id: string;
  start: number;
  duration: number;
  scene: SceneName;
  /** 录屏入点：闪屏后第几秒，按 raw/<lang>/<scene>.timeline.json 里事件的 at 填。 */
  in: PerLang<number>;
  /** 播放速度，默认 1；大于 1 是快放（触感事件跟着一起变快）。中英文可以分开写。 */
  rate?: PerLang<number>;
  zoom?: PerLang<Zoom[]>;
  caption?: Caption;
  /** 和上一段是同一句字幕（一个动作剪成两段时）：字幕直接显示，不再淡入一次。 */
  captionContinues?: boolean;
  /** 没有录屏时的占位静帧：docs/appstore/raw/<lang>/<名>.png。 */
  placeholder: string;
};

export type TitleSegment = {
  kind: 'title';
  id: string;
  start: number;
  duration: number;
  title: Bilingual;
};

export type StillItem = {
  /** 静帧名：raw/stills/<image>.png（地区，两版共用）或 raw/stills/<image>-<lang>.png（功能）。 */
  image: string;
  /** 还没有这张静帧时用的占位：docs/appstore/raw/<lang>/<名>.png。 */
  fallback: string;
  label: Bilingual;
};

export type StillsSegment = {
  kind: 'stills';
  id: string;
  start: number;
  duration: number;
  items: StillItem[];
  caption?: Caption;
  /** 标签放哪：currency 是手机右上角的大号币种贴纸，feature 是手机下方的功能名。 */
  labelStyle: 'currency' | 'feature';
};

export type EndSegment = {
  kind: 'end';
  id: string;
  start: number;
  duration: number;
  download: Bilingual;
  regions: Bilingual;
};

/** 开场一镜到底：图标展开成手机，落到 landsOn 那一段的第一帧上（见 components/Intro.tsx）。 */
export type IntroSegment = {
  kind: 'intro';
  id: string;
  start: number;
  duration: number;
  title: Bilingual;
  /** 接在后面的那一段 clip 的 id：手机屏幕上定格它入点那一帧，接上时画面完全一样。 */
  landsOn: string;
};

export type Segment = IntroSegment | ClipSegment | TitleSegment | StillsSegment | EndSegment;

export type Overlay = {
  kind: 'sound-on';
  start: number;
  duration: number;
  text: Bilingual;
};

/** App Store 上的名字，和截图一致。 */
export const BRAND: Bilingual = {zh: '芽豆账本', en: 'Yado Asset'};

const TITLE: Bilingual = {zh: '每一笔，都有手感', en: 'Every entry, with a feel.'};

/**
 * 开场用哪一版（都是 0–5 秒）：
 * - icon：图标浮出、写上对勾、侧过来，再展开成手机，一镜到底接上语音记账（2026-12-04 起）；
 * - teasers：之前的三下快切（划掉 / 对勾 / 豆子）加标题页。
 */
const OPENING_STYLE: 'icon' | 'teasers' = 'icon';

const ICON_OPENING: Segment[] = [
  {kind: 'intro', id: 'intro', start: 0, duration: 5, title: TITLE, landsOn: 'voice'},
];

const TEASER_OPENING: Segment[] = [
  // 0–3s 开场三下快切：划掉一行 / 写出对勾 / 豆子落纸
  {
    kind: 'clip', id: 'teaser-strike', start: 0, duration: 1, scene: 'delete', in: {zh: 11.04, en: 11.45}, // destructive 之后
    zoom: [{at: 0, x: 220, y: 600, scale: 1.9}, {at: 1, x: 220, y: 600, scale: 2.05}],
    placeholder: 'home',
  },
  {
    kind: 'clip', id: 'teaser-tick', start: 1, duration: 1, scene: 'voice', in: {zh: 9.98, en: 9.81}, // success 后约 0.5 秒新行标红，接着写出对勾
    zoom: [{at: 0, x: 220, y: 330, scale: 1.9}, {at: 1, x: 220, y: 330, scale: 2.05}],
    placeholder: 'voice',
  },
  {
    kind: 'clip', id: 'teaser-bean', start: 2, duration: 1, scene: 'onboarding', in: {zh: 1.03, en: 1.30}, // onboarding.landing 落在第 0.6 秒
    zoom: [{at: 0, x: 220, y: 470, scale: 1.7}, {at: 1, x: 220, y: 470, scale: 1.85}],
    placeholder: 'home',
  },
  // 3–5s 标题
  {kind: 'title', id: 'title', start: 3, duration: 2, title: TITLE},
];

export const SEGMENTS: Segment[] = [
  // 入点按 2026-12-03 录的素材定（docs/promo/record.sh），重录以后照 raw/<lang>/<scene>.timeline.json 里事件的 at 重新填。
  ...(OPENING_STYLE === 'icon' ? ICON_OPENING : TEASER_OPENING),
  // 5–11s 语音记账：按住说话 → 松手 → 新增两行、划掉咖啡；1.4 倍速放下整段，最后推到写出对勾的两行
  {
    kind: 'clip', id: 'voice', start: 5, duration: 6, scene: 'voice', in: {zh: 3.62, en: 3.39}, rate: 1.4,
    zoom: [{at: 0, x: 220, y: 478, scale: 1}, {at: 4, x: 220, y: 478, scale: 1}, {at: 4.6, x: 220, y: 330, scale: 1.4}, {at: 6, x: 220, y: 330, scale: 1.45}],
    caption: {title: {zh: '说一句，就记好了', en: "Say it. It's logged."}},
    placeholder: 'voice',
  },
  // 11–16s 修改：先看改金额，再跳回首页看旧值被划掉
  {
    kind: 'clip', id: 'edit-form', start: 11, duration: 2, scene: 'edit', in: {zh: 9.68, en: 9.22}, rate: 1.5,
    zoom: [{at: 0, x: 220, y: 380, scale: 1.35}, {at: 2, x: 220, y: 380, scale: 1.4}],
    caption: {title: {zh: '改了哪里，一眼看到', en: 'See exactly what changed.'}},
    placeholder: 'home',
  },
  {
    kind: 'clip', id: 'edit-home', start: 13, duration: 3, scene: 'edit', in: {zh: 17.44, en: 16.65},
    zoom: [{at: 0, x: 300, y: 285, scale: 1.8}, {at: 3, x: 300, y: 285, scale: 1.9}],
    caption: {title: {zh: '改了哪里，一眼看到', en: 'See exactly what changed.'}}, captionContinues: true,
    placeholder: 'home',
  },
  // 16–21s 删除：左滑露出删除，跳到确认，看整行被划掉再收起
  {
    kind: 'clip', id: 'delete-swipe', start: 16, duration: 1.8, scene: 'delete', in: {zh: 3.67, en: 3.99}, rate: 1.2,
    zoom: [{at: 0, x: 220, y: 600, scale: 1.4}, {at: 1.8, x: 220, y: 600, scale: 1.45}],
    caption: {title: {zh: '划掉，而不是消失', en: 'Crossed out, not just gone.'}},
    placeholder: 'home',
  },
  {
    kind: 'clip', id: 'delete-confirm', start: 17.8, duration: 3.2, scene: 'delete', in: {zh: 9.93, en: 10.29},
    zoom: [{at: 0, x: 220, y: 560, scale: 1.25}, {at: 1, x: 220, y: 600, scale: 1.55}, {at: 3.2, x: 220, y: 600, scale: 1.6}],
    caption: {title: {zh: '划掉，而不是消失', en: 'Crossed out, not just gone.'}}, captionContinues: true,
    placeholder: 'home',
  },
  // 21–25s 拉动换月：本月已经在最底下时继续上拉：先出「继续拉动」，过线嗒一下变「松开切换」，松手翻到上个月
  {
    kind: 'clip', id: 'month', start: 21, duration: 4, scene: 'month', in: {zh: 36.56, en: 20.5}, rate: {zh: 1.2, en: 1}, // 中文用最后一次慢拉；英文那次慢拉画面和事件对不齐，用前面那次快拉（十一月翻到十月）
    zoom: [
      {at: 0, x: 220, y: 520, scale: 1.15}, {at: 1.2, x: 220, y: 720, scale: 1.4}, {at: 2.9, x: 220, y: 720, scale: 1.4},
      {at: 3.4, x: 220, y: 260, scale: 1.35}, {at: 4, x: 220, y: 260, scale: 1.35},
    ],
    caption: {title: {zh: '拉一下，翻到上个月', en: 'Pull to flip the month.'}},
    placeholder: 'home',
  },
  // 25–30s 图表：点趋势图上三天，再在分类占比上点三个扇区（每换一处震一下）
  {
    kind: 'clip', id: 'chart-trend', start: 25, duration: 2.4, scene: 'chart', in: {zh: 3.32, en: 3.74}, rate: 1.5,
    caption: {title: {zh: '点到哪，看到哪', en: 'Tap anywhere to see it.'}},
    placeholder: 'charts',
  },
  {
    kind: 'clip', id: 'chart-share', start: 27.4, duration: 2.6, scene: 'chart', in: {zh: 10.83, en: 11.37}, rate: 1.3,
    caption: {title: {zh: '点到哪，看到哪', en: 'Tap anywhere to see it.'}}, captionContinues: true,
    placeholder: 'charts',
  },
  // 30–35s 签到：点数一跳一跳涨上去，落定，再飞进点数余额
  {
    kind: 'clip', id: 'checkin', start: 30, duration: 5, scene: 'checkin', in: {zh: 3.14, en: 3.49},
    zoom: [{at: 0, x: 280, y: 280, scale: 1.5}, {at: 5, x: 260, y: 320, scale: 1.4}],
    caption: {title: {zh: '每天来一下，有点小惊喜', en: 'A little reward, every day.'}},
    placeholder: 'points',
  },
  // 35–40s 各地区：只标币种
  {
    kind: 'stills', id: 'regions', start: 35, duration: 5, labelStyle: 'currency',
    caption: {
      title: {zh: '在哪儿记账，都是当地的习惯', en: 'Wherever you are, it feels local.'},
      sub: {zh: '账户列表也换成当地常用的银行和钱包', en: 'Account lists follow your local banks and wallets.'},
    },
    items: [
      {image: 'region-US', fallback: 'home', label: {zh: '$ 美元', en: 'USD'}},
      {image: 'region-GB', fallback: 'home', label: {zh: '£ 英镑', en: 'GBP'}},
      {image: 'region-JP', fallback: 'home', label: {zh: '¥ 日元', en: 'JPY'}},
      {image: 'region-KR', fallback: 'home', label: {zh: '₩ 韩元', en: 'KRW'}},
      {image: 'region-TW', fallback: 'home', label: {zh: 'NT$ 新台币', en: 'TWD'}},
      {image: 'region-HK', fallback: 'home', label: {zh: 'HK$ 港币', en: 'HKD'}},
      {image: 'region-SG', fallback: 'home', label: {zh: 'S$ 新加坡元', en: 'SGD'}},
      {image: 'region-AU', fallback: 'home', label: {zh: 'A$ 澳元', en: 'AUD'}},
      {image: 'region-CA', fallback: 'home', label: {zh: 'C$ 加元', en: 'CAD'}},
    ],
  },
  // 40–44s 功能快切
  {
    kind: 'stills', id: 'features', start: 40, duration: 4, labelStyle: 'feature',
    items: [
      {image: 'feature-chat', fallback: 'chat', label: {zh: '拍小票，AI 记好', en: 'Snap a receipt'}},
      {image: 'feature-accounts', fallback: 'accounts', label: {zh: '账户和净资产', en: 'Accounts & net worth'}},
      {image: 'feature-charts', fallback: 'charts', label: {zh: '看清钱去哪', en: 'See where it goes'}},
      {image: 'feature-dark', fallback: 'home-dark', label: {zh: '深色模式', en: 'Dark mode'}},
    ],
  },
  // 44–47s 结尾
  {
    kind: 'end', id: 'end', start: 44, duration: 3,
    download: {zh: 'App Store 下载', en: 'Download on the App Store'},
    regions: {
      zh: '美国、英国、加拿大、澳大利亚、新西兰、新加坡、日本、韩国及香港、台湾地区',
      en: 'US · UK · Canada · Australia · New Zealand · Singapore · Japan · South Korea · Hong Kong · Taiwan',
    },
  },
];

export const OVERLAYS: Overlay[] = [
  {kind: 'sound-on', start: 0, duration: 3, text: {zh: '打开声音', en: 'Sound on'}},
];

export const TOTAL_SECONDS = Math.max(...SEGMENTS.map((s) => s.start + s.duration));
