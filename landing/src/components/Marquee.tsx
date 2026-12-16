import { motion } from "motion/react"

/// An infinite, seamless scrolling row of the things Claude Bro runs — the
/// social-proof / "integrates with" strip.
const ITEMS = [
  "@ קבצים",
  "/ סקילים",
  "MCP servers",
  "opus-4-8",
  "sub-agents",
  "Bash",
  "Git",
  "תמונות",
  "נוטיפיקציות",
  "סנכרון בין מחשבים",
  "היסטוריה מלאה",
  "הרשאות כלים",
]

export function Marquee() {
  const row = [...ITEMS, ...ITEMS]
  return (
    <div className="relative overflow-hidden py-4">
      <div className="pointer-events-none absolute inset-y-0 start-0 z-10 w-24 bg-gradient-to-r from-background to-transparent" />
      <div className="pointer-events-none absolute inset-y-0 end-0 z-10 w-24 bg-gradient-to-l from-background to-transparent" />
      <motion.div
        className="flex w-max gap-3"
        animate={{ x: ["0%", "-50%"] }}
        transition={{ duration: 28, ease: "linear", repeat: Infinity }}
      >
        {row.map((item, i) => (
          <span
            key={i}
            className="whitespace-nowrap rounded-full border border-border bg-card/60 px-4 py-2 text-sm text-muted-foreground shadow-sm"
          >
            {item}
          </span>
        ))}
      </motion.div>
    </div>
  )
}
