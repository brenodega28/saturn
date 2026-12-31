import { screen, within } from '@testing-library/react'
import { afterEach, describe, expect, it } from 'vitest'
import { useApp } from '../src/store'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const at = '2026-11-25 14:00:00.000'

async function showHeading(projectId: number, kind: 'chat' | 'task', title: string) {
  server = await startFixture()
  await renderApp(server)
  server.pushChanges([
    upsert('project', 900, { name: 'All projects', path: '/Users/dev', isOpen: true, kind: 'global', settings: '{}', createdAt: at, lastOpenedAt: at }),
    upsert('task', 80, { projectId, title, body: '', status: 'incoming', kind, createdAt: at, updatedAt: at }),
    upsert('run', 85, { projectId, taskId: 80, workflow: 'delivery', status: 'finished', startedAt: at, title, baseBranch: 'main' }),
    upsert('usage', 91, { projectId, runId: 85, model: 'opus', costUSD: 3.25, recordedAt: at }),
  ])
}

describe('chat heading cost', () => {
  it.each([
    ['Commander', 1, 'chat'],
    ['General', 900, 'chat'],
    ['Tidy the footer', 1, 'task'],
  ] as const)('shows the cost of the %s chat only when it is a task', async (title, projectId, kind) => {
    await showHeading(projectId, kind, title)
    useApp.setState({ chatID: 80 })
    const header = screen.getByRole('banner')
    expect(await within(header).findByRole('heading', { name: title })).toBeInTheDocument()
    if (kind === 'task') expect(await within(header).findByText('$3.25')).toBeInTheDocument()
    else expect(within(header).queryByText(/\$\d/)).not.toBeInTheDocument()
  })
})
