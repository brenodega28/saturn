import { screen, waitFor } from '@testing-library/react'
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
    const mode = screen.getByRole('combobox', { name: 'Mode' })
    expect(grill).toHaveDisplayValue('Grill: Default')
    expect(mode).toHaveDisplayValue('Spec')
    expect(grill.compareDocumentPosition(mode) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy()
    expect(mode.compareDocumentPosition(screen.getByText(/Opus/)) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy()
  })

  it('hides both pickers on a Pilot task chat', async () => {
    server = await startFixture()
    await renderApp(server, 3)
    expect(screen.getByRole('textbox', { name: 'Message the Pilot' })).toBeInTheDocument()
    expect(screen.queryByRole('combobox', { name: 'Grill level' })).not.toBeInTheDocument()
    expect(screen.queryByRole('combobox', { name: 'Mode' })).not.toBeInTheDocument()
  })

  it('sends chat.setPlanOptions with null for the unchanged setting', async () => {
    server = await startFixture({ 'chat.setPlanOptions': () => ({}) })
    await renderApp(server, 1)
    const user = userEvent.setup()
    await user.selectOptions(screen.getByRole('combobox', { name: 'Grill level' }), 'Grill: High')
    await waitFor(() => expect(lastCommand('chat.setPlanOptions')?.args).toEqual({ chatID: 1, planMode: null, grillLevel: 'high' }))
    await user.selectOptions(screen.getByRole('combobox', { name: 'Mode' }), 'Vibe')
    await waitFor(() => expect(lastCommand('chat.setPlanOptions')?.args).toEqual({ chatID: 1, planMode: 'vibe', grillLevel: null }))
  })

  it('shows the saved values from the replicated chat', async () => {
    server = await startFixture()
    await renderApp(server, 1)
    server.pushChanges([upsert('task', 1, { projectId: 1, title: 'Rate-limit the public API before the launch', source: 'chat', status: 'waitingOnYou', createdAt: '2026-11-25 13:30:00.000', updatedAt: '2026-11-25 13:41:00.000', planMode: 'vibe', grillLevel: 'low' })])
    await waitFor(() => expect(screen.getByRole('combobox', { name: 'Mode' })).toHaveDisplayValue('Vibe'))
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
    await user.selectOptions(model, 'Sonnet')
    await waitFor(() => expect(useApp.getState().notice).toContain('Couldn’t change the model'))
    expect(model).toHaveDisplayValue('Opus')
    expect(lastCommand('chat.setModel')?.args).toEqual({ chatID: 1, model: 'sonnet', effort: 'medium' })
  })

  it('sends both model and effort so neither is wiped', async () => {
    server = await startFixture({ 'chat.setModel': () => ({}) })
    await renderApp(server, 1)
    const user = userEvent.setup()
    await user.selectOptions(screen.getByRole('combobox', { name: 'Effort' }), 'High')
    await waitFor(() => expect(lastCommand('chat.setModel')?.args).toEqual({ chatID: 1, model: 'opus', effort: 'high' }))
    await user.selectOptions(screen.getByRole('combobox', { name: 'Model' }), 'Sonnet')
    await waitFor(() => expect(lastCommand('chat.setModel')?.args).toEqual({ chatID: 1, model: 'sonnet', effort: 'high' }))
  })
})
