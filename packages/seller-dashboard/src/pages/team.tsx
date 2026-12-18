import { getInitials, PageHeader, Slot, usePermissions } from '@spree/dashboard-core'
import {
  Avatar,
  AvatarFallback,
  AvatarImage,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Dialog,
  DialogBody,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  Empty,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  Field,
  FieldError,
  FieldLabel,
  Input,
  RelativeTime,
  RowActions,
  Skeleton,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  toastManager,
  useConfirm,
  useCopyToClipboard,
} from '@spree/dashboard-ui'
import {
  ClockIcon,
  LinkIcon,
  MailIcon,
  PlusIcon,
  SendIcon,
  UserMinusIcon,
  UsersRoundIcon,
  XIcon,
} from '@spree/dashboard-ui/icons'
import type { Invitation, TeamMember } from '@spree/seller-sdk'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useParams } from '@tanstack/react-router'
import { useState } from 'react'
import { useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { sellerClient } from '../api-client'
import { useCurrentSeller } from '../hooks/use-current-seller'

/**
 * Whether the signed-in member may change the team, and its owner-level rows.
 *
 * Only an owner grants or takes away the owner role, and today every
 * invitation carries it, so inviting and every action on an invitation is an
 * owner's.
 */
function useTeamAccess() {
  const { permissions } = usePermissions()
  const { data: seller } = useCurrentSeller()
  const canManageTeam = permissions.can('update', 'seller_team')

  return { canManageTeam, canManageOwners: canManageTeam && seller?.owner === true }
}

/**
 * Who can sign in and run this seller.
 *
 * Deliberately the same shape as the marketplace operator's staff page —
 * members in a table, pending offers in their own card — because it is the
 * same job seen from the other side, and someone who has used one should not
 * have to learn the other.
 *
 * Every invitation carries the seller's owner role, so inviting asks only for
 * an address and only owners may send one.
 */
export function TeamPage() {
  const { t } = useTranslation()
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const [inviteOpen, setInviteOpen] = useState(false)
  const { canManageTeam, canManageOwners } = useTeamAccess()

  const members = useQuery({
    queryKey: ['seller', sellerId, 'team'],
    queryFn: () => sellerClient().team.list(),
  })

  const invitations = useQuery({
    queryKey: ['seller', sellerId, 'invitations'],
    queryFn: () => sellerClient().invitations.list(),
  })

  const pending = invitations.data?.data ?? []

  return (
    <div className="flex flex-col gap-6">
      <PageHeader
        title={t('team.title')}
        subtitle={t('team.subtitle')}
        actions={
          <>
            {/* A marketplace adds its own actions here via
                `defineDashboardPlugin({ slots: { 'seller.team.actions': [...] } })`. */}
            <Slot name="seller.team.actions" context={{ sellerId }} />
            {/* Purely a UX gate — the API refuses the write regardless. */}
            {canManageOwners && (
              <Button size="sm" onClick={() => setInviteOpen(true)}>
                <PlusIcon className="size-4" />
                {t('team.invite_cta')}
              </Button>
            )}
          </>
        }
      />

      <MembersCard
        members={members.data?.data ?? []}
        loading={members.isLoading}
        canManageTeam={canManageTeam}
        canManageOwners={canManageOwners}
      />

      {/* Hidden entirely when there is nothing outstanding — an empty card
          would imply something is wrong. */}
      {(invitations.isLoading || pending.length > 0) && (
        <PendingInvitationsCard
          invitations={pending}
          loading={invitations.isLoading}
          canManageTeam={canManageTeam}
          canManageOwners={canManageOwners}
        />
      )}

      {/* Extra cards below the built-ins — a marketplace's own team-related
          content (roles they add, an audit trail) lands here. */}
      <Slot name="seller.team.after" context={{ sellerId }} />

      <InviteDialog open={inviteOpen} onOpenChange={setInviteOpen} />
    </div>
  )
}

function MembersCard({
  members,
  loading,
  canManageTeam,
  canManageOwners,
}: {
  members: TeamMember[]
  loading: boolean
  canManageTeam: boolean
  canManageOwners: boolean
}) {
  const { t } = useTranslation()

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('team.members_section')}</CardTitle>
      </CardHeader>
      <CardContent className="p-0">
        {loading ? (
          <div className="flex flex-col gap-3 p-4">
            <Skeleton className="h-10 w-full" />
            <Skeleton className="h-10 w-full" />
          </div>
        ) : members.length === 0 ? (
          <Empty>
            <EmptyHeader>
              <EmptyMedia variant="icon">
                <UsersRoundIcon />
              </EmptyMedia>
              <EmptyTitle>{t('team.empty')}</EmptyTitle>
              <EmptyDescription>{t('team.empty_description')}</EmptyDescription>
            </EmptyHeader>
          </Empty>
        ) : (
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>{t('team.table.member')}</TableHead>
                <TableHead className="w-12" />
              </TableRow>
            </TableHeader>
            <TableBody>
              {members.map((member) => (
                <MemberRow
                  key={member.id}
                  member={member}
                  lastOne={members.length === 1}
                  canManageTeam={canManageTeam}
                  canManageOwners={canManageOwners}
                />
              ))}
            </TableBody>
          </Table>
        )}
      </CardContent>
    </Card>
  )
}

function MemberRow({
  member,
  lastOne,
  canManageTeam,
  canManageOwners,
}: {
  member: TeamMember
  lastOne: boolean
  canManageTeam: boolean
  canManageOwners: boolean
}) {
  const { t } = useTranslation()
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const queryClient = useQueryClient()
  const confirm = useConfirm()
  // Removing an owner takes the owner role away, which only an owner may do.
  // The API also refuses removing someone holding permissions the caller lacks.
  const canRemove = canManageTeam && (!member.owner || canManageOwners)

  const remove = useMutation({
    mutationFn: (id: string) => sellerClient().team.delete(id),
    onSuccess: () => {
      toastManager.add({ type: 'success', title: t('team.messages.removed') })
      void queryClient.invalidateQueries({ queryKey: ['seller', sellerId, 'team'] })
    },
    // Read the server's own message rather than assuming which rule was hit —
    // "last member" is one refusal among several the API may grow.
    onError: (err) =>
      toastManager.add({
        type: 'error',
        title: err instanceof Error ? err.message : t('common.error'),
      }),
  })

  async function handleRemove() {
    const ok = await confirm({
      title: t('team.confirm.remove_title'),
      message: t('team.confirm.remove_message', { name: member.full_name || member.email }),
      variant: 'destructive',
      confirmLabel: t('team.actions.remove'),
    })
    if (ok) remove.mutate(member.id)
  }

  return (
    <TableRow>
      <TableCell>
        <div className="flex items-center gap-3">
          <Avatar className="size-8">
            {member.avatar_url && <AvatarImage src={member.avatar_url} alt="" />}
            <AvatarFallback className="bg-muted text-xs">
              {getInitials(member.full_name, member.email)}
            </AvatarFallback>
          </Avatar>
          <div className="flex flex-col leading-tight">
            <span className="font-medium text-foreground">{member.full_name || member.email}</span>
            {member.full_name && (
              <span className="text-muted-foreground text-xs">{member.email}</span>
            )}
          </div>
        </div>
      </TableCell>
      <TableCell className="text-right">
        <RowActions
          actions={[
            {
              key: 'remove',
              label: t('team.actions.remove'),
              icon: <UserMinusIcon className="size-4" />,
              destructive: true,
              visible: canRemove,
              // A seller nobody can sign in to can only be reopened by the
              // marketplace operator, so the server refuses this too.
              disabled: lastOne || remove.isPending,
              onSelect: handleRemove,
            },
          ]}
        />
      </TableCell>
    </TableRow>
  )
}

function PendingInvitationsCard({
  invitations,
  loading,
  canManageTeam,
  canManageOwners,
}: {
  invitations: Invitation[]
  loading: boolean
  canManageTeam: boolean
  canManageOwners: boolean
}) {
  const { t } = useTranslation()

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('team.invitations_section')}</CardTitle>
      </CardHeader>
      <CardContent className="p-0">
        {loading ? (
          <div className="p-4">
            <Skeleton className="h-10 w-full" />
          </div>
        ) : (
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>{t('team.table.email')}</TableHead>
                <TableHead>{t('team.table.expires')}</TableHead>
                <TableHead className="w-12" />
              </TableRow>
            </TableHeader>
            <TableBody>
              {invitations.map((invitation) => (
                <InvitationRow
                  key={invitation.id}
                  invitation={invitation}
                  canManage={canManageTeam && (!invitation.owner || canManageOwners)}
                />
              ))}
            </TableBody>
          </Table>
        )}
      </CardContent>
    </Card>
  )
}

function InvitationRow({ invitation, canManage }: { invitation: Invitation; canManage: boolean }) {
  const { t } = useTranslation()
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const queryClient = useQueryClient()
  const confirm = useConfirm()
  const { copy } = useCopyToClipboard()

  const invalidate = () =>
    queryClient.invalidateQueries({ queryKey: ['seller', sellerId, 'invitations'] })

  const resend = useMutation({
    mutationFn: (id: string) => sellerClient().invitations.resend(id),
    onSuccess: () => {
      toastManager.add({ type: 'success', title: t('team.messages.resent') })
      void invalidate()
    },
    onError: (err) =>
      toastManager.add({
        type: 'error',
        title: err instanceof Error ? err.message : t('common.error'),
      }),
  })

  const revoke = useMutation({
    mutationFn: (id: string) => sellerClient().invitations.delete(id),
    onSuccess: () => {
      toastManager.add({ type: 'success', title: t('team.messages.revoked') })
      void invalidate()
    },
    onError: (err) =>
      toastManager.add({
        type: 'error',
        title: err instanceof Error ? err.message : t('common.error'),
      }),
  })

  // The link carries the invitation's token, so it is fetched on demand
  // rather than shipped with the listing.
  const acceptanceLink = useMutation({
    mutationFn: (id: string) => sellerClient().invitations.acceptanceLink(id),
  })

  async function handleCopyLink() {
    try {
      const { acceptance_url } = await acceptanceLink.mutateAsync(invitation.id)
      // Path-only when no panel origin is configured; resolve against wherever
      // this panel is actually mounted. `BASE_URL` matters: served at /sellers
      // (the single-node topology), origin alone would produce a link that
      // misses the mount and 404s.
      const url = acceptance_url.startsWith('/')
        ? new URL(
            `.${acceptance_url}`,
            `${window.location.origin}${import.meta.env.BASE_URL}`,
          ).toString()
        : acceptance_url

      if (!(await copy(url))) {
        toastManager.add({ type: 'error', title: t('common.error') })
        return
      }
      toastManager.add({ type: 'success', title: t('team.messages.link_copied') })
    } catch (err) {
      toastManager.add({
        type: 'error',
        title: err instanceof Error ? err.message : t('common.error'),
      })
    }
  }

  async function handleRevoke() {
    const ok = await confirm({
      title: t('team.confirm.revoke_title'),
      message: t('team.confirm.revoke_message', { email: invitation.email }),
      variant: 'destructive',
      confirmLabel: t('team.actions.revoke'),
    })
    if (ok) revoke.mutate(invitation.id)
  }

  return (
    <TableRow>
      <TableCell>
        <div className="flex items-center gap-2">
          <MailIcon className="size-4 text-muted-foreground" />
          <span className="font-medium">{invitation.email}</span>
        </div>
      </TableCell>
      <TableCell className="text-muted-foreground text-base">
        {invitation.expires_at ? (
          <span className="inline-flex items-center gap-1">
            <ClockIcon className="size-3.5" />
            <RelativeTime iso={invitation.expires_at} />
          </span>
        ) : (
          '—'
        )}
      </TableCell>
      <TableCell className="text-right">
        <RowActions
          actions={[
            {
              key: 'resend',
              label: t('team.actions.resend'),
              icon: <SendIcon className="size-4" />,
              visible: canManage,
              disabled: resend.isPending,
              onSelect: () => resend.mutate(invitation.id),
            },
            {
              key: 'copy',
              label: t('team.actions.copy_link'),
              icon: <LinkIcon className="size-4" />,
              visible: canManage,
              disabled: acceptanceLink.isPending,
              onSelect: handleCopyLink,
            },
            {
              key: 'revoke',
              label: t('team.actions.revoke'),
              icon: <XIcon className="size-4" />,
              destructive: true,
              visible: canManage,
              disabled: revoke.isPending,
              onSelect: handleRevoke,
            },
          ]}
        />
      </TableCell>
    </TableRow>
  )
}

function InviteDialog({
  open,
  onOpenChange,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const queryClient = useQueryClient()
  const form = useForm<{ email: string }>({ defaultValues: { email: '' } })

  const invite = useMutation({
    mutationFn: (email: string) => sellerClient().team.invite({ email }),
    onSuccess: () => {
      form.reset({ email: '' })
      onOpenChange(false)
      toastManager.add({ type: 'success', title: t('team.messages.invited') })
      // The new row lands in pending invitations, not in members — they are
      // not a member until they accept.
      void queryClient.invalidateQueries({ queryKey: ['seller', sellerId, 'invitations'] })
    },
    onError: (err) =>
      toastManager.add({
        type: 'error',
        title: err instanceof Error ? err.message : t('common.error'),
      }),
  })

  const { errors } = form.formState

  return (
    <Dialog
      open={open}
      onOpenChange={(next) => {
        // Clear a half-typed address on dismiss, so reopening starts fresh
        // rather than showing what was abandoned.
        if (!next) form.reset({ email: '' })
        onOpenChange(next)
      }}
    >
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('team.invite_title')}</DialogTitle>
          <DialogDescription>{t('team.invite_description')}</DialogDescription>
        </DialogHeader>

        <form onSubmit={form.handleSubmit((values) => invite.mutate(values.email))}>
          {/* DialogBody owns the padding and the scroll region; the footer
              sits outside it so its divider spans the dialog. */}
          <DialogBody>
            <Field>
              <FieldLabel htmlFor="invite-email">{t('team.invite_email')}</FieldLabel>
              <Input
                id="invite-email"
                type="email"
                autoFocus
                placeholder={t('team.invite_email_placeholder')}
                aria-invalid={!!errors.email || undefined}
                {...form.register('email', { required: true })}
              />
              <FieldError errors={[errors.email]} />
            </Field>
          </DialogBody>

          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>
              {t('common.cancel')}
            </Button>
            <Button type="submit" disabled={invite.isPending}>
              {invite.isPending ? t('team.invite_sending') : t('team.invite_submit')}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}
