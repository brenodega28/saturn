import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { describe, expect, it } from 'vitest'
import { parseBlocks } from '../src/markdown'
import { bandFor, categoryGains, deltaLabel, parseRating, pickedPotential, ratingDelta } from '../src/rating'

const FIXTURE = JSON.parse(readFileSync(resolve(__dirname, '../fixtures/repo-rating.json'), 'utf8'))
const TEXT = JSON.stringify(FIXTURE.payload)

describe('parseRating', () => {
  it('reads the repoRating message payload', () => {
    const rating = parseRating(TEXT)!
    expect(rating.ratingId).toBe(7)
    expect(rating.score).toBe(72)
    expect(rating.band).toBe('Good')
    expect(rating.previous).toEqual({ score: 58, createdAt: '2026-11-18T10:00:00Z' })
    expect(rating.categories.map((category) => category.id)).toEqual(['instructions', 'tests', 'build', 'types', 'structure', 'tooling'])
    expect(rating.categories.reduce((total, category) => total + category.points, 0)).toBe(rating.score)
    expect(rating.fixes.map((fix) => fix.points)).toEqual([6, 5, 4, 3, 2])
    expect(rating.started).toEqual({ env: 10 })
  })

  it('sorts fixes by points and tolerates a missing started map', () => {
    const payload = { ...FIXTURE.payload, fixes: [...FIXTURE.payload.fixes].reverse(), started: undefined, previous: null }
    const rating = parseRating(JSON.stringify(payload))!
    expect(rating.fixes.map((fix) => fix.id)).toEqual(['tests', 'strict', 'hooks', 'env', 'split'])
    expect(rating.started).toEqual({})
    expect(rating.previous).toBeNull()
  })

  it('returns null for text that is not a rating', () => {
    expect(parseRating('not json')).toBeNull()
    expect(parseRating('{"score":3}')).toBeNull()
  })
})

describe('bandFor', () => {
  it('uses the rubric thresholds', () => {
    expect(bandFor(100).name).toBe('Excellent')
    expect(bandFor(85).name).toBe('Excellent')
    expect(bandFor(84).name).toBe('Good')
    expect(bandFor(70).name).toBe('Good')
    expect(bandFor(69).name).toBe('Fair')
    expect(bandFor(40).name).toBe('Fair')
    expect(bandFor(39).name).toBe('Hard for agents')
    expect(bandFor(0).name).toBe('Hard for agents')
  })
})

describe('ratingDelta', () => {
  it('compares with the previous rating', () => {
    const rating = parseRating(TEXT)!
    const delta = ratingDelta(rating)!
    expect(delta.points).toBe(14)
    expect(deltaLabel(delta)).toBe('+14 since 18 Nov')
  })

  it('shows a drop with a minus sign and no change as such', () => {
    const rating = parseRating(TEXT)!
    expect(deltaLabel(ratingDelta({ ...rating, previous: { score: 80, createdAt: '2026-11-18T10:00:00Z' } })!)).toBe('−8 since 18 Nov')
    expect(deltaLabel(ratingDelta({ ...rating, previous: { score: 72, createdAt: '2026-11-18T10:00:00Z' } })!)).toBe('No change since 18 Nov')
  })

  it('has no delta for the first rating', () => {
    expect(ratingDelta({ ...parseRating(TEXT)!, previous: null })).toBeNull()
  })
})

describe('picked fixes', () => {
  const rating = parseRating(TEXT)!
  const all = new Set(rating.fixes.map((fix) => fix.id))

  it('adds the points of every picked fix', () => {
    expect(pickedPotential(rating, all)).toBe(92)
    expect(pickedPotential(rating, new Set())).toBe(72)
    expect(pickedPotential(rating, new Set(['tests', 'env']))).toBe(81)
  })

  it('puts each gain on its category without passing the maximum', () => {
    const gains = categoryGains(rating.categories, [...rating.fixes, { ...rating.fixes[0], id: 'more-tests', points: 5 }], new Set([...all, 'more-tests']))
    expect(Object.fromEntries(gains.map((category) => [category.id, category.gain]))).toEqual({ instructions: 3, tests: 8, build: 0, types: 5, structure: 2, tooling: 4 })
  })

  it('caps the total at 100', () => {
    const high = { ...rating, score: 97, categories: rating.categories.map((category) => ({ ...category, points: category.max - 1 })) }
    expect(pickedPotential(high, all)).toBe(100)
  })
})

describe('markdown', () => {
  it('splits headings, lists, code and paragraphs', () => {
    const blocks = parseBlocks(FIXTURE.report)
    expect(blocks[0]).toEqual({ kind: 'heading', level: 1, text: 'Agent readiness: monorepo' })
    expect(blocks.filter((block) => block.kind === 'heading')).toHaveLength(7)
    expect(blocks.find((block) => block.kind === 'list' && block.ordered)).toEqual({ kind: 'list', ordered: true, items: ['`frontend/tsconfig.json` has `strict: false`.', '312 implicit `any`s in `frontend/`.'] })
    expect(blocks.find((block) => block.kind === 'code')).toMatchObject({ kind: 'code', text: expect.stringContaining('ruff-pre-commit') })
    expect(blocks.find((block) => block.kind === 'quote')).toBeTruthy()
  })
})
