import type { DiagnosticCheck, DiagnosticsReport, MachineAgent, MachineDetail, MachineHistoryPoint, MachineProject } from './protocol'

export const SPARKLINE_BARS = 24

export type Tone = '' | 'warm' | 'hot'

export function tone(percent: number): Tone {
  return percent >= 80 ? 'hot' : percent >= 55 ? 'warm' : ''
}

export function formatBytes(bytes: number): string {
  if (bytes >= 1e12) return `${(bytes / 1e12).toFixed(1)} TB`
  if (bytes >= 1e9) return `${(bytes / 1e9).toFixed(bytes >= 1e10 ? 0 : 1)} GB`
  if (bytes >= 1e6) return `${bytes >= 1e7 ? Math.round(bytes / 1e6) : (bytes / 1e6).toFixed(1)} MB`
  if (bytes >= 1e3) return `${Math.round(bytes / 1e3)} KB`
  return `${Math.round(bytes)} B`
}

export function formatRate(bytesPerSec: number): string {
  return `${formatBytes(bytesPerSec)}/s`
}

export function formatUptime(seconds: number): string {
  const days = Math.floor(seconds / 86400)
  const hours = Math.floor((seconds % 86400) / 3600)
  const minutes = Math.floor((seconds % 3600) / 60)
  if (days > 0) return `${days}d ${hours}h`
  return hours > 0 ? `${hours}h ${minutes}m` : `${minutes}m`
}

export function runningFor(startedAt: string, now = new Date()): string {
  return formatUptime(Math.max(0, (now.getTime() - new Date(startedAt).getTime()) / 1000)).replace(/^0m$/, '<1m')
}

export function bars(values: number[], scale = 100, count = SPARKLINE_BARS): number[] {
  if (values.length === 0) return Array(count).fill(0)
  const size = values.length / count
  return Array.from({ length: count }, (_, index) => {
    const from = Math.floor(index * size)
    const slice = values.slice(from, Math.max(from + 1, Math.floor((index + 1) * size)))
    const mean = slice.reduce((sum, value) => sum + value, 0) / slice.length
    return Math.max(0, Math.min(100, (mean / scale) * 100))
  })
}

export type ResourceKey = 'cpu' | 'memory' | 'disk' | 'network'

export interface ResourceCard {
  key: ResourceKey
  label: string
  value: string
  subline: string
  percent: number
  tone: Tone
  bars: number[]
}

function series(history: MachineHistoryPoint[], key: 'cpu' | 'memory' | 'disk' | 'netBytesPerSec'): number[] {
  return history.map((point) => point[key])
}

export function resourceCards(detail: MachineDetail): ResourceCard[] {
  const { health, network, history, memoryTopApp } = detail
  const netPeak = Math.max(1, ...series(history, 'netBytesPerSec'), network.inBytesPerSec + network.outBytesPerSec)
  const memorySubline = memoryTopApp ? `${memoryTopApp.name} ${formatBytes(memoryTopApp.bytes)}` : `Pressure ${health.memoryPressure}`
  return [
    { key: 'cpu', label: 'CPU', value: `${Math.round(health.cpuPercent)}%`, subline: `${health.cores} cores · load ${health.load1.toFixed(1)}`, percent: health.cpuPercent, tone: tone(health.cpuPercent), bars: bars(series(history, 'cpu')) },
    { key: 'memory', label: 'Memory', value: `${Math.round(health.memoryPercent)}%`, subline: memorySubline, percent: health.memoryPercent, tone: tone(health.memoryPercent), bars: bars(series(history, 'memory')) },
    { key: 'disk', label: 'Disk', value: `${Math.round(health.diskPercent)}%`, subline: `${formatBytes(health.diskFreeBytes)} free`, percent: health.diskPercent, tone: tone(health.diskPercent), bars: bars(series(history, 'disk')) },
    { key: 'network', label: 'Network', value: formatRate(network.inBytesPerSec + network.outBytesPerSec), subline: `${network.interface} · ↓ ${formatRate(network.inBytesPerSec)} ↑ ${formatRate(network.outBytesPerSec)}`, percent: 0, tone: '', bars: bars(series(history, 'netBytesPerSec'), netPeak) },
  ]
}

export function checkProgress(report: DiagnosticsReport): { finished: number; total: number; current?: DiagnosticCheck } {
  const finished = report.checks.filter((check) => check.state !== 'waiting' && check.state !== 'running').length
  return { finished, total: report.checks.length, current: report.checks.find((check) => check.state === 'running') }
}

export function diagnosticsSummary(report: DiagnosticsReport): string {
  const warned = report.checks.filter((check) => check.state === 'warn' || check.state === 'fail').length
  return warned === 0 ? 'all passed' : `${warned} ${warned === 1 ? 'warning' : 'warnings'}`
}

export function lastRunText(report: DiagnosticsReport, now = new Date()): string {
  const minutes = Math.max(0, Math.round((now.getTime() - new Date(report.startedAt).getTime()) / 60000))
  const ago = minutes < 1 ? 'just now' : minutes < 60 ? `${minutes} min ago` : minutes < 1440 ? `${Math.round(minutes / 60)} h ago` : `${Math.round(minutes / 1440)} days ago`
  return `Last run ${ago} · ${diagnosticsSummary(report)}`
}

export function chatsText(project: MachineProject): string {
  const count = project.chats.length
  return count === 0 ? 'No chats' : `${count} ${count === 1 ? 'chat' : 'chats'}`
}

export function workersText(project: MachineProject): string {
  const count = project.workers.length
  return count === 0 ? 'None' : `${count} working`
}

export function agentKind(agent: MachineAgent): 'general' | 'commander' | 'pilot' | 'builder' | 'checker' {
  const role = agent.role.toLowerCase()
  if (role.includes('commander')) return 'commander'
  if (role.includes('pilot')) return 'pilot'
  if (role.includes('check') || role.includes('review') || role.includes('qa')) return 'checker'
  return 'builder'
}
