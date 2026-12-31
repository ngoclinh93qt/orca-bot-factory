// Updating a repository's factory after the plugin itself was updated: update.sh against a local origin, and the worker
// offering it once or doing it by itself.
import { execFileSync, spawnSync } from 'node:child_process'
import * as fs from 'node:fs'
import * as path from 'node:path'
import { assert, mockHost, mountWorker, test } from 'orca/testing'
import { git, makeMachine, SRC } from './fixture'
import { olderThan, pluginVersion } from './core'
import type { Job } from './core'
import type { Overview } from './protocol'
import { backTo, DAY, gitSource, newsBetween, newsList, shouldTell, unfinished } from './release'
import { activateWith } from './worker'

// The factory's own tests run in test.sh; here they would run once per update.
process.env.UPDATE_TESTS = ''

/** The fixture's repo with a real (local) origin and a factory from an older version on its main. */
function liveRepo() {
  const m = makeMachine()
  const bare = path.join(m.root, 'github.com', 'acme', 'app.git')
  execFileSync('git', ['init', '-q', '--bare', '-b', 'main', bare])
  git(m.repo, 'config', 'user.name', 't')
  git(m.repo, 'config', 'user.email', 't@t')
  git(m.repo, 'remote', 'set-url', 'origin', bare)
  // 0.5.0 as it was released, installed as its owner did; origin still reads like GitHub then.
  const old = path.join(m.root, 'v0.5.0')
  fs.mkdirSync(old)
  execFileSync('bash', ['-c', 'git -C "$1" archive v0.5.0 | tar -x -C "$2"', '_', SRC, old])
  git(m.repo, 'remote', 'set-url', 'origin', 'https://github.com/acme/app.git')
  execFileSync('bash', [path.join(old, 'install.sh'), m.repo], { stdio: 'pipe' })
  git(m.repo, 'remote', 'set-url', 'origin', bare)
  const f = (p: string) => path.join(m.repo, 'factory', p)
  fs.appendFileSync(f('stations.tsv'), '# my note\n')
  git(m.repo, 'add', '-A')
  git(m.repo, 'commit', '-q', '-m', 'factory')
  git(m.repo, 'push', '-q', 'origin', 'main')
  const onMain = (p: string) => git(bare, 'show', `main:factory/${p}`)
  const update = () => {
    const r = spawnSync('bash', [path.join(SRC, 'update.sh'), m.repo], { env: { ...process.env, ORCA: m.env.orca, HOME: m.env.home }, encoding: 'utf8' })
    return { code: r.status, out: r.stdout + r.stderr }
  }
  return { ...m, bare, onMain, update, f }
}
const src = (p: string) => fs.readFileSync(path.join(SRC, p), 'utf8').trim()
const version = pluginVersion({ home: '', orca: '', src: SRC })

test('versions compare by number, and one from before versions were recorded is older', () => {
  assert.deepEqual([olderThan('', '0.6.0'), olderThan('0.9.0', '0.10.0'), olderThan('0.6.0', '0.6.0'), olderThan('1.0.0', '0.9.9')], [true, true, false, false])
})

test('update.sh puts the new version on main, keeps edited files, replaces unedited ones, and leaves the owner’s work alone', () => {
  const m = liveRepo()
  try {
    fs.writeFileSync(path.join(m.repo, 'mine.txt'), 'not committed')
    const r = m.update()
    assert.equal(r.code, 0, r.out)
    assert.equal(m.onMain('bin/tick.sh'), src('engine/bin/tick.sh'))
    assert.equal(m.onMain('PLAYBOOK.md'), src('lines/dev/PLAYBOOK.md'))
    assert.equal(m.onMain('stations.tsv'), src('lines/dev/stations.tsv'))
    assert.ok(m.onMain('local/stations.tsv').endsWith('# my note'))
    assert.match(r.out, /Your edits, moved to factory\/local\/[^]*factory\/stations\.tsv/)
    assert.ok(!/factory\/PLAYBOOK\.md/.test(r.out))
    assert.match(m.onMain('.factory-version'), new RegExp(`^version ${version.replaceAll('.', '\\.')}$`, 'm'))
    assert.ok(git(m.bare, 'show', '--name-only', '--format=', 'main').split('\n').every((p) => p.startsWith('factory/')))
    assert.match(r.out, /Your checkout is up to date too/)
    assert.equal(fs.readFileSync(path.join(m.repo, 'mine.txt'), 'utf8'), 'not committed')
    assert.equal(git(m.repo, 'worktree', 'list').split('\n').length, 1)
    // The scheduler exists on this machine, so its pieces are refreshed too.
    assert.ok(fs.existsSync(path.join(m.env.home, '.orca', 'factory-watch', 'app', 'nhip-watch.sh')), r.out)

    const head = git(m.bare, 'rev-parse', 'main')
    const again = m.update()
    assert.deepEqual([again.code, git(m.bare, 'rev-parse', 'main')], [0, head])
    assert.match(again.out, /already has this version/)

    // An edit to a file that was replaced is seen as an edit from now on.
    fs.appendFileSync(m.f('PLAYBOOK.md'), 'my rule\n')
    fs.writeFileSync(m.f('.factory-version'), 'engine abc\nline dev\nversion 99.0.0\n')
    git(m.repo, 'commit', '-qam', 'edit')
    git(m.repo, 'push', '-q', 'origin', 'main')
    const newer = m.update()
    assert.equal(newer.code, 1)
    assert.match(newer.out, /already runs 99\.0\.0/)
    fs.writeFileSync(m.f('.factory-version'), 'engine abc\nline dev\nversion 0.5.9\n')
    git(m.repo, 'commit', '-qam', 'older')
    git(m.repo, 'push', '-q', 'origin', 'main')
    fs.appendFileSync(m.f('RUN.md'), 'local\n')
    assert.equal(m.update().code, 0)
    assert.ok(m.onMain('local/PLAYBOOK.md').endsWith('my rule'))
    assert.equal(m.onMain('PLAYBOOK.md'), src('lines/dev/PLAYBOOK.md'))
    assert.ok(fs.readFileSync(m.f('RUN.md'), 'utf8').endsWith('local\n'))
  } finally {
    fs.rmSync(m.root, { recursive: true, force: true })
  }
})

test('a refused push leaves main as it was and puts the update on a branch', () => {
  const m = liveRepo()
  try {
    const hook = path.join(m.bare, 'hooks', 'update')
    fs.writeFileSync(hook, '#!/bin/sh\n[ "$1" != refs/heads/main ] || { echo protected; exit 1; }\n')
    fs.chmodSync(hook, 0o755)
    const head = git(m.bare, 'rev-parse', 'main')
    const r = m.update()
    assert.equal(r.code, 3, r.out)
    assert.equal(git(m.bare, 'rev-parse', 'main'), head)
    assert.ok(git(m.bare, 'show', `bot-factory/update-${version}:factory/.factory-version`).includes(`version ${version}`))
  } finally {
    fs.rmSync(m.root, { recursive: true, force: true })
  }
})

test('the worker tells once that an update is ready, and does it by itself where the owner turned that on', async () => {
  const m = liveRepo()
  const host = mockHost({ results: { 'project.list': { projects: [{ id: 'p', name: 'app', kind: 'git', hostId: 'local', path: m.repo }], truncated: false } } })
  const start = () => mountWorker({ default: (orca) => activateWith(orca, m.env, 1) }, { host })
  const shown = () => host.calls.filter((c) => c.method === 'notifications.show').map((c) => (c.params as { title: string }).title)
  const until = async (ok: () => boolean) => {
    for (let i = 0; i < 300 && !ok(); i++) await new Promise((r) => setTimeout(r, 100))
  }
  const head = git(m.bare, 'rev-parse', 'main')
  let worker = await start()
  try {
    await until(() => shown().length > 0)
    assert.deepEqual(shown(), [`app: factory ${version} is ready`])
    assert.equal(git(m.bare, 'rev-parse', 'main'), head)
    const o = (await worker.request('overview.get', { repo: m.repo })) as Overview
    assert.deepEqual([o.update.version, o.update.ready, o.update.choice, o.update.back], [version, true, 'tell', null])
    assert.equal(o.update.news[0].version, version)
    await worker.deactivate()
    worker = await start()
    await new Promise((r) => setTimeout(r, 1500))
    assert.equal(shown().length, 1)

    // By itself only when it touches nothing the owner changed: here it does, so it stops and says so. A press goes on.
    assert.deepEqual(await worker.request('update.choose', { repo: m.repo, choice: 'auto' }), { choice: 'auto' })
    await until(() => shown().length > 1)
    assert.equal(shown()[1], `app: factory ${version} needs you to look`, worker.posts.map((p) => (p.payload as Job).out).at(-1))
    assert.equal(git(m.bare, 'rev-parse', 'main'), head)
    await worker.request('update.start', { repo: m.repo })
    await until(() => shown().length > 2)
    assert.equal(shown()[2], `app: factory updated to ${version}`, worker.posts.map((p) => (p.payload as Job).out).at(-1))
    assert.ok(m.onMain('.factory-version').includes(`version ${version}`))
    const after = (await worker.request('overview.get', { repo: m.repo })) as Overview
    assert.deepEqual([after.update.ready, after.update.choice, after.update.back, after.update.waiting], [false, 'auto', 'the version before', ''])
    assert.deepEqual(worker.refusals, [])
  } finally {
    await worker.deactivate()
    fs.rmSync(m.root, { recursive: true, force: true })
  }
})

test('tells a version once, again tomorrow when asked, a security fix once more after three days, and never one skipped', () => {
  const now = 100 * DAY
  const at = (n: object, security = false, t = now) => shouldTell({ version: '1.0.0', toldAt: now, ...n }, '1.0.0', security, t)
  assert.equal(shouldTell(undefined, '1.0.0', false, now), true)
  assert.equal(shouldTell({ version: '0.9.0', toldAt: now, skipped: true }, '1.0.0', false, now), true)
  assert.deepEqual([at({}), at({}, false, now + 9 * DAY)], [false, false])
  assert.deepEqual([at({ remindAt: now + DAY }), at({ remindAt: now + DAY }, false, now + DAY)], [false, true])
  assert.deepEqual([at({}, true, now + 2 * DAY), at({}, true, now + 3 * DAY), at({ again: true }, true, now + 9 * DAY), at({ skipped: true }, true, now + 9 * DAY)], [false, true, false, false])
})

test('reads the news between two versions, the install source, a cut-off update and the way back', () => {
  const m = makeMachine()
  try {
    const news = newsList([{ version: '0.8.0', summary: 'b', security: true }, { version: '0.10.0', summary: 'c' }, { version: 'x', summary: 'd' }, { version: '0.7.0', summary: 'a' }])
    assert.deepEqual(newsBetween(news, '0.7.0', '0.10.0').map((n) => n.version), ['0.10.0', '0.8.0'])
    assert.deepEqual(newsBetween(news, '', '0.8.0').map((n) => n.version), ['0.8.0', '0.7.0'])

    const at = path.join(m.root, 'plugins', 'acme.bot-factory', 'abc')
    fs.mkdirSync(at, { recursive: true })
    const lock = (source: object) => fs.writeFileSync(path.join(m.root, 'plugins', 'plugins.lock.json'), JSON.stringify({ plugins: { 'acme.bot-factory': { source } } }))
    lock({ kind: 'git', url: 'https://github.com/acme/orca-bot-factory' })
    assert.deepEqual(gitSource({ ...m.env, src: at }), { key: 'acme.bot-factory', slug: 'acme/orca-bot-factory' })
    lock({ kind: 'catalog' })
    assert.equal(gitSource({ ...m.env, src: at }), null)
    assert.equal(gitSource(m.env), null)

    const state = path.join(m.root, 'state')
    assert.deepEqual([unfinished(state), backTo(state, '0.8.0')], [null, null])
    fs.mkdirSync(path.join(state, 'update'), { recursive: true })
    fs.writeFileSync(path.join(state, 'update', 'journal'), 'kind update\nbackup /x y\nversion 0.8.0\nstep push\n')
    const { at: when, ...left } = unfinished(state)!
    assert.deepEqual(left, { kind: 'update', version: '0.8.0', step: 'push' })
    assert.ok(Date.now() - when < 60_000)
    for (const [d, info] of [['1-update', 'kind update\nfrom 0.6.0\nto 0.7.0\n'], ['2-update', 'kind update\nfrom 0.7.0\nto 0.8.0\n'], ['3-reset', 'kind reset\nfrom 0.8.0\nto 0.8.0\n']] as const) {
      fs.mkdirSync(path.join(state, 'backups', d), { recursive: true })
      fs.writeFileSync(path.join(state, 'backups', d, 'info'), info)
    }
    assert.deepEqual([backTo(state, '0.8.0'), backTo(state, '0.9.0')], ['0.7.0', null])
    fs.writeFileSync(path.join(state, 'backups', '2-update', 'taken-back'), '')
    assert.equal(backTo(state, '0.7.0'), '0.6.0')
  } finally {
    fs.rmSync(m.root, { recursive: true, force: true })
  }
})
