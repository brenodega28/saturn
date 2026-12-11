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

describe('Chats drawer', () => {
  it('lists Ready to merge, then projects with their chats, the Finished row and the machines', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    expect(within(drawer).getAllByRole('region').map((region) => region.getAttribute('aria-label'))).toEqual(['Ready to merge', 'Projects', 'Finished', 'Machines'])
    const ready = within(drawer).getByRole('region', { name: 'Ready to merge' })
    expect(within(ready).getByRole('button', { name: /^Hamburger menu for mobile/ })).toBeInTheDocument()
    const projects = within(within(drawer).getByRole('region', { name: 'Projects' }))
    expect(projects.getByRole('heading', { name: 'Projects 4 Active first' })).toBeInTheDocument()
    const names = projects.getAllByRole('button', { name: /, Commander · / }).map((row) => row.getAttribute('aria-label')!.split(',')[0])
    expect(names).toEqual(['perigee', 'ensemble', 'monorepo', 'atlas'])
    expect(projects.getByRole('button', { name: 'perigee, Commander · Local, 2 need you' })).toBeInTheDocument()
    expect(projects.getByRole('button', { name: 'ensemble, Commander · SSH · dev@buildbox, 1 running' })).toBeInTheDocument()
    const titles = (project: string) => within(projects.getByRole('list', { name: `${project} chats` })).queryAllByRole('button', { name: /,/ }).map((row) => row.querySelector('.name')?.textContent)
    expect(titles('perigee')).toEqual(['Add a CHANGELOG entry for 2.4', 'Let’s work on phase 1'])
    expect(titles('ensemble')).toEqual(['Check the deploy script on the build box'])
    expect(projects.queryByRole('list', { name: 'monorepo chats' })).toBeNull()
    expect(within(drawer).getByRole('button', { name: /^Finished 1 · Closed 1/ })).toBeInTheDocument()
    expect(within(drawer).getByRole('img', { name: 'Stuck · needs you' })).toBeInTheDocument()
    expect(within(drawer).getByText('$0.62')).toBeInTheDocument()
  })

  it('expands and collapses a project with its chevron and remembers it', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    await user.click(within(drawer).getByRole('button', { name: 'Expand monorepo' }))
    expect(within(drawer).getByRole('list', { name: 'monorepo chats' })).toHaveTextContent('No active chats · New chat')
    expect(localStorage.getItem(`sidebar.projectOpen.${useApp.getState().daemonID}-1`)).toBe('true')
    await user.click(within(drawer).getByRole('button', { name: 'Collapse perigee' }))
    expect(within(drawer).queryByRole('list', { name: 'perigee chats' })).toBeNull()
    expect(localStorage.getItem(`sidebar.projectOpen.${useApp.getState().daemonID}-3`)).toBe('false')
  })

  it('shows a worker dropdown under a chat', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    await user.click(within(within(drawer).getByRole('list', { name: 'ensemble chats' })).getByRole('button', { name: '1 subtask · 0 done' }))
    expect(within(drawer).getByText('Read the deploy script and list what breaks')).toBeInTheDocument()
    expect(within(drawer).getByText('Running')).toBeInTheDocument()
  })

  it('filters to what needs you, lists only those chats and restores on a second tap', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    const toggle = within(drawer).getByRole('button', { name: 'Needs you, 2 waiting' })
    await user.click(toggle)
    expect(toggle).toHaveAttribute('aria-pressed', 'true')
    expect(localStorage.getItem('sidebar.needsYouOnly')).toBe('true')
    const projects = within(within(drawer).getByRole('region', { name: 'Projects' }))
    expect(projects.getByRole('heading', { name: 'Needs you 1 Tap again to show all' })).toBeInTheDocument()
    expect(projects.getAllByRole('button', { name: /, Commander · / })).toHaveLength(1)
    expect(within(projects.getByRole('list', { name: 'perigee chats' })).getAllByRole('button', { name: /,/ })).toHaveLength(2)
    expect(within(drawer).queryByRole('region', { name: 'Finished' })).toBeNull()
    await user.click(toggle)
    expect(localStorage.getItem('sidebar.needsYouOnly')).toBe('false')
    expect(projects.getAllByRole('button', { name: /, Commander · / })).toHaveLength(4)
  })

  it('opens the Commander chat from the project row and starts a new chat from an empty project', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    await user.click(within(drawer).getByRole('button', { name: 'Expand atlas' }))
    await user.click(within(within(drawer).getByRole('list', { name: 'atlas chats' })).getByRole('button', { name: 'New chat' }))
    expect(useApp.getState().composing).toBe(true)
    expect(useApp.getState().composingProjectID).toBe(4)
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    await user.click(within(screen.getByRole('navigation', { name: 'Chats' })).getByRole('button', { name: /^monorepo, Commander/ }))
    expect(useApp.getState().chatID).toBe(11)
    expect(screen.queryByRole('navigation', { name: 'Chats' })).not.toBeInTheDocument()
  })

  it('opens the first chat in drawer order when none is chosen', async () => {
    server = await startFixture()
    await renderApp(server, null)
    expect(await screen.findByRole('heading', { name: 'Hamburger menu for mobile', level: 1 })).toBeInTheDocument()
  })

  it('filters by search and opens a tapped chat', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Open chats' }))
    const drawer = screen.getByRole('navigation', { name: 'Chats' })
    await user.type(within(drawer).getByRole('searchbox', { name: 'Search chats and projects' }), 'deploy')
    expect(within(drawer).queryByRole('button', { name: /^perigee/ })).toBeNull()
    await user.click(within(drawer).getByRole('button', { name: /Check the deploy script/ }))
    expect(screen.queryByRole('navigation', { name: 'Chats' })).not.toBeInTheDocument()
    expect(screen.getByRole('heading', { name: 'Check the deploy script on the build box' })).toBeInTheDocument()
    await waitFor(() => expect(lastCommand('chat.markViewed')?.args).toEqual({ chatID: 4 }))
  })
})

describe('Chat screen', () => {
  it('renders the header, Commander messages, spec card, events, review card and composer line', async () => {
    server = await startFixture()
    await renderApp(server)
    const header = screen.getByRole('banner')
    expect(within(header).getByRole('heading', { name: 'Hamburger menu for mobile' })).toBeInTheDocument()
    expect(within(header).getByRole('img', { name: 'Ready to merge' })).toBeInTheDocument()
    expect(within(header).getByText(/monorepo · This Mac/)).toBeInTheDocument()
    expect(within(header).getByText('$4.15')).toBeInTheDocument()
    expect(within(header).getByRole('img', { name: /3 chats need you/ })).toBeInTheDocument()

    const log = screen.getByRole('log', { name: 'Chat with the Pilot' })
    expect(within(log).getByText('In mobile, create a hamburger icon with animation that opens a menu')).toBeInTheDocument()
    expect(within(log).getByText('One task for Front-end Dev, then a review. You approved the spec.')).toBeInTheDocument()
    const spec = within(log).getByRole('region', { name: /Spec Hamburger menu/ })
    expect(within(spec).getByText('Approved')).toBeInTheDocument()
    expect(within(spec).getByText('3 acceptance criteria')).toBeInTheDocument()
    expect(within(log).getByRole('button', { name: /Front-end Dev · Build/ })).toHaveTextContent('Built the menu and the focus trap')
    expect(within(log).getByRole('button', { name: /Reviewer · Review/ })).toBeInTheDocument()

    const review = within(log).getByRole('region', { name: 'Ready for your review' })
    expect(within(review).getByText(/Focus is trapped while it’s open/)).toBeInTheDocument()
    await waitFor(() => expect(within(review).getByLabelText('186 lines added, 24 removed')).toBeInTheDocument())
    expect(within(review).getByText('7 files')).toBeInTheDocument()
    expect(within(review).getByText('checks 5/5 ✓')).toBeInTheDocument()
    expect(within(log).queryByRole('region', { name: 'Approval' })).not.toBeInTheDocument()

    expect(screen.getByText('Feature delivery')).toBeInTheDocument()
    expect(screen.getByText('Opus · Medium')).toBeInTheDocument()
  })

  it('shows a typing line while a worker runs', async () => {
    server = await startFixture()
    await renderApp(server, 4)
    expect(screen.getByRole('status')).toHaveTextContent('Claude Code is working on read the deploy script and list what breaks')
  })

  it('sends a message with chat.send and streams the reply in', async () => {
    server = await startFixture({
      'chat.send': (args, fixture) => {
        fixture.pushChanges([upsert('chatMessage', 600, { projectId: 1, taskId: 3, kind: 'user', text: args.text, createdAt: '2026-11-25 15:00:00.000' })])
        setTimeout(() => fixture.pushChanges([upsert('chatMessage', 601, { projectId: 1, taskId: 3, kind: 'agent', text: 'On it. I’ll ask the Reviewer to look again.', createdAt: '2026-11-25 15:00:05.000' })]), 30)
        return {}
      },
    })
    await renderApp(server)
    const user = userEvent.setup()
    const box = screen.getByRole('textbox', { name: 'Message the Pilot' })
    expect(screen.getByRole('button', { name: 'Send' })).toBeDisabled()
    await user.type(box, 'Make the icon a bit larger')
    await user.click(screen.getByRole('button', { name: 'Send' }))
    await waitFor(() => expect(lastCommand('chat.send')?.args).toEqual({ chatID: 3, text: 'Make the icon a bit larger', attachments: [] }))
    expect(await screen.findByText('Make the icon a bit larger', { selector: '.bubble' })).toBeInTheDocument()
    expect(await screen.findByText('On it. I’ll ask the Reviewer to look again.')).toBeInTheDocument()
    expect(box).toHaveValue('')
  })

  it('answers a Commander question with an option', async () => {
    server = await startFixture({
      'approval.answerQuestion': (args, fixture) => {
        fixture.pushChanges([upsert('chatRequest', 11, {
          projectId: 1, taskId: 1, agentId: 1, kind: 'question', title: 'How strict should the limit be?', body: '', status: 'answered', response: args.text,
          questions: '[{"question":"Which limit should anonymous clients get?","options":["60 per minute","600 per hour"]}]', createdAt: '2026-11-25 13:40:00.000',
        })])
        return {}
      },
    })
    await renderApp(server, 1)
    const user = userEvent.setup()
    const card = screen.getByRole('region', { name: 'Question from the chat' })
    expect(within(card).getByText('Which limit should anonymous clients get?')).toBeInTheDocument()
    await user.click(within(card).getByRole('button', { name: '60 per minute' }))
    await waitFor(() => expect(lastCommand('approval.answerQuestion')?.args).toEqual({ requestID: 11, text: '60 per minute' }))
    expect(await within(card).findByText('You answered: 60 per minute')).toBeInTheDocument()
  })

  it('answers a permission prompt', async () => {
    server = await startFixture({ 'approval.answerPermission': () => ({}) })
    await renderApp(server, 9)
    const user = userEvent.setup()
    const card = screen.getByRole('region', { name: 'Permission request' })
    await user.click(within(card).getByRole('button', { name: 'Allow' }))
    await waitFor(() => expect(lastCommand('approval.answerPermission')?.args).toEqual({ permissionRequestID: 5, decision: 'allow' }))
  })

  it('approves a spec with chat.approveSpec and reads it', async () => {
    server = await startFixture({ 'chat.approveSpec': () => 12 })
    await renderApp(server, 5)
    const user = userEvent.setup()
    const spec = screen.getByRole('region', { name: /Spec E2E coverage check/ })
    expect(within(spec).getByText('Needs approval')).toBeInTheDocument()
    await user.click(within(spec).getByRole('button', { name: 'Read spec' }))
    expect(await within(spec).findByText(/A read-only spec/)).toBeInTheDocument()
    await user.click(within(spec).getByRole('button', { name: 'Approve & start' }))
    await waitFor(() => expect(lastCommand('chat.approveSpec')?.args).toEqual({ chatID: 5 }))
  })

  it('opens and closes the spec quick view, and leaves it off older cards', async () => {
    server = await startFixture()
    await renderApp(server, 5)
    const user = userEvent.setup()
    const old = screen.getByRole('region', { name: /Spec E2E coverage check/ })
    expect(within(old).queryByRole('button', { name: 'Quick view' })).not.toBeInTheDocument()
    server.pushChanges([upsert('chatMessage', 700, {
      projectId: 1, taskId: 5, kind: 'specDraft', title: 'Quick spec', status: 'open', createdAt: '2026-11-24 16:10:00.000',
      text: '{"brief":"Adds an e2e test for the whole flow.","criteria":2,"criteriaText":["The test passes","It runs in CI"],"version":1}',
    })])
    const spec = await screen.findByRole('region', { name: /Spec Quick spec/ })
    const toggle = within(spec).getByRole('button', { name: 'Quick view' })
    expect(toggle).toHaveAttribute('aria-expanded', 'false')
    const body = document.getElementById(toggle.getAttribute('aria-controls')!)!
    expect(body).not.toBeVisible()
    await user.click(toggle)
    expect(toggle).toHaveAttribute('aria-expanded', 'true')
    expect(body).toBeVisible()
    expect(within(body).getByText('Adds an e2e test for the whole flow.')).toBeInTheDocument()
    expect(within(body).getAllByRole('listitem').map((item) => item.textContent)).toEqual(['The test passes', 'It runs in CI'])
    await user.click(toggle)
    expect(toggle).toHaveAttribute('aria-expanded', 'false')
    expect(body).not.toBeVisible()
  })

  it('lists each spec worker with its approved model and reason', async () => {
    server = await startFixture()
    await renderApp(server, 5)
    const old = screen.getByRole('region', { name: /Spec E2E coverage check/ })
    expect(within(old).queryByRole('list', { name: 'Crew and models' })).not.toBeInTheDocument()
    const workers = [
      { role: 'builder', name: 'Front-end Dev', model: 'sonnet', model_reason: 'UI tweak in two files' },
      { role: 'qa-tester', name: 'QA', model: 'opus', model_reason: 'Runs the full app flow' },
      { role: 'builder', name: 'Docs' },
      { name: 'broken' },
    ]
    server.pushChanges([upsert('chatMessage', 701, {
      projectId: 1, taskId: 5, kind: 'specDraft', title: 'Crew spec', status: 'open', createdAt: '2026-11-24 16:10:00.000',
      text: JSON.stringify({ criteria: 1, version: 1, workers }),
    })])
    const spec = await screen.findByRole('region', { name: /Spec Crew spec/ })
    const rows = within(within(spec).getByRole('list', { name: 'Crew and models' })).getAllByRole('listitem')
    expect(rows.map((row) => row.textContent)).toEqual([
      'Front-end Devbuildersonnet' + 'UI tweak in two files',
      'QAqa-testeropus' + 'Runs the full app flow',
      'Docsbuilder',
    ])
  })

  it('shows a command failure, including forbidden', async () => {
    server = await startFixture({ 'chat.approveSpec': () => ({ error: { code: 'forbidden', message: 'Remote devices can’t run chat.approveSpec.' } }) })
    await renderApp(server, 5)
    const user = userEvent.setup()
    await user.click(screen.getByRole('button', { name: 'Approve & start' }))
    expect(await screen.findByRole('alert')).toHaveTextContent('Couldn’t approve the spec: Remote devices can’t run chat.approveSpec.')
  })
})

describe('Slash commands', () => {
  it('suggests /onboarding for "/", fills it with Tab and closes when nothing matches', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    const box = screen.getByRole('textbox', { name: 'Message the Pilot' })
    await user.type(box, '/')
    const list = screen.getByRole('listbox', { name: 'Commands' })
    expect(within(list).getByRole('option', { name: /\/onboarding Rerun project onboarding with the Commander/ })).toHaveAttribute('aria-selected', 'true')
    await user.type(box, 'x')
    expect(screen.queryByRole('listbox', { name: 'Commands' })).not.toBeInTheDocument()
    await user.clear(box)
    await user.type(box, '/onb')
    await user.keyboard('{Tab}')
    expect(box).toHaveValue('/onboarding ')
    expect(screen.queryByRole('listbox', { name: 'Commands' })).not.toBeInTheDocument()
  })

  it('picks a command with a click', async () => {
    server = await startFixture()
    await renderApp(server)
    const user = userEvent.setup()
    const box = screen.getByRole('textbox', { name: 'Message the Pilot' })
    await user.type(box, '/')
    await user.click(screen.getByRole('option', { name: /\/onboarding/ }))
    expect(box).toHaveValue('/onboarding ')
  })

  it('sends /onboarding as chat.rerunOnboarding, not as a message', async () => {
    server = await startFixture({ 'chat.rerunOnboarding': (args) => ({ id: args.chatID, projectId: 1, isOnboarding: true }) })
    await renderApp(server)
    const user = userEvent.setup()
    const box = screen.getByRole('textbox', { name: 'Message the Pilot' })
    await user.type(box, '/onb')
    await user.keyboard('{Enter}')
    expect(box).toHaveValue('/onboarding ')
    await user.click(screen.getByRole('button', { name: 'Send' }))
    await waitFor(() => expect(lastCommand('chat.rerunOnboarding')?.args).toEqual({ chatID: 3 }))
    expect(lastCommand('chat.send')).toBeUndefined()
    expect(box).toHaveValue('')
  })

  it('shows the error when onboarding can’t restart', async () => {
    server = await startFixture({ 'chat.rerunOnboarding': () => ({ error: { code: 'failed', message: 'Onboarding can’t restart while a run in this chat is going.' } }) })
    await renderApp(server)
    const user = userEvent.setup()
    await user.type(screen.getByRole('textbox', { name: 'Message the Pilot' }), '/onboarding ')
    await user.click(screen.getByRole('button', { name: 'Send' }))
    expect(await screen.findByRole('alert')).toHaveTextContent('Couldn’t restart onboarding: Onboarding can’t restart while a run in this chat is going.')
    expect(screen.getByRole('textbox', { name: 'Message the Pilot' })).toHaveValue('/onboarding ')
  })
})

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
      projectId: 1, taskId: 3, workflow: 'feature-delivery', status: 'succeeded', costUSD: 4.15, startedAt: '2026-11-25 13:44:00.000', endedAt: '2026-11-25 14:30:00.000',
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
    expect(stat('Finished')).toBe('1')
    expect(stat('Workers running')).toBe('0')
    const agents = within(drawer).getByRole('region', { name: 'Agents' })
    expect(within(agents).getByText('Front-end Dev')).toBeInTheDocument()
    expect(within(agents).getByText('Opus · Checker')).toBeInTheDocument()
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
      projectId: 1, taskId: 3, workflow: 'feature-delivery', currentStep: 'review', status: 'running', startedAt: '2026-11-25 13:44:00.000',
      title: 'Hamburger menu for mobile', workflowSnapshot: 'name: Feature delivery\nsteps:\n  - id: review\n    type: agent\n    agent: checker\n', engineState: '{}',
    }), upsert('chatRequest', 31, { projectId: 1, taskId: 3, runId: 3, kind: 'approval', title: 'Approve the hamburger menu', status: 'answered', createdAt: '2026-11-25 14:22:00.000' })])
    expect(await screen.findByRole('img', { name: 'In review' })).toBeInTheDocument()
    expect(useApp.getState().version).toBeGreaterThan(1)
  })
})
