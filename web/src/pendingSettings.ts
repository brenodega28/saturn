import { create } from 'zustand'

export type SettingField = 'planMode' | 'grillLevel' | 'model' | 'effort'
type Value = string | null

interface Pending {
  value: Value
  token: number
  settled: boolean
}

export type PendingByChat = Record<number, Partial<Record<SettingField, Pending>>>

let nextToken = 0

export function applyPending(state: PendingByChat, chatID: number, field: SettingField, value: Value, token: number): PendingByChat {
  return { ...state, [chatID]: { ...state[chatID], [field]: { value, token, settled: false } } }
}

function withField(state: PendingByChat, chatID: number, field: SettingField, next: Pending | undefined): PendingByChat {
  const fields = { ...state[chatID] }
  if (next) fields[field] = next
  else delete fields[field]
  const rest = { ...state }
  if (Object.keys(fields).length === 0) delete rest[chatID]
  else rest[chatID] = fields
  return rest
}

export function confirmPending(state: PendingByChat, chatID: number, field: SettingField, token: number): PendingByChat {
  const entry = state[chatID]?.[field]
  if (!entry || entry.token !== token) return state
  return withField(state, chatID, field, { ...entry, settled: true })
}

export function failPending(state: PendingByChat, chatID: number, field: SettingField, token: number): PendingByChat {
  const entry = state[chatID]?.[field]
  if (!entry || entry.token !== token) return state
  return withField(state, chatID, field, undefined)
}

export function reconcilePending(state: PendingByChat, chatID: number, field: SettingField, record: Value): PendingByChat {
  const entry = state[chatID]?.[field]
  if (!entry) return state
  return entry.settled && record === entry.value ? withField(state, chatID, field, undefined) : state
}

export function shownValue(state: PendingByChat, chatID: number, field: SettingField, record: Value): Value {
  const entry = state[chatID]?.[field]
  return entry ? entry.value : record
}

export function isPending(state: PendingByChat, chatID: number, field: SettingField): boolean {
  const entry = state[chatID]?.[field]
  return !!entry && !entry.settled
}

interface PendingStore {
  byChat: PendingByChat
  begin: (chatID: number, field: SettingField, value: Value) => number
  confirm: (chatID: number, field: SettingField, token: number) => void
  fail: (chatID: number, field: SettingField, token: number) => void
  reconcile: (chatID: number, field: SettingField, record: Value) => void
}

export const usePendingSettings = create<PendingStore>((set) => ({
  byChat: {},
  begin: (chatID, field, value) => {
    const token = ++nextToken
    set((state) => ({ byChat: applyPending(state.byChat, chatID, field, value, token) }))
    return token
  },
  confirm: (chatID, field, token) => set((state) => ({ byChat: confirmPending(state.byChat, chatID, field, token) })),
  fail: (chatID, field, token) => set((state) => ({ byChat: failPending(state.byChat, chatID, field, token) })),
  reconcile: (chatID, field, record) => set((state) => {
    const byChat = reconcilePending(state.byChat, chatID, field, record)
    return byChat === state.byChat ? state : { byChat }
  }),
}))
