import { z } from 'zod'
import { idWithPrefix, shortClassName } from './columns'

// Zod types for the settings Rails stores. Older rows hold some numbers and booleans
// as text, and some amounts as numbers.

/** A code from one of Spree's lists, such as a currency. */
export const code = <Code extends string>() =>
  z.custom<Code>((value) => typeof value === 'string', 'Expected a code')

/** A number or an amount of money, as a string. */
export const decimal = () => z.union([z.string(), z.number()]).transform(String)

export const integer = () =>
  z.union([
    z.number().int(),
    z
      .string()
      .regex(/^\s*([+-]?\d+(_\d+)*)?\s*$/)
      .transform((text) => Number(text.replaceAll('_', ''))),
  ])

export const boolean = () =>
  z
    .union([z.boolean(), z.number(), z.string()])
    .transform((value) => !/^(|0|f|false|off)$/i.test(String(value).trim()))

/** The number of a record, read as the prefixed id the API shows. */
export const id = <Prefix extends string>(prefix: Prefix) =>
  z
    .union([z.string(), z.number()])
    .transform(
      (value) =>
        (/^\d+$/.test(String(value))
          ? idWithPrefix(prefix, value)
          : value) as `${Prefix}_${string}`,
    )

/** A Ruby class, read by its short name; see `family` of `typeName`. */
export const className = (family: string) =>
  z.string().transform((name) => shortClassName(name, family))

/** An amount for each currency: `{ EUR: '12.5' }`, without the ones that have none. */
export const amounts = () =>
  z.record(z.string(), z.union([z.string(), z.number(), z.null()])).transform(
    (stored): Partial<Record<string, string>> =>
      Object.fromEntries(
        Object.entries(stored)
          .filter(([, amount]) => amount !== null && amount !== '')
          .map(([currency, amount]) => [currency.toUpperCase(), String(amount)]),
      ),
  )

const blank = <Value>(value: Value) =>
  z
    .string()
    .regex(/^\s*$/)
    .transform((): Value => value)

/** One of a few values. Rails lets some of these settings be blank, which means the default. */
export const oneOf = <const Value extends string>(
  values: readonly [Value, ...Value[]],
  byDefault: NoInfer<Value>,
) => z.union([blank<Value>(byDefault), z.enum(values)]).default(byDefault)

/** A setting that can be empty, other than plain text: a blank one is `null`, as in Rails. */
export const orNull = <Type extends z.ZodType>(type: Type) =>
  z.union([blank(null), type.nullable()])
