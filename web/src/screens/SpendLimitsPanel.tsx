import { clockTime, formatCost } from '../format'
import type { AntigravityLimits, AntigravityQuota, ClaudeLimits, ISODate, PlanLimits, PlanWindow } from '../protocol'
import { Drawer } from '../components/Drawer'

type UsageRow = { costUSD: number; recordedAt: Date | null }

export function weekStart(now = new Date()): Date {
  const start = new Date(now)
  start.setHours(0, 0, 0, 0)
  start.setDate(start.getDate() - ((start.getDay() + 6) % 7))
  return start
}

function monthStart(now = new Date()): Date {
  return new Date(now.getFullYear(), now.getMonth(), 1)
}

function spendSince(usage: UsageRow[], start: Date): number {
  return usage.filter((entry) => entry.recordedAt && entry.recordedAt >= start).reduce((total, entry) => total + entry.costUSD, 0)
}

export function replicaWeekSpend(usage: UsageRow[], now = new Date()): number {
  return spendSince(usage, weekStart(now))
}

export function replicaMonthSpend(usage: UsageRow[], now = new Date()): number {
  return spendSince(usage, monthStart(now))
}

export interface QuotaGroup {
  name: string
  fiveHour?: AntigravityQuota
  weekly?: AntigravityQuota
}

export function quotaGroups(quotas: AntigravityQuota[]): QuotaGroup[] {
  const groups: QuotaGroup[] = []
  for (const quota of quotas) {
    let group = groups.find((item) => item.name === quota.group)
    if (!group) {
      group = { name: quota.group }
      groups.push(group)
    }
    group[quota.window] = quota
  }
  return groups
}

export function percent(value: number): string {
  return `${Math.max(Math.round(Number.isFinite(value) ? value : 0), 0)}%`
}

export function resetText(resetsAt: ISODate | undefined, showsDay: boolean): string | null {
  if (!resetsAt) return null
  const date = new Date(resetsAt)
  if (Number.isNaN(date.getTime())) return null
  const day = showsDay ? `${date.toLocaleDateString('en-GB', { weekday: 'short' })} ` : ''
  return `resets ${day}${clockTime(date)}`
}

interface Props {
  name: string
  weekUSD: number
  monthUSD: number
  limits: PlanLimits | null
  onClose: () => void
}

export function SpendLimitsPanel({ name, weekUSD, monthUSD, limits, onClose }: Props) {
  return (
    <Drawer title="Spend & limits" scrimLabel="Close spend and limits" closeLabel="Close spend and limits" scrimClass="spend-scrim" drawerClass="left spend-panel" bodyClass="spend-body" onClose={onClose}>
      <section aria-label="Spend">
        <div className="spend-head"><h3>Spend</h3><span>Week</span><span>Month</span></div>
        <div className="spend-row"><span className="name">{name}</span><span className="mono">{formatCost(weekUSD)}</span><span className="mono">{formatCost(monthUSD)}</span></div>
      </section>
      <ClaudeSection claude={limits?.claude} />
      <AntigravitySection antigravity={limits?.antigravity} />
    </Drawer>
  )
}

function ClaudeSection({ claude }: { claude: ClaudeLimits | undefined }) {
  return (
    <section aria-label="Claude">
      <h3>Claude</h3>
      {!claude ? <p className="limit-note">Checking…</p>
        : claude.needsKeychainAccess ? <p className="limit-note">Needs keychain access</p>
        : claude.needsSignIn ? <p className="limit-note">Not signed in</p>
        : !claude.session && !claude.week ? <p className="limit-note">No plan usage reported</p>
        : (
          <>
            {claude.session && <LimitRow title="5-hour" value={`${percent(claude.session.utilization)} used`} reset={resetOf(claude.session, false)} />}
            {claude.week && <LimitRow title="Weekly" value={`${percent(claude.week.utilization)} used`} reset={resetOf(claude.week, true)} />}
          </>
        )}
    </section>
  )
}

function AntigravitySection({ antigravity }: { antigravity: AntigravityLimits | undefined }) {
  return (
    <section aria-label="Antigravity">
      <h3>Antigravity</h3>
      {!antigravity ? <p className="limit-note">Checking…</p>
        : antigravity.notInstalled ? <p className="limit-note">Not installed</p>
        : antigravity.needsSignIn ? <p className="limit-note">Not signed in</p>
        : antigravity.quotas.length === 0 ? <p className="limit-note">No quotas reported</p>
        : quotaGroups(antigravity.quotas).map((group) => (
          <div key={group.name} className="quota-group" role="group" aria-label={group.name}>
            <h4>{group.name}</h4>
            {group.fiveHour && <LimitRow title="5-hour" value={`${percent(group.fiveHour.remaining)} left`} reset={resetText(group.fiveHour.resetsAt, false)} />}
            {group.weekly && <LimitRow title="Weekly" value={`${percent(group.weekly.remaining)} left`} reset={resetText(group.weekly.resetsAt, true)} />}
          </div>
        ))}
    </section>
  )
}

function resetOf(window: PlanWindow, showsDay: boolean): string | null {
  return resetText(window.resetsAt, showsDay)
}

function LimitRow({ title, value, reset }: { title: string; value: string; reset: string | null }) {
  return (
    <div className="limit-row">
      <span className="name">{title}</span>
      <span className="mono">{value}</span>
      {reset && <span className="reset">{reset}</span>}
    </div>
  )
}
