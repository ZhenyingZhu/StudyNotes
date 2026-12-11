import { InteractionRequiredAuthError } from '@azure/msal-browser'
import { useIsAuthenticated, useMsal } from '@azure/msal-react'
import { useMemo, useState } from 'react'
import { HttpInventoryApi } from './api'
import { InventoryApp } from './InventoryApp'

export function AuthenticatedApp({
  apiBaseUrl,
  scopes,
}: {
  apiBaseUrl: string
  scopes: string[]
}) {
  const { instance, accounts } = useMsal()
  const isAuthenticated = useIsAuthenticated()
  const [signInError, setSignInError] = useState(false)
  const api = useMemo(
    () =>
      new HttpInventoryApi(apiBaseUrl, async () => {
        const account = accounts[0]
        if (!account) {
          throw new Error('Sign in before accessing inventory.')
        }
        let result
        try {
          result = await instance.acquireTokenSilent({ account, scopes })
        } catch (error) {
          if (!(error instanceof InteractionRequiredAuthError)) throw error
          result = await instance.acquireTokenPopup({ account, scopes })
        }
        return result.accessToken
      }),
    [accounts, apiBaseUrl, instance, scopes],
  )

  if (!isAuthenticated) {
    return (
      <main className="sign-in">
        <p className="eyebrow">ITEM ORGANIZER</p>
        <h1>Your inventory, clearly organized.</h1>
        <p>Sign in with your Microsoft Entra account to continue.</p>
        {signInError && <p role="alert">Sign-in failed or was cancelled. Try again.</p>}
        <button
          onClick={() => {
            setSignInError(false)
            void instance.loginPopup({ scopes }).catch(() => setSignInError(true))
          }}
        >
          Sign in
        </button>
      </main>
    )
  }

  return <InventoryApp api={api} />
}
