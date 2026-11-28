class EmailValidator < ActiveModel::EachValidator
  # Local part is dot-separated RFC 5322 atoms (so o'brien@ is valid). Each domain
  # label starts and ends with a letter or digit and is at most 63 characters; the
  # top-level domain may be punycode (xn--p1ai).
  LABEL = '[a-z\d](?:[a-z\d-]{0,61}[a-z\d])?'.freeze
  ATOM = "[\\w!#$%&'*+/=?^`{|}~-]+".freeze
  EMAIL_REGEX = /\A#{ATOM}(?:\.#{ATOM})*@(?:#{LABEL}\.)+[a-z](?:[a-z\d-]{0,61}[a-z\d])?\z/i

  def validate_each(record, attribute, value)
    return if value.to_s.match?(EMAIL_REGEX)

    record.errors.add(attribute, :invalid, **options, value: value)
  end
end
