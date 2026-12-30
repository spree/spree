import { useAuth } from '@spree/dashboard-core'
import { Item, ItemContent, ItemTitle } from '@spree/dashboard-ui'
import { createFileRoute, Link, Navigate } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import { AuthShell } from '../../components/spree/auth-shell'
import { NoStoreAccess } from '../../components/spree/no-store-access'
import { authorizeSearchSchema } from '../../schemas/oauth-authorize'

export const Route = createFileRoute('/_authenticated/connect')({
  validateSearch: authorizeSearchSchema,
  component: ConnectPage,
})

/**
 * Where an application nobody registered arrives. Such an application belongs
 * to no store, so the person chooses which one it connects to. With a single
 * store there is nothing to choose.
 */
function ConnectPage() {
  const { t } = useTranslation()
  const search = Route.useSearch()
  const { user, logout } = useAuth()
  if (!user) return null

  const [onlyStore, ...others] = user.stores

  if (!onlyStore) {
    return (
      <AuthShell>
        <NoStoreAccess user={user} signOut={logout} />
      </AuthShell>
    )
  }

  if (others.length === 0) {
    return (
      <Navigate
        to="/$storeId/oauth/authorize"
        params={{ storeId: onlyStore.id }}
        search={search}
        replace
      />
    )
  }

  return (
    <AuthShell>
      <div className="flex flex-col gap-2">
        <h1 className="text-2xl font-semibold">{t('admin.pages.oauth.connect.title')}</h1>
        <p className="text-base text-muted-foreground">{t('admin.pages.oauth.connect.subtitle')}</p>
      </div>
      <div className="flex max-h-96 flex-col gap-2 overflow-y-auto">
        {user.stores.map((store) => (
          <Item
            key={store.id}
            variant="outline"
            className="active:bg-muted"
            render={
              <Link to="/$storeId/oauth/authorize" params={{ storeId: store.id }} search={search} />
            }
          >
            <ItemContent>
              <ItemTitle className="break-words">{store.name}</ItemTitle>
            </ItemContent>
          </Item>
        ))}
      </div>
    </AuthShell>
  )
}
