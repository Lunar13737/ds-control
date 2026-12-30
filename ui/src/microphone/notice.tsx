// Which microphone the dictation held on the controller uses, when it is not the controller's (`MicrophoneNotice`, DSAudio).
// A small shell over the program in front, which keeps the keyboard: the window takes the click and asks here what stands
// there (`press`), so the page itself is never pressed.
import { StrictMode, useEffect, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { flushSync } from 'react-dom'
import { BellOff } from 'lucide-react'
import { Button } from '../blocks'
import { say } from '../core/panelChannel'
import { receiveNativeTheme } from '../theme'
import { t } from '../i18n'
import '../styles.css'
import '../pad/theme.css'
import './notice.css'

/** The names the system lists the two microphones under. */
export interface MicrophoneUse { used: string; controller: string }
declare global { interface Window { __dsMicrophone?: { show(use: MicrophoneUse): boolean; press(x: number, y: number): boolean } } }

export function MicrophoneNotice() {
  const [use, setUse] = useState<MicrophoneUse>({ used: '', controller: '' })
  useEffect(() => {
    window.__dsMicrophone = {
      show: next => { flushSync(() => setUse(next)); return true },
      press: (x, y) => !!document.elementFromPoint(x, y)?.closest('button'),
    }
    say({ type: 'ready' })
    return () => { delete window.__dsMicrophone }
  }, [])
  return <div className="microphone-notice" role="status">
    <div className="microphone-notice-text">
      <b>{t('microphone.notice.title', { name: use.used })}</b>
      <span>{t('microphone.notice.hint', { name: use.controller })}</span>
    </div>
    <Button round icon={<BellOff size={14} aria-hidden="true" />}>{t('microphone.notice.quiet.action')}</Button>
  </div>
}

// TASTE-103: the theme native code hands over goes on this page's root.
if (document.getElementById('root')) {
  receiveNativeTheme()
  createRoot(document.getElementById('root')!).render(<StrictMode><MicrophoneNotice /></StrictMode>)
}
