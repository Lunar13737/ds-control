import type { ControllerDescriptor } from './bridge.generated'
import { t } from '../i18n'
// CFG-CORE · 输入: the controller's inputs, their names, and the live input stream.
export const controllerInputIds = [
  'buttonA',
  'buttonB',
  'buttonX',
  'buttonY',
  'dpadUp',
  'dpadDown',
  'dpadLeft',
  'dpadRight',
  'leftShoulder',
  'rightShoulder',
  'leftTrigger',
  'rightTrigger',
  'leftStickClick',
  'rightStickClick',
  'menu',
  'view',
  'share',
  'home',
  'touchpad',
  'leftStickUp',
  'leftStickDown',
  'leftStickLeft',
  'leftStickRight',
  'rightStickUp',
  'rightStickDown',
  'rightStickLeft',
  'rightStickRight'
] as const

export type ControllerInputId = (typeof controllerInputIds)[number]

export const inputDisplayNames: Record<ControllerInputId, string> = {
  get buttonA() { return t('input.buttonA.name') },
  get buttonB() { return t('input.buttonB.name') },
  get buttonX() { return t('input.buttonX.name') },
  get buttonY() { return t('input.buttonY.name') },
  dpadUp: t('input.dpadUp.name'),
  dpadDown: t('input.dpadDown.name'),
  dpadLeft: t('input.dpadLeft.name'),
  dpadRight: t('input.dpadRight.name'),
  get leftShoulder() { return t('keycap.pad.l1.name') },
  get rightShoulder() { return t('keycap.pad.r1.name') },
  get leftTrigger() { return t('keycap.pad.l2.name') },
  get rightTrigger() { return t('keycap.pad.r2.name') },
  get leftStickClick() { return t('input.leftStickClick.name') },
  get rightStickClick() { return t('input.rightStickClick.name') },
  get menu() { return t('keycap.pad.options.name') },
  get view() { return t('keycap.pad.create.name') },
  get share() { return t('keycap.pad.create.name') },
  get home() { return t('keycap.pad.ps.name') },
  get touchpad() { return t('input.touchpad.name') },
  leftStickUp: t('input.leftStickUp.name'),
  leftStickDown: t('input.leftStickDown.name'),
  leftStickLeft: t('input.leftStickLeft.name'),
  leftStickRight: t('input.leftStickRight.name'),
  rightStickUp: t('input.rightStickUp.name'),
  rightStickDown: t('input.rightStickDown.name'),
  rightStickLeft: t('input.rightStickLeft.name'),
  rightStickRight: t('input.rightStickRight.name')
}

export interface LiveInput {
  controller?: ControllerDescriptor
  sequence: number; sampledAt: number; buttons: string[]
  sticks: { left: { x: number; y: number }; right: { x: number; y: number } }
  triggers: { l2: number; r2: number }
  /** Gravity in g and rotation rate in rad/s, in the controller's own frame; absent when sensors are unavailable. */
  motion?: { gravity: [number, number, number]; rotation: [number, number, number] }
}

// Device presentation identities from the transplanted model, not a second mapping catalog.
export const slotInput: Record<string, ControllerInputId> = {
  cross: 'buttonA', circle: 'buttonB', square: 'buttonX', triangle: 'buttonY', create: 'view', options: 'menu', optionsHold: 'menu',
  l1: 'leftShoulder', r1: 'rightShoulder', l3: 'leftStickClick', r3: 'rightStickClick', l2: 'leftTrigger', r2: 'rightTrigger',
  home: 'home',
  up: 'dpadUp', down: 'dpadDown', left: 'dpadLeft', right: 'dpadRight', touchpad: 'touchpad', touchpadHold: 'touchpad',
  rightStickUp: 'rightStickUp', rightStickDown: 'rightStickDown'
}
export function activeValues(input: LiveInput): Partial<Record<ControllerInputId, number>> {
  const result: Partial<Record<ControllerInputId, number>> = {}
  for (const button of input.buttons) if (slotInput[button]) result[slotInput[button]] = 1
  result.leftTrigger = input.triggers.l2; result.rightTrigger = input.triggers.r2
  for (const side of ['left', 'right'] as const) {
    const { x, y } = input.sticks[side]
    result[`${side}StickUp`] = Math.max(0, y); result[`${side}StickDown`] = Math.max(0, -y)
    result[`${side}StickLeft`] = Math.max(0, -x); result[`${side}StickRight`] = Math.max(0, x)
  }
  return result
}

/** CFG-INPUT: one system action on the 系统手势 card (`catalog.systemGestures`), bound in Global `input.gestures`. */
export interface SystemGesture {
  action: string; label: string; description: string
  /** Its built-in gesture (`seq:r3>r2Full`). */
  default: string
  /** At least one gesture must stay bound (desktop switch, stick lock). */
  required?: boolean
  /** Return guard: the keys that may follow L1 (`seq:l1>down`). */
  armKeys?: string[]
}
/** The catalog's system gestures (absent from older native builds). */
export const systemGestureCatalog = (catalog: object | undefined): SystemGesture[] =>
  (catalog as { systemGestures?: SystemGesture[] } | undefined)?.systemGestures ?? []
