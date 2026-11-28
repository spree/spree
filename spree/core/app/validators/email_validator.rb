class EmailValidator < ActiveModel::EachValidator
  # Local part is dot-separated RFC 5322 atoms (so o'brien@ is valid); the
  # top-level domain may be a punycode label (xn--p1ai) of up to 63 characters.
  EMAIL_REGEX = %r{\A[\w!#$%&'*+/=?^`{|}~-]+(\.[\w!#$%&'*+/=?^`{|}~-]+)*@[a-z\d-]+(\.[a-z\d-]+)*\.[a-z](?:[a-z\d-]{0,61}[a-z\d])?\z}i

  def validate_each(record, attribute, value)
    unless value =~ EMAIL_REGEX
      record.errors.add(attribute, :invalid, **{ value: value }.merge!(options))
    end
  end
end
