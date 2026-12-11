import { act, renderHook, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { usePendingAction } from '../src/ui'
import type { FixtureServer } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

function answerCommands() {
  return server!.commands.filter((command) => command.name === 'approval.answerQuestion')
}

describe('usePendingAction', () => {
  it('ignores calls while pending and re-enables when the task settles', async () => {
    const { result } = renderHook(() => usePendingAction())
    let release: () => void = () => undefined
    let calls = 0
    const task = () => { calls += 1; return new Promise<void>((resolve) => { release = resolve }) }
    await act(async () => {
      void result.current[0](task)
      void result.current[0](task)
    })
    expect(calls).toBe(1)
    expect(result.current[1]).toBe(true)
    await act(async () => { release() })
    expect(result.current[1]).toBe(false)
  })

  it('clears when the task throws', async () => {
    const { result } = renderHook(() => usePendingAction())
    await act(async () => { await result.current[0](() => Promise.reject(new Error('no'))).catch(() => undefined) })
    expect(result.current[1]).toBe(false)
  })
})

describe('Question answer buttons', () => {
  it('send one command on a double click and stay disabled while pending', async () => {
    let release: () => void = () => undefined
    server = await startFixture({ 'approval.answerQuestion': () => new Promise((resolve) => { release = () => resolve({}) }) })
    await renderApp(server, 1)
    const user = userEvent.setup()
    const card = screen.getByRole('region', { name: 'Question from the chat' })
    const option = within(card).getByRole('button', { name: '60 per minute' })
    await user.dblClick(option)
    await waitFor(() => expect(answerCommands()).toHaveLength(1))
    expect(option).toBeDisabled()
    expect(option).toHaveAttribute('aria-busy', 'true')
    release()
  })

  it('re-enable after a failure', async () => {
    server = await startFixture({ 'approval.answerQuestion': () => ({ error: { code: 'failed', message: 'nope' } }) })
    await renderApp(server, 1)
    const user = userEvent.setup()
    const card = screen.getByRole('region', { name: 'Question from the chat' })
    const option = within(card).getByRole('button', { name: '60 per minute' })
    await user.click(option)
    await waitFor(() => expect(option).toBeEnabled())
    expect(answerCommands()).toHaveLength(1)
  })
})
