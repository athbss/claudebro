import { useEffect, useState } from "react"
import { motion } from "motion/react"
import { ArrowLeft, Download, Command } from "lucide-react"
import { Button } from "@/components/ui/button"
import { Logo } from "./Logo"
import { AnimatedPanel } from "./AnimatedPanel"
import { DOWNLOAD_URL, fetchLatestVersion } from "@/lib/api"

const ease = [0.16, 1, 0.3, 1] as const

export function Hero() {
  const [version, setVersion] = useState<string | null>(null)
  const [ready, setReady] = useState(false)

  useEffect(() => {
    fetchLatestVersion().then((v) => {
      setVersion(v)
      setReady(true)
    })
  }, [])

  return (
    <header className="relative overflow-hidden">
      {/* Soft animated brand orbs behind the fold. */}
      <motion.div
        aria-hidden
        className="pointer-events-none absolute -top-32 end-[-10%] h-[32rem] w-[32rem] rounded-full bg-brew-turquoise/20 blur-[110px]"
        animate={{ y: [0, 24, 0], opacity: [0.6, 0.9, 0.6] }}
        transition={{ duration: 12, repeat: Infinity, ease: "easeInOut" }}
      />
      <motion.div
        aria-hidden
        className="pointer-events-none absolute top-40 start-[-12%] h-[26rem] w-[26rem] rounded-full bg-brew-light/40 blur-[100px]"
        animate={{ y: [0, -20, 0] }}
        transition={{ duration: 14, repeat: Infinity, ease: "easeInOut" }}
      />

      <div className="container relative grid items-center gap-12 pb-16 pt-20 md:grid-cols-2 md:pb-24 md:pt-24">
        {/* Copy */}
        <div className="text-center md:text-start">
          <motion.div
            initial={{ opacity: 0, y: 16 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.6, ease }}
            className="inline-flex items-center gap-2 rounded-full border border-brew-turquoise/30 bg-brew-turquoise/10 px-3.5 py-1.5 text-xs font-medium text-brew-teal"
          >
            <Logo className="h-4 w-4 rounded-md" />
            בטא · macOS 14+
          </motion.div>

          <motion.h1
            initial={{ opacity: 0, y: 20 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.7, ease, delay: 0.08 }}
            className="mt-6 text-balance text-4xl font-extrabold leading-[1.1] md:text-6xl"
          >
            קלוד קוד, בחלון צף,
            <br />
            <span className="text-brew-teal">בעברית.</span>
          </motion.h1>

          <motion.p
            initial={{ opacity: 0, y: 20 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.7, ease, delay: 0.16 }}
            className="mx-auto mt-5 max-w-lg text-balance text-base leading-relaxed text-muted-foreground md:mx-0 md:text-lg"
          >
            נשמע כמו קולד ברו — וזה בדיוק הרעיון. פאנל שיחה שקוף שמריץ את Claude
            Code דרך החשבון שלך, עם המנוי, הסקילים וה-MCP שכבר יש לך.
          </motion.p>

          <motion.div
            initial={{ opacity: 0, y: 20 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.7, ease, delay: 0.24 }}
            className="mt-8 flex flex-wrap items-center justify-center gap-3 md:justify-start"
          >
            <Button
              asChild
              size="lg"
              className="h-12 rounded-xl bg-primary px-7 text-base font-bold text-primary-foreground shadow-lg shadow-primary/20 transition-transform hover:-translate-y-0.5 hover:bg-primary/90"
            >
              <a href={ready && !version ? undefined : DOWNLOAD_URL} aria-disabled={ready && !version}>
                <Download className="me-1 h-5 w-5" />
                הורדה ל-macOS
              </a>
            </Button>
            <Button
              asChild
              variant="ghost"
              size="lg"
              className="h-12 rounded-xl px-5 text-base text-foreground hover:bg-black/5"
            >
              <a href="#features">
                מה זה עושה
                <ArrowLeft className="ms-1 h-4 w-4" />
              </a>
            </Button>
          </motion.div>

          <motion.p
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            transition={{ duration: 0.6, delay: 0.36 }}
            className="mt-4 flex items-center justify-center gap-1.5 text-xs text-muted-foreground md:justify-start"
          >
            <Command className="h-3.5 w-3.5" />
            {version ? `גרסה ${version}` : ready ? "בקרוב" : "טוען…"} · פתיחה עם קיצור מקלדת אחד
          </motion.p>
        </div>

        {/* Live demo */}
        <motion.div
          initial={{ opacity: 0, y: 30, scale: 0.97 }}
          animate={{ opacity: 1, y: 0, scale: 1 }}
          transition={{ duration: 0.9, ease, delay: 0.2 }}
        >
          <AnimatedPanel />
        </motion.div>
      </div>
    </header>
  )
}
