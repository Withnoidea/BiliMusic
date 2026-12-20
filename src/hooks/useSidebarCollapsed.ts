import { useEffect, useState } from 'react'
import { useAppSettings } from '@/hooks/useAppSettings'
import { isSidebarCollapsed } from '@/utils/sidebar'

export function useSidebarCollapsed() {
  const { settings, setAppSettings } = useAppSettings()
  const [width, setWidth] = useState(() => window.innerWidth)

  useEffect(() => {
    const syncWidth = () => setWidth(window.innerWidth)
    window.addEventListener('resize', syncWidth)
    return () => window.removeEventListener('resize', syncWidth)
  }, [])

  const collapsed = isSidebarCollapsed(settings.sidebarState, width)
  const toggleSidebar = () => setAppSettings({ sidebarState: collapsed ? 'expanded' : 'collapsed' })

  return { collapsed, toggleSidebar }
}
