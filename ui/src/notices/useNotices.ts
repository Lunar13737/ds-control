import { useXbox } from '../core/controllerFamily'
import { useEffect, useMemo, useRef } from 'react'
import type { DSControlModel } from '../hooks/useDSControl'
import { usePadCue } from '../pad/PadLayer'
import { useConfigStatus } from '../reset/useConfigStatus'
import { collectNotices, noticeCount, type NoticeItem } from './notices'

/** The notice center's items and count for the model as it is now. A new item that wants something done gets a cue. */
export function useNotices(model: DSControlModel): { items: NoticeItem[]; count: number } {
  const xbox = useXbox()
  const status = useConfigStatus(!!model.active)
  const external = status?.lastExternalChange
  const result = model.refreshResult
  const items = useMemo(() => collectNotices({
    snapshot: model.snapshot, error: model.error, stale: model.stale, fields: model.fields, diagnostics: model.envelope?.diagnostics,
    refresh: result ? { connectionError: result.connection.error?.message ?? null, cleanupPending: result.cleanupPending } : null,
    rejectedChange: !!external && !external.accepted, historyError: status?.historyError ?? null,
  }), [xbox, model.snapshot, model.error, model.stale, model.fields, model.envelope?.diagnostics, result, external, status?.historyError])
  const count = noticeCount(items)
  // Every new feedback has a voice-coil cue: the count going up sounds like being stopped (a wall); going down, nothing.
  const cue = usePadCue(), was = useRef(count)
  useEffect(() => { if (count > was.current) cue('wall'); was.current = count }, [count, cue])
  return { items, count }
}
