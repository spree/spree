# Spree Core

[![Gem Version](https://badge.fury.io/rb/spree_core.svg)](https://badge.fury.io/rb/spree_core)

Spree Core is the foundation of Spree Commerce, containing all the essential models, services, and business logic that power an e-commerce application.

## Overview

This gem provides:

- **Domain Models** - Products, Variants, Carts, Orders, Payments, Fulfillments, Categories, Stores, and more
- **Services and Workflows** - Cart operations, checkout, order management, inventory handling. Records move between statuses through workflows; Spree 6 has no state machines
- **Events System** - Publish/subscribe architecture for loose coupling
- **Dependencies Injection** - Swappable service and workflow implementations via `Spree.dependencies`
- **Permissions** - CanCanCan-based authorization, with roles stored as data

This gem has no views, controllers or routes for a storefront or an admin. Spree 6 is headless: `spree_api` serves the REST APIs, and the storefront and admin dashboard are separate applications. Code written for Spree 4 and 5 mostly does not apply: see [Spree 6 compared with Spree 4 and 5](https://spreecommerce.org/docs/developer/upgrades/spree-6-vs-older-versions) and the [removed Ruby APIs](https://spreecommerce.org/docs/developer/upgrades/removed-apis).

## Installation

This gem is included in every Spree installation. No additional steps are required.

## Key Components

### Models

All models are namespaced under `Spree::` and include:

- `Spree::Product` / `Spree::Variant` - Product catalog
- `Spree::Cart` / `Spree::Order` / `Spree::LineItem` - A cart holds checkout; completing it creates the order
- `Spree::Payment` / `Spree::PaymentMethod` - Payment processing
- `Spree::Fulfillment` / `Spree::DeliveryMethod` - Shipping and fulfillment
- `Spree::Category` / `Spree::Collection` - Product categorization
- `Spree::Store` - The store and its settings
- `Spree::Promotion` - Promotions and discounts
- `Spree::GiftCard` - Gift card functionality

### Services and Workflows

Services (`app/services/spree/`) and workflows (`app/workflows/spree/`) are called the same way and return the same result object:

```ruby
# Add item to cart
result = Spree.cart_add_item_workflow.call(
  cart: cart,
  variant: variant,
  quantity: 1
)

result.success? # => true
result.value    # => the line item
```

### Events System

Spree uses an event-driven architecture for decoupling components:

```ruby
# Publishing events
order.publish_event('order.placed')

# Subscribing to events
class OrderPlacedSubscriber < Spree::Subscriber
  subscribes_to 'order.placed'

  def handle(event)
    order = Spree::Order.find_by_prefix_id(event.payload['id'])
    return unless order

    # Handle the event
  end
end
```

Subscribers are not discovered automatically. Register each one in `config/initializers/spree.rb`, or generate it with `spree generate subscriber OrderPlaced order.placed`, which does so for you.

### Dependencies

Swap out default implementations with your own:

```ruby
# config/initializers/spree.rb
Spree.dependencies do |dependencies|
  dependencies.cart_add_item_workflow = 'MyApp::Carts::AddItem'
end
```

To run your own code inside a workflow without replacing it, register a hook: see [Services & Workflows](https://spreecommerce.org/docs/developer/customization/workflows).

## Configuration

Business settings such as currencies, markets and taxes are set in the admin dashboard. The few settings that describe the installation are environment variables:

```bash
SPREE_DASHBOARD_URL=https://admin.example.com
SPREE_GUEST_CART_EXPIRY_DAYS=30
```

See the [configuration reference](https://spreecommerce.org/docs/developer/customization/configuration) for the full list.

## Testing

Spree Core ships the shared records its own specs use, as fixtures:

```ruby
# spec/rails_helper.rb
require 'spree/testing_support/store'
require 'spree/testing_support/record_fixtures'
```

```ruby
RSpec.describe MyApp::GiftWrapping do
  use_record_fixtures

  it 'wraps every item of an order' do
    expect(described_class.new(spree_orders(:placed)).items_count).to eq(1)
  end
end
```

Helpers such as `create_product(name: 'Mug')` and `create_address` create further records, with sensible values for what you leave out.

The factories in `spree/testing_support/factories` are deprecated and will be removed in Spree 7.0.

To run the test suite:

```bash
cd core
bundle exec rake test_app  # First time only
bundle exec rspec
```

## Documentation

- [Official Documentation](https://spreecommerce.org/docs)
- [API Reference](https://spreecommerce.org/docs/api-reference)
- [Developer Guides](https://spreecommerce.org/docs/developer)
