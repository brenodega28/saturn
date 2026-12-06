import type { RepoRatingCategory, RepoRatingFix, RepoRatingPayload } from './protocol'

export type BandTone = 'done' | 'accent' | 'build' | 'stuck'

export interface Band {
  name: string
  tone: BandTone
}

export interface RatingDelta {
  points: number
  since: Date
}

export interface CategoryGain extends RepoRatingCategory {
  gain: number
}

function record(value: unknown): Record<string, unknown> {
  return value && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : {}
}

function list(value: unknown): Record<string, unknown>[] {
  return Array.isArray(value) ? value.map(record) : []
}

function number(value: unknown): number {
  const parsed = typeof value === 'number' ? value : Number(value)
  return Number.isFinite(parsed) ? parsed : 0
}

function string(value: unknown): string {
  return typeof value === 'string' ? value : value === null || value === undefined ? '' : String(value)
}

export function parseRating(text: string): RepoRatingPayload | null {
  let object: Record<string, unknown>
  try {
    object = record(JSON.parse(text))
  } catch {
    return null
  }
  if (object.ratingId === undefined) return null
  const previous = object.previous ? record(object.previous) : null
  const categories = list(object.categories).map((category) => ({
    id: string(category.id), name: string(category.name), points: number(category.points), max: number(category.max),
  }))
  const fixes = list(object.fixes).map((fix) => ({
    id: string(fix.id), title: string(fix.title), detail: string(fix.detail), category: string(fix.category),
    points: number(fix.points), effort: string(fix.effort), where: string(fix.where),
  })).sort((a, b) => b.points - a.points)
  const started: Record<string, number> = {}
  for (const [fixID, taskID] of Object.entries(record(object.started))) started[fixID] = number(taskID)
  return {
    ratingId: number(object.ratingId),
    score: number(object.score),
    band: string(object.band),
    previous: previous ? { score: number(previous.score), createdAt: string(previous.createdAt) } : null,
    branch: string(object.branch),
    commit: string(object.commit),
    createdAt: string(object.createdAt),
    durationSeconds: number(object.durationSeconds),
    summary: string(object.summary),
    categories,
    fixes,
    started,
  }
}

export function bandFor(score: number): Band {
  if (score >= 85) return { name: 'Excellent', tone: 'done' }
  if (score >= 70) return { name: 'Good', tone: 'accent' }
  if (score >= 40) return { name: 'Fair', tone: 'build' }
  return { name: 'Hard for agents', tone: 'stuck' }
}

export function ratingDelta(rating: RepoRatingPayload): RatingDelta | null {
  if (!rating.previous) return null
  const since = new Date(rating.previous.createdAt)
  if (Number.isNaN(since.getTime())) return null
  return { points: rating.score - rating.previous.score, since }
}

export function deltaLabel(delta: RatingDelta): string {
  const day = delta.since.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' })
  if (delta.points === 0) return `No change since ${day}`
  return `${delta.points > 0 ? '+' : '−'}${Math.abs(delta.points)} since ${day}`
}

export function categoryGains(categories: RepoRatingCategory[], fixes: RepoRatingFix[], picked: ReadonlySet<string>): CategoryGain[] {
  const wanted = new Map<string, number>()
  for (const fix of fixes) {
    if (picked.has(fix.id)) wanted.set(fix.category, (wanted.get(fix.category) ?? 0) + fix.points)
  }
  return categories.map((category) => {
    const asked = (wanted.get(category.id) ?? 0) + (category.id !== category.name ? wanted.get(category.name) ?? 0 : 0)
    return { ...category, gain: Math.max(0, Math.min(category.max - category.points, asked)) }
  })
}

export function pickedPotential(rating: RepoRatingPayload, picked: ReadonlySet<string>): number {
  const gain = categoryGains(rating.categories, rating.fixes, picked).reduce((total, category) => total + category.gain, 0)
  return Math.min(100, rating.score + gain)
}

export function categoryName(categories: RepoRatingCategory[], id: string): string {
  return categories.find((category) => category.id === id)?.name ?? id
}

export function shortCommit(commit: string): string {
  return commit.slice(0, 7)
}
