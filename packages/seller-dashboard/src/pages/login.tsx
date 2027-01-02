import { useAuth } from '@spree/dashboard-core'
import { Button, Field, FieldError, FieldGroup, FieldLabel, Input } from '@spree/dashboard-ui'
import { Link } from '@tanstack/react-router'
import { useState } from 'react'
import { useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { AuthHeading, AuthShell } from '../components/auth-shell'

interface LoginValues {
  email: string
  password: string
}

/**
 * Sign-in for sellers.
 *
 * Its own surface rather than the admin login: the two read different
 * strategy registries against the same user class, so a marketplace can
 * require SSO for its own staff while sellers still use a password.
 */
export function LoginPage() {
  const { t } = useTranslation()
  const { login } = useAuth()
  const [error, setError] = useState<string | null>(null)
  const form = useForm<LoginValues>({ defaultValues: { email: '', password: '' } })

  async function onSubmit(values: LoginValues) {
    setError(null)
    try {
      await login(values.email, values.password)
      // Where to go next is the index route's decision — it already knows how
      // to skip the picker for a seller who runs exactly one seller, and
      // duplicating that here would leave two rules to keep in step.
    } catch {
      // The API refuses a staff member who runs no seller with the same
      // status as a bad password, so the panel says the same thing: it must
      // not become a way to discover which accounts exist.
      setError(t('login.failed'))
    }
  }

  const { errors, isSubmitting } = form.formState

  return (
    <AuthShell>
      <AuthHeading title={t('login.title')} subtitle={t('login.subtitle')} />

      <form onSubmit={form.handleSubmit(onSubmit)}>
        <FieldGroup>
          {error && (
            <p className="text-destructive text-base" role="alert">
              {error}
            </p>
          )}

          <Field>
            <FieldLabel htmlFor="email">{t('login.email')}</FieldLabel>
            <Input
              id="email"
              type="email"
              autoComplete="email"
              placeholder={t('login.email_placeholder')}
              autoFocus
              aria-invalid={!!errors.email || undefined}
              {...form.register('email', { required: true })}
            />
            <FieldError errors={[errors.email]} />
          </Field>

          {/* The link sits beside the password's label but comes last in the
              source, so tabbing runs email, password, sign in. */}
          <div className="grid grid-cols-2 gap-x-2 gap-y-2">
            <FieldLabel htmlFor="password" className="col-start-1 row-start-1 self-center">
              {t('login.password')}
            </FieldLabel>
            <Input
              id="password"
              type="password"
              autoComplete="current-password"
              className="col-span-2 row-start-2"
              aria-invalid={!!errors.password || undefined}
              {...form.register('password', { required: true })}
            />
            <FieldError className="col-span-2" errors={[errors.password]} />
            <Button type="submit" className="col-span-2 mt-2 w-full" disabled={isSubmitting}>
              {isSubmitting ? t('login.submitting') : t('login.submit')}
            </Button>
            <Link
              to="/forgot-password"
              className="link col-start-2 row-start-1 self-center justify-self-end text-base"
            >
              {t('login.forgot_password')}
            </Link>
          </div>
        </FieldGroup>
      </form>
    </AuthShell>
  )
}
