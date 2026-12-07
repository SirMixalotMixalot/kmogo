import React from "react";
import {
  AbsoluteFill,
  Easing,
  Img,
  interpolate,
  OffthreadVideo,
  random,
  Sequence,
  staticFile,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import { Caption, fill, Flash, GlowBackdrop, Part, Phone, RouteBackdrop, usePop, usePulse } from "./components";
import { ColdBackground, Drop, EndCard } from "./scenes";
import { C, fontFamily } from "./theme";
import { FPS, useTimeline } from "./timeline";

const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;

// ---------------------------------------------------------------------------
// The demo: one continuous recording of the real app, driven by a UI test on an
// iPhone 15 Pro Max simulator (430×932 pt) and normalised to 1080×2340 at 30 fps.
// Every time below is seconds on that clip's clock; tap times were measured from
// the frames where each control reacts.

const DEMO = staticFile("clips/demo.mp4");

/** A stretch of the recording played over `beats` beats (speed follows). */
type Segment = { src: [number, number]; beats: number };

const SEGMENTS: Segment[] = [
  { src: [20.31, 25.16], beats: 4 }, // 3K, then 5K, two beats apart
  { src: [25.16, 29.45], beats: 2 }, // scroll down, tap the goal field
  { src: [29.45, 37.9], beats: 5 }, // type the goal
  { src: [37.9, 42.4], beats: 5 }, // scroll, tap Start; the run screen lands on the song's drop
  { src: [42.4, 53.74], beats: 6 }, // running
  { src: [53.74, 57.19], beats: 4 }, // paused
  { src: [57.19, 75.95], beats: 6 }, // fast-forward to the finish
  { src: [75.95, 80.74], beats: 4 }, // Run complete!, then tap Done on the goal
  { src: [80.74, 85.5], beats: 4 }, // scroll to the run card
  { src: [85.5, 94.94], beats: 6 }, // Map, Route, Share
  { src: [94.94, 97.0], beats: 2 }, // share sheet
];

/** Taps in points (x, y) at recording time t. */
const TAPS = [
  { t: 20.92, x: 156, y: 736 }, // 3K
  { t: 23.35, x: 252, y: 736 }, // 5K
  { t: 29.29, x: 215, y: 418 }, // goal field
  { t: 42.22, x: 215, y: 470 }, // Start run
  { t: 53.74, x: 120, y: 855 }, // Pause
  { t: 57.19, x: 120, y: 855 }, // Resume
  { t: 80.74, x: 78, y: 429 }, // Done (goal reflection)
  { t: 87.69, x: 215, y: 538 }, // Map style
  { t: 91.32, x: 82, y: 655 }, // Route style
  { t: 94.94, x: 112, y: 717 }, // Share PNG
];

/** Scroll drags in points. */
const DRAGS = [
  { t0: 25.76, t1: 27.2, x: 215, y0: 760, y1: 420 },
  { t0: 38.81, t1: 40.1, x: 215, y0: 300, y1: 120 },
  { t0: 83.09, t1: 84.6, x: 215, y0: 760, y1: 300 },
];

/**
 * The simulator can't use Screen Time, so the app-blocking card prints a
 * "Simulator demo · no apps are actually blocked" line that a phone never shows.
 * These background-coloured patches (points, recording seconds) cover it while it
 * sits still on screen.
 */
const SIMULATOR_NOTES = [
  { t0: 26.9, t1: 30.65, y0: 600, y1: 643 },
  { t0: 39.55, t1: 42.4, y0: 335, y1: 378.5 },
];

/** Step captions, in beats from the start of the demo. */
const CAPTIONS: { from: number; to: number; parts: Part[]; size?: number }[] = [
  { from: 0, to: 4, parts: [{ text: "pick a distance.", beat: 0 }, { text: "30 min = a 5K.", beat: 2, accent: true }] },
  { from: 4, to: 11, parts: [{ text: "set a goal.", beat: 0, accent: true }] },
  { from: 11, to: 16, parts: [{ text: "hit start.", beat: 0 }, { text: "phone down.", beat: 2, accent: true }] },
  { from: 16, to: 22, parts: [{ text: "you study.", beat: 0 }, { text: "your runner runs.", beat: 2, accent: true }] },
  { from: 22, to: 26, parts: [{ text: "need a break?", beat: 0 }, { text: "pause it.", beat: 1, accent: true }] },
  { from: 26, to: 32, parts: [{ text: "30 min of focus", beat: 0 }, { text: "= 5 km.", beat: 2, accent: true }] },
  {
    from: 32,
    to: 40,
    parts: [{ text: "run complete.", beat: 0 }, { text: "did you hit your goal?", beat: 2, accent: true }],
    size: 84,
  },
  { from: 40, to: 48, parts: [{ text: "get a run card.", beat: 0 }, { text: "post it.", beat: 4, accent: true }] },
];

/** The run screen appears on this beat of the demo (the song's drop). */
const RUN_BEAT = 16;

/** Camera: zoom `s` centred on point (x, y), keyed in beats. Neutral is the whole phone. */
type Cam = { b: number; s: number; x: number; y: number };
const N = { s: 1, x: 215, y: 466 };
const CAMERA: Cam[] = [
  { b: 0, ...N },
  { b: 0.6, s: 1.28, x: 215, y: 700 }, // distance chips
  { b: 3.4, s: 1.28, x: 215, y: 700 },
  { b: 4.2, ...N },
  { b: 5.4, ...N },
  { b: 6.2, s: 1.6, x: 215, y: 430 }, // typing the goal
  { b: 10.6, s: 1.6, x: 215, y: 430 },
  { b: 11.5, ...N },
  { b: 13.6, ...N },
  { b: 15, s: 1.25, x: 215, y: 470 }, // Start run
  { b: 16, s: 1.25, x: 215, y: 470 },
  { b: 16.6, ...N },
  { b: 21.8, s: 1.04, x: 215, y: 466 },
  { b: 22.6, s: 1.32, x: 215, y: 780 }, // paused panel
  { b: 25.4, s: 1.32, x: 215, y: 780 },
  { b: 26.3, ...N },
  { b: 32.4, ...N },
  { b: 33.4, s: 1.45, x: 215, y: 340 }, // goal reflection
  { b: 38.6, s: 1.45, x: 215, y: 340 },
  { b: 39.6, ...N },
  { b: 48, ...N },
];

// Phone layout
const PHONE_W = 620;
const PHONE_T = 480;
const BEZEL = PHONE_W * 0.032;
const SCREEN_W = PHONE_W - BEZEL * 2;
/** Points → on-screen pixels inside the phone. */
const K = SCREEN_W / 430;
/** Where the camera's focus point sits on screen. */
const ANCHOR = { x: 540, y: PHONE_T + BEZEL + 466 * K };

const useDemoClock = () => {
  const { beats } = useTimeline();
  let cum = 0;
  const segs = SEGMENTS.map((s) => {
    const f0 = beats(cum);
    cum += s.beats;
    const f1 = beats(cum);
    return { ...s, f0, f1, rate: ((s.src[1] - s.src[0]) * FPS) / (f1 - f0) };
  });
  /** Recording time → frame from the start of the demo. */
  const frameAt = (t: number) => {
    const s = segs.find((g) => t >= g.src[0] && t <= g.src[1]) ?? segs[segs.length - 1];
    return Math.round(s.f0 + ((t - s.src[0]) / (s.src[1] - s.src[0])) * (s.f1 - s.f0));
  };
  return { segs, frameAt };
};

const ease = Easing.inOut(Easing.cubic);

const useCamera = () => {
  const frame = useCurrentFrame();
  const { beats } = useTimeline();
  const keys = CAMERA.map((k) => ({ ...k, f: beats(k.b) }));
  let i = keys.findIndex((k) => k.f > frame);
  if (i <= 0) i = i === 0 ? 1 : keys.length - 1;
  const a = keys[i - 1];
  const b = keys[i];
  const p = b.f === a.f ? 1 : ease(Math.min(1, Math.max(0, (frame - a.f) / (b.f - a.f))));
  return { s: a.s + (b.s - a.s) * p, x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p };
};

/** A touch: a dot that lands, rings out, and lifts. */
const Touch: React.FC<{ x: number; y: number }> = ({ x, y }) => {
  const frame = useCurrentFrame();
  const rings = [0, 6].map((offset) => {
    const t = interpolate(frame - offset, [0, 20], [0, 1], clamp);
    return (
      <div
        key={offset}
        style={{
          position: "absolute",
          left: x - 55,
          top: y - 55,
          width: 110,
          height: 110,
          borderRadius: 999,
          border: `7px solid ${C.orange}`,
          opacity: frame < offset ? 0 : 1 - t,
          transform: `scale(${0.3 + t * 1.15})`,
        }}
      />
    );
  });
  const dot = interpolate(frame, [0, 3, 9, 16], [0, 1, 1, 0], clamp);
  return (
    <>
      {rings}
      <div
        style={{
          position: "absolute",
          left: x - 24,
          top: y - 24,
          width: 48,
          height: 48,
          borderRadius: 999,
          background: "rgba(255,255,255,0.92)",
          border: "3px solid rgba(0,0,0,0.12)",
          boxShadow: "0 4px 18px rgba(0,0,0,0.35)",
          opacity: dot,
          transform: `scale(${0.6 + 0.4 * dot})`,
        }}
      />
    </>
  );
};

/** A finger dragging from (x, y0) to (x, y1) over the sequence. */
const Swipe: React.FC<{ x: number; y0: number; y1: number }> = ({ x, y0, y1 }) => {
  const frame = useCurrentFrame();
  const { durationInFrames } = useVideoConfig();
  const p = interpolate(frame, [0, durationInFrames], [0, 1], clamp);
  const opacity = interpolate(frame, [0, 3, durationInFrames - 3, durationInFrames], [0, 1, 1, 0], clamp);
  const y = y0 + (y1 - y0) * ease(p);
  return (
    <div
      style={{
        position: "absolute",
        left: x - 24,
        top: y - 24,
        width: 48,
        height: 48,
        borderRadius: 999,
        background: "rgba(255,255,255,0.92)",
        border: "3px solid rgba(0,0,0,0.12)",
        boxShadow: `0 ${(y0 - y) * 0.15}px 24px rgba(255,107,44,0.5)`,
        opacity,
      }}
    />
  );
};

export const DemoScene: React.FC = () => {
  const frame = useCurrentFrame();
  const { beats } = useTimeline();
  const { segs, frameAt } = useDemoClock();
  const cam = useCamera();
  const pulse = usePulse();
  const enter = usePop(0, { damping: 16, stiffness: 140, mass: 0.8 });
  // Local phone coordinates of the focus point; the camera puts it on ANCHOR.
  const fx = PHONE_W / 2 + (cam.x - 215) * K;
  const fy = BEZEL + cam.y * K;
  const s = cam.s * (1 + pulse * 0.008);
  const sinceDrop = frame - beats(RUN_BEAT);
  const shake = sinceDrop >= 0 ? interpolate(sinceDrop, [0, 14], [26, 0], clamp) : 0;
  const tx = ANCHOR.x - fx * s + (random(`dx-${frame}`) - 0.5) * 2 * shake;
  const ty = ANCHOR.y - fy * s + (1 - enter) * 1300 + (random(`dy-${frame}`) - 0.5) * 2 * shake;
  return (
    <AbsoluteFill>
      <GlowBackdrop y={58} />
      <RouteBackdrop seed={14} />
      <div
        style={{
          position: "absolute",
          left: 0,
          top: 0,
          transformOrigin: "0 0",
          transform: `translate(${tx}px, ${ty}px) scale(${s})`,
        }}
      >
        <Phone width={PHONE_W}>
          {segs.map((g, i) => (
            <Sequence key={i} from={g.f0} durationInFrames={g.f1 - g.f0} layout="none">
              <OffthreadVideo
                src={DEMO}
                trimBefore={Math.round(g.src[0] * FPS)}
                playbackRate={g.rate}
                muted
                style={{ ...fill, position: "absolute", inset: 0 }}
              />
            </Sequence>
          ))}
          {SIMULATOR_NOTES.map((n, i) => {
            const f0 = frameAt(n.t0);
            return (
              <Sequence key={`n${i}`} from={f0} durationInFrames={frameAt(n.t1) - f0} layout="none">
                <div
                  style={{
                    position: "absolute",
                    left: 4 * K,
                    width: 422 * K,
                    top: n.y0 * K,
                    height: (n.y1 - n.y0) * K,
                    background: "#FCFCFC",
                  }}
                />
              </Sequence>
            );
          })}
          {TAPS.map((t, i) => (
            <Sequence key={`t${i}`} from={frameAt(t.t)} durationInFrames={28} layout="none">
              <Touch x={t.x * K} y={t.y * K} />
            </Sequence>
          ))}
          {DRAGS.map((d, i) => {
            const f0 = frameAt(d.t0);
            return (
              <Sequence key={`d${i}`} from={f0} durationInFrames={Math.max(6, frameAt(d.t1) - f0)} layout="none">
                <Swipe x={d.x * K} y0={d.y0 * K} y1={d.y1 * K} />
              </Sequence>
            );
          })}
        </Phone>
      </div>
      {/* Keep captions readable when the camera pushes the phone up. */}
      <AbsoluteFill
        style={{
          background: `linear-gradient(180deg, ${C.night} 0%, ${C.night} 17%, rgba(13,15,23,0.75) 21%, rgba(13,15,23,0) 25.5%), linear-gradient(0deg, rgba(13,15,23,0.9) 0%, rgba(13,15,23,0.6) 4%, rgba(13,15,23,0) 9%)`,
        }}
      />
      {CAPTIONS.map((c, i) => (
        <Sequence key={`c${i}`} from={beats(c.from)} durationInFrames={beats(c.to) - beats(c.from)} layout="none">
          <Caption parts={c.parts} size={c.size ?? 92} top={150} />
        </Sequence>
      ))}
      <div
        style={{
          position: "absolute",
          bottom: 44,
          width: "100%",
          textAlign: "center",
          fontFamily,
          fontWeight: 800,
          fontSize: 30,
          letterSpacing: 2,
          textTransform: "uppercase",
          color: "rgba(255,255,255,0.6)",
          textShadow: "0 2px 12px rgba(0,0,0,0.8)",
          opacity: interpolate(frame, [beats(1), beats(2)], [0, 1], clamp),
        }}
      >
        real app · sped up
      </div>
      {/* The song's drop lands as the run starts; the summary gets a softer hit. */}
      <Sequence from={beats(RUN_BEAT)} durationInFrames={12} layout="none">
        <Flash frames={10} color="rgba(255,255,255,0.65)" />
      </Sequence>
      <Sequence from={beats(32)} durationInFrames={8} layout="none">
        <Flash frames={7} color="rgba(255,255,255,0.3)" />
      </Sequence>
    </AbsoluteFill>
  );
};

// ---------------------------------------------------------------------------
// App Store reveal: the live listing (cropped to the header and screenshots).

const HEADER = { src: staticFile("appstore/header.png"), w: 1180, h: 262, open: { x: 360, y: 226 } };
const STRIP = { src: staticFile("appstore/strip.png"), w: 2400, h: 990 };

export const AppStoreScene: React.FC = () => {
  const frame = useCurrentFrame();
  const { durationInFrames } = useVideoConfig();
  const { beats } = useTimeline();
  const pulse = usePulse();
  const head = usePop(0, { damping: 14, stiffness: 170 });
  const strip = usePop(beats(1), { damping: 17, stiffness: 120 });
  const headW = 960;
  const hk = headW / HEADER.w;
  const stripH = 960;
  const stripW = (STRIP.w * stripH) / STRIP.h;
  const pan = interpolate(frame, [beats(2), durationInFrames], [60, 1080 - 60 - stripW], {
    ...clamp,
    easing: Easing.inOut(Easing.quad),
  });
  return (
    <AbsoluteFill>
      <GlowBackdrop y={40} strength={1.4} />
      <RouteBackdrop seed={15} />
      <Caption
        top={150}
        size={104}
        parts={[
          { text: "out now", beat: 0 },
          { text: "on the App Store.", beat: 1, accent: true },
        ]}
      />
      {/* Listing header */}
      <div
        style={{
          position: "absolute",
          left: (1080 - headW) / 2,
          top: 470,
          width: headW,
          height: HEADER.h * hk,
          borderRadius: 36,
          overflow: "hidden",
          boxShadow: "0 40px 100px rgba(0,0,0,0.55), 0 0 0 2px rgba(255,255,255,0.06)",
          opacity: interpolate(head, [0, 0.2], [0, 1], clamp),
          transform: `translateY(${(1 - head) * 120}px) scale(${(0.9 + 0.1 * head) * (1 + pulse * 0.01)})`,
          background: "#262626",
        }}
      >
        <Img src={HEADER.src} style={{ width: headW, height: HEADER.h * hk, display: "block" }} />
        <Sequence from={beats(6)} durationInFrames={28} layout="none">
          <Touch x={HEADER.open.x * hk} y={HEADER.open.y * hk} />
        </Sequence>
      </div>
      {/* Screenshot strip, panning across */}
      <div
        style={{
          position: "absolute",
          left: 0,
          top: 780,
          width: 1080,
          height: stripH,
          overflow: "hidden",
          opacity: interpolate(strip, [0, 0.2], [0, 1], clamp),
          transform: `translateX(${(1 - strip) * 900}px)`,
        }}
      >
        <Img src={STRIP.src} style={{ position: "absolute", left: pan, top: 0, width: stripW, height: stripH, borderRadius: 30 }} />
      </div>
      <Flash frames={9} color="rgba(255,255,255,0.55)" />
    </AbsoluteFill>
  );
};

// ---------------------------------------------------------------------------
// Bookends

/**
 * The intro runs from the top of the song: the first line rides the two pickup beats,
 * then three quick lines fill bars 0–1 and the last beat rushes into the drop on bar 2.
 * `at` is the line's start in beats from bar 0 (negative = pickup).
 */
const COLD_LINES: { at: number; parts: Part[] }[] = [
  { at: -2, parts: [{ text: "how does", beat: 0 }, { text: "Roam work?", beat: 1, accent: true }] },
  {
    at: 0,
    parts: [
      { text: "let's go", beat: 0 },
      { text: "through it", beat: 1 },
      { text: "together!", beat: 2, accent: true },
    ],
  },
  { at: 3, parts: [{ text: "but first,", beat: 0 }, { text: "big news…", beat: 1, accent: true }] },
  { at: 5, parts: [{ text: "we're", beat: 0 }, { text: "live.", beat: 1, accent: true }] },
];
const COLD_END = 8; // bar 2, where the drop scene starts

/** Starts at video frame 0, so beat positions are absolute frames. */
export const DemoColdOpen: React.FC = () => {
  const frame = useCurrentFrame();
  const { beatFrame } = useTimeline();
  const at = (beat: number) => beatFrame(0, beat);
  const rush = interpolate(frame, [at(COLD_END - 1), at(COLD_END)], [0, 1], clamp);
  return (
    <AbsoluteFill style={{ background: C.night }}>
      <ColdBackground rush={rush} />
      <GlowBackdrop base={false} y={50} strength={interpolate(frame, [at(3), at(COLD_END)], [0.3, 1.1], clamp)} />
      {COLD_LINES.map((line, i) => {
        const from = Math.max(0, at(line.at));
        const to = i + 1 < COLD_LINES.length ? at(COLD_LINES[i + 1].at) : at(COLD_END);
        const last = i === COLD_LINES.length - 1;
        return (
          <Sequence key={i} from={from} durationInFrames={to - from} layout="none">
            <AbsoluteFill
              style={{
                justifyContent: "center",
                transform: last ? `scale(${1 + rush * 0.6})` : undefined,
                filter: last ? `blur(${rush * 14}px)` : undefined,
                opacity: last ? 1 - rush * 0.7 : 1,
              }}
            >
              <Caption parts={line.parts} top={line.parts.length > 2 ? 660 : 740} size={140} />
            </AbsoluteFill>
          </Sequence>
        );
      })}
    </AbsoluteFill>
  );
};

export const LiveDrop: React.FC = () => (
  <Drop
    tagline={[
      { text: "out now", beat: 0 },
      { text: "on the App Store.", beat: 2, accent: true },
    ]}
  />
);

export const LiveEndCard: React.FC = () => <EndCard pill="Out now on the App Store" />;
