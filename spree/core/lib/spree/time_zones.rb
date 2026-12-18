module Spree
  # Time zones are stored and exchanged as IANA identifiers (`Europe/Berlin`),
  # the names browsers and every non-Ruby client understand. Rails' display
  # names ("Eastern Time (US & Canada)") are converted to them on the way in.
  module TimeZones
    # The zones clients are offered: the IANA zones Rails gives a display name
    # to, with plain `UTC` standing in for `Etc/UTC`. Any other valid IANA
    # identifier is accepted too. The list comes with the Rails version rather
    # than the machine's time zone database, so generated types match wherever
    # the same Rails version runs.
    SUGGESTED = (ActiveSupport::TimeZone::MAPPING.values - ['Etc/UTC'] + ['UTC']).uniq.sort.freeze

    # Old names of zones that browsers still report. `Intl` resolves zones
    # through ICU, which keeps CLDR's names (an Indian browser reads
    # `Asia/Calcutta`), while the IANA database keeps them only as backward
    # links. Debian 13 and Ubuntu 24.04 ship those links in a separate
    # `tzdata-legacy` package, so a machine without it knows none of them.
    # Each maps to the zone's current IANA identifier. Other links are kept
    # as they are: the database decides which zones are links, and renaming a
    # store's `Europe/Amsterdam` to the `Europe/Brussels` it links to in some
    # builds would surprise the merchant.
    LEGACY = {
      'Africa/Asmera' => 'Africa/Asmara',
      'America/Buenos_Aires' => 'America/Argentina/Buenos_Aires',
      'America/Catamarca' => 'America/Argentina/Catamarca',
      'America/Coral_Harbour' => 'America/Atikokan',
      'America/Cordoba' => 'America/Argentina/Cordoba',
      'America/Godthab' => 'America/Nuuk',
      'America/Indianapolis' => 'America/Indiana/Indianapolis',
      'America/Jujuy' => 'America/Argentina/Jujuy',
      'America/Louisville' => 'America/Kentucky/Louisville',
      'America/Mendoza' => 'America/Argentina/Mendoza',
      'America/Nipigon' => 'America/Toronto',
      'America/Pangnirtung' => 'America/Iqaluit',
      'America/Rainy_River' => 'America/Winnipeg',
      'America/Santa_Isabel' => 'America/Tijuana',
      'America/Thunder_Bay' => 'America/Toronto',
      'America/Yellowknife' => 'America/Edmonton',
      'Asia/Calcutta' => 'Asia/Kolkata',
      'Asia/Choibalsan' => 'Asia/Ulaanbaatar',
      'Asia/Katmandu' => 'Asia/Kathmandu',
      'Asia/Rangoon' => 'Asia/Yangon',
      'Asia/Saigon' => 'Asia/Ho_Chi_Minh',
      'Atlantic/Faeroe' => 'Atlantic/Faroe',
      'Australia/Currie' => 'Australia/Hobart',
      'Europe/Kiev' => 'Europe/Kyiv',
      'Europe/Uzhgorod' => 'Europe/Kyiv',
      'Europe/Zaporozhye' => 'Europe/Kyiv',
      'Pacific/Enderbury' => 'Pacific/Kanton',
      'Pacific/Johnston' => 'Pacific/Honolulu',
      'Pacific/Ponape' => 'Pacific/Pohnpei',
      'Pacific/Truk' => 'Pacific/Chuuk'
    }.freeze

    # @param identifier [String, nil]
    # @return [Boolean] whether the value is an IANA time zone identifier
    def self.valid?(identifier)
      return false if identifier.blank?

      TZInfo::Timezone.get(identifier.to_s)
      true
    rescue TZInfo::InvalidTimezoneIdentifier
      false
    end

    # @param value [String, nil] an IANA identifier, an old name of one, or a
    #   Rails time zone name
    # @return [String, nil] the zone's current IANA identifier, or the value
    #   unchanged when it names no zone the installed time zone database knows
    def self.normalize(value)
      return value if value.blank?

      identifier = LEGACY.fetch(value.to_s, value.to_s)
      return identifier if valid?(identifier)

      identifier = ActiveSupport::TimeZone::MAPPING[identifier]
      valid?(identifier) ? identifier : value
    end

    # The zone a stored identifier names, for reading times in it. Unlike
    # `Time.find_zone!` and `Time#in_time_zone`, it neither raises nor misses
    # a zone the database knows only by its old name.
    #
    # @param value [String, nil] as {normalize} takes it
    # @return [ActiveSupport::TimeZone, nil] nil when the value names no zone
    def self.find(value)
      identifier = normalize(value)
      return if identifier.blank? || !valid?(identifier)

      Time.find_zone(identifier)
    end
  end
end
