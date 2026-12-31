// The Bot Factory panel: six steps from an empty repository to a running bot team.
// No build step: Orca strips the types and compiles the JSX when the panel loads.
import {
  atom, Badge, Button, Callout, Card, CodeView, Heading, KeyValue, plugin, read, Row, Select, set, Stack, Tab, Table, Tabs,
  Text, Textarea, type PanelContext
} from 'orca'
import type { BotState, Check, Editable, Job, JobKind } from './core'
import type { Overview } from './protocol'
import type { Choice } from './release'

const repo = atom('repo', '', { persist: 'plugin' })
const line = atom('line', 'dev', { persist: 'plugin' })
const repos = atom<{ name: string; path: string }[]>([])
const view = atom<Overview | null>(null)
const machine = atom<Check[] | null>(null)
const tab = atom<Editable>('config.sh')
const text = atom<string | null>(null)
const dirty = atom(false)
const problems = atom<string[]>([])
const saved = atom('')
const prompt = atom('')
const souls = atom('')
const error = atom('')
const busy = atom(false)
const teamNote = atom('')
const updateNote = atom('')

async function call<T>(f: () => Promise<T>): Promise<T | null> {
  set(error, '')
  try {
    return await f()
  } catch (e) {
    set(error, e instanceof Error ? e.message : String(e))
    return null
  }
}

async function refresh(): Promise<void> {
  const r = read(repo)
  const o = await call(() => plugin.request('overview.get', { repo: r }))
  if (o) set(view, o)
}

async function loadFile(name: Editable): Promise<void> {
  set(tab, name)
  set(problems, [])
  set(saved, '')
  const r = read(repo)
  if (!r || !read(view)?.repo?.installed) return set(text, null)
  const f = await call(() => plugin.request('file.get', { repo: r, name }))
  set(text, f?.text ?? null)
  set(dirty, false)
}

async function choose(path: string): Promise<void> {
  set(repo, path)
  set(prompt, '')
  set(souls, '')
  await refresh()
  await loadFile(read(tab))
}

async function start(kind: JobKind): Promise<void> {
  set(busy, true)
  await call(() => plugin.request('job.start', { repo: read(repo), kind, line: read(line) }))
  set(busy, false)
  await refresh()
}

async function update(): Promise<void> {
  set(busy, true)
  set(updateNote, '')
  const r = await call(() => plugin.request('update.start', { repo: read(repo) }))
  set(updateNote, r?.detail ?? '')
  set(busy, false)
  await refresh()
}

async function later(skip: boolean): Promise<void> {
  const r = await call(() => plugin.request('update.later', { repo: read(repo), skip }))
  if (r) set(updateNote, skip ? 'You will not hear about this version again.' : 'You will be reminded tomorrow.')
  await refresh()
}

async function save(): Promise<void> {
  const r = await call(() => plugin.request('file.save', { repo: read(repo), name: read(tab), text: read(text) ?? '' }))
  if (!r) return
  set(problems, r.problems)
  if (r.ok) (set(dirty, false), set(saved, `Saved ${read(tab)}.`))
}

export function setup(ctx: PanelContext): void {
  ctx.subscriptions.push(
    plugin.on('job.changed', (j) => {
      const v = read(view)
      if (!v || j.repo !== read(repo)) return
      set(view, { ...v, jobs: [...v.jobs.filter((x) => x.id !== j.id), j] })
      if (j.done) void refresh().then(() => (['install', 'update', 'auto', 'back'].includes(j.kind) ? loadFile(read(tab)) : undefined))
    })
  )
  void plugin.request('repos.list').then((r) => set(repos, r.repos))
  void plugin.request('checks.get').then((r) => set(machine, r.checks))
  void refresh().then(() => loadFile(read(tab)))
}

function lastJob(...kinds: JobKind[]): Job | undefined {
  return read(view)?.jobs.filter((j) => kinds.includes(j.kind)).slice(-1)[0]
}

function JobOut({ kind, also = [] }: { kind: JobKind; also?: JobKind[] }) {
  const j = lastJob(kind, ...also)
  if (!j) return null
  return (
    <Stack gap="xs">
      <Row gap="xs">
        <Badge tone={!j.done ? 'accent' : j.code === 0 ? 'success' : [3, 4, 5].includes(j.code ?? 1) ? 'warning' : 'danger'}>{!j.done ? 'running' : j.code === 0 ? 'done' : j.code === 3 ? 'waits in a pull request' : j.code === 4 ? 'postponed' : j.code === 5 ? 'needs you' : `failed (${j.code})`}</Badge>
      </Row>
      <CodeView code={j.out} language="shell" maxHeight="sm" wrap label={`${j.kind} output`} />
    </Stack>
  )
}

function Step({ n, title, state, children }: { n: number; title: string; state: 'done' | 'todo' | 'blocked' | 'warn'; children?: unknown }) {
  const tone = state === 'done' ? 'success' : state === 'warn' ? 'warning' : state === 'blocked' ? 'neutral' : 'accent'
  const word = state === 'done' ? 'done' : state === 'warn' ? 'check' : state === 'blocked' ? 'waiting' : 'to do'
  return (
    <Card>
      <Stack gap="sm">
        <Row justify="between">
          <Heading level={3}>{`${n}. ${title}`}</Heading>
          <Badge tone={tone}>{word}</Badge>
        </Row>
        {children as never}
      </Stack>
    </Card>
  )
}

function Machine() {
  const list = read(machine)
  const need = list?.filter((c) => !c.ok && !c.optional) ?? []
  return (
    <Step n={1} title="This machine" state={!list ? 'todo' : need.length ? 'warn' : 'done'}>
      {list ? (
        <KeyValue items={list.map((c) => ({ label: c.label + (c.optional ? ' (optional)' : ''), value: c.ok ? c.detail : `${c.detail}${c.fix ? ' — ' + c.fix : ''}`, tone: c.ok ? 'success' : c.optional ? 'neutral' : 'danger' }))} />
      ) : (
        <Text muted>Checking…</Text>
      )}
      <Row>
        <Button variant="ghost" size="sm" icon="refresh" onPress={() => plugin.request('checks.get').then((r) => set(machine, r.checks))}>Check again</Button>
      </Row>
    </Step>
  )
}

function Install() {
  const v = read(view)
  const info = v?.repo
  const ready = Boolean(info?.ok)
  // On origin/<base> already: Update changes what runs. Before that, install.sh only fills the checkout.
  const onBase = info?.running !== null && info?.running !== undefined
  return (
    <Step n={2} title="Install into the repository" state={!ready ? 'blocked' : info?.installed ? (info.missing.length ? 'warn' : 'done') : 'todo'}>
      {info?.problem ? <Callout tone="warning">{info.problem}</Callout> : null}
      {info?.ok ? (
        <KeyValue items={[
          { label: 'GitHub', value: info.slug, code: true },
          { label: 'Base branch', value: info.base ?? 'unknown (no origin/HEAD)' },
          { label: 'Factory', value: info.installed ? (info.installed.managed ? `engine ${info.installed.engine}, line ${info.installed.line}` : `its own factory/ (line ${info.installed.line})`) : 'not installed', tone: info.installed ? 'success' : 'neutral' }
        ]} />
      ) : null}
      {info?.installed && !info.installed.managed ? (
        <Callout tone="neutral" title="Kept as it is">This repository has its own factory/, not one Bot Factory installed, so the panel never overwrites it. The other steps still work.</Callout>
      ) : null}
      {info?.missing.length ? (
        <Callout tone="warning" title="The dev line also needs">
          {info.missing.join(', ')}: a build-and-test script the gate runs, the notes every bot reads first, and the issue template.
        </Callout>
      ) : null}
      {v?.update.ready && !v.update.skipped ? (
        <Callout tone="accent" title={`Version ${v.update.version} is ready`}>
          {[...v.update.news.map((n) => `${n.version}: ${n.security ? 'Security fix. ' : ''}${n.summary}`), `This repository runs ${info?.running || 'an earlier version'}. Update waits for running work to finish, then pushes one commit to origin/${info?.base ?? 'main'} that touches only factory/. What you changed is kept.`].join('\n')}
        </Callout>
      ) : null}
      {v?.update.waiting ? <Callout tone="warning">{v.update.waiting}</Callout> : null}
      <Row gap="sm" align="end">
        <Select label="Line" value={read(line)} options={(v?.lines ?? ['dev']).map((l) => ({ value: l, label: l }))} onChange={(x) => set(line, x)} />
        <Button icon="download" disabled={!ready || read(busy) || (info?.installed ? !info.installed.managed : false)} onPress={() => (onBase ? update() : start('install'))}>{info?.installed ? 'Update' : 'Install'}</Button>
        {onBase ? <Button variant="outline" disabled={read(busy)} onPress={() => start('preview')}>Preview</Button> : null}
        {onBase && v?.update.back ? <Button variant="outline" disabled={read(busy)} onPress={() => start('back')}>{`Go back to ${v.update.back}`}</Button> : null}
      </Row>
      {v?.update.ready && !v.update.skipped ? (
        <Row gap="sm">
          <Button size="sm" variant="ghost" onPress={() => later(false)}>Remind me tomorrow</Button>
          <Button size="sm" variant="ghost" onPress={() => later(true)}>Skip this version</Button>
        </Row>
      ) : null}
      {read(updateNote) ? <Text size="sm">{read(updateNote)}</Text> : null}
      <Text muted size="xs">Copies the engine and the line into factory/. What you change lives in factory/local/, which an update never writes over.</Text>
      {onBase ? (
        <Select label="When there is a new version" value={v?.update.choice ?? 'tell'} options={[
          { value: 'tell', label: 'Tell me' },
          { value: 'auto', label: 'Update by itself when it touches nothing I changed' },
          { value: 'off', label: 'Do nothing' }
        ]} onChange={async (x) => {
          const r = await call(() => plugin.request('update.choose', { repo: read(repo), choice: x as Choice }))
          const now = read(view)
          if (r && now) set(view, { ...now, update: { ...now.update, choice: r.choice } })
        }} />
      ) : null}
      <JobOut kind={onBase ? 'update' : 'install'} also={onBase ? ['auto', 'preview', 'back'] : []} />
    </Step>
  )
}

function Configure() {
  const v = read(view)
  const installed = Boolean(v?.repo?.installed)
  const t = read(text)
  const tests = lastJob('tests')
  return (
    <Step n={3} title="Configure and test" state={!installed ? 'blocked' : tests?.done && tests.code === 0 ? 'done' : 'todo'}>
      {installed ? (
        <Stack gap="sm">
          <Tabs label="File" value={read(tab)} onChange={(x) => loadFile(x as Editable)}>
            <Tab value="config.sh" label="config.sh" />
            <Tab value="stations.tsv" label="stations.tsv" />
          </Tabs>
          <Textarea label={`${read(tab)} contents`} labelHidden rows={14} value={t ?? ''} onChange={(x) => (set(text, x), set(dirty, true), set(saved, ''))} />
          {read(problems).length ? <Callout tone="danger" title="Not saved">{read(problems).join('\n')}</Callout> : null}
          <Row gap="sm">
            <Button size="sm" icon="check" disabled={!read(dirty)} onPress={save}>Save</Button>
            <Button size="sm" variant="outline" icon="play" disabled={read(busy) || read(dirty)} onPress={() => start('tests')}>Run tests</Button>
            {read(saved) ? <Text tone="success" size="sm">{read(saved)}</Text> : null}
          </Row>
          <Text muted size="xs">
            config.sh: your settings, only what differs from the default (time zone, chat language, shared build folder). stations.tsv: one row per station, tab separated: which bot, which models in order, the schedule; what you change is saved in factory/local/. Without Codex, remove the codex: models.
          </Text>
          <JobOut kind="tests" />
        </Stack>
      ) : (
        <Text muted>Install first.</Text>
      )}
    </Step>
  )
}

function soulWord(b: BotState): string {
  if (!b.home) return 'not in Orca'
  return b.soul === 'factory' ? 'factory soul' : b.soul === 'old' ? 'older soul' : 'own soul'
}

function Bots() {
  const v = read(view)
  const bots = v?.bots ?? []
  const missing = bots.filter((b) => !b.home)
  const lead = bots.find((b) => b.coordinator)
  const noSoul = bots.filter((b) => b.home && b.soul !== 'factory')
  return (
    <Step n={4} title="The bot team" state={!missing.length && !noSoul.length && bots.length ? 'done' : 'todo'}>
      <Table
        label="Bots"
        maxHeight="md"
        columns={[
          { key: 'name', label: 'Bot', width: 'sm' },
          { key: 'role', label: 'Job' },
          { key: 'state', label: 'State', width: 'sm' },
          { key: 'stations', label: 'Stations' }
        ]}
        rows={bots.map((b) => ({ key: b.name, cells: { name: b.coordinator ? `${b.name} (coordinator)` : b.name, role: [b.role, b.job].filter(Boolean).join(': '), state: soulWord(b), stations: b.stations.join(', ') || '-' } }))}
      />
      {lead ? <Text size="sm">{`You only need to talk to ${lead.name}, the coordinator, who gets the work to the other bots. Open any other bot's chat to check its work or ask for a change.`}</Text> : null}
      {missing.length ? (
        <Stack gap="xs">
          <Text size="sm">
            Orca lets only you create bots. Copy this into any bot's chat: it offers {missing.length} card{missing.length > 1 ? 's' : ''}, and you press Create bot on each.
          </Text>
          <Row>
            <Button size="sm" variant="outline" icon="bot" onPress={() => plugin.request('bots.prompt').then((r) => set(prompt, r.prompt))}>Show the prompt</Button>
          </Row>
          {read(prompt) ? <CodeView code={read(prompt)} language="text" wrap maxHeight="md" label="Prompt for a bot chat" /> : null}
        </Stack>
      ) : null}
      <Row gap="sm">
        <Button size="sm" icon="file-text" disabled={!noSoul.length} onPress={async () => {
          const r = await call(() => plugin.request('bots.applySouls', { repo: v?.repo?.installed ? read(repo) : '' }))
          if (r) set(souls, r.applied.length ? `Wrote the factory soul for ${r.applied.join(', ')} (one you edited is kept beside it as SOUL.orig.md).` : 'Nothing to change.')
          await refresh()
        }}>Apply souls</Button>
        <Button size="sm" variant="ghost" icon="refresh" onPress={refresh}>I created them</Button>
        <Button size="sm" variant="outline" icon="blocks" disabled={!v?.repo?.installed} onPress={async () => {
          const r = await call(() => plugin.request('team.open'))
          set(teamNote, r && !r.opened ? r.detail : '')
        }}>Open the Team view</Button>
      </Row>
      {read(souls) ? <Text size="sm" tone="success">{read(souls)}</Text> : null}
      {read(teamNote) ? <Text size="sm" tone="warning">{read(teamNote)}</Text> : null}
      <Text muted size="xs">The Team view shows every bot by stage, with each station's schedule and models, and changes one station at a time after showing the diff.</Text>
    </Step>
  )
}

function GitHub() {
  const v = read(view)
  const installed = Boolean(v?.repo?.installed)
  const j = lastJob('github')
  return (
    <Step n={5} title="GitHub labels and board" state={!installed ? 'blocked' : j?.done && j.code === 0 ? 'done' : 'todo'}>
      <Text size="sm">Creates the factory:* labels, and for the dev line the project board and the pinned digest issue. Needs gh with the project scope.</Text>
      <Row>
        <Button size="sm" icon="globe" disabled={!installed || read(busy)} onPress={() => start('github')}>Set up GitHub</Button>
      </Row>
      <JobOut kind="github" />
    </Step>
  )
}

function GoLive() {
  const v = read(view)
  const info = v?.repo
  const lv = v?.live
  const installed = Boolean(info?.installed)
  const needPush = Boolean(info?.uncommitted || info?.notPushed)
  const on = Boolean(lv?.automation && lv.enabled)
  return (
    <Step n={6} title="Go live" state={!installed ? 'blocked' : on && !lv?.paused ? 'done' : needPush ? 'warn' : 'todo'}>
      {installed && needPush ? (
        <Stack gap="xs">
          <Text size="sm">Station runs work from origin/{info?.base ?? 'main'}, so commit and push factory/ first:</Text>
          <CodeView code={`git -C ${info?.path} add factory\ngit -C ${info?.path} commit -m "Add the bot factory"\ngit -C ${info?.path} push`} language="shell" label="Commit and push" />
        </Stack>
      ) : null}
      {lv ? (
        <KeyValue items={[
          { label: 'Scheduler', value: lv.automation ? (lv.enabled ? 'on' : 'turned off in Orca') : 'not created', tone: on ? 'success' : 'neutral' },
          { label: 'Paused', value: lv.paused ? 'yes' : 'no', tone: lv.paused ? 'warning' : 'neutral' },
          { label: 'Last tick', value: lv.lastTick ?? '-' }
        ]} />
      ) : null}
      <Row gap="sm">
        <Button icon="rocket" disabled={!installed || needPush || read(busy)} onPress={() => start('golive')}>{lv?.automation ? 'Set up again' : 'Go live'}</Button>
        {lv?.automation ? (
          <Button variant="outline" icon={lv.paused ? 'play' : 'pause'} onPress={async () => {
            const r = await call(() => plugin.request('live.pause', { repo: read(repo), paused: !lv.paused }))
            if (r && read(view)) set(view, { ...read(view)!, live: r })
          }}>{lv.paused ? 'Resume' : 'Pause'}</Button>
        ) : null}
      </Row>
      <Text muted size="xs">Creates one Orca automation, "{info?.name ?? 'repo'} · Nhịp", on Laurie, every 5 minutes. It starts each station's run when there is work, and costs no tokens when there is none.</Text>
      <JobOut kind="golive" />
    </Step>
  )
}

export default function Panel() {
  const list = read(repos)
  const current = read(repo)
  const options = [...list.map((r) => ({ value: r.path, label: r.name })), ...(current && !list.some((r) => r.path === current) ? [{ value: current, label: current }] : [])]
  return (
    <Stack gap="md">
      <Row justify="between">
        <Heading>Bot Factory</Heading>
        <Button variant="ghost" size="sm" icon="refresh" onPress={refresh}>Refresh</Button>
      </Row>
      <Select label="Repository" placeholder="Choose a repository Orca knows" value={current || undefined} options={options} onChange={choose} />
      {read(error) ? <Callout tone="danger" title="That did not work">{read(error)}</Callout> : null}
      <Machine />
      <Install />
      <Configure />
      <Bots />
      <GitHub />
      <GoLive />
      <Text muted size="xs">Runs this repository's scripts on this machine as you. Nothing is created in Orca or on GitHub until you press a button.</Text>
    </Stack>
  )
}
