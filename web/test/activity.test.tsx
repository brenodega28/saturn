import { render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import type { TaskActivityLineWire } from '../src/protocol'
import { decodeActivityLine } from '../src/protocol'
import { ActivityLine } from '../src/screens/Chat'
import { chatThread } from '../src/thread'
import type { Records } from '../src/records'
import type { FixtureServer } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

const DEVELOPER_LINE: TaskActivityLineWire = {
  id: 'activity-12-1', agentId: 12, agentName: 'Developer', role: 'developer',
  startedAt: '2026-12-10T10:00:05Z', updatedAt: '2026-12-10T10:04:00Z', isRunning: false, failureCount: 1,
  actions: [
    { kind: 'edited', key: 'edited', label: 'Edited 2 files', count: 2, files: ['src/Menu.tsx', 'src/nav.css'] },
    { kind: 'ranTests', key: 'ranTests', label: 'Ran tests', count: 1 },
    { kind: 'builtApp', key: 'builtApp', label: 'Built the app', count: 1 },
  ],
  tools: [
    { id: 't1', name: 'Edit', target: 'src/Menu.tsx', isError: false, isFinished: true, actionKeys: ['edited'] },
    { id: 't2', name: 'Write', target: 'src/nav.css', isError: false, isFinished: true, actionKeys: ['edited'] },
    { id: 't3', name: 'Bash', target: 'npm test', isError: true, isFinished: true, actionKeys: ['ranTests'] },
    { id: 't4', name: 'Bash', target: 'npm test && npm run build', isError: false, isFinished: true, actionKeys: ['ranTests', 'builtApp'] },
  ],
}

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

describe('ActivityLine', () => {
  it('shows the agent, plain labels joined by dots, a check mark and the failure count', () => {
    render(<ActivityLine line={decodeActivityLine(DEVELOPER_LINE)} />)
    const toggle = screen.getByRole('button', { name: /Developer/ })
    expect(toggle).toHaveTextContent('Developer · Edited 2 files · Ran tests · Built the app')
    expect(within(toggle).getByRole('img', { name: 'Done' })).toBeInTheDocument()
    expect(within(toggle).getByLabelText('1 failed')).toHaveTextContent('✕ 1')
    expect(toggle).toHaveAttribute('aria-expanded', 'false')
  })

  it('shows a spinner while the agent works', () => {
    render(<ActivityLine line={decodeActivityLine({ ...DEVELOPER_LINE, isRunning: true, failureCount: 0 })} />)
    expect(screen.getByRole('img', { name: 'Working' })).toBeInTheDocument()
    expect(screen.queryByLabelText(/failed/)).not.toBeInTheDocument()
  })

  it('expands to the tool calls grouped under each action and collapses again', async () => {
    const user = userEvent.setup()
    render(<ActivityLine line={decodeActivityLine(DEVELOPER_LINE)} />)
    const toggle = screen.getByRole('button', { name: /Developer/ })
    await user.click(toggle)
    expect(toggle).toHaveAttribute('aria-expanded', 'true')
    const details = document.getElementById(toggle.getAttribute('aria-controls')!)!
    const group = (label: string) => within(details).getByText(label, { selector: '.activity-group-title' }).parentElement!
    expect(within(group('Edited 2 files')).getAllByRole('listitem').map((item) => item.textContent)).toEqual(['src/Menu.tsx', 'src/nav.css'])
    expect(within(group('Ran tests')).getAllByRole('listitem').map((item) => item.textContent)).toEqual(['Failed: npm test', 'npm test && npm run build'])
    expect(within(group('Built the app')).getAllByRole('listitem').map((item) => item.textContent)).toEqual(['npm test && npm run build'])
    expect(screen.queryByRole('link', { name: 'Open transcript' })).not.toBeInTheDocument()
    await user.click(toggle)
    expect(toggle).toHaveAttribute('aria-expanded', 'false')
    expect(screen.queryByText('src/Menu.tsx')).not.toBeInTheDocument()
  })

  it('links to the agent view when there is one', async () => {
    const user = userEvent.setup()
    render(<ActivityLine line={decodeActivityLine(DEVELOPER_LINE)} agentHref="#/agents/12" />)
    await user.click(screen.getByRole('button', { name: /Developer/ }))
    expect(screen.getByRole('link', { name: 'Open transcript' })).toHaveAttribute('href', '#/agents/12')
  })
})

describe('chatThread activity', () => {
  it('places activity lines by the start of their stretch', () => {
    const records = { chats: [], messages: [], requests: [], runs: [], steps: [], agents: [] } as unknown as Records
    const late = decodeActivityLine({ ...DEVELOPER_LINE, id: 'activity-12-2', startedAt: '2026-12-10T11:00:00Z' })
    const items = chatThread(records, 3, [late, decodeActivityLine(DEVELOPER_LINE)])
    expect(items.map((item) => item.id)).toEqual(['activity-12-1', 'activity-12-2'])
  })
})

describe('Task chat activity', () => {
  it('loads the lines with chat.activity and updates them from taskActivity events', async () => {
    server = await startFixture({ 'chat.activity': (args) => ((args as { chatID: number }).chatID === 3 ? [{ ...DEVELOPER_LINE, isRunning: true }] : []) })
    await renderApp(server)
    const log = screen.getByRole('log', { name: 'Chat with the Pilot' })
    const line = await within(log).findByRole('region', { name: 'Developer activity' })
    expect(within(line).getByRole('img', { name: 'Working' })).toBeInTheDocument()
    expect(server.commands.find((command) => command.name === 'chat.activity')?.args).toEqual({ chatID: 3 })

    server.pushEvent({
      taskActivity: {
        taskId: 3,
        lines: [
          DEVELOPER_LINE,
          { ...DEVELOPER_LINE, id: 'activity-13-2', agentId: 13, agentName: 'QA Tester', failureCount: 0, startedAt: '2026-12-10T10:30:00Z',
            actions: [
              { kind: 'ranE2ETests', key: 'ranE2ETests', label: 'Ran e2e tests', count: 1 },
              { kind: 'tookScreenshots', key: 'tookScreenshots', label: 'Took screenshots', count: 0 },
              { kind: 'checkedScreenshots', key: 'checkedScreenshots', label: 'Checked 3 screenshots', count: 3 },
            ],
            tools: [] },
        ],
      },
    })
    await waitFor(() => expect(within(line).getByRole('img', { name: 'Done' })).toBeInTheDocument())
    const qa = within(log).getByRole('region', { name: 'QA Tester activity' })
    expect(within(qa).getByRole('button')).toHaveTextContent('QA Tester · Ran e2e tests · Took screenshots · Checked 3 screenshots')
  })
})
