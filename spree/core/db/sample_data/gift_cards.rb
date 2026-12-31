# The gift card itself is a normal product in products.csv. The import has no gift
# card column, so this step only turns the flag on, which also moves the product
# to digital delivery and turns off stock tracking. The flag cannot change once
# the product has been sold.
product = Spree::Product.find_by(store: Spree::Current.store, slug: 'gift-card')

product.update!(gift_card: true) if product && !product.gift_card? && !product.sold?
