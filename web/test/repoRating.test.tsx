import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { useApp } from '../src/store'
import type { CommandHandler, FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

const FIXTURE = JSON.parse(readFileSync(resolve(__dirname, '../fixtures/repo-rating.json'), 'utf8'))
const DETAIL = { ...FIXTURE.payload, report: FIXTURE.report, fixes: FIXTURE.payload.fixes.map((fix: { id: string }) => ({ ...fix, prompt: FIXTURE.prompts[fix.id] })) }
const RATING_CHAT = 11

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

function commandsNamed(name: string) {
  return server!.commands.filter((command) => command.name === name)
}

async function openRating(handlers: Record<string, CommandHandler> = {}) {
  server = await startFixture({ 'chat.repoRating': () => DETAIL, ...handlers })
  await renderApp(server, RATING_CHAT)
  return screen.getByRole('article', { name: 'Repo rating for monorepo' })
}

function footerTotal(card: HTMLElement) {
  return within(card).getByText(/^With \d+ picked:/).textContent
}

describe('Repo rating card', () => {
  it('shows the score, band, delta, categories and fixes ordered by points', async () => {
    const card = await openRating()
    expect(within(card).getByRole('img', { name: 'Agent readiness 72 out of 100, Good' })).toBeInTheDocument()
    expect(within(card).getByText('+14 since 18 Nov')).toBeInTheDocument()
    expect(within(card).getByText('main @ 4f2c9e1')).toBeInTheDocument()
    expect(within(card).getByText(/took 48 s/)).toBeInTheDocument()
    const categories = within(within(card).getByRole('list', { name: 'Points per category' })).getAllByRole('listitem').map((row) => row.getAttribute('aria-label'))
    expect(categories).toEqual([
      'Instructions and docs: 15 of 20, +3 with picked fixes', 'Tests: 12 of 20, +6 with picked fixes', 'Build and run: 15 of 15',
      'Type safety: 9 of 15, +5 with picked fixes', 'Code structure: 11 of 15, +2 with picked fixes', 'Agent tooling: 10 of 15, +4 with picked fixes',
    ])
    const fixes = within(card).getAllByRole('checkbox')
    expect(fixes.map((box) => box.getAttribute('aria-label'))).toEqual([
      'Include: Add one command that runs every test', 'Include: Turn on strict mode in TypeScript', 'Include: Run ruff and eslint before each commit',
      'Include: Document the environment variables', 'Include: Split the 2,400-line views file',
    ])
    expect(fixes.every((box) => box.getAttribute('aria-checked') === 'true')).toBe(true)
    const first = fixes[0].closest('li')!
    expect(within(first).getByText('+6')).toBeInTheDocument()
    expect(within(first).getByText('Tests', { selector: '.rating-chip' })).toBeInTheDocument()
    expect(within(first).getByText('~10 min')).toBeInTheDocument()
    expect(within(first).getByText('Makefile')).toBeInTheDocument()
    expect(footerTotal(card)).toBe('With 5 picked: 72 → 92')
  })

  it('hides the delta on the first rating', async () => {
    const card = await openRating()
    server!.pushChanges([upsert('leadMessage', 97, {
      projectId: 1, taskId: RATING_CHAT, kind: 'repoRating', text: JSON.stringify({ ...FIXTURE.payload, previous: null }), createdAt: '2026-11-25 14:31:01.000',
    })])
    await waitFor(() => expect(within(card).queryByText(/since 18 Nov/)).not.toBeInTheDocument())
  })

  it('updates the overlay and the footer live as fixes are picked', async () => {
    const card = await openRating()
    const user = userEvent.setup()
    const tests = within(card).getByRole('checkbox', { name: 'Include: Add one command that runs every test' })
    await user.click(tests)
    expect(tests).toHaveAttribute('aria-checked', 'false')
    expect(footerTotal(card)).toBe('With 4 picked: 72 → 86')
    expect(within(card).getByRole('listitem', { name: 'Tests: 12 of 20' })).toBeInTheDocument()
    await user.click(within(card).getByRole('button', { name: 'Pick all' }))
    expect(footerTotal(card)).toBe('With 5 picked: 72 → 92')
    await user.click(within(card).getByRole('button', { name: 'Clear all' }))
    expect(footerTotal(card)).toBe('With 0 picked: 72 → 72')
    expect(within(card).getByRole('button', { name: 'Pick fixes' })).toBeDisabled()
    await user.click(within(card).getByRole('checkbox', { name: 'Include: Turn on strict mode in TypeScript' }))
    expect(footerTotal(card)).toBe('With 1 picked: 72 → 77')
    expect(within(card).getByRole('listitem', { name: 'Type safety: 9 of 15, +5 with picked fixes' })).toBeInTheDocument()
    await user.click(within(card).getByRole('button', { name: 'Pick all' }))
    expect(footerTotal(card)).toBe('With 5 picked: 72 → 92')
  })

  it('caps the footer at 100', async () => {
    const card = await openRating()
    const near = { ...FIXTURE.payload, score: 97, categories: FIXTURE.payload.categories.map((category: { max: number }) => ({ ...category, points: category.max - 1 })) }
    server!.pushChanges([upsert('leadMessage', 97, { projectId: 1, taskId: RATING_CHAT, kind: 'repoRating', text: JSON.stringify(near), createdAt: '2026-11-25 14:31:01.000' })])
    await waitFor(() => expect(footerTotal(card)).toBe('With 5 picked: 97 → 100'))
  })

  it('starts one fix chat with Fix with agent and shows Started', async () => {
    const card = await openRating({ 'chat.startFixChats': () => [12] })
    const user = userEvent.setup()
    await user.click(within(card).getByRole('button', { name: 'Fix with agent: Add one command that runs every test' }))
    await waitFor(() => expect(commandsNamed('chat.startFixChats').map((command) => command.args)).toEqual([{ ratingID: 7, fixIDs: ['tests'] }]))
    expect(await within(card).findByRole('link', { name: 'Started: open the chat for Add one command that runs every test' })).toHaveAttribute('href', '#chat-12')
  })

  it('starts every picked fix that has no chat yet with Fix N with agents', async () => {
    const card = await openRating({ 'chat.startFixChats': (args) => args.fixIDs.map((_: string, index: number) => 20 + index) })
    const user = userEvent.setup()
    await user.click(within(card).getByRole('checkbox', { name: 'Include: Split the 2,400-line views file' }))
    await user.click(within(card).getByRole('button', { name: 'Fix 3 with agents' }))
    await waitFor(() => expect(commandsNamed('chat.startFixChats').at(-1)?.args).toEqual({ ratingID: 7, fixIDs: ['tests', 'strict', 'hooks'] }))
    expect(await within(card).findAllByRole('link', { name: /^Started/ })).toHaveLength(4)
    expect(within(card).getByRole('button', { name: 'Pick fixes' })).toBeDisabled()
    await user.click(within(card).getByRole('checkbox', { name: 'Include: Split the 2,400-line views file' }))
    expect(within(card).getByRole('button', { name: 'Fix 1 with agent' })).toBeEnabled()
  })

  it('links a started fix to its chat', async () => {
    const card = await openRating()
    const user = userEvent.setup()
    const started = within(card).getByRole('link', { name: 'Started: open the chat for Document the environment variables' })
    expect(within(card).queryByRole('button', { name: 'Fix with agent: Document the environment variables' })).not.toBeInTheDocument()
    await user.click(started)
    expect(useApp.getState().chatID).toBe(10)
    expect(await screen.findByRole('heading', { name: 'Document the environment variables' })).toBeInTheDocument()
  })

  it('shows Started when the daemon rewrites the message', async () => {
    const card = await openRating()
    server!.pushChanges([upsert('leadMessage', 97, {
      projectId: 1, taskId: RATING_CHAT, kind: 'repoRating', text: JSON.stringify({ ...FIXTURE.payload, started: { env: 10, split: 3 } }), createdAt: '2026-11-25 14:31:01.000',
    })])
    expect(await within(card).findByRole('link', { name: 'Started: open the chat for Split the 2,400-line views file' })).toHaveAttribute('href', '#chat-3')
  })

  it('re-rates the repo in the same chat', async () => {
    const card = await openRating({ 'chat.rerateRepo': () => ({}) })
    const user = userEvent.setup()
    await user.click(within(card).getByRole('button', { name: 'Re-rate' }))
    await waitFor(() => expect(commandsNamed('chat.rerateRepo').map((command) => command.args)).toEqual([{ chatID: RATING_CHAT }]))
  })

  it('opens the full report in a drawer', async () => {
    const card = await openRating()
    const user = userEvent.setup()
    await user.click(within(card).getByRole('button', { name: 'Full report' }))
    const drawer = await screen.findByRole('dialog', { name: 'Full report' })
    expect(commandsNamed('chat.repoRating').map((command) => command.args)).toEqual([{ ratingID: 7 }])
    expect(await within(drawer).findByRole('heading', { name: 'Agent readiness: monorepo' })).toBeInTheDocument()
    expect(within(drawer).getByRole('heading', { name: 'Tests · 12/20' })).toBeInTheDocument()
    expect(within(drawer).getByText('72', { selector: 'strong' })).toBeInTheDocument()
    expect(within(drawer).getByText(/ruff-pre-commit/, { selector: 'code' })).toBeInTheDocument()
    await user.keyboard('{Escape}')
    expect(screen.queryByRole('dialog', { name: 'Full report' })).not.toBeInTheDocument()
  })

  it('shows an error when the report can’t be loaded', async () => {
    const card = await openRating({ 'chat.repoRating': () => ({ error: { code: 'notFound', message: 'No such rating.' } }) })
    const user = userEvent.setup()
    await user.click(within(card).getByRole('button', { name: 'Full report' }))
    expect(await screen.findByText('The report couldn’t be loaded.')).toBeInTheDocument()
    expect(screen.getByRole('alert')).toHaveTextContent('Couldn’t open the report: No such rating.')
  })
})
