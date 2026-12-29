import { describe, expect, it } from 'vitest'
import { commands } from '../src/commands'
import type { SpecDraftInfo, StopTaskReply } from '../src/protocol'
import { gateFindings } from '../src/thread'

const engineSpecDraft = '{"criteria":2,"draftId":"d1","version":1,"workers":[{"leadModel":"sonnet","leadRole":"checker","model":"haiku","model_reason":"cheap","name":"Checker","reason":"why","role":"checker","skills":["qa"]}]}'
const engineStopReply = '{"stoppedAt":"2023-11-14T22:13:20Z"}'
const engineGateOutput = '{"checks":[],"branchHeads":{},"taskResults":[],"gates":{"criteria":[],"findings":[{"agentName":"Dev 1","detail":"d","files":[{"note":"+500","path":"b.swift"}],"kind":"size","limit":400,"severity":"blocking","title":"Large change","value":665}]}}'

describe('spec and gate wire shapes', () => {
  it('reads the engine’s chat.updateSpecWorker reply', () => {
    const info = JSON.parse(engineSpecDraft) as SpecDraftInfo
    expect(info.workers?.[0]).toMatchObject({ model: 'haiku', model_reason: 'cheap', leadModel: 'sonnet', leadRole: 'checker', skills: ['qa'] })
  })

  it('reads the engine’s chat.stopTask reply as an ISO date', () => {
    const reply = JSON.parse(engineStopReply) as StopTaskReply
    expect(new Date(reply.stoppedAt).toISOString()).toBe('2023-11-14T22:13:20.000Z')
  })

  it('reads gate findings from the engine’s step output', () => {
    const [finding] = gateFindings(engineGateOutput)
    expect(finding).toMatchObject({ kind: 'size', severity: 'blocking', value: 665, limit: 400, agentName: 'Dev 1' })
    expect(finding.files).toEqual([{ path: 'b.swift', note: '+500' }])
  })

  it('sends the args the engine decodes', async () => {
    const sent: Array<[string, unknown]> = []
    const api = commands({ send: async (name, args) => { sent.push([name, args]); return {} as never } })
    await api.updateSpecWorker({ chatID: 7, draftID: 'd1', taskKey: 't1', index: 2, role: 'checker', model: 'haiku' })
    await api.updateSpecWorker({ chatID: 7, index: 0 })
    await api.stopTask(9)
    await api.resolveGates(3, true, 12)
    await api.resolveGates(3, false)
    expect(sent).toEqual([
      ['chat.updateSpecWorker', { chatID: 7, draftID: 'd1', taskKey: 't1', index: 2, role: 'checker', model: 'haiku' }],
      ['chat.updateSpecWorker', { chatID: 7, index: 0 }],
      ['chat.stopTask', { chatID: 9 }],
      ['run.resolveGates', { runID: 3, proceed: true, requestID: 12 }],
      ['run.resolveGates', { runID: 3, proceed: false }],
    ])
  })
})
