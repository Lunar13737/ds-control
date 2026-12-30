// TASTE-307: the register of content colours (design.md §3.10 第 4 条「自带色要登记」).
// Some colours are the content itself, not the interface: the player's light bar, the apps' icons, the gem dice, the
// strokes drawn in the air. They keep their own colour and material, but only if they are listed here, each with why it
// is content. The style rules (style.ts) let a colour literal through only in a file this register names, so there is
// one mechanism: `exempt.color` is built from this list, plus the few literals that are not colours at all.
// Everything around these things — the floor, lines, hints, the state of a part — still follows the theme.
// An own colour never stands for an interface state (selected, conflict, focus): those are 光 and 警.

export interface OwnColor {
  id: string
  /** What the colour belongs to, as a reviewer would name it. */
  what: string
  /** Why it is content and not interface: what would be wrong if it followed the theme. */
  why: string
  /** Files allowed to hold its colour literals (repo paths). Empty when the colour never appears as a literal. */
  files: string[]
  /** R3-01: where it shows on the page (CSS selectors), so the stray-colour scan (rules/checks) lets it through. */
  selectors?: string[]
}

export const ownColors: OwnColor[] = [
  {
    id: 'xboxHousing',
    what: 'Xbox Series housing, grips and key legends',
    why: 'These are physical moulding and ABXY ink colours matched to the real pad. Pressed indicators still use the theme accent.',
    files: ['ui/src/blocks/xbox-scene.css'],
    selectors: ['.b-xbox-scene', '.b-xbox-scene *'],
  },
  {
    id: 'pickMarks',
    what: 'Agent 替人点屏幕的标记',
    why: '点、圈的白边和暗边、顶上说明的黑底白字、「想要介入」的琥珀点都画在别人的程序上面，底下是什么颜色不知道，要在哪种底上都看得清；和 Mac 上的浮层同一套，换主题也不变',
    files: ['ui/src/pick/pick.css'],
  },
  {
    id: 'realLights',
    what: '「真实」滤镜的四盏灯',
    why: '维护人定「真实」就是换装前那套画法：模型自带的贴图和那四盏灯（暖白主光、冷白补光、底部蓝色轮廓光、环境光）原样照着；灯色是这种画法本身，换主题不变。只照模型自带的材质，主题材质不受光',
    files: ['ui/src/filter/passes/real.ts'],
  },
  {
    id: 'guideLamp',
    what: '新手引导里示范配对和关机时，模型灯条的蓝光和灭掉的样子',
    why: '手柄等着配对时灯条就是这种蓝光在闪，和主题无关；用户要拿它和手里那只对着看，换了颜色就对不上',
    files: ['ui/src/guide/Guide.tsx'],
  },
  {
    id: 'lightBar',
    what: '灯条颜色',
    why: '玩家给手柄的灯选的颜色，要原样发给手柄；立体手柄的灯条（DualSenseScene 的 lightBarColor）和预览色块都画这个颜色，画的就是「灯会亮成什么样」',
    files: ['ui/src/lights/LightSettings.tsx'],
    selectors: ['.light-dot', '.light-swatch-big', '.light-swatch-big > div', '.light-led'],
  },
  {
    id: 'lightPresets',
    what: '灯光预设色',
    why: '灯条色板里的现成颜色和「灯灭」的黑，都是要发给手柄的值，不是界面颜色；换主题时手柄上的灯不变',
    files: ['ui/src/lights/palette.ts'],
  },
  {
    id: 'shell',
    what: '手柄外壳颜色',
    why: '玩家挑的外壳配色（经典白、星光蓝……）和出厂的白壳，是在立体里照原样画出来的那只手柄',
    files: ['ui/src/components/ScenePalette.tsx', 'ui/src/hooks/useDSControl.ts'],
    selectors: ['.scene-current-colour > i'],
  },
  {
    id: 'appIcons',
    what: 'App 图标',
    why: '装备栏、轮盘和方案列表上的图标是 App 自己的图片，颜色是 App 的标识；照原样显示，不染色、不加滤镜',
    files: [],
    selectors: ['.profile-app-icon'],
  },
  {
    id: 'gems',
    what: '宝石骰子和盒子的材质',
    why: '红宝石、蓝宝石……每种宝石的颜色和材质就是这颗骰子是什么；玻璃、金属、木、橡胶的盒子同理（木盒在哪个主题下都是棕的）。盒子上的线光、强调色、光束仍然跟主题（TASTE-306，REFIT）',
    files: ['ui/src/lab/dice/materials.ts'],
  },
  {
    id: 'strokes',
    what: '笔迹和墨色',
    why: '空中作画画出来的笔迹是玩家的作品，墨色从色板（积木的 palette）挑；颜色类设置项的色板和默认值同理，都是玩家要存的值',
    files: ['ui/src/blocks/fields.tsx'],
    selectors: ['.b-swatches > [role="radio"]', '.b-colorpad-swatches > i'],
  },
  {
    id: 'savedColors',
    what: '颜色类设置的默认值',
    why: '设置里「选一个颜色」的出厂值（网页扩展的高亮色、颜色行的白），是写进配置的数据，不是界面状态',
    files: ['ui/src/settings/SettingRows.tsx', 'ui/src/web/WebExtensionCard.tsx'],
    selectors: ['.b-color-chip'],
  },
  {
    id: 'themeSwatches',
    what: '衣架上的主题色样',
    why: '它们画的是另一套主题（正在看的、衣架上的每一套）自己的颜色，是在挑的东西本身；跟着窗口的主题变就看不出那一套是什么样（R3-08）',
    files: [],
    selectors: ['.b-rack-swatch', '.b-rack-swatch *'],
  },
  {
    id: 'controllerPlastics',
    what: '立体手柄的出厂塑料色',
    why: '外壳两种白、触控板、十字键、四个按键的灰和按键符号的墨色，是真手柄的塑料本来的颜色，给模型自带的材质上色。' +
      '主题下舞台材质（core/stageMaterials）整个换掉它们（TASTE-303），状态色仍是 光 和 警；controllerMaterials.ts 现在只有它的测试在用，删不删等维护人',
    files: ['ui/src/core/controllerMaterials.ts', 'ui/src/core/dualsenseParts.ts'],
  },
  {
    id: 'droplets',
    what: '轮盘水滴的颜色和描边',
    why: '水滴颜色是玩家在轮盘设置里挑的、存进配置的值（色板之外多一个深色）；水滴压在别的 App 的窗口上，' +
      '那圈 16% 的黑描边是把近白的水滴和背后的白窗口分开，背后是别人的窗口，不是我们的主题',
    files: ['ui/src/wheel/Droplets.tsx', 'ui/src/wheel/WheelView.tsx'],
  },
]

/** Colour literals that are not a colour anyone sees, with the reason. Not content, so not in the register. */
export const notColors: Record<string, string> = {
  'ui/src/core/stage.ts': 'setClearColor(0x000000, 0)：透明清屏，alpha 为 0，画布底下就是斜板',
}

/** The exemption text for each registered file: what and why, so a failing rule points back at the register. */
export const ownColorExempt = (): Record<string, string> => Object.fromEntries(
  ownColors.flatMap(entry => entry.files.map(file => [file, `自带色·${entry.what}（ui/src/rules/ownColors.ts）：${entry.why}`] as const)))
