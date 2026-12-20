import type { SidebarState } from '@/types'

export function isSidebarCollapsed(state: SidebarState, width: number): boolean {
  return width < 900 || state === 'collapsed' || (state === 'auto' && width < 1100)
}
