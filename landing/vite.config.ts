import path from "path"
import { defineConfig } from "vite"
import react from "@vitejs/plugin-react"

// Built to ../server/public/app so the sync server serves the SPA there while
// keeping the existing static assets (logo.svg) at the root.
export default defineConfig({
  plugins: [react()],
  resolve: {
    alias: { "@": path.resolve(__dirname, "./src") },
  },
  base: "/",
  build: {
    outDir: "../server/public",
    emptyOutDir: false,
  },
})
