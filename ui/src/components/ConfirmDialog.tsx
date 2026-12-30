import type { Question } from '../hooks/useDSControl'
import { Button, Inline, Moment } from '../blocks'
import { t } from '../i18n'

/** The page's own confirm: a moment (TASTE-520), so the web page keeps running while it asks. Esc / ○ cancels; focus starts on 取消. */
export function ConfirmDialog({ question }: { question: Question | null }) {
  if (!question) return null
  return <Moment label={t('action.confirm.action')} title={t('action.confirm.action')} sentence={question.message} onClose={() => question.answer(false)}>
    <Inline>
      {/* PADUI 3.11：删除、放弃这类确认，焦点先落在「取消」上，免得一下按错。 */}
      <Button size="default" autoFocus onClick={() => question.answer(false)}>{t('action.cancel.action')}</Button>
      {question.discard && <Button size="default" kind="danger" onClick={question.discard}>{t('keys.switch.discard.action')}</Button>}
      <Button size="default" kind="primary" onClick={() => question.answer(true)}>{t(question.discard ? 'keys.switch.save.action' : 'action.confirm.action')}</Button>
    </Inline>
  </Moment>
}
