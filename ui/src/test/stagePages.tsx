// ST-15 · 已迁移页面的共享回归。每一页跑同一套：读屏名称、当前状态、
// 手柄 ↓ 走遍每一站且每一下恰好一个提示、键帽切换（手柄 / 交换确认 / 键盘）、兼容键往返、○ 一层一层回到页签、进去再回来、
// 翻页后没有残留。新迁移的页加一行 `stagePages` 即可（漏加时 rules/walk.test.tsx 会失败）；
// 单跑一页：`npx vitest run src/test/stagePages -t 装备栏`。`part` 把页分给 stagePages.1–5.test.tsx，只为并行跑（vitest 按文件分工）。
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest'
import { DiceWorld } from '../lab/dice/physics'
import { backHome, compatKeyProblems, cueProblems, enterAndBack, keycapProblems, leftovers, mountApp, stageFixture, stateProblems, unnamed, unreached, walkDown } from './padRig'

export interface StagePage {
  /** Which file runs it: 1–4, balanced by time. */
  part: 1 | 2 | 3 | 4 | 5
  page: string
  section?: string
  /** A stop that opens something (a drawer, a popover, a detail) to go into and come back from; none: the page has no such stop in the fixture. */
  enter?: (name: string) => boolean
}
/** ST-16 · 七页及各小分页共用同一套输入回归。 */
export const stagePages: StagePage[] = [
  { part: 3, page: '装备栏', enter: name => name.startsWith('上：') },
  { part: 4, page: '键位', enter: name => name.startsWith('圆键') },
  { part: 4, page: '随手记', enter: name => name === '喝水' },
  { part: 4, page: '提醒' },
  { part: 4, page: '键位', section: '组合键' },
  { part: 4, page: '键位', section: '宏' },
  { part: 4, page: '键位', section: '方案' },
  { part: 4, page: '实验室', section: '空中作画' },
  { part: 4, page: '实验室', section: '掷骰子' },
  { part: 4, page: '实验室', section: '物理确认' },
  { part: 4, page: '设置', section: '手柄' },
  { part: 4, page: '设置', section: '光标与按键' },
  { part: 4, page: '设置', section: 'Agent' },
  { part: 4, page: '设置', section: '多机切换' },
  { part: 4, page: '设置', section: '通用' },
  { part: 1, page: '工坊', section: '主题', enter: name => name === '分享' },
  { part: 3, page: '工坊', section: '语音剪辑', enter: name => name === '定位步长' },
  { part: 2, page: '工坊', section: '音圈', enter: name => name === '打开提示' },
  { part: 3, page: '工坊', section: '扳机', enter: name => name.startsWith('效果库') },
  { part: 2, page: '工坊', section: '灯光', enter: name => name === '状态' },
  { part: 5, page: '工坊', section: '滤镜' },
]

export function runStagePages(part: StagePage['part']) {
  const realHeight = window.innerHeight
  beforeAll(() => { Object.defineProperty(window, 'innerHeight', { configurable: true, value: 100_000 }) })
  afterAll(() => { vi.restoreAllMocks(); Object.defineProperty(window, 'innerHeight', { configurable: true, value: realHeight }) })

  describe('ST-15 共享回归：已迁移的页', () => {
    for (const { page, section, enter } of stagePages.filter(page => page.part === part)) it(`${page}${section ? ` › ${section}` : ''}`, async () => {
      // The dice are thrown as the page opens, by chance and by the clock: here they lie at once, so their history is always a station.
      if (section === '掷骰子') {
        vi.spyOn(DiceWorld.prototype, 'advance').mockImplementation(function (this: DiceWorld) { this.settled = true })
        vi.spyOn(DiceWorld.prototype, 'results').mockReturnValue([4])
      }
      const rig = await mountApp(stageFixture())
      await rig.open(page, section)
      rig.mode()
      if (section === '掷骰子') await vi.waitFor(() => expect(document.querySelector('textarea[readonly]'), 'the first throw is in the history').not.toBeNull())

      expect(unnamed(), '读屏名称：每一站都要有名字（aria-label、文字或 label）').toEqual([])
      expect(stateProblems(), '当前状态：翻页条恰好一个选中，aria 状态值合法，一块清单最多一行 aria-current').toEqual([])

      const { seen, steps } = await walkDown(rig)
      expect(unreached(seen), '手柄 ↓ 走不到这些站').toEqual([])
      expect(steps.flatMap(step => { const wrong = cueProblems(step.cues); return wrong ? [`${step.at}: ${wrong}`] : [] }), '每一下 ↓ 一个提示（input-spec §4）').toEqual([])
      expect(leftovers(), '走完以后焦点标记只在现在这一站').toEqual([])

      // Agent 末站是禁用的「手柄动态检测」，只有返回提示。
      expect(await keycapProblems(rig, section === 'Agent'), '键帽跟着输入方式和交换确认换').toEqual([])
      expect(await compatKeyProblems(rig), '兼容键：Q E [ ] 和 L1 R1 L2 R2 翻过去再翻回来').toEqual([])

      const home = await backHome(rig)
      expect(home.problems, `○ 一层一层回到页签（${home.path.join(' → ')}）`).toEqual([])

      if (enter) {
        await rig.open(page, section)
        const round = await enterAndBack(rig, enter)
        expect(round.problems, `进去（${round.entered}）再回来`).toEqual([])
      }

      await rig.pad('nextTab')
      expect(leftovers(), '翻页以后旧页上没有焦点标记、拿起或正在改').toEqual([])
      rig.client.dispose()
    }, process.platform === 'win32' ? 120_000 : 60_000)   // a whole page; the Windows laptop runs it several times slower under the suite
  })
}
