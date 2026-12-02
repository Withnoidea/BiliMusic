export function latestRequest() {
  let version = 0
  return { next: () => ++version, current: (request: number) => request === version, cancel: () => { version++ } }
}
