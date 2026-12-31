import type { ChatSummary, ProjectEntry } from './chats'
import { compareProjectEntries, projectSections, visibleProjects } from './chats'
import { hostDisplayName } from './format'
import type { Records } from './records'

export interface MachineSlice {
  daemonID: string
  machine: string
  primary: boolean
  offline: boolean
  records: Records
  open: ChatSummary[]
}

export interface MachineProjectEntry extends ProjectEntry<ChatSummary> {
  daemonID: string
  machine: string
  primary: boolean
  offline: boolean
}

export interface FleetSidebar {
  projects: MachineProjectEntry[]
  needsYouTotal: number
  offlineMachines: string[]
}

export function chatKey(summary: Pick<ChatSummary, 'daemonID' | 'chat'>): string {
  return `${summary.daemonID ?? ''}:${summary.chat.id}`
}

export function projectSubtitle(entry: Pick<MachineProjectEntry, 'primary' | 'machine' | 'offline' | 'project'>): string {
  if (entry.offline) return `${entry.machine} offline`
  if (!entry.primary) return sshSubtitle(entry.machine)
  const host = entry.project.host
  return host == null ? 'Local' : sshSubtitle(host)
}

function sshSubtitle(host: string): string {
  const trimmed = hostDisplayName(host)
  return trimmed ? `SSH · ${trimmed}` : 'SSH'
}

export function mergeProjectSections(slices: MachineSlice[], chats: ChatSummary[], needsYouOnly: boolean): FleetSidebar {
  let needsYouTotal = 0
  const projects: MachineProjectEntry[] = []
  const offlineMachines: string[] = []
  let chatsByDaemon: Map<string, ChatSummary[]> | null = null
  if (slices.length > 1) {
    chatsByDaemon = new Map()
    for (const summary of chats) {
      const id = summary.daemonID ?? ''
      const list = chatsByDaemon.get(id)
      if (list) list.push(summary)
      else chatsByDaemon.set(id, [summary])
    }
  }
  for (const slice of slices) {
    const own = chatsByDaemon
      ? chatsByDaemon.get(slice.daemonID) ?? []
      : chats.filter((summary) => (summary.daemonID ?? '') === slice.daemonID)
    const visible = visibleProjects(slice.records)
    const section = projectSections(visible, own, needsYouOnly)
    needsYouTotal += section.needsYouTotal
    for (const entry of section.projects) {
      projects.push({ ...entry, daemonID: slice.daemonID, machine: slice.machine, primary: slice.primary, offline: slice.offline })
    }
    if (slice.offline && !slice.primary && visible.length === 0) offlineMachines.push(slice.machine)
  }
  projects.sort(compareProjectEntries)
  return { projects, needsYouTotal, offlineMachines }
}
