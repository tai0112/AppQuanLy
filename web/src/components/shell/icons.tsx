import type { SVGProps } from "react";

/** Icon nét đồng bộ (stroke 1.8, 24×24). Trang trí → aria-hidden; nghĩa nằm ở nhãn chữ đi kèm. */
function Svg({ children, className = "size-5", ...rest }: SVGProps<SVGSVGElement>) {
  return (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" aria-hidden className={className} {...rest}>
      {children}
    </svg>
  );
}

type P = SVGProps<SVGSVGElement>;

/** Bộ icon nét của mẫu V4 (LinTin_Web_V4_Preview.html, stroke 1.85, 24×24). */
export const V4_PATHS = {
  home: "M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z",
  list: "M3 7h17l-4-4M21 17H4l4 4",
  chart: "M4 20V9m6 11V4m6 16v-7m5 7H2",
  bank: "M3 9h18L12 3 3 9zm2 3v6m5-6v6m4-6v6m5-6v6M2 21h20",
  wallet: "M20 8H5a2 2 0 0 1 0-4l13-2v6M3 6v13q0 2 2 2h15V8m1 5h-6v4h6z",
  cat: "M3 4h8l10 10-7 7L3 10zM7 7h.2",
  target: "M20 9a9 9 0 1 1-5-5M16 11a4 4 0 1 1-3-3m-1 4 8-8m-3 3V3l3-2v3h3l-2 3z",
  people: "M13 8a4 4 0 1 1-8 0 4 4 0 1 1 8 0M2 21v-2q0-5 7-5t7 5v2m1-17q6 4 0 8m2 3q4 1 3 6",
  paint: "M12 2C5 2 2 7 2 12s5 10 10 10c5 0-1-7 4-7s6-1 6-5-4-8-10-8M7 10h.3m4-4h.3M16 8h.3M7 15h.3",
  menu: "M3 5h18M3 12h18M3 19h18",
  left: "M15 5l-7 7 7 7",
  right: "M9 5l7 7-7 7",
  arrow: "M4 12h16m-6-6 6 6-6 6",
  plus: "M12 4v16M4 12h16",
  close: "M5 5l14 14M19 5 5 19",
  moon: "M20 15A9 9 0 0 1 9 3a9 9 0 1 0 11 12z",
  sun: "M17 12a5 5 0 1 1-10 0 5 5 0 1 1 10 0M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1 1m12 12 1 1M5 19l1-1M18 6l1-1",
  eye: "M2 12Q12-3 22 12 12 27 2 12M15 12a3 3 0 1 0-6 0 3 3 0 1 0 6 0",
  off: "M2 2l20 20M4 8l-2 4q6 8 13 6M9 6q7-2 13 6l-3 3",
  up: "M5 19 19 5M6 5h13v13",
  down: "M19 5 5 19M18 19H5V6",
  food: "M4 3v7m3-7v7m3-7v7H4M7 10v11M19 21V3q-6 3-5 11h5",
  house: "M3 11l9-8 9 8v10H3zM9 21v-8h6v8",
  car: "M3 16v-5l3-6h12l3 6v5H3M3 11h18M6 16v3m12-3v3M7 13h1m8 0h1",
  bag: "M4 8h16l1 13H3L4 8M9 10V6a3 3 0 0 1 6 0v4",
  coffee: "M3 8h14v6a6 6 0 0 1-6 6H9a6 6 0 0 1-6-6zM17 9h2q6 3-2 6M7 2v2m5-2v2",
  photo: "M3 4h18v16H3zM3 17l6-6 4 4 3-3 5 5M15 8h.1",
  clock: "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M12 7v5l4 2",
  save: "M5 4h14v4H5zM6 8q-5 5-2 12h16q3-7-2-12M9 14h6",
  search: "M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0M15 15l6 6",
  calendar: "M3 5h18v16H3zM3 10h18M8 2v6M16 2v6M8 14h2m4 0h2M8 17h2",
  download: "M12 3v12m-5-5 5 5 5-5M4 16v5h16v-5",
  panel: "M3 4h18v16H3zM9 4v16",
  card: "M2 5h20v14H2zM2 10h20M6 15h3",
  check: "M4 12l5 5 11-11",
  swap: "M7 7h13l-4-4M17 17H4l4 4",
  lock: "M6 11h12v10H6zM8 11V7a4 4 0 0 1 8 0v4",
} as const;
export type V4IconName = keyof typeof V4_PATHS;

/** Icon V4 theo tên. size mặc định 19 px như mẫu; className ghi đè kích thước khi cần. */
export function Icon({ name, size = 19, className, ...rest }: { name: V4IconName; size?: number } & Omit<SVGProps<SVGSVGElement>, "name">) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.85} strokeLinecap="round" strokeLinejoin="round" aria-hidden className={className} {...rest}>
      <path d={V4_PATHS[name]} />
    </svg>
  );
}
export const IconHome = (p: P) => <Icon {...p} name="home" />;
export const IconChart = (p: P) => <Icon {...p} name="chart" />;
export const IconList = (p: P) => <Icon {...p} name="list" />;
export const IconWallet = (p: P) => <Icon {...p} name="wallet" />;
export const IconTag = (p: P) => <Icon {...p} name="cat" />;
export const IconClock = (p: P) => <Icon {...p} name="clock" />;
export const IconUsers = (p: P) => <Icon {...p} name="people" />;
export const IconCoins = (p: P) => (
  <Svg {...p}>
    <ellipse cx="9" cy="6" rx="6" ry="2.5" />
    <path d="M3 6v5c0 1.4 2.7 2.5 6 2.5s6-1.1 6-2.5V6" />
    <path d="M9 13.5V18c0 1.4 2.7 2.5 6 2.5s6-1.1 6-2.5v-5c0-1.4-2.7-2.5-6-2.5" />
  </Svg>
);
export const IconKey = (p: P) => (
  <Svg {...p}>
    <circle cx="8" cy="15" r="4" />
    <path d="m11 12 9-9M17 6l3 3M14 9l2 2" />
  </Svg>
);
export const IconGrid = (p: P) => (
  <Svg {...p}>
    <rect x="3" y="3" width="7" height="7" rx="1.5" />
    <rect x="14" y="3" width="7" height="7" rx="1.5" />
    <rect x="3" y="14" width="7" height="7" rx="1.5" />
    <rect x="14" y="14" width="7" height="7" rx="1.5" />
  </Svg>
);
export const IconLog = (p: P) => (
  <Svg {...p}>
    <path d="M6 3h9l4 4v14H6z" />
    <path d="M15 3v4h4M9 12h7M9 16h7" />
  </Svg>
);
export const IconShield = (p: P) => (
  <Svg {...p}>
    <path d="M12 3 4 6v6c0 4.5 3.4 8 8 9 4.6-1 8-4.5 8-9V6z" />
    <path d="m9 12 2 2 4-4" />
  </Svg>
);
export const IconSpark = (p: P) => (
  <Svg {...p}>
    <path d="M12 3c.5 4 2 5.5 6 6-4 .5-5.5 2-6 6-.5-4-2-5.5-6-6 4-.5 5.5-2 6-6Z" />
    <path d="M19 15c.2 1.8.9 2.5 2.5 2.7-1.6.2-2.3.9-2.5 2.6-.2-1.7-.9-2.4-2.5-2.6 1.6-.2 2.3-.9 2.5-2.7Z" />
  </Svg>
);
export const IconImage = (p: P) => <Icon {...p} name="photo" />;
export const IconMenu = (p: P) => <Icon {...p} name="menu" />;
export const IconCollapse = (p: P) => <Icon {...p} name="panel" />;
export const IconLogout = (p: P) => (
  <Svg {...p}>
    <path d="M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3M10 16l-4-4 4-4M6 12h10" />
  </Svg>
);
export const IconSwap = (p: P) => (
  <Svg {...p}>
    <path d="M7 4 3 8l4 4M3 8h14M17 20l4-4-4-4M21 16H7" />
  </Svg>
);
export const IconPalette = (p: P) => <Icon {...p} name="paint" />;
export const IconEye = (p: P) => <Icon {...p} name="eye" />;
export const IconEyeOff = (p: P) => <Icon {...p} name="off" />;
export const IconPlus = (p: P) => <Icon {...p} name="plus" />;
export const IconSun = (p: P) => <Icon {...p} name="sun" />;
export const IconMoon = (p: P) => <Icon {...p} name="moon" />;
export const IconMonitor = (p: P) => <Icon {...p} name="panel" />;
export const IconCheck = (p: P) => <Icon {...p} name="check" />;

export const IconSearch = (p: P) => <Icon {...p} name="search" />;
export const IconDownload = (p: P) => <Icon {...p} name="download" />;
export const IconTarget = (p: P) => <Icon {...p} name="target" />;
export const IconSave = (p: P) => <Icon {...p} name="save" />;
export const IconLeft = (p: P) => <Icon {...p} name="left" />;
export const IconRight = (p: P) => <Icon {...p} name="right" />;
export const IconArrow = (p: P) => <Icon {...p} name="arrow" />;
export const IconClose = (p: P) => <Icon {...p} name="close" />;

export const NAV_ICONS = {
  home: IconHome,
  target: IconTarget,
  save: IconSave,
  chart: IconChart,
  list: IconList,
  wallet: IconWallet,
  tag: IconTag,
  clock: IconClock,
  users: IconUsers,
  coins: IconCoins,
  key: IconKey,
  grid: IconGrid,
  log: IconLog,
  shield: IconShield,
  spark: IconSpark,
} as const;
export type NavIconName = keyof typeof NAV_ICONS;
