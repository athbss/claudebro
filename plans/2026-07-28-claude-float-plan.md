# ClaudeFloat — תכנית (2026-07-28)

## מטרה
אפליקציית macOS נייטיב שמריצה את Claude Code דרך החשבון/מנוי הקיים של המשתמש,
בממשק שיחתי צף מעל כל האפליקציות, עם נוטיפיקציות נייטיב.

## החלטות
- **סטאק:** SwiftUI + AppKit, SwiftPM (אין Xcode במכונה — בונים עם `swift build` ואורזים `.app` ידנית + חתימת ad-hoc).
- **Runtime:** ה-CLI המותקן `claude` (1.0.85) במצב
  `-p --input-format stream-json --output-format stream-json --verbose`.
  משתמש באימות הקיים → אין צורך ב-API key. כל ה-skills/MCP/settings של המשתמש נטענים כרגיל.
- **המשכיות שיחה:** תופסים `session_id` מאירוע ה-init; אם התהליך נסגר, ההודעה הבאה
  מרימה תהליך חדש עם `--resume <id>` → השיחה נמשכת בלי אובדן הקשר.
- **הרחבה עתידית (codex/gemini):** פרוטוקול `AgentBackend` — ClaudeBackend הוא המימוש הראשון.

## MVP (נבחר ע"י המשתמש)
1. חלון צף (NSPanel, floating level, joins all spaces) + שיחה עם streaming
2. בחירת פרויקט/תיקייה (cwd) + החלפה בין סשנים
3. נוטיפיקציות נייטיב (מהבקשה המקורית — כשהסוכן מסיים והפאנל לא בפוקוס)

## ארכיטקטורה
```
main.swift          NSApplication accessory + StatusItem + hotkey ⌥Space
FloatingPanel.swift NSPanel שמארח את ה-SwiftUI
ChatView.swift      UI: בועות, קלט, בורר תיקייה, אינדיקטור כלים
ClaudeSession.swift Process + NDJSON parsing (stream-json), ניהול session_id
Models.swift        אירועי stream-json → ChatItem
Notifications.swift UNUserNotificationCenter
build.sh            swift build → .app bundle → codesign -s -
```

## מחוץ ל-MVP (שלב ב')
- דיאלוג אישורי כלים (permission prompts) בפאנל
- מספר סשנים במקביל / טאבים
- codex + gemini backends
- הגדרות: מודל, permission-mode, hotkey מותאם
