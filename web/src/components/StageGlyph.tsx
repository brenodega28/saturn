import type { ChatStage } from '../chats'
import { STAGE_TITLES } from '../chats'

const COLOR: Record<ChatStage, string> = {
  readyToMerge: 'var(--ready)', queuedToMerge: 'var(--ready)', needsYou: 'var(--need)', stuck: 'var(--stuck)', building: 'var(--build)', inReview: 'var(--review)',
  waiting: 'var(--idle)', finished: 'var(--done)', done: 'var(--done)', dropped: 'var(--idle)', idle: 'var(--idle)',
}

function pie(fraction: number): string {
  const angle = fraction * 2 * Math.PI - Math.PI / 2
  return `M8 8V4A4 4 0 ${fraction > 0.5 ? 1 : 0} 1 ${(8 + 4 * Math.cos(angle)).toFixed(2)} ${(8 + 4 * Math.sin(angle)).toFixed(2)}Z`
}

export function StageGlyph({ stage }: { stage: ChatStage }) {
  const color = COLOR[stage]
  const solid = stage === 'stuck' || stage === 'finished' || stage === 'done'
  const dashed = stage === 'idle' || stage === 'waiting' || stage === 'dropped' || stage === 'queuedToMerge' || stage === 'readyToMerge'
  const mark = stage === 'needsYou' || stage === 'stuck' ? 'M8 4.8v3.6M8 11h.01' : solid ? 'M5.3 8.2l1.9 1.9 3.6-3.8' : ''
  return (
    <svg width="16" height="16" viewBox="0 0 16 16" role="img" aria-label={STAGE_TITLES[stage]} className="stage-glyph">
      <circle cx="8" cy="8" r="6.25" fill={solid ? color : 'none'} stroke={color} strokeWidth="1.5" strokeDasharray={dashed ? '2.2 2.2' : undefined} />
      {stage === 'building' && <path d={pie(0.5)} fill={color} />}
      {stage === 'inReview' && <path d={pie(0.75)} fill={color} />}
      {mark && <path d={mark} fill="none" stroke={solid ? 'var(--side)' : color} strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" />}
    </svg>
  )
}
