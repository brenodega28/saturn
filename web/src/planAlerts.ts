import type { PlanLimitAlert } from './protocol'
import { percent, resetText } from './screens/SpendLimitsPanel'
import { readStored, writeStored } from './storage'

export const SEEN_RETENTION_MS = 3 * 24 * 60 * 60 * 1000
export const NOTIFICATIONS_ASKED_KEY = 'saturn.planAlerts.asked'

export type SeenAlerts = Record<string, number>

export function seenKey(daemonID: string): string {
  return `saturn.planAlerts.seen.${daemonID}`
}

export function alertTitle(alert: PlanLimitAlert): string {
  const provider = alert.provider === 'antigravity' ? 'Antigravity' : 'Claude'
  const window = alert.window === 'week' ? 'weekly' : 'session'
  return `${provider} ${window} limit at ${alert.threshold}%`
}

export function alertBody(alert: PlanLimitAlert): string {
  const used = `${percent(alert.utilization)} used`
  const resets = resetText(alert.resetsAt, alert.window === 'week')
  return resets ? `${used} · ${resets}` : used
}

export function takeUnseen(alerts: PlanLimitAlert[], seen: SeenAlerts, now = Date.now()): { unseen: PlanLimitAlert[]; seen: SeenAlerts } {
  const kept: SeenAlerts = {}
  for (const [id, at] of Object.entries(seen)) if (now - at < SEEN_RETENTION_MS) kept[id] = at
  const unseen = alerts.filter((alert) => kept[alert.id] === undefined)
  for (const alert of unseen) kept[alert.id] = now
  return { unseen, seen: kept }
}

export function readSeen(daemonID: string): SeenAlerts {
  try {
    const value = JSON.parse(readStored(seenKey(daemonID)) ?? '{}')
    return value && typeof value === 'object' && !Array.isArray(value) ? value as SeenAlerts : {}
  } catch {
    return {}
  }
}

export function takeUnseenStored(alerts: PlanLimitAlert[], daemonID: string, now = Date.now()): PlanLimitAlert[] {
  if (alerts.length === 0) return []
  const existing = readSeen(daemonID)
  const result = takeUnseen(alerts, existing, now)
  if (result.unseen.length > 0 || Object.keys(result.seen).length !== Object.keys(existing).length) {
    writeStored(seenKey(daemonID), JSON.stringify(result.seen))
  }
  return result.unseen
}

function notificationAPI(): typeof Notification | undefined {
  return typeof globalThis.Notification === 'function' ? globalThis.Notification : undefined
}

export function notifyInBrowser(alert: PlanLimitAlert, machine: string, daemonID: string): boolean {
  const api = notificationAPI()
  if (!api || api.permission !== 'granted') return false
  try {
    new api(alertTitle(alert), { body: `${machine} · ${alertBody(alert)}`, tag: `plan-${daemonID}-${alert.id}` })
    return true
  } catch {
    return false
  }
}

export function shouldOfferNotifications(): boolean {
  return notificationAPI()?.permission === 'default' && readStored(NOTIFICATIONS_ASKED_KEY) === null
}

export async function askForNotifications(): Promise<void> {
  writeStored(NOTIFICATIONS_ASKED_KEY, '1')
  await notificationAPI()?.requestPermission().catch(() => undefined)
}

export function declineNotifications(): void {
  writeStored(NOTIFICATIONS_ASKED_KEY, '1')
}
