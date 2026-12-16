// The landing page is served by the sync server, so all endpoints are same-origin.
export async function postJSON(path: string, body: unknown): Promise<boolean> {
  try {
    const res = await fetch(path, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
    })
    return res.ok
  } catch {
    return false
  }
}

export async function fetchLatestVersion(): Promise<string | null> {
  try {
    const res = await fetch("/v1/public/app/latest")
    if (!res.ok) return null
    const data = (await res.json()) as { version?: string }
    return data.version ?? null
  } catch {
    return null
  }
}

export const DOWNLOAD_URL = "/v1/public/app/download"
