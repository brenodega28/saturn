import { Icon } from '../ui'

export function NeedsYouToggle({ count, on, onToggle }: { count: number; on: boolean; onToggle: () => void }) {
  return (
    <button type="button" className="needs-toggle" aria-pressed={on} aria-label={`Needs you, ${count} waiting`} title="Only what needs you" onClick={onToggle}>
      <Icon name="alert" size={16} stroke={2} />
      <span>{count}</span>
    </button>
  )
}
