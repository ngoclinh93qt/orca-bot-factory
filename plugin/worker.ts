// The Bot Factory worker: answers the panel by running this repository's own install script, the
// factory's scripts and the orca CLI on this machine (see plugin/core.ts). It sends nothing anywhere
// itself; the scripts it starts talk to GitHub through gh, as they do when you run them by hand.
// It also watches each repository's board file and shows a notification when something new waits for the owner.
// Orca keeps this worker running with the panels closed because the manifest has a status bar item.
import * as path from 'node:path'
import type { OrcaWorkerApi } from 'orca/worker'
import {
  applySouls, botPrompt, botStates, changeStation, checks, defaultEnv, EDITABLE, lines, live, olderThan, openPanel, pluginVersion, readFactoryFile, repoInfo,
  saveTeam, setBotModel, setPaused, startJob, stateDir, takeFocus, teamNames, teamView, updateReady, writeFactoryFile, type ChatModel, type Editable, type Env, type Job, type JobKind, type RepoInfo
} from './core'
import { backTo, DAY, gitSource, localNews, newestRelease, newsBetween, newsList, shouldTell, unfinished, updatePlugin, type Choice, type News, type Notice } from './release'
import { closeChats, factsOf, nowView, openFor, openSeen } from './now'
import { listNeeds, messages, needsOf, readBoard, type RepoNeeds } from './notify'

const KINDS: JobKind[] = ['install', 'update', 'preview', 'back', 'tests', 'github', 'golive']
const LAST_REPO = 'lastRepo'
const BOT_MODELS = 'botModels'
/** Storage: repository state folder -> keys of the items told and still waiting. */
const TOLD = 'told'
/** Storage: repository state folders whose factory updates by itself (the name is from before there were three choices). */
const AUTO = 'autoUpdate'
/** Storage: repository state folders the owner wants to hear nothing about. */
const OFF = 'updateOff'
/** Storage: repository state folder -> what was said about its newest version. */
const NOTICES = 'updateNotices'
/** Storage: repository state folder -> `<version> <tries>` of the update started by itself. */
const TRIED = 'updateTried'
/** Storage: the newest release seen on GitHub, for a plugin installed from Git: { at, version, news }. */
const RELEASE = 'newestRelease'
/** Storage: the update the owner pressed, carried over the plugin's own restart: { repo, version, at, auto }. */
const INTENT = 'updateIntent'
const FIRST_LOOK_MS = 15_000
const LOOK_MS = 10 * 60_000
const bad = (message: string) => Object.assign(new Error(message), { code: 'invalid_params' })

export function activateWith(orca: OrcaWorkerApi, env: Env, firstLookMs = FIRST_LOOK_MS): void {
  const jobs = new Map<string, Job>()
  const running = (repo: string) => [...jobs.values()].find((j) => j.repo === repo && !j.done)
  const repoArg = async (repo: unknown) => {
    if (typeof repo !== 'string' || !repo) throw bad('choose a repository')
    const info = await repoInfo(repo)
    if (!info.ok) throw bad(info.problem ?? 'not a usable repository')
    return info
  }
  const fileArg = (name: unknown): Editable => {
    if (!EDITABLE.includes(name as Editable)) throw bad('not an editable file')
    return name as Editable
  }

  const localRepos = async (): Promise<{ name: string; path: string }[]> => {
    try {
      if (!orca.host.has('project.list')) return []
      const r = await orca.host.call('project.list', {})
      // Only repos on this machine: the scripts run here. Orca marks them hostId "local" (or none).
      return r.projects.filter((p) => p.kind === 'git' && !p.hidden && (!p.hostId || p.hostId === 'local')).map((p) => ({ name: p.name, path: p.path }))
    } catch (e) {
      orca.log(`project.list failed: ${e instanceof Error ? e.message : String(e)}`)
      return []
    }
  }
  const remember = async (repo: string) => {
    if ((await orca.storage.get(LAST_REPO)) !== repo) await orca.storage.set(LAST_REPO, repo)
  }
  /** Repositories on this machine, with the last one chosen in a panel. */
  const knownRepos = async (): Promise<string[]> => {
    const list = (await localRepos()).map((r) => r.path)
    const last = await orca.storage.get(LAST_REPO)
    if (typeof last === 'string' && last && !list.includes(last)) list.push(last)
    return list
  }

  // ---------- what waits for the owner ----------

  /** One entry per repository whose board can be read; two checkouts of one repository share a board. */
  const readNeeds = async (): Promise<RepoNeeds[]> => {
    const out: RepoNeeds[] = []
    for (const repo of await knownRepos()) {
      const state = await stateDir(repo)
      if (!state || out.some((r) => r.state === state)) continue
      const needs = needsOf(readBoard(state), Date.now())
      if (needs) out.push({ repo, state, needs })
    }
    return out
  }

  /** Tells each item once; one that stops waiting is forgotten, so it is told again if it comes back. */
  const look = async (): Promise<RepoNeeds[]> => {
    const all = await readNeeds()
    const stored = await orca.storage.get(TOLD)
    const told: Record<string, string[]> = stored && typeof stored === 'object' && !Array.isArray(stored) ? { ...(stored as Record<string, string[]>) } : {}
    for (const { repo, state, needs } of all) {
      const before = Array.isArray(told[state]) ? told[state] : []
      const now = needs.map((n) => n.key)
      if (now.length === before.length && now.every((k) => before.includes(k))) continue
      // Noted before it is shown: a notification lost to an error stays in the status bar, a repeated one nags.
      told[state] = now
      await orca.storage.set(TOLD, told)
      for (const m of messages(path.basename(repo), needs.filter((n) => !before.includes(n.key)))) await orca.host.call('notifications.show', m)
    }
    const count = all.reduce((n, r) => n + r.needs.length, 0)
    await orca.host.call('statusBar.update', { id: 'needs-you', visible: count > 0, text: `${count} need${count === 1 ? 's' : ''} you`, tone: 'warning', tooltip: 'Bot Factory: designs or milestones waiting for your yes, and stuck work' })
    return all
  }
  const stored = async <T,>(key: string): Promise<Record<string, T>> => {
    const v = await orca.storage.get(key)
    return v && typeof v === 'object' && !Array.isArray(v) ? { ...(v as Record<string, T>) } : {}
  }
  const listed = async (key: string, state: string) => {
    const v = await orca.storage.get(key)
    return Array.isArray(v) && (v as string[]).includes(state)
  }
  const choiceOf = async (state: string): Promise<Choice> => ((await listed(AUTO, state)) ? 'auto' : (await listed(OFF, state)) ? 'off' : 'tell')

  /** The newest version there is: this plugin's, or a newer release when the plugin came from Git (asked once a day). */
  const newest = async (ask: boolean): Promise<{ version: string; news: News[] }> => {
    const mine = { version: pluginVersion(env), news: localNews(env) }
    const from = gitSource(env)
    if (!from) return mine
    let seen = (await orca.storage.get(RELEASE)) as { at?: number; version?: string; news?: unknown } | null
    if (ask && !(seen && Date.now() - Number(seen.at) < DAY)) {
      const r = await newestRelease(from.slug)
      // A GitHub that does not answer is asked again tomorrow too, and what was known stays.
      seen = { at: Date.now(), version: r?.version ?? seen?.version ?? '', news: r?.news ?? seen?.news ?? [] }
      await orca.storage.set(RELEASE, seen as never)
    }
    return seen?.version && olderThan(mine.version, seen.version) ? { version: seen.version, news: newsList(seen.news) } : mine
  }
  const begin = (repo: string, kind: JobKind, line?: string, onDone?: (j: Job) => void): Job => {
    const job = startJob(env, kind, repo, (j) => {
      jobs.set(j.id, j)
      orca.panels.post('job.changed', j)
      if (j.done) onDone?.(j)
    }, line)
    jobs.set(job.id, job)
    return job
  }
  const say = (title: string, body: string) =>
    void orca.host.call('notifications.show', { title, body }).catch((e) => orca.log(`notification failed: ${e instanceof Error ? e.message : String(e)}`))

  /** Runs update.sh for a repository and says how it went. */
  const updateNow = (repo: string, version: string, auto: boolean): Job =>
    begin(repo, auto ? 'auto' : 'update', undefined, (j) => {
      const name = path.basename(repo)
      const last = j.out.trim().split('\n').at(-1)?.slice(0, 200) ?? ''
      if (j.code === 0) say(`${name}: factory updated to ${version}`, 'Runs use it within 5 minutes. Bot Factory can take it back.')
      else if (j.code === 3) say(`${name}: factory ${version} waits in a pull request`, 'The base branch did not take the push. Merge the pull request to run it.')
      else if (j.code === 4) {
        // Work was running: the next look tries again. Said only when the owner pressed Update.
        void stateDir(repo).then(async (state) => state && (await orca.storage.set(TRIED, { ...(await stored<string>(TRIED)), [state]: '' })))
        if (!auto) say(`${name}: factory ${version} waits for running work`, last)
      }
      else if (j.code === 5) say(`${name}: factory ${version} needs you to look`, 'It touches something you changed. Open Bot Factory, press Preview, then Update.')
      else say(`${name}: factory ${version} was not installed`, last)
    })

  /** The plugin first when it is behind (Orca restarts this worker then, and the stored intent goes on), then the factory. */
  const updateAll = async (repo: string, version: string, auto: boolean): Promise<string> => {
    const from = gitSource(env)
    if (!from || !olderThan(pluginVersion(env), version)) {
      updateNow(repo, version, auto)
      return ''
    }
    await orca.storage.set(INTENT, { repo, version, at: Date.now(), auto })
    const r = await updatePlugin(env, from.key)
    if (r.ok) return `Bot Factory moves to ${version}; this repository follows in a moment.`
    await orca.storage.set(INTENT, null)
    return r.detail
  }

  /** Goes on with an update that was cut off, does what each repository's owner chose about a new version, and tells once. */
  const follow = async (): Promise<void> => {
    const mine = pluginVersion(env)
    const to = await newest(true)
    const intent = (await orca.storage.get(INTENT)) as { repo?: string; version?: string; at?: number; auto?: boolean } | null
    if (intent?.repo) {
      const here = !olderThan(mine, intent.version ?? '')
      if (here || Date.now() - Number(intent.at) > 60 * 60_000) await orca.storage.set(INTENT, null)
      if (here && !running(intent.repo) && updateReady(await repoInfo(intent.repo), mine)) updateNow(intent.repo, mine, Boolean(intent.auto))
    }
    const seen = new Set<string>()
    for (const repo of await knownRepos()) {
      const state = await stateDir(repo)
      if (!state || seen.has(state)) continue
      seen.add(state)
      if (running(repo)) continue
      const info = await repoInfo(repo)
      const name = path.basename(repo)
      const tried = await stored<string>(TRIED)
      const [was, times] = (tried[state] ?? '').split(' ')
      const left = unfinished(state)
      const choice = await choiceOf(state)
      // Cut off halfway (it was approved when it started), or its pull request is merged by now.
      // Ten minutes: one started in a terminal may still be going.
      const resume = info.running !== null && left && Date.now() - left.at > 10 * 60_000 && (left.kind === 'rollback' || (left.version === mine && (left.step !== 'pull-request' || info.running === mine)))
      const alone = choice === 'auto' && updateReady(info, to.version)
      if (resume || alone) {
        const mark = resume ? `resume-${mine}` : to.version
        const n = was === mark ? Number(times) || 0 : 0
        // Postponed runs are tried again at the next looks; one that needs the owner, or failed, is not.
        if (n < (resume ? 3 : 1)) {
          await orca.storage.set(TRIED, { ...tried, [state]: `${mark} ${n + 1}` })
          if (resume) updateNow(repo, mine, false)
          else {
            const why = await updateAll(repo, to.version, true)
            if (why && !why.startsWith('Bot Factory moves')) say(`${name}: factory ${to.version} needs you`, why)
          }
        }
        continue
      }
      if (choice !== 'tell' || !updateReady(info, to.version)) continue
      const notices = await stored<Notice>(NOTICES)
      const news = newsBetween(to.news, info.running ?? '', to.version)
      const fix = news.some((x) => x.security)
      const n = notices[state]
      if (!shouldTell(n, to.version, fix, Date.now())) continue
      // Noted before it is shown, as above. A reminder is asked for each time; a security fix is said twice at most.
      await orca.storage.set(NOTICES, { ...notices, [state]: { version: to.version, toldAt: Date.now(), ...(n?.version === to.version ? { again: true } : {}) } })
      say(`${name}: factory ${to.version} is ready`, `${fix ? 'Fixes a security problem. ' : ''}${news[0]?.summary ?? 'Open Bot Factory and press Update to run it.'}`)
    }
  }

  let looking: Promise<RepoNeeds[]> | null = null
  const lookOnce = () => (looking ??= look().finally(() => (looking = null)))
  let following: Promise<void> | null = null
  const followOnce = () => (following ??= follow().finally(() => (following = null)))
  const watch = () => {
    void lookOnce().catch((e) => orca.log(`looking for what needs you failed: ${e instanceof Error ? e.message : String(e)}`))
    void followOnce().catch((e) => orca.log(`looking for a factory update failed: ${e instanceof Error ? e.message : String(e)}`))
  }

  orca.commands.register('bot-factory.needs-you', async () => listNeeds(await lookOnce()))
  setTimeout(watch, firstLookMs).unref()
  setInterval(watch, LOOK_MS).unref()

  orca.panels.handle('repos.list', async () => ({ repos: await localRepos() }))

  orca.panels.handle('overview.get', async ({ repo }) => {
    const info = repo ? await repoInfo(repo) : null
    if (info?.ok) await remember(repo)
    const to = await newest(false)
    const state = info?.ok ? await stateDir(repo) : null
    const left = state ? unfinished(state) : null
    const notice = state ? (await stored<Notice>(NOTICES))[state] : undefined
    return {
      update: {
        version: to.version, ready: Boolean(info && updateReady(info, to.version)), news: info?.running != null ? newsBetween(to.news, info.running, to.version) : [],
        choice: state ? await choiceOf(state) : 'tell', skipped: Boolean(notice?.skipped && notice.version === to.version),
        back: state && info ? backTo(state, info.running) : null,
        waiting: !left || running(info!.path) ? '' : left.step === 'pull-request' ? `The update to ${left.version} waits in a pull request. Merge it to run it.` : 'An update was cut off. Press Update to finish it.'
      },
      repo: info,
      lines: lines(env),
      bots: botStates(env, info?.installed ? repo : undefined),
      live: info?.installed ? await live(env, repo) : null,
      jobs: [...jobs.values()].filter((j) => j.repo === repo).slice(-6)
    }
  })

  const managed = async (repo: unknown): Promise<{ info: RepoInfo; state: string }> => {
    const info = await repoArg(repo)
    if (!info.installed?.managed) throw bad('this repository has no factory installed by Bot Factory')
    return { info, state: (await stateDir(info.path))! }
  }

  orca.panels.handle('update.choose', async ({ repo, choice }) => {
    if (!['tell', 'auto', 'off'].includes(choice)) throw bad('choose tell, auto or off')
    const { state } = await managed(repo)
    for (const [key, on] of [[AUTO, choice === 'auto'], [OFF, choice === 'off']] as const) {
      const v = await orca.storage.get(key)
      const rest = (Array.isArray(v) ? (v as string[]) : []).filter((s) => s !== state)
      await orca.storage.set(key, on ? [...rest, state] : rest)
    }
    if (choice === 'auto') void followOnce().catch((e) => orca.log(`looking for a factory update failed: ${e instanceof Error ? e.message : String(e)}`))
    return { choice }
  })

  orca.panels.handle('update.start', async ({ repo }) => {
    const { info } = await managed(repo)
    if (running(repo)) throw Object.assign(new Error('another step is still running'), { code: 'conflict' })
    if (info.running === null) throw bad('commit and push factory/ first')
    return { detail: await updateAll(repo, (await newest(false)).version, false) }
  })

  orca.panels.handle('update.later', async ({ repo, skip }) => {
    const { state } = await managed(repo)
    const notices = await stored<Notice>(NOTICES)
    const { version } = await newest(false)
    await orca.storage.set(NOTICES, { ...notices, [state]: { version, toldAt: Date.now(), ...(skip ? { skipped: true } : { remindAt: Date.now() + DAY }) } })
    return { ok: true }
  })

  orca.panels.handle('checks.get', async () => ({ checks: await checks(env) }))

  orca.panels.handle('file.get', async ({ repo, name }) => {
    await repoArg(repo)
    return { text: readFactoryFile(repo, fileArg(name)) }
  })

  orca.panels.handle('file.save', async ({ repo, name, text }) => {
    await repoArg(repo)
    if (typeof text !== 'string' || text.length > 200_000) throw bad('text is too long')
    return writeFactoryFile(repo, fileArg(name), text, teamNames(env, repo))
  })

  orca.panels.handle('job.start', async ({ repo, kind, line }) => {
    const info = await repoArg(repo)
    if (!KINDS.includes(kind)) throw bad('unknown job')
    if (running(repo)) throw Object.assign(new Error('another step is still running'), { code: 'conflict' })
    if (kind !== 'install' && !info.installed) throw bad('install the factory first')
    if (['update', 'preview', 'back'].includes(kind) && info.running === null) throw bad('commit and push factory/ first')
    if (kind === 'install' && line && !lines(env).includes(line)) throw bad('unknown line')
    if (kind === 'install' && info.installed && !info.installed.managed) throw bad('this factory/ was not installed by Bot Factory; update it by hand')
    if (kind === 'golive' && (info.uncommitted || info.notPushed)) throw bad('commit and push factory/ first')
    return begin(repo, kind, line)
  })

  orca.panels.handle('bots.prompt', async () => ({ prompt: botPrompt(env) }))
  orca.panels.handle('bots.applySouls', async ({ repo }) => applySouls(env, repo ? (await repoArg(repo)).path : undefined))

  orca.panels.handle('team.get', async ({ repo }) => {
    const pick = typeof repo === 'string' && repo ? repo : await orca.storage.get(LAST_REPO)
    if (typeof pick !== 'string' || !pick) return null
    const info = await repoArg(pick)
    if (!info.installed) return null
    await remember(pick)
    return teamView(env, pick)
  })

  // ---------- what happens now: the Board, Bot map and Threads tabs ----------

  orca.panels.handle('now.get', async ({ repo, query }) => {
    const pick = typeof repo === 'string' && repo ? repo : await orca.storage.get(LAST_REPO)
    if (typeof pick !== 'string' || !pick) return null
    const info = await factsOf(pick)
    if (!info.ok) throw bad(info.problem ?? 'not a usable repository')
    return info.installed ? nowView(env, info.path, typeof query === 'string' ? query.trim().slice(0, 80) : '') : null
  })

  orca.panels.handle('chat.open', async ({ repo, bot, thread, task }) => {
    if (typeof bot !== 'string' || !bot) throw bad('name a bot')
    if (thread !== undefined && typeof thread !== 'string') throw bad('name a thread')
    if (task !== undefined && !Number.isInteger(task)) throw bad('name a task by its number')
    const want = { bot, ...(thread ? { thread } : {}), ...(task !== undefined ? { task } : {}) }
    const quick = typeof repo === 'string' ? await openSeen(env, repo, want) : null
    if (quick) return quick
    if (typeof repo !== 'string' || !repo) throw bad('choose a repository')
    const info = await factsOf(repo)
    if (!info.ok) throw bad(info.problem ?? 'not a usable repository')
    if (!info.installed) throw bad('install the factory first')
    return openFor(env, info.path, want)
  })

  orca.panels.handle('chat.close', async ({ repo, chats }) => {
    const info = await repoArg(repo)
    if (!info.installed) throw bad('install the factory first')
    if (chats === 'runs') return closeChats(env, info.path, 'runs')
    if (!Array.isArray(chats) || !chats.length || chats.length > 200 || chats.some((c) => typeof c?.id !== 'string' || typeof c?.bot !== 'string')) throw bad('name the chats to close')
    return closeChats(env, info.path, chats)
  })

  orca.panels.handle('team.station', async ({ repo, key, edit, hash, apply }) => {
    const info = await repoArg(repo)
    if (!info.installed) throw bad('install the factory first')
    if (typeof key !== 'string' || typeof hash !== 'string' || !edit || typeof edit !== 'object') throw bad('name a station and its change')
    const e: Record<string, string> = {}
    for (const k of ['cron', 'chain', 'effort', 'precheck'] as const) {
      const v = (edit as Record<string, unknown>)[k]
      if (v === undefined) continue
      if (typeof v !== 'string' || v.length > 400) throw bad(`${k} must be a short text`)
      e[k] = v
    }
    return changeStation(env, repo, key, e, hash, Boolean(apply))
  })

  orca.panels.handle('team.save', async ({ repo, rows, board, hash, boardHash, apply }) => {
    const info = await repoArg(repo)
    if (!info.installed) throw bad('install the factory first')
    if (typeof hash !== 'string' || typeof boardHash !== 'string') throw bad('send the fingerprints the Team view read')
    if (!Array.isArray(rows) || rows.length > 500 || !board || typeof board !== 'object') throw bad('send the stations and the board')
    const short = (v: unknown, max = 400) => {
      if (v === undefined || v === null) return ''
      if (typeof v !== 'string' || v.length > max) throw bad('every field must be a short text')
      return v
    }
    const F = ['key', 'bot', 'name', 'chain', 'effort', 'cron', 'grace', 'precheck', 'section', 'task'] as const
    const cleanRows = rows.map((r) => {
      if (!r || typeof r !== 'object') throw bad('a station must be an object')
      const o: Record<string, string> = {}
      for (const f of F) o[f] = short((r as Record<string, unknown>)[f], f === 'task' ? 1000 : 400)
      const orig = (r as Record<string, unknown>).orig
      return { ...o, ...(typeof orig === 'string' && orig ? { orig } : {}) } as Parameters<typeof saveTeam>[2]['rows'][number]
    })
    const b = board as Record<string, unknown>
    if (!Array.isArray(b.bots) || !Array.isArray(b.columns) || b.bots.length > 100 || b.columns.length > 30) throw bad('the board needs bots and columns')
    const cleanBoard = {
      bots: b.bots.map((x) => ({ name: short(x?.name, 60), folder: short(x?.folder, 60), role: short(x?.role, 120), purpose: short(x?.purpose, 600) })),
      columns: b.columns.map((x) => ({ id: short(x?.id, 40), name: short(x?.name, 60), note: short(x?.note, 120), color: short(x?.color, 20) })),
      place: Object.fromEntries(Object.entries(b.place && typeof b.place === 'object' ? (b.place as Record<string, unknown>) : {}).slice(0, 500).map(([k, v]) => [k.slice(0, 80), short(v, 40)]))
    }
    return saveTeam(env, repo, { rows: cleanRows, board: cleanBoard, hash, boardHash }, Boolean(apply))
  })

  const botModels = async () => {
    const v = await orca.storage.get(BOT_MODELS)
    return (v && typeof v === 'object' ? v : {}) as Record<string, ChatModel>
  }
  orca.panels.handle('bot.models', botModels)

  orca.panels.handle('bot.setModel', async ({ name, model, effort }) => {
    if (typeof name !== 'string' || !name || typeof model !== 'string' || typeof effort !== 'string') throw bad('name a bot, a model and an effort')
    const { id, ...set } = await setBotModel(env, name, model, effort)
    // Orca has the change already: failing to remember it here must not read as a failed change.
    try {
      await orca.storage.set(BOT_MODELS, { ...(await botModels()), [id]: set })
    } catch (e) {
      orca.log(`could not remember the model of ${name}: ${e instanceof Error ? e.message : String(e)}`)
    }
    return { id, ...set }
  })

  orca.panels.handle('team.focus', async () => {
    const f = await takeFocus(await knownRepos())
    if (f) await remember(f.repo)
    return f
  })

  orca.panels.handle('team.open', async () => openPanel(env, 'team'))

  orca.panels.handle('live.pause', async ({ repo, paused }) => {
    await repoArg(repo)
    await setPaused(repo, Boolean(paused))
    return live(env, repo)
  })
}

export default function activate(orca: OrcaWorkerApi): void {
  activateWith(orca, defaultEnv())
}
