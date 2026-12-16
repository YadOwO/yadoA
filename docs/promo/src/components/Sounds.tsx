import React from 'react';
import {Audio, Sequence, staticFile} from 'remotion';
import {FPS} from '../theme';
import type {SoundCue} from '../haptics';

/** 每个音效的默认播放上限（秒）；循环素材（笔尖、撕纸）按事件给的时长裁。 */
const DEFAULT_LENGTH = 1;
/** 音效整体音量，留给平台配乐。 */
export const SFX_GAIN = 1;

/** 按段内时间播放音效；超出这一段的部分被裁掉。 */
export const Sounds: React.FC<{cues: SoundCue[]; segmentFrames: number}> = ({cues, segmentFrames}) => (
  <>
    {cues.map((c, i) => {
      const from = Math.round(c.time * FPS);
      if (from < 0 || from >= segmentFrames) return null;
      const length = Math.max(1, Math.min(segmentFrames - from, Math.round((c.duration ?? DEFAULT_LENGTH) * FPS)));
      return (
        <Sequence key={i} from={from} durationInFrames={length} layout="none">
          <Audio src={staticFile(`sfx/${c.sfx}.wav`)} volume={(c.volume ?? 1) * SFX_GAIN} />
        </Sequence>
      );
    })}
  </>
);
