import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { useApp } from '../src/store'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

function lastCommand(name: string) {
  return server!.commands.filter((command) => command.name === name).at(-1)
}

describe('Plan pickers in the composer', () => {
  it('shows Grill level then Mode with defaults on a Commander chat', async () => {
    server = await startFixture()
    await renderApp(server, 1)
    const grill = screen.getByRole('combobox', { name: 'Grill level' })
    const mode = screen.getByRole('combobox', { name: 'Development mode' })
    expect(grill).toHaveDisplayValue('Grill: Default')
    expect(mode).toHaveDisplayValue('Development: Spec')
    expect(grill.compareDocumentPosition(mode) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy()
    expect(mode.compareDocumentPosition(screen.getByRole('combobox', { name: 'Model' })) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy()
  })

  it('hides both pickers on a Pilot task chat', async () => {
    server = await startFixture()
    await renderApp(server, 3)
    expect(screen.getByRole('textbox', { name: 'Message the Pilot' })).toBeInTheDocument()
    expect(screen.queryByRole('combobox', { name: 'Grill level' })).not.toBeInTheDocument()
    expect(screen.queryByRole('combobox', { name: 'Development mode' })).not.toBeInTheDocument()
  })

  it('sends chat.setPlanOptions with null for the unchanged setting', async () => {
    server = await startFixture({ 'chat.setPlanOptions': () => ({}) })
    await renderApp(server, 1)
    const user = userEvent.setup()
    await user.selectOptions(screen.getByRole('combobox', { name: 'Grill level' }), 'Grill: High')
    await waitFor(() => expect(lastCommand('chat.setPlanOptions')?.args).toEqual({ chatID: 1, planMode: null, grillLevel: 'high' }))
    await user.selectOptions(screen.getByRole('combobox', { name: 'Development mode' }), 'Development: Vibe')
    await waitFor(() => expect(lastCommand('chat.setPlanOptions')?.args).toEqual({ chatID: 1, planMode: 'vibe', grillLevel: null }))
  })

  it('offers the three Development modes and sends auto', async () => {
    server = await startFixture({ 'chat.setPlanOptions': () => ({}) })
    await renderApp(server, 1)
    const mode = screen.getByRole('combobox', { name: 'Development mode' })
    expect(within(mode).getAllByRole('option').map((option) => option.textContent)).toEqual(['Development: Spec', 'Development: Vibe', 'Development: Auto'])
    await userEvent.setup().selectOptions(mode, 'Development: Auto')
    await waitFor(() => expect(lastCommand('chat.setPlanOptions')?.args).toEqual({ chatID: 1, planMode: 'auto', grillLevel: null }))
  })

  it('shows Auto from the replicated chat', async () => {
    server = await startFixture()
    await renderApp(server, 1)
    server.pushChanges([upsert('task', 1, { projectId: 1, title: 'Rate-limit the public API before the launch', source: 'chat', status: 'waitingOnYou', createdAt: '2026-11-25 13:30:00.000', updatedAt: '2026-11-25 13:41:00.000', planMode: 'auto', grillLevel: 'low' })])
    await waitFor(() => expect(screen.getByRole('combobox', { name: 'Development mode' })).toHaveDisplayValue('Development: Auto'))
  })

  it('shows the saved values from the replicated chat', async () => {
    server = await startFixture()
    await renderApp(server, 1)
    server.pushChanges([upsert('task', 1, { projectId: 1, title: 'Rate-limit the public API before the launch', source: 'chat', status: 'waitingOnYou', createdAt: '2026-11-25 13:30:00.000', updatedAt: '2026-11-25 13:41:00.000', planMode: 'vibe', grillLevel: 'low' })])
    await waitFor(() => expect(screen.getByRole('combobox', { name: 'Development mode' })).toHaveDisplayValue('Development: Vibe'))
    expect(screen.getByRole('combobox', { name: 'Grill level' })).toHaveDisplayValue('Grill: Low')
  })
})

describe('Optimistic composer pickers', () => {
  it('shows the new value with a spinner while in flight, then drops the spinner', async () => {
    let release: () => void = () => undefined
    server = await startFixture({ 'chat.setPlanOptions': () => new Promise((resolve) => { release = () => resolve({}) }) })
    await renderApp(server, 1)
    const user = userEvent.setup()
    await user.selectOptions(screen.getByRole('combobox', { name: 'Grill level' }), 'Grill: High')
    expect(screen.getByRole('combobox', { name: 'Grill level' })).toHaveDisplayValue('Grill: High')
    expect(screen.getAllByRole('status', { name: 'Saving' })).toHaveLength(1)
    release()
    await waitFor(() => expect(screen.queryByRole('status', { name: 'Saving' })).not.toBeInTheDocument())
    expect(screen.getByRole('combobox', { name: 'Grill level' })).toHaveDisplayValue('Grill: High')
  })

  it('reverts and shows the failure notice when the command fails', async () => {
    server = await startFixture({ 'chat.setModel': () => ({ error: { code: 'failed', message: 'nope' } }) })
    await renderApp(server, 1)
    const user = userEvent.setup()
    const model = screen.getByRole('combobox', { name: 'Model' })
    await user.selectOptions(model, 'Sonnet 5.5')
    await waitFor(() => expect(useApp.getState().notice).toContain('Couldn’t change the model'))
    expect(model).toHaveDisplayValue('Opus 5.5')
    expect(lastCommand('chat.setModel')?.args).toEqual({ chatID: 1, model: 'sonnet', effort: 'high' })
  })

  it('sends both model and effort so neither is wiped', async () => {
    server = await startFixture({ 'chat.setModel': () => ({}) })
    await renderApp(server, 1)
    const user = userEvent.setup()
    await user.selectOptions(screen.getByRole('combobox', { name: 'Effort' }), 'High')
    await waitFor(() => expect(lastCommand('chat.setModel')?.args).toEqual({ chatID: 1, model: 'opus', effort: 'high' }))
    await user.selectOptions(screen.getByRole('combobox', { name: 'Model' }), 'Sonnet 5.5')
    await waitFor(() => expect(lastCommand('chat.setModel')?.args).toEqual({ chatID: 1, model: 'sonnet', effort: 'high' }))
  })
})
