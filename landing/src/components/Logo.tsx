import { cn } from "@/lib/utils"

/// The cold-brew glass mark, matching the app icon. Inline SVG so it inherits
/// currentColor and scales crisply.
export function Logo({ className }: { className?: string }) {
  return (
    <span
      className={cn(
        "inline-flex items-center justify-center rounded-2xl bg-brew-green shadow-lg",
        className,
      )}
    >
      <svg viewBox="0 0 512 512" className="h-[62%] w-[62%]" aria-hidden="true">
        <path
          d="M166 128 h180 a10 10 0 0 1 10 10.6 l-17 268 a26 26 0 0 1 -26 24.4 h-114 a26 26 0 0 1 -26 -24.4 l-17 -268 a10 10 0 0 1 10 -10.6 z"
          fill="#D0EDEB"
          fillOpacity="0.14"
          stroke="#D0EDEB"
          strokeWidth="10"
          strokeLinejoin="round"
        />
        <path
          d="M175 232 h162 l-11.5 174 a16 16 0 0 1 -16 15 h-107 a16 16 0 0 1 -16 -15 z"
          fill="#64C3BE"
        />
        <rect x="296" y="76" width="26" height="196" rx="13" transform="rotate(14 309 174)" fill="#D0EDEB" />
        <path
          d="M212 415 l18 -14 -18 -14"
          stroke="#002D23"
          strokeWidth="12"
          strokeLinecap="round"
          strokeLinejoin="round"
          fill="none"
        />
        <line x1="248" y1="415" x2="286" y2="415" stroke="#002D23" strokeWidth="12" strokeLinecap="round" />
      </svg>
    </span>
  )
}
