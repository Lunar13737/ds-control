// CFG-LIGHT · Workshop tool: 灯光 — 一个灯光状态的工作台（颜色、效果、周期、亮度、玩家灯），手柄上实时预览，存回状态表。
// 编辑器在 `ui/src/lights/`；这个文件只是入口。用在哪（优先级、外部脚本、每个 App 的颜色）在设置 › 手柄 › 灯条。
import { noSlab } from '../../blocks'
import type { WorkshopTool } from '../registry'
import { LightBench } from '../../lights/LightBench'
import '../../lights/lights.css'
import { t } from '../../i18n'

export const tool: WorkshopTool = {
  id: 'light', label: t('workshop.tool.light.name'), order: 40, slab: noSlab, dualSenseOnly: true,
  render: ({ model, client, intent, emit, done, changed }) => <LightBench model={model} client={client} intent={intent} emit={emit} done={done} changed={changed} />,
}
