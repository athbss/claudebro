import { useState, type FormEvent } from "react"
import { Check, Loader2 } from "lucide-react"
import { Button } from "@/components/ui/button"
import { Input } from "@/components/ui/input"
import { Textarea } from "@/components/ui/textarea"
import { Label } from "@/components/ui/label"
import { FadeIn } from "./motion"
import { postJSON } from "@/lib/api"

type Status = "idle" | "sending" | "done"

export function SignupForms() {
  return (
    <section id="join" className="container py-16 md:py-24">
      <FadeIn className="mx-auto mb-10 max-w-xl text-center">
        <h2 className="text-3xl font-bold md:text-4xl">מוכן לנסות?</h2>
        <p className="mt-3 text-muted-foreground">הצטרף לבטא או ספר לנו מה חסר.</p>
      </FadeIn>
      <div className="grid gap-5 md:grid-cols-2">
        <FadeIn>
          <WaitlistCard />
        </FadeIn>
        <FadeIn delay={0.1}>
          <FeedbackCard />
        </FadeIn>
      </div>
    </section>
  )
}

function CardShell({
  title,
  subtitle,
  children,
}: {
  title: string
  subtitle: string
  children: React.ReactNode
}) {
  return (
    <div className="glass h-full rounded-3xl p-7">
      <h3 className="text-xl font-bold">{title}</h3>
      <p className="mt-1.5 text-sm text-muted-foreground">{subtitle}</p>
      <div className="mt-5">{children}</div>
    </div>
  )
}

function Success({ text }: { text: string }) {
  return (
    <div className="flex items-center gap-2 rounded-xl bg-brew-turquoise/18 px-4 py-3 text-sm text-brew-teal">
      <Check className="h-4 w-4" />
      {text}
    </div>
  )
}

function WaitlistCard() {
  const [status, setStatus] = useState<Status>("idle")

  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    setStatus("sending")
    const form = new FormData(e.currentTarget)
    const ok = await postJSON("/v1/public/waitlist", {
      name: form.get("name"),
      email: form.get("email"),
    })
    setStatus(ok ? "done" : "idle")
    if (!ok) alert("משהו השתבש — נסו שוב עוד רגע")
  }

  return (
    <CardShell title="הרשמה לבטא" subtitle="נשלח לינק הורדה כשמקומך ברשימה מגיע.">
      {status === "done" ? (
        <Success text="נרשמת! נהיה בקשר." />
      ) : (
        <form onSubmit={submit} className="space-y-3">
          <div className="space-y-1.5">
            <Label htmlFor="wl-name">שם</Label>
            <Input id="wl-name" name="name" autoComplete="name" className="bg-white" />
          </div>
          <div className="space-y-1.5">
            <Label htmlFor="wl-email">אימייל</Label>
            <Input id="wl-email" name="email" type="email" required autoComplete="email" className="bg-white" />
          </div>
          <Button
            type="submit"
            disabled={status === "sending"}
            className="w-full rounded-xl bg-primary font-bold text-primary-foreground hover:bg-primary/90"
          >
            {status === "sending" && <Loader2 className="me-1 h-4 w-4 animate-spin" />}
            שריינו לי מקום
          </Button>
        </form>
      )}
    </CardShell>
  )
}

function FeedbackCard() {
  const [status, setStatus] = useState<Status>("idle")

  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    setStatus("sending")
    const form = new FormData(e.currentTarget)
    const ok = await postJSON("/v1/public/feedback", {
      type: form.get("type"),
      message: form.get("message"),
      email: form.get("email"),
    })
    setStatus(ok ? "done" : "idle")
    if (!ok) alert("משהו השתבש — נסו שוב עוד רגע")
  }

  return (
    <CardShell title="באג? רעיון?" subtitle="ספרו לנו מה קרה או מה חסר.">
      {status === "done" ? (
        <Success text="התקבל, תודה." />
      ) : (
        <form onSubmit={submit} className="space-y-3">
          <div className="space-y-1.5">
            <Label htmlFor="fb-type">סוג הפנייה</Label>
            <select
              id="fb-type"
              name="type"
              className="h-9 w-full rounded-md border border-input bg-white px-3 text-sm outline-none focus-visible:ring-2 focus-visible:ring-ring"
            >
              <option value="bug">דיווח על באג</option>
              <option value="feature">בקשת פיצ׳ר</option>
            </select>
          </div>
          <div className="space-y-1.5">
            <Label htmlFor="fb-message">מה קרה / מה חסר</Label>
            <Textarea id="fb-message" name="message" required rows={3} className="bg-white" />
          </div>
          <div className="space-y-1.5">
            <Label htmlFor="fb-email">אימייל (לא חובה)</Label>
            <Input id="fb-email" name="email" type="email" autoComplete="email" className="bg-white" />
          </div>
          <Button
            type="submit"
            disabled={status === "sending"}
            className="w-full rounded-xl bg-primary font-bold text-primary-foreground hover:bg-primary/90"
          >
            {status === "sending" && <Loader2 className="me-1 h-4 w-4 animate-spin" />}
            שליחה
          </Button>
        </form>
      )}
    </CardShell>
  )
}
