// 颜色、字体和版面常量，和 App Store 截图（docs/appstore/screenshots.html）同一套。

export const FPS = 60;
export const WIDTH = 1080;
export const HEIGHT = 1920;

export const C = {
  paper: '#F2EFE7',
  surface: '#FBF9F3',
  ink: '#17181A',
  red: '#D5452B',
  pencil: 'rgba(23, 24, 26, .52)',
  rule: 'rgba(23, 24, 26, .14)',
};

export const FONT = {
  serifZh: '"NY", "Songti SC", "STSong", serif',
  serifEn: '"NY", "New York", Georgia, serif',
  sans: '-apple-system, "SF Pro Text", "PingFang SC", "Helvetica Neue", sans-serif',
};

/** 录屏的屏幕尺寸（pt）：iPhone 17 Pro Max，3 倍图是 1320 × 2868。 */
export const SCREEN = {w: 440, h: 956};
/** 手机边框厚度（pt），和截图页的 `.phone` 一致。 */
export const BEZEL = 13;

/** 手机在画面上的放大倍数（画面像素 / pt）和位置：标题在上，手机在下。 */
export const PHONE = {
  scale: 1.42,
  /** 手机外框中心在画面上的位置。 */
  cx: WIDTH / 2,
  cy: 1172,
};

/** 字幕区域：主标题基线附近的顶边。 */
export const CAPTION_TOP = 150;

export const sec = (s: number) => Math.round(s * FPS);
