import React, { useMemo } from "react";
import { AbsoluteFill, Audio, interpolate, Sequence, staticFile, useCurrentFrame } from "remotion";
import { AbsFrame, Look, LookContext, Vignette } from "./components";
import { C, fontFamily } from "./theme";
import { Analysis, makeTimeline, TimelineContext } from "./timeline";

/** Bars are video bars; a negative start reaches back into the lead-in before bar 0. */
export type EditEntry = { bars: [number, number]; Scene: React.FC; name: string };

/** One video: a song, where in it to cut, a look, and scenes laid out in bars. */
export type Cut = {
  /** File in public/. */
  song: string;
  analysis: Analysis;
  /** Song bar the video's bar 0 sits on. */
  firstSongBar: number;
  totalBars: number;
  /** Seconds to shift the beat grid so the drop flash lands on the measured transient. */
  gridNudge?: number;
  /** Song time (s) the video starts at when it should begin before bar 0 (0 = the top of the song). */
  audioFrom?: number;
  look: Look;
  edit: EditEntry[];
};

const timelineFor = (cut: Cut) => makeTimeline(cut.analysis, cut.firstSongBar, cut.totalBars, cut.gridNudge, cut.audioFrom);

export const cutDuration = (cut: Cut) => timelineFor(cut).duration;

export const LaunchVideo: React.FC<{ cut: Cut }> = ({ cut }) => {
  const frame = useCurrentFrame();
  const timeline = useMemo(() => timelineFor(cut), [cut]);
  const fadeStart = timeline.beatFrame(cut.totalBars - 1); // fade over the last bar
  // Fade in only when starting mid-song; from the top, keep the first hit.
  const volume = (f: number) =>
    timeline.AUDIO_TRIM > 0
      ? interpolate(f, [0, 6, fadeStart, timeline.duration], [0, 1, 1, 0], { extrapolateRight: "clamp" })
      : interpolate(f, [fadeStart, timeline.duration], [1, 0], { extrapolateLeft: "clamp", extrapolateRight: "clamp" });
  return (
    <TimelineContext.Provider value={timeline}>
      <LookContext.Provider value={cut.look}>
        <AbsFrame.Provider value={frame}>
          <AbsoluteFill style={{ background: C.night, fontFamily }}>
            <Audio src={staticFile(cut.song)} trimBefore={timeline.AUDIO_TRIM} volume={volume} />
            {cut.edit.map(({ bars: [a, b], Scene, name }) => {
              const from = Math.max(0, timeline.barFrame(a));
              return (
                <Sequence key={name} name={name} from={from} durationInFrames={timeline.barFrame(b) - from}>
                  <Scene />
                </Sequence>
              );
            })}
            <Vignette />
          </AbsoluteFill>
        </AbsFrame.Provider>
      </LookContext.Provider>
    </TimelineContext.Provider>
  );
};
