import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { REMOTE_DEVICE_DENIED_COMMANDS } from '../src/protocol'
import { selectRecords, useApp } from '../src/store'
import { specTargetLabel } from '../src/thread'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const GLOBAL_PROJECT = 900
const GENERAL_CHAT = 901
const at = '2026-11-25 15:00:00.000'
const daemon = '6f1c2a5e-8f0b-4c71-9a43-0d2b7c1e9a10'

describe('Remote project labels', () => {
  it('adds the SSH host to a spec target and leaves local targets alone', () => {
    expect(specTargetLabel({ projectName: 'api', host: 'build-box' })).toBe('api · SSH · build-box')
    expect(specTargetLabel({ projectName: 'api', host: 'ssh://dev@build-box:2222' })).toBe('api · SSH · dev@build-box:2222')
    expect(specTargetLabel({ projectName: 'saturn' })).toBe('saturn')
    expect(specTargetLabel({})).toBeUndefined()
  })

  it('never lets a web device create or message remote tasks', () => {
    expect(REMOTE_DEVICE_DENIED_COMMANDS).toEqual(expect.arrayContaining(['chat.createTaskFromSpec', 'chat.messageTask']))
  })

  it('shows the host on a remote spec card and its report notes in the General chat', async () => {
    server = await startFixture({ 'chat.generalChat': () => ({ id: GENERAL_CHAT, projectId: GLOBAL_PROJECT, kind: 'chat' }) })
    await renderApp(server)
    server.pushChanges([
      upsert('project', GLOBAL_PROJECT, { name: 'All projects', path: '/Users/dev', isOpen: true, kind: 'global', settings: '{}', createdAt: at, lastOpenedAt: at }),
      upsert('task', GENERAL_CHAT, { projectId: GLOBAL_PROJECT, title: 'General', status: 'incoming', kind: 'chat', createdAt: at, updatedAt: at }),
      upsert('chatMessage', 970, {
        projectId: GLOBAL_PROJECT, taskId: GENERAL_CHAT, kind: 'specDraft', status: 'open', title: 'Hello line', createdAt: at,
        text: JSON.stringify({ version: 1, criteria: 1, draftId: 'hello', projectId: 4, projectName: 'api', host: 'build-box' }),
      }),
      upsert('chatMessage', 971, {
        projectId: GLOBAL_PROJECT, taskId: GENERAL_CHAT, kind: 'note', title: `task-report:remote:${daemon}:12:finished`, createdAt: '2026-11-25 15:05:00.000',
        text: `Task “Hello line” in api · SSH · build-box finished — saturn://chat/12?daemon=${daemon}`,
      }),
    ])
    await waitFor(() => expect(selectRecords(useApp.getState()).projects.some((project) => project.kind === 'global')).toBe(true))
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    await user.click(within(drawer).getByRole('button', { name: /^General, all projects/ }))

    const card = await screen.findByRole('region', { name: 'Spec Hello line' })
    expect(within(card).getByText('in api · SSH · build-box')).toBeInTheDocument()
    expect(await screen.findByText(/in api · SSH · build-box finished/)).toBeInTheDocument()
  })
})
