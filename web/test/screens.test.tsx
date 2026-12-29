import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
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
    expect(within(spec).getByText('Task started')).toBeInTheDocument()
    expect(within(spec).getByText('3 acceptance criteria')).toBeInTheDocument()
    expect(within(log).getByRole('button', { name: /Front-end Dev · Build/ })).toHaveTextContent('Built the menu and the focus trap')
    expect(within(log).getByRole('button', { name: /^Reviewer/ })).toBeInTheDocument()

    const review = within(log).getByRole('region', { name: 'Ready for your review' })
    expect(within(review).getByText(/Focus is trapped while it’s open/)).toBeInTheDocument()
    await waitFor(() => expect(within(review).getByLabelText('186 lines added, 24 removed')).toBeInTheDocument())
    expect(within(review).getByText('7 files')).toBeInTheDocument()
    expect(within(review).getByText('checks 5/5 ✓')).toBeInTheDocument()
    expect(within(log).queryByRole('region', { name: 'Approval' })).not.toBeInTheDocument()

    expect(screen.queryByText('Feature delivery')).not.toBeInTheDocument()
    expect(screen.getByText('Opus 5.5 · Medium')).toBeInTheDocument()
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
    expect(card).toHaveClass('bg-ready')
    expect(within(card).getByText('Needs you')).toHaveClass('bg-ready', 'tone-ready')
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
    expect(within(spec).getByText('Waiting for your approval')).toBeInTheDocument()
    await user.click(within(spec).getByRole('button', { name: 'Read spec' }))
    expect(await within(spec).findByText(/A read-only spec/)).toBeInTheDocument()
    await user.click(within(spec).getByRole('button', { name: 'Approve & start' }))
    await waitFor(() => expect(lastCommand('chat.approveSpec')?.args).toEqual({ chatID: 5 }))
  })

  it('denies a spec with chat.denySpec', async () => {
    server = await startFixture({ 'chat.denySpec': () => ({}) })
    await renderApp(server, 5)
    const spec = screen.getByRole('region', { name: /Spec E2E coverage check/ })
    await userEvent.setup().click(within(spec).getByRole('button', { name: 'Deny' }))
    await waitFor(() => expect(lastCommand('chat.denySpec')?.args).toEqual({ chatID: 5 }))
  })

  it('shows a denied spec as Denied with no actions', async () => {
    server = await startFixture()
    await renderApp(server, 5)
    server.pushChanges([upsert('chatMessage', 702, {
      projectId: 1, taskId: 5, kind: 'specDraft', title: 'Denied spec', status: 'denied', createdAt: '2026-11-24 16:10:00.000',
      text: JSON.stringify({ criteria: 1, version: 1 }),
    })])
    const spec = await screen.findByRole('region', { name: /Spec Denied spec/ })
    expect(within(spec).getByText('Denied')).toBeInTheDocument()
    expect(within(spec).queryByRole('button', { name: 'Deny' })).not.toBeInTheDocument()
    expect(within(spec).queryByRole('button', { name: 'Approve & start' })).not.toBeInTheDocument()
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
      'Front-end DevbuilderSonnet$$UI tweak in two files',
      'QAqa testerOpus$$$Runs the full app flow',
      'DocsbuilderDefault',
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
