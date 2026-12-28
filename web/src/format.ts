export function formatCost(usd: number): string {
  if (usd >= 100) return `$${Math.round(usd)}`
  return `$${usd.toFixed(2)}`
}

function sameDay(left: Date, right: Date): boolean {
  return left.getFullYear() === right.getFullYear() && left.getMonth() === right.getMonth() && left.getDate() === right.getDate()
}

export function clockTime(date: Date): string {
  return `${date.getHours()}:${String(date.getMinutes()).padStart(2, '0')}`
}

export function shortTime(date: Date, now = new Date()): string {
  if (sameDay(date, now)) return clockTime(date)
  const yesterday = new Date(now)
  yesterday.setDate(now.getDate() - 1)
  if (sameDay(date, yesterday)) return 'Yesterday'
  return date.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' })
}

export function elapsed(since: Date, now = new Date()): string {
  const minutes = Math.max(0, Math.round((now.getTime() - since.getTime()) / 60000))
  if (minutes < 60) return `${minutes} min`
  const hours = Math.floor(minutes / 60)
  if (hours < 24) return `${hours} h ${minutes % 60} min`
  return `${Math.floor(hours / 24)} d`
}

export function duration(seconds: number): string {
  if (seconds < 60) return `${Math.round(seconds)}s`
  return `${Math.floor(seconds / 60)}m ${Math.round(seconds % 60)}s`
}

import type { ModelOption } from './protocol'

const MODELS: Record<string, string> = { opus: 'Opus', sonnet: 'Sonnet', haiku: 'Haiku', fable: 'Fable' }

const ANTIGRAVITY_TITLES: Record<string, string> = {
  'gemini-4-neon-high': 'Gemini 4 Neon (High)',
  'gemini-4-neon-xhigh': 'Gemini 4 Neon (XHigh)',
  'gemini-4-neon-medium': 'Gemini 4 Neon (Medium)',
  'gemini-4-neon-low': 'Gemini 4 Neon (Low)',
  'gemini-4-carbon-high': 'Gemini 4 Carbon (High)',
  'gemini-4-carbon-medium': 'Gemini 4 Carbon (Medium)',
  'gemini-4-carbon-low': 'Gemini 4 Carbon (Low)',
  'gemini-4-hydrogen-high': 'Gemini 4 Hydrogen (High)',
  'gemini-4-hydrogen-xhigh': 'Gemini 4 Hydrogen (XHigh)',
  'gemini-4-hydrogen-medium': 'Gemini 4 Hydrogen (Medium)',
  'gemini-4-hydrogen-low': 'Gemini 4 Hydrogen (Low)',
  'gemini-pro-orchestrator-neon': 'Orchestrator (Neon)',
  'gemini-pro-orchestrator': 'Orchestrator (Carbon)',
  'gemini-pro-orchestrator-argon': 'Orchestrator (Argon)',
  'claude-opus-5-5-high': 'Claude Opus 5.5 (High)',
  'claude-opus-5-5-medium': 'Claude Opus 5.5 (Medium)',
  'claude-opus-5-5-low': 'Claude Opus 5.5 (Low)',
  'claude-sonnet-5-5-high': 'Claude Sonnet 5.5 (High)',
  'claude-sonnet-5-5-medium': 'Claude Sonnet 5.5 (Medium)',
  'claude-sonnet-5-5-low': 'Claude Sonnet 5.5 (Low)',
}

export function modelSupportsEffort(model: string | null | undefined): boolean {
  if (!model) return true
  return !model.startsWith('agy:') && !model.startsWith('gemini-')
}

export const DEFAULT_ALIAS_VERSIONS: Record<string, string> = {
  opus: 'claude-opus-5-5',
  sonnet: 'claude-sonnet-5-5',
  haiku: 'claude-haiku-5-5',
  fable: 'claude-fable-5-2',
}

export const CLAUDE_FULL_NAMES = ['claude-fable-5-2', 'claude-opus-5-5', 'claude-sonnet-5-5', 'claude-haiku-5-5']

export function displayTitle(fullID: string): string {
  const match = /^claude-([a-z]+)-(\d+)-(\d+)(?:-.+)?$/.exec(fullID)
  if (!match) return fullID
  return `${match[1].charAt(0).toUpperCase()}${match[1].slice(1)} ${match[2]}.${match[3]}`
}

export function mergedAliasVersions(overrides?: Record<string, string>): Record<string, string> {
  return { ...DEFAULT_ALIAS_VERSIONS, ...overrides }
}

export function modelTitle(model: string | null | undefined, availableModels?: ModelOption[], claudeModelVersions?: Record<string, string>): string {
  const versions = mergedAliasVersions(claudeModelVersions)
  if (!model) return displayTitle(versions.opus)
  const discovered = availableModels?.find((option) => option.id === model || option.id === `agy:${model}`)
  if (discovered) return discovered.title
  const stripped = model.startsWith('agy:') ? model.slice(4) : model
  if (ANTIGRAVITY_TITLES[stripped]) return ANTIGRAVITY_TITLES[stripped]
  if (model.startsWith('agy:') || model.startsWith('gemini-')) return stripped
  const lower = model.toLowerCase()
  if (versions[lower]) return displayTitle(versions[lower])
  if (lower.startsWith('claude-')) return displayTitle(model)
  const known = Object.keys(MODELS).find((key) => lower.includes(key))
  return known ? MODELS[known] : model
}

export function effortTitle(effort: string | null | undefined): string {
  if (!effort) return 'Medium'
  return effort.charAt(0).toUpperCase() + effort.slice(1)
}

export function hostDisplayName(host: string): string {
  const target = host.trim().replace(/^ssh:\/\//, '')
  return target.slice(target.lastIndexOf('@') + 1)
}

export function hostTitle(host: string | null): string {
  if (!host) return 'This Mac'
  return `SSH · ${hostDisplayName(host)}`
}

export function plural(count: number, word: string): string {
  return `${count} ${word}${count === 1 ? '' : 's'}`
}
