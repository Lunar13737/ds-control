import type { ReactNode } from 'react'
import './xbox-stage.css'

/** Keep the live figure visible while scrolling long instructions in the paper pane. */
export function XboxStage({header, title, figure, telemetry, children, controls, footer}: {
  header:ReactNode; title:ReactNode; figure:ReactNode; telemetry:ReactNode
  children:ReactNode; controls:ReactNode; footer:ReactNode
}) {
  return <main className="xb-stage">
    <header>{header}</header>
    <section className="xb-board">
      <div className="xb-title">{title}</div>
      <div className="xb-figure">{figure}</div>
      <div className="xb-input">{telemetry}</div>
    </section>
    <div className="xb-paper">
      <section className="xb-copy">{children}</section>
      <div className="xb-controls">{controls}</div>
    </div>
    <footer>{footer}</footer>
  </main>
}

/** Static legend cards double as the live control monitor. */
export function BindingLegend({items, pressed=[]}: {items: readonly [string,string][]; pressed?:string[]}) {
  return <dl className="xb-bindings">
    {items.map(([cap, name]) => <div key={cap} tabIndex={-1} data-xbox-legend="" data-held={pressed.includes(cap.toLowerCase()) || undefined}>
      <dt>{cap}</dt><dd>{name}</dd>
    </div>)}
  </dl>
}
