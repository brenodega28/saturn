import { render, screen } from '@testing-library/react'
import { describe, expect, it } from 'vitest'
import { ProviderBadges } from '../src/components/ProviderBadge'

describe('ProviderBadges', () => {
  it('renders logo-only marks and names the providers in the group label', () => {
    const { container } = render(<ProviderBadges providers={['claude', 'antigravity']} />)
    expect(screen.getByRole('img', { name: 'Uses Claude and Antigravity' })).toBeTruthy()
    expect(container.querySelectorAll('svg.provider-badge')).toHaveLength(2)
    expect(container.textContent).toBe('ClaudeAntigravity')
    expect(container.querySelector('svg.claude path')?.getAttribute('fill')).toBe('#D97757')
  })

  it('gives each antigravity mark unique gradient ids', () => {
    const { container } = render(<><ProviderBadges providers={['antigravity']} /><ProviderBadges providers={['antigravity']} /></>)
    const ids = [...container.querySelectorAll('linearGradient, radialGradient')].map((node) => node.id)
    expect(ids).toHaveLength(4)
    expect(new Set(ids).size).toBe(4)
  })

  it('renders nothing without providers', () => {
    const { container } = render(<ProviderBadges providers={[]} />)
    expect(container.firstChild).toBeNull()
  })
})
