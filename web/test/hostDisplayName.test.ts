import { describe, expect, it } from 'vitest'
import { projectSubtitle } from '../src/fleet'
import { hostDisplayName, hostTitle } from '../src/format'

describe('hostDisplayName', () => {
  it('drops the user from user@host', () => {
    expect(hostDisplayName('bgomes@macserver.local')).toBe('macserver.local')
  })

  it('drops ssh:// and the user but keeps the port', () => {
    expect(hostDisplayName('ssh://bgomes@host.local:2222')).toBe('host.local:2222')
    expect(hostDisplayName('ssh://me@10.0.0.4:22')).toBe('10.0.0.4:22')
  })

  it('leaves a bare alias alone', () => {
    expect(hostDisplayName('macserver')).toBe('macserver')
    expect(hostDisplayName('  macserver ')).toBe('macserver')
  })

  it('feeds the host title and fleet subtitle', () => {
    expect(hostTitle('bgomes@macserver.local')).toBe('SSH · macserver.local')
    expect(hostTitle(null)).toBe('This Mac')
    const project = { host: 'bgomes@macserver.local' } as never
    expect(projectSubtitle({ primary: true, machine: 'x', offline: false, project })).toBe('SSH · macserver.local')
  })
})
