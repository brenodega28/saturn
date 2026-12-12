import { render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { describe, expect, it, vi } from 'vitest'
import { ProjectRow } from '../src/components/ProjectRow'
import type { MachineProjectEntry } from '../src/fleet'

function emptyEntry(offline: boolean): MachineProjectEntry {
  return {
    project: { id: 4, name: 'atlas' },
    chats: [], queued: [], ready: [], commander: null,
    needsYouCount: 0, runningCount: 0, queuedCount: 0,
    daemonID: 'd1', machine: 'mac', primary: true, offline,
  } as unknown as MachineProjectEntry
}

function renderRow(offline: boolean) {
  const onOpenCommander = vi.fn()
  render(<ProjectRow entry={emptyEntry(offline)} open current={null} onToggle={() => {}} onOpenCommander={onOpenCommander} onOpenChat={() => {}} />)
  return onOpenCommander
}

describe('Empty project hint', () => {
  it('reads "No active task" and opens the Commander chat on click', async () => {
    const onOpenCommander = renderRow(false)
    expect(screen.getByRole('list', { name: 'atlas chats' })).toHaveTextContent('No active task · Chat with Commander')
    await userEvent.setup().click(screen.getByRole('button', { name: 'Chat with Commander' }))
    expect(onOpenCommander).toHaveBeenCalledTimes(1)
  })

  it('is disabled while the machine is offline', () => {
    renderRow(true)
    expect(screen.getByRole('button', { name: 'Chat with Commander' })).toBeDisabled()
  })
})
