// CFG-TRIGGER · Workshop tool: 扳机 — 一个扳机效果的工作台（两只扳机都能感受），存进效果库。编辑器在 `ui/src/triggers/`
// （从 VoiceCoil 实验室搬来）；这个文件只是入口。
import { noSlab } from '../../blocks'
import type { WorkshopTool } from '../registry'
import { Triggers } from '../../triggers/Triggers'
import '../../triggers/triggers.css'
import { t } from '../../i18n'

export const tool: WorkshopTool = {
  id: 'trigger', label: t('workshop.tool.trigger.name'), order: 30, slab: noSlab, dualSenseOnly: true,
  render: ({ model, client, emit, changed }) => <Triggers model={model} client={client} emit={emit} changed={changed} />,
}
