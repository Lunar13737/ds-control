// TASTE-104: the translation rule of design.md §3.8 / docs/ui-rules.md §译名 as a check. Product, system and key names
// stay in the original; every other Latin word in interface text is Chinese. `words.test.ts` runs it over the source
// dictionary and fails on any word left (RULES-DEBT emptied and removed the pending list).

/** Keys that are not interface text, by prefix, with the reason. */
export const notInterface: Record<string, string> = {
  'cli.': 'dsctl 的命令行输出：命令名、参数名照原文（design.md §3.8「不算命令行」）',
  'attribution.': '素材的署名和许可：作者名、许可证名照原文',
  // RULES-DEBT: format strings handed to DateFormatter / String(format:). Their letters are format codes, not words.
  'app.appBridge.memoTitleDate.name': 'DateFormatter 的格式串（yyyy、HH、mm 是格式符），中文部分照常是中文',
  'app.memo.stamp.name': 'DateFormatter 的格式串（HH、mm 是格式符）',
  'app.hidStats.summary.status': 'String(format:) 的格式串（%d、%.2f 是格式符），只在 --hid-stats-once 的终端输出里',
}
export const isInterface = (key: string) => !Object.keys(notInterface).some(prefix => key.startsWith(prefix))

/** Words that stay as they are, case as written. Each group says why. */
export const keep: Record<string, string[]> = {
  产品名: ['Xbox', 'DS', 'Control', 'Wireless', 'Controller', 'DualSense', 'PS5', 'ChatGPT', 'usbip-win2', 'DSV', 'dsctl', 'ds-pad', 'gh', 'glab', 'PlayStation', 'Sony', 'Chrome', 'Edge', 'Safari', 'Finder', 'Steam', 'GitHub', 'GitLab',
    'Google', 'Claude', 'Code', 'Codex', 'ZCode', 'DeepSeek', 'Harness', 'Coding', 'Plan', 'Copilot', 'Cursor', 'Gemini', 'OpenCode', 'Electron', 'Store', 'Fable', 'Opus', 'Sonnet', 'Haiku', 'Markdown', 'WebGL'],
  系统名: ['App', 'Mac', 'macOS', 'Windows', 'USB', 'HID', 'Bundle', 'ID', 'IP', 'IPv4', 'AI', 'CLI', 'JIS', 'Unicode', 'UTF-8', 'ASCII'],
  // REFIT (maintainer, 2026-12-04): Create and Options are the names printed for those keys; 「创建键」「选项键」 read worse
  // than the names, and the key's icon stands beside them wherever there is room.
  // R3-16 (maintainer, 2026-12-05): Agent is not translated; 「智能体」 read worse. Capitalised, a space before and after
  // when it sits between Chinese characters, as App and Mac do.
  // Free Diving (maintainer, 2026-12-23): AIDA's status while its Agent works the computer through dsctl.
  专名: ['Agent', 'AIDA', 'Free', 'Diving'],
  按键名: ['Share', 'View', 'Menu', 'LB', 'RB', 'LT', 'RT', 'LS', 'RS', 'L1', 'L2', 'L3', 'R1', 'R2', 'R3', 'PS', 'Create', 'Options', 'Esc', 'Shift', 'Command', 'Option', 'Ctrl', 'Cmd', 'Tab', 'Enter', 'Return', 'Clear', 'Fn', 'Space', 'Delete', 'Alt', 'Num', 'Lock'],
  // TASTE-703: a language's own name, as the language picker shows it (设置 › 通用 › 语言).
  语言名: ['English'],
  单位和格式: ['ms', 'Hz', 'dB', 'dBFS', 'KB', 'KiB', 'MB', 'MiB', 'px', 'mm', 'JSON', 'ZIP', 'zip', 'PNG', 'SVG', 'AHAP', 'PCM', 'wav', 'm4a'],
}
const kept = new Set(Object.values(keep).flat())

/** The translation table of design.md §3.8: what a word becomes. A word not here is translated case by case. */
export const translations: Record<string, string> = {
  Profile: '方案', profile: '方案', Global: '全局', global: '全局',
  Workshop: '工坊', Lab: '实验室',
}

/**
 * Latin words in a dictionary value that are neither kept nor allowed by form. Not words: placeholders (`{name}`),
 * links (`https://…`), names with a dot (`com.apple.Safari`, `config.json`, `github.com`), single letters (keys, axes, units),
 * command-line flags (`--side`), and literals in corner quotes (「true」「#rrggbb」「dsctl help」): a value, field name,
 * command or device name the person types or sees verbatim, which a translation would make wrong (RULES-DEBT).
 * A word that should be translated does not become a literal by quoting it: the quotes are for what is typed as is.
 */
export function foreignWords(value: string): string[] {
  // A table word quoted on its own (「Profile」) is still a word; inside a literal (「profile:default」) it is part of the value.
  const quoted = [...value.matchAll(/「([^「」]*)」/g)].map(match => match[1].trim()).filter(word => word in translations)
  const text = value
    .replace(/「[^「」]*」/g, ' ')
    .replace(/(?<![\w-])--[A-Za-z][\w-]*/g, ' ')
    .replace(/\{(?:(?:key|pad):)?\w+\}/g, ' ')   // {name} placeholders and TASTE-206 key icons {key:confirm} {pad:cross}
    .replace(/\b[a-z][\w+.-]*:\/\/\S+/gi, ' ')
    .replace(/[\w-]+(?:\.[\w-]+)+/g, ' ')
  return [...text.matchAll(/[A-Za-z][A-Za-z0-9]*(?:-[A-Za-z0-9]+)*/g)].map(match => match[0])
    .filter(word => word.length > 1 && !kept.has(word)).concat(quoted)
}
