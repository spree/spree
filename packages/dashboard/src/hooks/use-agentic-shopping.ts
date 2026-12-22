import type { AgenticShoppingGuide, AgentPaymentTestResult } from '@spree/admin-sdk'
import { adminClient, useResourceKey, useResourceMutation } from '@spree/dashboard-core'
import { useQuery, useQueryClient } from '@tanstack/react-query'

/** What is left to do before shoppers' AI agents can browse the store and pay in it. */
export function useAgenticShoppingGuide() {
  return useQuery({
    queryKey: useResourceKey('agentic-shopping'),
    queryFn: () => adminClient.agenticShopping.get(),
    // Its steps follow policies, delivery methods and payment methods, which
    // the merchant leaves this page to change.
    staleTime: 0,
  })
}

/** Asks the storefront again, instead of reading the answer Spree keeps. */
export function useCheckAgentAddress() {
  const queryClient = useQueryClient()
  const queryKey = useResourceKey('agentic-shopping')
  return useResourceMutation<AgenticShoppingGuide>({
    mutationFn: () => adminClient.agenticShopping.get({ refresh: true }),
    successMessage: false,
    onSuccess: (guide) => queryClient.setQueryData(queryKey, guide),
  })
}

/** The outcome is shown beside the button, failures included, so nothing toasts. */
export function useTestAgentPayment(paymentMethodId: string) {
  return useResourceMutation<AgentPaymentTestResult>({
    mutationFn: () => adminClient.paymentMethods.testAgentPayment(paymentMethodId),
    successMessage: false,
    errorMessage: false,
  })
}
