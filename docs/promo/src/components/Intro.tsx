import React from 'react';
import {Freeze, Img, OffthreadVideo, staticFile, useCurrentFrame} from 'remotion';
import {BEZEL, C, CAPTION_TOP, FPS, PHONE, SCREEN, WIDTH, sec} from '../theme';
import type {Lang} from '../timeline';
import type {SoundCue} from '../haptics';
import type {BrandAssets} from './Brand';
import {HapticMarks} from './HapticMarks';
import {Sounds} from './Sounds';
import {RedRule, serif} from './Text';

// 开场一镜到底：图标浮出来 → 红色对勾写上去（嗒一下）→ 图标微微侧过来，分出前后层次 → 展开成手机屏幕 → 标题。
// 最后一帧和 landsOn 那一段的第一帧完全一样（同一位置、同一帧画面），接上时看不出剪辑。
// 动作都用弹簧曲线：起步柔和、收尾拖得很长，接近 iOS 里图标打开 App 的手感。

/** 各个动作开始的时刻（秒）。 */
const T = {
  /** 对勾开始写、写完。 */
  tickFrom: 0.42,
  tickTo: 0.8,
  /** 图标开始侧过来、分出层次。 */
  tiltFrom: 0.9,
  /** 名字浮出来。 */
  nameFrom: 1.05,
  /** 图标开始展开成手机。 */
  morphFrom: 2.0,
  /** 标题浮出来。 */
  titleFrom: 3.0,
  /** 标题开始退场（段尾 0.28 秒）。 */
  outLead: 0.28,
};

/** 图标的起始大小和位置（画面像素）。 */
const ICON = {size: 340, cx: WIDTH / 2, cy: 860};

/** 手机屏幕最终的大小和中心，和 PhoneStage 不推镜时一模一样。 */
const U = PHONE.scale;
const SCREEN_W = SCREEN.w * U;
const SCREEN_H = SCREEN.h * U;
const SCREEN_RADIUS = 65 * U;
const BEZEL_PX = BEZEL * U;

const clamp01 = (v: number) => Math.max(0, Math.min(1, v));
const lerp = (a: number, b: number, k: number) => a + (b - a) * k;
/** 区间 [a, b] 里 0 → 1 的平滑过渡。 */
const smooth = (v: number, a: number, b: number) => {
  const k = clamp01((v - a) / (b - a));
  return k * k * (3 - 2 * k);
};
/** 很快冲出去、慢慢停稳，用在文字浮现。 */
const easeOutQuart = (k: number) => 1 - Math.pow(1 - clamp01(k), 4);

/** 临界阻尼弹簧：不回弹，response 秒左右到位。 */
function settle(t: number, response: number): number {
  if (t <= 0) return 0;
  const w = (2 * Math.PI) / response;
  return 1 - (1 + w * t) * Math.exp(-w * t);
}

/** 带一点回弹的弹簧，zeta 是阻尼比（小于 1 会稍微冲过头再回来）。 */
function springy(t: number, response: number, zeta: number): number {
  if (t <= 0) return 0;
  const w = (2 * Math.PI) / response;
  const wd = w * Math.sqrt(1 - zeta * zeta);
  return 1 - Math.exp(-zeta * w * t) * (Math.cos(wd * t) + ((zeta * w) / wd) * Math.sin(wd * t));
}

/** 一行字逐个浮现：每个字从模糊、偏下变清楚。中文按字，英文按词。 */
const RevealText: React.FC<{text: string; lang: Lang; from: number; t: number; stagger: number; out: number; style: React.CSSProperties}> = ({text, lang, from, t, stagger, out, style}) => {
  const pieces = lang === 'zh' ? [...text] : text.split(/(\s+)/);
  return (
    <div style={{...style, opacity: 1 - out, filter: out > 0 ? `blur(${out * 8}px)` : undefined, transform: `translateY(${-out * 16}px)`}}>
      {pieces.map((p, i) => {
        if (/^\s+$/.test(p)) return <span key={i}>{p}</span>;
        const k = easeOutQuart((t - from - i * stagger) / 0.6);
        return (
          <span key={i} style={{display: 'inline-block', opacity: k, filter: k < 1 ? `blur(${(1 - k) * 12}px)` : undefined, transform: `translateY(${(1 - k) * 22}px)`}}>
            {p}
          </span>
        );
      })}
    </div>
  );
};

/** 图标里那个红色对勾，按笔画顺序写出来（遮罩沿着对勾的中线画过去）。 */
const DrawnTick: React.FC<{src: string; draw: number}> = ({src, draw}) => (
  <svg viewBox="0 0 1024 1024" style={{position: 'absolute', inset: 0, width: '100%', height: '100%', overflow: 'visible', opacity: draw > 0.001 ? 1 : 0}}>
    <defs>
      <mask id="intro-tick-mask" maskUnits="userSpaceOnUse" x={0} y={0} width={1024} height={1024}>
        <path d="M352 590 L456 708 L742 526" pathLength={1} strokeDasharray={1} strokeDashoffset={1 - draw}
          stroke="#fff" strokeWidth={96} strokeLinecap="round" strokeLinejoin="round" fill="none" />
      </mask>
    </defs>
    <image href={staticFile(src)} x={0} y={0} width={1024} height={1024} mask="url(#intro-tick-mask)" />
  </svg>
);

export type IntroScreen = {type: 'video'; src: string; inSeconds: number} | {type: 'image'; src: string};

/**
 * 开场：图标展开成手机。
 *
 * @param screen 手机屏幕上的画面：landsOn 那一段录屏的入点那一帧（定格），没有录屏时用占位静帧。
 */
export const Intro: React.FC<{title: string; name: string; lang: Lang; brand: BrandAssets; screen: IntroScreen; duration: number}> = ({title, name, lang, brand, screen, duration}) => {
  const t = useCurrentFrame() / FPS;

  // 1) 入场：从模糊、偏小弹到正常大小，稍微冲过头一点
  const enter = springy(t, 0.62, 0.72);
  const enterOpacity = smooth(t, 0, 0.22);
  const enterBlur = 16 * (1 - smooth(t, 0, 0.42));
  const draw = smooth(t, T.tickFrom, T.tickTo);
  // 对勾写完那一下，图标像被按了一下：轻轻往里一沉再回来
  const press = t > T.tickTo ? Math.sin(Math.PI * clamp01((t - T.tickTo) / 0.24)) : 0;

  // 3) 展开：图标的圆角方块一路变成手机屏幕，图案淡出、App 画面淡入，最后长出边框
  const morph = settle(t - T.morphFrom, 1.2);

  // 2) 立体：图标侧过来，A 和对勾浮在底板上方；展开时摆正
  const tilt = settle(t - T.tiltFrom, 1.4) * (1 - morph);
  const push = 1 + 0.07 * settle(t - T.tiltFrom, 1.6);

  const size = ICON.size * (0.6 + 0.4 * enter) * push * (1 - 0.03 * press);
  const w = lerp(size, SCREEN_W, morph);
  const h = lerp(size, SCREEN_H, morph);
  const cx = ICON.cx;
  const cy = lerp(ICON.cy, PHONE.cy, morph);
  const radius = lerp(size * 0.2237, SCREEN_RADIUS, morph);
  const bezel = BEZEL_PX * smooth(morph, 0.35, 1);
  const frame = smooth(morph, 0.3, 0.8);
  const shot = smooth(morph, 0.08, 0.5);
  const logoOut = smooth(morph, 0, 0.32);
  const logoSize = size * (1 + 0.6 * logoOut);

  // 手机的投影和 PhoneStage 一致，图标的投影跟着尺寸走
  const k = U / 1.4;
  const phoneShadow = `0 ${46 * k}px ${70 * k}px ${-26 * k}px rgba(60, 40, 20, .45), 0 ${18 * k}px ${28 * k}px ${-14 * k}px rgba(60, 40, 20, .35)`;
  const iconShadow = `0 ${size * 0.12 + tilt * 18}px ${size * 0.22 + tilt * 30}px -${size * 0.08}px rgba(60,40,20,${0.42 * (1 - frame)})`;

  const titleOut = smooth(t, duration - T.outLead, duration);
  const nameOut = smooth(t, T.morphFrom - 0.12, T.morphFrom + 0.18);
  const titleSize = lang === 'zh' ? 92 : 74;

  const sounds: SoundCue[] = [
    {time: 0, sfx: 'whoosh', volume: 0.4},
    {time: T.tickFrom, sfx: 'pen', duration: T.tickTo - T.tickFrom},
    {time: T.tickTo, sfx: 'commit'},
    {time: T.morphFrom - 0.05, sfx: 'whoosh'},
    {time: T.morphFrom + 0.95, sfx: 'press', volume: 0.8},
  ];

  return (
    <>
      <div style={{position: 'absolute', inset: 0, perspective: 1300, perspectiveOrigin: `${cx}px ${cy}px`}}>
        <div style={{
          position: 'absolute', left: cx - w / 2, top: cy - h / 2, width: w, height: h, transformStyle: 'preserve-3d',
          transform: `rotateX(${14 * tilt}deg) rotateY(${-26 * tilt}deg)`, opacity: enterOpacity,
          filter: enterBlur > 0.05 ? `blur(${enterBlur}px)` : undefined,
        }}>
          {/* 手机边框：从屏幕边缘往外长出来 */}
          <div style={{
            position: 'absolute', left: -bezel, top: -bezel, width: w + bezel * 2, height: h + bezel * 2, borderRadius: radius + bezel, opacity: frame,
            background: 'linear-gradient(150deg, #4a4b50 0%, #1a1b1e 22%, #0d0d0f 60%, #2a2b2f 100%)',
            boxShadow: `inset 0 0 0 ${1.5 * U}px #77787d, inset 0 0 0 ${4 * U}px #1d1e21, ${phoneShadow}`,
          }} />
          {/* 底板 = 屏幕：图标的暖白渐变，App 画面从里面透出来 */}
          <div style={{position: 'absolute', inset: 0, borderRadius: radius, overflow: 'hidden', boxShadow: iconShadow,
            background: 'linear-gradient(135deg, #FAF7F0 0%, #E7E0D1 100%)'}}>
            <ScreenShot screen={screen} w={w} h={h} opacity={shot} />
            <div style={{position: 'absolute', inset: 0, borderRadius: radius, boxShadow: `inset 0 0 0 1px rgba(23,24,26,${0.06 * (1 - frame)})`}} />
            <div style={{position: 'absolute', top: 11 * U, left: '50%', width: 126 * U, height: 37 * U, marginLeft: -63 * U, background: '#000', borderRadius: 20 * U,
              opacity: smooth(morph, 0.7, 1), transform: `scale(${0.7 + 0.3 * smooth(morph, 0.7, 1)})`}} />
          </div>
          {/* A 和对勾两层，侧过来时浮在底板上方，展开时放大淡出 */}
          {logoOut < 1 && (
            <>
              <div style={{position: 'absolute', left: w / 2 - logoSize / 2, top: h / 2 - logoSize / 2, width: logoSize, height: logoSize,
                transform: `translateZ(${55 * tilt}px)`, opacity: 1 - logoOut, filter: logoOut > 0 ? `blur(${logoOut * 10}px)` : undefined}}>
                {brand.body && <Img src={staticFile(brand.body)} style={{position: 'absolute', inset: 0, width: '100%', height: '100%',
                  filter: `drop-shadow(0 ${6 + tilt * 14}px ${8 + tilt * 14}px rgba(40,30,20,${0.12 + tilt * 0.14}))`}} />}
              </div>
              <div style={{position: 'absolute', left: w / 2 - logoSize / 2, top: h / 2 - logoSize / 2, width: logoSize, height: logoSize,
                transform: `translateZ(${150 * tilt}px)`, opacity: 1 - logoOut, filter: logoOut > 0 ? `blur(${logoOut * 12}px)` : undefined}}>
                {brand.tick && (
                  <div style={{position: 'absolute', inset: 0, filter: `drop-shadow(0 ${4 + tilt * 22}px ${6 + tilt * 18}px rgba(150,40,20,${0.15 + tilt * 0.2}))`}}>
                    <DrawnTick src={brand.tick} draw={draw} />
                  </div>
                )}
              </div>
            </>
          )}
        </div>
      </div>

      {/* 名字：在图标下面一个字一个字浮出来，展开时往上散掉 */}
      {nameOut < 1 && (
        <RevealText text={name} lang={lang} from={T.nameFrom} t={t} stagger={lang === 'zh' ? 0.06 : 0.1} out={nameOut}
          style={{position: 'absolute', left: 0, width: WIDTH, top: ICON.cy + ICON.size * 0.62, textAlign: 'center',
            fontFamily: serif(lang), fontWeight: 600, fontSize: 62, letterSpacing: lang === 'zh' ? '.12em' : '.01em', color: C.ink}} />
      )}

      {/* 标题：手机落定后在上方浮出来，和后面各段字幕同一个位置 */}
      {t >= T.titleFrom && (
        <div style={{position: 'absolute', left: 60, right: 60, top: CAPTION_TOP, textAlign: 'center'}}>
          <RevealText text={title} lang={lang} from={T.titleFrom} t={t} stagger={lang === 'zh' ? 0.05 : 0.09} out={titleOut}
            style={{fontFamily: serif(lang), fontWeight: lang === 'zh' ? 700 : 600, fontSize: titleSize, lineHeight: lang === 'zh' ? 1.16 : 1.06,
              letterSpacing: lang === 'zh' ? '.01em' : '-.012em', color: C.ink}} />
          <div style={{opacity: 1 - titleOut}}>
            <RedRule width={110} delay={T.titleFrom + 0.45} seed={title.length * 31} style={{margin: '26px auto 0'}} />
          </div>
        </div>
      )}

      {/* 对勾写完和手机落定时的震动纹 */}
      <HapticMarks pulses={[{time: T.tickTo, intensity: 0.7}]} t={t} leftX={cx - size / 2 - 8} rightX={cx + size / 2 + 8} y={ICON.cy} />
      <HapticMarks pulses={[{time: T.morphFrom + 0.95, intensity: 0.45}]} t={t}
        leftX={PHONE.cx - SCREEN_W / 2 - BEZEL_PX - 14} rightX={PHONE.cx + SCREEN_W / 2 + BEZEL_PX + 14} y={PHONE.cy} />
      <Sounds cues={sounds} segmentFrames={sec(duration)} />
    </>
  );
};

/** 屏幕里的画面：按屏幕比例铺满当前的方块（图标阶段只露出中间一块），展开到最后正好是整屏。 */
const ScreenShot: React.FC<{screen: IntroScreen; w: number; h: number; opacity: number}> = ({screen, w, h, opacity}) => {
  if (opacity <= 0) return null;
  const cover = Math.max(w / SCREEN_W, h / SCREEN_H);
  const sw = SCREEN_W * cover, sh = SCREEN_H * cover;
  const style: React.CSSProperties = {position: 'absolute', left: (w - sw) / 2, top: (h - sh) / 2, width: sw, height: sh, opacity, background: C.paper};
  if (screen.type === 'image') return <Img src={staticFile(screen.src)} style={style} />;
  return (
    <div style={style}>
      <Freeze frame={0}>
        <OffthreadVideo src={staticFile(screen.src)} trimBefore={Math.max(0, Math.round(screen.inSeconds * FPS))} muted style={{width: sw, height: sh, display: 'block'}} />
      </Freeze>
    </div>
  );
};
