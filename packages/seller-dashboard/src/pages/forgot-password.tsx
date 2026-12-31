import { dashboardUrl } from '@spree/dashboard-core'
import { Button, Field, FieldError, FieldGroup, FieldLabel, Input } from '@spree/dashboard-ui'
import { Link } from '@tanstack/react-router'
import { useState } from 'react'
import { useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { sellerClient } from '../api-client'
import { AuthHeading, AuthShell } from '../components/auth-shell'

interface ForgotValues {
  email: string
}

/**
 * Asking for a reset link.
 *
 * Its own surface rather than the dashboard's: the link has to open the seller
 * panel, and a seller sent to the staff dashboard would land on a form that
 * resets them into an admin session they cannot use.
 */
export function ForgotPasswordPage() {
  const { t } = useTranslation()
  const [sent, setSent] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const form = useForm<ForgotValues>({ defaultValues: { email: '' } })

  async function onSubmit(values: ForgotValues) {
    setError(null)
    try {
      await sellerClient().auth.requestPasswordReset({
        email: values.email,
        // Where this panel serves its reset page. The server honours it only
        // if the origin is one the marketplace has vouched for, and resolves
        // the panel origin itself otherwise.
        redirect_url: dashboardUrl('/reset-password'),
      })
      // Confirmed either way — the API never reveals whether the address
      // matched, and neither may this page.
      setSent(true)
    } catch {
      setError(t('forgot_password.failed'))
    }
  }

  const { errors, isSubmitting } = form.formState

  if (sent) {
    return (
      <AuthShell>
        <AuthHeading
          title={t('forgot_password.sent_title')}
          subtitle={t('forgot_password.sent_subtitle')}
        />
        <Link to="/login" className="link text-base">
          {t('forgot_password.back_to_login')}
        </Link>
      </AuthShell>
    )
  }

  return (
    <AuthShell>
      <AuthHeading title={t('forgot_password.title')} subtitle={t('forgot_password.subtitle')} />

      <form onSubmit={form.handleSubmit(onSubmit)}>
        <FieldGroup>
          {error && (
            <p className="text-destructive text-base" role="alert">
              {error}
            </p>
          )}

          <Field>
            <FieldLabel htmlFor="email">{t('forgot_password.email')}</FieldLabel>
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

          <Button type="submit" disabled={isSubmitting}>
            {isSubmitting ? t('forgot_password.submitting') : t('forgot_password.submit')}
          </Button>

          <Link to="/login" className="link text-center text-base">
            {t('forgot_password.back_to_login')}
          </Link>
        </FieldGroup>
      </form>
    </AuthShell>
  )
}
