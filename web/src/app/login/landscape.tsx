import type { CSSProperties } from "react";

/** Decorative illustration. All colours follow the selected palette. */
export function Landscape() {
  return (
    <svg aria-hidden="true" viewBox="0 0 500 390" className="absolute inset-x-0 bottom-0 w-full">
      <defs>
        <radialGradient id="dawn" cx=".64" cy=".58" r=".58">
          <stop stopColor="#ffb78c" />
          <stop offset=".32" stopColor="var(--p-accent-dark)" stopOpacity=".9" />
          <stop offset="1" stopColor="var(--p-bar)" stopOpacity="0" />
        </radialGradient>
        <linearGradient id="lake" x2="0" y2="1">
          <stop stopColor="#ffe2be" />
          <stop offset="1" stopColor="var(--p-bar)" />
        </linearGradient>
        <path id="star" d="M0-8Q1-1 7 0Q1 1 0 8Q-1 1-7 0Q-1-1 0-8" />
      </defs>
      <path fill="url(#dawn)" d="M0 0h500v390H0z" />
      {[94, 135, 180].map((r) => (
        <circle key={r} cx="320" cy="226" r={r} fill="none" stroke="white" opacity=".18" />
      ))}
      <g fill="#ffedcd">
        <circle className="sunrise" cx="320" cy="226" r="64" />
        <use className="twinkle star-left" style={{ "--i": 0 } as CSSProperties} href="#star" x="220" y="82" />
        <use className="twinkle star-left" style={{ "--i": 2 } as CSSProperties} href="#star" x="87" y="148" />
        <use className="twinkle" style={{ "--i": 4 } as CSSProperties} href="#star" x="428" y="106" />
        <circle className="twinkle star-left" style={{ "--i": 1 } as CSSProperties} cx="138" cy="112" r="2" />
        <circle className="twinkle" style={{ "--i": 3 } as CSSProperties} cx="369" cy="72" r="2" />
        <circle className="twinkle star-left" style={{ "--i": 5 } as CSSProperties} cx="274" cy="127" r="1.5" />
      </g>
      <path fill="var(--p-accent-dark)" d="M0 180Q66 152 169 214T365 219T500 195V390H0Z" />
      <path fill="var(--p-bar)" d="M0 178C125 177 146 262 306 248S422 184 500 169V390H0Z" />
      <path fill="url(#lake)" d="M0 251H500V390H0Z" />
      <path fill="var(--p-accent)" d="M0 190Q80 200 151 236T250 264L134 284H0ZM500 210Q433 214 377 245L320 259L500 286Z" />
      <path fill="var(--p-nav)" d="M0 233C92 239 107 286 252 298C225 314 126 318 94 390H0ZM500 249C428 246 413 285 290 298C438 309 212 330 195 390H500Z" />
      <path className="ripple" stroke="#fff4df" strokeWidth="2" strokeLinecap="round" opacity=".8" d="M265 257h38m-17 7h31m-70 9h46m-10 8h20m-55 5h17" />
    </svg>
  );
}
