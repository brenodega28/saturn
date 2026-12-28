import type { ChatSummary } from '../chats'
import { waitingLabel } from '../chats'

export function WaitingBadge({ summary }: { summary: Pick<ChatSummary, 'stage' | 'waitingOn'> }) {
  if (summary.stage !== 'waiting') return null
  return <span className="waiting-badge pill bg-idle tone-idle">{waitingLabel(summary.waitingOn)}</span>
}
