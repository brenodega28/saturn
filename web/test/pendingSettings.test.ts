import { describe, expect, it } from 'vitest'
import type { PendingByChat } from '../src/pendingSettings'
import { applyPending, confirmPending, failPending, isPending, reconcilePending, shownValue } from '../src/pendingSettings'

const none: PendingByChat = {}

describe('pending settings', () => {
  it('shows the applied value immediately and flags it pending', () => {
    const state = applyPending(none, 1, 'grillLevel', 'high', 1)
    expect(shownValue(state, 1, 'grillLevel', 'default')).toBe('high')
    expect(isPending(state, 1, 'grillLevel')).toBe(true)
    expect(shownValue(state, 2, 'grillLevel', 'default')).toBe('default')
  })

  it('stops the spinner on confirm but keeps the value until the record catches up', () => {
    let state = applyPending(none, 1, 'planMode', 'vibe', 1)
    state = confirmPending(state, 1, 'planMode', 1)
    expect(isPending(state, 1, 'planMode')).toBe(false)
    expect(shownValue(state, 1, 'planMode', 'spec')).toBe('vibe')
    expect(reconcilePending(state, 1, 'planMode', 'vibe')).toEqual({})
  })

  it('keeps an in-flight override even when the record shows the target', () => {
    const state = applyPending(none, 1, 'model', 'sonnet', 1)
    expect(reconcilePending(state, 1, 'model', 'sonnet')).toEqual(state)
  })

  it('rapid reselect replaces the target and ignores older outcomes and record updates', () => {
    let state = applyPending(none, 1, 'grillLevel', 'low', 1)
    state = applyPending(state, 1, 'grillLevel', 'high', 2)
    state = reconcilePending(state, 1, 'grillLevel', 'low')
    expect(shownValue(state, 1, 'grillLevel', 'low')).toBe('high')
    state = confirmPending(state, 1, 'grillLevel', 1)
    expect(isPending(state, 1, 'grillLevel')).toBe(true)
    state = failPending(state, 1, 'grillLevel', 1)
    expect(shownValue(state, 1, 'grillLevel', 'low')).toBe('high')
    state = confirmPending(state, 1, 'grillLevel', 2)
    expect(reconcilePending(state, 1, 'grillLevel', 'low')).toEqual(state)
    expect(reconcilePending(state, 1, 'grillLevel', 'high')).toEqual({})
  })

  it('reverts to the record when the latest command fails', () => {
    const state = failPending(applyPending(none, 1, 'effort', 'high', 3), 1, 'effort', 3)
    expect(shownValue(state, 1, 'effort', 'medium')).toBe('medium')
    expect(isPending(state, 1, 'effort')).toBe(false)
  })

  it('does not flicker on A then B then A while commands are in flight', () => {
    let state = applyPending(none, 1, 'grillLevel', 'low', 1)
    state = applyPending(state, 1, 'grillLevel', 'high', 2)
    state = applyPending(state, 1, 'grillLevel', 'low', 3)
    state = reconcilePending(state, 1, 'grillLevel', 'low')
    state = reconcilePending(state, 1, 'grillLevel', 'high')
    expect(shownValue(state, 1, 'grillLevel', 'high')).toBe('low')
    state = confirmPending(state, 1, 'grillLevel', 3)
    expect(reconcilePending(state, 1, 'grillLevel', 'low')).toEqual({})
  })
})
