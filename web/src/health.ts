import type { ConnectionStatus } from './connection'
import type { HostHealth, HostHealthLevel, LiveState } from './protocol'

export interface MachineRow {
  name: string
  level: HostHealthLevel | null
  summary: string
  problems: string[]
  meters: Meter[] | null
}

export interface Meter {
  label: 'CPU' | 'RAM' | 'Disk'
  percent: number
}

export function percent(value: number): string {
  return `${Math.round(value)}%`
}

export function loadText(load: number): string {
  return load >= 10 ? `${Math.round(load)}` : load.toFixed(1)
}

export function healthSummary(health: HostHealth): string {
  const pressure = health.memoryPressure === 'normal' ? '' : ' (pressure)'
  return `CPU ${percent(health.cpuPercent)} · Load ${loadText(health.load1)}/${health.cores} · RAM ${percent(health.memoryPercent)}${pressure} · Disk ${percent(health.diskPercent)}`
}

export function hourMinute(date: Date): string {
  return `${String(date.getHours()).padStart(2, '0')}:${String(date.getMinutes()).padStart(2, '0')}`
}

export function machineName(hostName: string, fallback: string): string {
  return hostName.replace(/\.local$/, '') || fallback || 'This Mac'
}

export function machineRow(live: LiveState, status: ConnectionStatus, offlineSince: Date | null, daemonName = ''): MachineRow {
  const name = machineName(live.hostName, daemonName)
  if (status !== 'online') {
    if (!offlineSince) return { name, level: null, summary: 'Connecting…', problems: [], meters: null }
    return { name, level: 'red', summary: 'Offline', problems: [`Offline since ${hourMinute(offlineSince)}`], meters: null }
  }
  const health = live.hostHealth
  if (!health) return { name, level: null, summary: 'No health data', problems: ['This daemon doesn’t report health yet.'], meters: null }
  return {
    name,
    level: health.level,
    summary: healthSummary(health),
    problems: health.problems.length > 0 ? health.problems : ['Healthy'],
    meters: [{ label: 'CPU', percent: health.cpuPercent }, { label: 'RAM', percent: health.memoryPercent }, { label: 'Disk', percent: health.diskPercent }],
  }
}
