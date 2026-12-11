import { InteractionRequiredAuthError } from '@azure/msal-browser'
import { render, screen, waitFor } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, expect, test, vi } from 'vitest'
import { AuthenticatedApp } from './AuthenticatedApp'
import type { InventoryApi } from './api'

const auth = vi.hoisted(() => ({
  authenticated: false,
  accounts: [] as { homeAccountId: string }[],
  instance: {
    loginPopup: vi.fn(),
    acquireTokenSilent: vi.fn(),
    acquireTokenPopup: vi.fn(),
  },
}))

vi.mock('@azure/msal-react', () => ({
  useMsal: () => ({ instance: auth.instance, accounts: auth.accounts }),
  useIsAuthenticated: () => auth.authenticated,
}))

vi.mock('./InventoryApp', () => ({
  InventoryApp: ({ api }: { api: InventoryApi }) => (
    <button onClick={() => void api.getSummary()}>Load inventory</button>
  ),
}))

const scopes = [
  'api://fixture/ItemOrganizer.Read',
  'api://fixture/ItemOrganizer.Write',
  'api://fixture/ItemOrganizer.Analyze',
]

beforeEach(() => {
  vi.resetAllMocks()
  auth.authenticated = false
  auth.accounts = []
  vi.stubGlobal('fetch', vi.fn().mockResolvedValue({
    ok: true,
    status: 200,
    headers: new Headers(),
    json: async () => ({}),
  }))
})

test('requests all configured delegated scopes at sign-in', async () => {
  auth.instance.loginPopup.mockResolvedValue({})
  render(<AuthenticatedApp apiBaseUrl="https://api.invalid" scopes={scopes} />)

  await userEvent.click(screen.getByRole('button', { name: 'Sign in' }))

  expect(auth.instance.loginPopup).toHaveBeenCalledWith({ scopes })
})

test('reports cancelled or failed sign-in without exposing identity details', async () => {
  auth.instance.loginPopup.mockRejectedValue(new Error('private-provider-details'))
  render(<AuthenticatedApp apiBaseUrl="https://api.invalid" scopes={scopes} />)

  await userEvent.click(screen.getByRole('button', { name: 'Sign in' }))

  expect(await screen.findByRole('alert')).toHaveTextContent('Sign-in failed or was cancelled.')
  expect(screen.queryByText('private-provider-details')).not.toBeInTheDocument()
})

test('acquires all scopes and prompts for consent only when interaction is required', async () => {
  auth.authenticated = true
  auth.accounts = [{ homeAccountId: 'fixture' }]
  auth.instance.acquireTokenSilent.mockRejectedValue(new InteractionRequiredAuthError())
  auth.instance.acquireTokenPopup.mockResolvedValue({ accessToken: 'fixture-access-token' })
  render(<AuthenticatedApp apiBaseUrl="https://api.invalid" scopes={scopes} />)

  await userEvent.click(screen.getByRole('button', { name: 'Load inventory' }))

  await waitFor(() => expect(fetch).toHaveBeenCalled())
  expect(auth.instance.acquireTokenSilent).toHaveBeenCalledWith({ account: auth.accounts[0], scopes })
  expect(auth.instance.acquireTokenPopup).toHaveBeenCalledWith({ account: auth.accounts[0], scopes })
  const [url, options] = vi.mocked(fetch).mock.calls[0]
  expect(url).toBe('https://api.invalid/api/v1/summary')
  expect(new Headers(options?.headers).get('Authorization')).toBe('Bearer fixture-access-token')
})
