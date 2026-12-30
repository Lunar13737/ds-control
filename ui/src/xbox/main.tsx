import { createRoot } from 'react-dom/client'
import '../styles.css'
import '../pad/theme.css'
import { applyTheme, currentTheme } from '../theme'
import { SetupPanel } from './SetupPanel'

applyTheme(currentTheme())
createRoot(document.getElementById('root')!).render(<SetupPanel />)
