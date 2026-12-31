import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { render, screen, waitFor } from '@testing-library/react'
import { afterEach, expect } from 'vitest'
import { App } from '../src/App'
import type { SnapshotReader, Tables } from '../src/replica'
import { sqliteSnapshotReader } from '../src/sqlite'
import { useApp } from '../src/store'
import type { CommandHandler } from './fixtureServer'
import { FixtureServer, readFixture } from './fixtureServer'

const require = createRequire(import.meta.url)
const wasmBinary = readFileSync(require.resolve('sql.js/dist/sql-wasm.wasm'))

const sqliteReader = sqliteSnapshotReader({ wasmBinary: wasmBinary.buffer.slice(wasmBinary.byteOffset, wasmBinary.byteOffset + wasmBinary.byteLength) as ArrayBuffer })
const snapshotCache = new Map<string, Promise<Tables>>()
let defaultFixtureLines: string[] | null = null

function cloneTables(tables: Tables): Tables {
  const copy: Tables = new Map()
  for (const [name, table] of tables) {
    const tableCopy = new Map()
    for (const [rowid, row] of table) tableCopy.set(rowid, { ...row })
    copy.set(name, tableCopy)
  }
  return copy
}

export const readSnapshot: SnapshotReader = async (bytes) => {
  const key = `${bytes.byteLength}:${bytes[0] ?? 0}:${bytes[bytes.byteLength - 1] ?? 0}:${bytes[Math.floor(bytes.byteLength / 2)] ?? 0}`
  let pending = snapshotCache.get(key)
  if (!pending) {
    pending = sqliteReader(bytes)
    snapshotCache.set(key, pending)
  }
  return cloneTables(await pending)
}

export const DIFF = { paths: ['src/Hamburger.tsx', 'src/MobileMenu.tsx', 'src/nav.module.css', 'src/nav.spec.ts', 'src/App.tsx', 'src/index.css', 'e2e/menu.spec.ts'], added: 186, deleted: 24 }

export const defaultHandlers: Record<string, CommandHandler> = {
  'chat.markViewed': () => ({}),
  'run.diffSummary': () => DIFF,
}

export let server: FixtureServer
const startedServers: FixtureServer[] = []

export async function startFixture(handlers: Record<string, CommandHandler> = {}) {
  defaultFixtureLines ??= readFixture('mobile-v6.jsonl')
  server = await FixtureServer.start(defaultFixtureLines, { ...defaultHandlers, ...handlers })
  startedServers.push(server)
  return server
}

afterEach(async () => {
  await Promise.all(startedServers.splice(0).map((started) => started.stop()))
  server = undefined!
})

export function commandsNamed(name: string) {
  return server.commands.filter((command) => command.name === name)
}

export function lastCommand(name: string) {
  return commandsNamed(name).at(-1)
}

export async function renderApp(server: FixtureServer, chatID: number | null = 3) {
  useApp.setState({ token: server.validToken, chatID })
  const view = render(<App socketURL={(token) => server.url(token)} readSnapshot={readSnapshot} delays={[30, 60]} />)
  await waitFor(() => expect(useApp.getState().status).toBe('online'))
  await screen.findByRole('main', { name: 'Chat' })
  return view
}
