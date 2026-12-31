// The Board, Bot map and Threads tabs: what a chat's state is, which task it belongs to, and which chat a press opens or closes.
import * as fs from 'node:fs'
import * as path from 'node:path'
import { assert, mockHost, mountWorker, test } from 'orca/testing'
import { git, makeMachine } from './fixture'
import { boardTasks, cardsOf, currentMilestone, finishedRuns, mergedCards, nowView, openFor, taskOf, threadOf, type Chat, type RunLine } from './now'
import { activateWith } from './worker'

const NOW = Date.parse('2026-12-30T12:00:00Z')
const H = 3_600_000
const LEASE = NOW / 1000 - 7200 // the default chat was last used an hour after this
const chat = (o: Partial<Chat>): Chat => ({ id: 'c', title: 'Talk', lastActivityAt: NOW - H, lastAsked: null, lastSaid: null, lastTurn: { state: 'settled', outcome: 'success' }, home: false, closed: false, ...o })
const runChat = (o: Partial<Chat> = {}, station = 'builder-opus', repo = '/w/app') =>
  chat({ title: 'app · Build (Opus) · 30/12 11:00 run 1', lastAsked: `Project: app (${repo}, GitHub acme/app). Station: ${station}. Follow ${repo}/factory/RUN.md. Lease: build-opus:${LEASE}. Start`, ...o })
const line = (minutes: number, station: string, ref: string, outcome = 'claimed', rounds?: number): RunLine => ({ time: new Date(LEASE * 1000 + minutes * 60_000).toISOString(), station, ref, outcome, ...(rounds === undefined ? {} : { rounds }) })
const state = (c: Chat) => { const t = threadOf(c, 'Dinesh', '/w/app', [], NOW); return t && t.state }

test('the state of a chat', () => {
  assert.equal(state(chat({ lastTurn: { state: 'open' }, lastActivityAt: NOW - 60_000 })), 'working')
  assert.equal(state(chat({})), 'answered')
  assert.equal(state(chat({ lastActivityAt: NOW - 80 * H })), 'unused')
  assert.equal(state(chat({ lastTurn: { state: 'settled', outcome: 'failure' } })), 'stuck')
  assert.equal(state(chat({ closed: true })), 'done')
  assert.equal(state(runChat()), 'done')
  assert.equal(state(runChat({ lastTurn: { state: 'settled', outcome: 'failure' } })), 'stuck')
  assert.equal(state(runChat({ lastTurn: { state: 'open' }, lastActivityAt: NOW - 5 * H })), 'stuck')
  assert.equal(state(chat({ home: true })), null)
})

test('runs of another project are left out, talks are not', () => {
  assert.equal(state(runChat({}, 'builder-opus', '/w/other')), null)
  assert.equal(state(chat({ title: 'other · Review nhanh run 3' })), null)
  assert.equal(state(chat({ title: 'Watch: app disk low run 3' })), 'done')
  assert.equal(state(chat({ title: 'other: a question' })), 'answered')
})

test('a chat belongs to a task only when a record says so', () => {
  assert.equal(taskOf(chat({ title: 'Design #407: one section' }), []), 407)
  assert.equal(taskOf(chat({ title: 'Check PR 747' }), []), 747)
  assert.equal(taskOf(chat({ title: 'Review #1 and #2' }), []), null)
  assert.equal(taskOf(runChat(), [line(5, 'builder-opus', 'issue#12'), line(50, 'builder-opus', 'pr#13', 'opened')]), 12)
  assert.equal(taskOf(runChat({}, 'checker'), [line(5, 'check', 'pr#13', 'pass')]), 13)
  // Another lane worked beside it: two tasks fit, so none is named.
  assert.equal(taskOf(runChat(), [line(5, 'builder-opus', 'issue#12'), line(6, 'builder-opus', 'issue#14')]), null)
  assert.equal(taskOf(runChat(), [line(-5, 'builder-opus', 'issue#12'), line(5, 'builder-opus', 'issue#15', 'skipped'), line(5, 'triage', 'issue#16')]), null)
})

test('only finished runs are closed in one press', () => {
  const of = (c: Chat) => threadOf(c, 'Dinesh', '/w/app', [], NOW)!
  const list = [of(runChat({ id: 'old', lastActivityAt: NOW - 2 * H })), of(runChat({ id: 'fresh', lastActivityAt: NOW - H / 2 })), of(chat({ id: 'talk', lastActivityAt: NOW - 900 * H })), of(runChat({ id: 'busy', lastTurn: { state: 'open' }, lastActivityAt: NOW })), of(runChat({ id: 'gone', closed: true, lastActivityAt: NOW - 9 * H }))]
  assert.deepEqual(finishedRuns(list, NOW).map((t) => t.id), ['old'])
})

const TASKS = [
  { ref: 'issue#12', title: 'Menu', url: 'https://github.com/acme/app/issues/12', milestone: 'M1', stage: 'building', pr: 13, stuck: [], reason: null },
  { ref: 'issue#20', title: 'Pay', url: 'javascript:alert(1)', milestone: null, stage: 'needs-human', pr: 0, stuck: ['needs-human-old'], reason: 'stage:needs-human' },
  { ref: 'issue#21', title: 'Sync', url: '', milestone: null, stage: 'parked', pr: 0, stuck: ['parked'], reason: 'builder-opus:claimed' },
  { ref: 'issue#22', title: 'Wait', url: '', milestone: null, stage: 'idea', pr: 0, stuck: ['dep-stuck'], reason: 'waits for stuck #21' }
]
const BOARD = JSON.stringify({ schema: 'bot-board/1', time: new Date(NOW).toISOString(), tasks: TASKS, milestones: [{ title: 'M2', due: '2027-02-01', open: 3, closed: 0 }, { title: 'M1', due: '2027-01-02', open: 2, closed: 5 }, { title: 'M0', due: '2026-12-01', open: 0, closed: 9 }, { title: 'Later', due: null, open: 90, closed: 0 }] })

test('cards: column, holder, words and rounds', () => {
  const b = boardTasks(BOARD)!
  const working = { ...threadOf(runChat({ lastTurn: { state: 'open' }, lastActivityAt: NOW }), 'Jared', '/w/app', [line(5, 'builder-opus', 'issue#12')], NOW)! }
  const cards = cardsOf(b.tasks, [{ bot: 'dinesh', section: 'builder-opus' }], [working], [line(1, 'check', 'pr#13', 'changes', 1)], ['Dinesh', 'Monica', 'Jared'])
  assert.deepEqual(cards.map((c) => [c.number, c.col, c.bot, c.doing, c.tone, c.rounds]), [
    [12, 'build', 'Jared', 'Working on it now', 'run', 1], [20, 'build', 'Monica', 'Needs your decision', 'needs', 0],
    [21, 'build', 'Monica', 'Parked after its check rounds', 'stuck', 0], [22, 'idea', 'Monica', 'Waits for #21, which is stuck', 'stuck', 0]])
  assert.equal(cards[1].url, '')
  const ready = [{ ...b.tasks[0], stage: 'ready', stuck: ['no-lane'] }]
  const words = (byPack: boolean) => cardsOf(ready, [], [], [], [], byPack).map((c) => [c.doing, c.tone])[0]
  assert.deepEqual([words(false), words(true)], [['Needs your design:ok', 'needs'], ['Waits for its milestone to be approved', '']])
  assert.equal(currentMilestone(b.milestones)!.title, 'M1')
  assert.equal(boardTasks('{'), null)
  const merged = mergedCards([line(1, 'shipper', 'pr#30', 'merged'), line(2, 'shipper', 'pr#31', 'merged'), line(-60 * 24 * 9, 'shipper', 'pr#5', 'merged')], ['Smoother voice (#30)'], 'Laurie', NOW, 'acme/app')
  assert.deepEqual(merged.map((c) => [c.number, c.title]), [[31, 'Pull request 31'], [30, 'Smoother voice']])
})

/** The made-up machine with the factory installed, a board, a run log, and an orca that keeps chats in a file. */
async function machine(chats: Record<string, Chat[]>) {
  const m = makeMachine()
  const host = mockHost({ results: { 'project.list': { projects: [{ id: 'p', name: 'app', kind: 'git', hostId: null, path: m.repo }], truncated: false } } })
  const worker = await mountWorker({ default: (orca) => activateWith(orca, m.env) }, { host })
  await worker.request('job.start', { repo: m.repo, kind: 'install', line: 'dev' })
  for (let i = 0; i < 200 && !worker.posts.some((p) => (p.payload as { done: boolean }).done); i++) await new Promise((r) => setTimeout(r, 50))
  const st = path.join(m.repo, '.git', 'factory')
  fs.mkdirSync(st, { recursive: true })
  fs.writeFileSync(path.join(st, 'board.json'), BOARD)
  const db = path.join(m.root, 'chats.json')
  fs.writeFileSync(db, JSON.stringify(chats))
  const log = path.join(m.root, 'orca.log')
  // `keep` ids are the ones Orca leaves open because they are in use.
  fs.writeFileSync(m.env.orca, `#!/usr/bin/env node
const fs = require('fs'), a = process.argv.slice(2), db = JSON.parse(fs.readFileSync(${JSON.stringify(db)}, 'utf8'))
const bot = a[a.indexOf('--bot') + 1], mine = db[bot] || [], out = (o) => console.log(JSON.stringify(o))
if (a[0] !== 'bot') out({ ok: true, result: { automations: [] } })
else if (a[2] === 'open') { fs.appendFileSync(${JSON.stringify(log)}, a.slice(2).join(' ') + '\\n'); const c = mine.find((x) => x.id === a[3]); if (!c || c.id === 'broken') { out({ ok: false, error: { message: 'chat is gone' } }); process.exit(1) } out({ ok: true }) }
else if (a[2] === 'close') { fs.appendFileSync(${JSON.stringify(log)}, a.slice(2).join(' ') + '\\n'); for (const c of mine) if (a.includes(c.id) && !c.id.startsWith('keep')) c.closed = true; fs.writeFileSync(${JSON.stringify(db)}, JSON.stringify(db)); out({ ok: true }) }
else out({ ok: true, result: { chats: mine.filter((c) => a.includes('--all') || !c.closed) } })
`)
  fs.chmodSync(m.env.orca, 0o755)
  return { ...m, st, worker, calls: () => (fs.existsSync(log) ? fs.readFileSync(log, 'utf8').trim().split('\n') : []), end: async () => { await worker.deactivate(); fs.rmSync(m.root, { recursive: true, force: true }) } }
}

test('a press opens the right chat of the right bot', async () => {
  const now = Date.now()
  const t = (o: Partial<Chat>) => chat({ lastActivityAt: now - H, ...o })
  const busy = { lastTurn: { state: 'open' }, lastActivityAt: now }
  const m = await machine({
    Dinesh: [t({ id: 'home', title: 'Home', home: true }), t({ id: 'a', title: 'Fix #12', ...busy }), t({ id: 'b', title: 'Fix #20', closed: true }), t({ id: 'broken', title: 'Fix #22' })],
    Laurie: [t({ id: 'lhome', title: 'Home', home: true })]
  })
  try {
    const open = async (want: Parameters<typeof openFor>[2]) => { const n = m.calls().length; const r = await openFor(m.env, m.repo, want); return [r.opened, m.calls().slice(n).join('|'), r.detail] }
    // Its one running thread; an idle bot: the main chat.
    assert.deepEqual(await open({ bot: 'Dinesh' }), [true, 'open a --bot Dinesh --focus --json', 'Opened in Orca.'])
    assert.deepEqual((await open({ bot: 'Laurie' })).slice(0, 2), [true, 'open lhome --bot Laurie --focus --json'])
    // A task: its chat, by the pull request too; a closed one opens again; none on record is said.
    assert.equal((await open({ bot: 'Dinesh', task: 12 }))[1], 'open a --bot Dinesh --focus --json')
    assert.equal((await open({ bot: 'Dinesh', task: 20 }))[1], 'open b --bot Dinesh --focus --json')
    const none = await open({ bot: 'Laurie', task: 12 })
    assert.equal(none[1], 'open lhome --bot Laurie --focus --json')
    assert.match(String(none[2]), /No chat of Laurie about #12 is on record/)
    // A thread by id: closed opens again, gone or refused opens nothing else.
    assert.deepEqual(await open({ bot: 'Dinesh', thread: 'b' }), [true, 'open b --bot Dinesh --focus --json', 'Opened in Orca again.'])
    assert.deepEqual(await open({ bot: 'Laurie', thread: 'a' }), [false, '', 'Orca no longer has this chat.'])
    assert.deepEqual(await open({ bot: 'Dinesh', thread: 'broken' }), [false, 'open broken --bot Dinesh --focus --json', 'Orca could not open it: chat is gone'])
    assert.deepEqual(await open({ bot: 'Richard' }), [false, '', 'Richard is not in Orca yet.'])
    await assert.rejects(openFor(m.env, m.repo, { bot: 'Helper' }), /no such bot/)
    await assert.rejects(m.worker.request('chat.open', { repo: m.repo, bot: 'Dinesh', task: 'x' as unknown as number }), /task by its number/)
    // Two at once: the owner picks.
    fs.writeFileSync(path.join(m.root, 'chats.json'), JSON.stringify({ Dinesh: [t({ id: 'a', title: 'Fix #12', ...busy }), t({ id: 'c', title: 'Fix #14', ...busy })] }))
    const two = await openFor(m.env, m.repo, { bot: 'Dinesh' })
    assert.deepEqual([two.opened, two.choose!.map((x) => x.id).sort()], [false, ['a', 'c']])
  } finally {
    await m.end()
  }
})

test('a press on what the panel shows opens it without reading the chats again', async () => {
  const now = Date.now()
  const t = (o: Partial<Chat>) => chat({ lastActivityAt: now - H, ...o })
  const m = await machine({
    Dinesh: [t({ id: 'home', title: 'Home', home: true }), t({ id: 'a', title: 'Fix #12', lastTurn: { state: 'open' }, lastActivityAt: now }), t({ id: 'old', title: 'Fix #20', closed: true }), t({ id: 'gone', title: 'Fix #22' })],
    Laurie: [t({ id: 'lhome', title: 'Home', home: true })]
  })
  try {
    const press = async (want: object) => { const n = m.calls().length; const r = (await m.worker.request('chat.open', { repo: m.repo, ...want } as never)) as { opened: boolean; detail: string }; return [r.opened, m.calls().slice(n).join('|')] }
    const lists = path.join(m.root, 'lists')
    const real = fs.readFileSync(m.env.orca, 'utf8')
    fs.writeFileSync(m.env.orca, real.replace("else out({ ok: true, result: { chats:", `else if (!fs.appendFileSync(${JSON.stringify(lists)}, 'x')) out({ ok: true, result: { chats:`))
    const listed = () => (fs.existsSync(lists) ? fs.readFileSync(lists, 'utf8').length : 0)
    await m.worker.request('now.get', { repo: m.repo })
    const n = listed()
    assert.ok(n > 0)
    assert.deepEqual(await press({ bot: 'Dinesh', thread: 'a' }), [true, 'open a --bot Dinesh --focus --json'])
    assert.deepEqual(await press({ bot: 'Dinesh', task: 12 }), [true, 'open a --bot Dinesh --focus --json'])
    assert.deepEqual(await press({ bot: 'Dinesh' }), [true, 'open a --bot Dinesh --focus --json'])
    assert.deepEqual(await press({ bot: 'Laurie' }), [true, 'open lhome --bot Laurie --focus --json'])
    assert.equal(listed(), n)
    // Not on screen (closed): it is looked up. Of another bot, or gone since: nothing else opens.
    assert.deepEqual(await press({ bot: 'Dinesh', task: 20 }), [true, 'open old --bot Dinesh --focus --json'])
    assert.ok(listed() > n)
    assert.deepEqual(await press({ bot: 'Laurie', thread: 'a' }), [false, ''])
    fs.writeFileSync(path.join(m.root, 'chats.json'), JSON.stringify({ Dinesh: [t({ id: 'home', title: 'Home', home: true })] }))
    assert.deepEqual(await press({ bot: 'Dinesh', thread: 'gone' }), [false, 'open gone --bot Dinesh --focus --json'])
  } finally {
    await m.end()
  }
})

test('closing leaves talks, running work and what Orca keeps; the view counts what is left', async () => {
  const now = Date.now()
  const run = (id: string, o: Partial<Chat> = {}) => chat({ id, title: 'app · Build · 30/12 11:00 run 1', lastActivityAt: now - 3 * H, ...o })
  const m = await machine({
    Dinesh: [chat({ id: 'home', title: 'Home', home: true, lastTurn: { state: 'open' }, lastActivityAt: now }), run('r1'), run('r2'), run('keep1'), run('live', { lastTurn: { state: 'open' }, lastActivityAt: now }), chat({ id: 'talk', title: 'A question', lastActivityAt: now - 100 * H })]
  })
  try {
    git(m.repo, '-c', 'user.name=t', '-c', 'user.email=t@t', 'commit', '-q', '--allow-empty', '-m', 'Voice (#30)')
    git(m.repo, 'update-ref', 'refs/remotes/origin/main', 'HEAD')
    fs.writeFileSync(path.join(m.st, 'runs.jsonl'), JSON.stringify({ time: new Date(now - H).toISOString(), station: 'shipper', ref: 'pr#30', outcome: 'merged' }) + '\nnot json "pr#1"\n')
    const v = (await m.worker.request('now.get', { repo: m.repo })) as Awaited<ReturnType<typeof nowView>>
    assert.deepEqual([v.orca, v.closable, v.counts.working, v.counts.unused, v.counts.done, v.maxRounds], [true, 3, 1, 1, 3, 2])
    assert.deepEqual([v.needs.map((c) => c.number), v.milestone!.title, v.board!.cards.find((c) => c.number === 30)!.title], [[20], 'M1', 'Voice'])
    assert.deepEqual(v.bots.filter((b) => ['Dinesh', 'Laurie', 'Richard'].includes(b.name)).map((b) => b.state).sort(), ['idle', 'missing', 'working'])
    assert.deepEqual(await m.worker.request('chat.close', { repo: m.repo, chats: 'runs' }), { closed: 2, kept: 1, detail: '2 chats closed, 1 left open because Orca says they are still in use. Their history is kept.' })
    assert.deepEqual(m.calls(), ['close r1 r2 keep1 --bot Dinesh --json'])
    // One by one: a talk, never a running chat or the main one.
    assert.equal(((await m.worker.request('chat.close', { repo: m.repo, chats: ['talk', 'live', 'home'].map((id) => ({ bot: 'Dinesh', id })) })) as { closed: number }).closed, 1)
    assert.equal(m.calls().at(-1), 'close talk --bot Dinesh --json')
    // A search looks through closed chats too.
    const found = (await m.worker.request('now.get', { repo: m.repo, query: 'question' })) as Awaited<ReturnType<typeof nowView>>
    assert.deepEqual(found.threads.map((x) => [x.id, x.state]), [['talk', 'done']])
    await assert.rejects(m.worker.request('chat.close', { repo: m.repo, chats: [] }), /name the chats/)
    fs.writeFileSync(m.env.orca, '#!/bin/sh\nexit 1\n')
    const off = (await m.worker.request('now.get', { repo: m.repo })) as Awaited<ReturnType<typeof nowView>>
    assert.deepEqual([off.orca, off.threads.length, off.board!.cards.length > 0], [false, 0, true])
  } finally {
    await m.end()
  }
})
