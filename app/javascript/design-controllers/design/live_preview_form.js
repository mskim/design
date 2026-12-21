// Pure form helpers for the design--live-preview controller (no DOM; tested with node --test).

// The form's data less every chosen file: a live copy uploads nothing (the server drops the
// pictures), so a file is never sent again on each change. Changes formData; returns it.
export function withoutFiles(formData) {
  for (const [ key, value ] of [ ...formData.entries() ]) {
    if (value instanceof File) formData.delete(key)
  }
  return formData
}
