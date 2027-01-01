# 哪些动作会出声

这张表由 `ui/src/rules/motions.json` 生成，`ui/src/rules/motions.test.ts` 检查两边一致；对不上时，测试会打印新的表。

| 在哪 | 事件 | 谁出声 | 音圈提示 |
|---|---|---|---|
| `blocks/xbox-scene.css` `.b-xbox-scene .xbox-key` | Xbox 按键按下和松开 | 例外 | — 反映实时输入。Xbox 不支持音圈，不能用 Sony 输出。 |
| `blocks/xbox-scene.css` `.b-xbox-scene .xbox-motion` | Xbox 摇杆和扳机位移 | 例外 | — 反映实时输入。Xbox 不支持音圈，不能用 Sony 输出。 |
| `components/controller-figure.css` `.controller-figure-drawing` | 方案页：没改过键的方案，手柄淡下去 | 伴随 | select（换方案时焦点移动） |
| `blocks/blocks.css` `.b-opt-meter::before` | 选项行的量条随值变 | 引擎 | detent |
| `blocks/blocks.css` `.b-confirm-dot` | 物理确认：摇杆到位，点亮 | 原生 | confirm-hold-1…3 |
| `blocks/blocks.css` `.b-confirm-progress > span` | 物理确认：保持的进度 | 原生 | confirm-hold-1…3 |
| `blocks/blocks.css` `.b-confirm-countdown-track > span` | 物理确认：倒计时 | 积木 | detent |
| `blocks/blocks.css` `[data-pad-focus]` | 焦点移动 | 引擎 | select |
| `blocks/blocks.css` `.b-tally-track > i` | 掷骰子：落定后计数柱长高 | 伴随 | lab-dice 落地（实验室自己的音圈） |
| `blocks/wheel.css` `.b-wheel-strip[data-glide]` | 时间滚轮：下一个数落进选中带 | 积木 | ratchet |
| `blocks/drawer.css` `.b-drawer-panel` | 抽屉打开 | 积木 | drawer-in |
| `blocks/drawer.css` `.b-drawer[data-closing] .b-drawer-panel` | 抽屉关上 | 积木 | drawer-out |
| `blocks/popover.css` `.b-popover-panel` | 浮层（手柄外观的横片）升起来 | 积木 | drawer-in |
| `blocks/popover.css` `.b-popover-head > svg` | 浮层开关时题头的箭头翻转 | 伴随 | drawer-in / drawer-out（浮层自己的） |
| `blocks/blocks.css` `.b-swatch-dot, .b-swatch-custom .b-color-chip` | 色块的选中圈和焦点圈 | 引擎 | select |
| `blocks/moment.css` `.b-moment[open]` | 时刻出现 | 积木 | moment |
| `blocks/stage.css` `.b-full[open]` | 全屏打开 | 积木 | moment |
| `blocks/tabs.css` `.b-tabbar-tabs > button, .b-sectionbar-tabs > button` | 翻页、换小分页：字色 | 引擎 | page / section |
| `blocks/tabs.css` `.b-tab-plate` | 翻页、换小分页：底板滑过去 | 引擎 | page / section |
| `components/binding-cards.css` `.scene-card-chevron` | 键位卡片展开（焦点到卡上） | 伴随 | select |
| `components/binding-cards.css` `.scene-card[data-focus='edited']` | 按手柄上的键跳到它的卡片，闪一下 | 伴随 | select |
| `components/topbar.css` `.battery-chip[data-tone="critical"] :is(.battery-level, .battery-shell)` | 手柄电量 ≤ 10%：电池呼吸 | 原生 | 电量提醒（batteryCritical：音圈提示加语音） |
| `components/topbar.css` `.battery-chip[data-tone="charging"] .battery-level` | 充电中：电量条循环涨 | 例外 | — 持续的状态（充电中），不是一次事件；逐帧震会成噪音。开始充电没有自己的提示，不新加。 |
| `preview/padui/live.css` `.pad-ring` | 开发预览：焦点框跟随 | 例外 | — 只在开发预览里，App 里没有。 |
| `preview/padui/surfaces.css` `.vk-caret` | 开发预览：虚拟键盘光标闪 | 例外 | — 只在开发预览里，App 里没有。 |
| `preview/taste3d/style.css` `body` | 开发预览：换底色 | 例外 | — 只在开发预览里，App 里没有。 |
| `shell/shell.css` `.ds-app.ds-shell .tb-brand` | 窗口变窄，顶栏名字淡出 | 例外 | — 持续的状态（窗口变窄），不是一次事件；逐帧震会成噪音。 |
| `styles.css` `.scene-loading-silhouette` | 手柄模型加载中的轮廓 | 例外 | — 持续的状态（模型加载中），不是一次事件；逐帧震会成噪音。加载完成没有自己的提示，不新加。 |
| `pick/pick.css` `.pick-glow` | Agent 替人点屏幕：做一步时屏幕边的光亮一点，做完暗回去 | 原生 | agent-pick 的提示（AgentPickCue） |
| `pick/pick.css` `.pick-strip-clip` | Agent 替人点屏幕：左下角的步骤卡片长高或变矮 | 例外 | — 不是用户做的事：卡片跟着 Agent 的步骤变高；每一步已有自己的音圈提示（AgentPickCue）。 |
| `guide/guide.css` `.guide-say > span` | 新手引导：AIDA 一个字一个字地说出预先写好的话 | 伴随 | page-tutorial-tick（每一步开始时一下，字不逐个响） |
| `guide/guide.css` `.guide-body[data-open]` | 新手引导打开：手柄从右上角飞进来，同时翻一个跟头 | 伴随 | page-tutorial-tick |
| `aida/aida.css` `.aida-fold` | Agent 开始动电脑：AIDA 的对话框变成左下角的长条 | 例外 | — 不是用户做的事：Agent 开始或停止动电脑时，窗口自己让位和回来；Agent 的每一步已有自己的音圈提示。 |
| `aida/aida.css` `.aida-fold[data-fold="out"]` | Agent 动完电脑：长条变回 AIDA 的对话框 | 例外 | — 不是用户做的事：Agent 开始或停止动电脑时，窗口自己让位和回来；Agent 的每一步已有自己的音圈提示。 |
| `aida/aida.css` `.aida-shell` | AIDA 关闭：对话框先收进手柄里；叫出时再从那里展开 | 原生 | aida-close / aida-open |
| `keyboard/keyboard.css` `.floating-keyboard .mac-keycap` | 虚拟键盘：焦点到一个键放大、按下的键一沉 | 原生 | keyboard-move / keyboard-click |
| `wheel/wheel-view.css` `.wheel-ring-arc` | 装备栏：光弧转到选中的格 | 引擎 | select |
| `wheel/wheel-view.css` `.wheel-slot` | 装备栏：选中的格放大 | 引擎 | select |
| `styles.css` `.ui-button` | 按钮得到焦点时变色 | 引擎 | select |
| `blocks/controls.css` `.ui-switch` | 开关拨动：底色 | 引擎 | activate |
| `blocks/controls.css` `.ui-switch-thumb` | 开关拨动：圆钮滑过去 | 引擎 | activate |
| `styles.css` `.ui-tooltip-content` | 鼠标悬停的浮动说明 | 例外 | — App 里没有用到（只有开发预览挂了 TooltipProvider）；样式可以删，styles.css 这次不动。 |
| `styles.css` `.pad-page[data-enter]` | 进入下一层（选项进层） | 积木 | open |
| `styles.css` `.pad-page[data-enter="back"]` | 退回上一层 | 积木 | close |
| `styles.css` `.pad-more-head svg` | 「更多」展开、收起：箭头转 | 引擎 | activate |
| `wheel/droplets.css` `.droplet-label span` | 装备栏：选中的格子出名字 | 原生 | wheel-pick |
| `blocks/Slab.tsx` | 斜板变形到新页的形状 | 伴随 | page / section |
| `blocks/edgeRoom.tsx` | 清单里选中或有焦点的那一条跟着行和板边 | 例外 | — 不自己动，只是贴着那一行和板边；焦点移动、板动时各有各的提示。 |
| `blocks/popover.tsx` | 点浮层外面关上，下一帧把焦点放回题头 | 例外 | — 不是动画：只等浏览器处理完这一次按下；关上有 drawer-out。 |
| `blocks/keyLabels.tsx` | 按键标注跟着目标走 | 例外 | — 不自己动，只是贴着别的东西；那个东西动时有它的提示。 |
| `blocks/soundStrip.tsx` | 录音中的电平条和秒数刻度往左滚 | 例外 | — 跟着录音走，不是一次事件；录音开始、结束、意外停各有音圈（memo-recording-on / off、recording-lost）。 |
| `aida/Companion.tsx` | AIDA 的手柄：叫出时翻一个跟头，关闭时翻两周半、头朝下跃出屏幕；听人说话时侧过来，跟着声音点；发出去点头，答完跳两下，没答成摇头；思考、输出、动电脑时各有一直做着的动作 | 原生 | aida-open / aida-close / aida-dive / aida-sent / aida-answered / aida-failed |
| `core/stage.ts` | 立体舞台的渲染循环（手柄模型、实验室） | 伴随 | 跟随手柄姿态：动的是手柄本身；实验室各有 lab-* 音圈 |
| `triggers/TriggerGraph.tsx` | 扳机曲线：实时位置、拖点 | 积木 | trigger pick / point / nudge / edge / drop |
| `pick/main.ts` | Agent 的标记画出来以后告诉 App | 例外 | — 不是动画：只等画面真的显示出来，App 才往下动手。 |
| `wheel/Droplets.tsx` | 装备栏格子弹出、收回 | 原生 | wheel-open / wheel-pick / wheel-cancel |
| `pad/PadLayer.tsx` | 改值时两边的 ‹ › 跟着控件 | 伴随 | open（拿起）/ close（放下） |
| `pad/engine.ts` | 焦点落位、滚到可见处 | 引擎 | select |
| `components/RemindersPanel.tsx` | 从工坊回来，滚到新语音那一行 | 例外 | — 一次到位，不是动画：只等面板量好高度那两帧；带回时已有 workshop-saved，返回时已有 activate。 |
| `pad/RowOptions.tsx` | 选项键菜单：焦点进第一项 | 引擎 | open |
| `theme/degrade.ts` | 量帧率，决定要不要降级 | 例外 | — 不画东西，只是计时。 |
| `lights/LightBench.tsx` | 灯效预览的色块呼吸 | 例外 | — 持续的状态（灯效预览），不是一次事件；逐帧震会成噪音。 |
| `lab/experiments/airDraw.tsx` | 空中作画的笔迹 | 原生 | lab-*（R2 手感和笔的音圈） |
| `lab/experiments/dice.tsx` | 掷骰子的物理 | 原生 | lab-*（碰撞的音圈） |
| `workshop/parts/Timeline.tsx` | 时间轴：下一帧把焦点还回去 | 例外 | — 不动，只等一帧。 |
| `blocks/confirm.tsx` | 物理确认：卡片滚到可见处 | 原生 | confirm-start |
| `components/BindingCards.tsx` | 跳到一张卡片：滚到可见处 | 伴随 | select |
