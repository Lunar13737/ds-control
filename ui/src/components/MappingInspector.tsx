import { isXbox } from '../core/controllerFamily'
// Notes for keys whose action is partly fixed. The inspector that listed a part's base and L1 slots beside the controller
// is gone (TASTE-501): the keys page's editing drawer shows these notes under the key's Global action.
import { t } from '../i18n'

export const fixedNotes: Record<string,string | undefined> = {
  get create() { return isXbox() ? t('xbox.standard.view.hint') : undefined },
  get r1() { return isXbox() ? t('xbox.standard.apps.hint') : undefined },
  get touchpadHold() { return isXbox() ? t('xbox.standard.voice.hint') : undefined },
  get l2() { return t('mapping.fixed.l2.hint') },
  get r2() { return t('mapping.fixed.r2.hint') },
  get r3() { return t('mapping.fixed.r3.hint') },
  get touchpad() { return t('mapping.fixed.hold.hint') },
  get home() { return t('mapping.fixed.home.hint') },
}
