// What the Bot Factory panel does, as plain functions over a repository folder: look at it, install the
// factory into it, edit its config, bring the bot team up and start or pause the scheduler.
// Commands run the factory's own scripts (install.sh, factory/bin/*.sh) and the orca CLI; nothing here
// talks to the network itself. Tests point `Env` at a made-up home and a fake orca.
import { execFile, execFileSync, spawn } from 'node:child_process'
import { createHash } from 'node:crypto'
import * as fs from 'node:fs'
import * as os from 'node:os'
import * as path from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  boardProblems, COLORS, columnOf, configValues, DEFAULT_COLUMNS, EFFORTS, editStation, hashText, jobOf, lineDiff, MODEL_LABELS, parseStations, rowProblems, SAFETY_KEYS,
  slug, STAGES, textDiff, writeTable, type Board, type Column, type DiffLine, type RowEdit, type Stage, type Station, type StationEdit
} from './team'

export type Env = {
  /** Where `~/.orca/bots` lives. */
  home: string
  /** The orca CLI. */
  orca: string
  /** This plugin's folder: install.sh, engine/, lines/, bots/. */
  src: string
}

/** Picks the value for the platform this is running on. */
function perOs<T>(opts: { mac: T; win: T; linux?: T }): T {
  if (process.platform === 'win32') return opts.win
  if (process.platform === 'darwin') return opts.mac
  return opts.linux ?? opts.mac
}

/** Where the orca CLI ships inside the installed app, per platform; null when the app is not in a known place. */
function bundledOrca(): string | null {
  const home = os.homedir()
  const localAppData = process.env.LOCALAPPDATA || path.join(home, 'AppData', 'Local')
  const programFiles = process.env.ProgramFiles || 'C:\\Program Files'
  const candidates = perOs({
    mac: ['/Applications/Orca.app/Contents/Resources/bin/orca', path.join(home, 'Applications/Orca.app/Contents/Resources/bin/orca')],
    win: [path.join(localAppData, 'Programs', 'Orca', 'resources', 'bin', 'orca.exe'), path.join(programFiles, 'Orca', 'resources', 'bin', 'orca.exe')],
    linux: ['/opt/Orca/resources/bin/orca', '/usr/lib/orca/resources/bin/orca', path.join(home, '.local/share/Orca/resources/bin/orca')]
  })
  return candidates.find((p) => fs.existsSync(p)) ?? null
}

export function defaultEnv(): Env {
  return {
    home: process.env.BOT_FACTORY_HOME || os.homedir(),
    orca: process.env.ORCA || bundledOrca() || 'orca',
    src: path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
  }
}

// The PATH child commands get. The Unix tool folders are prepended only off Windows, and the pieces are
// joined with the platform's own separator -- joining with ':' on Windows glues the first real PATH folder
// onto the prefix and silently loses it.
const PATH = [...perOs({ mac: ['/opt/homebrew/bin', '/usr/local/bin', '/usr/bin', '/bin', '/usr/sbin', '/sbin'], win: [] as string[] }), process.env.PATH ?? '']
  .filter(Boolean)
  .join(path.delimiter)
const read = (f: string) => {
  try {
    return fs.readFileSync(f, 'utf8')
  } catch {
    return null
  }
}

/** Runs a short command; never throws. */
export function run(cmd: string, args: string[], cwd?: string, timeoutMs = 15_000): Promise<{ code: number; out: string }> {
  return new Promise((resolve) => {
    execFile(cmd, args, { cwd, timeout: timeoutMs, env: { ...process.env, PATH }, maxBuffer: 4 << 20 }, (err, stdout, stderr) => {
      const code = err ? (typeof (err as { code?: unknown }).code === 'number' ? ((err as { code: number }).code) : 127) : 0
      resolve({ code, out: (String(stdout) + String(stderr)).trim() })
    })
  })
}

// ---------- the repository ----------

export type RepoInfo = {
  path: string
  ok: boolean
  problem?: string
  name: string
  slug: string | null
  base: string | null
  /** `managed` is false for a factory/ that install.sh did not write (the panel then never overwrites it). */
  installed: { engine: string; line: string; managed: boolean } | null
  /** The factory version on origin/<base>, which is what runs: '' before 0.6.0, null when a managed factory/ is not there. */
  running: string | null
  /** Files the dev line needs in the repo, missing ones listed. */
  missing: string[]
  /** factory/ has changes not committed, or is not on origin/<base> yet. */
  uncommitted: boolean
  notPushed: boolean
}

export async function repoInfo(repo: string): Promise<RepoInfo> {
  const info: RepoInfo = { path: repo, ok: false, name: path.basename(repo), slug: null, base: null, installed: null, running: null, missing: [], uncommitted: false, notPushed: false }
  if (!repo || !path.isAbsolute(repo) || !fs.existsSync(repo)) return { ...info, problem: 'No such folder.' }
  const top = await run('git', ['-C', repo, 'rev-parse', '--show-toplevel'])
  if (top.code) return { ...info, problem: 'Not a git repository.' }
  if (fs.realpathSync(top.out) !== fs.realpathSync(repo)) return { ...info, problem: `Pick the repository's top folder: ${top.out}` }
  const url = (await run('git', ['-C', repo, 'remote', 'get-url', 'origin'])).out
  const m = /github\.com[:/]([^/]+\/[^/]+?)(\.git)?$/.exec(url)
  info.slug = m ? m[1] : null
  const head = await run('git', ['-C', repo, 'symbolic-ref', '--quiet', '--short', 'refs/remotes/origin/HEAD'])
  info.base = head.code ? null : head.out.replace(/^origin\//, '')
  if (!info.base)
    for (const b of ['main', 'master'])
      if (!(await run('git', ['-C', repo, 'rev-parse', '--verify', '--quiet', `refs/remotes/origin/${b}`])).code) {
        info.base = b
        break
      }
  const ver = read(path.join(repo, 'factory', '.factory-version'))
  if (ver) {
    const v = Object.fromEntries(ver.trim().split('\n').map((l) => l.split(' ') as [string, string]))
    info.installed = { engine: v.engine ?? '?', line: v.line ?? '?', managed: true }
  } else if (fs.existsSync(path.join(repo, 'factory', 'bin', 'lib.sh'))) {
    info.installed = { engine: 'its own copy', line: fs.existsSync(path.join(repo, 'factory', 'bin', 'claim.sh')) ? 'dev' : '?', managed: false }
  }
  if (info.installed?.line === 'dev')
    info.missing = ['tools/dev/verify.sh', 'AGENTS.md', '.github/ISSUE_TEMPLATE/factory.md'].filter((f) => !fs.existsSync(path.join(repo, f)))
  if (info.installed) {
    info.uncommitted = Boolean((await run('git', ['-C', repo, 'status', '--porcelain', '--', 'factory'])).out)
    if (info.base) {
      const onBase = await run('git', ['-C', repo, 'cat-file', '-e', `origin/${info.base}:factory/config.sh`])
      const diff = await run('git', ['-C', repo, 'diff', '--quiet', `origin/${info.base}`, 'HEAD', '--', 'factory'])
      info.notPushed = onBase.code !== 0 || diff.code !== 0
      if (info.installed.managed) info.running = await runningVersion(repo, info.base)
    }
  }
  info.ok = Boolean(info.slug)
  if (!info.slug) info.problem = 'The repository needs a GitHub remote named origin.'
  return info
}

async function runningVersion(repo: string, base: string): Promise<string | null> {
  const v = await run('git', ['-C', repo, 'show', `origin/${base}:factory/.factory-version`])
  return v.code ? null : (/^version (\S+)$/m.exec(v.out)?.[1] ?? '')
}

/** This plugin's own version. */
export function pluginVersion(env: Env): string {
  return JSON.parse(read(path.join(env.src, 'orca-plugin.json')) ?? '{}').version ?? ''
}

/** Whether `have` (a version, '' for one from before versions were recorded) is older than `want`. */
export function olderThan(have: string, want: string): boolean {
  const n = (v: string) => v.split('.').map((x) => Number.parseInt(x, 10) || 0)
  const [a, b] = [n(have), n(want)]
  for (let i = 0; i < 3; i++) if ((a[i] ?? 0) !== (b[i] ?? 0)) return (a[i] ?? 0) < (b[i] ?? 0)
  return false
}

/** The repository runs a factory this plugin installed, in an older version than the plugin's. */
export const updateReady = (info: RepoInfo, version: string) => info.ok && info.running !== null && olderThan(info.running, version)

// ---------- what this machine has ----------

export type Check = { id: string; label: string; ok: boolean; detail: string; fix?: string; optional?: boolean }

/**
 * Python 3 answers to `python3` on Unix, but the official Windows installer never creates that name: there it
 * is `python` or the `py` launcher. On Windows a Microsoft Store alias stub also sits on PATH as `python3.exe`
 * and prints "Python was not found" -- it exits non-zero, and the version check below rejects it either way.
 */
async function python3(): Promise<{ code: number; out: string }> {
  const tries: [string, string[]][] = perOs({
    mac: [['python3', ['--version']]],
    win: [
      ['python3', ['--version']],
      ['python', ['--version']],
      ['py', ['-3', '--version']]
    ]
  })
  let last = { code: 127, out: 'not found' }
  for (const [cmd, args] of tries) {
    const r = await run(cmd, args)
    if (!r.code && /^Python 3\./.test(r.out)) return r
    last = r
  }
  return { code: last.code || 127, out: last.out }
}

export async function checks(env: Env): Promise<Check[]> {
  const has = async (cmd: string, args: string[]) => run(cmd, args)
  const [gh, auth, jq, git, py, orca, claude, codex] = await Promise.all([
    has('gh', ['--version']),
    has('gh', ['auth', 'status']),
    has('jq', ['--version']),
    has('git', ['--version']),
    python3(),
    has(env.orca, ['status', '--json']),
    has('claude', ['--version']),
    has('codex', ['--version'])
  ])
  const first = (s: string) => s.split('\n')[0].slice(0, 120)
  return [
    { id: 'gh', label: 'GitHub CLI', ok: !gh.code, detail: gh.code ? 'not found' : first(gh.out), fix: perOs({ mac: 'brew install gh', win: 'winget install GitHub.cli', linux: 'Install gh from your package manager' }) },
    { id: 'gh-auth', label: 'GitHub sign-in', ok: !auth.code, detail: auth.code ? 'not signed in' : 'signed in', fix: 'gh auth login, then gh auth refresh -s project' },
    { id: 'jq', label: 'jq', ok: !jq.code, detail: jq.code ? 'not found' : first(jq.out), fix: perOs({ mac: 'brew install jq', win: 'winget install jqlang.jq', linux: 'Install jq from your package manager' }) },
    { id: 'git', label: 'git', ok: !git.code, detail: git.code ? 'not found' : first(git.out), fix: perOs({ mac: 'xcode-select --install', win: 'winget install Git.Git', linux: 'Install git from your package manager' }) },
    { id: 'python3', label: 'Python 3', ok: !py.code, detail: py.code ? 'not found' : first(py.out), fix: perOs({ mac: 'xcode-select --install', win: 'winget install Python.Python.3.13, then reopen Orca so it picks up the new PATH', linux: 'Install python3 from your package manager' }) },
    { id: 'orca', label: 'Orca CLI', ok: !orca.code, detail: orca.code ? 'cannot reach Orca' : env.orca, fix: perOs({ mac: 'Keep Orca open; the CLI is in Orca.app/Contents/Resources/bin', win: 'Keep Orca open; the CLI is in %LOCALAPPDATA%\\Programs\\Orca\\resources\\bin', linux: 'Keep Orca open; the CLI is in the app resources/bin folder' }) },
    { id: 'claude', label: 'Claude Code', ok: !claude.code, detail: claude.code ? 'not found' : first(claude.out), fix: 'Install Claude Code and sign in', optional: true },
    { id: 'codex', label: 'Codex', ok: !codex.code, detail: codex.code ? 'not found (remove codex: models from stations.tsv)' : first(codex.out), optional: true }
  ]
}

export function lines(env: Env): string[] {
  try {
    return fs.readdirSync(path.join(env.src, 'lines')).filter((d) => fs.existsSync(path.join(env.src, 'lines', d, 'stations.tsv'))).sort()
  } catch {
    return []
  }
}

// ---------- config files ----------

export const EDITABLE = ['config.sh', 'stations.tsv'] as const
export type Editable = (typeof EDITABLE)[number]

/** Since 0.8.0 factory/ is the default and what the owner changed is in factory/local/; factory/bin/local.py lays one over the other. */
const loader = (repo: string) => path.join(repo, 'factory', 'bin', 'local.py')
/** Whether the scheduler here lays them together; an older tick.sh the owner keeps reads only factory/stations.tsv. */
const hasLocal = (repo: string) => fs.existsSync(loader(repo)) && Boolean(read(path.join(repo, 'factory', 'bin', 'tick.sh'))?.includes('local.py'))
const hasLocalConfig = (repo: string) => Boolean(read(path.join(repo, 'factory', 'config.sh'))?.includes('local/config.sh'))
const python = (args: string[], input?: string) => execFileSync('python3', ['-I', ...args], { input, encoding: 'utf8', timeout: 30_000, env: { ...process.env, PATH }, stdio: ['pipe', 'pipe', 'pipe'] })

/** The text the owner works on: the station table that runs (default and own changes together), and their own config.sh. */
export function readFactoryFile(repo: string, name: Editable): string | null {
  if (name === 'config.sh' ? !hasLocalConfig(repo) : !hasLocal(repo)) return read(path.join(repo, 'factory', name))
  if (name === 'config.sh') return read(path.join(repo, 'factory', 'local', 'config.sh')) ?? '# Your settings: only what differs from factory/config.sh, one NAME=value per line.\n'
  try {
    return python([loader(repo), 'stations'])
  } catch {
    return read(path.join(repo, 'factory', name)) // a local/stations.tsv that cannot be read; the scheduler says so too
  }
}

function put(file: string, text: string): void {
  fs.mkdirSync(path.dirname(file), { recursive: true })
  fs.writeFileSync(file + '.tmp', text)
  fs.renameSync(file + '.tmp', file)
}

/** Writes a whole station table: as the changes to the default in factory/local/stations.tsv, or as it is in an older factory. */
function writeStations(repo: string, table: string): void {
  if (!hasLocal(repo)) return put(path.join(repo, 'factory', 'stations.tsv'), table)
  const own = python([loader(repo), 'split', '-'], table)
  const f = path.join(repo, 'factory', 'local', 'stations.tsv')
  if (own) put(f, own)
  else fs.rmSync(f, { force: true })
}

/** Problems with a station table: each row has 10 tab-separated columns, a known precheck, a model chain of known
 *  labels and an effort, and (when `bots` is given) a bot of the team. */
export function stationProblems(text: string, repo?: string, bots?: readonly string[]): string[] {
  const out: string[] = []
  const keys = new Set<string>()
  text.split('\n').forEach((l, i) => {
    if (!l.trim() || l.startsWith('#')) return
    const c = l.split('\t')
    if (c.length !== 10) return void out.push(`line ${i + 1}: ${c.length} columns, needs 10 separated by tabs`)
    if (keys.has(c[0])) out.push(`line ${i + 1}: key ${c[0]} is used twice`)
    keys.add(c[0])
    if (c[5].trim().split(/\s+/).length !== 5) out.push(`line ${i + 1}: schedule "${c[5]}" needs 5 cron fields`)
    if (repo && c[7] !== '-' && !fs.existsSync(path.join(repo, 'factory', 'bin', c[7].split(' ')[0])))
      out.push(`line ${i + 1}: precheck ${c[7]} is not in factory/bin`)
    for (const p of rowProblems(c, bots)) out.push(`line ${i + 1}: ${p}`)
  })
  return out
}

export function writeFactoryFile(repo: string, name: Editable, text: string, bots?: readonly string[]): { ok: boolean; problems: string[] } {
  if (!EDITABLE.includes(name)) return { ok: false, problems: ['not an editable file'] }
  const problems = name === 'stations.tsv' ? stationProblems(text, repo, bots) : []
  if (problems.length) return { ok: false, problems }
  if (!fs.existsSync(path.join(repo, 'factory', name))) return { ok: false, problems: ['install the factory first'] }
  const whole = text.endsWith('\n') ? text : text + '\n'
  if (name === 'stations.tsv') {
    writeStations(repo, whole)
    applyLiveSync(repo)
    return { ok: true, problems: [] }
  }
  try {
    execFileSync('bash', ['-n'], { input: whole, stdio: ['pipe', 'pipe', 'pipe'], timeout: 10_000 })
  } catch (e) {
    return { ok: false, problems: [`config.sh is not valid shell: ${String((e as { stderr?: unknown }).stderr ?? e).trim().split('\n')[0]}`] }
  }
  put(path.join(repo, 'factory', hasLocalConfig(repo) ? 'local' : '', name), whole)
  return { ok: true, problems: [] }
}

// ---------- the bot team ----------

export type TeamBot = { name: string; folder: string; role: string; purpose: string; coordinator?: boolean }
export type BotState = TeamBot & {
  /** Its folder in ~/.orca/bots, when Orca has it. */
  home: string | null
  /** Its id in Orca. */
  id: string | null
  /** The agent it runs on in Orca (`claude`, `codex`, `omp`…), when Orca has it. */
  agent: string | null
  /** `old`: a soul an earlier version shipped, which an update replaces; `other`: not the factory's, or edited, which it keeps. */
  soul: 'factory' | 'old' | 'other' | 'none'
  /** Station keys in this repo's table that run on it. */
  stations: string[]
  /** The bot the owner talks to. Follows the soul (the folder), so it holds for a renamed bot and an older team.json. */
  coordinator: boolean
  /** What it does, in a sentence. */
  job: string
}

export function team(env: Env): TeamBot[] {
  const t = JSON.parse(read(path.join(env.src, 'bots', 'team.json')) ?? '{"bots":[]}')
  return Array.isArray(t.bots) ? t.bots : []
}

/** The bots Orca has on this machine: name → folder. */
export function orcaBots(env: Env): Map<string, string> {
  const out = new Map<string, string>()
  const dir = path.join(env.home, '.orca', 'bots')
  let names: string[] = []
  try {
    names = fs.readdirSync(dir)
  } catch {
    return out
  }
  for (const d of names) {
    try {
      const j = JSON.parse(fs.readFileSync(path.join(dir, d, 'bot.json'), 'utf8'))
      if (typeof j.name === 'string') out.set(j.name.toLowerCase(), path.join(dir, d))
    } catch {
      /* not a bot */
    }
  }
  return out
}

/** Id and agent from a bot folder's bot.json. */
function botFile(home: string): { id: string | null; agent: string | null } | null {
  try {
    const j = JSON.parse(fs.readFileSync(path.join(home, 'bot.json'), 'utf8'))
    return { id: typeof j.id === 'string' ? j.id : null, agent: typeof j.agent === 'string' ? j.agent : null }
  } catch {
    return null
  }
}

/** The model and effort a bot's chats use, as Orca confirmed them. */
export type ChatModel = { model: string | null; effort: string | null; at: number }

/** Sets the model and/or effort an existing bot uses for its chats (`orca bot set`); an empty one keeps its value.
 *  Stations are not touched: each run names its own model. Orca cannot change the bot's agent this way. */
export async function setBotModel(env: Env, name: string, model: string, effort: string): Promise<ChatModel & { id: string }> {
  const invalid = (m: string) => Object.assign(new Error(m), { code: 'invalid_params' })
  const m = model.trim()
  if (!m && !effort) throw invalid('choose a model or an effort')
  if (m && !/^[A-Za-z0-9][^\s]{0,199}$/.test(m)) throw invalid('a model id has no spaces and starts with a letter or digit')
  if (effort && !(EFFORTS as readonly string[]).includes(effort)) throw invalid(`effort "${effort}" is not one of ${EFFORTS.join(', ')}`)
  const home = orcaBots(env).get(name.toLowerCase())
  const id = home ? botFile(home)?.id : null
  if (!id) throw invalid(`Orca has no bot named ${name}`)
  const r = await run(env.orca, ['bot', 'set', '--bot', id, ...(m ? ['--model', m] : []), ...(effort ? ['--effort', effort] : []), '--json'], undefined, 30_000)
  let j: { ok?: boolean; error?: { message?: string }; result?: { bot?: { launch?: { model?: string; options?: { effort?: string } } } } } | null = null
  try {
    j = JSON.parse(r.out)
  } catch {
    /* an older CLI, or Orca not reachable */
  }
  if (r.code || !j?.ok) throw Object.assign(new Error(j?.error?.message ?? (r.out.split('\n')[0].slice(0, 200) || 'orca bot set did not work')), { code: 'failed' })
  const launch = j.result?.bot?.launch
  return { id, model: launch?.model ?? (m || null), effort: launch?.options?.effort ?? (effort || null), at: Date.now() }
}

/** The factory's soul for a bot, with the owner's own lines for it (factory/local/souls/<folder>.md) after it. */
function soulFor(env: Env, folder: string, repo?: string): string {
  const soul = read(path.join(env.src, 'bots', folder, 'SOUL.md')) ?? ''
  const own = repo ? read(path.join(repo, 'factory', 'local', 'souls', `${folder}.md`)) : null
  return own?.trim() ? `${soul.trimEnd()}\n\n${own.replace(/^\n+|\n+$/g, '')}\n` : soul
}
const sha256 = (t: string) => createHash('sha256').update(t).digest('hex')
/** Hashes of every soul a release shipped, as `<hash> bots/<folder>/SOUL.md` (released/files.sha256). */
const releasedSouls = (env: Env) => new Set((read(path.join(env.src, 'released', 'files.sha256')) ?? '').split('\n').filter((l) => l.endsWith('/SOUL.md')))
/** What souls.py and Apply souls last wrote, by file: a soul that still is that is the factory's. */
const soulMemo = (env: Env) => path.join(env.home, '.orca', 'state', 'bot-factory', 'souls.json')
function writtenSouls(env: Env): Record<string, string> {
  try {
    return JSON.parse(read(soulMemo(env)) ?? '{}')
  } catch {
    return {}
  }
}

export function botStates(env: Env, repo?: string, bots: TeamBot[] = team(env)): BotState[] {
  const have = orcaBots(env)
  const lead = team(env).find((b) => b.coordinator)?.folder
  const table = repo ? readFactoryFile(repo, 'stations.tsv') ?? '' : ''
  const released = releasedSouls(env)
  const wrote = writtenSouls(env)
  const byBot = new Map<string, string[]>()
  for (const l of table.split('\n')) {
    if (!l.trim() || l.startsWith('#')) continue
    const c = l.split('\t')
    if (c.length > 1) byBot.set(c[1].toLowerCase(), [...(byBot.get(c[1].toLowerCase()) ?? []), c[0]])
  }
  return bots.map((b) => {
    const home = have.get(b.name.toLowerCase()) ?? null
    const theirs = home ? read(path.join(home, 'SOUL.md')) : null
    const file = home ? botFile(home) : null
    return {
      ...b, home, id: file?.id ?? null, agent: file?.agent ?? null, soul: theirs === null ? 'none' : theirs === soulFor(env, b.folder, repo) ? 'factory'
        : released.has(`${sha256(theirs)} bots/${b.folder}/SOUL.md`) || wrote[path.join(home!, 'SOUL.md')] === sha256(theirs) ? 'old' : 'other',
      stations: byBot.get(b.name.toLowerCase()) ?? [], coordinator: b.folder === lead, job: jobOf(b)
    }
  })
}

const q = (s: string) => `"${s.replace(/(["\\$`])/g, '\\$1')}"`

/** What to paste into any Orca bot's chat so it offers the missing bots as cards. */
export function botPrompt(env: Env, names?: string[]): string {
  const want = botStates(env).filter((b) => !b.home && (!names || names.includes(b.name)))
  if (!want.length) return ''
  const cmds = want.map((b) => `${env.orca} bot create --offer --name ${q(b.name)} --purpose ${q(b.purpose)}`)
  return [
    `Please offer me these ${want.length} bots for my Orca Bot Factory team, one card each, by running these commands exactly as written. Do not change the names. Then stop; I will press Create bot on each card.`,
    '',
    ...cmds
  ].join('\n')
}

/** Writes the factory soul for each existing bot, the owner's own lines after it. A soul that is not the factory's is kept beside it
 *  first: SOUL.orig.md, and with a date when there is one already. */
export function applySouls(env: Env, repo?: string): { applied: string[]; skipped: string[] } {
  const applied: string[] = []
  const skipped: string[] = []
  const wrote = writtenSouls(env)
  for (const b of botStates(env, repo)) {
    if (!b.home) {
      skipped.push(b.name)
      continue
    }
    if (b.soul === 'factory') continue
    const target = path.join(b.home, 'SOUL.md')
    if (b.soul === 'other') {
      const keep = path.join(b.home, 'SOUL.orig.md')
      fs.copyFileSync(target, fs.existsSync(keep) ? path.join(b.home, `SOUL.${new Date().toISOString().replace(/\D/g, '').slice(0, 14)}.md`) : keep)
    }
    const text = soulFor(env, b.folder, repo)
    put(target, text)
    wrote[target] = sha256(text)
    applied.push(b.name)
  }
  if (applied.length) put(soulMemo(env), JSON.stringify(wrote, null, 1) + '\n')
  return { applied, skipped }
}

// ---------- live ----------

export type Live = { automation: string | null; enabled: boolean; paused: boolean; lastTick: string | null }

export async function stateDir(repo: string): Promise<string | null> {
  const r = await run('git', ['-C', repo, 'rev-parse', '--path-format=absolute', '--git-common-dir'])
  return r.code ? null : path.join(r.out, 'factory')
}

export async function live(env: Env, repo: string): Promise<Live> {
  const st = await stateDir(repo)
  const name = `${path.basename(repo)} · Nhịp`
  const out: Live = { automation: null, enabled: false, paused: false, lastTick: null }
  const r = await run(env.orca, ['automations', 'list', '--json'])
  try {
    const list = JSON.parse(r.out).result?.automations ?? JSON.parse(r.out).result ?? []
    const a = (Array.isArray(list) ? list : []).find((x: { name?: string }) => x.name === name)
    if (a) ((out.automation = a.id), (out.enabled = a.enabled !== false))
  } catch {
    /* Orca not reachable */
  }
  if (st) {
    out.paused = fs.existsSync(path.join(st, 'nhip', 'paused'))
    const t = read(path.join(st, 'nhip', 'last'))?.trim() || ''
    // tick.sh writes epoch seconds; show a readable UTC time.
    out.lastTick = /^\d{9,}$/.test(t) ? new Date(Number(t) * 1000).toISOString().slice(0, 16).replace('T', ' ') + ' UTC' : t || null
  }
  return out
}

export async function setPaused(repo: string, paused: boolean): Promise<void> {
  const st = await stateDir(repo)
  if (!st) throw Object.assign(new Error('not a git repository'), { code: 'invalid_params' })
  const f = path.join(st, 'nhip', 'paused')
  fs.mkdirSync(path.dirname(f), { recursive: true })
  if (paused) fs.writeFileSync(f, new Date().toISOString() + ' paused from the Bot Factory panel\n')
  else fs.rmSync(f, { force: true })
}

// ---------- long commands, streamed ----------

/** `auto` is an update that stops when it touches something the owner changed; `preview` changes nothing; `back` takes the last one back. */
export type JobKind = 'install' | 'update' | 'auto' | 'preview' | 'back' | 'tests' | 'github' | 'golive'
export type Job = { id: string; kind: JobKind; repo: string; started: number; done: boolean; code: number | null; out: string }

const MAX_OUT = 200_000

/** The command a job runs: [program, args, cwd]. */
export function jobCommand(env: Env, kind: JobKind, repo: string, line = 'dev'): [string, string[], string] {
  switch (kind) {
    case 'install':
      return ['bash', [path.join(env.src, 'install.sh'), '--line', line, repo], repo]
    case 'update':
      return ['bash', [path.join(env.src, 'update.sh'), repo], repo]
    case 'auto':
      return ['bash', [path.join(env.src, 'update.sh'), '--auto', repo], repo]
    case 'preview':
      return ['bash', [path.join(env.src, 'update.sh'), '--check', repo], repo]
    case 'back':
      return ['bash', [path.join(env.src, 'update.sh'), '--rollback', repo], repo]
    case 'tests':
      if (fs.existsSync(path.join(repo, 'factory', 'tests', 'run.sh'))) return ['bash', [path.join(repo, 'factory', 'tests', 'run.sh')], repo]
      return ['bash', ['-c', 'fail=0; for t in factory/tests/*-test.sh; do if bash "$t" >/tmp/bf-test.$$ 2>&1; then echo "ok   $(basename "$t")"; else echo "FAIL $(basename "$t")"; tail -8 /tmp/bf-test.$$ | sed "s/^/     /"; fail=1; fi; done; rm -f /tmp/bf-test.$$; exit $fail'], repo]
    case 'github':
      return ['bash', [path.join(repo, 'factory', 'bin', 'setup-github.sh')], repo]
    case 'golive':
      return ['bash', [path.join(repo, 'factory', 'bin', 'setup-bots.sh')], repo]
  }
}

export function startJob(env: Env, kind: JobKind, repo: string, onChange: (j: Job) => void, line?: string): Job {
  const [cmd, args, cwd] = jobCommand(env, kind, repo, line)
  const job: Job = { id: `${kind}-${Date.now().toString(36)}`, kind, repo, started: Date.now(), done: false, code: null, out: `$ ${[cmd, ...args].map((a) => (/\s/.test(a) ? q(a) : a)).join(' ')}\n` }
  const p = spawn(cmd, args, { cwd, env: { ...process.env, PATH, ORCA: env.orca } })
  let timer: NodeJS.Timeout | null = null
  const tell = () => {
    if (timer) return
    timer = setTimeout(() => ((timer = null), onChange({ ...job })), 250)
  }
  const add = (b: Buffer) => {
    job.out = (job.out + b.toString()).slice(-MAX_OUT)
    tell()
  }
  p.stdout.on('data', add)
  p.stderr.on('data', add)
  p.on('error', (e) => add(Buffer.from(`\n${e.message}\n`)))
  p.on('close', (code) => {
    if (timer) clearTimeout(timer)
    timer = null
    job.done = true
    job.code = code ?? 1
    onChange({ ...job })
  })
  return job
}

// ---------- the Team view ----------

export type TeamMember = BotState & {
  /** bots/<folder>/avatar.svg as a data URL, when there is one. */
  avatar: string | null
  /** Its stations in this repo's table, in table order. */
  rows: (Station & { column: string })[]
}
export type LiveTable = {
  /** The saved table is what runs now: Nhịp reads it from the next tick (a local copy until main has it). */
  active: boolean
  /** Why a save cannot reach the runs at once (factory/ not on origin yet, or the engine is older). */
  note: string
}
export type TeamView = {
  repo: RepoInfo
  stages: readonly Stage[]
  /** The board's columns, left to right (factory/team.json, else the five stages). */
  columns: Column[]
  /** factory/team.json as read (or the defaults), and whether the file exists. */
  board: Board
  boardSaved: boolean
  bots: TeamMember[]
  /** Rows whose bot is not in the team (shown apart, so nothing goes missing). */
  orphans: (Station & { column: string })[]
  /** config.sh safety limits: shown, never edited here. */
  limits: { key: string; value: string }[]
  /** Fingerprint of stations.tsv as read; a save with an older one is refused. */
  hash: string
  /** Fingerprint of factory/team.json as read ('' when there is none). */
  boardHash: string
  /** Problems the table has now, as the Configure step would report them. */
  problems: string[]
  labels: readonly string[]
  efforts: readonly string[]
  colors: readonly string[]
  /** PLAYBOOK sections the table uses, and the precheck scripts in factory/bin, to pick from. */
  sections: string[]
  prechecks: string[]
  live: LiveTable
}

function avatarOf(env: Env, folder: string): string | null {
  const svg = read(path.join(env.src, 'bots', folder, 'avatar.svg'))
  return svg && svg.length < 16_384 ? `data:image/svg+xml;base64,${Buffer.from(svg).toString('base64')}` : null
}

export const BOARD_FILE = 'team.json'

/** factory/team.json, or the defaults: the plugin's team, the five stages, every station in its section's stage. */
export function boardOf(env: Env, repo: string): { board: Board; saved: boolean; text: string | null } {
  const text = read(path.join(repo, 'factory', BOARD_FILE))
  const dflt: Board = { bots: team(env), columns: DEFAULT_COLUMNS.map((c) => ({ ...c })), place: {} }
  if (text === null) return { board: dflt, saved: false, text }
  try {
    const j = JSON.parse(text)
    const board: Board = {
      bots: Array.isArray(j.bots) ? j.bots.map((b: Partial<TeamBot>) => ({ name: String(b.name ?? ''), folder: String(b.folder ?? slug(String(b.name ?? ''))), role: String(b.role ?? ''), purpose: String(b.purpose ?? '') })) : dflt.bots,
      columns: Array.isArray(j.columns) && j.columns.length ? j.columns.map((c: Partial<Column>) => ({ id: String(c.id ?? ''), name: String(c.name ?? ''), note: String(c.note ?? ''), color: String(c.color ?? 'blu') })) : dflt.columns,
      place: j.place && typeof j.place === 'object' ? Object.fromEntries(Object.entries(j.place).map(([k, v]) => [k, String(v)])) : {}
    }
    return { board, saved: true, text }
  } catch {
    return { board: dflt, saved: false, text }
  }
}

/** The names of this repository's team (factory/team.json when there is one), for the station checks. */
export function teamNames(env: Env, repo: string): string[] {
  return boardOf(env, repo).board.bots.map((b) => b.name)
}

function sectionsOf(repo: string, rows: Station[]): string[] {
  const set = new Set(rows.map((r) => r.section).filter((x) => x && x !== '-'))
  return [...set].sort()
}
function prechecksOf(repo: string): string[] {
  try {
    return fs.readdirSync(path.join(repo, 'factory', 'bin')).filter((f) => /^(has-|next-pr|stuck|solo)/.test(f) && f.endsWith('.sh')).sort()
  } catch {
    return []
  }
}

export async function teamView(env: Env, repo: string): Promise<TeamView> {
  const info = await repoInfo(repo)
  if (!info.ok) throw Object.assign(new Error(info.problem ?? 'not a usable repository'), { code: 'invalid_params' })
  if (!info.installed) throw Object.assign(new Error('install the factory first'), { code: 'invalid_params' })
  const table = readFactoryFile(repo, 'stations.tsv') ?? ''
  const { board, saved, text } = boardOf(env, repo)
  const rows = parseStations(table).map((r) => ({ ...r, column: columnOf(board, r.key, r.section) }))
  const names = board.bots.map((b) => b.name)
  const states = botStates(env, repo, board.bots)
  return {
    repo: info,
    stages: STAGES,
    columns: board.columns,
    board,
    boardSaved: saved,
    bots: states.map((b) => ({ ...b, avatar: avatarOf(env, b.folder), rows: rows.filter((r) => r.bot.toLowerCase() === b.name.toLowerCase()) })),
    orphans: rows.filter((r) => !names.some((n) => n.toLowerCase() === r.bot.toLowerCase())),
    limits: configValues([read(path.join(repo, 'factory', 'config.sh')), hasLocalConfig(repo) ? readFactoryFile(repo, 'config.sh') : ''].join('\n'), SAFETY_KEYS),
    hash: hashText(table),
    boardHash: text === null ? '' : hashText(text),
    problems: stationProblems(table, repo, names),
    labels: MODEL_LABELS,
    efforts: EFFORTS,
    colors: COLORS,
    sections: sectionsOf(repo, rows),
    prechecks: prechecksOf(repo),
    live: await liveTable(repo)
  }
}

export type StationChange = { ok: boolean; problems: string[]; diff: DiffLine[]; hash: string; conflict?: boolean; live?: LiveTable }

/** Checks one station's edit against the table as it is now, and with `apply` writes it. Refused when the file changed
 *  since the panel read it (`hash`), when the edit leaves the table with a problem, or when it changes nothing. */
export async function changeStation(env: Env, repo: string, key: string, edit: StationEdit, hash: string, apply: boolean): Promise<StationChange> {
  const before = readFactoryFile(repo, 'stations.tsv')
  if (before === null) return { ok: false, problems: ['install the factory first'], diff: [], hash: '' }
  if (hashText(before) !== hash)
    return { ok: false, conflict: true, problems: ['stations.tsv changed since the Team view read it; reload and edit again'], diff: [], hash: hashText(before) }
  const after = editStation(before, key, edit)
  const diff = lineDiff(before, after)
  const names = teamNames(env, repo)
  // Only problems on the edited row block the save: an old problem elsewhere is the Configure step's to fix.
  const row = diff.find((d) => d.kind === '+')?.line
  const problems = stationProblems(after, repo, names).filter((p) => !row || p.startsWith(`line ${row}:`))
  if (!diff.length) return { ok: false, problems: ['nothing changed'], diff, hash }
  if (problems.length || !apply) return { ok: !problems.length, problems, diff, hash }
  writeStations(repo, after)
  return { ok: true, problems: [], diff, hash: hashText(readFactoryFile(repo, 'stations.tsv') ?? ''), live: await applyLive(repo) }
}

export type TeamSave = { rows: RowEdit[]; board: Board; hash: string; boardHash: string }
export type TeamChange = {
  ok: boolean
  problems: string[]
  /** The change to the station table and to factory/team.json. */
  diff: DiffLine[]
  boardDiff: DiffLine[]
  hash: string
  boardHash: string
  conflict?: boolean
  live?: LiveTable
}

/** The board as written to team.json: stable key order, places only for stations that exist and differ from their default. */
export function boardText(board: Board, rows: RowEdit[]): string {
  const keys = new Set(rows.map((r) => r.key))
  const place: Record<string, string> = {}
  for (const r of rows) {
    const p = board.place[r.key]
    if (p && keys.has(r.key) && p !== columnOf({ columns: board.columns, place: {} }, r.key, r.section)) place[r.key] = p
  }
  const out = {
    bots: board.bots.map((b) => ({ name: b.name.trim(), folder: (b.folder || slug(b.name)).trim(), role: b.role.trim(), purpose: b.purpose.trim() })),
    columns: board.columns.map((c) => ({ id: c.id.trim(), name: c.name.trim(), note: c.note.trim(), color: c.color })),
    place
  }
  return JSON.stringify(out, null, 2) + '\n'
}

/** The whole Team board at once: the station rows (added, removed, changed), the team and the columns. Checks it all, shows the
 *  diffs, and with `apply` writes the stations (factory/local/stations.tsv) and factory/team.json, then hands the table to the running scheduler. */
export async function saveTeam(env: Env, repo: string, input: TeamSave, apply: boolean): Promise<TeamChange> {
  const before = readFactoryFile(repo, 'stations.tsv')
  const cur = boardOf(env, repo)
  const empty = { diff: [], boardDiff: [], hash: '', boardHash: '' }
  if (before === null) return { ok: false, problems: ['install the factory first'], ...empty }
  const curBoardHash = cur.text === null ? '' : hashText(cur.text)
  if (hashText(before) !== input.hash || curBoardHash !== input.boardHash)
    return { ok: false, conflict: true, problems: ['stations.tsv or team.json changed since the Team view read it; reload and edit again'], ...empty, hash: hashText(before), boardHash: curBoardHash }
  const problems: string[] = []
  const keys = new Set<string>()
  for (const r of input.rows) {
    const k = String(r.key ?? '').trim()
    if (!/^[a-z0-9][a-z0-9-]*$/.test(k)) problems.push(`station key "${k}" needs lowercase letters, digits or - (it names the lease and state files)`)
    if (keys.has(k)) problems.push(`station key ${k} is used twice`)
    keys.add(k)
    if (!String(r.name ?? '').trim()) problems.push(`station ${k} needs a name`)
  }
  problems.push(...boardProblems(input.board))
  let after = before
  try {
    after = writeTable(before, input.rows.map((r) => ({ ...r, key: String(r.key).trim() })))
  } catch (e) {
    problems.push(e instanceof Error ? e.message : String(e))
  }
  const names = input.board.bots.map((b) => b.name.trim())
  const diff = textDiff(before, after)
  const changed = new Set(diff.filter((d) => d.kind === '+').map((d) => d.line))
  // Rows the save writes must pass every check; an old problem on a row it keeps is the Configure step's to fix.
  for (const p of stationProblems(after, repo, names)) {
    const m = /^line (\d+):/.exec(p)
    if (!m || changed.has(Number(m[1]))) problems.push(p)
  }
  // A bot taken out of the team may not keep stations.
  for (const r of input.rows) if (!names.some((n) => n.toLowerCase() === String(r.bot).trim().toLowerCase()) && !problems.some((p) => p.includes(`bot ${String(r.bot).trim()} is not in the team`)))
    problems.push(`station ${r.key}: bot ${r.bot} is not in the team; give the station another bot or remove it`)
  const nextBoard = boardText(input.board, input.rows)
  // With no team.json yet, a board equal to the defaults is no change (the file is written only once something differs).
  const boardSame = (cur.text ?? boardText(cur.board, input.rows)) === nextBoard
  const boardDiff = boardSame ? [] : textDiff(cur.text ?? '', nextBoard).filter((d) => cur.text !== null || d.kind === '+')
  const hash = hashText(before)
  const boardHash = curBoardHash
  if (!diff.length && boardSame) return { ok: false, problems: ['nothing changed'], diff, boardDiff, hash, boardHash }
  if (problems.length || !apply) return { ok: !problems.length, problems, diff, boardDiff, hash, boardHash }
  if (diff.length) writeStations(repo, after)
  if (!boardSame) put(path.join(repo, 'factory', BOARD_FILE), nextBoard)
  return { ok: true, problems: [], diff, boardDiff, hash: hashText(readFactoryFile(repo, 'stations.tsv') ?? ''), boardHash: boardSame ? boardHash : hashText(nextBoard), live: await applyLive(repo) }
}

// ---------- handing a saved table to the running scheduler ----------

/** Nhịp runs factory/ from origin/<base>. A saved table that main does not have yet goes to `<git common dir>/factory/live/`:
 *  tick.sh reads `stations.tsv` there from its next tick, as long as main's table is still the one named in `stations.base`
 *  (the blob it was saved over). Once main has the same table, or main's table moves on, tick.sh drops the copy. */
export const LIVE_DIR = 'live'

async function liveFiles(repo: string): Promise<{ dir: string; base: string | null; table: string | null; remote: string } | null> {
  const st = await stateDir(repo)
  if (!st) return null
  const head = await run('git', ['-C', repo, 'symbolic-ref', '--quiet', '--short', 'refs/remotes/origin/HEAD'])
  const remote = head.code ? 'origin/main' : head.out
  return { dir: path.join(st, LIVE_DIR), ...(await mainTable(repo, remote)), remote }
}

/** The table main runs (its default with its factory/local/ over it, by its own local.py) and the hash tick.sh knows it by. */
async function mainTable(repo: string, remote: string): Promise<{ base: string | null; table: string | null }> {
  const show = (f: string) => {
    try {
      return execFileSync('git', ['-C', repo, 'show', `${remote}:factory/${f}`], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], timeout: 15_000 })
    } catch {
      return null
    }
  }
  let table = show('stations.tsv')
  if (table === null) return { base: null, table: null }
  const own = show('local/stations.tsv')
  const py = own !== null && show('bin/tick.sh')?.includes('local.py') ? show('bin/local.py') : null
  if (own !== null && py !== null) {
    const t = fs.mkdtempSync(path.join(os.tmpdir(), 'bf-main-'))
    try {
      put(path.join(t, 'stations.tsv'), table)
      put(path.join(t, 'local', 'stations.tsv'), own)
      put(path.join(t, 'moved.tsv'), show('moved.tsv') ?? '')
      put(path.join(t, 'bin', 'local.py'), py)
      table = python([path.join(t, 'bin', 'local.py'), 'stations'])
    } catch {
      /* tick.sh cannot read it either and runs its last good table */
    } finally {
      fs.rmSync(t, { recursive: true, force: true })
    }
  }
  const bytes = Buffer.from(table)
  return { base: createHash('sha1').update(`blob ${bytes.length}\0`).update(bytes).digest('hex'), table }
}

export async function applyLive(repo: string): Promise<LiveTable> {
  const lf = await liveFiles(repo)
  const table = readFactoryFile(repo, 'stations.tsv')
  if (!lf || table === null) return { active: false, note: 'not a git repository' }
  if (!lf.base) {
    fs.rmSync(lf.dir, { recursive: true, force: true })
    return { active: false, note: `factory/ is not on ${lf.remote} yet: the scheduler is not running it. Commit and push factory/, then Go live.` }
  }
  if (lf.table?.trim() === table.trim()) {
    fs.rmSync(lf.dir, { recursive: true, force: true })
    return { active: true, note: `the same as ${lf.remote}` }
  }
  put(path.join(lf.dir, 'stations.tsv'), table)
  put(path.join(lf.dir, 'stations.base'), lf.base + '\n')
  return liveTable(repo)
}

/** Synchronous callers (file.save) start the hand-over and do not wait for it. */
function applyLiveSync(repo: string): void {
  void applyLive(repo).catch(() => undefined)
}

export async function liveTable(repo: string): Promise<LiveTable> {
  const lf = await liveFiles(repo)
  if (!lf) return { active: false, note: 'not a git repository' }
  if (!lf.base) return { active: false, note: `factory/ is not on ${lf.remote} yet` }
  const copy = read(path.join(lf.dir, 'stations.tsv'))
  const table = readFactoryFile(repo, 'stations.tsv')
  if (table !== null && lf.table?.trim() === table.trim()) return { active: true, note: `the same as ${lf.remote}` }
  if (copy === null) return { active: false, note: `stations.tsv differs from ${lf.remote}; save it here to run it now` }
  if (table !== null && copy !== table) return { active: false, note: 'stations.tsv was changed outside the Team view; save it here to run it now' }
  // The copy runs only on an engine whose tick.sh reads it.
  const tick = await run('git', ['-C', repo, 'show', `${lf.remote}:factory/bin/tick.sh`])
  if (!tick.code && !tick.out.includes('live/stations.tsv'))
    return { active: false, note: `saved, but the engine on ${lf.remote} is older and reads only main's table: update the factory (install.sh) and merge it once` }
  return { active: true, note: `running from the next tick (within 5 minutes); not in ${lf.remote} yet: commit factory/ to keep it` }
}

// ---------- opening the Team view from elsewhere ----------

/** Where Bot Metrics (or anything else on this machine) leaves "show this bot" for the Team view:
 *  `<git common dir>/factory/team-focus.json` = `{ "bot": "Dinesh", "at": <ms> }`. Read once, then removed. */
export const FOCUS_FILE = 'team-focus.json'
const FOCUS_MS = 5 * 60_000

export async function takeFocus(repos: string[], now = Date.now()): Promise<{ repo: string; bot: string | null } | null> {
  let best: { repo: string; bot: string | null; at: number; file: string } | null = null
  for (const repo of repos) {
    const st = await stateDir(repo)
    if (!st) continue
    const file = path.join(st, FOCUS_FILE)
    const raw = read(file)
    if (raw === null) continue
    try {
      const j = JSON.parse(raw)
      const at = Number(j.at)
      if (now - at <= FOCUS_MS && (!best || at > best.at)) best = { repo, bot: typeof j.bot === 'string' ? j.bot.slice(0, 60) : null, at, file }
      else if (now - at > FOCUS_MS) fs.rmSync(file, { force: true })
    } catch {
      fs.rmSync(file, { force: true })
    }
  }
  if (!best) return null
  fs.rmSync(best.file, { force: true })
  return { repo: best.repo, bot: best.bot }
}

/** Shows one of this plugin's panels with `orca plugin open`, the one way Orca offers to show a panel from outside
 *  it. The plugin's key comes from `orca plugin list` (an installed copy and a development folder differ). */
export async function openPanel(env: Env, panel: string): Promise<{ opened: boolean; detail: string }> {
  const list = await run(env.orca, ['plugin', 'list', '--json'])
  let key = ''
  try {
    const j = JSON.parse(list.out)
    const plugins: { pluginKey?: string; status?: string; panels?: { id?: string }[] }[] = j.result?.plugins ?? j.plugins ?? []
    const mine = plugins.filter((p) => typeof p.pluginKey === 'string' && /(^|\.)bot-factory$/.test(p.pluginKey) && (p.panels ?? []).some((x) => x.id === panel))
    key = (mine.find((p) => p.status === 'enabled') ?? mine[0])?.pluginKey ?? ''
  } catch {
    /* Orca not reachable */
  }
  if (!key) return { opened: false, detail: 'Bot Factory is not installed in this Orca, or Orca is not reachable.' }
  const r = await run(env.orca, ['plugin', 'open', key, '--panel', panel, '--json'])
  return { opened: r.code === 0, detail: r.code === 0 ? key : r.out.slice(0, 300) }
}
