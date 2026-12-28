import { render, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { SpendSection } from '../src/components/CommanderPane'
import type { PlanLimits } from '../src/protocol'

type Pair = [fiveHour: number, weekly: number]

function limits(claude: Pair, gemini: Pair, other: Pair): PlanLimits {
  return {
    claude: { session: { utilization: claude[0] }, week: { utilization: claude[1] }, needsSignIn: false },
    antigravity: {
      quotas: [
        { group: 'Gemini Models', window: 'fiveHour', remaining: 100 - gemini[0] },
        { group: 'Gemini Models', window: 'weekly', remaining: 100 - gemini[1] },
        { group: 'Claude and GPT models', window: 'fiveHour', remaining: 100 - other[0] },
        { group: 'Claude and GPT models', window: 'weekly', remaining: 100 - other[1] },
      ],
      needsSignIn: false,
      notInstalled: false,
    },
    updatedAt: '2026-12-10T12:00:00Z',
  }
}

function shownMeters(value: PlanLimits | null) {
  render(<SpendSection today={1} week={2} limits={value} />)
  return screen.queryAllByRole('meter').map((meter) => meter.getAttribute('aria-label'))
}

describe('Commander Spend card limits', () => {
  it('shows only Claude when Antigravity groups are at 0%', () => {
    expect(shownMeters(limits([42, 86], [0, 0], [0, 0]))).toEqual(['Claude 5-hour', 'Claude weekly'])
  })

  it('shows a used Antigravity group with both rows and hides the unused one', () => {
    expect(shownMeters(limits([10, 20], [0, 30], [0, 0]))).toEqual(['Claude 5-hour', 'Claude weekly', 'Gemini Models 5-hour', 'Gemini Models weekly'])
  })

  it('hides Claude when only Gemini is used', () => {
    expect(shownMeters(limits([0, 0], [5, 0], [0, 0]))).toEqual(['Gemini Models 5-hour', 'Gemini Models weekly'])
  })

  it('shows both rows when one window is at 0% and the other above', () => {
    expect(shownMeters(limits([0, 7], [0, 0], [0, 0]))).toEqual(['Claude 5-hour', 'Claude weekly'])
  })

  it('treats usage that rounds to 0% as unused', () => {
    expect(shownMeters(limits([0.2, 0.4], [0, 0], [0, 0]))).toEqual([])
  })

  it('says No plan usage yet when nothing is used', () => {
    shownMeters(limits([0, 0], [0, 0], [0, 0]))
    expect(screen.getByText('No plan usage yet')).toBeTruthy()
  })

  it('says nothing about usage when no limits were reported', () => {
    shownMeters(null)
    expect(screen.queryByText('No plan usage yet')).toBeNull()
  })
})
