// TASTE-304: the keys scene's first frame, flat. The model's 平涂 picture at rest (core/dualsenseFlat.png, baked from the
// model through the same camera and body shader) painted with this theme's colours, at the place the model will be
// drawn, until the model's own first frame is on screen. So the page opens with the controller already there, and the
// swap does not move it.
import { useEffect, useState } from 'react'
import { XboxScene, xboxRest } from '../blocks/XboxScene'
import { isXbox, useXbox } from '../core/controllerFamily'
import picture from '../core/dualsenseFlat.png'
import { FLAT_FRAME, paintFlat } from '../core/dualsenseFlat'
import { flatBodyTones } from '../core/stageMaterials'
import { currentTheme, derive, subscribeTheme } from '../theme'
import './dualsense-first-frame.css'

let indices: Promise<Uint8ClampedArray | null> | null = null
/** The baked indices, read once per window. Null where there is no 2D canvas (tests). */
function readIndices(): Promise<Uint8ClampedArray | null> {
  indices ??= new Promise(resolve => {
    const image = new Image()
    image.onload = () => {
      const canvas = document.createElement('canvas')
      canvas.width = FLAT_FRAME.width; canvas.height = FLAT_FRAME.height
      const context = canvas.getContext('2d', { willReadFrequently: true })
      if (!context) { resolve(null); return }
      context.drawImage(image, 0, 0)
      resolve(context.getImageData(0, 0, FLAT_FRAME.width, FLAT_FRAME.height).data)
    }
    image.onerror = () => resolve(null)
    image.src = picture
  })
  return indices
}

/** Painted pictures by theme and own colours: a page turn back shows its picture in the very first frame. */
const paintedFor = new Map<string, string>()
// Read as soon as the app loads, so the keys page's first frame does not wait for it.
if (typeof window !== 'undefined' && typeof Image !== 'undefined' && !isXbox()) void readIndices()

type Colors = { shellColor?: string; lightBarColor?: string }

// The theme samples also draw a first frame without mounting the main controller scene.
export function DualSenseFirstFrame(colors: Colors) {
  return useXbox() ? <XboxScene liveInput={xboxRest} layer="" shellColor={colors.shellColor} /> : <SonyFirstFrame {...colors} />
}

function SonyFirstFrame({ shellColor, lightBarColor }: Colors) {
  const [theme, setTheme] = useState(currentTheme)
  const key = JSON.stringify([theme, shellColor, lightBarColor])
  const [painted, setPainted] = useState<string | null>(() => paintedFor.get(key) ?? null)
  useEffect(() => subscribeTheme(setTheme), [])
  useEffect(() => {
    let live = true
    const known = paintedFor.get(key)
    if (known) { setPainted(known); return }
    void readIndices().then(source => {
      const canvas = document.createElement('canvas')
      canvas.width = FLAT_FRAME.width; canvas.height = FLAT_FRAME.height
      const context = canvas.getContext('2d')
      if (!live || !source || !context) return
      const image = context.createImageData(FLAT_FRAME.width, FLAT_FRAME.height)
      paintFlat(source, flatBodyTones(derive({ ...theme, tex: 'flat' }), shellColor, lightBarColor ?? null), image.data)
      context.putImageData(image, 0, 0)
      const url = canvas.toDataURL()
      paintedFor.set(key, url); setPainted(url)
    })
    return () => { live = false }
  }, [key]) // eslint-disable-line react-hooks/exhaustive-deps -- `key` carries theme and both colours
  // An image, not a canvas: the scene's only canvas stays the one the stage draws in.
  return painted ? <img className="dualsense-first-frame" src={painted} alt="" aria-hidden="true" data-first-frame="" /> : null
}
