import React, {useEffect, useState} from 'react';
import {AbsoluteFill, Sequence, continueRender, delayRender, staticFile, useCurrentFrame} from 'remotion';
import {Img} from 'remotion';
import {C, FONT, FPS, PHONE, SCREEN, BEZEL, WIDTH, sec} from './theme';
import {BRAND, OVERLAYS, SEGMENTS, pick} from './timeline';
import type {ClipSegment, IntroSegment, Lang, Segment, StillsSegment} from './timeline';
import {Intro} from './components/Intro';
import type {IntroScreen} from './components/Intro';
import {expandEvents, strokes as toStrokes} from './haptics';
import type {TimelineEvent} from './haptics';
import {DEMO_EVENTS} from './demoEvents';
import {Paper} from './components/Paper';
import {PhoneStage} from './components/PhoneStage';
import type {PhoneContent} from './components/PhoneStage';
import {Caption, SoundOn, serif} from './components/Text';
import {EndCard, TitleCard} from './components/Brand';
import {Sounds} from './components/Sounds';

/** tools/prepare.mjs 写的素材清单（public/clips/manifest.json）。 */
export type ImageAsset = {src: string; width: number; height: number};

export type Manifest = {
  generatedAt: string;
  langs: Record<string, {
    /** 录屏：syncVideo 是品红闪屏在视频里的秒数（没对齐上时为 0），events 的 time 是视频内秒数、at 是闪屏后秒数。 */
    videos: Record<string, {src: string; duration: number | null; syncVideo: number; events: TimelineEvent[]}>;
    images: Record<string, ImageAsset>;
    placeholders: Record<string, ImageAsset>;
  }>;
  fonts: {newYork?: string};
  brand: {'01-body'?: string; '02-tick'?: string};
};

export type PromoProps = {lang: Lang; manifest: Manifest | null};

/** 等 New York 字体加载完再出帧，免得前几帧用了后备字体。 */
function useFonts(manifest: Manifest | null) {
  const [handle] = useState(() => delayRender('加载字体'));
  useEffect(() => {
    const src = manifest?.fonts.newYork;
    if (!src) {
      continueRender(handle);
      return;
    }
    const face = new FontFace('NY', `url(${staticFile(src)})`, {weight: '300 900'});
    face.load()
      .then((f) => {
        document.fonts.add(f);
        return document.fonts.ready;
      })
      .then(() => continueRender(handle))
      .catch(() => continueRender(handle));
  }, [handle, manifest]);
}

const clamp01 = (v: number) => Math.max(0, Math.min(1, v));

const ClipView: React.FC<{seg: ClipSegment; lang: Lang; manifest: Manifest | null}> = ({seg, lang, manifest}) => {
  const media = manifest?.langs[lang];
  const video = media?.videos[seg.scene];
  let content: PhoneContent;
  let events: TimelineEvent[];
  if (video) {
    // 入点以闪屏为 0 点，换成视频内秒数
    const inSeconds = video.syncVideo + pick(seg.in, lang);
    const rate = seg.rate === undefined ? 1 : pick(seg.rate, lang);
    content = {type: 'video', src: video.src, inSeconds, rate};
    events = video.events.map((e) => ({...e, time: (e.time - inSeconds) / rate}));
  } else {
    content = {type: 'image', src: (media?.placeholders[seg.placeholder] ?? Object.values(media?.placeholders ?? {})[0])?.src ?? ''};
    events = DEMO_EVENTS[seg.scene] ?? [];
  }
  const {pulses, sounds} = expandEvents(events);
  const inSegment = (t: number) => t >= 0 && t <= seg.duration;
  const strokes = toStrokes(events).filter((s) => s.start <= seg.duration && (s.end ?? Infinity) >= -0.3);
  return (
    <>
      <PhoneStage content={content} zoom={seg.zoom ? pick(seg.zoom, lang) : undefined} pulses={pulses.filter((p) => inSegment(p.time))} strokes={strokes} />
      {seg.caption && (
        <Caption title={seg.caption.title[lang]} sub={seg.caption.sub?.[lang]} lang={lang} enterAt={seg.captionContinues ? -1 : 0} />
      )}
      <Sounds cues={sounds.filter((c) => inSegment(c.time))} segmentFrames={sec(seg.duration)} />
    </>
  );
};

/** 手机右上角的币种贴纸，每切一张弹一下。 */
const CurrencyChip: React.FC<{label: string; lang: Lang; since: number}> = ({label, lang, since}) => {
  const t = useCurrentFrame() / FPS - since;
  const k = clamp01(t / 0.12);
  const back = 1 + 2.2 * Math.pow(k - 1, 3) + 1.2 * Math.pow(k - 1, 2);
  const [symbol, ...rest] = lang === 'zh' ? label.split(' ') : [label];
  const right = WIDTH - (PHONE.cx + ((SCREEN.w + BEZEL * 2) / 2) * PHONE.scale) - 26;
  const top = PHONE.cy - ((SCREEN.h + BEZEL * 2) / 2) * PHONE.scale + 70;
  return (
    <div style={{position: 'absolute', right, top, transform: `rotate(-4deg) scale(${0.86 + 0.14 * back})`, transformOrigin: 'right center',
      display: 'flex', alignItems: 'baseline', gap: 14, padding: '20px 36px 22px', borderRadius: 40, background: C.surface,
      boxShadow: '0 26px 44px -22px rgba(60,40,20,.5), 0 0 0 1px rgba(23,24,26,.05)'}}>
      <span style={{fontFamily: serif('en'), fontWeight: 700, fontSize: 64, color: lang === 'zh' ? C.red : C.ink, letterSpacing: '.01em'}}>{symbol}</span>
      {rest.length > 0 && <span style={{fontFamily: FONT.sans, fontWeight: 600, fontSize: 40, color: C.ink}}>{rest.join(' ')}</span>}
    </div>
  );
};

/** 录屏和截图的比例（1320 × 2868）；比例不同的图（iPhone Duo 内屏）不套手机框。 */
const PHONE_RATIO = SCREEN.w / SCREEN.h;

/** 比例不是手机竖屏的静帧：按原比例放成圆角卡片，放在手机原来的位置。 */
const ImageCard: React.FC<{asset: ImageAsset}> = ({asset}) => {
  const maxW = 980, maxH = 1340;
  const k = Math.min(maxW / asset.width, maxH / asset.height);
  const w = asset.width * k, h = asset.height * k;
  return (
    <div style={{position: 'absolute', left: PHONE.cx - w / 2, top: PHONE.cy - h / 2, width: w, height: h, borderRadius: 44, overflow: 'hidden',
      background: C.surface, boxShadow: '0 46px 70px -26px rgba(60,40,20,.45), 0 18px 28px -14px rgba(60,40,20,.35), 0 0 0 1px rgba(23,24,26,.06)'}}>
      <Img src={staticFile(asset.src)} style={{width: w, height: h, display: 'block'}} />
    </div>
  );
};

const StillsView: React.FC<{seg: StillsSegment; lang: Lang; manifest: Manifest | null}> = ({seg, lang, manifest}) => {
  const t = useCurrentFrame() / FPS;
  const itemDuration = seg.duration / seg.items.length;
  const index = Math.min(seg.items.length - 1, Math.floor(t / itemDuration));
  const item = seg.items[index];
  const media = manifest?.langs[lang];
  const asset = media?.images[item.image] ?? media?.placeholders[item.fallback];
  const isPhone = !asset || Math.abs(asset.width / asset.height - PHONE_RATIO) < 0.02;
  return (
    <>
      {isPhone ? <PhoneStage content={{type: 'image', src: asset?.src ?? ''}} /> : <ImageCard asset={asset} />}
      {seg.labelStyle === 'currency' ? (
        <>
          {seg.caption && <Caption title={seg.caption.title[lang]} sub={seg.caption.sub?.[lang]} lang={lang} />}
          <CurrencyChip key={index} label={item.label[lang]} lang={lang} since={index * itemDuration} />
        </>
      ) : (
        <Caption key={index} title={item.label[lang]} lang={lang} enterAt={index * itemDuration} />
      )}
    </>
  );
};

/** 开场落到哪一帧：landsOn 那一段的录屏入点（定格），没有录屏时用它的占位静帧。 */
function introScreen(seg: IntroSegment, lang: Lang, manifest: Manifest | null): IntroScreen {
  const target = SEGMENTS.find((s): s is ClipSegment => s.kind === 'clip' && s.id === seg.landsOn);
  const media = manifest?.langs[lang];
  const video = target ? media?.videos[target.scene] : undefined;
  if (target && video) return {type: 'video', src: video.src, inSeconds: video.syncVideo + pick(target.in, lang)};
  const still = (target && media?.placeholders[target.placeholder]) ?? Object.values(media?.placeholders ?? {})[0];
  return {type: 'image', src: still?.src ?? ''};
}

const SegmentView: React.FC<{seg: Segment; lang: Lang; manifest: Manifest | null}> = ({seg, lang, manifest}) => {
  const brand = {body: manifest?.brand['01-body'], tick: manifest?.brand['02-tick']};
  switch (seg.kind) {
    case 'intro':
      return <Intro title={seg.title[lang]} name={BRAND[lang]} lang={lang} brand={brand} screen={introScreen(seg, lang, manifest)} duration={seg.duration} />;
    case 'clip':
      return <ClipView seg={seg} lang={lang} manifest={manifest} />;
    case 'stills':
      return <StillsView seg={seg} lang={lang} manifest={manifest} />;
    case 'title':
      return <TitleCard title={seg.title[lang]} name={BRAND[lang]} lang={lang} brand={brand} />;
    case 'end':
      return <EndCard name={BRAND[lang]} download={seg.download[lang]} regions={seg.regions[lang]} lang={lang} brand={brand} />;
  }
};

export const Promo: React.FC<PromoProps> = ({lang, manifest}) => {
  useFonts(manifest);
  return (
    <AbsoluteFill style={{fontFamily: FONT.sans}}>
      <Paper />
      {SEGMENTS.map((seg) => (
        <Sequence key={seg.id} name={seg.id} from={sec(seg.start)} durationInFrames={sec(seg.duration)}>
          <SegmentView seg={seg} lang={lang} manifest={manifest} />
        </Sequence>
      ))}
      {OVERLAYS.map((o, i) => (
        <Sequence key={`overlay-${i}`} name={`overlay-${o.kind}`} from={sec(o.start)} durationInFrames={sec(o.duration)}>
          <SoundOn text={o.text[lang]} />
        </Sequence>
      ))}
    </AbsoluteFill>
  );
};
