import { Hero } from "./components/Hero"
import { Marquee } from "./components/Marquee"
import { Stats } from "./components/Stats"
import { Showcase } from "./components/Showcase"
import { SignupForms } from "./components/SignupForms"
import { Logo } from "./components/Logo"
import { FadeIn } from "./components/motion"

export default function App() {
  return (
    <div className="min-h-screen">
      <Hero />

      <FadeIn className="container">
        <p className="text-center text-xs font-medium uppercase tracking-widest text-muted-foreground">
          כל מה שכבר מוגדר אצלך — עובד ביום הראשון
        </p>
      </FadeIn>
      <Marquee />

      <Showcase />
      <Stats />
      <SignupForms />

      <footer className="border-t border-black/5">
        <div className="container flex flex-col items-center gap-3 py-10 text-center text-sm text-muted-foreground">
          <Logo className="h-9 w-9" />
          <p>
            Built by{" "}
            <a href="https://amit-trabelsi.co.il" className="font-medium text-brew-teal hover:underline">
              Amit Trabelsi Digital
            </a>{" "}
            · עוצב יחד עם Claude
          </p>
          <p className="text-xs text-muted-foreground/70">
            <span dir="ltr">Claude Bro</span> אינו מוצר רשמי של Anthropic
          </p>
        </div>
      </footer>
    </div>
  )
}
