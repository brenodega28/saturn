import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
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

function lastCommand(name: string) {
  return server!.commands.filter((command) => command.name === name).at(-1)
}

describe('Review changes', () => {
  it('lists the changed files and approves the run', async () => {
    server = await startFixture({ 'run.resolveApproval': () => ({}) })
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(within(screen.getByRole('region', { name: 'Ready for your review' })).getByRole('button', { name: 'Review changes' }))
    const sheet = screen.getByRole('dialog', { name: 'Review changes' })
    await waitFor(() => expect(within(sheet).getAllByRole('listitem')).toHaveLength(7))
    expect(within(sheet).getByText('src/MobileMenu.tsx')).toBeInTheDocument()
    expect(within(sheet).getByText('5 of 5 passed')).toBeInTheDocument()
    await user.click(within(sheet).getByRole('button', { name: 'Approve' }))
    await waitFor(() => expect(lastCommand('run.resolveApproval')?.args).toEqual({ runID: 3, approved: true, requestID: 31 }))
    await waitFor(() => expect(screen.queryByRole('dialog')).not.toBeInTheDocument())
  })

  it('requests changes with a note', async () => {
    server = await startFixture({ 'run.resolveApproval': () => ({}) })
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(within(screen.getByRole('region', { name: 'Ready for your review' })).getByRole('button', { name: 'Review changes' }))
    const sheet = screen.getByRole('dialog', { name: 'Review changes' })
    await user.click(within(sheet).getByRole('button', { name: 'Request changes' }))
    await user.type(within(sheet).getByRole('textbox', { name: 'What should change?' }), 'Animate the X faster')
    await user.click(within(sheet).getByRole('button', { name: 'Send' }))
    await waitFor(() => expect(lastCommand('run.resolveApproval')?.args).toEqual({ runID: 3, approved: false, note: 'Animate the X faster', requestID: 31 }))
  })
})

describe('Details drawer', () => {
  it('shows the Task tab: stages, branch, app runner, changes, checks and workers', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open task details' }))
    const drawer = screen.getByRole('complementary', { name: 'Chat details' })
    expect(within(drawer).getByRole('tab', { name: 'Task' })).toHaveAttribute('aria-selected', 'true')
    const stages = within(drawer).getByRole('list', { name: 'Stages' })
    expect(within(stages).getAllByRole('listitem').map((item) => item.textContent)).toEqual(['Plan, done', 'Build, done', 'Review, done', 'Merge, current'])
    expect(within(drawer).getByText('saturn/hamburger-menu')).toBeInTheDocument()
    expect(within(drawer).getByText('from main')).toBeInTheDocument()
    expect(within(drawer).getByText('App runs from the Mac')).toBeInTheDocument()
    expect(within(drawer).getByText('make dev')).toBeInTheDocument()
    const changes = within(drawer).getByRole('region', { name: 'Changes' })
    await waitFor(() => expect(within(changes).getByText('src/Hamburger.tsx')).toBeInTheDocument())
    expect(within(changes).getByText('· 7 files')).toBeInTheDocument()
    const checks = within(drawer).getByRole('region', { name: 'Checks' })
    expect(within(checks).getByText('5 of 5 passed')).toBeInTheDocument()
    expect(within(checks).getByText('E2E · mobile')).toBeInTheDocument()
    expect(within(checks).getByText('1m 12s')).toBeInTheDocument()
    const workers = within(drawer).getByRole('region', { name: 'Workers' })
    expect(within(workers).getByText('Front-end Dev')).toBeInTheDocument()
    expect(within(workers).getByText('Reviewer')).toBeInTheDocument()
    expect(within(drawer).getByRole('button', { name: 'Push' })).toBeDisabled()
    expect(within(drawer).queryByText('Open PR')).not.toBeInTheDocument()
    expect(screen.queryByText('Usage')).not.toBeInTheDocument()
    expect(screen.queryByText('Settings')).not.toBeInTheDocument()
  })

  it('pushes a finished, unmerged run with run.push', async () => {
    server = await startFixture({ 'run.push': () => 'Pushed saturn/hamburger-menu to origin.' })
    await renderApp(server)
    server.pushChanges([upsert('run', 3, {
      projectId: 1, taskId: 3, workflow: 'delivery', status: 'succeeded', costUSD: 4.15, startedAt: '2026-11-25 13:44:00.000', endedAt: '2026-11-25 14:30:00.000',
      title: 'Hamburger menu for mobile', workflowSnapshot: '', engineState: '{}', deliveryBranch: 'saturn/hamburger-menu', baseBranch: 'main', filesChanged: 7, linesChanged: 210,
    })])
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open task details' }))
    const push = within(screen.getByRole('complementary', { name: 'Chat details' })).getByRole('button', { name: 'Push' })
    await waitFor(() => expect(push).toBeEnabled())
    await user.click(push)
    await waitFor(() => expect(lastCommand('run.push')?.args).toEqual({ runID: 3 }))
    expect(await screen.findByRole('alert')).toHaveTextContent('Pushed saturn/hamburger-menu to origin.')
  })

  it('shows the Project tab: summary, stats and agents', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open task details' }))
    const drawer = screen.getByRole('complementary', { name: 'Chat details' })
    await user.click(within(drawer).getByRole('tab', { name: 'Project' }))
    expect(within(drawer).getByRole('heading', { name: 'Project' })).toBeInTheDocument()
    expect(within(drawer).getByText('/Users/dev/code/monorepo')).toBeInTheDocument()
    expect(within(drawer).getByRole('region', { name: 'Summary' })).toHaveTextContent('6 chats and 2 runs in this project, 1 merged.')
    const stat = (label: string) => within(drawer).getByText(label).previousSibling?.textContent
    expect(stat('Active chats')).toBe('5')
    expect(stat('Needs you')).toBe('1')
    expect(within(drawer).queryByText('Finished')).toBeNull()
    expect(stat('Workers running')).toBe('0')
    const agents = within(drawer).getByRole('region', { name: 'Agents' })
    expect(within(agents).getByText('Front-end Dev')).toBeInTheDocument()
    expect(within(agents).getByText('Opus 5.5 · Checker')).toBeInTheDocument()
  })

  it('shows the Log tab timeline', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open task details' }))
    const drawer = screen.getByRole('complementary', { name: 'Chat details' })
    await user.click(within(drawer).getByRole('tab', { name: 'Log' }))
    const log = within(drawer).getByRole('log', { name: 'Chat progress' })
    const items = within(log).getAllByRole('listitem').map((item) => item.textContent)
    expect(items[0]).toContain('Chat opened in monorepo')
    expect(items.some((text) => text?.includes('Front-end Dev') && text.includes('Built the menu and the focus trap'))).toBe(true)
    expect(items.some((text) => text?.includes('Checks ✓') && text.includes('Checks · Passed'))).toBe(true)
    expect(items.some((text) => text?.includes('Approval') && text.includes('Approve the hamburger menu'))).toBe(true)
  })

  it('updates live when the run changes', async () => {
    server = await startFixture()
    await renderApp(server)
    expect(screen.getByRole('img', { name: 'Ready to merge' })).toBeInTheDocument()
    server.pushChanges([upsert('run', 3, {
      projectId: 1, taskId: 3, workflow: 'delivery', currentStep: 'check:Reviewer', status: 'running', startedAt: '2026-11-25 13:44:00.000',
      title: 'Hamburger menu for mobile', workflowSnapshot: '', engineState: JSON.stringify({ crew: { checkers: [{ name: 'Reviewer', role: 'reviewer' }] } }),
    }), upsert('chatRequest', 31, { projectId: 1, taskId: 3, runId: 3, kind: 'approval', title: 'Approve the hamburger menu', status: 'answered', createdAt: '2026-11-25 14:22:00.000' })])
    expect(await screen.findByRole('img', { name: 'In review' })).toBeInTheDocument()
    expect(useApp.getState().version).toBeGreaterThan(1)
  })
})
