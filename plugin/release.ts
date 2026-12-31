// Which factory version there is to move to, what is new in it, and what the owner chose about it. Plain functions: the worker does
// the asking and telling. A plugin installed from a catalog is updated by Orca itself; one installed from Git is not announced
// there, so for that one the newest version tag is read with gh, once a day.
import * as fs from 'node:fs'
import * as path from 'node:path'
import { olderThan, run, type Env } from './core'

export type News = { version: string; summary: string; security?: boolean }
/** What to do about a new version: tell me (the default), update by itself when it touches nothing I changed, or nothing. */
export type Choice = 'tell' | 'auto' | 'off'
/** What was said about one repository's update. */
export type Notice = { version: string; toldAt: number; remindAt?: number; skipped?: boolean; again?: boolean }
export const DAY = 24 * 60 * 60_000

const json = (file: string): unknown => {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'))
  } catch {
    return null
  }
}

export function newsList(v: unknown): News[] {
  return (Array.isArray(v) ? v : [])
    .filter((n) => n && /^\d+\.\d+\.\d+$/.test(n.version) && typeof n.summary === 'string')
    .map((n) => ({ version: n.version, summary: n.summary.slice(0, 300), ...(n.security === true ? { security: true } : {}) }))
}
export const localNews = (env: Env) => newsList(json(path.join(env.src, 'news.json')))

/** Where this plugin was installed from, when that is a GitHub repository: Orca keeps it in plugins.lock.json, two folders up. */
export function gitSource(env: Env): { key: string; slug: string } | null {
  const key = path.basename(path.dirname(env.src))
  const lock = json(path.join(env.src, '..', '..', 'plugins.lock.json')) as { plugins?: Record<string, { source?: { kind?: string; url?: string } }> } | null
  const s = lock?.plugins?.[key]?.source
  const m = s?.kind === 'git' ? /github\.com[:/]([^/]+\/[^/]+?)(\.git)?\/?$/.exec(s.url ?? '') : null
  return m ? { key, slug: m[1] } : null
}

/** The newest version tag and its news.json. null when GitHub cannot be asked. */
export async function newestRelease(slug: string): Promise<{ version: string; news: News[] } | null> {
  const t = await run('gh', ['api', `repos/${slug}/tags?per_page=100`, '--jq', '.[].name'], undefined, 30_000)
  if (t.code) return null
  let best = ''
  for (const l of t.out.split('\n')) {
    const v = /^v(\d+\.\d+\.\d+)$/.exec(l.trim())?.[1]
    if (v && olderThan(best, v)) best = v
  }
  if (!best) return null
  const n = await run('gh', ['api', '-H', 'Accept: application/vnd.github.raw', `repos/${slug}/contents/news.json?ref=v${best}`], undefined, 30_000)
  let news: News[] = []
  try {
    news = n.code ? [] : newsList(JSON.parse(n.out))
  } catch {
    /* a release without news */
  }
  return { version: best, news }
}

/** The news between two versions, newest first. */
export const newsBetween = (news: News[], have: string, want: string) =>
  news.filter((n) => olderThan(have, n.version) && !olderThan(want, n.version)).sort((a, b) => (olderThan(a.version, b.version) ? 1 : -1))

/** Whether to say it now: once per version, again when asked to remind, and a security fix once more after three days. */
export function shouldTell(n: Notice | undefined, version: string, security: boolean, now: number): boolean {
  if (!n || n.version !== version) return true
  if (n.skipped) return false
  if (n.remindAt) return now >= n.remindAt
  return security && !n.again && now - n.toldAt >= 3 * DAY
}

/** An update or return that was cut off, or waits in a pull request (update.sh's journal). */
export function unfinished(state: string): { kind: string; version: string; step: string; at: number } | null {
  try {
    const file = path.join(state, 'update', 'journal')
    const t = fs.readFileSync(file, 'utf8')
    const f = (k: string) => new RegExp(`^${k} (.*)$`, 'm').exec(t)?.[1] ?? ''
    return { kind: f('kind'), version: f('version'), step: f('step'), at: fs.statSync(file).mtimeMs }
  } catch {
    return null
  }
}

/** The version an update can be taken back to: the newest backup of an update that runs now. null: nothing to take back. */
export function backTo(state: string, running: string | null): string | null {
  const dir = path.join(state, 'backups')
  let names: string[] = []
  try {
    names = fs.readdirSync(dir).sort().reverse()
  } catch {
    return null
  }
  for (const d of names) {
    let t = ''
    try {
      t = fs.readFileSync(path.join(dir, d, 'info'), 'utf8')
    } catch {
      continue
    }
    if (!/^kind update$/m.test(t) || fs.existsSync(path.join(dir, d, 'taken-back'))) continue
    return /^to (.*)$/m.exec(t)?.[1] === running ? /^from (.*)$/m.exec(t)?.[1] || 'the version before' : null
  }
  return null
}

/** Moves the plugin itself to its newest version. Orca restarts the worker when it does. */
export async function updatePlugin(env: Env, key: string): Promise<{ ok: boolean; detail: string }> {
  const r = await run(env.orca, ['plugin', 'update', key, '--json'], undefined, 180_000)
  if (!r.code) return { ok: true, detail: '' }
  if (r.code === 3) return { ok: false, detail: 'The new version asks for more access. Update Bot Factory in Orca’s plugin settings, where you can see and approve it; the factory follows.' }
  let m = ''
  try {
    m = JSON.parse(r.out).error?.message ?? ''
  } catch {
    /* not JSON */
  }
  return { ok: false, detail: m || r.out.split('\n')[0].slice(0, 200) || 'orca plugin update did not work' }
}
