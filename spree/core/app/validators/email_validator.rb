class EmailValidator < ActiveModel::EachValidator
  # Local part takes the RFC 5322 atext characters (so o'brien@ is valid); the
  # top-level domain may be punycode (xn--p1ai) for internationalized domains.
  EMAIL_REGEX = %r{\A[\w!#$%&'*+/=?^`{|}~.-]+@[a-z\d-]+(\.[a-z\d-]+)*\.[a-z](?:[a-z\d-]*[a-z\d])?\z}i

  def validate_each(record, attribute, value)
    unless value =~ EMAIL_REGEX
      record.errors.add(attribute, :invalid, **{ value: value }.merge!(options))
    end
  end
end
