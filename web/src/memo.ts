export function sameItems(left: readonly unknown[] | undefined, right: readonly unknown[] | undefined): boolean {
  if (left === right) return true
  if (!left || !right || left.length !== right.length) return false
  for (let index = 0; index < left.length; index++) if (left[index] !== right[index]) return false
  return true
}

export function rememberLast<T>(): (key: unknown[], build: () => T) => T {
  let last: { key: unknown[]; value: T } | null = null
  return (key, build) => {
    if (last && sameItems(last.key, key)) return last.value
    const value = build()
    last = { key, value }
    return value
  }
}
