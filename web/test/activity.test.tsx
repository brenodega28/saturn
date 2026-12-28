import { render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import type { TaskActivityLineWire } from '../src/protocol'
import { decodeActivityLine } from '../src/protocol'
import { ActivityLine, activityLiveLabel } from '../src/components/ThreadRow'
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

const RUNNING = (tools: TaskActivityLineWire['tools']) => decodeActivityLine({ ...DEVELOPER_LINE, isRunning: true, tools })
const UNFINISHED = { id: 'u1', name: 'Bash', target: ' sleep 30 ', isError: false, isFinished: false, actionKeys: [] }

describe('activityLiveLabel', () => {
  it('uses the trimmed target of the last unfinished tool', () => {
    const first = { ...UNFINISHED, id: 'u0', target: 'first' }
    expect(activityLiveLabel(RUNNING([first, UNFINISHED]))).toBe('sleep 30')
  })

  it('falls back to the tool name when the target is empty', () => {
    expect(activityLiveLabel(RUNNING([{ ...UNFINISHED, target: '  ' }]))).toBe('Bash')
  })

  it('says Working… when no tool is unfinished', () => {
    expect(activityLiveLabel(decodeActivityLine({ ...DEVELOPER_LINE, isRunning: true }))).toBe('Working…')
  })

  it('is null when the line is not running', () => {
    expect(activityLiveLabel(decodeActivityLine({ ...DEVELOPER_LINE, tools: [UNFINISHED] }))).toBeNull()
  })
})

describe('ActivityLiveRow', () => {
  it('shows the command as the last row even when a group has failures', () => {
    render(<ActivityLine line={RUNNING([...DEVELOPER_LINE.tools, UNFINISHED])} />)
    const region = screen.getByRole('region', { name: 'Developer activity' })
    expect(within(region).getByText('✕ 1')).toBeInTheDocument()
    const live = region.lastElementChild as HTMLElement
    expect(live).toHaveAttribute('aria-live', 'polite')
    expect(within(live).getByText('sleep 30').tagName).toBe('CODE')
    expect(live.querySelector('.activity-spinner')).not.toBeNull()
  })

  it('shows no live row when the line is not running', () => {
    render(<ActivityLine line={decodeActivityLine(DEVELOPER_LINE)} />)
    expect(document.querySelector('.activity-live')).toBeNull()
  })

  it('drops the live row when the line stops running', () => {
    const { rerender } = render(<ActivityLine line={RUNNING([UNFINISHED])} />)
    expect(document.querySelector('.activity-live')).not.toBeNull()
    rerender(<ActivityLine line={decodeActivityLine({ ...DEVELOPER_LINE, tools: [UNFINISHED] })} />)
    expect(document.querySelector('.activity-live')).toBeNull()
  })
})

describe('ActivityLine', () => {
  const row = (label: string | RegExp) => screen.getByRole('button', { name: label })

  it('shows the agent name line and one collapsed row per action, in order', () => {
    render(<ActivityLine line={decodeActivityLine(DEVELOPER_LINE)} />)
    const region = screen.getByRole('region', { name: 'Developer activity' })
    expect(within(region).getByText('Developer')).toBeInTheDocument()
    const rows = within(region).getAllByRole('button')
    expect(rows.map((item) => item.textContent)).toEqual(['✓Edited 2 files›', '✕ 1Ran tests›', '✓Built the app›'])
    rows.forEach((item) => expect(item).toHaveAttribute('aria-expanded', 'false'))
  })

  it('names each row with its label and state, with the failure count on failed rows', () => {
    render(<ActivityLine line={decodeActivityLine(DEVELOPER_LINE)} />)
    expect(row('Edited 2 files, done')).toHaveTextContent('✓')
    expect(row('Ran tests, 1 failed')).toHaveTextContent('✕ 1')
    expect(row('Built the app, done')).toBeInTheDocument()
  })

  it('shows a spinner only on rows with unfinished tools while the agent works', () => {
    const tools = DEVELOPER_LINE.tools.map((tool) => (tool.id === 't4' ? { ...tool, isFinished: false } : tool))
    render(<ActivityLine line={decodeActivityLine({ ...DEVELOPER_LINE, isRunning: true, tools })} />)
    expect(row('Built the app, working').querySelector('.activity-spinner')).not.toBeNull()
    expect(row('Edited 2 files, done').querySelector('.activity-spinner')).toBeNull()
  })

  it('expands one row at a time and collapses it again', async () => {
    const user = userEvent.setup()
    render(<ActivityLine line={decodeActivityLine(DEVELOPER_LINE)} />)
    const tests = row('Ran tests, 1 failed')
    await user.click(tests)
    expect(tests).toHaveAttribute('aria-expanded', 'true')
    expect(row('Edited 2 files, done')).toHaveAttribute('aria-expanded', 'false')
    expect(row('Built the app, done')).toHaveAttribute('aria-expanded', 'false')
    const items = within(document.getElementById(tests.getAttribute('aria-controls')!)!).getAllByRole('listitem')
    expect(items.map((item) => item.textContent)).toEqual(['Failed: npm test', 'npm test && npm run build'])
    expect(screen.queryByText('src/Menu.tsx')).not.toBeInTheDocument()
    await user.click(tests)
    expect(tests).toHaveAttribute('aria-expanded', 'false')
    expect(screen.queryByText('npm test')).not.toBeInTheDocument()
  })

  it('lets several rows stay open independently', async () => {
    const user = userEvent.setup()
    render(<ActivityLine line={decodeActivityLine(DEVELOPER_LINE)} />)
    await user.click(row('Edited 2 files, done'))
    await user.click(row('Built the app, done'))
    expect(screen.getAllByRole('button', { expanded: true })).toHaveLength(2)
  })

  it('has no transcript link', () => {
    render(<ActivityLine line={decodeActivityLine(DEVELOPER_LINE)} />)
    expect(screen.queryByRole('link')).toBeNull()
  })
})

describe('chatThread activity', () => {
  it('places activity lines by the start of their stretch', () => {
    const records = { chats: [], messages: [], requests: [], runs: [], steps: [], agents: [] } as unknown as Records
    const late = decodeActivityLine({ ...DEVELOPER_LINE, id: 'activity-12-2', startedAt: '2026-12-10T11:00:00Z' })
    const items = chatThread(records, 3, [late, decodeActivityLine(DEVELOPER_LINE)])
    expect(items.map((item) => item.id)).toEqual(['activity-12-1', 'activity-12-2'])
  })

  it('keeps a running line below messages sent after it started', () => {
    const records = {
      chats: [], requests: [], runs: [], steps: [], agents: [],
      messages: [
        { id: 1, taskId: 3, kind: 'user', text: 'go', createdAt: new Date('2026-12-10T10:00:00Z') },
        { id: 2, taskId: 3, kind: 'user', text: 'also this', createdAt: new Date('2026-12-10T10:02:00Z') },
      ],
    } as unknown as Records
    const finished = decodeActivityLine({ ...DEVELOPER_LINE, id: 'activity-12-0', startedAt: '2026-12-10T09:59:00Z' })
    const running = RUNNING([UNFINISHED])
    const items = chatThread(records, 3, [running, finished])
    expect(items.map((item) => item.id)).toEqual(['activity-12-0', 'm-1', 'm-2', 'activity-12-1'])
  })
})

describe('Task chat activity', () => {
  it('loads the lines with chat.activity and updates them from taskActivity events', async () => {
    server = await startFixture({ 'chat.activity': (args) => ((args as { chatID: number }).chatID === 3 ? [{ ...DEVELOPER_LINE, isRunning: true }] : []) })
    await renderApp(server)
    const log = screen.getByRole('log', { name: 'Chat with the Pilot' })
    const line = await within(log).findByRole('region', { name: 'Developer activity' })
    expect(within(line).getByRole('button', { name: /Built the app, (working|done)/ })).toBeInTheDocument()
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
    await waitFor(() => expect(within(line).getByRole('button', { name: 'Edited 2 files, done' })).toBeInTheDocument())
    const qa = within(log).getByRole('region', { name: 'QA Tester activity' })
    expect(within(qa).getAllByRole('button').map((item) => item.getAttribute('aria-label'))).toEqual(['Ran e2e tests, done', 'Took screenshots, done', 'Checked 3 screenshots, done'])
  })
})

const COMMANDER_LINE: TaskActivityLineWire = {
  id: 'activity-1-2', agentId: 1, agentName: 'Commander', role: 'commander',
  startedAt: '2026-11-25T13:40:30Z', updatedAt: '2026-11-25T13:41:00Z', isRunning: true, failureCount: 0,
  actions: [
    { kind: 'ranTests', key: 'ranTests', label: 'Ran tests', count: 1 },
    { kind: 'read', key: 'read', label: 'Read 1 file', count: 1, files: ['src/api.ts'] },
    { kind: 'ranCommands', key: 'ranCommands', label: 'Ran 1 command', count: 1 },
  ],
  tools: [
    { id: 'c1', name: 'Bash', target: 'npm test', isError: false, isFinished: true, actionKeys: ['ranTests'] },
    { id: 'c2', name: 'Read', target: 'src/api.ts', isError: false, isFinished: true, actionKeys: ['read'] },
    { id: 'c3', name: 'Bash', target: 'git log --oneline', isError: false, isFinished: false, actionKeys: ['ranCommands'] },
  ],
}

describe('Running-last ordering', () => {
  it('renders the running action below every finished one, then the live row', () => {
    render(<ActivityLine line={decodeActivityLine(COMMANDER_LINE)} />)
    const region = screen.getByRole('region', { name: 'Commander activity' })
    const labels = within(region).getAllByRole('button').map((item) => item.getAttribute('aria-label'))
    expect(labels).toEqual(['Ran tests, done', 'Read 1 file, done', 'Ran 1 command, working'])
    const live = region.lastElementChild as HTMLElement
    expect(live).toHaveClass('activity-live')
    expect(within(live).getByText('git log --oneline')).toBeInTheDocument()
    expect(live.previousElementSibling).toContainElement(screen.getByRole('button', { name: 'Ran 1 command, working' }))
  })
})

describe('Commander chat activity', () => {
  it('loads the Commander’s own lines and keeps them live', async () => {
    server = await startFixture({ 'chat.activity': (args) => ((args as { chatID: number }).chatID === 1 ? [{ ...COMMANDER_LINE, isRunning: false, tools: COMMANDER_LINE.tools.map((tool) => ({ ...tool, isFinished: true })) }] : []) })
    await renderApp(server, 1)
    const log = screen.getByRole('log', { name: 'Chat with the Commander' })
    const line = await within(log).findByRole('region', { name: 'Commander activity' })
    expect(within(line).getByRole('button', { name: 'Ran 1 command, done' })).toBeInTheDocument()
    expect(server.commands.find((command) => command.name === 'chat.activity')?.args).toEqual({ chatID: 1 })

    server.pushEvent({ taskActivity: { taskId: 1, lines: [COMMANDER_LINE] } })
    await waitFor(() => expect(within(line).getByRole('button', { name: 'Ran 1 command, working' })).toBeInTheDocument())
    expect(within(line).getByText('git log --oneline')).toBeInTheDocument()
  })
})
