import { render, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { ProjectRow } from '../src/components/ProjectRow'
import type { MachineProjectEntry } from '../src/fleet'

function renderRow(counts: { needsYouCount: number; runningCount: number }) {
  const entry = {
    project: { id: 1, name: 'saturn', path: '/code/saturn' },
    ...counts, queuedCount: 0, chats: [], queued: [], ready: [], commander: null,
    daemonID: 'd', machine: 'Mac', primary: true, offline: false,
  } as unknown as MachineProjectEntry
  const noop = () => {}
  return render(<ProjectRow entry={entry} open={false} current={null} onToggle={noop} onOpenCommander={noop} onNewChat={noop} onOpenChat={noop} />)
}

describe('ProjectRow glyph badge', () => {
  it('shows the needs-you count on the glyph, ahead of running', () => {
    const { container } = renderRow({ needsYouCount: 12, runningCount: 3 })
    const badge = container.querySelector('.global-glyph .glyph-badge')
    expect(badge?.textContent).toBe('12')
    expect(badge?.classList.contains('need')).toBe(true)
    expect(container.querySelector('.pill.need, .pill.run')).toBeNull()
    expect(screen.getByRole('button', { name: 'saturn, Local, 12 need you, 3 running' })).toBeTruthy()
  })

  it('shows the running count when nothing needs you', () => {
    const { container } = renderRow({ needsYouCount: 0, runningCount: 4 })
    const badge = container.querySelector('.global-glyph .glyph-badge')
    expect(badge?.textContent).toBe('4')
    expect(badge?.classList.contains('run')).toBe(true)
  })

  it('has no badge when idle', () => {
    const { container } = renderRow({ needsYouCount: 0, runningCount: 0 })
    expect(container.querySelector('.glyph-badge')).toBeNull()
  })
})
