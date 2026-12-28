import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it, vi } from 'vitest'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { DIFF, renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

const ORIGIN = {
  branch: 'main', upstream: 'origin/main', ahead: 2, behind: 1, checkedAt: '2026-11-25T14:30:00Z',
  recent: [{ sha: '9f3c2ab41d', subject: 'Merge hamburger menu', date: '2026-11-25T14:20:00Z' }],
}

const CRITERIA = [
  { criterion: 'The menu opens on tap', status: 'pass', evidence: 'nav.spec.ts passed.' },
  { criterion: 'Keyboard reachable', status: 'fail', evidence: 'Focus is lost.' },
  { criterion: 'Looks right at 390px', status: 'notVerified' },
  { criterion: 'Dark mode', status: 'pending' },
]

function sent(name: string) {
  return server!.commands.filter((command) => command.name === name)
}

async function openDetails() {
  await userEvent.setup().click(screen.getByRole('button', { name: 'Open task details' }))
  return screen.getByRole('complementary', { name: 'Chat details' })
}

describe('Commander details', () => {
  it('shows tasks, origin, spend and the app card and none of the task sections', async () => {
    server = await startFixture({ 'project.originStatus': () => ORIGIN })
    await renderApp(server, 1)
    const drawer = await openDetails()
    const tasks = within(drawer).getByRole('region', { name: 'Tasks' })
    expect(within(tasks).getByRole('group', { name: 'Ready to merge' })).toBeInTheDocument()
    expect(within(tasks).getByRole('button', { name: /Hamburger menu/ })).toBeInTheDocument()
    const origin = await within(drawer).findByRole('region', { name: 'Main vs origin' })
    expect(await within(origin).findByText('2 commits not pushed / 1 behind')).toBeInTheDocument()
    expect(within(origin).getByText('Merge hamburger menu')).toBeInTheDocument()
    expect(within(drawer).getByRole('region', { name: 'Spend' })).toBeInTheDocument()
    expect(within(drawer).getByText('App runs from the Mac')).toBeInTheDocument()
    for (const name of ['Changes', 'Checks', 'Workers']) expect(within(drawer).queryByRole('region', { name })).toBeNull()
    expect(within(drawer).queryByRole('button', { name: 'Review changes' })).toBeNull()
  })

  it('opens a task chat from its row', async () => {
    server = await startFixture({ 'project.originStatus': () => ORIGIN })
    await renderApp(server, 1)
    const drawer = await openDetails()
    await userEvent.setup().click(within(drawer).getByRole('button', { name: /Hamburger menu/ }))
    await waitFor(() => expect(sent('chat.markViewed').some((command) => (command.args as { chatID?: number }).chatID === 3)).toBe(true))
  })

  it('confirms before pushing main and refreshes the status afterwards', async () => {
    let ahead = 2
    server = await startFixture({
      'project.originStatus': () => ({ ...ORIGIN, ahead, behind: 0 }),
      'project.push': () => { ahead = 0; return { ok: true, output: 'pushed' } },
    })
    await renderApp(server, 1)
    const drawer = await openDetails()
    const origin = await within(drawer).findByRole('region', { name: 'Main vs origin' })
    const user = userEvent.setup()
    await within(origin).findByText('2 commits not pushed / 0 behind')
    await user.click(within(origin).getByRole('button', { name: 'Push' }))
    const confirm = within(origin).getByRole('group', { name: 'Confirm push' })
    await user.click(within(confirm).getByRole('button', { name: 'Cancel' }))
    expect(sent('project.push')).toHaveLength(0)
    await user.click(within(origin).getByRole('button', { name: 'Push' }))
    await user.click(within(within(origin).getByRole('group', { name: 'Confirm push' })).getByRole('button', { name: 'Push to origin' }))
    await waitFor(() => expect(sent('project.push').map((command) => command.args)).toEqual([{ projectId: 1 }]))
    expect(await within(origin).findByText('0 commits not pushed / 0 behind')).toBeInTheDocument()
    expect(within(origin).getByRole('button', { name: 'Push' })).toBeDisabled()
  })

  it('shows the push failure inline', async () => {
    server = await startFixture({ 'project.originStatus': () => ORIGIN, 'project.push': () => ({ ok: false, output: 'rejected: non-fast-forward' }) })
    await renderApp(server, 1)
    const drawer = await openDetails()
    const origin = await within(drawer).findByRole('region', { name: 'Main vs origin' })
    const user = userEvent.setup()
    await within(origin).findByText(/2 commits not pushed/)
    await user.click(within(origin).getByRole('button', { name: 'Push' }))
    await user.click(within(origin).getByRole('button', { name: 'Push to origin' }))
    expect(await within(origin).findByRole('alert')).toHaveTextContent('rejected: non-fast-forward')
  })
})

describe('General details', () => {
  it('lists tasks with their project and has no origin card', async () => {
    server = await startFixture({ 'project.originStatus': () => ORIGIN })
    await renderApp(server, 1)
    server.pushChanges([
      upsert('project', 900, { name: 'All projects', path: '/Users/dev', isOpen: true, kind: 'global', settings: '{}', createdAt: '2026-11-25 15:00:00.000', lastOpenedAt: '2026-11-25 15:00:00.000' }),
      upsert('task', 901, { projectId: 900, title: 'General', status: 'incoming', kind: 'chat', createdAt: '2026-11-25 15:00:00.000', updatedAt: '2026-11-25 15:00:00.000' }),
    ])
    const { useApp } = await import('../src/store')
    useApp.setState({ chatID: 901 })
    const drawer = await openDetails()
    const tasks = within(drawer).getByRole('region', { name: 'Tasks' })
    expect(within(tasks).getByRole('button', { name: /Hamburger menu/ })).toHaveTextContent('monorepo')
    expect(within(drawer).queryByRole('region', { name: 'Main vs origin' })).toBeNull()
    expect(sent('project.originStatus')).toHaveLength(0)
  })
})

describe('Task details', () => {
  async function renderTask() {
    server = await startFixture({ 'run.criteria': () => CRITERIA })
    await renderApp(server, 3)
    server.pushChanges([
      upsert('pin', 1, { runId: 3, file: 'src/MobileMenu.tsx', startLine: 42, title: 'Focus trap never released', status: 'open', category: 'correctness' }),
      upsert('pin', 2, { runId: 3, file: 'src/App.tsx', startLine: 7, title: 'Already fixed', status: 'resolved', category: 'style' }),
      upsert('evidence', 1, { runId: 3, kind: 'screenshot', title: 'Menu open' }),
    ])
    return openDetails()
  }

  it('lists criteria and expands the evidence of one', async () => {
    const drawer = await renderTask()
    const criteria = await within(drawer).findByRole('region', { name: 'Acceptance criteria' })
    expect(within(criteria).getByText('1/4')).toBeInTheDocument()
    expect(sent('run.criteria').map((command) => command.args)).toContainEqual({ runId: 3 })
    const first = within(criteria).getByRole('button', { name: /The menu opens on tap/ })
    expect(first).toHaveAttribute('aria-expanded', 'false')
    expect(within(criteria).queryByText('nav.spec.ts passed.')).toBeNull()
    await userEvent.setup().click(first)
    expect(first).toHaveAttribute('aria-expanded', 'true')
    expect(within(criteria).getByText('nav.spec.ts passed.')).toBeInTheDocument()
    expect(within(criteria).getByRole('button', { name: /Dark mode/ })).toBeDisabled()
  })

  it('shows open pins before the check rows and opens a screenshot full size', async () => {
    const drawer = await renderTask()
    const checks = within(drawer).getByRole('region', { name: 'Checks' })
    const pins = await within(checks).findByLabelText('Open pins')
    expect(within(pins).getByText('Focus trap never released')).toBeInTheDocument()
    expect(within(checks).queryByText('Already fixed')).toBeNull()
    expect(pins.compareDocumentPosition(within(checks).getByText('E2E · mobile')) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy()
    const user = userEvent.setup()
    await user.click(await within(checks).findByRole('button', { name: 'Open screenshot Menu open' }))
    const full = screen.getByRole('dialog', { name: 'Screenshot: Menu open' })
    await user.click(within(full).getByRole('button', { name: 'Close screenshot' }))
    expect(screen.queryByRole('dialog', { name: 'Screenshot: Menu open' })).toBeNull()
  })

  it('keeps Review changes and shows workers with a model', async () => {
    const drawer = await renderTask()
    expect(within(drawer).getByRole('button', { name: 'Review changes' })).toBeInTheDocument()
    const workers = within(drawer).getByRole('region', { name: 'Workers' })
    expect(within(workers).getByText('Front-end Dev')).toBeInTheDocument()
    expect(within(workers).getAllByText('Opus 5.5').length).toBeGreaterThan(0)
  })

  it('opens the clicked file in the review instead of the whole review', async () => {
    server = await startFixture({
      'run.criteria': () => CRITERIA,
      'run.diffSummary': () => ({ ...DIFF, files: [{ path: 'src/MobileMenu.tsx', added: 96, deleted: 4 }] }),
    })
    await renderApp(server, 3)
    const drawer = await openDetails()
    const changes = within(drawer).getByRole('region', { name: 'Changes' })
    await userEvent.setup().click(await within(changes).findByRole('button', { name: /src\/MobileMenu\.tsx/ }))
    const review = screen.getByRole('dialog', { name: 'Review changes' })
    const files = within(review).getByRole('region', { name: 'Changed files' })
    const selected = await within(files).findByText('src/MobileMenu.tsx')
    expect(selected.closest('li')).toHaveAttribute('aria-current', 'true')
    expect(within(selected.closest('li')!).getByText('+96')).toBeInTheDocument()
    expect(within(files).getByText('src/App.tsx').closest('li')).not.toHaveAttribute('aria-current')
  })

  it('opens the whole review from the more row', async () => {
    const paths = Array.from({ length: 10 }, (_, index) => `src/file${index}.ts`)
    server = await startFixture({ 'run.criteria': () => CRITERIA, 'run.diffSummary': () => ({ paths, added: 10, deleted: 0 }) })
    await renderApp(server, 3)
    const drawer = await openDetails()
    await userEvent.setup().click(await within(drawer).findByRole('button', { name: '2 more' }))
    const review = screen.getByRole('dialog', { name: 'Review changes' })
    await within(review).findByText('src/file0.ts')
    expect(within(review).queryByRole('listitem', { current: true })).toBeNull()
  })

  it('shows a placeholder when a screenshot fails to load', async () => {
    server = await startFixture({ 'run.criteria': () => CRITERIA })
    await renderApp(server, 3)
    const { selectFocus, useApp } = await import('../src/store')
    vi.spyOn(selectFocus(useApp.getState())!.connection, 'readFile').mockRejectedValue(new Error('denied'))
    server.pushChanges([upsert('evidence', 1, { runId: 3, kind: 'screenshot', title: 'Menu open' })])
    const drawer = await openDetails()
    expect(await within(drawer).findByRole('img', { name: 'Couldn’t load Menu open' })).toBeInTheDocument()
  })
})
