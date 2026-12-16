import React from 'react';
import {Img, staticFile, useCurrentFrame} from 'remotion';
import {C, FONT, FPS, HEIGHT, WIDTH} from '../theme';
import type {Lang} from '../timeline';
import {RedRule, serif} from './Text';

const clamp01 = (v: number) => Math.max(0, Math.min(1, v));
const easeOut = (k: number) => 1 - Math.pow(1 - clamp01(k), 3);

export type BrandAssets = {body?: string; tick?: string};

/** App 图标：和 AppIcon.icon 一样，暖白渐变底 + 墨色 A + 红色对勾两层。 */
export const AppIcon: React.FC<{size: number; brand: BrandAssets}> = ({size, brand}) => (
  <div style={{width: size, height: size, borderRadius: size * 0.2237, position: 'relative', overflow: 'hidden',
    background: 'linear-gradient(135deg, #FAF7F0 0%, #E7E0D1 100%)',
    boxShadow: `0 ${size * 0.12}px ${size * 0.2}px -${size * 0.08}px rgba(60,40,20,.4), inset 0 0 0 1px rgba(23,24,26,.06)`}}>
    {brand.body && <Img src={staticFile(brand.body)} style={{position: 'absolute', inset: 0, width: size, height: size}} />}
    {brand.tick && <Img src={staticFile(brand.tick)} style={{position: 'absolute', inset: 0, width: size, height: size}} />}
  </div>
);

/** 标题页：图标 + 名字，下面一句大标题。 */
export const TitleCard: React.FC<{title: string; name: string; lang: Lang; brand: BrandAssets}> = ({title, name, lang, brand}) => {
  const t = useCurrentFrame() / FPS;
  const a = easeOut(t / 0.35);
  const b = easeOut((t - 0.15) / 0.4);
  return (
    <div style={{position: 'absolute', left: 0, top: 0, width: WIDTH, height: HEIGHT, display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center'}}>
      <div style={{display: 'flex', alignItems: 'center', gap: 22, opacity: a, transform: `translateY(${(1 - a) * 16}px)`}}>
        <AppIcon size={96} brand={brand} />
        <div style={{fontFamily: serif(lang), fontWeight: 600, fontSize: 54, letterSpacing: lang === 'zh' ? '.06em' : 0, color: C.ink}}>{name}</div>
      </div>
      <div style={{marginTop: 80, opacity: b, transform: `translateY(${(1 - b) * 22}px)`, textAlign: 'center',
        fontFamily: serif(lang), fontWeight: lang === 'zh' ? 700 : 600, fontSize: lang === 'zh' ? 104 : 92, lineHeight: 1.1,
        letterSpacing: lang === 'zh' ? '.01em' : '-.015em', color: C.ink, padding: '0 60px'}}>
        {title}
      </div>
      <RedRule width={150} delay={0.45} seed={7} style={{marginTop: 38}} />
      <div style={{height: 120}} />
    </div>
  );
};

/** 结尾：图标、名字、App Store 下载、上架地区。 */
export const EndCard: React.FC<{name: string; download: string; regions: string; lang: Lang; brand: BrandAssets}> = ({name, download, regions, lang, brand}) => {
  const t = useCurrentFrame() / FPS;
  const k = (d: number) => easeOut((t - d) / 0.4);
  return (
    <div style={{position: 'absolute', left: 0, top: 0, width: WIDTH, height: HEIGHT, display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center'}}>
      <div style={{opacity: k(0), transform: `scale(${0.9 + 0.1 * k(0)})`}}>
        <AppIcon size={240} brand={brand} />
      </div>
      <div style={{marginTop: 54, opacity: k(0.12), fontFamily: serif(lang), fontWeight: 600, fontSize: 76, letterSpacing: lang === 'zh' ? '.06em' : 0, color: C.ink}}>{name}</div>
      <div style={{marginTop: 56, opacity: k(0.3), transform: `translateY(${(1 - k(0.3)) * 14}px)`, display: 'flex', alignItems: 'center', gap: 18,
        height: 104, padding: '0 54px 0 40px', borderRadius: 52, background: C.ink, color: '#fff', fontFamily: FONT.sans, fontWeight: 600, fontSize: 42}}>
        <svg width={44} height={44} viewBox="0 0 24 24" fill="none" stroke="#fff" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round">
          <path d="M12 4v11M7 10.5l5 5 5-5M5 20h14" />
        </svg>
        {download}
      </div>
      <div style={{marginTop: 64, opacity: k(0.5), maxWidth: 880, textAlign: 'center', fontFamily: FONT.sans, fontWeight: 500, fontSize: 30, lineHeight: 1.6, color: C.pencil, textWrap: 'balance'} as React.CSSProperties}>
        {regions}
      </div>
      <div style={{height: 80}} />
    </div>
  );
};
