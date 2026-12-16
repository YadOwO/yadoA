import React from 'react';
import {Composition, staticFile} from 'remotion';
import type {CalculateMetadataFunction} from 'remotion';
import {FPS, HEIGHT, WIDTH, sec} from './theme';
import {TOTAL_SECONDS} from './timeline';
import {Promo} from './Promo';
import type {Manifest, PromoProps} from './Promo';

/** 渲染前读一次素材清单（tools/prepare.mjs 生成），当作参数传给合成。 */
const loadManifest: CalculateMetadataFunction<PromoProps> = async ({props}) => {
  const res = await fetch(staticFile('clips/manifest.json'));
  if (!res.ok) throw new Error('没有 public/clips/manifest.json：先运行 npm run prepare-media');
  const manifest = (await res.json()) as Manifest;
  return {props: {...props, manifest}};
};

export const Root: React.FC = () => (
  <>
    <Composition
      id="PromoZh"
      component={Promo}
      durationInFrames={sec(TOTAL_SECONDS)}
      fps={FPS}
      width={WIDTH}
      height={HEIGHT}
      defaultProps={{lang: 'zh', manifest: null} satisfies PromoProps}
      calculateMetadata={loadManifest}
    />
    <Composition
      id="PromoEn"
      component={Promo}
      durationInFrames={sec(TOTAL_SECONDS)}
      fps={FPS}
      width={WIDTH}
      height={HEIGHT}
      defaultProps={{lang: 'en', manifest: null} satisfies PromoProps}
      calculateMetadata={loadManifest}
    />
  </>
);
