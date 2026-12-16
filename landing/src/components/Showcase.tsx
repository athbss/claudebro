import { type ReactNode } from "react"
import { FadeIn } from "./motion"
import { SyncDemo, ContextDemo, CompletionDemo, RtlDemo } from "./demos"

type Row = {
  eyebrow: string
  title: string
  body: string
  demo: ReactNode
}

const ROWS: Row[] = [
  {
    eyebrow: "עברית באמת",
    title: "RTL שלא נשבר באמצע קוד",
    body: "כל פסקה בכיוון הטבעי שלה, ונתיבים, קוד ו-URLs עטופים בבידוד דו-כיווני — כך שהם נשארים שלמים בתוך משפט עברי, ולא מתפרקים לרסיסים.",
    demo: <RtlDemo />,
  },
  {
    eyebrow: "סנכרון בין מחשבים",
    title: "התחל במחשב אחד, המשך בשני",
    body: "שיחות וקבצי פרויקט זורמים בין המכונות שלך דרך שרת מבודד או תיקייה מסונכרנת — עם שכתוב נתיבים אוטומטי כדי ש-resume פשוט יעבוד.",
    demo: <SyncDemo />,
  },
  {
    eyebrow: "השלמה חכמה",
    title: "@ לקבצים, / לסקילים שלך",
    body: "השלמה אוטומטית מאונדקסת של הפרויקט ושל הסקילים, הפקודות והסוכנים האמיתיים שמותקנים אצלך — נשלפים ישירות מ-Claude Code.",
    demo: <CompletionDemo />,
  },
  {
    eyebrow: "שליטה מלאה",
    title: "מודל, מאמץ וקונטקסט — בזמן אמת",
    body: "החלף מודל ורמת מאמץ תוך כדי שיחה בלי לאבד הקשר, וראה בדיוק כמה מחלון הקונטקסט מנוצל בכל רגע.",
    demo: <ContextDemo />,
  },
]

export function Showcase() {
  return (
    <section id="features" className="container space-y-20 py-20 md:space-y-28 md:py-28">
      <FadeIn className="mx-auto max-w-2xl text-center">
        <p className="text-sm font-semibold uppercase tracking-wider text-brew-teal">איך זה עובד</p>
        <h2 className="mt-3 text-balance text-3xl font-bold md:text-4xl">
          כל מה שחסר ל-Claude Code על שולחן העבודה
        </h2>
      </FadeIn>

      {ROWS.map((row, i) => (
        <ShowcaseRow key={row.title} row={row} flip={i % 2 === 1} />
      ))}
    </section>
  )
}

function ShowcaseRow({ row, flip }: { row: Row; flip: boolean }) {
  return (
    <div className="grid items-center gap-8 md:grid-cols-2 md:gap-14">
      <FadeIn className={flip ? "md:order-2" : ""}>
        <p className="text-sm font-semibold uppercase tracking-wider text-brew-teal">{row.eyebrow}</p>
        <h3 className="mt-2 text-2xl font-bold md:text-3xl">{row.title}</h3>
        <p className="mt-4 text-base leading-relaxed text-muted-foreground">{row.body}</p>
      </FadeIn>
      <FadeIn delay={0.1} className={flip ? "md:order-1" : ""}>
        {row.demo}
      </FadeIn>
    </div>
  )
}
