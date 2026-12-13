import type { AgentProvider, PlanLimitGuard } from './protocol'

export const PROVIDER_TITLES: Record<AgentProvider, string> = { claude: 'Claude', antigravity: 'Antigravity' }

export function providerForModel(model: string): AgentProvider {
  return model.startsWith('agy:') ? 'antigravity' : 'claude'
}

export function providersOf(models: string[]): AgentProvider[] {
  return [...new Set(models.map(providerForModel))]
}

const WINDOW_TITLES: Record<string, string> = { session: 'session', week: 'weekly' }

export function guardWindowTitle(guard: Pick<PlanLimitGuard, 'window'>): string {
  return WINDOW_TITLES[guard.window] ?? guard.window
}

export function guardPercent(guard: Pick<PlanLimitGuard, 'utilization'>): number {
  return Math.round(guard.utilization * 100)
}

export function guardResetLabel(guard: Pick<PlanLimitGuard, 'resetsAt'>): string | null {
  if (!guard.resetsAt) return null
  const at = new Date(guard.resetsAt)
  if (Number.isNaN(at.getTime())) return null
  const day = at.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' })
  const time = `${String(at.getHours()).padStart(2, '0')}:${String(at.getMinutes()).padStart(2, '0')}`
  return `${day}, ${time}`
}
