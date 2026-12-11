import type { DiagnosticsReport, MachineApp, MachineDetail } from '../src/protocol'

export function demoHistory(now?: number): MachineDetail['history']
export function demoReport(finished: number, startedAt?: string): DiagnosticsReport
export function demoDetail(overrides?: Partial<MachineDetail>): MachineDetail
export const DEMO_TOP_APPS: MachineApp[]
export const DEMO_REPORT_TEXT: string
export const DEMO_CHECK_COUNT: number
