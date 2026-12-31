// What the bots are doing now, for the Board, Bot map and Threads tabs. Reads what is already on this machine: the board and
// the run log the factory writes (<git common dir>/factory), and each bot's chats from the orca CLI. No model and no GitHub.
// Nothing is guessed: a chat is tied to a task only when its title names it, or when the run log has exactly one task for that
// station while the chat ran.
import * as fs from 'node:fs'
import * as path from 'node:path'
import { botStates, live, readFactoryFile, repoInfo, run, stateDir, teamView, type Env } from './core'
import { configValues } from './team'

/** A chat as `orca bot chats --json` prints it. */
export type Chat = {
  id: string
  title: string | null
  lastActivityAt: number
  lastAsked: string | null
  lastSaid: string | null
  lastTurn: { state?: string; at?: number; outcome?: string } | null
  home: boolean
  closed: boolean
}
export type RunLine = { time: string; station: string; ref?: string; outcome?: string | null; result?: string; rounds?: number }

export const THREAD_STATES = ['needs', 'stuck', 'working', 'answered', 'unused', 'done'] as const
export type ThreadState = (typeof THREAD_STATES)[number]
export type Thread = {
  id: string
  bot: string
  title: string
  /** The issue or pull request it works on, as recorded, or null. */
  task: number | null
  state: ThreadState
  why: string
  at: number
  said: string
  /** A scheduled run of this factory, not a talk. */
  run: boolean
  closed: boolean
}

const MIN = 60_000
const HOUR = 60 * MIN
const DAY = 24 * HOUR
/** A turn that never ended and has been quiet this long is not running any more (a run is stopped after its budget, well before). */
const QUIET_MS = 2 * HOUR
const UNUSED_MS = 3 * DAY
const ONE_LINE = (v: unknown, max: number) => (typeof v === 'string' ? v.replace(/\s+/g, ' ').trim().slice(0, max) : '')
/** A bot's Markdown as one plain line. */
const plain = (v: unknown, max: number) => ONE_LINE(typeof v === 'string' ? v.replace(/\[([^\]]*)\]\([^)]*\)?/g, '$1').replace(/\*\*|__|`|^#+ /gm, '') : '', max)
const span = (ms: number) => (ms < HOUR ? `${Math.max(1, Math.round(ms / MIN))} min` : ms < 2 * DAY ? `${Math.round(ms / HOUR)} hours` : `${Math.floor(ms / DAY)} days`)

/** The names a station has in the run log, for the name a run is given in its first message. */
const LOGGED: Record<string, string[]> = { checker: ['check', 'checker'], reviewer: ['review', 'reviewer'] }
const num = (ref: unknown) => {
  const m = /^(?:issue|pr)#(\d+)$/.exec(String(ref))
  return m ? Number(m[1]) : null
}

/** The task a chat worked on, or null when the records do not say. */
export function taskOf(c: Chat, log: RunLine[]): number | null {
  const named = [...new Set([...ONE_LINE(c.title, 300).matchAll(/#(\d+)\b|\bPR (\d+)\b/g)].map((m) => Number(m[1] ?? m[2])))]
  if (named.length) return named.length === 1 ? named[0] : null
  const station = /\bStation: ([a-z0-9-]+)\./.exec(c.lastAsked ?? '')?.[1]
  const from = Number(/\bLease: [a-z0-9-]+:(\d{9,})/.exec(c.lastAsked ?? '')?.[1]) * 1000
  if (!station || !from) return null
  const names = LOGGED[station] ?? [station]
  const refs = new Set<string>()
  for (const r of log) {
    const at = Date.parse(r.time)
    if (at < from || at > c.lastActivityAt + MIN || !names.includes(r.station) || r.outcome === 'skipped' || num(r.ref) === null) continue
    refs.add(String(r.ref))
  }
  // A builder claims an issue and opens its pull request: the issue is the task. Two of either kind: another lane ran beside it.
  const issues = [...refs].filter((r) => r.startsWith('issue#'))
  const prs = [...refs].filter((r) => r.startsWith('pr#'))
  return issues.length === 1 && prs.length <= 1 ? num(issues[0]) : !issues.length && prs.length === 1 ? num(prs[0]) : null
}

/** The project a scheduled run was started for, from its first line, or null for a talk. */
const projectOf = (c: Chat) => /^Project: .*?\((\/[^,)]+)/.exec(c.lastAsked ?? '')?.[1] ?? null

/** One chat as a thread of this repository, or null for the bot's main chat and for another project's runs. */
export function threadOf(c: Chat, bot: string, repo: string, log: RunLine[], now: number): Thread | null {
  if (c.home || !c.id) return null
  const title = ONE_LINE(c.title, 200)
  const project = projectOf(c)
  const auto = project !== null || / run \d+$/.test(title)
  const name = path.basename(repo)
  if (project ? project !== repo : auto && !title.startsWith(`${name} `) && !title.includes(` ${name} `)) return null
  const quiet = now - c.lastActivityAt
  const open = c.lastTurn?.state === 'open'
  const how = c.lastTurn?.outcome
  const [state, why]: [ThreadState, string] = c.closed
    ? ['done', 'Closed. Its history is kept']
    : open && quiet < QUIET_MS
      ? ['working', `Working now, last sign of life ${span(quiet)} ago`]
      : auto
        ? open
          ? ['stuck', `Its last turn never ended, quiet for ${span(quiet)}`]
          : how === 'failure'
            ? quiet < UNUSED_MS ? ['stuck', 'The run failed'] : ['done', 'The run failed, and later runs took over']
            : how === 'interruption' || how === 'cancellation' ? ['done', 'The run was stopped'] : ['done', 'The run is finished']
        : quiet >= UNUSED_MS
          ? ['unused', `Nothing new for ${span(quiet)}`]
          : how === 'failure' ? ['stuck', 'Its last turn failed'] : ['answered', 'The bot answered']
  return {
    id: c.id, bot, title: (auto ? title.replace(/ run \d+$/, '').replace(new RegExp(`^${name.replace(/[^\w ]/g, '\\$&')} · `), '') : title) || ONE_LINE(c.lastAsked, 70) || 'Untitled chat',
    task: taskOf(c, log), state, why, at: c.lastActivityAt, said: plain(c.lastSaid, 220), run: auto, closed: c.closed
  }
}

/** Finished runs that can be closed in one press. Talks are never in it: the owner closes those one by one. */
export const finishedRuns = (threads: Thread[], now: number) => threads.filter((t) => t.run && !t.closed && t.state === 'done' && now - t.at > HOUR)

const RANK = Object.fromEntries(THREAD_STATES.map((s, i) => [s, i])) as Record<ThreadState, number>
export const byNeed = (a: Thread, b: Thread) => RANK[a.state] - RANK[b.state] || b.at - a.at

// ---------- the board ----------

export type BoardTask = { number: number; title: string; url: string; milestone: string | null; stage: string; pr: number; stuck: string[]; reason: string }
export type Card = {
  number: number
  title: string
  url: string
  pr: number
  milestone: string | null
  col: string
  /** The bot that holds it now. */
  bot: string
  doing: string
  tone: 'run' | 'needs' | 'stuck' | ''
  rounds: number
  threads: number
}
export const COLUMNS = [
  { id: 'idea', name: 'Idea', color: 'vio', stages: ['idea'] },
  { id: 'design', name: 'Design', color: 'pnk', stages: ['design', 'arch'] },
  { id: 'ready', name: 'Ready', color: 'blu', stages: ['ready'] },
  { id: 'build', name: 'Building', color: 'org', stages: ['building', 'rework', 'parked', 'needs-human'] },
  { id: 'check', name: 'Checking', color: 'yel', stages: ['check', 'review', 'qa', 'approved', 'polish'] },
  { id: 'done', name: 'Done', color: 'grn', stages: ['done'] }
] as const
/** Who holds a stage: the bot of the station that works it (its PLAYBOOK section), else the factory's own answer. */
const HOLDS: Record<string, [section: RegExp, bot: string]> = {
  idea: [/^triage/, 'Monica'], design: [/^design/, 'Erlich'], arch: [/^architect/, 'Richard'], ready: [/^builder/, 'Dinesh'], building: [/^builder/, 'Dinesh'],
  rework: [/^builder/, 'Dinesh'], parked: [/^triage/, 'Monica'], 'needs-human': [/^triage/, 'Monica'], check: [/^check/, 'Gilfoyle'], review: [/^review|^check/, 'Gilfoyle'],
  qa: [/^qa|^check/, 'Gilfoyle'], approved: [/^shipper/, 'Laurie'], polish: [/^qa|^check/, 'Gilfoyle'], done: [/^shipper/, 'Laurie']
}
const DOING: Record<string, string> = {
  idea: 'Waits to be shaped', design: 'In design', arch: 'Architecture', ready: 'In the queue', building: 'Being built', rework: 'Sent back, being fixed', parked: 'Parked',
  'needs-human': 'Needs your decision', check: 'Being checked', review: 'In review', qa: 'In testing', approved: 'Waits to ship', polish: 'Being polished', done: 'Merged'
}

/** Why a task does not move, for the owner: the board's reason is often a line of its run log. */
function stuckWords(t: BoardTask): string {
  if (t.stage === 'parked' || t.stuck.includes('parked')) return 'Parked after its check rounds'
  if (t.stuck.includes('max-rounds')) return 'Sent back too many times'
  const on = /#\d+/.exec(t.reason)
  if (t.stuck.includes('dep-stuck')) return on ? `Waits for ${on[0]}, which is stuck` : 'Waits for a task that is stuck'
  return 'No progress for a while'
}

export function boardTasks(raw: string | null): { at: number; tasks: BoardTask[]; milestones: Record<string, unknown>[]; byPack: boolean } | null {
  let b: { schema?: unknown; time?: unknown; tasks?: unknown; milestones?: unknown; approval?: unknown }
  try {
    b = JSON.parse(raw ?? '')
  } catch {
    return null
  }
  if (b?.schema !== 'bot-board/1' || !Array.isArray(b.tasks)) return null
  const tasks = (b.tasks as Record<string, unknown>[]).flatMap((t) => {
    const n = num(t?.ref)
    return n === null ? [] : [{
      number: n, title: ONE_LINE(t.title, 160), url: /^https:\/\//.test(String(t.url)) ? String(t.url).slice(0, 300) : '', milestone: ONE_LINE(t.milestone, 120) || null,
      stage: String(t.stage ?? ''), pr: Number(t.pr) || 0, stuck: Array.isArray(t.stuck) ? t.stuck.map(String) : [], reason: ONE_LINE(t.reason, 160)
    }]
  })
  return { at: Date.parse(String(b.time)) || 0, tasks, milestones: Array.isArray(b.milestones) ? (b.milestones as Record<string, unknown>[]) : [], byPack: b.approval === 'pack' }
}

export function cardsOf(tasks: BoardTask[], stations: { bot: string; section: string }[], threads: Thread[], log: RunLine[], team: string[], byPack = false): Card[] {
  const holder = (stage: string) => {
    const [re, dflt] = HOLDS[stage] ?? HOLDS.idea
    const s = stations.find((x) => re.test(x.section))?.bot ?? dflt
    return team.find((n) => n.toLowerCase() === s.toLowerCase()) ?? s
  }
  const last = new Map<number, number>()
  for (const r of log) {
    const n = num(r.ref)
    if (n !== null && typeof r.rounds === 'number') last.set(n, r.rounds)
  }
  return tasks.flatMap((t) => {
    const col = COLUMNS.find((c) => (c.stages as readonly string[]).includes(t.stage))
    if (!col) return []
    const mine = threads.filter((x) => x.task !== null && (x.task === t.number || (t.pr > 0 && x.task === t.pr)))
    const now = mine.find((x) => x.state === 'working')
    const stuck = t.stage === 'parked' || t.stuck.some((k) => ['parked', 'max-rounds', 'stage-old', 'dep-stuck'].includes(k))
    const needs = t.stage === 'needs-human' || (!byPack && t.stuck.includes('no-lane'))
    return [{
      number: t.number, title: t.title || `#${t.number}`, url: t.url, pr: t.pr, milestone: t.milestone, col: col.id, bot: now?.bot ?? holder(t.stage),
      doing: now ? 'Working on it now' : needs ? (t.stage === 'needs-human' ? DOING['needs-human'] : 'Needs your design:ok') : stuck ? stuckWords(t) : t.stuck.includes('no-lane') ? 'Waits for its milestone to be approved' : DOING[t.stage],
      tone: now ? 'run' : needs ? 'needs' : stuck ? 'stuck' : '', rounds: last.get(t.pr) ?? last.get(t.number) ?? 0, threads: mine.filter((x) => !x.closed).length
    } satisfies Card]
  })
}

/** Pull requests the bots merged in the last 7 days, with the title main's own commit has. */
export function mergedCards(log: RunLine[], subjects: string[], bot: string, now: number, slug: string | null): Card[] {
  const title = new Map(subjects.flatMap((s) => { const m = /^(.*) \(#(\d+)\)$/.exec(s); return m ? [[Number(m[2]), m[1]] as const] : [] }))
  const out = new Map<number, Card>()
  for (const r of log) {
    const n = num(r.ref)
    if (r.outcome !== 'merged' || n === null || now - Date.parse(r.time) > 7 * DAY) continue
    out.delete(n)
    out.set(n, { number: n, title: title.get(n) ?? `Pull request ${n}`, url: slug ? `https://github.com/${slug}/pull/${n}` : '', pr: n, milestone: null, col: 'done', bot, doing: DOING.done, tone: '', rounds: 0, threads: 0 })
  }
  return [...out.values()].reverse()
}

// ---------- reading ----------

const MAX_LOG = 6 << 20
/** The newest lines of runs.jsonl that name a task. */
export function readLog(state: string): RunLine[] {
  const file = path.join(state, 'runs.jsonl')
  try {
    const size = fs.statSync(file).size
    const fd = fs.openSync(file, 'r')
    const buf = Buffer.alloc(Math.min(size, MAX_LOG))
    fs.readSync(fd, buf, 0, buf.length, size - buf.length)
    fs.closeSync(fd)
    return buf.toString('utf8').split('\n').flatMap((l) => {
      if (!l.includes('"issue#') && !l.includes('"pr#')) return []
      try {
        return [JSON.parse(l) as RunLine]
      } catch {
        return []
      }
    })
  } catch {
    return []
  }
}

/** A bot's chats, or null when Orca does not answer. `all`: closed ones too. */
export async function chatsOf(env: Env, bot: string, all = false): Promise<Chat[] | null> {
  const r = await run(env.orca, ['bot', 'chats', '--bot', bot, ...(all ? ['--all'] : []), '--json'], undefined, 30_000)
  try {
    const list = JSON.parse(r.out).result?.chats
    return Array.isArray(list) ? list.filter((c) => typeof c?.id === 'string') : null
  } catch {
    return null
  }
}

export type BotNow = { name: string; role: string; job: string; coordinator: boolean; inOrca: boolean; avatar: string | null; state: 'working' | 'needs' | 'stuck' | 'idle' | 'missing'; doing: string; open: number; working: Thread[]; talks: Thread[] }
export type NowView = {
  repo: { name: string; path: string; slug: string | null }
  /** Whether Orca answered about the chats. */
  orca: boolean
  board: { at: number; cards: Card[] } | null
  milestone: { title: string; open: number; closed: number; due: string | null; late: boolean } | null
  maxRounds: number
  needs: Card[]
  bots: BotNow[]
  threads: Thread[]
  counts: Record<ThreadState, number>
  closable: number
  live: { on: boolean; paused: boolean; lastTick: string | null }
  at: number
}
/** Finished and closed threads the view carries; the rest are counted, and found by searching. */
const DONE_SHOWN = 120

async function readThreads(env: Env, repo: string, bots: string[], log: RunLine[], now: number, all: boolean) {
  const lists = await Promise.all(bots.map(async (b) => [b, await chatsOf(env, b, all)] as const))
  // The main chats that answer someone right now.
  const home = new Set(lists.filter(([, l]) => l?.some((c) => c.home && c.lastTurn?.state === 'open' && now - c.lastActivityAt < QUIET_MS)).map(([b]) => b))
  const homes = new Map(lists.flatMap(([b, l]) => (l ?? []).filter((c) => c.home).map((c) => [b, c.id] as const)))
  return { orca: lists.some(([, l]) => l !== null), home, homes, threads: lists.flatMap(([b, l]) => (l ?? []).flatMap((c) => threadOf(c, b, repo, log, now) ?? [])).sort(byNeed) }
}

/** The milestone being worked on: the dated one that is due first and still has open issues. */
export function currentMilestone(list: Record<string, unknown>[]): NowView['milestone'] {
  const m = list.filter((x) => typeof x.due === 'string' && Number(x.open) > 0).sort((a, b) => String(a.due).localeCompare(String(b.due)))[0]
  return m ? { title: ONE_LINE(m.title, 120), open: Number(m.open), closed: Number(m.closed) || 0, due: String(m.due), late: Boolean(m.late) } : null
}

/** What `git` says about the repository, asked again after a minute: the view is read every 20 seconds and needs only its name and base. */
const facts = new Map<string, { at: number; info: ReturnType<typeof repoInfo> }>()
export function factsOf(repo: string): ReturnType<typeof repoInfo> {
  const had = facts.get(repo)
  if (had && Date.now() - had.at < MIN) return had.info
  const info = repoInfo(repo)
  facts.set(repo, { at: Date.now(), info })
  // Only a good answer is kept.
  void info.then((i) => { if (!i.ok || !i.installed) facts.delete(repo) }, () => facts.delete(repo))
  return info
}

/** What the panel last showed of each repository, so a press opens the chat at once instead of reading everything again. */
type Seen = { at: number; homes: Map<string, string>; bots: BotNow[]; threads: Thread[]; refs: Map<number, number[]> }
const seen = new Map<string, Seen>()
const SEEN_MS = 2 * MIN

export async function nowView(env: Env, repo: string, query = '', now = Date.now()): Promise<NowView> {
  const [info, state, tv] = await Promise.all([factsOf(repo), stateDir(repo), teamView(env, repo)])
  const log = state ? readLog(state) : []
  const names = tv.board.bots.map((b) => b.name)
  const states = botStates(env, repo, tv.board.bots)
  const inOrca = states.filter((b) => b.home).map((b) => b.name)
  const { orca, home, homes, threads } = await readThreads(env, repo, inOrca, log, now, Boolean(query))
  let raw: string | null = null
  try {
    raw = state ? fs.readFileSync(path.join(state, 'board.json'), 'utf8') : null
  } catch {
    /* no board yet */
  }
  const b = boardTasks(raw)
  const stations = tv.bots.flatMap((x) => x.rows).concat(tv.orphans)
  const cards = b ? cardsOf(b.tasks, stations, threads, log, names, b.byPack) : []
  if (b) {
    const subjects = (await run('git', ['-C', repo, 'log', `origin/${info.base ?? 'main'}`, '-400', '--format=%s'])).out.split('\n')
    cards.push(...mergedCards(log, subjects, names.find((n) => n.toLowerCase() === 'laurie') ?? 'Laurie', now, info.slug ?? null))
  }
  // A thread whose task waits for the owner says so.
  const waiting = new Map(cards.filter((c) => c.tone === 'needs').flatMap((c) => [[c.number, c.doing] as const, ...(c.pr ? [[c.pr, c.doing] as const] : [])]))
  for (const t of threads) if (t.task !== null && !t.run && !t.closed && t.state !== 'working' && waiting.has(t.task)) [t.state, t.why] = ['needs', waiting.get(t.task)!]
  threads.sort(byNeed)
  const counts = Object.fromEntries(THREAD_STATES.map((s) => [s, threads.filter((t) => t.state === s).length])) as Record<ThreadState, number>
  const bots = states.map((x): BotNow => {
    const mine = threads.filter((t) => t.bot === x.name && !t.closed)
    const working = mine.filter((t) => t.state === 'working')
    const needs = cards.filter((c) => c.tone === 'needs' && c.bot === x.name)
    const stuck = mine.filter((t) => t.state === 'stuck')
    const st = !x.home ? 'missing' : working.length || home.has(x.name) ? 'working' : needs.length ? 'needs' : stuck.length ? 'stuck' : 'idle'
    return {
      name: x.name, role: x.role, job: x.job, coordinator: x.coordinator, inOrca: Boolean(x.home), avatar: tv.bots.find((y) => y.name === x.name)?.avatar ?? null, state: st,
      doing: st === 'missing' ? 'Not in Orca yet' : st === 'working' ? working[0]?.title ?? 'Talking in its main chat' : st === 'needs' ? `${needs.length} need${needs.length === 1 ? 's' : ''} your decision` : st === 'stuck' ? stuck[0].why : 'Idle',
      open: mine.length, working, talks: mine.filter((t) => !t.run && t.state !== 'done').slice(0, 3)
    }
  })
  if (orca) seen.set(repo, { at: Date.now(), homes, bots, threads, refs: new Map((b?.tasks ?? []).map((t) => [t.number, t.pr ? [t.number, t.pr] : [t.number]])) })
  const q = query.toLowerCase()
  const found = q ? threads.filter((t) => `${t.title} ${t.bot} ${t.said} ${t.task === null ? '' : `#${t.task}`}`.toLowerCase().includes(q)) : threads
  let done = 0
  const lv = await live(env, repo)
  return {
    repo: { name: path.basename(repo), path: repo, slug: info.slug ?? null }, orca, board: b ? { at: b.at, cards } : null, milestone: b ? currentMilestone(b.milestones) : null,
    maxRounds: Number(configValues([readFactoryFile(repo, 'config.sh') ?? ''].join('\n'), ['FACTORY_MAX_ROUNDS'])[0]?.value) || Number(tv.limits.find((l) => l.key === 'FACTORY_MAX_ROUNDS')?.value) || 0,
    needs: cards.filter((c) => c.tone === 'needs'), bots, threads: found.filter((t) => t.state !== 'done' || done++ < DONE_SHOWN), counts, closable: finishedRuns(threads, now).length,
    live: { on: Boolean(lv.automation && lv.enabled), paused: lv.paused, lastTick: lv.lastTick }, at: now
  }
}

// ---------- opening and closing chats ----------

export type Opened = { opened: boolean; detail: string; /** More than one fits: the owner picks. */ choose?: Thread[] }

async function openChat(env: Env, bot: string, id: string, detail: string): Promise<Opened> {
  const r = await run(env.orca, ['bot', 'chats', 'open', id, '--bot', bot, '--focus', '--json'], undefined, 30_000)
  let why = ''
  try {
    const j = JSON.parse(r.out)
    if (j.ok) return { opened: true, detail }
    why = ONE_LINE(j.error?.message, 240)
  } catch {
    /* not an answer from Orca */
  }
  return { opened: false, detail: `Orca could not open it: ${why || 'no answer. Is Orca running, and up to date?'}` }
}

/** The chat about a task to open: the one at work, else an open one, else the newest. */
const bestFor = (threads: Thread[], bot: string, refs: number[]) =>
  threads.filter((t) => t.bot === bot && t.task !== null && refs.includes(t.task)).sort((a, b) => Number(b.state === 'working') - Number(a.state === 'working') || Number(a.closed) - Number(b.closed) || b.at - a.at)[0]

/** Opens what the panel shows without reading anything first. Null: not known here, or Orca refused; then openFor() looks properly. */
export async function openSeen(env: Env, repo: string, want: { bot: string; thread?: string; task?: number }): Promise<Opened | null> {
  const s = seen.get(repo)
  const bot = s?.bots.find((b) => b.name === want.bot)
  if (!s || !bot?.inOrca || Date.now() - s.at > SEEN_MS) return null
  const go = async (id: string | undefined, detail: string) => {
    const r = id ? await openChat(env, bot.name, id, detail) : null
    return r?.opened ? r : null
  }
  if (want.thread) {
    const t = s.threads.find((x) => x.id === want.thread && x.bot === bot.name)
    return go(t?.id, `Opened in Orca${t?.closed ? ' again' : ''}.`)
  }
  if (want.task !== undefined) {
    const t = bestFor(s.threads, bot.name, s.refs.get(want.task) ?? [want.task])
    return t && !t.closed ? go(t.id, 'Opened in Orca.') : null
  }
  const working = bot.coordinator ? [] : bot.working
  if (working.length > 1) return { opened: false, detail: `${bot.name} works on ${working.length} things now. Which one?`, choose: working }
  return working.length ? go(working[0].id, 'Opened in Orca.') : go(s.homes.get(bot.name), `Opened ${bot.name}'s main chat.`)
}

/** The main chat of a bot. */
async function openHome(env: Env, bot: string, detail: string): Promise<Opened> {
  const list = await chatsOf(env, bot)
  if (!list) return { opened: false, detail: `Orca did not answer about ${bot}'s chats.` }
  const home = list.find((c) => c.home)
  return home ? openChat(env, bot, home.id, detail) : { opened: false, detail: `${bot} has no main chat yet. Open ${bot} in Orca once.` }
}

/**
 * Opens the chat behind what was pressed: a thread by its id, the chat of the bot that holds a task, or a bot (its running thread;
 * several: a choice; none, or the coordinator: its main chat). It never opens another chat than asked for without saying so.
 */
export async function openFor(env: Env, repo: string, want: { bot: string; thread?: string; task?: number }, now = Date.now()): Promise<Opened> {
  const tv = await teamView(env, repo)
  const bot = botStates(env, repo, tv.board.bots).find((b) => b.name === want.bot)
  if (!bot) throw Object.assign(new Error('no such bot'), { code: 'invalid_params' })
  if (!bot.home) return { opened: false, detail: `${bot.name} is not in Orca yet.` }
  if (want.thread) {
    const c = (await chatsOf(env, bot.name, true))?.find((x) => x.id === want.thread)
    return c ? openChat(env, bot.name, c.id, `Opened in Orca${c.closed ? ' again' : ''}.`) : { opened: false, detail: 'Orca no longer has this chat.' }
  }
  const state = await stateDir(repo)
  const { orca, threads } = await readThreads(env, repo, [bot.name], state ? readLog(state) : [], now, want.task !== undefined)
  if (!orca) return { opened: false, detail: `Orca did not answer about ${bot.name}'s chats.` }
  if (want.task !== undefined) {
    let refs = [want.task]
    try {
      const t = boardTasks(fs.readFileSync(path.join(state!, 'board.json'), 'utf8'))?.tasks.find((x) => x.number === want.task)
      if (t?.pr) refs = [want.task, t.pr]
    } catch {
      /* no board: the number alone */
    }
    const best = bestFor(threads, bot.name, refs)
    return best ? openChat(env, bot.name, best.id, 'Opened in Orca.') : openHome(env, bot.name, `No chat of ${bot.name} about #${want.task} is on record, so this is ${bot.name}'s main chat.`)
  }
  const working = bot.coordinator ? [] : threads.filter((t) => t.state === 'working')
  if (working.length > 1) return { opened: false, detail: `${bot.name} works on ${working.length} things now. Which one?`, choose: working }
  return working.length ? openChat(env, bot.name, working[0].id, 'Opened in Orca.') : openHome(env, bot.name, `Opened ${bot.name}'s main chat.`)
}

export type Closed = { closed: number; kept: number; detail: string }

/** Closes chats with `orca bot chats close`, which keeps their history and leaves open whatever is still in use.
 *  `ids: 'runs'`: every finished run of this repository. */
export async function closeChats(env: Env, repo: string, ids: 'runs' | { bot: string; id: string }[], now = Date.now()): Promise<Closed> {
  const tv = await teamView(env, repo)
  const names = botStates(env, repo, tv.board.bots).filter((b) => b.home).map((b) => b.name)
  const state = await stateDir(repo)
  const { orca, threads } = await readThreads(env, repo, names, state ? readLog(state) : [], now, false)
  if (!orca) return { closed: 0, kept: 0, detail: 'Orca did not answer.' }
  const pick = ids === 'runs' ? finishedRuns(threads, now) : threads.filter((t) => t.state !== 'working' && ids.some((x) => x.id === t.id && x.bot === t.bot))
  for (const bot of names) {
    const mine = pick.filter((t) => t.bot === bot).map((t) => t.id)
    for (let i = 0; i < mine.length; i += 100) await run(env.orca, ['bot', 'chats', 'close', ...mine.slice(i, i + 100), '--bot', bot, '--json'], undefined, 120_000)
  }
  // Counted from what is still open, not from what was asked.
  const after = new Set((await readThreads(env, repo, names, [], now, false)).threads.map((t) => t.id))
  const kept = pick.filter((t) => after.has(t.id)).length
  const closed = pick.length - kept
  return { closed, kept, detail: `${closed} chat${closed === 1 ? '' : 's'} closed${kept ? `, ${kept} left open because Orca says they are still in use` : ''}. Their history is kept.` }
}
