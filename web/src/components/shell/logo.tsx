export function Logo() {
  return (
    <svg width="38" height="38" viewBox="0 0 38 38" aria-hidden className="shrink-0">
      <defs>
        <linearGradient id="logo-bg" x2="1" y2="1">
          <stop stopColor="#a68bff" />
          <stop offset="1" stopColor="#7449ea" />
        </linearGradient>
      </defs>
      <rect width="38" height="38" rx="13" fill="url(#logo-bg)" />
      <path d="M11 9v18h16" stroke="white" strokeWidth="5" strokeLinejoin="round" strokeLinecap="round" fill="none" />
      <path d="M18 18l4-5 4 4 5-7" stroke="#ffcf9f" strokeWidth="3" fill="none" strokeLinecap="round" />
    </svg>
  );
}
