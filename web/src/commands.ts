import type { UpdateSpecWorkerArgs, StopTaskArgs, StopTaskReply, SpecDraftInfo, ApproveSpecArgs, ChatDependentsArgs, ChatDependentsReply, DeleteChatArgs,DenySpecArgs, CriterionResult, OriginStatus, ProjectArgs, ProjectPushResult, RunCriteriaArgs, DiagnosticsReport, MachineDetail, MachineFixArgs, MachineFixID, MachineFixResult, MachineReport, ChatActivityArgs, ChatReply, ClearChatArgs, ClearedHistoryArgs, ClearedHistoryReply, FleetHostStatus, RemoveFromMergeQueueArgs, ReorderMergeQueueArgs, RepoRatingArgs, RepoRatingDetail, RerateRepoArgs, ResolveHoldArgs, SetModelArgs, SetPlanLimitThresholdArgs, SetPlanOptionsArgs, StartFixChatsArgs, TaskActivityLineWire } from './protocol'
import { STOP_TASK, UPDATE_SPEC_WORKER, CHAT_ACTIVITY, CHAT_DEPENDENTS,CLEAR_CHAT, CLEARED_HISTORY, FLEET_LIST, GENERAL_CHAT, MACHINE_DETAIL, MACHINE_FIX, MACHINE_REPORT, MACHINE_RUN_DIAGNOSTICS, MAIN_CHAT, NEW_GENERAL_CHAT, PROJECT_ORIGIN_STATUS, PROJECT_PUSH, REMOVE_FROM_MERGE_QUEUE, MERGE_QUEUE_REORDER, RUN_CRITERIA, REPO_RATING, RERATE_REPO, RERUN_ONBOARDING, RESOLVE_HOLD, SET_MODEL, SET_PLAN_LIMIT_THRESHOLD, SET_PLAN_OPTIONS, START_FIX_CHATS } from './protocol'

export type MergeMethod = 'mergeCommit' | 'squash' | 'rebase'
export type PermissionDecision = 'allow' | 'deny'

export type ChatAttachment =
  | { image: { id: string; mediaType: string; fileName: string; data: string } }
  | { pastedText: { id: string; index: number; text: string } }

export interface DiffInfo {
  paths: string[]
  files?: Array<{ path: string; added: number; deleted: number }>

  added: number
  deleted: number
}

export interface SlashCommand {
  id: string
  title: string
  description: string
}

const ONBOARDING_COMMAND: SlashCommand = { id: 'onboarding', title: '/onboarding', description: 'Rerun project onboarding with the Commander' }
export const CLEAR_COMMAND: SlashCommand = { id: 'clear', title: '/clear', description: 'Start this chat fresh; old messages move to Cleared history' }
const SLASH_COMMANDS: SlashCommand[] = [ONBOARDING_COMMAND, CLEAR_COMMAND]

export function slashSuggestions(text: string, canClear = false): SlashCommand[] {
  if (!text.startsWith('/') || /\s/.test(text)) return []
  const typed = text.toLowerCase()
  return SLASH_COMMANDS.filter((command) => command.title.startsWith(typed) && (command !== CLEAR_COMMAND || canClear))
}

export function slashCommand(text: string): SlashCommand | undefined {
  const typed = text.trim().toLowerCase()
  return SLASH_COMMANDS.find((command) => command.title === typed)
}

export interface Sender {
  send<T>(name: string, args: unknown): Promise<T>
}

export function commands(sender: Sender) {
  return {
    sendChat: (chatID: number, text: string, attachments: ChatAttachment[] = []) =>
      sender.send<Record<string, never>>('chat.send', { chatID, text, attachments }),
    createEmptyChat: (projectID: number, title: string) => sender.send<ChatReply>('chat.createEmpty', { projectID, title, body: '' }),
    deleteChat: (chatID: number, withDependents = false) =>
      sender.send<Record<string, never>>('chat.delete', { chatID, ...(withDependents ? { withDependents } : {}) } satisfies DeleteChatArgs),
    chatDependents: (chatID: number) => sender.send<ChatDependentsReply>(CHAT_DEPENDENTS, { chatID } satisfies ChatDependentsArgs),
    rerunOnboarding: (chatID: number) => sender.send<ChatReply>(RERUN_ONBOARDING, { chatID }),
    clearChat: (chatID: number) => sender.send<ChatReply>(CLEAR_CHAT, { chatID } satisfies ClearChatArgs),
    setPlanOptions: (args: SetPlanOptionsArgs) => sender.send<Record<string, never>>(SET_PLAN_OPTIONS, args),
    setModel: (args: SetModelArgs) => sender.send<Record<string, never>>(SET_MODEL, args),
    clearedHistory: (chatID: number) => sender.send<ClearedHistoryReply>(CLEARED_HISTORY, { chatID } satisfies ClearedHistoryArgs),
    approveSpec: (chatID: number, draftID?: string) =>
      sender.send<number>('chat.approveSpec', { chatID, ...(draftID ? { draftID } : {}) } satisfies ApproveSpecArgs),
    denySpec: (chatID: number, draftID?: string) =>
      sender.send<Record<string, never>>('chat.denySpec', { chatID, ...(draftID ? { draftID } : {}) } satisfies DenySpecArgs),
    updateSpecWorker: (args: UpdateSpecWorkerArgs) => sender.send<SpecDraftInfo>(UPDATE_SPEC_WORKER, args),
    stopTask: (chatID: number) => sender.send<StopTaskReply>(STOP_TASK, { chatID } satisfies StopTaskArgs),
    removeFromMergeQueue: (taskId: number) =>
      sender.send<Record<string, never>>(REMOVE_FROM_MERGE_QUEUE, { taskId } satisfies RemoveFromMergeQueueArgs),
    reorderMergeQueue: (projectId: number, taskIds: number[]) =>
      sender.send<unknown>(MERGE_QUEUE_REORDER, { projectId, taskIds } satisfies ReorderMergeQueueArgs),
    mainChat: (projectID: number) => sender.send<ChatReply>(MAIN_CHAT, { projectID }),
    generalChat: () => sender.send<ChatReply>(GENERAL_CHAT, {}),
    newGeneralChat: () => sender.send<ChatReply>(NEW_GENERAL_CHAT, {}),
    markViewed: (chatID: number) => sender.send<Record<string, never>>('chat.markViewed', { chatID }),
    answerQuestion: (requestID: number, text: string) => sender.send<Record<string, never>>('approval.answerQuestion', { requestID, text }),
    answerPermission: (decision: PermissionDecision, ids: { permissionRequestID?: number; chatRequestID?: number }) =>
      sender.send<Record<string, never>>('approval.answerPermission', { ...ids, decision }),
    resolveApproval: (runID: number, approved: boolean, note?: string, requestID?: number) =>
      sender.send<Record<string, never>>('run.resolveApproval', {
        runID, approved, ...(note ? { note } : {}), ...(requestID !== undefined ? { requestID } : {}),
      }),
    resolveGates: (runID: number, proceed: boolean, requestID?: number) =>
      sender.send<Record<string, never>>('run.resolveGates', { runID, proceed, ...(requestID !== undefined ? { requestID } : {}) }),
    resolveHold: (runId: number, action: ResolveHoldArgs['action']) =>
      sender.send<Record<string, never>>(RESOLVE_HOLD, { runID: runId, action } satisfies ResolveHoldArgs),
    setPlanLimitThreshold: (threshold: number) =>
      sender.send<Record<string, never>>(SET_PLAN_LIMIT_THRESHOLD, { threshold } satisfies SetPlanLimitThresholdArgs),
    merge: (runID: number, method: MergeMethod = 'mergeCommit') => sender.send<Record<string, never>>('run.merge', { runID, method }),
    push: (runID: number) => sender.send<string>('run.push', { runID }),
    diffSummary: (runID: number) => sender.send<DiffInfo>('run.diffSummary', { runID }),
    rerateRepo: (chatID: number) => sender.send<Record<string, never>>(RERATE_REPO, { chatID } satisfies RerateRepoArgs),
    startFixChats: (ratingID: number, fixIDs: string[]) => sender.send<number[]>(START_FIX_CHATS, { ratingID, fixIDs } satisfies StartFixChatsArgs),
    activity: (chatID: number) => sender.send<TaskActivityLineWire[]>(CHAT_ACTIVITY, { chatID } satisfies ChatActivityArgs),
    machineDetail: () => sender.send<MachineDetail>(MACHINE_DETAIL, {}),
    runDiagnostics: () => sender.send<DiagnosticsReport>(MACHINE_RUN_DIAGNOSTICS, {}),
    machineFix: (fixID: MachineFixID) => sender.send<MachineFixResult>(MACHINE_FIX, { fixID } satisfies MachineFixArgs),
    machineReport: () => sender.send<MachineReport>(MACHINE_REPORT, {}),
    repoRating: (ratingID: number) => sender.send<RepoRatingDetail>(REPO_RATING, { ratingID } satisfies RepoRatingArgs),
    originStatus: (projectId: number) => sender.send<OriginStatus>(PROJECT_ORIGIN_STATUS, { projectId } satisfies ProjectArgs),
    pushProject: (projectId: number) => sender.send<ProjectPushResult>(PROJECT_PUSH, { projectId } satisfies ProjectArgs),
    runCriteria: (runId: number) => sender.send<CriterionResult[]>(RUN_CRITERIA, { runId } satisfies RunCriteriaArgs),
    fleetList: () => sender.send<FleetHostStatus[]>(FLEET_LIST, {}),
  }
}

export type Commands = ReturnType<typeof commands>
