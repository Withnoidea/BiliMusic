// Scroll only the page's content viewport. scrollIntoView also scrolls hidden
// ancestors and can move the entire Electron app, including its player bar.
export function scrollSectionWithin(container: HTMLElement, target: HTMLElement, behavior: ScrollBehavior = 'smooth') {
  const top = target.getBoundingClientRect().top - container.getBoundingClientRect().top + container.scrollTop - 20
  const destination = Math.max(0, Math.min(top, container.scrollHeight - container.clientHeight))
  container.scrollTo({ top: destination, behavior })
  return destination
}
