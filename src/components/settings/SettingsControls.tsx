import { createContext, useContext, useId, type ReactNode } from 'react'

const LabelContext = createContext('')

export function SettingsGroup({ title, description, icon, children, id }: { title: string; description?: string; icon: ReactNode; children: ReactNode; id?: string }) {
  return <section className='settings-group' id={id} aria-label={title}>
    <header className='settings-group__heading'><span aria-hidden='true'>{icon}</span><div><h2>{title}</h2>{description && <p>{description}</p>}</div></header>
    <div className='settings-panel'>{children}</div>
  </section>
}

export function SettingsRow({ label, description, children }: { label: string; description?: string; children: ReactNode }) {
  const id = useId()
  return <div className='settings-row'>
    <div className='settings-row__text' id={id}><strong>{label}</strong>{description && <span>{description}</span>}</div>
    <div className='settings-row__control'><LabelContext.Provider value={id}>{children}</LabelContext.Provider></div>
  </div>
}

export function SegmentedControl<T extends string>({ options, value, onChange }: { options: { value: T; label: string; icon?: ReactNode }[]; value: T; onChange: (value: T) => void }) {
  const label = useContext(LabelContext)
  return <div className='settings-segment' role='group' aria-labelledby={label || undefined}>
    {options.map(option => <button key={option.value} type='button' aria-pressed={value === option.value} className={value === option.value ? 'is-active' : ''} onClick={() => onChange(option.value)}>{option.icon}{option.label}</button>)}
  </div>
}

export function StyledSelect({ value, onChange, options }: { value: string; onChange: (value: string) => void; options: (string | { value: string; label: string })[] }) {
  const label = useContext(LabelContext)
  return <select className='settings-select' aria-labelledby={label || undefined} value={value} onChange={event => onChange(event.target.value)}>
    {options.map(option => typeof option === 'string' ? <option key={option}>{option}</option> : <option key={option.value} value={option.value}>{option.label}</option>)}
  </select>
}

export function ToggleSwitch({ checked, onChange, disabled = false }: { checked: boolean; onChange: () => void; disabled?: boolean }) {
  const label = useContext(LabelContext)
  return <button type='button' className={`settings-toggle ${checked ? 'is-on' : ''}`} role='switch' aria-labelledby={label || undefined} aria-checked={checked} onClick={onChange} disabled={disabled}><span /></button>
}

export function SettingsRange({ value, min, max, step = 1, unit = '', onChange }: { value: number; min: number; max: number; step?: number; unit?: string; onChange: (value: number) => void }) {
  const label = useContext(LabelContext)
  return <div className='settings-range'><input type='range' aria-labelledby={label || undefined} min={min} max={max} step={step} value={value} onChange={event => onChange(Number(event.target.value))} /><output>{value}{unit}</output></div>
}
