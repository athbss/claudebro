import { useEffect, useRef, useState } from "react"
import { useInView } from "motion/react"
import { FadeIn } from "./motion"

const STATS = [
  { value: 171, suffix: "+", label: "סקילים וסוכנים נטענים" },
  { value: 1, suffix: "M", label: "טוקנים בחלון הקונטקסט" },
  { value: 100, suffix: "%", label: "מקומי — דרך החשבון שלך" },
  { value: 0, prefix: "", suffix: "₪", label: "בלי מפתח API" },
]

export function Stats() {
  return (
    <section className="container py-8">
      <FadeIn>
        <div className="glass grid grid-cols-2 gap-6 rounded-3xl px-8 py-10 md:grid-cols-4">
          {STATS.map((s) => (
            <Stat key={s.label} {...s} />
          ))}
        </div>
      </FadeIn>
    </section>
  )
}

function Stat({
  value,
  prefix = "",
  suffix = "",
  label,
}: {
  value: number
  prefix?: string
  suffix?: string
  label: string
}) {
  const ref = useRef(null)
  const inView = useInView(ref, { once: true, margin: "-40px" })
  const [n, setN] = useState(0)

  useEffect(() => {
    if (!inView) return
    const start = performance.now()
    let raf = 0
    const tick = (t: number) => {
      const p = Math.min(1, (t - start) / 900)
      setN(Math.round((1 - Math.pow(1 - p, 3)) * value))
      if (p < 1) raf = requestAnimationFrame(tick)
    }
    raf = requestAnimationFrame(tick)
    return () => cancelAnimationFrame(raf)
  }, [inView, value])

  return (
    <div ref={ref} className="text-center">
      <div className="font-heading text-3xl font-extrabold text-brew-green md:text-4xl">
        {prefix}
        {n}
        {suffix}
      </div>
      <div className="mt-1.5 text-sm text-muted-foreground">{label}</div>
    </div>
  )
}
