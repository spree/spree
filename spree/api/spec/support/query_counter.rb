# Counts the SQL statements a block sends to one table, for a spec that must
# prove a list reads an association once, or not at all.
module QueryCounter
  # @param table [String] e.g. 'spree_brands'
  # @return [Integer]
  def queries_against(table)
    count = 0
    subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
      count += 1 if payload[:sql].match?(/\b#{table}\b/)
    end
    yield
    count
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end
end

RSpec.configure { |config| config.include QueryCounter }
