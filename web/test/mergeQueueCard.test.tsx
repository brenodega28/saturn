import { render, screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { afterEach, describe, expect, it } from 'vitest'
import { MergeQueueCard, shownMergeQueue } from '../src/components/MergeQueueCard'
import type { MergeQueueEntry } from '../src/protocol'
import { canRemoveFromMergeQueue, decodeLive, moveInMergeQueue, REMOVE_FROM_MERGE_QUEUE, MERGE_QUEUE_REORDER } from '../src/protocol'
import { chatStage, STAGE_TITLES } from '../src/chats'
import { selectRecords, useApp } from '../src/store'
import type { FixtureServer } from './fixtureServer'
import { upsert } from './fixtureServer'
import { renderApp, startFixture } from './helpers'

let server: FixtureServer | undefined

afterEach(async () => {
  await server?.stop()
  server = undefined
})

function entry(id: number, title: string, state: MergeQueueEntry['state'], extra: Partial<MergeQueueEntry> = {}): MergeQueueEntry {
  return { id, projectId: 1, taskId: 100 + id, runId: 200 + id, ownerChatId: 3, title, state, position: id, conflictFiles: [], ...extra }
}

const QUEUE = [
  entry(1, 'Tidy the footer', 'merging'),
  entry(2, 'Rename the cart', 'resolving', { conflictFiles: ['src/cart.ts', 'src/cart.test.ts'] }),
  entry(3, 'Add refunds', 'held', { holdUntilTaskId: 101, holdUntilTitle: 'Tidy the footer' }),
  entry(4, 'Fix VAT', 'queued'),
  entry(5, 'Ship docs', 'failed', { error: 'Blocked: uncommitted changes on main' }),
]

describe('Merge queue card', () => {
  it('lists the items in order with their state chips and the conflict files', () => {
    render(<MergeQueueCard entries={QUEUE} />)
    const card = screen.getByRole('region', { name: 'Merge queue' })
    const rows = within(card).getAllByRole('listitem')
    expect(rows.map((row) => row.textContent)).toEqual([
      '1Tidy the footermerging',
      '2Rename the cartconflict · resolving',
      '3Add refundsafter Tidy the footerheld',
      '4Fix VATqueued',
      '5Ship docsBlocked: uncommitted changes on mainfailed',
    ])
    expect(within(card).getByLabelText('Conflict files').textContent).toBe('Conflict in src/cart.ts, src/cart.test.ts')
  })

  it('renders nothing when the queue is empty', () => {
    const { container } = render(<MergeQueueCard entries={[]} />)
    expect(container.innerHTML).toBe('')
  })

  it('shows a project’s queue in its Commander chat and the General’s own items in the General chat', () => {
    const projectChat = { id: 3, kind: 'chat' as const, projectId: 1, closedAt: null }
    const taskChat = { id: 70, kind: 'task' as const, projectId: 1, closedAt: null }
    const globalChat = { id: 90, kind: 'chat' as const, projectId: 9, closedAt: null }
    const mixed = [entry(2, 'B', 'queued', { position: 2 }), entry(1, 'A', 'queued', { position: 1, ownerChatId: 90 }), entry(3, 'C', 'queued', { projectId: 2, ownerChatId: 8 })]
    expect(shownMergeQueue(projectChat, { kind: 'project' }, mixed).map((item) => item.title)).toEqual(['A', 'B'])
    expect(shownMergeQueue(taskChat, { kind: 'project' }, mixed)).toEqual([])
    expect(shownMergeQueue(globalChat, { kind: 'global' }, mixed).map((item) => item.title)).toEqual(['A'])
  })

  it('decodes the live merge queue and treats a queued run as Queued to merge', () => {
    const live = decodeLive({
      agents: [], drivingRunIDs: [], waitingForCapacity: [], usageRevision: 0, mcpReady: true, startedAt: '',
      environment: { hostName: 'h', homeDirectory: '/', providerReady: true }, mergeQueue: QUEUE,
    })
    expect(live.mergeQueue.map((item) => item.title)).toEqual(QUEUE.map((item) => item.title))
    expect(decodeLive({ agents: [], drivingRunIDs: [], waitingForCapacity: [], usageRevision: 0, mcpReady: true, startedAt: '', environment: { hostName: 'h', homeDirectory: '/', providerReady: true } }).mergeQueue).toEqual([])
    const stage = chatStage({ latestRun: { status: 'queuedToMerge' } })
    expect(stage).toBe('queuedToMerge')
    expect(STAGE_TITLES[stage]).toBe('Queued to merge')
  })

  it('pins the card above the composer of the Commander chat and hides it when the queue empties', async () => {
    server = await startFixture()
    await renderApp(server, 1)
    const chat = selectRecords(useApp.getState()).chats.find((item) => item.id === 1)
    expect(chat?.kind).toBe('chat')
    const base = JSON.parse(JSON.stringify({ drivingRunIDs: [], waitingForCapacity: [], usageRevision: 3, mcpReady: true, startedAt: '2026-11-25T09:00:00Z', environment: { hostName: 'studio.local', homeDirectory: '/Users/dev', providerReady: true }, agents: [] }))
    server.pushLive({ ...base, mergeQueue: QUEUE.map((item) => ({ ...item, projectId: chat!.projectId })) })
    const card = await screen.findByRole('region', { name: 'Merge queue' })
    expect(within(card).getAllByRole('listitem')).toHaveLength(5)
    const main = screen.getByRole('main', { name: 'Chat' })
    const composer = main.querySelector('.composer')!
    expect(card.compareDocumentPosition(composer) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy()

    server.pushLive(base)
    await waitFor(() => expect(screen.queryByRole('region', { name: 'Merge queue' })).toBeNull())
  })

  it('labels a queued task Queued to merge in its stage', async () => {
    server = await startFixture()
    await renderApp(server, 70)
    server.pushChanges([
      upsert('task', 70, { projectId: 1, title: 'Tidy the footer', body: '', status: 'running', kind: 'task', parentChatId: 3, createdAt: '2026-11-25 14:59:00.000', updatedAt: '2026-11-25 15:05:00.000' }),
      upsert('run', 77, { projectId: 1, taskId: 70, workflow: 'delivery', currentStep: 'merge', status: 'queuedToMerge', startedAt: '2026-11-25 15:00:00.000', title: 'Tidy the footer', workflowSnapshot: 'name: Small\nsteps: []\n', engineState: '{}', baseBranch: 'main', costUSD: 0 }),
    ])
    expect(await screen.findByRole('img', { name: 'Queued to merge' })).toBeTruthy()
  })

  it('offers Remove from queue on every row except the one merging', () => {
    render(<MergeQueueCard entries={QUEUE} />)
    const card = screen.getByRole('region', { name: 'Merge queue' })
    expect(within(card).queryByRole('button', { name: 'Remove Tidy the footer from queue' })).toBeNull()
    for (const title of ['Rename the cart', 'Add refunds', 'Fix VAT', 'Ship docs']) {
      expect(within(card).getByRole('button', { name: `Remove ${title} from queue` })).toBeTruthy()
    }
    expect(['queued', 'conflict', 'resolving', 'held', 'failed'].every((state) => canRemoveFromMergeQueue(state as MergeQueueEntry['state']))).toBe(true)
    expect(canRemoveFromMergeQueue('merging')).toBe(false)
    expect(shownMergeQueue({ id: 3, kind: 'chat', projectId: 1, closedAt: null }, { kind: 'project' }, [entry(9, 'Gone', 'removed')])).toEqual([])
  })
})

describe('Remove from queue', () => {
  async function openQueue(handler: () => unknown) {
    server = await startFixture({ [REMOVE_FROM_MERGE_QUEUE]: handler })
    await renderApp(server, 1)
    const chat = selectRecords(useApp.getState()).chats.find((item) => item.id === 1)!
    const base = { drivingRunIDs: [], waitingForCapacity: [], usageRevision: 3, mcpReady: true, startedAt: '2026-11-25T09:00:00Z', environment: { hostName: 'studio.local', homeDirectory: '/Users/dev', providerReady: true }, agents: [] }
    server.pushLive({ ...base, mergeQueue: QUEUE.map((item) => ({ ...item, projectId: chat.projectId })) })
    const card = await screen.findByRole('region', { name: 'Merge queue' })
    return { card, base, projectId: chat.projectId }
  }

  function removals() {
    return server!.commands.filter((command) => command.name === REMOVE_FROM_MERGE_QUEUE)
  }

  it('asks to confirm, sends mergeQueue.remove once with the task id, and the row leaves with the live queue', async () => {
    let release: () => void = () => undefined
    const { card, base, projectId } = await openQueue(() => new Promise((resolve) => { release = () => resolve({}) }))
    const user = userEvent.setup()
    await user.click(within(card).getByRole('button', { name: 'Remove Ship docs from queue' }))
    expect(removals()).toHaveLength(0)
    const confirm = within(card).getByRole('group', { name: 'Remove Ship docs?' })
    const remove = within(confirm).getByRole('button', { name: 'Remove from queue' })
    await user.dblClick(remove)
    await waitFor(() => expect(removals()).toEqual([{ name: 'mergeQueue.remove', args: { taskId: 105 } }]))
    expect(remove).toBeDisabled()
    expect(remove).toHaveAttribute('aria-busy', 'true')
    release()
    server!.pushLive({ ...base, mergeQueue: QUEUE.slice(0, 4).map((item) => ({ ...item, projectId })) })
    await waitFor(() => expect(within(card).getAllByRole('listitem')).toHaveLength(4))
    expect(within(card).queryByText('Ship docs')).toBeNull()
  })

  it('keeps the task when the user backs out', async () => {
    const { card } = await openQueue(() => ({}))
    const user = userEvent.setup()
    await user.click(within(card).getByRole('button', { name: 'Remove Fix VAT from queue' }))
    await user.click(within(card).getByRole('button', { name: 'Keep' }))
    expect(within(card).queryByRole('group', { name: 'Remove Fix VAT?' })).toBeNull()
    expect(within(card).getByRole('button', { name: 'Remove Fix VAT from queue' })).toBeTruthy()
    expect(removals()).toHaveLength(0)
  })

  it('shows the daemon’s refusal and lets the user try again', async () => {
    const { card } = await openQueue(() => ({ error: { code: 'failed', message: 'Task 104 is merging right now, so it can’t be removed. Wait for the merge to finish.' } }))
    const user = userEvent.setup()
    await user.click(within(card).getByRole('button', { name: 'Remove Fix VAT from queue' }))
    await user.click(within(card).getByRole('button', { name: 'Remove from queue' }))
    await waitFor(() => expect(useApp.getState().notice).toContain('is merging right now'))
    expect(within(card).getByRole('button', { name: 'Remove Fix VAT from queue' })).toBeEnabled()
  })
})

describe('Reorder the queue', () => {
  it('only moves waiting entries past other waiting entries', () => {
    expect(moveInMergeQueue(QUEUE, 104, -1)).toEqual([101, 102, 104, 103, 105])
    expect(moveInMergeQueue(QUEUE, 103, -1)).toBeUndefined()
    expect(moveInMergeQueue(QUEUE, 104, 1)).toBeUndefined()
    expect(moveInMergeQueue(QUEUE, 101, 1)).toBeUndefined()
  })

  it('sends mergeQueue.reorder with the project and the new task order', async () => {
    server = await startFixture({ [MERGE_QUEUE_REORDER]: () => ({}) })
    await renderApp(server, 1)
    const chat = selectRecords(useApp.getState()).chats.find((item) => item.id === 1)!
    const base = { drivingRunIDs: [], waitingForCapacity: [], usageRevision: 3, mcpReady: true, startedAt: '2026-11-25T09:00:00Z', environment: { hostName: 'studio.local', homeDirectory: '/Users/dev', providerReady: true }, agents: [] }
    server.pushLive({ ...base, mergeQueue: QUEUE.map((item) => ({ ...item, projectId: chat.projectId })) })
    const card = await screen.findByRole('region', { name: 'Merge queue' })
    await userEvent.setup().click(within(card).getByRole('button', { name: 'Move Fix VAT up' }))
    await waitFor(() => expect(server!.commands.filter((command) => command.name === MERGE_QUEUE_REORDER)).toEqual([
      { name: 'mergeQueue.reorder', args: { projectId: chat.projectId, taskIds: [101, 102, 104, 103, 105] } },
    ]))
  })
})
