import { expect, test, vi } from 'vitest'
import { HttpInventoryApi } from './api'

test('sends the unassigned filter with search and pagination to the API', async () => {
  const fetchMock = vi.spyOn(globalThis, 'fetch').mockResolvedValue(
    new Response(JSON.stringify({ items: [], continuationToken: null }), {
      headers: { 'Content-Type': 'application/json' },
    }),
  )
  try {
    const api = new HttpInventoryApi('https://inventory.example', async () => null)
    await api.listItems('tape', 'next-page', 'unassigned')
    const url = new URL(String(fetchMock.mock.calls[0][0]))
    expect(url.searchParams.get('assignmentStatus')).toBe('unassigned')
    expect(url.searchParams.get('search')).toBe('tape')
    expect(url.searchParams.get('continuationToken')).toBe('next-page')
  } finally {
    fetchMock.mockRestore()
  }
})
