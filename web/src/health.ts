import type { ConnectionStatus } from './connection'
import type { HostHealthLevel, LiveState } from './protocol'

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
    summary: `CPU ${percent(health.cpuPercent)} · RAM ${percent(health.memoryPercent)} · Disk ${percent(health.diskPercent)}`,
    problems: health.problems.length > 0 ? health.problems : ['Healthy'],
    meters: [{ label: 'CPU', percent: health.cpuPercent }, { label: 'RAM', percent: health.memoryPercent }, { label: 'Disk', percent: health.diskPercent }],
  }
}
