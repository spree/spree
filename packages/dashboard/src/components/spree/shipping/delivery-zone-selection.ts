import type { DeliveryZone } from '@spree/admin-sdk'
import type { CountryCode } from '@spree/core'
import type { DeliveryZoneMemberValues } from '../../../schemas/delivery-zone'

/**
 * One row of the country list, whether or not the store sells there. Countries
 * outside every market only appear when the zone already claims them, so an
 * older member is never silently dropped on the next save.
 */
export interface CountryRow {
  iso: CountryCode
  name: string
  statesRequired: boolean
  /** The zone kept this country but no market covers it any more. */
  offMarket: boolean
  /** Another zone in the same profile already claims it. */
  claimed: boolean
}

/** What the member list means, expressed the way the picker manipulates it. */
export interface Selection {
  /** ISOs selected as a whole country. */
  countries: Set<CountryCode>
  /** ISO → selected state abbreviations, for partially selected countries. */
  states: Map<CountryCode, Set<string>>
  postalRules: DeliveryZoneMemberValues[]
}

export function readSelection(members: DeliveryZoneMemberValues[]): Selection {
  const countries = new Set<CountryCode>()
  const states = new Map<CountryCode, Set<string>>()
  const postalRules: DeliveryZoneMemberValues[] = []

  for (const member of members) {
    if (member.member_type === 'country' && member.country_code) {
      countries.add(member.country_code)
    } else if (member.member_type === 'state' && member.country_code && member.state_code) {
      const forCountry = states.get(member.country_code) ?? new Set<string>()
      forCountry.add(member.state_code)
      states.set(member.country_code, forCountry)
    } else if (member.member_type === 'postal_code') {
      postalRules.push(member)
    }
  }

  return { countries, states, postalRules }
}

/**
 * Rebuilds the flat member list the API expects. Country members come first so
 * a saved zone reads top-down the same way the picker renders it.
 */
export function writeSelection(selection: Selection): DeliveryZoneMemberValues[] {
  const members: DeliveryZoneMemberValues[] = []

  for (const iso of [...selection.countries].sort()) {
    members.push({ member_type: 'country', country_code: iso })
  }

  for (const [iso, abbrs] of [...selection.states.entries()].sort(([left], [right]) =>
    left.localeCompare(right),
  )) {
    for (const abbr of [...abbrs].sort()) {
      members.push({ member_type: 'state', country_code: iso, state_code: abbr })
    }
  }

  return [...members, ...selection.postalRules]
}

/**
 * Checking a country supersedes anything narrower inside it: its individual
 * states, and its postal rules. Members OR together at match time, so a whole
 * country already matches every address a narrower member could — leaving
 * those behind would persist config that can never change an outcome.
 */
export function supersedeCountry(selection: Selection, iso: CountryCode): Selection {
  const countries = new Set(selection.countries)
  const states = new Map(selection.states)

  countries.add(iso)
  states.delete(iso)

  return {
    countries,
    states,
    postalRules: selection.postalRules.filter((rule) => rule.country_code !== iso),
  }
}

/**
 * Countries a postal-code rule can be written for. A country checked in this
 * zone is left out — it already matches every address, so the rule would be
 * dead config. A country another zone claims stays in: the claim only stops
 * the same whole country being held twice, and a postal rule narrows it (a
 * courier zone around a hub inside a nationwide zone is the point of rules).
 */
export function postalRuleCountries(
  rows: CountryRow[],
  selection: Selection,
  nameOf: (iso: CountryCode) => string,
): CountryRow[] {
  const offered = rows.filter((row) => !selection.countries.has(row.iso))

  // A saved rule may name a country no market covers any more. It keeps an
  // option of its own, or the select would show the placeholder over a value
  // the rule still holds.
  const known = new Set(rows.map((row) => row.iso))
  for (const rule of selection.postalRules) {
    const iso = rule.country_code
    if (!iso || known.has(iso)) continue
    known.add(iso)
    offered.push({ iso, name: nameOf(iso), statesRequired: false, offMarket: true, claimed: false })
  }

  return offered
}

/** ISOs and per-country states that sibling zones of the same profile hold. */
export function claimedByOtherZones(siblingZones: DeliveryZone[]) {
  const countries = new Set<CountryCode>()
  const states = new Map<CountryCode, Set<string>>()

  for (const zone of siblingZones) {
    for (const member of zone.members ?? []) {
      if (!member.country_code) continue
      if (member.member_type === 'country') {
        countries.add(member.country_code)
      } else if (member.member_type === 'state' && member.state_code) {
        const forCountry = states.get(member.country_code) ?? new Set<string>()
        forCountry.add(member.state_code)
        states.set(member.country_code, forCountry)
      }
    }
  }

  return { countries, states }
}
