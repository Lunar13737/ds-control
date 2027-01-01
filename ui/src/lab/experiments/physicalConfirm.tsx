// PICK-GUARD · Lab: 试一次物理确认. Starts a request whose subject nothing redeems, so it confirms nothing; it is how the
// gesture, the checks and the cues are tried on the controller (the real-machine acceptance runs here).
import { Button, CardGrid, PhysicalConfirmPad } from '../../blocks'
import { usePhysicalConfirm } from '../../hooks/usePhysicalConfirm'
import type { LabExperiment } from '../registry'
import { t } from '../../i18n'

function ConfirmTrial({ active }: { active: boolean }) {
  const { state, cancel, trial } = usePhysicalConfirm(active)
  // A refusal shows as the last outcome (unavailable, with why).
  const start = () => { void trial() }
  // TASTE-515 (S6): the trial stands in the middle of the slab (the confirmation's `stage`, a whole row of the grid;
  // the lab puts the slab in the middle).
  // R3 checks: the hint stands under the title on the slab, not above the grid where the slab's edge runs.
  return <CardGrid>
    <PhysicalConfirmPad stage state={state} onCancel={cancel} title={t('lab.confirm.trial.title')} hint={t('lab.confirm.hint')}
      actions={!state?.active && <Button kind="primary" disabled={!!state?.unavailable} onClick={start}>{t('lab.confirm.start.action')}</Button>} />
  </CardGrid>
}

export const experiment: LabExperiment = {
  id: 'physical-confirm', label: t('lab.confirm.name'), order: 20, requiresMotion: true,
  render: ({ active }) => <ConfirmTrial active={active} />,
}
