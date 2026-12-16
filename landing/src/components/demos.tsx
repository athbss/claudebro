import { useEffect, useRef, useState } from "react"
import { AnimatePresence, motion, useInView } from "motion/react"
import {
  Laptop,
  ArrowRightLeft,
  Sparkles,
  FileCode,
  FolderClosed,
  Command,
  Check,
} from "lucide-react"

const cardClass = "glass relative flex h-[280px] items-center justify-center overflow-hidden rounded-3xl p-6"

/// Sync: a session token hops from one machine to the other, on a loop.
export function SyncDemo() {
  const ref = useRef(null)
  const inView = useInView(ref, { once: false, margin: "-40px" })
  return (
    <div ref={ref} className={cardClass}>
      <div className="flex w-full items-center justify-between gap-4">
        <Machine label="MacBook" />
        <div className="relative flex-1">
          <div className="h-px w-full bg-gradient-to-l from-brew-turquoise/50 via-brew-turquoise/30 to-brew-turquoise/50" />
          {inView && (
            <motion.div
              className="absolute -top-3 start-0 flex items-center gap-1 rounded-full bg-brew-green px-2.5 py-1 text-[10px] font-medium text-brew-turquoise shadow-lg"
              initial={{ x: 0, opacity: 0 }}
              animate={{ x: ["0%", "0%", "620%", "620%", "0%"], opacity: [0, 1, 1, 1, 0] }}
              transition={{ duration: 3.4, times: [0, 0.1, 0.5, 0.7, 1], repeat: Infinity, ease: "easeInOut" }}
            >
              <ArrowRightLeft className="h-3 w-3" />
              שיחה
            </motion.div>
          )}
        </div>
        <Machine label="iMac" />
      </div>
    </div>
  )
}

function Machine({ label }: { label: string }) {
  return (
    <div className="flex flex-col items-center gap-2">
      <div className="flex h-14 w-14 items-center justify-center rounded-2xl bg-brew-green/8 text-brew-green">
        <Laptop className="h-6 w-6" />
      </div>
      <span className="text-xs text-muted-foreground">{label}</span>
    </div>
  )
}

/// Context meter: a ring animates to a target when scrolled into view.
export function ContextDemo() {
  const ref = useRef(null)
  const inView = useInView(ref, { once: true, margin: "-40px" })
  const target = 0.42
  const [pct, setPct] = useState(0)

  useEffect(() => {
    if (!inView) return
    const start = performance.now()
    let raf = 0
    const tick = (t: number) => {
      const p = Math.min(1, (t - start) / 1100)
      const eased = 1 - Math.pow(1 - p, 3)
      setPct(eased * target)
      if (p < 1) raf = requestAnimationFrame(tick)
    }
    raf = requestAnimationFrame(tick)
    return () => cancelAnimationFrame(raf)
  }, [inView])

  const r = 52
  const c = 2 * Math.PI * r
  return (
    <div ref={ref} className={cardClass}>
      <div className="relative flex flex-col items-center">
        <svg width="150" height="150" viewBox="0 0 150 150" className="-rotate-90">
          <circle cx="75" cy="75" r={r} fill="none" stroke="currentColor" strokeWidth="10" className="text-black/[0.06]" />
          <circle
            cx="75"
            cy="75"
            r={r}
            fill="none"
            stroke="#0E7C74"
            strokeWidth="10"
            strokeLinecap="round"
            strokeDasharray={c}
            strokeDashoffset={c * (1 - pct)}
          />
        </svg>
        <div className="absolute inset-0 flex flex-col items-center justify-center">
          <span className="font-heading text-3xl font-bold text-brew-green">{Math.round(pct * 100)}%</span>
          <span className="text-xs text-muted-foreground">קונטקסט</span>
        </div>
      </div>
    </div>
  )
}

/// Completions: types "/hebrew" then a menu of skills animates in.
export function CompletionDemo() {
  const ref = useRef(null)
  const inView = useInView(ref, { once: false, margin: "-40px" })
  const [typed, setTyped] = useState("")
  const [open, setOpen] = useState(false)
  const results = [
    { icon: Sparkles, label: "/hebrew-rtl-best-practices", tag: "skill" },
    { icon: Sparkles, label: "/hebrew-i18n", tag: "skill" },
    { icon: FileCode, label: "/review", tag: "command" },
  ]

  useEffect(() => {
    if (!inView) return
    let cancelled = false
    const full = "/hebrew"
    async function play() {
      while (!cancelled) {
        setOpen(false)
        setTyped("")
        await wait(500)
        for (let i = 1; i <= full.length; i++) {
          if (cancelled) return
          setTyped(full.slice(0, i))
          await wait(90)
        }
        setOpen(true)
        await wait(2400)
      }
    }
    play()
    return () => {
      cancelled = true
    }
  }, [inView])

  return (
    <div ref={ref} className={`${cardClass} flex-col !justify-end gap-0`}>
      <div className="w-full max-w-[280px]">
        <AnimatePresence>
          {open && (
            <motion.div
              className="mb-2 overflow-hidden rounded-2xl border border-border bg-card shadow-xl"
              initial={{ opacity: 0, y: 10, height: 0 }}
              animate={{ opacity: 1, y: 0, height: "auto" }}
              exit={{ opacity: 0, y: 10, height: 0 }}
              dir="ltr"
            >
              {results.map((r, i) => (
                <motion.div
                  key={r.label}
                  className={`flex items-center gap-2 px-3 py-2 text-xs ${i === 0 ? "bg-brew-turquoise/12" : ""}`}
                  initial={{ opacity: 0, x: -8 }}
                  animate={{ opacity: 1, x: 0 }}
                  transition={{ delay: 0.05 * i }}
                >
                  <r.icon className="h-3.5 w-3.5 text-brew-teal" />
                  <span className="font-medium text-foreground">{r.label}</span>
                  <span className="ms-auto text-muted-foreground">{r.tag}</span>
                </motion.div>
              ))}
            </motion.div>
          )}
        </AnimatePresence>
        <div className="flex items-center gap-2 rounded-xl border border-border bg-card px-3 py-2.5" dir="ltr">
          <Command className="h-4 w-4 text-muted-foreground" />
          <span className="font-mono text-sm text-foreground">
            {typed}
            <span className="ms-0.5 inline-block h-4 w-0.5 animate-pulse bg-brew-teal align-middle" />
          </span>
        </div>
      </div>
    </div>
  )
}

/// RTL: a single message mixing Hebrew + code, showing the bidi isolate keeps
/// the path intact — a small typed reveal.
export function RtlDemo() {
  const ref = useRef(null)
  const inView = useInView(ref, { once: true, margin: "-40px" })
  return (
    <div ref={ref} className={cardClass}>
      {inView && (
        <motion.div
          className="w-full max-w-[300px] space-y-3"
          initial="hidden"
          animate="show"
          variants={{ show: { transition: { staggerChildren: 0.15 } } }}
        >
          {[
            <>
              עדכן את <Code>@Sources/App.swift</Code> ותריץ
            </>,
            <>
              הפונקציה <Code>loadConfig()</Code> מחזירה <Code>nil</Code> כאן
            </>,
            <>
              הנתיב <Code>~/Library/CloudStorage</Code> נשמר שלם
            </>,
          ].map((line, i) => (
            <motion.div
              key={i}
              className="rounded-2xl bg-white px-4 py-3 text-sm leading-relaxed shadow-sm ring-1 ring-black/[0.04]"
              variants={{ hidden: { opacity: 0, y: 12 }, show: { opacity: 1, y: 0 } }}
            >
              {line}
            </motion.div>
          ))}
        </motion.div>
      )}
    </div>
  )
}

function Code({ children }: { children: React.ReactNode }) {
  return (
    <code dir="ltr" className="mx-0.5 rounded bg-brew-turquoise/15 px-1.5 py-0.5 font-mono text-[0.85em] text-brew-teal">
      {children}
    </code>
  )
}

export function FolderIcon() {
  return <FolderClosed className="h-4 w-4" />
}
export function CheckIcon() {
  return <Check className="h-4 w-4" />
}

function wait(ms: number) {
  return new Promise((r) => setTimeout(r, ms))
}
