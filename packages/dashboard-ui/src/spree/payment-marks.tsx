import {
  PaymentAchTransfer,
  PaymentAffirm,
  PaymentAfterpay,
  PaymentAlipay,
  PaymentAmazonPay,
  PaymentAmericanexpress,
  PaymentApplepay,
  PaymentBancontact,
  PaymentBlik,
  PaymentCashApp,
  PaymentDinersclub,
  PaymentDirectdebit,
  PaymentDiscover,
  PaymentElo,
  PaymentGcash,
  PaymentGiropay,
  PaymentGooglePay,
  PaymentGrabpay,
  PaymentIdeal,
  PaymentInterac,
  PaymentJcb,
  PaymentKlarna,
  PaymentMada,
  PaymentMaestro,
  PaymentMastercard,
  PaymentMir,
  PaymentMobilepay,
  PaymentPaypal,
  PaymentPaypo,
  PaymentPaysafecard,
  PaymentPix,
  PaymentPrzelewy24,
  PaymentRevolutPay,
  PaymentRupay,
  PaymentSamsungPay,
  PaymentSepa,
  PaymentSofort,
  PaymentSwish,
  PaymentTrustly,
  PaymentTwint,
  PaymentUnionpay,
  PaymentVenmo,
  PaymentVipps,
  PaymentVisa,
  PaymentWeChatPay,
  PaymentWireTransfer,
} from '@tabler/payments-react'
import type { ComponentType, ReactNode, SVGProps } from 'react'

type Mark = ComponentType<SVGProps<SVGSVGElement> & { variant?: 'light' | 'dark' }>

/**
 * Keyed as {@link paymentKey} writes a name: lower case, letters and digits
 * only. Spree's own card types and source kinds sit beside the names payment
 * providers report for the same thing.
 */
const MARKS: Record<string, Mark> = {
  // Cards
  visa: PaymentVisa,
  master: PaymentMastercard,
  mastercard: PaymentMastercard,
  americanexpress: PaymentAmericanexpress,
  amex: PaymentAmericanexpress,
  discover: PaymentDiscover,
  dinersclub: PaymentDinersclub,
  diners: PaymentDinersclub,
  jcb: PaymentJcb,
  maestro: PaymentMaestro,
  unionpay: PaymentUnionpay,
  cup: PaymentUnionpay,
  mir: PaymentMir,
  elo: PaymentElo,
  rupay: PaymentRupay,
  mada: PaymentMada,
  interac: PaymentInterac,
  // Wallets
  applepay: PaymentApplepay,
  googlepay: PaymentGooglePay,
  samsungpay: PaymentSamsungPay,
  paypal: PaymentPaypal,
  fastlane: PaymentPaypal,
  amazonpay: PaymentAmazonPay,
  revolutpay: PaymentRevolutPay,
  venmo: PaymentVenmo,
  cashapp: PaymentCashApp,
  alipay: PaymentAlipay,
  alipayhk: PaymentAlipay,
  wechatpay: PaymentWeChatPay,
  grabpay: PaymentGrabpay,
  gcash: PaymentGcash,
  mobilepay: PaymentMobilepay,
  vipps: PaymentVipps,
  swish: PaymentSwish,
  twint: PaymentTwint,
  // Pay later
  klarna: PaymentKlarna,
  affirm: PaymentAffirm,
  afterpay: PaymentAfterpay,
  clearpay: PaymentAfterpay,
  cashappafterpay: PaymentAfterpay,
  paypo: PaymentPaypo,
  // Bank and cash
  ideal: PaymentIdeal,
  bancontact: PaymentBancontact,
  blik: PaymentBlik,
  przelewy24: PaymentPrzelewy24,
  p24: PaymentPrzelewy24,
  giropay: PaymentGiropay,
  sofort: PaymentSofort,
  trustly: PaymentTrustly,
  sepa: PaymentSepa,
  sepadebit: PaymentSepa,
  sepadirectdebit: PaymentSepa,
  bacs: PaymentDirectdebit,
  ratepaydirectdebit: PaymentDirectdebit,
  ach: PaymentAchTransfer,
  achdirectdebit: PaymentAchTransfer,
  banktransfer: PaymentWireTransfer,
  paysafecard: PaymentPaysafecard,
  pix: PaymentPix,
}

// Marks whose brand is the filled tile: on white they run off its edge.
const FILLED = new Set<Mark>([PaymentAmericanexpress])

/**
 * The marks behind `PaymentIcon`, in a file of their own so they load with
 * the first icon rather than with every page.
 */
export default function PaymentMark({ name, fallback }: { name: string; fallback: ReactNode }) {
  const Mark = MARKS[name]
  if (!Mark) return fallback

  return (
    <Mark
      variant={FILLED.has(Mark) ? 'dark' : 'light'}
      width="100%"
      height="100%"
      aria-hidden
      focusable={false}
    />
  )
}
