import React from 'react';
import {AbsoluteFill, staticFile} from 'remotion';
import {C} from '../theme';

/** 纸色背景，颗粒是 tools/prepare.mjs 烘好的平铺图（和截图页的 SVG 噪点同色同密度）。 */
export const Paper: React.FC<{children?: React.ReactNode}> = ({children}) => (
  <AbsoluteFill style={{background: C.paper, color: C.ink}}>
    <AbsoluteFill style={{backgroundImage: `url(${staticFile('clips/grain.png')})`, backgroundSize: '320px 320px', opacity: 0.5, mixBlendMode: 'multiply'}} />
    {children}
  </AbsoluteFill>
);
