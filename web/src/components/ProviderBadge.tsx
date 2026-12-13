import type { AgentProvider } from '../protocol'
import { PROVIDER_TITLES } from '../providers'

export function ProviderBadges({ providers }: { providers: AgentProvider[] }) {
  if (providers.length === 0) return null
  return (
    <span className="provider-badges" role="img" aria-label={`Uses ${providers.map((provider) => PROVIDER_TITLES[provider]).join(' and ')}`}>
      {providers.map((provider) => <span key={provider} className={`provider-badge ${provider}`} aria-hidden="true">{PROVIDER_TITLES[provider]}</span>)}
    </span>
  )
}
