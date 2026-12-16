import { useEffect, useRef, useState } from "react"
import { AnimatePresence, motion } from "motion/react"
import { Cpu, FolderGit2, Gauge, Terminal, FileText, Sparkles } from "lucide-react"

/// A self-playing recreation of the floating panel: a user asks, a tool runs,
/// the assistant types back — then it loops. This is the hero's living demo.

type Step =
  | { kind: "user"; text: string }
  | { kind: "tool"; icon: "read" | "grep" | "bash"; name: string; detail: string }
  | { kind: "assistant"; text: string }

const SCRIPT: Step[] = [
  { kind: "user", text: "תסתכל על @Composer.swift — יש שם דליפת זיכרון?" },
  { kind: "tool", icon: "read", name: "Read", detail: "Composer.swift" },
  { kind: "tool", icon: "grep", name: "Grep", detail: "weak self" },
  {
    kind: "assistant",
    text: "מצאתי מקום אחד שדורש תשומת לב: readabilityHandler צריך איפוס ל-nil ב-terminate(). השאר תקין.",
  },
  { kind: "user", text: "תקן ותריץ build" },
  { kind: "tool", icon: "bash", name: "Bash", detail: "swift build -c release" },
  { kind: "assistant", text: "תוקן ונבנה בהצלחה ✓ Build complete (3.4s)" },
]

const toolIcon = { read: FileText, grep: Sparkles, bash: Terminal }

export function AnimatedPanel() {
  const [visible, setVisible] = useState(0)
  const [typed, setTyped] = useState("")
  const scrollRef = useRef<HTMLDivElement>(null)

  // Sequences the script: assistant messages type out char-by-char; others
  // appear as a whole, then advance. Loops forever.
  useEffect(() => {
    const step = SCRIPT[visible % SCRIPT.length]
    let cancelled = false

    async function run() {
      if (step.kind === "assistant") {
        setTyped("")
        for (let i = 1; i <= step.text.length; i++) {
          if (cancelled) return
          setTyped(step.text.slice(0, i))
          await wait(18)
        }
        await wait(1400)
      } else {
        await wait(step.kind === "tool" ? 850 : 1500)
      }
      if (cancelled) return
      // Reset the conversation after the last step.
      setVisible((v) => (v + 1) % (SCRIPT.length + 1))
    }
    run()
    return () => {
      cancelled = true
    }
  }, [visible])

  useEffect(() => {
    scrollRef.current?.scrollTo({ top: scrollRef.current.scrollHeight, behavior: "smooth" })
  }, [visible, typed])

  // Always keep at least the opening message on screen, so the loop reset never
  // flashes an empty panel.
  const shown = SCRIPT.slice(0, Math.max(1, visible))

  return (
    <div className="glass-strong rounded-[26px] p-3">
      <div ref={scrollRef} className="max-h-[360px] space-y-2.5 overflow-hidden p-2">
        <AnimatePresence mode="popLayout">
          {shown.map((step, i) => {
            const isLast = i === shown.length - 1
            const text =
              step.kind === "assistant" && isLast ? typed : step.kind !== "tool" ? step.text : ""
            return (
              <motion.div
                key={`${visible}-${i}`}
                layout
                initial={{ opacity: 0, y: 10, scale: 0.98 }}
                animate={{ opacity: 1, y: 0, scale: 1 }}
                exit={{ opacity: 0 }}
                transition={{ type: "spring", stiffness: 380, damping: 30 }}
              >
                {step.kind === "user" && <UserBubble>{text}</UserBubble>}
                {step.kind === "assistant" && (
                  <AssistantBubble typing={isLast && typed.length < step.text.length}>
                    {text}
                  </AssistantBubble>
                )}
                {step.kind === "tool" && <ToolChip step={step} />}
              </motion.div>
            )
          })}
        </AnimatePresence>
      </div>

      <div className="mt-2 flex flex-wrap items-center gap-1.5 rounded-2xl bg-black/[0.035] px-3 py-2 text-[11px] text-muted-foreground">
        <StatusChip icon={<FolderGit2 className="h-3 w-3" />}>claude-bro</StatusChip>
        <StatusChip icon={<Cpu className="h-3 w-3" />}>opus-4-8</StatusChip>
        <StatusChip icon={<Gauge className="h-3 w-3" />}>medium</StatusChip>
        <span className="ms-auto flex items-center gap-1.5">
          <span className="relative flex h-1.5 w-1.5">
            <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-brew-teal opacity-60" />
            <span className="relative h-1.5 w-1.5 rounded-full bg-brew-teal" />
          </span>
          מחובר
        </span>
      </div>
    </div>
  )
}

function UserBubble({ children }: { children: React.ReactNode }) {
  return (
    <div className="flex justify-start">
      <div className="max-w-[82%] rounded-2xl bg-black/[0.05] px-3.5 py-2.5 text-sm leading-relaxed">
        {children}
      </div>
    </div>
  )
}

function AssistantBubble({ children, typing }: { children: React.ReactNode; typing: boolean }) {
  return (
    <div className="flex justify-end">
      <div className="flex max-w-[82%] items-start gap-2 rounded-2xl bg-white px-3.5 py-2.5 text-sm leading-relaxed shadow-sm ring-1 ring-black/[0.04]">
        <span className="mt-0.5 flex h-4 w-4 shrink-0 items-center justify-center rounded-full bg-brew-green text-[8px] text-brew-turquoise">
          ☕
        </span>
        <span>
          {children}
          {typing && <span className="ms-0.5 inline-block h-3.5 w-0.5 animate-pulse bg-brew-teal align-middle" />}
        </span>
      </div>
    </div>
  )
}

function ToolChip({ step }: { step: Extract<Step, { kind: "tool" }> }) {
  const Icon = toolIcon[step.icon]
  return (
    <div className="flex items-center gap-2 px-2 text-xs text-muted-foreground">
      <span className="text-brew-teal">
        <Icon className="h-3.5 w-3.5" />
      </span>
      <span className="font-semibold text-foreground/80">{step.name}</span>
      <span dir="ltr" className="font-mono">
        {step.detail}
      </span>
    </div>
  )
}

function StatusChip({ icon, children }: { icon: React.ReactNode; children: React.ReactNode }) {
  return (
    <span className="inline-flex items-center gap-1 rounded-full bg-black/[0.05] px-2 py-1">
      {icon}
      {children}
    </span>
  )
}

function wait(ms: number) {
  return new Promise((r) => setTimeout(r, ms))
}
