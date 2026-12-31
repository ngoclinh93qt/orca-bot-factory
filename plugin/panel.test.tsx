// The panel over stand-in worker answers: the six steps, the bot prompt, and Go live held back.
import { assert, mockHost, mount, test } from 'orca/testing'
import * as panel from './panel'

const bots = ['Monica', 'Dinesh'].map((name, i) => ({
  name, folder: name.toLowerCase(), role: i ? 'Builder' : 'Navigator', purpose: 'p', job: i ? 'Builds things.' : 'Shapes ideas.', coordinator: !i, home: i ? '/h/dinesh' : null, id: i ? 'dinesh' : null, agent: i ? 'claude' : null, soul: (i ? 'other' : 'none') as 'other' | 'none', stations: i ? ['build-opus'] : []
}))

test('walks the steps for an installed, unpushed repo', async () => {
  const host = mockHost({
    storage: {},
    requests: {
      'repos.list': () => ({ repos: [{ name: 'app', path: '/r/app' }] }),
      'checks.get': () => ({ checks: [{ id: 'gh', label: 'GitHub CLI', ok: true, detail: 'gh 2.63' }, { id: 'jq', label: 'jq', ok: false, detail: 'not found', fix: 'brew install jq' }] }),
      'overview.get': ({ repo }) => ({
        repo: repo ? { path: repo, ok: true, name: 'app', slug: 'acme/app', base: 'main', installed: { engine: 'abc', line: 'dev', managed: true }, running: null, missing: ['AGENTS.md'], uncommitted: true, notPushed: true } : null,
        lines: ['dev'],
        bots,
        live: repo ? { automation: null, enabled: false, paused: false, lastTick: null } : null,
        jobs: [],
        update: { version: '0.6.0', ready: false, news: [], choice: 'tell' as const, skipped: false, back: null, waiting: '' }
      }),
      'file.get': () => ({ text: 'FACTORY_TZ="UTC"\n' }),
      'bots.prompt': () => ({ prompt: 'orca bot create --offer --name "Monica"' })
    }
  })
  const view = await mount(panel, { host })
  await view.select({ label: 'Repository' }, '/r/app')
  const s = view.summary().join('\n')
  for (const t of ['1. This machine', '2. Install into the repository', '3. Configure and test', '4. The bot team', '5. GitHub labels and board', '6. Go live'])
    assert.ok(s.includes(t), `${t} missing from:\n${s}`)
  assert.ok(view.find({ text: /only need to talk to Monica, the coordinator/ }))
  assert.equal(view.valueOf({ label: 'config.sh contents' }), 'FACTORY_TZ="UTC"\n')
  await view.press({ text: 'Show the prompt' })
  assert.ok(view.find({ text: /bot create --offer/ }))
  assert.ok(view.find({ text: /commit and push factory\// }))
  assert.deepEqual(view.errors, [])
  assert.deepEqual(view.refusals, [])
  await view.unmount()
})

test('offers one update with what is new, a preview, later, skip and the way back', async () => {
  const asked: string[] = []
  const host = mockHost({
    storage: {},
    requests: {
      'repos.list': () => ({ repos: [{ name: 'app', path: '/r/app' }] }),
      'checks.get': () => ({ checks: [] }),
      'overview.get': ({ repo }) => ({
        repo: repo ? { path: repo, ok: true, name: 'app', slug: 'acme/app', base: 'main', installed: { engine: 'abc', line: 'dev', managed: true }, running: '0.7.0', missing: [], uncommitted: false, notPushed: false } : null,
        lines: ['dev'], bots, live: null, jobs: [],
        update: { version: '0.8.0', ready: true, news: [{ version: '0.8.0', summary: 'Keeps what you changed.' }], choice: 'tell' as const, skipped: false, back: '0.6.0', waiting: '' }
      }),
      'file.get': () => ({ text: '' }),
      'update.start': () => (asked.push('start'), { detail: 'Bot Factory moves to 0.8.0' }),
      'update.later': ({ skip }) => (asked.push(skip ? 'skip' : 'tomorrow'), { ok: true }),
      'update.choose': ({ choice }) => (asked.push(choice), { choice }),
      'job.start': ({ kind, repo }) => (asked.push(kind), { id: kind, kind, repo, started: 0, done: true, code: 0, out: '' })
    }
  })
  const view = await mount(panel, { host })
  await view.select({ label: 'Repository' }, '/r/app')
  assert.ok(view.find({ text: /Keeps what you changed/ }))
  await view.press({ text: 'Preview' })
  await view.press({ text: 'Remind me tomorrow' })
  await view.press({ text: 'Skip this version' })
  await view.select({ label: 'When there is a new version' }, 'off')
  await view.press({ text: 'Go back to 0.6.0' })
  await view.press({ text: 'Update' })
  assert.deepEqual(asked, ['preview', 'tomorrow', 'skip', 'off', 'back', 'start'])
  assert.ok(view.find({ text: /Bot Factory moves to 0\.8\.0/ }))
  assert.deepEqual(view.errors, [])
  await view.unmount()
})
