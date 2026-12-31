import { type KeyboardEvent, useEffect, useRef, useState } from 'react'
import type { ChatSummary } from '../chats'
import { ownerTitle, visibleProjects } from '../chats'
import type { ChatAttachment, Commands, SlashCommand } from '../commands'
import { CLEAR_COMMAND, slashCommand, slashSuggestions } from '../commands'
import { CLAUDE_FULL_NAMES, displayTitle, effortTitle, modelSupportsEffort, modelTitle } from '../format'
import type { GrillLevel, PlanMode } from '../protocol'
import { newUUID, toBase64 } from '../protocol'
import { type SettingField, isPending, shownValue, usePendingSettings } from '../pendingSettings'
import type { Chat } from '../records'
import { KIND_NAMES, canClear } from '../records'
import { selectFocus, selectFocusOffline, selectLive, selectRecords, useApp } from '../store'
import { Icon, IconButton } from '../ui'

const IMAGE_TYPES = ['image/png', 'image/jpeg', 'image/gif', 'image/webp']

export function Composer({ summary, onComposed }: { summary: ChatSummary | null; onComposed: () => void }) {
  const owner = summary ? ownerTitle(summary) : KIND_NAMES.commander
  const composingProjectID = useApp((state) => state.composingProjectID)
  const projectFilter = useApp((state) => state.projectFilter)
  const firstProjectID = useApp((state) => visibleProjects(selectRecords(state))[0]?.id ?? null)
  const focusOffline = useApp(selectFocusOffline)
  const agyModels = useApp((state) => selectLive(state).agyModels)
  const claudeModelVersions = useApp((state) => selectLive(state).claudeModelVersions)
  const runAction = useApp((state) => state.run)
  const openChat = useApp((state) => state.openChat)
  const showNotice = useApp((state) => state.showNotice)

  const [text, setText] = useState('')
  const [attachments, setAttachments] = useState<ChatAttachment[]>([])
  const [busy, setBusy] = useState(false)
  const [selected, setSelected] = useState(0)
  const fileInput = useRef<HTMLInputElement>(null)
  const textarea = useRef<HTMLTextAreaElement>(null)
  const suggestions = slashSuggestions(text, summary ? canClear(summary.chat) : false)
  const projectID = summary?.project.id ?? composingProjectID ?? projectFilter ?? firstProjectID
  const canSend = (text.trim().length > 0 || attachments.length > 0) && !busy && projectID !== null && !focusOffline

  const send = async () => {
    if (!canSend) return
    setBusy(true)
    const message = text.trim()
    const command = attachments.length === 0 ? slashCommand(message) : undefined
    const ok = await runAction(async (commands) => {
      if (command === CLEAR_COMMAND) {
        await clearChat(commands)
      } else if (command) {
        await rerunOnboarding(commands)
      } else if (summary) {
        await commands.sendChat(summary.chat.id, message, attachments)
      } else {
        const chat = await selectFocus(useApp.getState())!.connection.send<{ id: number }>('chat.create', { projectID, text: message, attachments })
        if (chat?.id) openChat(chat.id)
        onComposed()
      }
      return true
    }, command === CLEAR_COMMAND ? 'Couldn’t clear the chat' : command ? 'Couldn’t restart onboarding' : 'Couldn’t send the message')
    if (ok) {
      setText('')
      setAttachments([])
    }
    setBusy(false)
  }

  const clearChat = async (commands: Commands) => {
    if (!summary) throw new Error('There’s nothing to clear yet.')
    if (!canClear(summary.chat)) throw new Error('/clear works only in a project’s Commander chat or a General chat, not in a task’s Pilot chat.')
    await commands.clearChat(summary.chat.id)
  }

  const rerunOnboarding = async (commands: Commands) => {
    if (summary) {
      if (summary.project.host) throw new Error('Remote projects can’t be onboarded with the Commander.')
      await commands.rerunOnboarding(summary.chat.id)
      return
    }
    const project = selectRecords(useApp.getState()).projects.find((item) => item.id === projectID)
    if (!project || project.host) throw new Error('Remote projects can’t be onboarded with the Commander.')
    const chat = await commands.createEmptyChat(project.id, `Set up ${project.name}`)
    try {
      await commands.rerunOnboarding(chat.id)
    } catch (error) {
      await commands.deleteChat(chat.id).catch(() => undefined)
      throw error
    }
    openChat(chat.id)
    onComposed()
  }

  const pick = (command: SlashCommand) => {
    setText(`${command.title} `)
    setSelected(0)
    textarea.current?.focus()
  }

  const navigate = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    if (suggestions.length === 0) return false
    if (event.key === 'Enter' && slashCommand(text)) return false
    const index = Math.min(selected, suggestions.length - 1)
    if (event.key === 'ArrowDown') setSelected((index + 1) % suggestions.length)
    else if (event.key === 'ArrowUp') setSelected((index - 1 + suggestions.length) % suggestions.length)
    else if (event.key === 'Tab' || (event.key === 'Enter' && !event.shiftKey)) pick(suggestions[index])
    else return false
    event.preventDefault()
    return true
  }

  const attach = async (files: FileList | null) => {
    for (const file of Array.from(files ?? [])) {
      if (!IMAGE_TYPES.includes(file.type) || file.size > 5 * 1024 * 1024) {
        showNotice(`Couldn’t attach ${file.name}: use a PNG, JPEG, GIF or WebP image under 5 MB.`)
        continue
      }
      const data = toBase64(new Uint8Array(await file.arrayBuffer()))
      setAttachments((current) => [...current, { image: { id: newUUID(), mediaType: file.type, fileName: file.name, data } }])
    }
  }

  const chat = summary?.chat
  return (
    <div className="composer">
      <div className="composer-inner">
        {suggestions.length > 0 && <SlashCommandList commands={suggestions} selected={Math.min(selected, suggestions.length - 1)} onPick={pick} />}
        <form className="composer-box" onSubmit={(event) => { event.preventDefault(); void send() }}>
          <IconButton label="Attach an image" icon="attach" onClick={() => fileInput.current?.click()} />
          <input ref={fileInput} type="file" accept={IMAGE_TYPES.join(',')} multiple hidden onChange={(event) => { void attach(event.target.files); event.target.value = '' }} />
          <div style={{ flex: 1, minWidth: 0 }}>
            {attachments.length > 0 && (
              <div className="attachments">
                {attachments.map((attachment) => 'image' in attachment && (
                  <span key={attachment.image.id} className="attachment">
                    <span>{attachment.image.fileName}</span>
                    <button type="button" aria-label={`Remove ${attachment.image.fileName}`} onClick={() => setAttachments((current) => current.filter((item) => item !== attachment))}>
                      <Icon name="close" size={14} />
                    </button>
                  </span>
                ))}
              </div>
            )}
            <label>
              <span className="sr-only">{`Message the ${owner}`}</span>
              <textarea ref={textarea} rows={1} placeholder={`Message the ${owner}`} value={text}
                aria-autocomplete="list" aria-expanded={suggestions.length > 0} aria-controls={suggestions.length > 0 ? 'slash-commands' : undefined}
                onChange={(event) => {
                  setText(event.target.value)
                  setSelected(0)
                  event.target.style.height = 'auto'
                  event.target.style.height = `${Math.min(event.target.scrollHeight, 160)}px`
                }}
                onKeyDown={(event) => {
                  if (navigate(event)) return
                  if (event.key === 'Enter' && !event.shiftKey && !('ontouchstart' in window)) {
                    event.preventDefault()
                    void send()
                  }
                }} />
            </label>
          </div>
          <button type="submit" className="send-button" aria-label="Send" disabled={!canSend}><Icon name="send" stroke={2.2} /></button>
        </form>
        <div className="composer-meta">
          {chat && chat.kind === 'chat' && <PlanPickers chat={chat} />}
          {chat && chat.kind === 'chat' ? <ModelPickers chat={chat} /> : (
            <span>
              {modelTitle(chat?.chatModel, agyModels, claudeModelVersions)}
              {modelSupportsEffort(chat?.chatModel) && <> · {effortTitle(chat?.chatEffort)}</>}
            </span>
          )}
        </div>
      </div>
    </div>
  )
}

const GRILL_OPTIONS: { value: GrillLevel; label: string }[] = [
  { value: 'low', label: 'Grill: Low' }, { value: 'default', label: 'Grill: Default' }, { value: 'high', label: 'Grill: High' },
]
const MODE_OPTIONS: { value: PlanMode; label: string }[] = [{ value: 'spec', label: 'Development: Spec' }, { value: 'vibe', label: 'Development: Vibe' }, { value: 'auto', label: 'Development: Auto' }]

function useSetting(chatID: number, field: SettingField, record: string) {
  const run = useApp((state) => state.run)
  const shown = usePendingSettings((state) => shownValue(state.byChat, chatID, field, record)) as string
  const pending = usePendingSettings((state) => isPending(state.byChat, chatID, field))
  useEffect(() => usePendingSettings.getState().reconcile(chatID, field, record), [chatID, field, record])
  const change = async (value: string, send: (commands: Commands) => Promise<unknown>, failure: string) => {
    const store = usePendingSettings.getState()
    const token = store.begin(chatID, field, value)
    const ok = await run(async (commands) => { await send(commands); return true }, failure)
    if (ok) store.confirm(chatID, field, token)
    else store.fail(chatID, field, token)
  }
  return { shown, pending, change }
}

function PickerSpinner({ pending }: { pending: boolean }) {
  return pending ? <span className="spinner picker-spinner" role="status" aria-label="Saving" /> : null
}

function PlanPickers({ chat }: { chat: Chat }) {
  const grill = useSetting(chat.id, 'grillLevel', chat.grillLevel ?? 'default')
  const mode = useSetting(chat.id, 'planMode', chat.planMode ?? 'spec')
  const failure = 'Couldn’t change the plan options'
  return (
    <>
      <span className="picker-wrap">
        <select className="plan-picker" aria-label="Grill level" value={grill.shown}
          onChange={(event) => { const grillLevel = event.target.value as GrillLevel; void grill.change(grillLevel, (commands) => commands.setPlanOptions({ chatID: chat.id, planMode: null, grillLevel }), failure) }}>
          {GRILL_OPTIONS.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}
        </select>
        <PickerSpinner pending={grill.pending} />
      </span>
      <span className="picker-wrap">
        <select className="plan-picker" aria-label="Development mode" value={mode.shown}
          onChange={(event) => { const planMode = event.target.value as PlanMode; void mode.change(planMode, (commands) => commands.setPlanOptions({ chatID: chat.id, planMode, grillLevel: null }), failure) }}>
          {MODE_OPTIONS.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}
        </select>
        <PickerSpinner pending={mode.pending} />
      </span>
    </>
  )
}

const CLAUDE_MODELS = ['opus', 'sonnet', 'haiku', 'fable']
const EFFORTS = ['low', 'medium', 'high']

function ModelPickers({ chat }: { chat: Chat }) {
  const agyModels = useApp((state) => selectLive(state).agyModels)
  const versions = useApp((state) => selectLive(state).claudeModelVersions)
  const model = useSetting(chat.id, 'model', chat.chatModel ?? 'opus')
  const effort = useSetting(chat.id, 'effort', chat.chatEffort ?? 'medium')
  const options = [
    ...CLAUDE_MODELS.map((id) => ({ id, title: modelTitle(id, undefined, versions) })),
    ...CLAUDE_FULL_NAMES.map((id) => ({ id, title: `${displayTitle(id)} · Pinned` })),
    ...(agyModels ?? []).map(({ id, title }) => ({ id, title })),
  ]
  if (!options.some((option) => option.id === model.shown)) options.push({ id: model.shown, title: modelTitle(model.shown, agyModels, versions) })
  return (
    <>
      <span className="picker-wrap">
        <select className="plan-picker" aria-label="Model" value={model.shown}
          onChange={(event) => { const value = event.target.value; void model.change(value, (commands) => commands.setModel({ chatID: chat.id, model: value, effort: effort.shown }), 'Couldn’t change the model') }}>
          {options.map((option) => <option key={option.id} value={option.id}>{option.title}</option>)}
        </select>
        <PickerSpinner pending={model.pending} />
      </span>
      {modelSupportsEffort(model.shown) && (
        <span className="picker-wrap">
          <select className="plan-picker" aria-label="Effort" value={effort.shown}
            onChange={(event) => { const value = event.target.value; void effort.change(value, (commands) => commands.setModel({ chatID: chat.id, model: model.shown, effort: value }), 'Couldn’t change the effort') }}>
            {EFFORTS.map((value) => <option key={value} value={value}>{effortTitle(value)}</option>)}
          </select>
          <PickerSpinner pending={effort.pending} />
        </span>
      )}
    </>
  )
}

function SlashCommandList({ commands, selected, onPick }: { commands: SlashCommand[]; selected: number; onPick: (command: SlashCommand) => void }) {
  return (
    <div className="slash-commands" id="slash-commands" role="listbox" aria-label="Commands">
      <div className="slash-title">Commands</div>
      {commands.map((command, index) => (
        <button key={command.id} type="button" role="option" aria-selected={index === selected}
          className={index === selected ? 'slash-command selected' : 'slash-command'}
          onMouseDown={(event) => event.preventDefault()} onClick={() => onPick(command)}>
          <span className="mono">{command.title}</span>
          <span className="slash-description">{command.description}</span>
        </button>
      ))}
    </div>
  )
}
